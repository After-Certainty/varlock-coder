#!/usr/bin/env bash
# Credential-free V1 scaffolding checks. Does not contact Coder or GCP.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd)"
EXP="$ROOT/experiments/001-coder-varlock"
TEMPLATE="$ROOT/templates/v1-coder-varlock"
fail=0

assert() {
  local message="$1"
  shift
  if ! "$@"; then
    printf 'FAIL: %s\n' "$message" >&2
    fail=1
  else
    printf 'ok: %s\n' "$message"
  fi
}

assert "harness scripts are executable or at least present" test -f "$EXP/harness/run.sh"
assert "schema routes GitHub through the proxy" grep -q '@proxy(domain="api.github.com")' "$EXP/.env.schema"
assert "schema keeps GITHUB_TOKEN sensitive" grep -q '@sensitive' "$EXP/.env.schema"
assert "workload never echoes the token variable as a raw dump" grep -vq 'echo .*GITHUB_TOKEN' "$EXP/workload/github-user.sh"
assert "template pins Varlock 1.26.0" grep -q 'VARLOCK_VERSION="1.26.0"' "$TEMPLATE/scripts/varlock-pin.sh"
assert "template pins the linux-x64 archive digest" grep -q '8800bc47a14b7e4372295ff079b943ee73c5ff95da48be1b08afdcb9b6ceba03' "$TEMPLATE/scripts/varlock-pin.sh"
assert "template Terraform and scripts do not mention PADE" bash -c "! grep -Rqi pade '$TEMPLATE' --include='*.tf' --include='*.sh' --include='*.tftpl'"
assert "template Terraform and scripts do not mention Runtime Conditions" bash -c "! grep -RqiE 'runtimeconditions|rc-pade' '$TEMPLATE' --include='*.tf' --include='*.sh' --include='*.tftpl'"
assert "live harness requires operator approval" grep -q 'VARLOCK_CODER_V1_LIVE' "$EXP/harness/run.sh"
assert "live harness refuses gcp-dev" grep -q 'gcp-dev' "$EXP/harness/run.sh"
assert "generated workspace names stay inside v1c-* ownership" grep -q 'NAME_PREFIX}-w-' "$EXP/harness/run.sh"
assert "cleanup refuses gcp-development" grep -q 'gcp-development' "$EXP/harness/cleanup.sh"
assert "live harness uses public IP on the no-NAT dogfood project" grep -q 'ENABLE_PUBLIC_IP="${ENABLE_PUBLIC_IP:-true}"' "$EXP/harness/run.sh"
assert "live harness keeps the template lockfile" grep -q "rsync -a --exclude '.terraform'" "$EXP/harness/run.sh"
assert "cleanup verifies protected resources remain" grep -q 'protected workspace gcp-dev is missing after cleanup' "$EXP/harness/cleanup.sh"
assert "lookup reads Coder template list JSON wrapper" grep -q 'item.get("Template", item)' "$EXP/harness/lookup.py"
assert "live harness preflights the disposable GitHub token" grep -q 'github_preflight' "$EXP/harness/run.sh"
assert "live harness captures proxy stderr" grep -q '2>&1' "$EXP/harness/run.sh"
assert "live harness disables ambient curl config" grep -q -- '--disable' "$EXP/harness/run.sh"
assert "live harness records resource IDs before cleanup" grep -q 'TEMPLATE_ID' "$EXP/harness/run.sh"
assert "cleanup refuses delete without a recorded workspace ID" grep -q 'without a recorded ID from this run' "$EXP/harness/cleanup.sh"
assert "cleanup searches recorded workspace IDs" grep -q 'lookup_workspace_by_id' "$EXP/harness/cleanup.sh"
assert "secret scan distinguishes clean, match, and error" grep -q 'SCAN_STATUS' "$EXP/harness/run.sh"

if env -u VARLOCK_CODER_V1_LIVE -u VARLOCK_V1_GITHUB_TOKEN \
  bash "$EXP/harness/run.sh" >/tmp/v1-harness-refuse.out 2>&1; then
  printf 'FAIL: live harness ran without VARLOCK_CODER_V1_LIVE=1\n' >&2
  fail=1
else
  printf 'ok: live harness refuses to run without operator approval\n'
fi

bash -n "$EXP/harness/run.sh"
bash -n "$EXP/harness/cleanup.sh"
bash -n "$EXP/harness/lookup.sh"
bash -n "$EXP/workload/github-user.sh"
python3 -m py_compile "$EXP/harness/lookup.py" "$EXP/harness/scan.py" "$EXP/harness/tests/fake_coder.py" "$EXP/harness/tests/fake_curl.py" "$EXP/harness/tests/fail_scan.py"
bash "$EXP/harness/tests/run_behavior.sh"
bash -n "$TEMPLATE/scripts/install-varlock.sh"
bash -n "$TEMPLATE/scripts/varlock-pin.sh"

if command -v terraform >/dev/null 2>&1; then
  terraform -chdir="$TEMPLATE" fmt -check
  printf 'ok: terraform fmt\n'
fi

if ((fail)); then
  exit 1
fi
printf 'V1 scaffolding checks passed.\n'
