#!/usr/bin/env python3
"""Parse Coder JSON listings into an authoritative found/absent result.

Usage:
  lookup.py workspace --name NAME
  lookup.py workspace --id ID
  lookup.py template --name NAME
  lookup.py template --id ID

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


def require_text(value: object, field: str) -> str:
    if not isinstance(value, str) or not value:
        die(f"missing_{field}")
    return value


def workspace_rows() -> list[dict]:
    rows = []
    for item in load_list():
        if not isinstance(item, dict):
            die("workspace_item_not_object")
        workspace = item.get("Workspace", item)
        if not isinstance(workspace, dict):
            die("workspace_wrapper_not_object")
        name = require_text(workspace.get("name"), "workspace_name")
        workspace_id = require_text(workspace.get("id"), "workspace_id")
        rows.append(
            {
                "name": name,
                "id": workspace_id,
                "owner_id": workspace.get("owner_id") or "",
                "template_id": workspace.get("template_id") or "",
            }
        )
    return rows


def template_rows() -> list[dict]:
    rows = []
    for item in load_list():
        if not isinstance(item, dict):
            die("template_item_not_object")
        template = item.get("Template", item)
        if not isinstance(template, dict):
            die("template_wrapper_not_object")
        name = require_text(template.get("name"), "template_name")
        template_id = require_text(template.get("id"), "template_id")
        rows.append(
            {
                "name": name,
                "id": template_id,
                "owner_id": template.get("created_by_id") or "",
            }
        )
    return rows


def emit_match(rows: list[dict], key: str, value: str, kind: str) -> None:
    matches = [row for row in rows if row[key] == value]
    if not matches:
        print("absent")
        return
    if len(matches) > 1:
        die(f"ambiguous_{kind}_{key}")
    row = matches[0]
    print(f"found\t{row['id']}\t{row['owner_id']}\t{row.get('template_id', '')}\t{row['name']}")


def main() -> None:
    if len(sys.argv) != 4 or sys.argv[1] not in {"workspace", "template"}:
        die("usage: lookup.py workspace|template --name|--id VALUE")
    kind, selector, value = sys.argv[1], sys.argv[2], sys.argv[3]
    if selector not in {"--name", "--id"} or not value:
        die("usage: lookup.py workspace|template --name|--id VALUE")
    rows = workspace_rows() if kind == "workspace" else template_rows()
    emit_match(rows, "name" if selector == "--name" else "id", value, kind)


if __name__ == "__main__":
    main()
