#!/usr/bin/env python3
"""Parse Coder JSON listings into an authoritative found/absent result.

Exit 0 with a tab-separated result on success.
Exit 2 when the listing cannot be trusted.
"""

from __future__ import annotations

import json
import sys


def die(message: str) -> None:
    print(message, file=sys.stderr)
    raise SystemExit(2)


def load_list() -> list:
    try:
        data = json.load(sys.stdin)
    except json.JSONDecodeError as exc:
        die(f"json_parse:{exc.__class__.__name__}")
    if not isinstance(data, list):
        die("json_not_list")
    return data


def lookup_workspace(name: str) -> None:
    matches = []
    for item in load_list():
        if not isinstance(item, dict):
            die("workspace_item_not_object")
        workspace = item.get("Workspace", item)
        if not isinstance(workspace, dict):
            die("workspace_wrapper_not_object")
        if workspace.get("name") == name:
            matches.append(workspace)
    if not matches:
        print("absent")
        return
    if len(matches) > 1:
        die("ambiguous_workspace_name")
    workspace = matches[0]
    workspace_id = workspace.get("id") or ""
    owner_id = workspace.get("owner_id") or ""
    template_id = workspace.get("template_id") or ""
    if not workspace_id:
        die("workspace_missing_id")
    print(f"found\t{workspace_id}\t{owner_id}\t{template_id}")


def lookup_template(name: str) -> None:
    matches = []
    for item in load_list():
        if not isinstance(item, dict):
            die("template_item_not_object")
        template = item.get("Template", item)
        if not isinstance(template, dict):
            die("template_wrapper_not_object")
        if template.get("name") == name:
            matches.append(template)
    if not matches:
        print("absent")
        return
    if len(matches) > 1:
        die("ambiguous_template_name")
    template = matches[0]
    template_id = template.get("id") or ""
    created_by_id = template.get("created_by_id") or ""
    if not template_id:
        die("template_missing_id")
    print(f"found\t{template_id}\t{created_by_id}\t")


def main() -> None:
    if len(sys.argv) != 3 or sys.argv[1] not in {"workspace", "template"}:
        die("usage: lookup.py workspace|template NAME")
    kind, name = sys.argv[1], sys.argv[2]
    if not name:
        die("empty_name")
    if kind == "workspace":
        lookup_workspace(name)
    else:
        lookup_template(name)


if __name__ == "__main__":
    main()
