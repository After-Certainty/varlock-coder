#!/usr/bin/env python3
"""Run a command with a wall-clock timeout.

macOS does not ship GNU timeout. This helper is the portable deadline used by
the V2 harness and the remote launcher. It starts the command in a new session
so a timeout can stop the whole process group.
"""

from __future__ import annotations

import os
import signal
import subprocess
import sys
import time


def usage() -> None:
    print(
        "usage: run_timeout.py SECONDS LABEL -- COMMAND [ARGS...]",
        file=sys.stderr,
    )


def stop_group(proc: subprocess.Popen[bytes]) -> None:
    if proc.poll() is not None:
        return
    try:
        os.killpg(proc.pid, signal.SIGTERM)
    except ProcessLookupError:
        return
    deadline = time.monotonic() + 5
    while time.monotonic() < deadline:
        if proc.poll() is not None:
            return
        time.sleep(0.05)
    try:
        os.killpg(proc.pid, signal.SIGKILL)
    except ProcessLookupError:
        return
    try:
        proc.wait(timeout=2)
    except subprocess.TimeoutExpired:
        return


def main() -> int:
    if len(sys.argv) < 5 or sys.argv[3] != "--":
        usage()
        return 2
    try:
        seconds = float(sys.argv[1])
    except ValueError:
        print("run_timeout: seconds must be a number", file=sys.stderr)
        return 2
    if seconds <= 0 or seconds > 86400:
        print("run_timeout: seconds must be between 0 and 86400", file=sys.stderr)
        return 2
    label = sys.argv[2].strip() or "command"
    command = sys.argv[4:]
    if not command:
        usage()
        return 2

    interrupted = 0

    def on_signal(signum: int, _frame: object) -> None:
        nonlocal interrupted
        interrupted = signum

    signal.signal(signal.SIGTERM, on_signal)
    signal.signal(signal.SIGINT, on_signal)

    try:
        proc = subprocess.Popen(command, start_new_session=True)
    except FileNotFoundError:
        print(f"run_timeout: command not found: {command[0]}", file=sys.stderr)
        return 127

    deadline = time.monotonic() + seconds
    while True:
        rc = proc.poll()
        if rc is not None:
            if interrupted:
                return 128 + interrupted
            if rc < 0:
                return 128 + abs(rc)
            return rc
        if interrupted:
            stop_group(proc)
            return 128 + interrupted
        if time.monotonic() >= deadline:
            stop_group(proc)
            print(f"run_timeout: {label} timed out after {sys.argv[1]}s", file=sys.stderr)
            return 124
        time.sleep(0.05)


if __name__ == "__main__":
    raise SystemExit(main())
