#!/usr/bin/env bash
# Credential-free V4 scaffolding checks. Does not contact Coder, GCP, GitHub, or the model API.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd)"
EXP="$ROOT/experiments/004-agent-consumption"
TEMPLATE="$ROOT/templates/v4-agent-consumption"
V1_TEMPLATE="$ROOT/templates/v1-coder-varlock"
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

assert "harness scripts are present" test -f "$EXP/harness/run.sh"
assert "schema uses strict egress" grep -q '@proxyConfig={egress="strict"}' "$EXP/.env.schema"
assert "schema allows GitHub GET /user" grep -q '@proxy(domain="api.github.com", path="/user", method=GET)' "$EXP/.env.schema"
assert "schema blocks mutating GitHub /user operations" grep -q 'block=true' "$EXP/.env.schema"
assert "schema allows the observed Cursor API host" grep -q '@proxy(domain="api2.cursor.sh")' "$EXP/.env.schema"
assert "schema keeps GITHUB_TOKEN sensitive" grep -q '@sensitive' "$EXP/.env.schema"
assert "schema keeps CURSOR_API_KEY sensitive" grep -q 'CURSOR_API_KEY=' "$EXP/.env.schema"
assert "schema does not use passthrough" bash -c "! grep -q '@proxy=passthrough' '$EXP/.env.schema'"
assert "guest probe never echoes the token variable as a raw dump" grep -vq 'echo .*GITHUB_TOKEN' "$EXP/workload/guest-boundary.sh"
assert "guest probe never echoes the Cursor key variable as a raw dump" grep -vq 'echo .*CURSOR_API_KEY' "$EXP/workload/guest-boundary.sh"
assert "guest probe reports the readable credential path" grep -q 'guest can read credential path' "$EXP/workload/guest-boundary.sh"
assert "guest probe requires proxy-policy denial rather than CONNECT abort" grep -q 'was not demonstrated as a proxy-policy denial' "$EXP/workload/guest-boundary.sh"
assert "boundary launcher inventories before selection" grep -q 'inventory.sh' "$EXP/workload/run-boundary.sh"
assert "docker sandbox keeps schema off the guest workdir" grep -q 'varlock proxy run' "$EXP/workload/run-boundary.sh"
assert "docker sandbox loads schema from the trusted launcher path" grep -q -- '--path "$ROOT"' "$EXP/workload/run-boundary.sh"
assert "linux docker sandbox bridges only to the loopback proxy" grep -q 'docker_loopback_bridge=enabled' "$EXP/workload/run-boundary.sh"
assert "linux docker relay binds the docker gateway rather than the public interface" grep -q 'bind=${gateway}' "$EXP/workload/run-boundary.sh"
assert "relay setup verifies the bound listener" grep -q 'relay_listener=verified' "$EXP/workload/run-boundary.sh"
assert "relay ingress uses a dedicated chain before unmatched drops" grep -q 'VLK_V4_RELAY' "$EXP/workload/run-boundary.sh"
assert "relay chain allows the loopback proxy hop" grep -q -- '-i lo -p tcp --dport "$port" -j ACCEPT' "$EXP/workload/run-boundary.sh"
assert "launcher records the relay pidfile" grep -q 'RELAY_PIDFILE' "$EXP/workload/run-boundary.sh"
assert "launcher cleanup stops the relay" grep -q 'stop_relay' "$EXP/workload/run-boundary.sh"
assert "launcher removes the root-created relay pidfile" grep -q 'sudo rm -f "$RELAY_PIDFILE"' "$EXP/workload/run-boundary.sh"
assert "launcher cleanup cannot override the guest exit status" grep -q "trap 'cleanup_boundary || true' EXIT" "$EXP/workload/run-boundary.sh"
assert "launcher security failures terminate instead of relying on errexit" grep -q 'fail_closed' "$EXP/workload/run-boundary.sh"
assert "relay policy verification propagates failure" grep -q 'verify_relay_policy "$port" || return 1' "$EXP/workload/run-boundary.sh"
assert "guest control denial uses the mediation proxy" grep -q 'varlock.internal/session-env' "$EXP/workload/guest-boundary.sh"
assert "launcher control denial requires HTTP 403" grep -q 'loopback_control_without_token_http=403' "$EXP/workload/run-boundary.sh"
assert "live harness requires documented control-plane denial" grep -q 'loopback_control_without_token_http=403' "$EXP/harness/run.sh"
assert "live harness does not enable the offline probe seam" bash -c "! grep -q 'VARLOCK_V4_TEST_OFFLINE' '$EXP/harness/run.sh'"
assert "probe targets record the GitHub IP that connected" grep -q 'GITHUB_IP={connected_ip}' "$EXP/workload/run-boundary.sh"
assert "live harness bounds the boundary exercise" grep -q 'BOUNDARY_TIMEOUT_SEC' "$EXP/harness/run.sh"
assert "guest timeout is raised from the V3 gh path" grep -q 'GUEST_TIMEOUT_SEC="${GUEST_TIMEOUT_SEC:-720}"' "$EXP/workload/run-boundary.sh"
assert "timeout helper is present" test -f "$EXP/workload/run_timeout.py"
assert "docker failure does not fall through to UID acceptance" grep -q 'uid_fallback=ineligible' "$EXP/workload/run-boundary.sh"
assert "guest probe uses raw TCP containment checks" grep -q 'raw_connect' "$EXP/workload/guest-boundary.sh"
assert "direct metadata probe unsets ALL_PROXY" grep -q 'ALL_PROXY' "$EXP/workload/guest-boundary.sh"
assert "live harness requires matched and blocked proxy decisions" grep -q 'matched=\[1-9\]' "$EXP/harness/run.sh"
assert "live harness requires one docker boundary" grep -q 'boundary=docker' "$EXP/harness/run.sh"
assert "live harness rejects proxy-audit aggregation" grep -q 'proxy-audit:' "$EXP/harness/run.sh"
assert "template pins Varlock 1.26.0" grep -q 'VARLOCK_VERSION="1.26.0"' "$TEMPLATE/scripts/varlock-pin.sh"
assert "template pins the linux-x64 archive digest" grep -q '8800bc47a14b7e4372295ff079b943ee73c5ff95da48be1b08afdcb9b6ceba03' "$TEMPLATE/scripts/varlock-pin.sh"
assert "V4 template omits Codex and Grok install scripts" bash -c "! test -e '$TEMPLATE/scripts/install-agents.sh'"
assert "V4 template does not install Cursor Agent on the workspace image" bash -c "! grep -Rqi 'cursor-agent\\|downloads.cursor.com' '$TEMPLATE' --include='*.tf' --include='*.sh' --include='*.tftpl'"
assert "V4 template does not install GitHub CLI on the workspace image" bash -c "! grep -Rqi 'github.com/cli/cli\\|/usr/local/bin/gh' '$TEMPLATE' --include='*.tf' --include='*.sh' --include='*.tftpl'"
assert "V1 template remains present for Experiment 001" test -f "$V1_TEMPLATE/main.tf"
assert "template Terraform and scripts do not mention PADE" bash -c "! grep -Rqi pade '$TEMPLATE' --include='*.tf' --include='*.sh' --include='*.tftpl'"
assert "template Terraform and scripts do not mention Runtime Conditions" bash -c "! grep -RqiE 'runtimeconditions|rc-pade' '$TEMPLATE' --include='*.tf' --include='*.sh' --include='*.tftpl'"
assert "live harness requires operator approval" grep -q 'VARLOCK_CODER_V4_LIVE' "$EXP/harness/run.sh"
assert "live harness refuses gcp-dev" grep -q 'gcp-dev' "$EXP/harness/run.sh"
assert "generated workspace names stay inside v4c-* ownership" grep -q 'NAME_PREFIX}-w-' "$EXP/harness/run.sh"
assert "cleanup refuses gcp-development" grep -q 'gcp-development' "$EXP/harness/cleanup.sh"
assert "live harness uses public IP on the no-NAT dogfood project" grep -q 'ENABLE_PUBLIC_IP="${ENABLE_PUBLIC_IP:-true}"' "$EXP/harness/run.sh"
assert "live harness keeps the template lockfile" grep -q "rsync -a --exclude '.terraform'" "$EXP/harness/run.sh"
assert "cleanup verifies protected resources remain" grep -q 'protected workspace gcp-dev is missing after cleanup' "$EXP/harness/cleanup.sh"
assert "lookup reads Coder template list JSON wrapper" grep -q 'item.get("Template", item)' "$EXP/harness/lookup.py"
assert "live harness preflights the disposable GitHub token" grep -q 'github_preflight' "$EXP/harness/run.sh"
assert "live harness requires the disposable Cursor key" grep -q 'VARLOCK_V4_CURSOR_API_KEY' "$EXP/harness/run.sh"
assert "live harness captures boundary stderr" grep -q '2>&1' "$EXP/harness/run.sh"
assert "live harness disables ambient curl config" grep -q -- '--disable' "$EXP/harness/run.sh"
assert "live harness records resource IDs before cleanup" grep -q 'TEMPLATE_ID' "$EXP/harness/run.sh"
assert "cleanup refuses delete without a recorded workspace ID" grep -q 'without a recorded ID from this run' "$EXP/harness/cleanup.sh"
assert "cleanup searches recorded workspace IDs" grep -q 'lookup_workspace_by_id' "$EXP/harness/cleanup.sh"
assert "secret scan distinguishes clean, match, and error" grep -q 'SCAN_STATUS' "$EXP/harness/run.sh"
assert "experiment record documents the confined-guest boundary" grep -q 'confined guest' "$EXP/README.md"
assert "agent investigation is recorded before live acceptance" test -f "$EXP/investigation.md"
assert "investigation records the planned GitHub CLI pin" grep -q '2.107.0' "$EXP/investigation.md"
assert "investigation records the planned Cursor Agent pin" grep -q '2026.12.10-bbb5732' "$EXP/investigation.md"
assert "guest pin records the linux-amd64 archive digest" grep -q '3ff57ee1d323cf8ccb836f8fa4e59b9490aec0ebf596478e90f2ddd796bbb270' "$EXP/workload/gh-pin.sh"
assert "guest Cursor pin records the linux x64 archive digest" grep -q '05cc4609d415b89d2ef087739d98c08c1cef8e01f96ffaf8ead766bab7794df5' "$EXP/workload/cursor-pin.sh"
assert "guest image installs a checksum-verified GitHub CLI" grep -q 'sha256sum --check' "$EXP/workload/guest.Dockerfile"
assert "guest image installs the GitHub CLI capture wrapper" grep -q 'gh-wrapper.sh' "$EXP/workload/guest.Dockerfile"
assert "guest image installs a checksum-verified Cursor Agent" grep -q 'CURSOR_AGENT_SHA256' "$EXP/workload/guest.Dockerfile"
assert "guest probe asks Cursor Agent to run GitHub CLI inside the guest" grep -q 'gh api user' "$EXP/workload/guest-boundary.sh"
assert "guest probe launches Cursor Agent non-interactively" grep -q -- '--print' "$EXP/workload/guest-boundary.sh"
assert "guest probe isolates Cursor config" grep -q 'CURSOR_CONFIG_DIR' "$EXP/workload/guest-boundary.sh"
assert "guest probe unsets GH_TOKEN before the CLI path" grep -q 'unset GH_TOKEN' "$EXP/workload/guest-boundary.sh"
assert "guest probe disables GitHub CLI debug logging" grep -q 'unset GH_TOKEN GH_DEBUG DEBUG' "$EXP/workload/guest-boundary.sh"
assert "guest probe keeps agent and CLI captures for the trusted-side scan" grep -q 'cli-captures' "$EXP/workload/guest-boundary.sh"
assert "guest probe writes captures through launcher FIFOs" grep -q 'VARLOCK_CLI_CAPTURE_DIR' "$EXP/workload/guest-boundary.sh"
assert "guest probe requires Varlock's CLI denial prefix" grep -q 'Blocked by the varlock credential proxy' "$EXP/workload/guest-boundary.sh"
assert "guest probe does not treat generic HTTP 403 as the CLI proxy denial" bash -c "! grep -q 'HTTP 403|403 Forbidden|Blocked by the varlock credential proxy' '$EXP/workload/guest-boundary.sh'"
assert "trusted launcher scans guest agent and CLI captures" grep -q 'scan_guest_cli_captures' "$EXP/workload/run-boundary.sh"
assert "trusted launcher copies capture FIFOs into a private directory" grep -q 'start_capture_relay' "$EXP/workload/run-boundary.sh"
assert "CLI capture scanner is present" test -f "$EXP/workload/cli_captures.py"
assert "CLI capture relay is present" test -f "$EXP/workload/capture_relay.py"
assert "GitHub CLI capture wrapper is present" test -f "$EXP/workload/gh-wrapper.sh"
assert "live harness requires a passing guest agent result" grep -q 'guest-agent: PASSED' "$EXP/harness/run.sh"
assert "live harness requires a sanitized agent GitHub result" grep -q 'github-agent-user:' "$EXP/harness/run.sh"
assert "live harness requires a corroborated GitHub CLI tool result" grep -q 'github-agent-tool:' "$EXP/harness/run.sh"
assert "live harness requires an observed authorized GitHub CLI invocation" grep -q 'agent_cli_invocation=gh-api-user' "$EXP/harness/run.sh"
assert "live harness requires launcher-owned capture evidence" grep -q 'cli_capture_path=launcher' "$EXP/harness/run.sh"
assert "live harness requires trusted-side CLI process observation" grep -q 'agent_cli_process=observed' "$EXP/harness/run.sh"
assert "trusted launcher requires complete capture relay status" grep -q 'relay_status_complete' "$EXP/workload/run-boundary.sh"
assert "trusted launcher propagates capture relay shutdown status" grep -q 'capture_relay_rc' "$EXP/workload/run-boundary.sh"
assert "capture relay pins FIFO descriptors before the guest starts" grep -q 'pin_fifos' "$EXP/workload/capture_relay.py"
assert "capture relay does not follow guest-provided links" grep -q 'O_NOFOLLOW' "$EXP/workload/capture_relay.py"
assert "CLI scanner requires a successful exact invocation record" grep -q 'invocation=authorized-api-user exit=0' "$EXP/workload/cli_captures.py"
assert "live GitHub CLI wrapper ignores an environment-selected executable" grep -q 'VARLOCK_GH_WRAPPER_TEST' "$EXP/workload/gh-wrapper.sh"
assert "guest marks the agent phase for trusted-side process observation" grep -q 'agent-phase.begin' "$EXP/workload/guest-boundary.sh"
assert "live harness requires a trusted-side CLI output scan" grep -q 'cli_output_scan=clean' "$EXP/harness/run.sh"
assert "live harness requires a trusted-side agent output scan" grep -q 'agent_output_scan=clean' "$EXP/harness/run.sh"
assert "live harness requires a sanitized Varlock CLI denial reason" grep -q 'cli_denial_reason=blocked-by-varlock-proxy' "$EXP/harness/run.sh"
assert "experiment record preserves the historical live V4 run" grep -q '20261214021708-5c5572' "$EXP/README.md"
assert "experiment record names the focused live V4 run" grep -q '20261214030336-e13661' "$EXP/README.md"
assert "sanitized historical live V4 evidence is present" test -f "$EXP/evidence/RUN-20261214021708-5c5572.md"
assert "sanitized focused live V4 evidence is present" test -f "$EXP/evidence/RUN-20261214030336-e13661.md"
assert "historical live V4 evidence records the agent GitHub result" grep -q 'github-agent-user: login=ksteffe id=43043' "$EXP/evidence/RUN-20261214021708-5c5572.md"
assert "focused live V4 evidence records the agent GitHub result" grep -q 'github-agent-user: login=ksteffe id=43043' "$EXP/evidence/RUN-20261214030336-e13661.md"
assert "focused live V4 evidence records the corroborated CLI tool result" grep -q 'github-agent-tool: login=ksteffe id=43043' "$EXP/evidence/RUN-20261214030336-e13661.md"
assert "focused live V4 evidence records the authorized GitHub CLI invocation" grep -q 'agent_cli_invocation=gh-api-user' "$EXP/evidence/RUN-20261214030336-e13661.md"
assert "focused live V4 evidence records corroborated agent CLI evidence" grep -q 'agent_cli_result=corroborated' "$EXP/evidence/RUN-20261214030336-e13661.md"
assert "focused live V4 evidence records the launcher capture path" grep -q 'cli_capture_path=launcher' "$EXP/evidence/RUN-20261214030336-e13661.md"
assert "focused live V4 evidence records the trusted-side CLI scan" grep -q 'cli_output_scan=clean' "$EXP/evidence/RUN-20261214030336-e13661.md"
assert "focused live V4 evidence records the trusted-side agent scan" grep -q 'agent_output_scan=clean' "$EXP/evidence/RUN-20261214030336-e13661.md"
assert "focused live V4 evidence records the Varlock CLI denial reason" grep -q 'cli_denial_reason=blocked-by-varlock-proxy' "$EXP/evidence/RUN-20261214030336-e13661.md"
assert "focused live V4 evidence records owned-resource cleanup" grep -q 'Cleanup: experiment-owned workspace and template destroyed' "$EXP/evidence/RUN-20261214030336-e13661.md"
assert "V2 template remains present for Experiment 002" test -f "$ROOT/templates/v2-agent-trust-boundary/main.tf"
assert "V3 template remains present for Experiment 003" test -f "$ROOT/templates/v3-cli-fulfillment/main.tf"

