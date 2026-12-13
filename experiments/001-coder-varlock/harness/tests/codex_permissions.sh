#!/usr/bin/env bash
# Deterministic Codex permission provisioning checks for the V1 template.
set -euo pipefail

root="$(cd "$(dirname "$0")/../../../.." && pwd)"
script="$root/templates/v1-coder-varlock/scripts/codex-permissions.sh"
failures=0

fail() {
  printf 'FAIL: %s\n' "$*" >&2
  failures=$((failures + 1))
}

pass() {
  printf 'ok: %s\n' "$*"
}

file_digest() {
  python3 - "$1" << 'PY'
import hashlib, sys
print(hashlib.sha256(open(sys.argv[1], "rb").read()).hexdigest())
PY
}

mode_of() {
  python3 - "$1" << 'PY'
import os, sys
print(oct(os.stat(sys.argv[1]).st_mode & 0o777))
PY
}

assert_config() {
  local home="$1"
  local expect_network="$2"
  python3 - "$home" "$expect_network" << 'PY'
import sys
from pathlib import Path
home = Path(sys.argv[1])
expect_network = sys.argv[2] == "true"
text = (home / ".codex" / "config.toml").read_text()
needed = [
    'default_permissions = "gce-workspace"',
    'extends = ":workspace"',
    f'"{home}/src" = true',
    f"enabled = {'true' if expect_network else 'false'}",
    'approval_policy = "on-request"',
]
missing = [item for item in needed if item not in text]
if missing or "sandbox_mode" in text or "danger-full-access" in text:
    raise SystemExit("assertion failed")
PY
}

# shellcheck source=../../../../templates/v1-coder-varlock/scripts/codex-permissions.sh
# shellcheck disable=SC1091
source "$script"

run_provision() {
  local home="$1"
  HOME="$home" CODEX_HOME="$home/.codex" provision_codex_permissions
}

expect_skip() {
  local home="$1"
  local label="$2"
  local before="$3"
  local err="$home/err"
  if ! run_provision "$home" > /dev/null 2> "$err"; then
    fail "$label aborted provisioning"
    return
  fi
  if [[ -f "$home/.codex/config.toml" ]]; then
    after="$(cat "$home/.codex/config.toml")"
  else
    after=""
  fi
  if [[ "$before" == "$after" ]] && grep -Fq 'skip:' "$err"; then
    pass "$label"
  else
    fail "$label changed config or omitted the skip diagnostic"
  fi
}

fresh="$(mktemp -d "${TMPDIR:-/tmp}/codex-perm-fresh.XXXXXX")"
preserved="$(mktemp -d "${TMPDIR:-/tmp}/codex-perm-keep.XXXXXX")"
managed_home="$(mktemp -d "${TMPDIR:-/tmp}/codex-perm-managed.XXXXXX")"
invalid_home="$(mktemp -d "${TMPDIR:-/tmp}/codex-perm-invalid.XXXXXX")"
startup_home="$(mktemp -d "${TMPDIR:-/tmp}/codex-perm-start.XXXXXX")"
cleanup() {
  rm -rf "$fresh" "$preserved" "$managed_home" "$invalid_home" "$startup_home"
}
trap cleanup EXIT

if grep -Eq 'BASH_SOURCE|provision_codex_permissions$' "$script"; then
  fail "permission fragment must define the function without auto-running it"
else
  pass "permission fragment is function-only"
fi

mkdir -p "$fresh/src"
run_provision "$fresh" > /dev/null
if assert_config "$fresh" true; then
  pass "fresh config provisions the gce-workspace profile"
else
  fail "fresh config did not provision the expected profile"
fi
if [[ "$(mode_of "$fresh/.codex/config.toml")" == "0o600" ]]; then
  pass "fresh config.toml is mode 0600"
else
  fail "fresh config.toml mode was not 0600"
fi
if [[ -e "$fresh/.codex/auth.json" ]]; then
  fail "fresh provisioning created auth.json"
