#!/usr/bin/env bash
# Credential-free behavioral regressions for the V4 harness.
# Uses a fake Coder CLI and synthetic credentials. Does not contact Coder, GCP, GitHub, or the model API.
set -euo pipefail

TESTS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
HARNESS_DIR="$(cd "$TESTS_DIR/.." && pwd)"
fail=0
SYNTH_TOKEN="synth-v4-token-DO-NOT-USE"
SYNTH_CURSOR="synth-v4-cursor-key-DO-NOT-USE"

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

setup_case() {
  CASE_DIR="$(mktemp -d "${TMPDIR:-/tmp}/v4-behavior.XXXXXX")"
  export FAKE_CODER_STATE="$CASE_DIR/state"
  mkdir -p "$FAKE_CODER_STATE" "$CASE_DIR/runs" "$CASE_DIR/evidence" "$CASE_DIR/out"
  export CODER_BIN="$TESTS_DIR/fake_coder.py"
  export CURL_BIN="$TESTS_DIR/fake_curl.py"
  export RUNS_ROOT="$CASE_DIR/runs"
  export EVIDENCE_DIR="$CASE_DIR/evidence"
  export VARLOCK_CODER_V4_LIVE=1
  unset VARLOCK_V4_GITHUB_TOKEN VARLOCK_V4_CURSOR_API_KEY || true
  unset FAKE_CURL_CODE FAKE_LEAK_TOKEN FAKE_CODER_SLEEP FAKE_BOUNDARY_MODE || true
  chmod +x "$CODER_BIN" "$CURL_BIN" "$HARNESS_DIR/lookup.py"
  python3 "$CODER_BIN" whoami >/dev/null
}

run_harness() {
  local outfile="$1"
  shift
  env -u VARLOCK_V4_GITHUB_TOKEN -u VARLOCK_V4_CURSOR_API_KEY \
    CODER_BIN="$CODER_BIN" CURL_BIN="$CURL_BIN" \
    RUNS_ROOT="$RUNS_ROOT" EVIDENCE_DIR="$EVIDENCE_DIR" \
    FAKE_CODER_STATE="$FAKE_CODER_STATE" \
    VARLOCK_CODER_V4_LIVE="${VARLOCK_CODER_V4_LIVE-}" \
    "$@" \
    bash "$HARNESS_DIR/run.sh" >"$outfile" 2>&1
}

contains_any_secret() {
  local path="$1"
  contains_secret "$path" "$SYNTH_TOKEN" || contains_secret "$path" "$SYNTH_CURSOR"
}

setup_case
if run_harness "$CASE_DIR/out/success.log" \
  VARLOCK_V4_GITHUB_TOKEN="$SYNTH_TOKEN" VARLOCK_V4_CURSOR_API_KEY="$SYNTH_CURSOR" \
  RUN_ID="success1" TEMPLATE_NAME="v4c-success1" WS_NAME="v4c-w-success1"; then
  if contains_any_secret "$CASE_DIR/out/success.log" || contains_any_secret "$CASE_DIR/evidence" || contains_any_secret "$CASE_DIR/runs"; then
    fail_case "successful run leaked the synthetic token"
  elif [[ ! -f "$CASE_DIR/evidence/RUN-success1.md" ]]; then
    fail_case "successful run did not write evidence"
  elif [[ -e "$FAKE_CODER_STATE/workspaces/v4c-w-success1" || -e "$FAKE_CODER_STATE/templates/v4c-success1" ]]; then
    fail_case "successful run left owned resources"
  elif [[ ! -e "$FAKE_CODER_STATE/workspaces/gcp-dev" || ! -e "$FAKE_CODER_STATE/templates/gcp-development" ]]; then
    fail_case "successful run removed protected resources"
  else
    pass "successful fake run sanitizes output and cleans owned IDs"
  fi
else
  fail_case "successful fake run exited nonzero"
  cat "$CASE_DIR/out/success.log" >&2 || true
fi

