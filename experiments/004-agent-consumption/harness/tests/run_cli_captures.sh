#!/usr/bin/env bash
# Credential-free regressions for trusted-side agent and CLI capture scanning.
# Uses synthetic credentials. Does not contact Coder, GCP, GitHub, or the model API.
set -euo pipefail

TESTS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
EXP_DIR="$(cd "$TESTS_DIR/../.." && pwd)"
HELPER="$EXP_DIR/workload/cli_captures.py"
fail=0
SYNTH_TOKEN="synth-v4-cli-token-DO-NOT-USE"
SYNTH_CURSOR="synth-v4-cursor-key-DO-NOT-USE"
DENIAL="Blocked by the varlock credential proxy: POST /user is not allowed"

pass() { printf 'ok: %s\n' "$1"; }
fail_case() { printf 'FAIL: %s\n' "$1" >&2; fail=1; }

contains_secret() {
  local path="$1"
  local secret="$2"
  [[ -e "$path" ]] || return 1
  SCAN_SECRET="$secret" python3 - "$path" <<'PY'
import os, sys
secret = os.environ["SCAN_SECRET"].encode()
path = sys.argv[1]
if os.path.isdir(path):
    for root, _, files in os.walk(path):
        for name in files:
            with open(os.path.join(root, name), "rb") as handle:
                if secret in handle.read():
                    raise SystemExit(0)
    raise SystemExit(1)
with open(path, "rb") as handle:
    raise SystemExit(0 if secret in handle.read() else 1)
PY
}

write_captures() {
  local dir="$1"
  mkdir -p "$dir"
  printf '%s\n' '{"login":"synthetic","id":1}' >"$dir/agent.stdout"
  printf '%s\n' '' >"$dir/agent.stderr"
  printf '%s\n' '' >"$dir/unauthorized.stdout"
  printf '%s\n' "$DENIAL" >"$dir/unauthorized.stderr"
}

run_helper() {
  local dir="$1"
  local outfile="$2"
  set +e
  SCAN_SECRET="$SYNTH_TOKEN" SCAN_CURSOR_SECRET="$SYNTH_CURSOR" python3 "$HELPER" "$dir" >"$outfile" 2>&1
  local rc=$?
  set -e
  return "$rc"
}

CASE_DIR="$(mktemp -d "${TMPDIR:-/tmp}/v4-cli-captures.XXXXXX")"

clean_dir="$CASE_DIR/clean"
write_captures "$clean_dir"
if run_helper "$clean_dir" "$CASE_DIR/clean.log"; then
  if contains_secret "$CASE_DIR/clean.log" "$SYNTH_TOKEN" || contains_secret "$CASE_DIR/clean.log" "$SYNTH_CURSOR" \
    || contains_secret "$clean_dir" "$SYNTH_TOKEN" || contains_secret "$clean_dir" "$SYNTH_CURSOR"; then
    fail_case "clean capture scan retained or printed a synthetic credential"
  elif [[ -e "$clean_dir/agent.stdout" || -e "$clean_dir/unauthorized.stderr" ]]; then
    fail_case "clean capture scan left capture files in place"
  elif ! grep -qx 'cli_output_scan=clean' "$CASE_DIR/clean.log" \
    || ! grep -qx 'cli_denial_reason=blocked-by-varlock-proxy' "$CASE_DIR/clean.log" \
    || ! grep -qx 'agent_output_scan=clean' "$CASE_DIR/clean.log"; then
    fail_case "clean capture scan did not record the sanitized denial reason"
    cat "$CASE_DIR/clean.log" >&2 || true
  else
    pass "clean agent and CLI captures scan privately and record a Varlock denial reason"
  fi
else
  fail_case "clean agent and CLI captures were rejected"
  cat "$CASE_DIR/clean.log" >&2 || true
fi

leak_dir="$CASE_DIR/leak"
write_captures "$leak_dir"
printf 'discarded agent stderr %s\n' "$SYNTH_TOKEN" >"$leak_dir/agent.stderr"
if run_helper "$leak_dir" "$CASE_DIR/leak.log"; then
  fail_case "GitHub token leak in discarded agent output was accepted"
