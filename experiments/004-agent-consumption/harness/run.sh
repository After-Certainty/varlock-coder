#!/usr/bin/env bash
# Live V4 harness. Requires explicit operator approval and an authenticated
# Coder CLI on a host outside the protected gcp-dev workspace.
set -euo pipefail

HARNESS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
EXP_DIR="$(cd "$HARNESS_DIR/.." && pwd)"
REPO_ROOT="$(cd "$EXP_DIR/../.." && pwd)"
TEMPLATE_SRC="${TEMPLATE_SRC:-$REPO_ROOT/templates/v4-agent-consumption}"
RUNS_ROOT="${RUNS_ROOT:-$EXP_DIR/runs}"
EVIDENCE_DIR="${EVIDENCE_DIR:-$EXP_DIR/evidence}"
CODER_BIN="${CODER_BIN:-coder}"
CURL_BIN="${CURL_BIN:-curl}"
LOOKUP_PY="${LOOKUP_PY:-$HARNESS_DIR/lookup.py}"
SCAN_PY="${SCAN_PY:-$HARNESS_DIR/scan.py}"
NAME_PREFIX="v4c"
PROTECTED_TEMPLATE_NAME="gcp-development"
PROTECTED_WORKSPACE_NAME="gcp-dev"
DOGFOOD_PROJECT_ID="${DOGFOOD_PROJECT_ID:-after-certainty}"
DOGFOOD_WORKSPACE_SA="${DOGFOOD_WORKSPACE_SA:-pade-coder-workspace@after-certainty.iam.gserviceaccount.com}"
# This dogfood project has no Cloud NAT. Match the demonstrated GCE egress path.
ENABLE_PUBLIC_IP="${ENABLE_PUBLIC_IP:-true}"
EVIDENCE_FILE=""
BOUNDARY_RAN=0
CLEANUP_STARTED=0
INTERRUPT_STATUS=0
RUN_DIR=""
OWNED_FILE=""

# shellcheck source=lookup.sh
source "$HARNESS_DIR/lookup.sh"

CODER_TIMEOUT_PY="${CODER_TIMEOUT_PY:-$EXP_DIR/workload/run_timeout.py}"
CODER_TIMEOUT_SEC="${CODER_TIMEOUT_SEC:-180}"
CREATE_TIMEOUT_SEC="${CREATE_TIMEOUT_SEC:-900}"
SSH_TIMEOUT_SEC="${SSH_TIMEOUT_SEC:-300}"
BOUNDARY_TIMEOUT_SEC="${BOUNDARY_TIMEOUT_SEC:-1800}"
CLEANUP_TIMEOUT_SEC="${CLEANUP_TIMEOUT_SEC:-300}"
export CODER_TIMEOUT_PY CODER_TIMEOUT_SEC CLEANUP_TIMEOUT_SEC

say() { printf 'v4-harness: %s\n' "$*"; }
die() { printf 'v4-harness: ERROR: %s\n' "$*" >&2; exit 1; }

require_cmd() {
  command -v "$1" >/dev/null 2>&1 || die "required command not found: $1"
}

refuse_protected_name() {
  local kind="$1"
  local name="$2"
  if [[ "$kind" == template && "$name" == "$PROTECTED_TEMPLATE_NAME" ]]; then
    die "refusing protected template: $name"
  fi
  if [[ "$kind" == workspace && "$name" == "$PROTECTED_WORKSPACE_NAME" ]]; then
    die "refusing protected workspace: $name"
  fi
  [[ "$name" == ${NAME_PREFIX}-* ]] || die "refusing $kind outside ${NAME_PREFIX}-* ownership: $name"
  ((${#name} <= 32)) || die "$kind name exceeds Coder's 32-character limit: $name"
}

owned_set() {
  local key="$1"
  local value="$2"
  local tmp
  umask 077
  tmp="$(mktemp "$RUN_DIR/owned.XXXXXX")"
  if [[ -f "$OWNED_FILE" ]]; then
    grep -v "^${key}=" "$OWNED_FILE" >"$tmp" || true
  else
    : >"$tmp"
  fi
  printf '%s=%s\n' "$key" "$value" >>"$tmp"
  mv "$tmp" "$OWNED_FILE"
}

owned_get() {
  local key="$1"
  grep "^${key}=" "$OWNED_FILE" | tail -1 | cut -d= -f2- || true
}

require_absent_name() {
  local kind="$1"
  local name="$2"
  if [[ "$kind" == workspace ]]; then
    lookup_workspace_by_name "$name"
  else
    lookup_template_by_name "$name"
  fi
  if [[ "$LOOKUP_STATUS" == "error" ]]; then
    die "$kind preflight lookup failed for $name: $LOOKUP_ERROR"
  fi
  if [[ "$LOOKUP_STATUS" == "found" ]]; then
    die "refusing $kind name collision: $name"
  fi
  [[ "$LOOKUP_STATUS" == "absent" ]] || die "$kind preflight did not confirm absence: $name"
}

scan_one_secret() {
  local path="$1"
  local secret="$2"
  local parsed rc=0
  if [[ -z "$secret" ]]; then
    printf 'clean'
    return 0
  fi
  parsed="$(SCAN_SECRET="$secret" python3 "$SCAN_PY" "$path")" || rc=$?
  case "$parsed" in
    clean)
      if [[ "$rc" -eq 0 ]]; then
        printf 'clean'
      else
        printf 'error'
      fi
      ;;
    match)
      printf 'match'
      ;;
    *)
      printf 'error'
      ;;
  esac
}