setup_case
if run_harness "$CASE_DIR/out/missing-process.log" \
  VARLOCK_V4_GITHUB_TOKEN="$SYNTH_TOKEN" VARLOCK_V4_CURSOR_API_KEY="$SYNTH_CURSOR" FAKE_BOUNDARY_MODE="missing-process" \
  RUN_ID="missingproc1" TEMPLATE_NAME="v4c-missingproc1" WS_NAME="v4c-w-missingproc1"; then
  fail_case "boundary output without trusted-side CLI process observation was accepted"
else
  pass "missing trusted-side CLI process observation is not accepted"
fi

setup_case
if run_harness "$CASE_DIR/out/leak.log" \
  VARLOCK_V4_GITHUB_TOKEN="$SYNTH_TOKEN" VARLOCK_V4_CURSOR_API_KEY="$SYNTH_CURSOR" FAKE_LEAK_TOKEN="$SYNTH_TOKEN" \
  RUN_ID="leak1" TEMPLATE_NAME="v4c-leak1" WS_NAME="v4c-w-leak1"; then
  fail_case "leaky boundary output was accepted"
else
  if contains_any_secret "$CASE_DIR/out/leak.log" || contains_any_secret "$CASE_DIR/evidence" || contains_any_secret "$CASE_DIR/runs"; then
    fail_case "leak regression retained or displayed the synthetic token"
  else
    pass "synthetic token leak is rejected before display and raw logs are removed"
  fi
fi

setup_case
chmod +x "$TESTS_DIR/fail_scan.py"
if run_harness "$CASE_DIR/out/scan-fail.log" \
  VARLOCK_V4_GITHUB_TOKEN="$SYNTH_TOKEN" VARLOCK_V4_CURSOR_API_KEY="$SYNTH_CURSOR" FAKE_LEAK_TOKEN="$SYNTH_TOKEN" \
  SCAN_PY="$TESTS_DIR/fail_scan.py" \
  RUN_ID="scanfail1" TEMPLATE_NAME="v4c-scanfail1" WS_NAME="v4c-w-scanfail1"; then
  fail_case "scanner failure was treated as a clean publication"
else
  if contains_any_secret "$CASE_DIR/out/scan-fail.log" || contains_any_secret "$CASE_DIR/evidence" || contains_any_secret "$CASE_DIR/runs"; then
    fail_case "scanner failure disclosed or retained the synthetic token"
  else
    pass "scanner failure rejects publication and removes raw logs"
  fi
fi

setup_case
printf '%s\n' '{"id":"aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa","created_by_id":"616087bc-5f60-4f63-8407-322e5b1ba2e8"}' \
  >"$FAKE_CODER_STATE/templates/v4c-collide"
if run_harness "$CASE_DIR/out/template-collision.log" \
  VARLOCK_V4_GITHUB_TOKEN="$SYNTH_TOKEN" VARLOCK_V4_CURSOR_API_KEY="$SYNTH_CURSOR" \
  RUN_ID="collide-t" TEMPLATE_NAME="v4c-collide" WS_NAME="v4c-w-collide-t"; then
  fail_case "template name collision was accepted"
elif [[ ! -f "$FAKE_CODER_STATE/templates/v4c-collide" ]]; then
  fail_case "template collision cleanup deleted a pre-existing template"
elif [[ -e "$FAKE_CODER_STATE/workspaces/v4c-w-collide-t" ]]; then
  fail_case "template collision still created a workspace"
else
  pass "pre-existing template name is refused and left intact"
fi

setup_case
printf '%s\n' '{"id":"bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb","owner_id":"616087bc-5f60-4f63-8407-322e5b1ba2e8","template_id":"1e076bc2-7cb3-475e-9d64-a538f56311ed"}' \
  >"$FAKE_CODER_STATE/workspaces/v4c-w-collide"
if run_harness "$CASE_DIR/out/workspace-collision.log" \
  VARLOCK_V4_GITHUB_TOKEN="$SYNTH_TOKEN" VARLOCK_V4_CURSOR_API_KEY="$SYNTH_CURSOR" \
  RUN_ID="collide-w" TEMPLATE_NAME="v4c-collide-w" WS_NAME="v4c-w-collide"; then
  fail_case "workspace name collision was accepted"
