#!/usr/bin/env bash
# Destroy only experiment-owned V1 resources recorded in the per-run manifest.
set -euo pipefail

CODER_BIN="${CODER_BIN:-coder}"
RUN_DIR="${RUN_DIR:?RUN_DIR is required}"
OWNED_FILE="${OWNED_FILE:-$RUN_DIR/owned-resources.env}"

say() { printf 'v1-cleanup: %s\n' "$*"; }
die() { printf 'v1-cleanup: ERROR: %s\n' "$*" >&2; exit 1; }

owned_get() {
  local key="$1"
  grep "^${key}=" "$OWNED_FILE" | tail -1 | cut -d= -f2- || true
}

workspace_exists() {
  local name="$1"
  "$CODER_BIN" show "$name" >/dev/null 2>&1
}

template_exists() {
  local name="$1"
  "$CODER_BIN" templates list --output json | python3 -c '
import json, sys
name = sys.argv[1]
data = json.load(sys.stdin)
found = False
for item in data:
    template = item.get("Template", item) if isinstance(item, dict) else {}
    if template.get("name") == name:
        found = True
        break
print("yes" if found else "no")
' "$name"
}

[[ -f "$OWNED_FILE" ]] || die "owned-resources manifest missing: $OWNED_FILE"

TEMPLATE_NAME="$(owned_get TEMPLATE_NAME)"
WS_NAME="$(owned_get WORKSPACE_NAME)"

if [[ -n "$WS_NAME" ]]; then
  [[ "$WS_NAME" != "gcp-dev" ]] || die "refusing to delete protected workspace gcp-dev"
  [[ "$WS_NAME" == v1c* ]] || die "refusing to delete workspace outside v1c ownership: $WS_NAME"
  if workspace_exists "$WS_NAME"; then
    say "deleting workspace $WS_NAME"
    "$CODER_BIN" delete "$WS_NAME" --yes || die "workspace delete failed: $WS_NAME"
    if workspace_exists "$WS_NAME"; then
      die "workspace still present after delete: $WS_NAME"
    fi
  else
    say "workspace already absent: $WS_NAME"
  fi
fi

if [[ -n "$TEMPLATE_NAME" ]]; then
  [[ "$TEMPLATE_NAME" != "gcp-development" ]] || die "refusing to delete protected template gcp-development"
  [[ "$TEMPLATE_NAME" == v1c-* ]] || die "refusing to delete template outside v1c ownership: $TEMPLATE_NAME"
  if [[ "$(template_exists "$TEMPLATE_NAME")" == "yes" ]]; then
    say "deleting template $TEMPLATE_NAME"
    "$CODER_BIN" templates delete "$TEMPLATE_NAME" --yes || die "template delete failed: $TEMPLATE_NAME"
    if [[ "$(template_exists "$TEMPLATE_NAME")" == "yes" ]]; then
      die "template still present after delete: $TEMPLATE_NAME"
    fi
  else
    say "template already absent: $TEMPLATE_NAME"
  fi
fi

if ! workspace_exists "gcp-dev"; then
  die "protected workspace gcp-dev is missing after cleanup"
fi
if [[ "$(template_exists "gcp-development")" != "yes" ]]; then
  die "protected template gcp-development is missing after cleanup"
fi

say "cleanup finished"
