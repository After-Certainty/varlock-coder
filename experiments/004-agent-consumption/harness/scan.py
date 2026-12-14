#!/usr/bin/env python3
"""Scan a captured file for a secret without putting the secret in argv.

Prints exactly one status word:
  clean
  match
  error

Exit 0 only for clean or match. Exit 2 for scanner/read failures.
"""

from __future__ import annotations

import os
import sys


def emit(status: str, code: int) -> None:
    print(status)
    raise SystemExit(code)


def main() -> None:
    if len(sys.argv) != 2:
        emit("error", 2)
    path = sys.argv[1]
    secret = os.environ.get("SCAN_SECRET", "")
    if not secret:
        emit("clean", 0)
    try:
        with open(path, "rb") as handle:
            data = handle.read()
    except OSError:
        emit("error", 2)
    if secret.encode() in data:
        emit("match", 0)
    emit("clean", 0)


if __name__ == "__main__":
    main()
