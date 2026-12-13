#!/usr/bin/env bash
# Credential-free regressions for trusted-side CLI capture scanning.
# Uses a synthetic token. Does not contact Coder, GCP, or GitHub.
set -euo pipefail

TESTS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
EXP_DIR="$(cd "$TESTS_DIR/../.." && pwd)"
HELPER="$EXP_DIR/workload/cli_captures.py"
fail=0
SYNTH_TOKEN="synth-v3-cli-token-DO-NOT-USE"
DENIAL="Blocked by the varlock credential proxy: POST /user is not allowed"

pass() { printf 'ok: %s\n' "$1"; }
fail_case() { printf 'FAIL: %s\n' "$1" >&2; fail=1; }

contains_token() {
  local path="$1"
  [[ -e "$path" ]] || return 1
  SCAN_SECRET="$SYNTH_TOKEN" python3 - "$path" <<'PY'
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
  printf '%s\n' '{"login":"synthetic","id":1}' >"$dir/authorized.stdout"
  printf '%s\n' '' >"$dir/authorized.stderr"
  printf '%s\n' '' >"$dir/unauthorized.stdout"
  printf '%s\n' "$DENIAL" >"$dir/unauthorized.stderr"
}

run_helper() {
  local dir="$1"
  local outfile="$2"
  set +e
  SCAN_SECRET="$SYNTH_TOKEN" python3 "$HELPER" "$dir" >"$outfile" 2>&1
  local rc=$?
  set -e
  return "$rc"
}

CASE_DIR="$(mktemp -d "${TMPDIR:-/tmp}/v3-cli-captures.XXXXXX")"

clean_dir="$CASE_DIR/clean"
write_captures "$clean_dir"
if run_helper "$clean_dir" "$CASE_DIR/clean.log"; then
  if contains_token "$CASE_DIR/clean.log" || contains_token "$clean_dir"; then
    fail_case "clean CLI capture scan retained or printed the synthetic token"
  elif [[ -e "$clean_dir/authorized.stdout" || -e "$clean_dir/unauthorized.stderr" ]]; then
    fail_case "clean CLI capture scan left capture files in place"
  elif ! grep -qx 'cli_output_scan=clean' "$CASE_DIR/clean.log" \
    || ! grep -qx 'cli_denial_reason=blocked-by-varlock-proxy' "$CASE_DIR/clean.log"; then
    fail_case "clean CLI capture scan did not record the sanitized denial reason"
    cat "$CASE_DIR/clean.log" >&2 || true
  else
    pass "clean CLI captures scan privately and record a Varlock denial reason"
  fi
else
  fail_case "clean CLI captures were rejected"
  cat "$CASE_DIR/clean.log" >&2 || true
fi

leak_dir="$CASE_DIR/leak"
write_captures "$leak_dir"
printf 'discarded stderr %s\n' "$SYNTH_TOKEN" >"$leak_dir/unauthorized.stderr"
if run_helper "$leak_dir" "$CASE_DIR/leak.log"; then
  fail_case "CLI capture leak in discarded stderr was accepted"
elif contains_token "$CASE_DIR/leak.log" || contains_token "$leak_dir"; then
  fail_case "CLI capture leak regression retained or displayed the synthetic token"
elif [[ -e "$leak_dir/unauthorized.stderr" || -e "$leak_dir/authorized.stdout" ]]; then
  fail_case "CLI capture leak regression left capture files in place"
else
  pass "synthetic token in discarded CLI output fails closed and removes captures"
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
printf '%s\n' '{"login":"synthetic","id":1}' >"$missing_dir/authorized.stdout"
if run_helper "$missing_dir" "$CASE_DIR/missing.log"; then
  fail_case "missing CLI captures were accepted"
elif [[ -e "$missing_dir/authorized.stdout" ]]; then
  fail_case "missing CLI capture scan left a remaining capture file"
else
  pass "missing CLI captures fail closed"
fi

error_dir="$CASE_DIR/error"
write_captures "$error_dir"
rm -f "$error_dir/authorized.stderr"
ln -s /dev/null "$error_dir/authorized.stderr"
if run_helper "$error_dir" "$CASE_DIR/error.log"; then
  fail_case "non-regular CLI capture was accepted"
elif contains_token "$CASE_DIR/error.log"; then
  fail_case "CLI capture scan error displayed the synthetic token"
elif [[ -e "$error_dir/authorized.stderr" || -e "$error_dir/authorized.stdout" ]]; then
  fail_case "CLI capture scan error left capture files in place"
else
  pass "CLI capture scan errors fail closed and remove captures"
fi

empty_secret_dir="$CASE_DIR/empty-secret"
write_captures "$empty_secret_dir"
set +e
SCAN_SECRET="" python3 "$HELPER" "$empty_secret_dir" >"$CASE_DIR/empty-secret.log" 2>&1
empty_rc=$?
set -e
if [[ "$empty_rc" -eq 0 ]]; then
  fail_case "CLI capture scan without a comparison secret was accepted"
elif [[ -e "$empty_secret_dir/authorized.stdout" ]]; then
  fail_case "CLI capture scan without a comparison secret left captures in place"
else
  pass "CLI capture scan fails closed when the comparison secret is unavailable"
fi

if ((fail)); then
  exit 1
fi
printf 'V3 CLI capture checks passed.\n'