elif [[ ! -f "$FAKE_CODER_STATE/workspaces/v4c-w-collide" ]]; then
  fail_case "workspace collision cleanup deleted a pre-existing workspace"
elif [[ -e "$FAKE_CODER_STATE/templates/v4c-collide-w" ]]; then
  fail_case "workspace collision created a template"
else
  pass "pre-existing workspace name is refused and left intact"
fi

setup_case
printf '%s\n' '{"id":"cccccccc-cccc-4ccc-8ccc-cccccccccccc","created_by_id":"616087bc-5f60-4f63-8407-322e5b1ba2e8"}' \
  >"$FAKE_CODER_STATE/templates/v4c-unrelated"
touch "$FAKE_CODER_STATE/fail_template_create"
if run_harness "$CASE_DIR/out/template-create-fail.log" \
  VARLOCK_V4_GITHUB_TOKEN="$SYNTH_TOKEN" VARLOCK_V4_CURSOR_API_KEY="$SYNTH_CURSOR" \
  RUN_ID="fail-t" TEMPLATE_NAME="v4c-fail-t" WS_NAME="v4c-w-fail-t"; then
  fail_case "template create failure was accepted"
elif [[ ! -f "$FAKE_CODER_STATE/templates/v4c-unrelated" ]]; then
  fail_case "template create failure deleted an unrelated template"
elif [[ -e "$FAKE_CODER_STATE/templates/v4c-fail-t" || -e "$FAKE_CODER_STATE/workspaces/v4c-w-fail-t" ]]; then
  fail_case "template create failure left or created owned names"
else
  pass "template create failure does not delete unrelated resources"
fi

setup_case
printf '%s\n' '{"id":"dddddddd-dddd-4ddd-8ddd-dddddddddddd","owner_id":"616087bc-5f60-4f63-8407-322e5b1ba2e8","template_id":"1e076bc2-7cb3-475e-9d64-a538f56311ed"}' \
  >"$FAKE_CODER_STATE/workspaces/v4c-w-unrelated"
touch "$FAKE_CODER_STATE/fail_workspace_create"
if run_harness "$CASE_DIR/out/workspace-create-fail.log" \
  VARLOCK_V4_GITHUB_TOKEN="$SYNTH_TOKEN" VARLOCK_V4_CURSOR_API_KEY="$SYNTH_CURSOR" \
  RUN_ID="fail-w" TEMPLATE_NAME="v4c-fail-w" WS_NAME="v4c-w-fail-w"; then
  fail_case "workspace create failure was accepted"
elif [[ ! -f "$FAKE_CODER_STATE/workspaces/v4c-w-unrelated" ]]; then
  fail_case "workspace create failure deleted an unrelated workspace"
elif [[ -e "$FAKE_CODER_STATE/templates/v4c-fail-w" ]]; then
  fail_case "workspace create failure left the template this run created"
elif [[ -e "$FAKE_CODER_STATE/workspaces/v4c-w-fail-w" ]]; then
  fail_case "workspace create failure created the requested workspace"
else
  pass "workspace create failure cleans only the template this run created"
fi

write_manifest() {
  local run_dir="$1"
  mkdir -p "$run_dir"
  cat >"$run_dir/owned-resources.env" <<EOF
RUN_ID=cleanup-case
CODER_URL=http://127.0.0.1:3000
OWNER_USER_ID=616087bc-5f60-4f63-8407-322e5b1ba2e8
OWNER_USERNAME=test-user
TEMPLATE_NAME=v4c-clean
WORKSPACE_NAME=v4c-w-clean
TEMPLATE_ID=eeeeeeee-eeee-4eee-8eee-eeeeeeeeeeee
WORKSPACE_ID=ffffffff-ffff-4fff-8fff-ffffffffffff
TEMPLATE_CREATED=1
WORKSPACE_CREATED=1
TEMPLATE_CREATE_AMBIGUOUS=0
WORKSPACE_CREATE_AMBIGUOUS=0
EOF
}

