#!/usr/bin/env python3
"""Scan and classify confined-guest Cursor Agent and GitHub CLI captures.

The disposable GitHub token is read from SCAN_SECRET. The disposable Cursor
key is read from SCAN_CURSOR_SECRET when present. Capture contents and the
secrets are never printed. Capture files are deleted before exit.

Exit 0 only when every required capture is a regular file, both secret
scans are clean, and the unauthorized streams contain Varlock's denial
prefix. Any other outcome fails closed.
"""

from __future__ import annotations

import os
import stat
import sys

CAPTURES = (
    "agent.stdout",
    "agent.stderr",
    "unauthorized.stdout",
    "unauthorized.stderr",
)
UNAUTHORIZED = ("unauthorized.stdout", "unauthorized.stderr")
DENIAL_PREFIX = b"Blocked by the varlock credential proxy"


def emit(line: str) -> None:
    print(line)


def remove_captures(directory: str) -> None:
    for name in CAPTURES:
        path = os.path.join(directory, name)
        try:
            os.unlink(path)
        except FileNotFoundError:
            pass
        except OSError:
            pass


def read_regular(path: str) -> bytes | None:
    try:
        info = os.lstat(path)
    except OSError:
        return None
    if not stat.S_ISREG(info.st_mode):
        return None
    try:
        with open(path, "rb") as handle:
            return handle.read()
    except OSError:
        return None


def main() -> int:
    if len(sys.argv) != 2:
        emit("cli_capture_scan=error")
        return 2
    directory = sys.argv[1]
    secret = os.environ.get("SCAN_SECRET", "")
    cursor_secret = os.environ.get("SCAN_CURSOR_SECRET", "")
    status = "clean"
    denial = "not-proxy"
    agent_status = "clean"
    try:
        if not directory or not os.path.isdir(directory):
            status = "missing"
        elif not secret:
            status = "error"
        else:
            needles = [secret.encode()]
            if cursor_secret:
                needles.append(cursor_secret.encode())
            bodies: dict[str, bytes] = {}
            for name in CAPTURES:
                path = os.path.join(directory, name)
                if not os.path.lexists(path):
                    status = "missing"
                    break
                data = read_regular(path)
                if data is None:
                    status = "error"
                    break
                if any(needle and needle in data for needle in needles):
                    status = "match"
                    if cursor_secret and cursor_secret.encode() in data:
                        agent_status = "match"
                    break
                bodies[name] = data
            if status == "clean":
                combined = b"".join(bodies[name] for name in UNAUTHORIZED)
                if DENIAL_PREFIX in combined:
                    denial = "blocked-by-varlock-proxy"
                else:
                    denial = "not-proxy"
                if cursor_secret:
                    agent_status = "clean"
                else:
                    agent_status = "error"
    finally:
        remove_captures(directory)

    emit(f"cli_capture_scan={status}")
    if status == "clean" and denial == "blocked-by-varlock-proxy" and agent_status == "clean":
        emit("cli_output_scan=clean")
        emit("cli_denial_reason=blocked-by-varlock-proxy")
        emit("agent_output_scan=clean")
        return 0
    if status == "clean":
        if denial != "blocked-by-varlock-proxy":
            emit("cli_denial_reason=not-proxy")
        if agent_status != "clean":
            emit(f"agent_output_scan={agent_status}")
    return 1


if __name__ == "__main__":
    raise SystemExit(main())
