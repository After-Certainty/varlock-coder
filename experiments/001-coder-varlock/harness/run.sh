#!/usr/bin/env bash
# Live V1 harness. Requires explicit operator approval and an authenticated
# Coder CLI on a host outside the protected gcp-dev workspace.
set -euo pipefail

HARNESS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
EXP_DIR="$(cd "$HARNESS_DIR/.." && pwd)"
REPO_ROOT="$(cd "$EXP_DIR/../.." && pwd)"
TEMPLATE_SRC="${TEMPLATE_SRC:-$REPO_ROOT/templates/v1-coder-varlock}"
RUNS_ROOT="${RUNS_ROOT:-$EXP_DIR/runs}"
EVIDENCE_DIR="${EVIDENCE_DIR:-$EXP_DIR/evidence}"
CODER_BIN="${CODER_BIN:-coder}"
NAME_PREFIX="v1c"
PROTECTED_TEMPLATE_NAME="gcp-development"
PROTECTED_WORKSPACE_NAME="gcp-dev"
DOGFOOD_PROJECT_ID="${DOGFOOD_PROJECT_ID:-after-certainty}"
DOGFOOD_WORKSPACE_SA="${DOGFOOD_WORKSPACE_SA:-pade-coder-workspace@after-certainty.iam.gserviceaccount.com}"

say() { printf 'v1-harness: %s\n' "$*"; }
die() { printf 'v1-harness: ERROR: %s\n' "$*" >&2; exit 1; }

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

if [[ "${VARLOCK_CODER_V1_LIVE:-}" != "1" ]]; then
  die "refusing live run without VARLOCK_CODER_V1_LIVE=1"
fi
if [[ "${CODER:-}" == "true" && "${CODER_WORKSPACE_NAME:-}" == "$PROTECTED_WORKSPACE_NAME" ]]; then
  die "refusing to run the live harness from protected workspace gcp-dev"
fi
if [[ -z "${VARLOCK_V1_GITHUB_TOKEN:-}" ]]; then
  die "VARLOCK_V1_GITHUB_TOKEN must be set to a disposable GitHub token"
fi

require_cmd "$CODER_BIN"
require_cmd python3
require_cmd rsync
require_cmd tar

who="$("$CODER_BIN" whoami 2>&1)" || die "coder whoami failed; authenticate first"
printf '%s\n' "$who" | grep -qi 'authenticated' || die "coder does not appear authenticated"

stamp="$(date -u +%Y%m%d%H%M%S)"
rand="$(python3 -c 'import secrets; print(secrets.token_hex(3))')"
RUN_ID="${RUN_ID:-${stamp}-${rand}}"
TEMPLATE_NAME="${TEMPLATE_NAME:-${NAME_PREFIX}-${stamp}-${rand}}"
WS_NAME="${WS_NAME:-${NAME_PREFIX}w-${stamp}-${rand}}"
refuse_protected_name template "$TEMPLATE_NAME"
refuse_protected_name workspace "$WS_NAME"

RUN_DIR="$RUNS_ROOT/$RUN_ID"
mkdir -p "$RUNS_ROOT" "$EVIDENCE_DIR"
mkdir "$RUN_DIR" || die "run directory already exists: $RUN_DIR"
STAGE_DIR="$RUN_DIR/stage"
OWNED_FILE="$RUN_DIR/owned-resources.env"
umask 077
{
  echo "RUN_ID=$RUN_ID"
  echo "TEMPLATE_NAME=$TEMPLATE_NAME"
  echo "WORKSPACE_NAME=$WS_NAME"
} >"$OWNED_FILE"

cleanup() {
  local status=$?
  if [[ -x "$HARNESS_DIR/cleanup.sh" ]]; then
    RUN_DIR="$RUN_DIR" OWNED_FILE="$OWNED_FILE" CODER_BIN="$CODER_BIN" \
      "$HARNESS_DIR/cleanup.sh" || status=1
  fi
  exit "$status"
}
trap cleanup EXIT INT TERM

rsync -a --exclude '.terraform' --exclude '.terraform.lock.hcl' "$TEMPLATE_SRC/" "$STAGE_DIR/"

vars_file="$RUN_DIR/template-vars.yaml"
cat >"$vars_file" <<EOF
project_id: ${DOGFOOD_PROJECT_ID}
workspace_service_account: ${DOGFOOD_WORKSPACE_SA}
enable_public_ip: false
EOF

say "creating isolated template $TEMPLATE_NAME"
"$CODER_BIN" templates create "$TEMPLATE_NAME" \
  --directory "$STAGE_DIR" \
  --variables-file "$vars_file" \
  --default-ttl 2h \
  --yes

say "creating isolated workspace $WS_NAME"
"$CODER_BIN" create "$WS_NAME" --template "$TEMPLATE_NAME" --yes

say "waiting for workspace agent"
"$CODER_BIN" ssh "$WS_NAME" -- true

remote_dir="/tmp/varlock-coder-v1-$RUN_ID"
"$CODER_BIN" ssh "$WS_NAME" -- "mkdir -p '$remote_dir'"
tar -C "$EXP_DIR" -cf - .env.schema workload/github-user.sh \
  | "$CODER_BIN" ssh "$WS_NAME" -- "tar -C '$remote_dir' -xf -"

# Pass the disposable token on stdin so it is not written into the evidence
# log or a remote argv that the harness records.
{
  printf 'export GITHUB_TOKEN=%q\n' "$VARLOCK_V1_GITHUB_TOKEN"
  cat <<'REMOTE'
set -euo pipefail
cd "$1"
echo "os=$(. /etc/os-release && printf '%s %s' "$NAME" "$VERSION_ID")"
echo "arch=$(uname -m)"
echo "varlock=$(varlock --version)"
echo "proxy-rules-begin"
varlock proxy rules
echo "proxy-rules-end"
varlock proxy run -- "$PWD/workload/github-user.sh"
REMOTE
} | "$CODER_BIN" ssh "$WS_NAME" -- "bash -s -- '$remote_dir'" \
  | tee "$RUN_DIR/proxy-exercise.log"

if grep -F "$VARLOCK_V1_GITHUB_TOKEN" "$RUN_DIR/proxy-exercise.log" >/dev/null; then
  die "sanitized log contains the disposable token; refusing to keep evidence"
fi

say "stopping workspace $WS_NAME"
"$CODER_BIN" stop "$WS_NAME" --yes
say "starting workspace $WS_NAME"
"$CODER_BIN" start "$WS_NAME" --yes
"$CODER_BIN" ssh "$WS_NAME" -- "varlock --version"

evidence_file="$EVIDENCE_DIR/RUN-${RUN_ID}.md"
{
  echo "# Experiment 001 live run"
  echo
  echo "- Run ID: \`$RUN_ID\`"
  echo "- Template: \`$TEMPLATE_NAME\`"
  echo "- Workspace: \`$WS_NAME\`"
  echo "- Isolation claim: none. V1 records compatibility only."
  echo "- Sanitized proxy exercise:"
  echo
  echo '```'
  cat "$RUN_DIR/proxy-exercise.log"
  echo '```'
} >"$evidence_file"

say "wrote sanitized evidence to $evidence_file"
say "cleanup will destroy experiment-owned workspace and template"