seed_owned() {
  printf '%s\n' '{"id":"eeeeeeee-eeee-4eee-8eee-eeeeeeeeeeee","created_by_id":"616087bc-5f60-4f63-8407-322e5b1ba2e8"}' \
    >"$FAKE_CODER_STATE/templates/v4c-clean"
  printf '%s\n' '{"id":"ffffffff-ffff-4fff-8fff-ffffffffffff","owner_id":"616087bc-5f60-4f63-8407-322e5b1ba2e8","template_id":"eeeeeeee-eeee-4eee-8eee-eeeeeeeeeeee"}' \
    >"$FAKE_CODER_STATE/workspaces/v4c-w-clean"
}

setup_case
write_manifest "$CASE_DIR/runs/cleanup-case"
seed_owned
touch "$FAKE_CODER_STATE/fail_list"
if RUN_DIR="$CASE_DIR/runs/cleanup-case" CODER_BIN="$CODER_BIN" FAKE_CODER_STATE="$FAKE_CODER_STATE" \
  bash "$HARNESS_DIR/cleanup.sh" >"$CASE_DIR/out/fail-list.log" 2>&1; then
  fail_case "cleanup treated an unavailable workspace list as success"
elif [[ ! -f "$CASE_DIR/runs/cleanup-case/owned-resources.env" ]]; then
  fail_case "cleanup discarded the recovery manifest after a list failure"
elif [[ ! -f "$FAKE_CODER_STATE/workspaces/v4c-w-clean" ]]; then
  fail_case "cleanup deleted a workspace after an unavailable list"
else
  pass "unavailable workspace list fails cleanup and retains the manifest"
fi

setup_case
write_manifest "$CASE_DIR/runs/cleanup-case"
seed_owned
touch "$FAKE_CODER_STATE/malformed_list"
if RUN_DIR="$CASE_DIR/runs/cleanup-case" CODER_BIN="$CODER_BIN" FAKE_CODER_STATE="$FAKE_CODER_STATE" \
  bash "$HARNESS_DIR/cleanup.sh" >"$CASE_DIR/out/malformed-list.log" 2>&1; then
  fail_case "cleanup treated malformed workspace JSON as absence"
elif [[ ! -f "$FAKE_CODER_STATE/workspaces/v4c-w-clean" ]]; then
  fail_case "cleanup deleted a workspace after malformed JSON"
else
  pass "malformed workspace JSON fails cleanup"
fi

setup_case
write_manifest "$CASE_DIR/runs/cleanup-case"
seed_owned
touch "$FAKE_CODER_STATE/malformed_templates"
if RUN_DIR="$CASE_DIR/runs/cleanup-case" CODER_BIN="$CODER_BIN" FAKE_CODER_STATE="$FAKE_CODER_STATE" \
  bash "$HARNESS_DIR/cleanup.sh" >"$CASE_DIR/out/malformed-templates.log" 2>&1; then
  fail_case "cleanup treated malformed template JSON as absence"
elif [[ ! -f "$FAKE_CODER_STATE/templates/v4c-clean" ]]; then
  fail_case "cleanup deleted a template after malformed JSON"
else
  pass "malformed template JSON fails cleanup"
fi

setup_case
write_manifest "$CASE_DIR/runs/cleanup-case"
seed_owned
touch "$FAKE_CODER_STATE/delete_noop_workspace"
if RUN_DIR="$CASE_DIR/runs/cleanup-case" CODER_BIN="$CODER_BIN" FAKE_CODER_STATE="$FAKE_CODER_STATE" \
  bash "$HARNESS_DIR/cleanup.sh" >"$CASE_DIR/out/still-present.log" 2>&1; then
  fail_case "cleanup accepted a workspace that remained after delete"
elif [[ ! -f "$FAKE_CODER_STATE/workspaces/v4c-w-clean" ]]; then
  fail_case "noop delete test lost the still-present workspace unexpectedly"
else
  pass "still-present workspace after delete fails cleanup"
fi

setup_case
write_manifest "$CASE_DIR/runs/cleanup-case"
printf '%s\n' '{"id":"99999999-9999-4999-8999-999999999999","created_by_id":"616087bc-5f60-4f63-8407-322e5b1ba2e8"}' \
  >"$FAKE_CODER_STATE/templates/v4c-clean"
