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
  printf '%s\n' '{"login":"synthetic","id":1}' >"$dir/authorized.stdout"
  printf '%s\n' '' >"$dir/authorized.stderr"
  printf '%s\n' '' >"$dir/unauthorized.stdout"
  printf '%s\n' "$DENIAL" >"$dir/unauthorized.stderr"
  printf '%s\n' 'invocation=authorized-api-user exit=0' >"$dir/gh.invocations"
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
    || ! grep -qx 'agent_output_scan=clean' "$CASE_DIR/clean.log" \
    || ! grep -qx 'agent_cli_invocation=gh-api-user' "$CASE_DIR/clean.log" \
    || ! grep -qx 'agent_cli_result=corroborated' "$CASE_DIR/clean.log" \
    || ! grep -qx 'cli_capture_path=launcher' "$CASE_DIR/clean.log"; then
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

fabricated_dir="$CASE_DIR/fabricated"
write_captures "$fabricated_dir"
printf '%s\n' '' >"$fabricated_dir/authorized.stdout"
printf '%s\n' '' >"$fabricated_dir/gh.invocations"
if run_helper "$fabricated_dir" "$CASE_DIR/fabricated.log"; then
  fail_case "successful agent output with no GitHub CLI invocation was accepted"
elif grep -q 'agent_cli_result=corroborated' "$CASE_DIR/fabricated.log"; then
  fail_case "fabricated agent identity was recorded as corroborated"
elif [[ -e "$fabricated_dir/agent.stdout" ]]; then
  fail_case "fabricated-identity regression left capture files in place"
else
  pass "successful agent output with no GitHub CLI invocation fails closed"
fi

failed_dir="$CASE_DIR/failed-exit"
write_captures "$failed_dir"
printf '%s\n' 'invocation=authorized-api-user exit=1' >"$failed_dir/gh.invocations"
if run_helper "$failed_dir" "$CASE_DIR/failed-exit.log"; then
  fail_case "failed authorized invocation with a matching identity was accepted"
elif grep -q 'agent_cli_result=corroborated' "$CASE_DIR/failed-exit.log"; then
  fail_case "failed authorized invocation was recorded as corroborated"
elif [[ -e "$failed_dir/agent.stdout" ]]; then
  fail_case "failed-invocation regression left capture files in place"
else
  pass "failed authorized invocation with a matching identity fails closed"
fi

fabricated_marker_dir="$CASE_DIR/fabricated-marker"
write_captures "$fabricated_marker_dir"
printf '%s\n' 'invocation=authorized-api-user' >"$fabricated_marker_dir/gh.invocations"
if run_helper "$fabricated_marker_dir" "$CASE_DIR/fabricated-marker.log"; then
  fail_case "fabricated invocation marker and matching result were accepted"
elif grep -q 'agent_cli_result=corroborated' "$CASE_DIR/fabricated-marker.log"; then
  fail_case "fabricated marker and result pair was recorded as corroborated"
elif [[ -e "$fabricated_marker_dir/authorized.stdout" ]]; then
  fail_case "fabricated-marker regression left capture files in place"
else
  pass "fabricated invocation marker and matching result fail closed"
fi

mismatch_dir="$CASE_DIR/mismatch"
write_captures "$mismatch_dir"
printf '%s\n' '{"login":"other-user","id":99}' >"$mismatch_dir/authorized.stdout"
if run_helper "$mismatch_dir" "$CASE_DIR/mismatch.log"; then
  fail_case "agent identity that did not match the authorized CLI lookup was accepted"
elif [[ -e "$mismatch_dir/authorized.stdout" ]]; then
  fail_case "identity-mismatch regression left capture files in place"
else
  pass "uncorroborated agent identity fails closed"
fi

tool_leak_dir="$CASE_DIR/tool-leak"
write_captures "$tool_leak_dir"
printf 'discarded authorized stdout %s\n' "$SYNTH_TOKEN" >"$tool_leak_dir/authorized.stdout"
if run_helper "$tool_leak_dir" "$CASE_DIR/tool-leak.log"; then
  fail_case "GitHub token leak in discarded authorized tool output was accepted"
