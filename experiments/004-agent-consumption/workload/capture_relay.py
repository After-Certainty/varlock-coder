#!/usr/bin/env python3
"""Copy guest capture FIFOs into a launcher-private directory.

The guest can write the FIFOs. It cannot rewrite the private copies after
this relay has stored them. Capture contents are never printed.
"""

from __future__ import annotations

import os
import signal
import stat
import sys
import threading
import time

STREAMS = (
    "agent.stdout",
    "agent.stderr",
    "authorized.stdout",
    "authorized.stderr",
    "unauthorized.stdout",
    "unauthorized.stderr",
    "gh.invocations",
)
MAX_BYTES = 1_000_000
stop_requested = False


def emit(line: str) -> None:
    print(line, flush=True)


def request_stop(signum: int, frame: object) -> None:
    del signum, frame
    global stop_requested
    stop_requested = True


def ensure_private_dir(path: str) -> None:
    os.makedirs(path, mode=0o700, exist_ok=True)
    info = os.lstat(path)
    if stat.S_ISLNK(info.st_mode) or not stat.S_ISDIR(info.st_mode):
        raise RuntimeError("private capture directory is not a real directory")
    os.chmod(path, 0o700)


def prepare_fifos(fifo_dir: str) -> None:
    os.makedirs(fifo_dir, mode=0o777, exist_ok=True)
    info = os.lstat(fifo_dir)
    if stat.S_ISLNK(info.st_mode) or not stat.S_ISDIR(info.st_mode):
        raise RuntimeError("capture FIFO directory is not a real directory")
    for name in STREAMS:
        path = os.path.join(fifo_dir, name)
        if os.path.lexists(path):
            os.unlink(path)
        os.mkfifo(path, 0o666)
        os.chmod(path, 0o666)


def copy_stream(fifo_path: str, dest_path: str, status: dict[str, str]) -> None:
    name = os.path.basename(fifo_path)
    written = 0
    overflow = False
    try:
        with open(dest_path, "wb") as dest:
            os.chmod(dest_path, 0o600)
            while not stop_requested:
                try:
                    fd = os.open(fifo_path, os.O_RDONLY)
                except OSError:
                    status[name] = "error"
                    return
                try:
                    with os.fdopen(fd, "rb") as src:
                        while True:
                            chunk = src.read(65536)
                            if not chunk:
                                break
                            if written + len(chunk) > MAX_BYTES:
                                overflow = True
                                remain = MAX_BYTES - written
                                if remain > 0:
                                    dest.write(chunk[:remain])
                                    written += remain
                                break
                            dest.write(chunk)
                            written += len(chunk)
                except OSError:
                    status[name] = "error"
                    return
                if overflow:
                    break
    except OSError:
        status[name] = "error"
        return
    status[name] = "overflow" if overflow else "copied"


def unblock_fifos(fifo_dir: str) -> None:
    for name in STREAMS:
        path = os.path.join(fifo_dir, name)
        try:
            fd = os.open(path, os.O_WRONLY | os.O_NONBLOCK)
        except OSError:
            continue
        try:
            os.close(fd)
        except OSError:
            pass


def write_status(private_dir: str, status: dict[str, str]) -> None:
    path = os.path.join(private_dir, "relay.status")
    with open(path, "w", encoding="utf-8") as handle:
        for name in STREAMS:
            handle.write(f"{name}={status.get(name, 'missing')}\n")
    os.chmod(path, 0o600)


def main() -> int:
    if len(sys.argv) != 3:
        emit("cli_capture_relay=error")
        return 2
    fifo_dir, private_dir = sys.argv[1], sys.argv[2]
    signal.signal(signal.SIGTERM, request_stop)
    signal.signal(signal.SIGINT, request_stop)
    try:
        ensure_private_dir(private_dir)
        prepare_fifos(fifo_dir)
    except (OSError, RuntimeError):
        emit("cli_capture_relay=error")
        return 1

    status: dict[str, str] = {}
    threads = []
    for name in STREAMS:
        thread = threading.Thread(
            target=copy_stream,
            args=(
                os.path.join(fifo_dir, name),
                os.path.join(private_dir, name),
                status,
            ),
            daemon=True,
        )
        thread.start()
        threads.append(thread)

    ready = os.path.join(fifo_dir, "relay.ready")
    with open(ready, "w", encoding="utf-8") as handle:
        handle.write("ready\n")
    os.chmod(ready, 0o644)
    emit("cli_capture_relay=ready")

    while not stop_requested:
        time.sleep(0.1)

    unblock_fifos(fifo_dir)
    for thread in threads:
        thread.join(timeout=5)
    write_status(private_dir, status)
    if any(status.get(name) != "copied" for name in STREAMS):
        emit("cli_capture_relay=failed")
        return 1
    emit("cli_capture_relay=stopped")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
