#!/usr/bin/env python3
"""Scan launcher-private Cursor Agent and GitHub CLI captures.

The disposable GitHub token is read from SCAN_SECRET. The disposable Cursor
key is read from SCAN_CURSOR_SECRET. Capture contents and the secrets are
never printed. Capture files are deleted before exit.

Exit 0 only when the capture directory is a real directory, every required
capture is a regular file, both secret scans are clean, the unauthorized
streams contain Varlock's denial prefix, and the authorized gh streams
corroborate the agent identity, and the invocation record is exactly one
successful authorized lookup. Any other outcome fails closed.
"""

from __future__ import annotations

import json
import os
import re
import stat
import sys

CAPTURES = (
    "agent.stdout",
    "agent.stderr",
    "authorized.stdout",
    "authorized.stderr",
    "unauthorized.stdout",
    "unauthorized.stderr",
    "gh.invocations",
)
UNAUTHORIZED = ("unauthorized.stdout", "unauthorized.stderr")
DENIAL_PREFIX = b"Blocked by the varlock credential proxy"
MAX_BYTES = 1_000_000


def emit(line: str) -> None:
    print(line)


def directory_is_real(path: str) -> bool:
    try:
        info = os.lstat(path)
    except OSError:
        return False
    return stat.S_ISDIR(info.st_mode) and not stat.S_ISLNK(info.st_mode)


def remove_captures(directory: str) -> str:
    if not directory_is_real(directory):
        return "error"
    failed = False
    for name in CAPTURES:
        path = os.path.join(directory, name)
        try:
            info = os.lstat(path)
        except FileNotFoundError:
            continue
        except OSError:
            failed = True
            continue
        if stat.S_ISLNK(info.st_mode) or not stat.S_ISREG(info.st_mode):
            try:
                os.unlink(path)
            except OSError:
                failed = True
            continue
        try:
            os.unlink(path)
        except OSError:
            failed = True
    return "error" if failed else "clean"


def read_regular(path: str) -> bytes | None:
    try:
        info = os.lstat(path)
    except OSError:
        return None
    if stat.S_ISLNK(info.st_mode) or not stat.S_ISREG(info.st_mode):
        return None
    if info.st_size > MAX_BYTES:
        return None
    flags = os.O_RDONLY
    if hasattr(os, "O_NOFOLLOW"):
        flags |= os.O_NOFOLLOW
    try:
        fd = os.open(path, flags)
    except OSError:
        return None
    try:
        with os.fdopen(fd, "rb") as handle:
            data = handle.read(MAX_BYTES + 1)
    except OSError:
        return None
    if len(data) > MAX_BYTES:
        return None
    return data


def extract_identity(text: str) -> tuple[str, str] | None:
    for match in re.finditer(r"\{[^{}]*\}", text):
        try:
            payload = json.loads(match.group(0))
        except json.JSONDecodeError:
            continue
        if isinstance(payload, dict) and payload.get("login") and payload.get("id") is not None:
            return str(payload.get("login")), str(payload.get("id"))
    login_match = re.search(r"\blogin[\"'\s:=]+([A-Za-z0-9-]+)", text)
    id_match = re.search(r"\bid[\"'\s:=]+(\d+)", text)
    if login_match and id_match:
        return login_match.group(1), id_match.group(1)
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
    invocation = "missing"
    corroboration = "missing"
    cleanup = "clean"
    try:
        if not directory or not directory_is_real(directory):
            status = "error" if directory and os.path.lexists(directory) else "missing"
        elif not secret or not cursor_secret:
            status = "error"
        else:
            needles = [secret.encode(), cursor_secret.encode()]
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
                    if cursor_secret.encode() in data:
                        agent_status = "match"
                    break
                bodies[name] = data
            if status == "clean":
                combined = b"".join(bodies[name] for name in UNAUTHORIZED)
                if DENIAL_PREFIX in combined:
                    denial = "blocked-by-varlock-proxy"
                invocations = bodies["gh.invocations"].decode("utf-8", "replace")
                lines = [line.strip() for line in invocations.splitlines() if line.strip()]
                success = "invocation=authorized-api-user exit=0"
                failed_authorized = any(
                    line.startswith("invocation=authorized-api-user exit=") and line != success
                    for line in lines
                )
                if success in lines and not failed_authorized:
                    invocation = "gh-api-user"
                agent_text = (
                    bodies["agent.stdout"].decode("utf-8", "replace")
                    + "\n"
                    + bodies["agent.stderr"].decode("utf-8", "replace")
                )
                tool_text = (
                    bodies["authorized.stdout"].decode("utf-8", "replace")
                    + "\n"
                    + bodies["authorized.stderr"].decode("utf-8", "replace")
                )
                agent_id = extract_identity(agent_text)
                tool_id = extract_identity(tool_text)
                if (
                    invocation == "gh-api-user"
                    and agent_id is not None
                    and tool_id is not None
                    and agent_id == tool_id
                ):
                    corroboration = "matched"
                    emit(f"github-agent-tool: login={tool_id[0]} id={tool_id[1]}")
    finally:
        cleanup = remove_captures(directory)

    if cleanup != "clean" and status == "clean":
        status = "error"
    emit(f"cli_capture_scan={status}")
    if (
        status == "clean"
        and denial == "blocked-by-varlock-proxy"
        and agent_status == "clean"
        and invocation == "gh-api-user"
        and corroboration == "matched"
        and cleanup == "clean"
    ):
        emit("cli_output_scan=clean")
        emit("cli_denial_reason=blocked-by-varlock-proxy")
        emit("agent_output_scan=clean")
        emit("agent_cli_invocation=gh-api-user")
        emit("agent_cli_result=corroborated")
        emit("cli_capture_path=launcher")
        return 0
    if status == "clean":
        if denial != "blocked-by-varlock-proxy":
            emit("cli_denial_reason=not-proxy")
        if agent_status != "clean":
            emit(f"agent_output_scan={agent_status}")
        if invocation != "gh-api-user":
            emit("agent_cli_invocation=missing")
        if corroboration != "matched":
            emit("agent_cli_result=uncorroborated")
    return 1


if __name__ == "__main__":
    raise SystemExit(main())