elif contains_secret "$CASE_DIR/tool-leak.log" "$SYNTH_TOKEN" || contains_secret "$tool_leak_dir" "$SYNTH_TOKEN"; then
  fail_case "authorized tool leak regression retained or displayed the synthetic token"
elif [[ -e "$tool_leak_dir/authorized.stdout" ]]; then
  fail_case "authorized tool leak regression left capture files in place"
else
  pass "synthetic GitHub token in discarded authorized tool output fails closed and removes captures"
fi

replaced_dir="$CASE_DIR/replaced"
write_captures "$replaced_dir"
rm -f "$replaced_dir/authorized.stdout"
ln -s /dev/null "$replaced_dir/authorized.stdout"
if run_helper "$replaced_dir" "$CASE_DIR/replaced.log"; then
  fail_case "replaced authorized capture was accepted"
elif [[ -e "$replaced_dir/authorized.stdout" || -L "$replaced_dir/authorized.stdout" ]]; then
  fail_case "replaced capture regression left the unsafe path in place"
else
  pass "replaced capture paths fail closed and are removed"
fi

symlink_dir="$CASE_DIR/symlink-target"
write_captures "$symlink_dir"
link_dir="$CASE_DIR/symlink-dir"
ln -s "$symlink_dir" "$link_dir"
if run_helper "$link_dir" "$CASE_DIR/symlink-dir.log"; then
  fail_case "symlinked capture directory was accepted"
else
  pass "symlinked capture directory fails closed"
fi

unsafe_dir="$CASE_DIR/unsafe-cleanup"
write_captures "$unsafe_dir"
rm -f "$unsafe_dir/agent.stderr"
mkdir "$unsafe_dir/agent.stderr"
if run_helper "$unsafe_dir" "$CASE_DIR/unsafe-cleanup.log"; then
  fail_case "unsafe capture cleanup was accepted"
elif [[ -d "$unsafe_dir/agent.stderr" ]]; then
  pass "unsafe capture cleanup fails closed"
else
  fail_case "unsafe capture cleanup removed a non-file path unexpectedly"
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

relay_dir="$CASE_DIR/relay"
fifo_dir="$relay_dir/fifos"
private_dir="$relay_dir/private"
fake_gh="$relay_dir/fake-gh"
mkdir -p "$fifo_dir" "$private_dir"
cat >"$fake_gh" <<'EOF'
#!/usr/bin/env bash
if [[ "${1:-}" == "--version" ]]; then
  echo "gh version 2.107.0 (2026-12-10)"
  exit 0
fi
if [[ "$*" == *"--method POST"* ]]; then
  echo "Blocked by the varlock credential proxy: POST /user is not allowed" >&2
  exit 1
fi
echo '{"login":"synthetic","id":1}'
EOF
chmod +x "$fake_gh"
python3 "$EXP_DIR/workload/capture_relay.py" "$fifo_dir" "$private_dir" >"$relay_dir/relay.log" 2>&1 &
relay_pid=$!
ready=0
for _ in $(seq 1 50); do
  if [[ -f "$fifo_dir/relay.ready" ]]; then
    ready=1
    break
  fi
  sleep 0.1
done
if [[ "$ready" -ne 1 ]]; then
  fail_case "capture relay did not become ready"
  kill -TERM "$relay_pid" >/dev/null 2>&1 || true
