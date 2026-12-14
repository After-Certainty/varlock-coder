# Shared Coder lookup helpers. Source this file; do not execute it.
# LOOKUP_STATUS is found, absent, or error. Absence is reported only after a
# successful list and parse. ID lookups search the recorded immutable ID.

LOOKUP_PY="${LOOKUP_PY:-}"
LOOKUP_STATUS=""
LOOKUP_ID=""
LOOKUP_OWNER_ID=""
LOOKUP_TEMPLATE_ID=""
LOOKUP_NAME=""
LOOKUP_ERROR=""

# Bound Coder CLI calls when the harness exports a timeout helper. Direct
# cleanup regressions omit the helper and keep the previous invocation.
coder_timed() {
  local seconds="$1"
  local label="$2"
  shift 2
  if [[ -n "${CODER_TIMEOUT_PY:-}" && -f "$CODER_TIMEOUT_PY" ]]; then
    python3 "$CODER_TIMEOUT_PY" "$seconds" "$label" -- "$CODER_BIN" "$@"
  else
    "$CODER_BIN" "$@"
  fi
}

lookup_reset() {
  LOOKUP_STATUS=""
  LOOKUP_ID=""
  LOOKUP_OWNER_ID=""
  LOOKUP_TEMPLATE_ID=""
  LOOKUP_NAME=""
  LOOKUP_ERROR=""
}

lookup_parse() {
  local kind="$1"
  local selector="$2"
  local value="$3"
  local raw="$4"
  local parsed rc=0
  lookup_reset
  parsed="$(printf '%s' "$raw" | python3 "$LOOKUP_PY" "$kind" "$selector" "$value")" || rc=$?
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
    LOOKUP_NAME="$(printf '%s' "$parsed" | cut -f5)"
    if [[ -z "$LOOKUP_ID" || -z "$LOOKUP_NAME" ]]; then
      LOOKUP_STATUS="error"
      LOOKUP_ERROR="${kind}_missing_id_or_name"
    fi
    return 0
  fi
  LOOKUP_STATUS="error"
  LOOKUP_ERROR="${kind}_unexpected_lookup_result"
}

lookup_workspace_list() {
  local rc=0
  LOOKUP_RAW=""
  lookup_reset
  LOOKUP_RAW="$(coder_timed "${CODER_TIMEOUT_SEC:-180}" "workspace list" list --all --output json 2>/dev/null)" || rc=$?
  if [[ "$rc" -ne 0 ]]; then
    LOOKUP_STATUS="error"
    LOOKUP_ERROR="workspace_list_failed:$rc"
    return 0
  fi
}

lookup_template_list() {
  local rc=0
  LOOKUP_RAW=""
  lookup_reset
  LOOKUP_RAW="$(coder_timed "${CODER_TIMEOUT_SEC:-180}" "template list" templates list --output json 2>/dev/null)" || rc=$?
  if [[ "$rc" -ne 0 ]]; then
    LOOKUP_STATUS="error"
    LOOKUP_ERROR="template_list_failed:$rc"
    return 0
  fi
}

lookup_workspace_by_name() {
  lookup_workspace_list
  [[ "$LOOKUP_STATUS" == "error" ]] && return 0
  lookup_parse workspace --name "$1" "$LOOKUP_RAW"
}

lookup_workspace_by_id() {
  lookup_workspace_list
  [[ "$LOOKUP_STATUS" == "error" ]] && return 0
  lookup_parse workspace --id "$1" "$LOOKUP_RAW"
}

lookup_template_by_name() {
  lookup_template_list
  [[ "$LOOKUP_STATUS" == "error" ]] && return 0
  lookup_parse template --name "$1" "$LOOKUP_RAW"
}

lookup_template_by_id() {
  lookup_template_list
  [[ "$LOOKUP_STATUS" == "error" ]] && return 0
  lookup_parse template --id "$1" "$LOOKUP_RAW"
}

coder_identity() {
  local raw rc=0
  raw="$(coder_timed "${CODER_TIMEOUT_SEC:-180}" "coder identity" whoami --output json 2>/dev/null)" || rc=$?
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
