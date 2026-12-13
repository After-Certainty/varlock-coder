#!/usr/bin/env bash
# Destroy only resources whose recorded IDs still match the live Coder objects.
# Unknown lookup state is a failure. The recovery manifest is retained.
set -euo pipefail

HARNESS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CODER_BIN="${CODER_BIN:-coder}"
RUN_DIR="${RUN_DIR:?RUN_DIR is required}"
OWNED_FILE="${OWNED_FILE:-$RUN_DIR/owned-resources.env}"
LOOKUP_PY="${LOOKUP_PY:-$HARNESS_DIR/lookup.py}"
PROTECTED_TEMPLATE_NAME="gcp-development"
PROTECTED_WORKSPACE_NAME="gcp-dev"

# shellcheck source=lookup.sh
source "$HARNESS_DIR/lookup.sh"

say() { printf 'v2-cleanup: %s\n' "$*"; }
die() { printf 'v2-cleanup: ERROR: %s\n' "$*" >&2; exit 1; }

owned_get() {
  local key="$1"
  grep "^${key}=" "$OWNED_FILE" | tail -1 | cut -d= -f2- || true
}

require_lookup_name() {
  local kind="$1"
  local name="$2"
  if [[ "$kind" == workspace ]]; then
    lookup_workspace_by_name "$name"
  else
    lookup_template_by_name "$name"
  fi
  if [[ "$LOOKUP_STATUS" == "error" ]]; then
    die "$kind lookup failed for $name: $LOOKUP_ERROR"
  fi
}

require_lookup_id() {
  local kind="$1"
  local resource_id="$2"
  if [[ "$kind" == workspace ]]; then
    lookup_workspace_by_id "$resource_id"
  else
    lookup_template_by_id "$resource_id"
  fi
  if [[ "$LOOKUP_STATUS" == "error" ]]; then
    die "$kind ID lookup failed for $resource_id: $LOOKUP_ERROR"
  fi
}

[[ -f "$OWNED_FILE" ]] || die "owned-resources manifest missing: $OWNED_FILE"
[[ -f "$LOOKUP_PY" ]] || die "lookup helper missing: $LOOKUP_PY"

TEMPLATE_NAME="$(owned_get TEMPLATE_NAME)"
WS_NAME="$(owned_get WORKSPACE_NAME)"
TEMPLATE_ID="$(owned_get TEMPLATE_ID)"
WS_ID="$(owned_get WORKSPACE_ID)"
OWNER_USER_ID="$(owned_get OWNER_USER_ID)"
CODER_URL="$(owned_get CODER_URL)"
TEMPLATE_AMBIGUOUS="$(owned_get TEMPLATE_CREATE_AMBIGUOUS)"
WORKSPACE_AMBIGUOUS="$(owned_get WORKSPACE_CREATE_AMBIGUOUS)"

identity="$(coder_identity)" || die "coder identity lookup failed; retaining recovery manifest"
live_owner="$(printf '%s' "$identity" | cut -f1)"
live_url="$(printf '%s' "$identity" | cut -f3)"
if [[ -n "$OWNER_USER_ID" && "$live_owner" != "$OWNER_USER_ID" ]]; then
  die "cleanup owner does not match the recorded deployment owner"
fi
if [[ -n "$CODER_URL" && "$live_url" != "$CODER_URL" ]]; then
  die "cleanup deployment URL does not match the recorded deployment"
fi

if [[ "$WORKSPACE_AMBIGUOUS" == "1" || "$TEMPLATE_AMBIGUOUS" == "1" ]]; then
  die "create result is ambiguous; refusing delete and retaining recovery manifest"
fi