else
  printf '%s\n' '{"login":"synthetic","id":1}' >"$fifo_dir/agent.stdout"
  printf '\n' >"$fifo_dir/agent.stderr"
  VARLOCK_GH_WRAPPER_TEST=1 VARLOCK_GH_REAL="$fake_gh" VARLOCK_CLI_CAPTURE_DIR="$fifo_dir" \
    bash "$EXP_DIR/workload/gh-wrapper.sh" api user --jq '{login:.login,id:.id}' >"$relay_dir/authorized.out"
  set +e
  VARLOCK_GH_WRAPPER_TEST=1 VARLOCK_GH_REAL="$fake_gh" VARLOCK_CLI_CAPTURE_DIR="$fifo_dir" \
    bash "$EXP_DIR/workload/gh-wrapper.sh" api --method POST user >"$relay_dir/unauthorized.out" 2>"$relay_dir/unauthorized.err"
  set -e
  kill -TERM "$relay_pid"
  set +e
  wait "$relay_pid"
  relay_rc=$?
  set -e
  if [[ "$relay_rc" -ne 0 ]]; then
    fail_case "capture relay exited nonzero after a complete capture"
    cat "$relay_dir/relay.log" >&2 || true
  elif ! grep -qx 'agent.stdout=copied' "$private_dir/relay.status" \
    || ! grep -qx 'gh.invocations=copied' "$private_dir/relay.status"; then
    fail_case "capture relay did not record complete status for every stream"
    cat "$private_dir/relay.status" >&2 || true
  elif run_helper "$private_dir" "$relay_dir/scan.log"; then
    if contains_secret "$relay_dir/scan.log" "$SYNTH_TOKEN" || contains_secret "$private_dir" "$SYNTH_TOKEN"; then
      fail_case "relay capture scan retained or printed a synthetic credential"
    elif ! grep -qx 'agent_cli_result=corroborated' "$relay_dir/scan.log" \
      || ! grep -qx 'cli_capture_path=launcher' "$relay_dir/scan.log"; then
      fail_case "relay capture scan did not corroborate the authorized GitHub CLI lookup"
      cat "$relay_dir/scan.log" >&2 || true
    else
      pass "launcher relay captures authorized GitHub CLI streams the guest cannot rewrite"
    fi
  else
    fail_case "launcher relay captures were rejected"
    cat "$relay_dir/scan.log" >&2 || true
    cat "$relay_dir/relay.log" >&2 || true
  fi
fi

replace_dir="$CASE_DIR/relay-replace"
replace_fifos="$replace_dir/fifos"
replace_private="$replace_dir/private"
mkdir -p "$replace_fifos" "$replace_private"
python3 "$EXP_DIR/workload/capture_relay.py" "$replace_fifos" "$replace_private" >"$replace_dir/relay.log" 2>&1 &
replace_pid=$!
replace_ready=0
for _ in $(seq 1 50); do
  if [[ -f "$replace_fifos/relay.ready" ]]; then
    replace_ready=1
    break
  fi
  sleep 0.1
done
if [[ "$replace_ready" -ne 1 ]]; then
  fail_case "capture relay did not become ready before the replacement regression"
  kill -TERM "$replace_pid" >/dev/null 2>&1 || true
else
  rm -f "$replace_fifos/agent.stdout"
  ln -s /dev/null "$replace_fifos/agent.stdout"
  printf '%s\n' '{"login":"synthetic","id":1}' >"$replace_dir/attacker.stdout"
  kill -TERM "$replace_pid"
  set +e
  wait "$replace_pid"
  replace_rc=$?
  set -e
  if [[ "$replace_rc" -eq 0 ]]; then
    fail_case "capture relay accepted a replaced FIFO path"
  elif grep -q 'cli_capture_relay=stopped' "$replace_dir/relay.log"; then
    fail_case "capture relay reported a clean stop after a FIFO replacement"
  else
    pass "capture relay rejects a FIFO replacement and does not follow the guest path"
  fi
fi

symlink_fifo_dir="$CASE_DIR/relay-symlink"
symlink_fifos="$symlink_fifo_dir/fifos"
symlink_private="$symlink_fifo_dir/private"
mkdir -p "$symlink_fifos" "$symlink_private"
ln -s /dev/null "$symlink_fifos/agent.stdout"
set +e
python3 "$EXP_DIR/workload/capture_relay.py" "$symlink_fifos" "$symlink_private" >"$symlink_fifo_dir/relay.log" 2>&1
symlink_rc=$?
set -e
if [[ "$symlink_rc" -eq 0 ]] || [[ -f "$symlink_fifos/relay.ready" ]]; then
  fail_case "capture relay followed or accepted a symlink in place of a FIFO"
else
  pass "capture relay refuses a symlink before pinning the original FIFO"
fi

if ((fail)); then
  exit 1
fi
printf 'V4 CLI capture checks passed.\n'
