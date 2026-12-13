#!/usr/bin/env python3
"""Fake curl for the V1 GitHub preflight. Does not contact the network."""

from __future__ import annotations

import os
import sys
from pathlib import Path


def main() -> int:
    args = sys.argv[1:]
    if not args or args[0] != "--disable":
        print("fake curl: expected --disable as the first argument", file=sys.stderr)
        return 2
    if "https://api.github.com/user" not in args:
        print("fake curl: expected fixed GitHub /user origin", file=sys.stderr)
        return 2
    header_path = ""
    body_path = ""
    i = 0
    while i < len(args):
        if args[i] == "--header" and i + 1 < len(args) and args[i + 1].startswith("@"):
            header_path = args[i + 1][1:]
        if args[i] == "--output" and i + 1 < len(args):
            body_path = args[i + 1]
        i += 1
    if header_path:
        Path(header_path).read_text(encoding="utf-8")
    code = os.environ.get("FAKE_CURL_CODE", "200")
    if body_path:
        Path(body_path).write_text('{"login":"synthetic","id":1}\n', encoding="utf-8")
    sys.stdout.write(code)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