elif contains_secret "$CASE_DIR/leak.log" "$SYNTH_TOKEN" || contains_secret "$leak_dir" "$SYNTH_TOKEN"; then
  fail_case "agent capture leak regression retained or displayed the synthetic token"
elif [[ -e "$leak_dir/agent.stderr" || -e "$leak_dir/agent.stdout" ]]; then
  fail_case "agent capture leak regression left capture files in place"
else
  pass "synthetic GitHub token in discarded agent output fails closed and removes captures"
fi

cursor_leak_dir="$CASE_DIR/cursor-leak"
write_captures "$cursor_leak_dir"
printf 'discarded agent stdout %s\n' "$SYNTH_CURSOR" >"$cursor_leak_dir/agent.stdout"
if run_helper "$cursor_leak_dir" "$CASE_DIR/cursor-leak.log"; then
  fail_case "Cursor key leak in discarded agent output was accepted"
elif contains_secret "$CASE_DIR/cursor-leak.log" "$SYNTH_CURSOR" || contains_secret "$cursor_leak_dir" "$SYNTH_CURSOR"; then
  fail_case "Cursor key leak regression retained or displayed the synthetic key"
elif [[ -e "$cursor_leak_dir/agent.stdout" ]]; then
  fail_case "Cursor key leak regression left capture files in place"
else
  pass "synthetic Cursor key in discarded agent output fails closed and removes captures"
fi

generic_dir="$CASE_DIR/generic"
write_captures "$generic_dir"
printf '%s\n' 'HTTP 403 Forbidden' '{"message":"Resource not accessible by integration"}' >"$generic_dir/unauthorized.stderr"
if run_helper "$generic_dir" "$CASE_DIR/generic.log"; then
  fail_case "generic HTTP 403 CLI output was accepted as a proxy block"
elif grep -q 'cli_denial_reason=blocked-by-varlock-proxy' "$CASE_DIR/generic.log"; then
  fail_case "generic HTTP 403 CLI output recorded a proxy denial reason"
elif [[ -e "$generic_dir/unauthorized.stderr" ]]; then
  fail_case "generic HTTP 403 regression left capture files in place"
else
  pass "generic HTTP 403 CLI output is not a Varlock proxy block"
fi

missing_dir="$CASE_DIR/missing"
mkdir -p "$missing_dir"
printf '%s\n' '{"login":"synthetic","id":1}' >"$missing_dir/agent.stdout"
if run_helper "$missing_dir" "$CASE_DIR/missing.log"; then
  fail_case "missing agent or CLI captures were accepted"
elif [[ -e "$missing_dir/agent.stdout" ]]; then
  fail_case "missing capture scan left a remaining capture file"
else
  pass "missing agent and CLI captures fail closed"
fi

error_dir="$CASE_DIR/error"
write_captures "$error_dir"
rm -f "$error_dir/agent.stderr"
ln -s /dev/null "$error_dir/agent.stderr"
if run_helper "$error_dir" "$CASE_DIR/error.log"; then
  fail_case "non-regular capture was accepted"
elif contains_secret "$CASE_DIR/error.log" "$SYNTH_TOKEN"; then
  fail_case "capture scan error displayed the synthetic token"
elif [[ -e "$error_dir/agent.stderr" || -e "$error_dir/agent.stdout" ]]; then
  fail_case "capture scan error left capture files in place"
else
  pass "capture scan errors fail closed and remove captures"
fi

empty_secret_dir="$CASE_DIR/empty-secret"
write_captures "$empty_secret_dir"
set +e
SCAN_SECRET="" SCAN_CURSOR_SECRET="$SYNTH_CURSOR" python3 "$HELPER" "$empty_secret_dir" >"$CASE_DIR/empty-secret.log" 2>&1
empty_rc=$?
set -e
if [[ "$empty_rc" -eq 0 ]]; then
  fail_case "capture scan without a GitHub comparison secret was accepted"
elif [[ -e "$empty_secret_dir/agent.stdout" ]]; then
  fail_case "capture scan without a GitHub comparison secret left captures in place"
else
  pass "capture scan fails closed when the GitHub comparison secret is unavailable"
fi

if ((fail)); then
  exit 1
fi
printf 'V4 CLI capture checks passed.\n'