scan_secret_file() {
  local path="$1"
  local github_status cursor_status
  SCAN_STATUS="error"
  if [[ -z "${VARLOCK_V4_GITHUB_TOKEN:-}" && -z "${VARLOCK_V4_CURSOR_API_KEY:-}" ]]; then
    SCAN_STATUS="clean"
    return 0
  fi
  if [[ ! -f "$path" ]]; then
    SCAN_STATUS="error"
    return 0
  fi
  github_status="$(scan_one_secret "$path" "${VARLOCK_V4_GITHUB_TOKEN:-}")"
  cursor_status="$(scan_one_secret "$path" "${VARLOCK_V4_CURSOR_API_KEY:-}")"
  if [[ "$github_status" == "match" || "$cursor_status" == "match" ]]; then
    SCAN_STATUS="match"
  elif [[ "$github_status" == "clean" && "$cursor_status" == "clean" ]]; then
    SCAN_STATUS="clean"
  else
    SCAN_STATUS="error"
  fi
}

require_clean_output() {
  local path="$1"
  local label="$2"
  scan_secret_file "$path"
  case "$SCAN_STATUS" in
    clean)
      return 0
      ;;
    match)
      rm -f "$path" "$RUN_DIR"/*.raw
      die "$label contained a disposable credential; raw logs were removed"
      ;;
    *)
      rm -f "$path" "$RUN_DIR"/*.raw
      die "$label secret scan failed; raw logs were removed without display"
      ;;
  esac
}

scrub_sensitive_files() {
  local path
  if [[ -n "$RUN_DIR" && -d "$RUN_DIR" ]]; then
    rm -f "$RUN_DIR"/*.raw "$RUN_DIR"/boundary-exercise.raw
  fi
  if [[ -n "${VARLOCK_V4_GITHUB_TOKEN:-}" || -n "${VARLOCK_V4_CURSOR_API_KEY:-}" ]]; then
    for path in \
      "${RUN_DIR:+$RUN_DIR/boundary-exercise.log}" \
      "${RUN_DIR:+$RUN_DIR/template-exercise.log}" \
      "$EVIDENCE_FILE"
    do
      [[ -n "$path" && -f "$path" ]] || continue
      scan_secret_file "$path"
      if [[ "$SCAN_STATUS" != "clean" ]]; then
        rm -f "$path"
      fi
    done
  fi
}

publish_log() {
  local path="$1"
  require_clean_output "$path" "captured output"
  cat "$path"
}

capture_to() {
  local path="$1"
  shift
  umask 077
  set +e
  "$@" >"$path" 2>&1
  local rc=$?
  set -e
  chmod 600 "$path" || true
  return "$rc"
}

github_preflight() {
  local hdr body code
  umask 077
  hdr="$(mktemp)"
  body="$(mktemp)"
  {
    printf 'Accept: application/vnd.github+json\n'
    printf 'Authorization: Bearer %s\n' "$VARLOCK_V4_GITHUB_TOKEN"
    printf 'X-GitHub-Api-Version: 2022-11-28\n'
    printf 'User-Agent: varlock-coder-v4\n'
  } >"$hdr"
  chmod 600 "$hdr" "$body"
  # --disable must be first so ambient curlrc cannot redirect or weaken the check.
  code="$("$CURL_BIN" --disable --silent --show-error --max-time 20 --output "$body" --write-out '%{http_code}' \
    --header @"$hdr" https://api.github.com/user || true)"
  rm -f "$hdr" "$body"
  [[ "$code" == "200" ]] || die "disposable GitHub token failed GitHub /user with HTTP ${code}"
}

on_signal() {
  INTERRUPT_STATUS="$1"
  exit "$INTERRUPT_STATUS"
}

cleanup() {
  local status=$?
  if [[ "$CLEANUP_STARTED" -eq 1 ]]; then
    exit "$status"
  fi
  CLEANUP_STARTED=1
  trap - EXIT INT TERM
  if [[ "$INTERRUPT_STATUS" -ne 0 ]]; then
    status="$INTERRUPT_STATUS"
  fi
  if [[ -n "$OWNED_FILE" && -f "$OWNED_FILE" && -x "$HARNESS_DIR/cleanup.sh" ]]; then
    if RUN_DIR="$RUN_DIR" OWNED_FILE="$OWNED_FILE" CODER_BIN="$CODER_BIN" LOOKUP_PY="$LOOKUP_PY" \
      "$HARNESS_DIR/cleanup.sh"; then
      if [[ -n "$EVIDENCE_FILE" && -f "$EVIDENCE_FILE" ]]; then
        {
          echo
          echo "- Cleanup: experiment-owned workspace and template destroyed"
          echo "- Protected resources retained: workspace \`$PROTECTED_WORKSPACE_NAME\`, template \`$PROTECTED_TEMPLATE_NAME\`"
        } >>"$EVIDENCE_FILE"
      fi
    else
      status=1
      if [[ "$INTERRUPT_STATUS" -ne 0 ]]; then
        status="$INTERRUPT_STATUS"
      fi
      if [[ -n "$EVIDENCE_FILE" && -f "$EVIDENCE_FILE" ]]; then
        {
          echo
          echo "- Cleanup: FAILED; inspect owned-resources manifest before retrying"
        } >>"$EVIDENCE_FILE"
      fi
    fi
  fi
  scrub_sensitive_files
  if [[ "$INTERRUPT_STATUS" -ne 0 && "$status" -eq 0 ]]; then
    status="$INTERRUPT_STATUS"
  fi
  exit "$status"
}

if [[ "${VARLOCK_CODER_V4_LIVE:-}" != "1" ]]; then
  die "refusing live run without VARLOCK_CODER_V4_LIVE=1"
fi
if [[ "${CODER:-}" == "true" && "${CODER_WORKSPACE_NAME:-}" == "$PROTECTED_WORKSPACE_NAME" ]]; then
  die "refusing to run the live harness from protected workspace gcp-dev"
fi
if [[ "$(hostname -s 2>/dev/null || hostname)" == "$PROTECTED_WORKSPACE_NAME" ]]; then
  die "refusing to run the live harness from protected workspace gcp-dev"
fi

require_cmd "$CODER_BIN"
require_cmd python3
require_cmd rsync
require_cmd tar
[[ -f "$LOOKUP_PY" ]] || die "lookup helper missing: $LOOKUP_PY"
[[ -f "$SCAN_PY" ]] || die "secret scanner missing: $SCAN_PY"
[[ -f "$CODER_TIMEOUT_PY" ]] || die "timeout helper missing: $CODER_TIMEOUT_PY"

who="$(coder_timed "$CODER_TIMEOUT_SEC" "coder whoami" whoami 2>&1)" || die "coder whoami failed; authenticate first"
printf '%s\n' "$who" | grep -qi 'authenticated' || die "coder does not appear authenticated"
identity="$(coder_identity)" || die "coder whoami JSON identity is unavailable"
OWNER_USER_ID="$(printf '%s' "$identity" | cut -f1)"
OWNER_USERNAME="$(printf '%s' "$identity" | cut -f2)"
CODER_URL="$(printf '%s' "$identity" | cut -f3)"

# Check the disposable GitHub token before creating any Coder or GCE resource.
# The Cursor key is required for the live agent exercise and is never printed.
if [[ -n "${VARLOCK_V4_GITHUB_TOKEN:-}" && -z "${VARLOCK_V4_CURSOR_API_KEY:-}" ]]; then
  die "refusing live agent exercise without disposable VARLOCK_V4_CURSOR_API_KEY"
fi
if [[ -n "${VARLOCK_V4_CURSOR_API_KEY:-}" && -z "${VARLOCK_V4_GITHUB_TOKEN:-}" ]]; then
  die "refusing live agent exercise without disposable VARLOCK_V4_GITHUB_TOKEN"
fi
if [[ -n "${VARLOCK_V4_GITHUB_TOKEN:-}" ]]; then
  require_cmd "$CURL_BIN"
  say "checking disposable GitHub token against /user"
  github_preflight
fi

stamp="$(date -u +%Y%m%d%H%M%S)"
rand="$(python3 -c 'import secrets; print(secrets.token_hex(3))')"
RUN_ID="${RUN_ID:-${stamp}-${rand}}"
TEMPLATE_NAME="${TEMPLATE_NAME:-${NAME_PREFIX}-${stamp}-${rand}}"
WS_NAME="${WS_NAME:-${NAME_PREFIX}-w-${stamp}-${rand}}"
refuse_protected_name template "$TEMPLATE_NAME"
refuse_protected_name workspace "$WS_NAME"
require_absent_name template "$TEMPLATE_NAME"
require_absent_name workspace "$WS_NAME"

RUN_DIR="$RUNS_ROOT/$RUN_ID"
mkdir -p "$RUNS_ROOT" "$EVIDENCE_DIR"
mkdir "$RUN_DIR" || die "run directory already exists: $RUN_DIR"
STAGE_DIR="$RUN_DIR/stage"
OWNED_FILE="$RUN_DIR/owned-resources.env"
umask 077
{
  echo "RUN_ID=$RUN_ID"
  echo "CODER_URL=$CODER_URL"
  echo "OWNER_USER_ID=$OWNER_USER_ID"
  echo "OWNER_USERNAME=$OWNER_USERNAME"
  echo "TEMPLATE_NAME=$TEMPLATE_NAME"
  echo "WORKSPACE_NAME=$WS_NAME"
  echo "TEMPLATE_ID="
  echo "WORKSPACE_ID="
  echo "TEMPLATE_CREATED=0"
  echo "WORKSPACE_CREATED=0"
  echo "TEMPLATE_CREATE_AMBIGUOUS=0"
  echo "WORKSPACE_CREATE_AMBIGUOUS=0"
} >"$OWNED_FILE"

trap 'on_signal 130' INT
trap 'on_signal 143' TERM
trap cleanup EXIT

# Keep the provider lockfile so the live template uses the validated pins.
rsync -a --exclude '.terraform' "$TEMPLATE_SRC/" "$STAGE_DIR/"

vars_file="$RUN_DIR/template-vars.yaml"
cat >"$vars_file" <<EOF
project_id: "${DOGFOOD_PROJECT_ID}"
workspace_service_account: "${DOGFOOD_WORKSPACE_SA}"
enable_public_ip: "${ENABLE_PUBLIC_IP}"
EOF

say "creating isolated template $TEMPLATE_NAME"
if ! coder_timed "$CREATE_TIMEOUT_SEC" "template create" templates create "$TEMPLATE_NAME" \
  --directory "$STAGE_DIR" \
  --variables-file "$vars_file" \
  --default-ttl 2h \
  --yes; then
  lookup_template_by_name "$TEMPLATE_NAME"
  if [[ "$LOOKUP_STATUS" != "absent" ]]; then
    owned_set TEMPLATE_CREATE_AMBIGUOUS 1
  fi
  die "template create failed: $TEMPLATE_NAME"
fi
lookup_template_by_name "$TEMPLATE_NAME"
if [[ "$LOOKUP_STATUS" != "found" ]]; then
  owned_set TEMPLATE_CREATE_AMBIGUOUS 1
  die "template create was not confirmed by ID lookup: $TEMPLATE_NAME"
fi
if [[ -n "$LOOKUP_OWNER_ID" && "$LOOKUP_OWNER_ID" != "$OWNER_USER_ID" ]]; then
  owned_set TEMPLATE_CREATE_AMBIGUOUS 1
  die "created template owner does not match the authenticated user"
fi
owned_set TEMPLATE_ID "$LOOKUP_ID"
owned_set TEMPLATE_CREATED 1
TEMPLATE_ID="$LOOKUP_ID"

say "creating isolated workspace $WS_NAME"
if ! coder_timed "$CREATE_TIMEOUT_SEC" "workspace create" create "$WS_NAME" \
  --template "$TEMPLATE_NAME" \
  --use-parameter-defaults \
  --parameter "gcp_region=us-central1-a" \
  --yes; then
  lookup_workspace_by_name "$WS_NAME"
  if [[ "$LOOKUP_STATUS" != "absent" ]]; then
    owned_set WORKSPACE_CREATE_AMBIGUOUS 1
  fi
  die "workspace create failed: $WS_NAME"
fi
lookup_workspace_by_name "$WS_NAME"
if [[ "$LOOKUP_STATUS" != "found" ]]; then
  owned_set WORKSPACE_CREATE_AMBIGUOUS 1
  die "workspace create was not confirmed by ID lookup: $WS_NAME"
fi
if [[ -n "$LOOKUP_OWNER_ID" && "$LOOKUP_OWNER_ID" != "$OWNER_USER_ID" ]]; then
  owned_set WORKSPACE_CREATE_AMBIGUOUS 1
  die "created workspace owner does not match the authenticated user"
fi
if [[ -n "$LOOKUP_TEMPLATE_ID" && "$LOOKUP_TEMPLATE_ID" != "$TEMPLATE_ID" ]]; then
  owned_set WORKSPACE_CREATE_AMBIGUOUS 1
  die "created workspace template ID does not match the owned template"
fi
owned_set WORKSPACE_ID "$LOOKUP_ID"
owned_set WORKSPACE_CREATED 1

say "waiting for workspace agent and pinned Varlock"
install_wait_log="$RUN_DIR/install-wait.raw"
if ! capture_to "$install_wait_log" coder_timed "$SSH_TIMEOUT_SEC" "workspace ssh" ssh "$WS_NAME" -- true; then
  publish_log "$install_wait_log"
  rm -f "$install_wait_log"
  die "workspace agent did not become reachable"
fi
publish_log "$install_wait_log"
rm -f "$install_wait_log"

remote_dir="/tmp/varlock-coder-v4-$RUN_ID"
coder_timed "$SSH_TIMEOUT_SEC" "workspace mkdir" ssh "$WS_NAME" -- "mkdir -p '$remote_dir'"
tar -C "$EXP_DIR" -cf - .env.schema workload \
  | coder_timed "$SSH_TIMEOUT_SEC" "workspace upload" ssh "$WS_NAME" -- "tar -C '$remote_dir' -xf - && chmod +x '$remote_dir'/workload/*.sh '$remote_dir'/workload/*.py"

install_log="$RUN_DIR/template-exercise.log"
install_raw="$RUN_DIR/template-exercise.raw"
umask 077
set +e
{
  echo "host=$(hostname)"
  echo "coder_workspace_name=${CODER_WORKSPACE_NAME:-unset}"
  coder_timed "$SSH_TIMEOUT_SEC" "workspace inventory" ssh "$WS_NAME" -- "bash -s -- '$remote_dir'" <<'REMOTE'
set -euo pipefail
cd "$1"
echo "os=$(. /etc/os-release && printf '%s %s' "$NAME" "$VERSION_ID")"
echo "arch=$(uname -m)"
echo "varlock=$(varlock --version)"
echo "varlock_path=$(command -v varlock)"
bash workload/inventory.sh
REMOTE
} >"$install_raw" 2>&1
install_rc=$?
set -e
chmod 600 "$install_raw" || true
require_clean_output "$install_raw" "captured install output"
mv "$install_raw" "$install_log"
cat "$install_log"
[[ "$install_rc" -eq 0 ]] || die "workspace install exercise failed"

grep -q 'Debian' "$install_log" || die "workspace OS is not Debian"
grep -Eq 'arch=(x86_64|amd64)' "$install_log" || die "workspace arch is not x86_64"
grep -Eq 'varlock=.*1\.26\.0' "$install_log" || die "workspace did not report Varlock 1.26.0"
grep -q 'inventory-begin' "$install_log" || die "workspace inventory did not run"
grep -q 'inventory-end' "$install_log" || die "workspace inventory did not finish"

boundary_rc=0
if [[ -n "${VARLOCK_V4_GITHUB_TOKEN:-}" && -n "${VARLOCK_V4_CURSOR_API_KEY:-}" ]]; then
  # Pass the disposable credentials on stdin so they are not written into the
  # evidence log or a remote argv that the harness records. Capture privately
  # first. Never print the values.
  boundary_raw="$RUN_DIR/boundary-exercise.raw"
  umask 077
  set +e
  {
    printf 'export GITHUB_TOKEN=%q\n' "$VARLOCK_V4_GITHUB_TOKEN"
    printf 'export CURSOR_API_KEY=%q\n' "$VARLOCK_V4_CURSOR_API_KEY"
    cat <<'REMOTE'
set -euo pipefail
cd "$1"
echo "proxy-rules-begin"
varlock proxy rules
echo "proxy-rules-end"
bash workload/run-boundary.sh "$PWD"
REMOTE
  } | coder_timed "$BOUNDARY_TIMEOUT_SEC" "boundary exercise" ssh "$WS_NAME" -- "bash -s -- '$remote_dir'" >"$boundary_raw" 2>&1
  boundary_rc=${PIPESTATUS[1]}
  set -e
  chmod 600 "$boundary_raw" || true
  require_clean_output "$boundary_raw" "captured boundary output"
  mv "$boundary_raw" "$RUN_DIR/boundary-exercise.log"
  cat "$RUN_DIR/boundary-exercise.log"
else
  say "disposable V4 GitHub or Cursor credentials are unset; recording template inventory only"
fi

if [[ -n "${VARLOCK_V4_GITHUB_TOKEN:-}" && -n "${VARLOCK_V4_CURSOR_API_KEY:-}" ]]; then
  if [[ "$boundary_rc" -eq 0 ]] \
    && grep -q 'selected=docker' "$RUN_DIR/boundary-exercise.log" \
    && grep -q 'boundary=docker' "$RUN_DIR/boundary-exercise.log" \
    && grep -q 'docker_mediation=passed' "$RUN_DIR/boundary-exercise.log" \
    && grep -q 'relay_listener=verified' "$RUN_DIR/boundary-exercise.log" \
    && grep -q 'docker_inspect_guest=passed' "$RUN_DIR/boundary-exercise.log" \
    && grep -q 'outside_relay_tcp=rejected' "$RUN_DIR/boundary-exercise.log" \
    && grep -q 'unauthorized_control=rejected' "$RUN_DIR/boundary-exercise.log" \
    && grep -q 'loopback_control_without_token_http=403' "$RUN_DIR/boundary-exercise.log" \
    && grep -q 'guest-pass: unauthorized control request through the mediation channel was denied' "$RUN_DIR/boundary-exercise.log" \
    && grep -q 'relay_source=forwarder' "$RUN_DIR/boundary-exercise.log" \
    && ! grep -q 'outside_channel=offline-test' "$RUN_DIR/boundary-exercise.log" \
    && ! grep -q 'launcher_raw_github=offline-test' "$RUN_DIR/boundary-exercise.log" \
    && grep -q 'guest raw TCP to a known reachable GitHub address failed closed' "$RUN_DIR/boundary-exercise.log" \
    && grep -q 'guest raw TCP to the docker gateway relay failed closed' "$RUN_DIR/boundary-exercise.log" \
    && grep -q 'guest raw TCP to an unauthorized host-side service failed closed' "$RUN_DIR/boundary-exercise.log" \
    && grep -q 'github-user: HTTP 200' "$RUN_DIR/boundary-exercise.log" \
    && grep -q 'guest-pass: guest GITHUB_TOKEN is a Varlock placeholder' "$RUN_DIR/boundary-exercise.log" \
    && grep -q 'guest-pass: guest CURSOR_API_KEY is a Varlock placeholder' "$RUN_DIR/boundary-exercise.log" \
    && grep -q 'guest-pass: guest Cursor Agent matches the planned pin' "$RUN_DIR/boundary-exercise.log" \
    && grep -q 'github-agent-user:' "$RUN_DIR/boundary-exercise.log" \
    && grep -q 'github-agent-tool:' "$RUN_DIR/boundary-exercise.log" \
    && grep -q 'guest-pass: Cursor Agent completed authorized GitHub CLI user lookup through Varlock' "$RUN_DIR/boundary-exercise.log" \
    && grep -q 'agent_cli_invocation=gh-api-user' "$RUN_DIR/boundary-exercise.log" \
    && grep -q 'agent_cli_result=corroborated' "$RUN_DIR/boundary-exercise.log" \
    && grep -q 'cli_capture_path=launcher' "$RUN_DIR/boundary-exercise.log" \
    && grep -q 'agent_cli_process=observed' "$RUN_DIR/boundary-exercise.log" \
    && grep -q 'guest-pass: unauthorized GitHub CLI POST /user was rejected by proxy policy' "$RUN_DIR/boundary-exercise.log" \
    && grep -q 'guest-cli-denial: blocked-by-varlock-proxy' "$RUN_DIR/boundary-exercise.log" \
    && grep -q 'cli_output_scan=clean' "$RUN_DIR/boundary-exercise.log" \
    && grep -q 'cli_denial_reason=blocked-by-varlock-proxy' "$RUN_DIR/boundary-exercise.log" \
    && grep -q 'agent_output_scan=clean' "$RUN_DIR/boundary-exercise.log" \
    && grep -q 'guest-agent: PASSED' "$RUN_DIR/boundary-exercise.log" \
    && grep -q 'guest-cli: PASSED' "$RUN_DIR/boundary-exercise.log" \
    && grep -q 'guest-boundary: PASSED' "$RUN_DIR/boundary-exercise.log" \
    && grep -Eq 'Proxy session .* summary: req=[1-9][0-9]* matched=[1-9][0-9]* blocked=[1-9][0-9]*' "$RUN_DIR/boundary-exercise.log" \
    && ! grep -q 'selected=uid-iptables' "$RUN_DIR/boundary-exercise.log" \
    && ! grep -q 'proxy-audit:' "$RUN_DIR/boundary-exercise.log"; then
    BOUNDARY_RAN=1
  fi
fi

EVIDENCE_FILE="$EVIDENCE_DIR/RUN-${RUN_ID}.md"
{
  echo "# Experiment 004 live run"
  echo
  echo "- Run ID: \`$RUN_ID\`"
  echo "- Host: operator Coder CLI machine outside \`gcp-dev\`"
  echo "- Template: \`$TEMPLATE_NAME\`"
  echo "- Workspace: \`$WS_NAME\`"
  echo "- Public IP: \`$ENABLE_PUBLIC_IP\` (dogfood project has no Cloud NAT)"
  echo "- Intended boundary: confined guest; workspace login user is the trusted launcher"
  echo "- Intended agent: Cursor Agent CLI inside the confined guest"
  echo "- Intended CLI: GitHub CLI inside the confined guest"
  echo "- Agent claim: pending the recorded positive and negative guest agent results"
  echo "- Template exercise and inventory:"
  echo
  echo '```'
  cat "$install_log"
  echo '```'
  if [[ -f "$RUN_DIR/boundary-exercise.log" ]]; then
    echo
    echo "- Sanitized boundary exercise:"
    echo
    echo '```'
    cat "$RUN_DIR/boundary-exercise.log"
    echo '```'
  elif [[ -z "${VARLOCK_V4_GITHUB_TOKEN:-}" || -z "${VARLOCK_V4_CURSOR_API_KEY:-}" ]]; then
    echo
    echo "- Boundary exercise: not run. Disposable V4 GitHub or Cursor credentials were unset."
  fi
  if [[ "$BOUNDARY_RAN" -eq 1 ]]; then
    echo
    echo "- Agent result: Cursor Agent completed the authorized GitHub CLI lookup inside the confined guest, the GitHub credential remained unavailable to that guest, and the negative probes still held. Review residual risks, including model-key privilege if the live run recorded any."
  elif [[ -n "${VARLOCK_V4_GITHUB_TOKEN:-}" && -n "${VARLOCK_V4_CURSOR_API_KEY:-}" ]]; then
    echo
    echo "- Agent result: not demonstrated. A completed investigation is not AI agent consumption."
  fi
} >"$EVIDENCE_FILE"
chmod 600 "$EVIDENCE_FILE" || true
require_clean_output "$EVIDENCE_FILE" "evidence"

say "wrote sanitized evidence to $EVIDENCE_FILE"
if [[ -n "${VARLOCK_V4_GITHUB_TOKEN:-}" && -n "${VARLOCK_V4_CURSOR_API_KEY:-}" && "$BOUNDARY_RAN" -ne 1 ]]; then
  die "confined-guest agent probes did not pass"
fi
if [[ "$BOUNDARY_RAN" -ne 1 ]]; then
  die "template inventory recorded; isolation exercise still requires disposable VARLOCK_V4_GITHUB_TOKEN and VARLOCK_V4_CURSOR_API_KEY"
fi
say "cleanup will destroy experiment-owned workspace and template"