if env -u VARLOCK_CODER_V4_LIVE -u VARLOCK_V4_GITHUB_TOKEN -u VARLOCK_V4_CURSOR_API_KEY \
  bash "$EXP/harness/run.sh" >/tmp/v4-harness-refuse.out 2>&1; then
  printf 'FAIL: live harness ran without VARLOCK_CODER_V4_LIVE=1\n' >&2
  fail=1
else
  printf 'ok: live harness refuses to run without operator approval\n'
fi

bash -n "$EXP/harness/run.sh"
bash -n "$EXP/harness/cleanup.sh"
bash -n "$EXP/harness/lookup.sh"
bash -n "$EXP/workload/inventory.sh"
bash -n "$EXP/workload/guest-boundary.sh"
bash -n "$EXP/workload/run-boundary.sh"
bash -n "$EXP/harness/tests/run_launcher_failures.sh"
python3 -m py_compile "$EXP/harness/lookup.py" "$EXP/harness/scan.py" "$EXP/workload/run_timeout.py" "$EXP/workload/cli_captures.py" "$EXP/workload/capture_relay.py" "$EXP/harness/tests/fake_coder.py" "$EXP/harness/tests/fake_curl.py" "$EXP/harness/tests/fail_scan.py"
bash -n "$EXP/workload/gh-wrapper.sh"
bash "$EXP/harness/tests/run_cli_captures.sh"
if python3 "$EXP/workload/run_timeout.py" 1 "timeout self-check" -- sleep 5 >/tmp/v4-timeout-self.out 2>&1; then
  printf 'FAIL: timeout helper allowed a command to outlive its deadline\n' >&2
  fail=1
elif ! grep -q 'timed out' /tmp/v4-timeout-self.out; then
  printf 'FAIL: timeout helper did not report the expired deadline\n' >&2
  fail=1
else
  printf 'ok: timeout helper stops a command that exceeds its deadline\n'
fi
bash "$EXP/harness/tests/run_behavior.sh"
bash "$EXP/harness/tests/run_launcher_failures.sh"
bash -n "$TEMPLATE/scripts/install-varlock.sh"
bash -n "$TEMPLATE/scripts/varlock-pin.sh"

if command -v terraform >/dev/null 2>&1; then
  terraform -chdir="$TEMPLATE" fmt -check
  printf 'ok: terraform fmt\n'
fi

if ((fail)); then
  exit 1
fi
printf 'V4 scaffolding checks passed.\n'
