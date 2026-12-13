# Shared Coder lookup helpers. Source this file; do not execute it.
# LOOKUP_STATUS is found, absent, or error. Absence is reported only after a
# successful list and parse.

LOOKUP_PY="${LOOKUP_PY:-}"
LOOKUP_STATUS=""
LOOKUP_ID=""
LOOKUP_OWNER_ID=""
LOOKUP_TEMPLATE_ID=""
LOOKUP_ERROR=""

lookup_reset() {
  LOOKUP_STATUS=""
  LOOKUP_ID=""
  LOOKUP_OWNER_ID=""
  LOOKUP_TEMPLATE_ID=""
  LOOKUP_ERROR=""
}

lookup_parse() {
  local kind="$1"
  local name="$2"
  local raw="$3"
  local parsed rc=0
  lookup_reset
  parsed="$(printf '%s' "$raw" | python3 "$LOOKUP_PY" "$kind" "$name")" || rc=$?
  if [[ "$rc" -ne 0 ]]; then
    LOOKUP_STATUS="error"
    LOOKUP_ERROR="${kind}_json_untrusted"
    return 0
  fi
  if [[ "$parsed" == "absent" ]]; then
    LOOKUP_STATUS="absent"
    return 0
  fi
  if [[ "$parsed" == found$'\t'* ]]; then
    LOOKUP_STATUS="found"
    LOOKUP_ID="$(printf '%s' "$parsed" | cut -f2)"
    LOOKUP_OWNER_ID="$(printf '%s' "$parsed" | cut -f3)"
    LOOKUP_TEMPLATE_ID="$(printf '%s' "$parsed" | cut -f4)"
    if [[ -z "$LOOKUP_ID" ]]; then
      LOOKUP_STATUS="error"
      LOOKUP_ERROR="${kind}_missing_id"
    fi
    return 0
  fi
  LOOKUP_STATUS="error"
  LOOKUP_ERROR="${kind}_unexpected_lookup_result"
}

lookup_workspace_by_name() {
  local name="$1"
  local raw rc=0
  lookup_reset
  raw="$("$CODER_BIN" list --all --output json 2>/dev/null)" || rc=$?
  if [[ "$rc" -ne 0 ]]; then
    LOOKUP_STATUS="error"
    LOOKUP_ERROR="workspace_list_failed:$rc"
    return 0
  fi
  lookup_parse workspace "$name" "$raw"
}

lookup_template_by_name() {
  local name="$1"
  local raw rc=0
  lookup_reset
  raw="$("$CODER_BIN" templates list --output json 2>/dev/null)" || rc=$?
  if [[ "$rc" -ne 0 ]]; then
    LOOKUP_STATUS="error"
    LOOKUP_ERROR="template_list_failed:$rc"
    return 0
  fi
  lookup_parse template "$name" "$raw"
}

coder_identity() {
  local raw rc=0
  raw="$("$CODER_BIN" whoami --output json 2>/dev/null)" || rc=$?
  if [[ "$rc" -ne 0 ]]; then
    return 1
  fi
  printf '%s' "$raw" | python3 -c '
import json, sys
try:
    data = json.load(sys.stdin)
except Exception:
    raise SystemExit(1)
if isinstance(data, list):
    if not data:
        raise SystemExit(1)
    data = data[0]
if not isinstance(data, dict):
    raise SystemExit(1)
user_id = data.get("user_id") or data.get("id") or ""
username = data.get("username") or ""
url = data.get("url") or ""
if not user_id or not url:
    raise SystemExit(1)
print(f"{user_id}\t{username}\t{url}")
'
}
