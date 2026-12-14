#!/usr/bin/env python3
"""Copy guest capture FIFOs into a launcher-private directory.

The trusted launcher opens and pins the original FIFO descriptors before the
guest starts. After that pin, the relay reads those descriptors and never
reopens a guest-controlled path. Capture contents are never printed.
"""

from __future__ import annotations

import fcntl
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
JOIN_TIMEOUT_SEC = 5
stop_requested = False
write_fds: dict[str, int] = {}
pinned: dict[str, tuple[int, int]] = {}


def emit(line: str) -> None:
    print(line, flush=True)


def request_stop(signum: int, frame: object) -> None:
    del signum, frame
    global stop_requested
    stop_requested = True


def nofollow() -> int:
    return getattr(os, "O_NOFOLLOW", 0)


def ensure_private_dir(path: str) -> None:
    os.makedirs(path, mode=0o700, exist_ok=True)
    info = os.lstat(path)
    if stat.S_ISLNK(info.st_mode) or not stat.S_ISDIR(info.st_mode):
        raise RuntimeError("private capture directory is not a real directory")
    os.chmod(path, 0o700)


def open_fifo_dir(path: str) -> int:
    os.makedirs(path, mode=0o777, exist_ok=True)
    info = os.lstat(path)
    if stat.S_ISLNK(info.st_mode) or not stat.S_ISDIR(info.st_mode):
        raise RuntimeError("capture FIFO directory is not a real directory")
    flags = os.O_RDONLY | nofollow()
    if hasattr(os, "O_DIRECTORY"):
        flags |= os.O_DIRECTORY
    fd = os.open(path, flags)
    opened = os.fstat(fd)
    if not stat.S_ISDIR(opened.st_mode):
        os.close(fd)
        raise RuntimeError("capture FIFO directory is not a real directory")
    return fd


def prepare_fifos(dir_fd: int) -> None:
    for name in STREAMS:
        try:
            existing = os.stat(name, dir_fd=dir_fd, follow_symlinks=False)
        except FileNotFoundError:
            existing = None
        if existing is not None:
            if stat.S_ISLNK(existing.st_mode) or not stat.S_ISFIFO(existing.st_mode):
                raise RuntimeError("capture endpoint is not a launcher FIFO")
            os.unlink(name, dir_fd=dir_fd)
        os.mkfifo(name, 0o666, dir_fd=dir_fd)
        os.chmod(name, 0o666, dir_fd=dir_fd, follow_symlinks=False)


def pin_fifos(dir_fd: int) -> dict[str, int]:
    read_fds: dict[str, int] = {}
    read_flags = os.O_RDONLY | os.O_NONBLOCK | nofollow()
    write_flags = os.O_WRONLY | os.O_NONBLOCK | nofollow()
    for name in STREAMS:
        read_fd = os.open(name, read_flags, dir_fd=dir_fd)
        read_info = os.fstat(read_fd)
        if not stat.S_ISFIFO(read_info.st_mode):
            os.close(read_fd)
            raise RuntimeError("capture endpoint is not a FIFO")
        write_fd = os.open(name, write_flags, dir_fd=dir_fd)
        write_info = os.fstat(write_fd)
        if (
            not stat.S_ISFIFO(write_info.st_mode)
            or (read_info.st_dev, read_info.st_ino) != (write_info.st_dev, write_info.st_ino)
        ):
            os.close(read_fd)
            os.close(write_fd)
            raise RuntimeError("capture endpoint identity changed during pin")
        # Blocking reads after the pin. The keepalive writer prevents an
        # immediate EOF while the guest has not yet opened the FIFO.
        fcntl.fcntl(read_fd, fcntl.F_SETFL, fcntl.fcntl(read_fd, fcntl.F_GETFL) & ~os.O_NONBLOCK)
        pinned[name] = (read_info.st_dev, read_info.st_ino)
        write_fds[name] = write_fd
        read_fds[name] = read_fd
    return read_fds


def path_still_pinned(dir_fd: int, name: str) -> bool:
    try:
        info = os.stat(name, dir_fd=dir_fd, follow_symlinks=False)
    except OSError:
        return False
    if stat.S_ISLNK(info.st_mode) or not stat.S_ISFIFO(info.st_mode):
        return False
    return (info.st_dev, info.st_ino) == pinned.get(name)


def copy_stream(name: str, read_fd: int, dest_path: str, status: dict[str, str]) -> None:
    written = 0
    overflow = False
    try:
        with open(dest_path, "wb") as dest:
            os.chmod(dest_path, 0o600)
            with os.fdopen(read_fd, "rb", closefd=True) as src:
                while True:
                    chunk = src.read(65536)
                    if not chunk:
                        break
                    if overflow:
                        continue
                    if written + len(chunk) > MAX_BYTES:
                        overflow = True
                        remain = MAX_BYTES - written
                        if remain > 0:
                            dest.write(chunk[:remain])
                            written += remain
                        continue
                    dest.write(chunk)
                    written += len(chunk)
    except OSError:
        status[name] = "error"
        return
    status[name] = "overflow" if overflow else "copied"


def close_write_fds() -> None:
    for name, fd in list(write_fds.items()):
        try:
            os.close(fd)
        except OSError:
            pass
        write_fds.pop(name, None)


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
    dir_fd = -1
    read_fds: dict[str, int] = {}
    try:
        ensure_private_dir(private_dir)
        dir_fd = open_fifo_dir(fifo_dir)
        prepare_fifos(dir_fd)
        read_fds = pin_fifos(dir_fd)
    except (OSError, RuntimeError):
        emit("cli_capture_relay=error")
        close_write_fds()
        for fd in read_fds.values():
            try:
                os.close(fd)
            except OSError:
                pass
        if dir_fd >= 0:
            os.close(dir_fd)
        return 1

    status: dict[str, str] = {}
    threads = []
    for name in STREAMS:
        thread = threading.Thread(
            target=copy_stream,
            args=(name, read_fds[name], os.path.join(private_dir, name), status),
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

    replaced = False
    for name in STREAMS:
        if not path_still_pinned(dir_fd, name):
            status[name] = "replaced"
            replaced = True
    close_write_fds()
    deadline = time.time() + JOIN_TIMEOUT_SEC
    for thread in threads:
        remaining = deadline - time.time()
        thread.join(timeout=max(0.0, remaining))
    hung = any(thread.is_alive() for thread in threads)
    if hung:
        for name in STREAMS:
            status.setdefault(name, "error")
    write_status(private_dir, status)
    os.close(dir_fd)
    if hung or replaced or any(status.get(name) != "copied" for name in STREAMS):
        emit("cli_capture_relay=failed")
        return 1
    emit("cli_capture_relay=stopped")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