if [[ -n "$WS_NAME" ]]; then
  [[ "$WS_NAME" != "$PROTECTED_WORKSPACE_NAME" ]] || die "refusing to delete protected workspace gcp-dev"
  [[ "$WS_NAME" == v2c-* ]] || die "refusing to delete workspace outside v2c-* ownership: $WS_NAME"
  if [[ -z "$WS_ID" ]]; then
    require_lookup_name workspace "$WS_NAME"
    if [[ "$LOOKUP_STATUS" == "found" ]]; then
      die "workspace $WS_NAME exists without a recorded ID from this run; refusing delete"
    fi
    say "workspace was not created by this run: $WS_NAME"
  else
    require_lookup_id workspace "$WS_ID"
    if [[ "$LOOKUP_STATUS" == "absent" ]]; then
      require_lookup_name workspace "$WS_NAME"
      if [[ "$LOOKUP_STATUS" == "found" ]]; then
        die "workspace name $WS_NAME is occupied by a different ID; refusing delete"
      fi
      say "owned workspace already absent: $WS_NAME ($WS_ID)"
    elif [[ "$LOOKUP_NAME" != "$WS_NAME" ]]; then
      die "workspace $WS_ID was renamed from $WS_NAME to $LOOKUP_NAME; refusing delete"
    elif [[ -n "$OWNER_USER_ID" && -n "$LOOKUP_OWNER_ID" && "$LOOKUP_OWNER_ID" != "$OWNER_USER_ID" ]]; then
      die "workspace owner mismatch for $WS_NAME; refusing delete"
    else
      say "deleting workspace $WS_NAME id=$WS_ID"
      coder_timed "${CLEANUP_TIMEOUT_SEC:-${CODER_TIMEOUT_SEC:-300}}" "workspace delete" delete "$WS_NAME" --yes \
        || die "workspace delete failed: $WS_NAME"
      require_lookup_id workspace "$WS_ID"
      if [[ "$LOOKUP_STATUS" == "found" ]]; then
        die "workspace still present after delete: $WS_ID"
      fi
      say "owned workspace gone: $WS_NAME"
    fi
  fi
fi

if [[ -n "$TEMPLATE_NAME" ]]; then
  [[ "$TEMPLATE_NAME" != "$PROTECTED_TEMPLATE_NAME" ]] || die "refusing to delete protected template gcp-development"
  [[ "$TEMPLATE_NAME" == v2c-* ]] || die "refusing to delete template outside v2c-* ownership: $TEMPLATE_NAME"
  if [[ -z "$TEMPLATE_ID" ]]; then
    require_lookup_name template "$TEMPLATE_NAME"
    if [[ "$LOOKUP_STATUS" == "found" ]]; then
      die "template $TEMPLATE_NAME exists without a recorded ID from this run; refusing delete"
    fi
    say "template was not created by this run: $TEMPLATE_NAME"
  else
    require_lookup_id template "$TEMPLATE_ID"
    if [[ "$LOOKUP_STATUS" == "absent" ]]; then
      require_lookup_name template "$TEMPLATE_NAME"
      if [[ "$LOOKUP_STATUS" == "found" ]]; then
        die "template name $TEMPLATE_NAME is occupied by a different ID; refusing delete"
      fi
      say "owned template already absent: $TEMPLATE_NAME ($TEMPLATE_ID)"
    elif [[ "$LOOKUP_NAME" != "$TEMPLATE_NAME" ]]; then
      die "template $TEMPLATE_ID was renamed from $TEMPLATE_NAME to $LOOKUP_NAME; refusing delete"
    elif [[ -n "$OWNER_USER_ID" && -n "$LOOKUP_OWNER_ID" && "$LOOKUP_OWNER_ID" != "$OWNER_USER_ID" ]]; then
      die "template creator mismatch for $TEMPLATE_NAME; refusing delete"
    else
      say "deleting template $TEMPLATE_NAME id=$TEMPLATE_ID"
      coder_timed "${CLEANUP_TIMEOUT_SEC:-${CODER_TIMEOUT_SEC:-300}}" "template delete" templates delete "$TEMPLATE_NAME" --yes \
        || die "template delete failed: $TEMPLATE_NAME"
      require_lookup_id template "$TEMPLATE_ID"
      if [[ "$LOOKUP_STATUS" == "found" ]]; then
        die "template still present after delete: $TEMPLATE_ID"
      fi
      say "owned template gone: $TEMPLATE_NAME"
    fi
  fi
fi

require_lookup_name workspace "$PROTECTED_WORKSPACE_NAME"
if [[ "$LOOKUP_STATUS" != "found" ]]; then
  die "protected workspace gcp-dev is missing after cleanup"
fi
require_lookup_name template "$PROTECTED_TEMPLATE_NAME"
if [[ "$LOOKUP_STATUS" != "found" ]]; then
  die "protected template gcp-development is missing after cleanup"
fi

say "cleanup finished"
