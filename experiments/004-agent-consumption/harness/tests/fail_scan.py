#!/usr/bin/env python3
"""Fail the secret scanner when the captured file contains the synthetic secret."""

from __future__ import annotations

import os
import sys
from pathlib import Path


def main() -> int:
    if len(sys.argv) != 2:
        print("error")
        return 2
    data = Path(sys.argv[1]).read_bytes()
    secret = os.environ.get("SCAN_SECRET", "").encode()
    if secret and secret in data:
        print("error")
        return 2
    print("clean")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