else
  pass "fresh provisioning does not create auth.json"
fi

first_sum="$(file_digest "$fresh/.codex/config.toml")"
run_provision "$fresh" > /dev/null
second_sum="$(file_digest "$fresh/.codex/config.toml")"
if [[ "$first_sum" == "$second_sum" && "$(mode_of "$fresh/.codex/config.toml")" == "0o600" ]]; then
  pass "second provisioning run is idempotent"
else
  fail "second provisioning run rewrote config.toml"
fi

mkdir -p "$preserved/.codex" "$preserved/src"
cat > "$preserved/.codex/config.toml" << 'EOF'
approval_policy = "never"
sandbox_mode = "workspace-write"
EOF
chmod 0600 "$preserved/.codex/config.toml"
printf 'keep-auth\n' > "$preserved/.codex/auth.json"
auth_sum="$(file_digest "$preserved/.codex/auth.json")"
preserved_before="$(cat "$preserved/.codex/config.toml")"
expect_skip "$preserved" "existing workspace-write preferences are left unchanged" "$preserved_before"
if [[ "$(file_digest "$preserved/.codex/auth.json")" == "$auth_sum" ]]; then
  pass "existing auth.json is left unchanged"
else
  fail "auth.json was modified"
fi

mkdir -p "$managed_home/.codex" "$managed_home/src"
cat > "$managed_home/.codex/requirements.toml" << 'EOF'
allowed_permission_profiles = { "gce-workspace" = true, ":workspace" = true, ":read-only" = true }

[permissions.gce-workspace.network]
enabled = false
EOF
run_provision "$managed_home" > /dev/null
if assert_config "$managed_home" false; then
  pass "managed network restriction is not relaxed"
else
  fail "managed network restriction was relaxed"
fi

mkdir -p "$invalid_home/.codex"
printf 'secret_token = "do-not-print-this-value"\nthis is not toml =\n' > "$invalid_home/.codex/config.toml"
invalid_before="$(cat "$invalid_home/.codex/config.toml")"
if ! run_provision "$invalid_home" > /dev/null 2> "$invalid_home/err"; then
  fail "invalid config.toml aborted provisioning"
elif [[ "$invalid_before" == "$(cat "$invalid_home/.codex/config.toml")" ]] \
  && grep -Fq 'skip:' "$invalid_home/err" \
  && ! grep -Fq 'do-not-print-this-value' "$invalid_home/err"; then
  pass "invalid config.toml is left unchanged without printing contents"
else
  fail "invalid config.toml was rewritten or its contents were printed"
fi

startup_script="$startup_home/startup.sh"
{
  printf '#!/bin/bash\nset -euo pipefail\n'
  cat "$script"
  printf 'echo installed-codex\n'
  printf 'provision_codex_permissions\n'
  printf 'echo installed-grok\n'
} > "$startup_script"
mkdir -p "$startup_home/fresh/src"
HOME="$startup_home/fresh" CODEX_HOME="$startup_home/fresh/.codex" bash "$startup_script" > "$startup_home/fresh.out" 2> "$startup_home/fresh.err"
if grep -Fq 'installed-codex' "$startup_home/fresh.out" \
  && grep -Fq 'codex permissions: updated' "$startup_home/fresh.out" \
  && grep -Fq 'installed-grok' "$startup_home/fresh.out" \
  && python3 - "$startup_home/fresh.out" << 'PY'; then
import sys
text = open(sys.argv[1]).read().splitlines()
order = [line for line in text if line in {"installed-codex", "codex permissions: updated", "installed-grok"}]
raise SystemExit(0 if order == ["installed-codex", "codex permissions: updated", "installed-grok"] else 1)
PY
  pass "concatenated startup provisions only after Codex install"
else
  fail "concatenated startup call order was wrong"
fi

if ((failures > 0)); then
  printf '%d Codex permission check(s) failed\n' "$failures" >&2
  exit 1
fi
printf 'Codex permission checks passed.\n'