printf '%s\n' '{"id":"88888888-8888-4888-8888-888888888888","owner_id":"616087bc-5f60-4f63-8407-322e5b1ba2e8","template_id":"99999999-9999-4999-8999-999999999999"}' \
  >"$FAKE_CODER_STATE/workspaces/v4c-w-clean"
if RUN_DIR="$CASE_DIR/runs/cleanup-case" CODER_BIN="$CODER_BIN" FAKE_CODER_STATE="$FAKE_CODER_STATE" \
  bash "$HARNESS_DIR/cleanup.sh" >"$CASE_DIR/out/replaced.log" 2>&1; then
  fail_case "cleanup deleted or accepted a replaced same-name resource"
elif [[ ! -f "$FAKE_CODER_STATE/workspaces/v4c-w-clean" || ! -f "$FAKE_CODER_STATE/templates/v4c-clean" ]]; then
  fail_case "cleanup retry deleted a replaced same-name resource"
else
  pass "cleanup retry refuses a replaced same-name resource"
fi

setup_case
write_manifest "$CASE_DIR/runs/cleanup-case"
seed_owned
mv "$FAKE_CODER_STATE/workspaces/v4c-w-clean" "$FAKE_CODER_STATE/workspaces/v4c-w-renamed"
if RUN_DIR="$CASE_DIR/runs/cleanup-case" CODER_BIN="$CODER_BIN" FAKE_CODER_STATE="$FAKE_CODER_STATE" \
  bash "$HARNESS_DIR/cleanup.sh" >"$CASE_DIR/out/renamed-workspace.log" 2>&1; then
  fail_case "cleanup treated a renamed workspace ID as absent"
elif [[ ! -f "$FAKE_CODER_STATE/workspaces/v4c-w-renamed" ]]; then
  fail_case "cleanup deleted a renamed workspace"
elif [[ ! -f "$CASE_DIR/runs/cleanup-case/owned-resources.env" ]]; then
  fail_case "renamed workspace cleanup discarded the recovery manifest"
else
  pass "renamed workspace ID is not treated as absent"
fi

setup_case
write_manifest "$CASE_DIR/runs/cleanup-case"
seed_owned
mv "$FAKE_CODER_STATE/templates/v4c-clean" "$FAKE_CODER_STATE/templates/v4c-renamed"
if RUN_DIR="$CASE_DIR/runs/cleanup-case" CODER_BIN="$CODER_BIN" FAKE_CODER_STATE="$FAKE_CODER_STATE" \
  bash "$HARNESS_DIR/cleanup.sh" >"$CASE_DIR/out/renamed-template.log" 2>&1; then
  fail_case "cleanup treated a renamed template ID as absent"
elif [[ ! -f "$FAKE_CODER_STATE/templates/v4c-renamed" ]]; then
  fail_case "cleanup deleted a renamed template"
else
  pass "renamed template ID is not treated as absent"
fi

setup_case
write_manifest "$CASE_DIR/runs/cleanup-case"
seed_owned
touch "$FAKE_CODER_STATE/wrong_schema_list"
if RUN_DIR="$CASE_DIR/runs/cleanup-case" CODER_BIN="$CODER_BIN" FAKE_CODER_STATE="$FAKE_CODER_STATE" \
  bash "$HARNESS_DIR/cleanup.sh" >"$CASE_DIR/out/wrong-schema-list.log" 2>&1; then
  fail_case "cleanup treated a workspace row missing name as absence"
elif [[ ! -f "$FAKE_CODER_STATE/workspaces/v4c-w-clean" ]]; then
  fail_case "wrong-schema workspace list caused a delete"
else
  pass "workspace rows missing name or id fail cleanup"
fi

setup_case
write_manifest "$CASE_DIR/runs/cleanup-case"
seed_owned
touch "$FAKE_CODER_STATE/wrong_schema_templates"
if RUN_DIR="$CASE_DIR/runs/cleanup-case" CODER_BIN="$CODER_BIN" FAKE_CODER_STATE="$FAKE_CODER_STATE" \
  bash "$HARNESS_DIR/cleanup.sh" >"$CASE_DIR/out/wrong-schema-templates.log" 2>&1; then
  fail_case "cleanup treated a template row missing name as absence"
