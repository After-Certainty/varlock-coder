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

[[ -f "$OWNED_FILE" ]] || die "owned-resources manifest missing: $OWNED_FILE"

TEMPLATE_NAME="$(owned_get TEMPLATE_NAME)"
WS_NAME="$(owned_get WORKSPACE_NAME)"

if [[ -n "$WS_NAME" ]]; then
  [[ "$WS_NAME" != "gcp-dev" ]] || die "refusing to delete protected workspace gcp-dev"
  [[ "$WS_NAME" == v1c* ]] || die "refusing to delete workspace outside v1c ownership: $WS_NAME"
  say "deleting workspace $WS_NAME"
  "$CODER_BIN" delete "$WS_NAME" --yes || die "workspace delete failed: $WS_NAME"
fi

if [[ -n "$TEMPLATE_NAME" ]]; then
  [[ "$TEMPLATE_NAME" != "gcp-development" ]] || die "refusing to delete protected template gcp-development"
  [[ "$TEMPLATE_NAME" == v1c-* ]] || die "refusing to delete template outside v1c ownership: $TEMPLATE_NAME"
  say "deleting template $TEMPLATE_NAME"
  "$CODER_BIN" templates delete "$TEMPLATE_NAME" --yes || die "template delete failed: $TEMPLATE_NAME"
fi

say "cleanup finished"