elif [[ ! -f "$FAKE_CODER_STATE/templates/v4c-clean" ]]; then
  fail_case "wrong-schema template list caused a delete"
else
  pass "template rows missing name or id fail cleanup"
fi

setup_case
set -m
env -u VARLOCK_V4_GITHUB_TOKEN -u VARLOCK_V4_CURSOR_API_KEY \
  CODER_BIN="$CODER_BIN" CURL_BIN="$CURL_BIN" \
  RUNS_ROOT="$RUNS_ROOT" EVIDENCE_DIR="$EVIDENCE_DIR" \
  FAKE_CODER_STATE="$FAKE_CODER_STATE" \
  VARLOCK_CODER_V4_LIVE=1 \
  VARLOCK_V4_GITHUB_TOKEN="$SYNTH_TOKEN" VARLOCK_V4_CURSOR_API_KEY="$SYNTH_CURSOR" FAKE_CODER_SLEEP=30 \
  RUN_ID="term1" TEMPLATE_NAME="v4c-term1" WS_NAME="v4c-w-term1" \
  bash "$HARNESS_DIR/run.sh" >"$CASE_DIR/out/term.log" 2>&1 &
harness_pid=$!
for _ in $(seq 1 80); do
  [[ -f "$FAKE_CODER_STATE/sleeping" ]] && break
  sleep 0.1
done
kill -TERM -- "-$harness_pid" 2>/dev/null || kill -TERM "$harness_pid" 2>/dev/null || true
set +e
wait "$harness_pid"
term_rc=$?
set -e
set +m
if [[ "$term_rc" -eq 0 ]]; then
  fail_case "TERM cleanup returned success"
elif [[ "$term_rc" -ne 143 && "$term_rc" -ne 130 ]]; then
  fail_case "TERM cleanup returned unexpected status $term_rc"
elif [[ -e "$FAKE_CODER_STATE/workspaces/v4c-w-term1" || -e "$FAKE_CODER_STATE/templates/v4c-term1" ]]; then
  fail_case "TERM cleanup left owned resources"
elif [[ "$(cat "$FAKE_CODER_STATE/workspace_deletes" 2>/dev/null || echo 0)" -gt 1 ]]; then
  fail_case "TERM cleanup deleted the workspace more than once"
else
  pass "TERM cleanup runs once and returns an interruption status"
fi

setup_case
if run_harness "$CASE_DIR/out/preflight.log" \
  VARLOCK_V4_GITHUB_TOKEN="$SYNTH_TOKEN" VARLOCK_V4_CURSOR_API_KEY="$SYNTH_CURSOR" FAKE_CURL_CODE=401 \
  RUN_ID="preflight1" TEMPLATE_NAME="v4c-preflight1" WS_NAME="v4c-w-preflight1"; then
  fail_case "failed GitHub preflight was accepted"
elif [[ -e "$FAKE_CODER_STATE/templates/v4c-preflight1" || -e "$CASE_DIR/runs/preflight1" ]]; then
  fail_case "failed GitHub preflight created resources"
else
  pass "failed GitHub preflight creates no Coder resources"
fi

setup_case
if run_harness "$CASE_DIR/out/uid-aggregate.log" \
  VARLOCK_V4_GITHUB_TOKEN="$SYNTH_TOKEN" VARLOCK_V4_CURSOR_API_KEY="$SYNTH_CURSOR" FAKE_BOUNDARY_MODE=uid-aggregate \
  RUN_ID="uid1" TEMPLATE_NAME="v4c-uid1" WS_NAME="v4c-w-uid1"; then
  fail_case "UID fallback evidence was accepted as the V4 boundary"
else
  pass "UID fallback evidence is ineligible for V4 acceptance"
fi

setup_case
if run_harness "$CASE_DIR/out/missing-inspect.log" \
  VARLOCK_V4_GITHUB_TOKEN="$SYNTH_TOKEN" VARLOCK_V4_CURSOR_API_KEY="$SYNTH_CURSOR" FAKE_BOUNDARY_MODE=missing-inspect \
  RUN_ID="inspect1" TEMPLATE_NAME="v4c-inspect1" WS_NAME="v4c-w-inspect1"; then
  fail_case "boundary evidence without a passing guest inspect was accepted"
else
  pass "acceptance requires trusted-side guest inspect evidence"
fi

setup_case
if run_harness "$CASE_DIR/out/missing-control.log" \
  VARLOCK_V4_GITHUB_TOKEN="$SYNTH_TOKEN" VARLOCK_V4_CURSOR_API_KEY="$SYNTH_CURSOR" FAKE_BOUNDARY_MODE=missing-control \
  RUN_ID="control1" TEMPLATE_NAME="v4c-control1" WS_NAME="v4c-w-control1"; then
  fail_case "control-plane evidence without HTTP 403 was accepted"
else
  pass "acceptance requires documented control-plane denial"
fi

setup_case
if run_harness "$CASE_DIR/out/missing-agent.log" \
  VARLOCK_V4_GITHUB_TOKEN="$SYNTH_TOKEN" VARLOCK_V4_CURSOR_API_KEY="$SYNTH_CURSOR" FAKE_BOUNDARY_MODE=missing-agent \
  RUN_ID="agent1" TEMPLATE_NAME="v4c-agent1" WS_NAME="v4c-w-agent1"; then
  fail_case "boundary evidence without a passing guest agent result was accepted"
else
  pass "acceptance requires a passing confined-guest Cursor Agent result"
fi

setup_case
if run_harness "$CASE_DIR/out/missing-cli.log" \
  VARLOCK_V4_GITHUB_TOKEN="$SYNTH_TOKEN" VARLOCK_V4_CURSOR_API_KEY="$SYNTH_CURSOR" FAKE_BOUNDARY_MODE=missing-cli \
  RUN_ID="cli1" TEMPLATE_NAME="v4c-cli1" WS_NAME="v4c-w-cli1"; then
  fail_case "boundary evidence without a passing guest CLI result was accepted"
else
  pass "acceptance requires a passing confined-guest GitHub CLI result"
fi

setup_case
if run_harness "$CASE_DIR/out/missing-cli-scan.log" \
  VARLOCK_V4_GITHUB_TOKEN="$SYNTH_TOKEN" VARLOCK_V4_CURSOR_API_KEY="$SYNTH_CURSOR" FAKE_BOUNDARY_MODE=missing-cli-scan \
  RUN_ID="cliscan1" TEMPLATE_NAME="v4c-cliscan1" WS_NAME="v4c-w-cliscan1"; then
  fail_case "boundary evidence without a trusted-side CLI output scan was accepted"
else
  pass "acceptance requires a trusted-side CLI output scan"
fi

setup_case
if run_harness "$CASE_DIR/out/missing-agent-scan.log" \
  VARLOCK_V4_GITHUB_TOKEN="$SYNTH_TOKEN" VARLOCK_V4_CURSOR_API_KEY="$SYNTH_CURSOR" FAKE_BOUNDARY_MODE=missing-agent-scan \
  RUN_ID="agentscan1" TEMPLATE_NAME="v4c-agentscan1" WS_NAME="v4c-w-agentscan1"; then
  fail_case "boundary evidence without a trusted-side agent output scan was accepted"
else
  pass "acceptance requires a trusted-side agent output scan"
fi

setup_case
if run_harness "$CASE_DIR/out/cursor-leak.log" \
  VARLOCK_V4_GITHUB_TOKEN="$SYNTH_TOKEN" VARLOCK_V4_CURSOR_API_KEY="$SYNTH_CURSOR" FAKE_LEAK_TOKEN="$SYNTH_CURSOR" \
  RUN_ID="cursorleak1" TEMPLATE_NAME="v4c-cursorleak1" WS_NAME="v4c-w-cursorleak1"; then
  fail_case "leaky Cursor key output was accepted"
else
  if contains_any_secret "$CASE_DIR/out/cursor-leak.log" || contains_any_secret "$CASE_DIR/evidence" || contains_any_secret "$CASE_DIR/runs"; then
    fail_case "Cursor key leak regression retained or displayed a synthetic credential"
  else
    pass "synthetic Cursor key leak is rejected before display and raw logs are removed"
  fi
fi

setup_case
if run_harness "$CASE_DIR/out/missing-cursor.log" \
  VARLOCK_V4_GITHUB_TOKEN="$SYNTH_TOKEN" \
  RUN_ID="nocursor1" TEMPLATE_NAME="v4c-nocursor1" WS_NAME="v4c-w-nocursor1"; then
  fail_case "live agent exercise without a disposable Cursor key was accepted"
elif [[ -e "$FAKE_CODER_STATE/templates/v4c-nocursor1" || -e "$CASE_DIR/runs/nocursor1" ]]; then
  fail_case "missing Cursor key still created Coder resources"
else
  pass "missing disposable Cursor key creates no Coder resources"
fi

setup_case
if run_harness "$CASE_DIR/out/generic-cli-denial.log" \
  VARLOCK_V4_GITHUB_TOKEN="$SYNTH_TOKEN" VARLOCK_V4_CURSOR_API_KEY="$SYNTH_CURSOR" FAKE_BOUNDARY_MODE=generic-cli-denial \
  RUN_ID="clideny1" TEMPLATE_NAME="v4c-clideny1" WS_NAME="v4c-w-clideny1"; then
  fail_case "generic HTTP 403 CLI denial evidence was accepted as a proxy block"
else
  pass "generic HTTP 403 CLI denial is not accepted as a proxy block"
fi

setup_case
hang_start="$(date +%s)"
set +e
python3 "$HARNESS_DIR/../workload/run_timeout.py" 60 "hang regression" -- \
  env -u VARLOCK_V4_GITHUB_TOKEN -u VARLOCK_V4_CURSOR_API_KEY \
  CODER_BIN="$CODER_BIN" CURL_BIN="$CURL_BIN" \
  RUNS_ROOT="$RUNS_ROOT" EVIDENCE_DIR="$EVIDENCE_DIR" \
  FAKE_CODER_STATE="$FAKE_CODER_STATE" \
  VARLOCK_CODER_V4_LIVE=1 \
  VARLOCK_V4_GITHUB_TOKEN="$SYNTH_TOKEN" VARLOCK_V4_CURSOR_API_KEY="$SYNTH_CURSOR" \
  FAKE_BOUNDARY_MODE=hang \
  BOUNDARY_TIMEOUT_SEC=2 \
  RUN_ID="hang1" TEMPLATE_NAME="v4c-hang1" WS_NAME="v4c-w-hang1" \
  bash "$HARNESS_DIR/run.sh" >"$CASE_DIR/out/hang.log" 2>&1
hang_rc=$?
set -e
hang_elapsed=$(( $(date +%s) - hang_start ))
if [[ "$hang_rc" -eq 124 ]]; then
  fail_case "hung boundary exercise exceeded the outer regression deadline"
elif [[ "$hang_rc" -eq 0 ]]; then
  fail_case "hung boundary exercise was accepted"
elif [[ "$hang_elapsed" -gt 45 ]]; then
  fail_case "hung boundary exercise returned only after ${hang_elapsed}s"
elif ! grep -q 'timed out' "$CASE_DIR/out/hang.log"; then
  fail_case "hung boundary exercise did not report a timeout"
  cat "$CASE_DIR/out/hang.log" >&2 || true
elif contains_any_secret "$CASE_DIR/out/hang.log" || contains_any_secret "$CASE_DIR/evidence" || contains_any_secret "$CASE_DIR/runs"; then
  fail_case "hung boundary exercise leaked the synthetic token"
elif [[ -e "$FAKE_CODER_STATE/workspaces/v4c-w-hang1" || -e "$FAKE_CODER_STATE/templates/v4c-hang1" ]]; then
  fail_case "hung boundary exercise left owned resources"
else
  pass "hung boundary exercise times out, cleans owned resources, and does not hang"
fi

if ((fail)); then
  exit 1
fi
printf 'V4 behavioral checks passed.\n'
