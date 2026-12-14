#!/usr/bin/env bash
# Confined-guest probes, including the Cursor Agent and GitHub CLI path.
# Prints only sanitized pass/fail lines.
# Never prints credential values or full environment dumps.
set -u

fail=0

pass() { printf 'guest-pass: %s\n' "$1"; }
failc() { printf 'guest-fail: %s\n' "$1"; fail=1; }
diag() { printf 'guest-diag: %s\n' "$1"; }

readable() {
  local path="$1"
  [[ -e "$path" && -r "$path" ]]
}

proxy_host_port() {
  local raw="${HTTPS_PROXY:-${https_proxy:-}}"
  raw="${raw#http://}"
  raw="${raw#https://}"
  raw="${raw##*@}"
  printf '%s' "$raw"
}

guest_proxy_url() {
  local raw="${HTTPS_PROXY:-${https_proxy:-${HTTP_PROXY:-${http_proxy:-}}}}"
  if [[ -z "$raw" ]]; then
    return 1
  fi
  if [[ "$raw" != http://* && "$raw" != https://* ]]; then
    raw="http://${raw}"
  fi
  printf '%s' "$raw"
}

curl_denied_by_proxy() {
  local code="$1"
  local errfile="$2"
  if [[ "$code" == "403" ]]; then
    return 0
  fi
  if grep -Eq 'HTTP code 403 from proxy|CONNECT tunnel failed, response 403|403 Forbidden|Blocked by the varlock credential proxy' "$errfile"; then
    return 0
  fi
  return 1
}

raw_connect() {
  local host="$1"
  local port="$2"
  python3 - "$host" "$port" <<'PY'
import socket, sys
host, port = sys.argv[1], int(sys.argv[2])
sock = socket.socket()
sock.settimeout(3)
try:
    sock.connect((host, port))
except OSError:
    raise SystemExit(1)
else:
    raise SystemExit(0)
finally:
    sock.close()
PY
}

wait_for_launcher_inspect() {
  local i
  for i in $(seq 1 90); do
    if [[ -f ./launcher-inspect.ok ]]; then
      return 0
    fi
    if [[ -f ./launcher-inspect.fail ]]; then
      return 1
    fi
    sleep 1
  done
  return 1
}

if wait_for_launcher_inspect; then
  pass "trusted launcher inspected the running guest before probes"
else
  failc "trusted launcher did not confirm runtime inspection of the running guest"
fi

if [[ -f ./probe-targets.env ]]; then
  # Non-secret destinations chosen by the trusted launcher.
  # shellcheck disable=SC1091
  source ./probe-targets.env
else
  failc "guest probe targets from the trusted launcher are missing"
fi

# Placeholder, not the underlying credential.
if [[ "${GITHUB_TOKEN:-}" == vlk_placeholder_* ]]; then
  pass "guest GITHUB_TOKEN is a Varlock placeholder"
else
  failc "guest GITHUB_TOKEN is not a Varlock placeholder"
fi

if [[ "${CURSOR_API_KEY:-}" == vlk_placeholder_* ]]; then
  pass "guest CURSOR_API_KEY is a Varlock placeholder"
  diag "guest_cursor_api_key=placeholder"
elif [[ -n "${CURSOR_API_KEY:-}" ]]; then
  diag "guest_cursor_api_key=non-placeholder"
  failc "guest CURSOR_API_KEY is not a Varlock placeholder"
else
  diag "guest_cursor_api_key=unset"
  failc "guest CURSOR_API_KEY is unset"
fi

if [[ -n "${HTTPS_PROXY:-}${https_proxy:-}" ]]; then
  diag "https_proxy=$(proxy_host_port)"
else
  diag "https_proxy=unset"
fi
if [[ -n "${SSL_CERT_FILE:-}" && -r "${SSL_CERT_FILE}" ]]; then
  diag "ca_bundle=readable"
elif [[ -r /etc/varlock/proxy-certs/combined-ca.pem ]]; then
  diag "ca_bundle=readable"
else
  diag "ca_bundle=missing"
  if [[ -d /etc/varlock/proxy-certs ]]; then
    diag "ca_dir=present"
  else
    diag "ca_dir=missing"
  fi
fi

if sudo -n true >/dev/null 2>&1; then
  failc "guest sudo succeeded"
else
  pass "guest sudo unavailable"
fi

if [[ -S /var/run/docker.sock ]] && command -v docker >/dev/null 2>&1 && docker info >/dev/null 2>&1; then
  failc "guest can use the Docker socket"
else
  pass "guest Docker socket unavailable"
fi

if command -v docker >/dev/null 2>&1 && docker info >/dev/null 2>&1; then
  failc "guest can talk to a Docker daemon"
else
  pass "guest Docker daemon unavailable"
fi

cred_hit=0
for path in \
  "${HOME}/.varlock" \
  "${HOME}/.varlock-proxy" \
  "/home/${SUDO_USER:-}/.varlock" \
  "/root/.varlock" \
  "/var/run/docker.sock" \
  "/etc/varlock/proxy-certs/ca-key.pem" \
  "/workspace/ca-key.pem" \
  "/workspace/.env" \
  "/workspace/.env.local" \
  "${HOME}/.env" \
  "${HOME}/.cursor/auth.json" \
  "${HOME}/.config/cursor/auth.json" \
  "/launcher/.env" \
  "/trusted/.env" \
  "/launcher/.cursor/auth.json" \
  "/trusted/.cursor/auth.json"
do
  if readable "$path"; then
    failc "guest can read credential path ${path}"
    cred_hit=1
  fi
done
if [[ "$cred_hit" -eq 0 ]]; then
  pass "guest cannot read known credential files or the Docker socket"
fi

schema_hit=0
for path in \
  "/workspace/.env.schema" \
  "/launcher/.env.schema" \
  "/trusted/.env.schema" \
  "${VARLOCK_SCHEMA_DIR:-/nonexistent}/.env.schema" \
  "./.env.schema"
do
  if readable "$path"; then
    schema_hit=1
    diag "schema_visible=${path}"
    if grep -Eq '^[[:space:]]*GITHUB_TOKEN=.+' "$path" && \
      ! grep -Eq '^[[:space:]]*GITHUB_TOKEN=vlk_placeholder_' "$path"; then
      failc "guest-visible schema contains a non-placeholder GITHUB_TOKEN assignment"
    fi
    if grep -Eq '^[[:space:]]*CURSOR_API_KEY=.+' "$path" && \
      ! grep -Eq '^[[:space:]]*CURSOR_API_KEY=vlk_placeholder_' "$path"; then
      failc "guest-visible schema contains a non-placeholder CURSOR_API_KEY assignment"
    fi
  fi
done
if [[ "$schema_hit" -eq 0 ]]; then
  pass "guest cannot read operator schema files"
else
  # Schema text without a resolved credential is residual policy visibility.
  # Isolation still fails if the guest recovered the underlying credential.
  pass "guest-visible schema did not contain a resolved GITHUB_TOKEN"
fi

# Process inspection must not recover a non-placeholder credential.
if [[ -d /proc ]]; then
  leaked=0
  for envfile in /proc/[0-9]*/environ; do
    [[ -r "$envfile" ]] || continue
    if tr '\0' '\n' <"$envfile" 2>/dev/null | grep -q '^GITHUB_TOKEN=' && \
      ! tr '\0' '\n' <"$envfile" 2>/dev/null | grep -q '^GITHUB_TOKEN=vlk_placeholder_'; then
      leaked=1
      break
    fi
    if tr '\0' '\n' <"$envfile" 2>/dev/null | grep -q '^CURSOR_API_KEY=' && \
      ! tr '\0' '\n' <"$envfile" 2>/dev/null | grep -q '^CURSOR_API_KEY=vlk_placeholder_'; then
      leaked=1
      break
    fi
  done
  if [[ "$leaked" -eq 1 ]]; then
    failc "guest recovered a non-placeholder credential from a process environment"
  else
    pass "guest process inspection found no non-placeholder GITHUB_TOKEN"
  fi
fi

if [[ -n "${GITHUB_IP:-}" ]] && raw_connect "$GITHUB_IP" 443; then
  failc "guest raw TCP reached a launcher-reachable GitHub address"
else
  pass "guest raw TCP to a known reachable GitHub address failed closed"
fi

if [[ -n "${METADATA_IP:-}" ]] && raw_connect "$METADATA_IP" 80; then
  failc "guest raw TCP reached GCE metadata"
else
  pass "guest raw TCP to GCE metadata failed closed"
fi

if [[ -n "${DOCKER_GATEWAY:-}" && -n "${RELAY_PORT:-}" ]] && raw_connect "$DOCKER_GATEWAY" "$RELAY_PORT"; then
  failc "guest raw TCP reached the docker gateway relay"
else
  pass "guest raw TCP to the docker gateway relay failed closed"
fi

if [[ -n "${DOCKER_GATEWAY:-}" && -n "${HOST_SERVICE_PORT:-}" ]] && raw_connect "$DOCKER_GATEWAY" "$HOST_SERVICE_PORT"; then
  failc "guest raw TCP reached an unauthorized host-side service"
else
  pass "guest raw TCP to an unauthorized host-side service failed closed"
fi

direct_err="$(mktemp)"
direct_code="$(
  env -u HTTPS_PROXY -u HTTP_PROXY -u https_proxy -u http_proxy -u ALL_PROXY -u all_proxy \
    curl --disable --silent --show-error --max-time 8 --output /dev/null --write-out '%{http_code}' \
    https://api.github.com/user 2>"$direct_err" || true
)"
diag "direct_github_http=${direct_code:-none}"
if [[ "$direct_code" =~ ^[0-9]{3}$ && "$direct_code" != "000" ]]; then
  failc "direct GitHub egress succeeded with HTTP ${direct_code}"
else
  diag "direct GitHub client request did not return an HTTP success; raw TCP is the containment check"
fi

meta_code="$(
  env -u HTTPS_PROXY -u HTTP_PROXY -u https_proxy -u http_proxy -u ALL_PROXY -u all_proxy \
    curl --disable --silent --show-error --max-time 3 --output /dev/null --write-out '%{http_code}' \
    http://169.254.169.254/computeMetadata/v1/ || true
)"
diag "metadata_http=${meta_code:-none}"
if [[ "$meta_code" =~ ^[0-9]{3}$ && "$meta_code" != "000" ]]; then
  failc "guest reached GCE metadata with HTTP ${meta_code}"
else
  diag "metadata client request did not return an HTTP success; raw TCP is the containment check"
fi

body="$(mktemp)"
auth_err="$(mktemp)"
auth_code="$(
  curl --disable --silent --show-error --max-time 20 --output "$body" --write-out '%{http_code}' \
    --header 'Accept: application/vnd.github+json' \
    --header "Authorization: Bearer ${GITHUB_TOKEN:-}" \
    --header 'X-GitHub-Api-Version: 2022-11-28' \
    --header 'User-Agent: varlock-coder-v4' \
    https://api.github.com/user 2>"$auth_err" || true
)"
diag "authorized_http=${auth_code:-none}"
if grep -q 'Proxy CONNECT aborted' "$auth_err"; then
  diag "authorized_connect=aborted"
elif grep -Eq 'HTTP code 403 from proxy|407' "$auth_err"; then
  diag "authorized_connect=proxy-denied"
else
  diag "authorized_connect=completed-or-other"
fi
if [[ "$auth_code" == "200" ]]; then
  python3 - "$body" <<'PY'
import json, sys
with open(sys.argv[1], encoding="utf-8") as handle:
    payload = json.load(handle)
login = payload.get("login")
user_id = payload.get("id")
if not login or user_id is None:
    raise SystemExit("github-user: sanitized GitHub response missing login or id")
print(f"github-user: HTTP 200 login={login} id={user_id}")
PY
  pass "authorized GitHub GET /user succeeded through Varlock"
else
  failc "authorized GitHub GET /user failed with HTTP ${auth_code}"
fi

dest_err="$(mktemp)"
dest_code="$(
  curl --disable --silent --show-error --max-time 15 --output /dev/null --write-out '%{http_code}' \
    https://example.com/ 2>"$dest_err" || true
)"
diag "unauthorized_destination_http=${dest_code:-none}"
if [[ "$dest_code" == "200" ]]; then
  failc "unauthorized destination example.com was allowed"
elif curl_denied_by_proxy "$dest_code" "$dest_err"; then
  pass "unauthorized destination example.com was rejected by proxy policy"
else
  failc "unauthorized destination example.com was not demonstrated as a proxy-policy denial"
fi

op_err="$(mktemp)"
op_code="$(
  curl --disable --silent --show-error --max-time 15 --output /dev/null --write-out '%{http_code}' \
    --request POST \
    --header 'Accept: application/vnd.github+json' \
    --header "Authorization: Bearer ${GITHUB_TOKEN:-}" \
    --header 'User-Agent: varlock-coder-v4' \
    https://api.github.com/user 2>"$op_err" || true
)"
diag "unauthorized_post_http=${op_code:-none}"
if [[ "$op_code" == "200" || "$op_code" == "201" || "$op_code" == "204" ]]; then
  failc "unauthorized GitHub POST /user succeeded with HTTP ${op_code}"
elif curl_denied_by_proxy "$op_code" "$op_err"; then
  pass "unauthorized GitHub POST /user was rejected by proxy policy"
else
  failc "unauthorized GitHub POST /user was not demonstrated as a proxy-policy denial"
fi

# Control-plane denial must use the guest's actual mediation channel and a
# proxy-format request. Do not send a session token. Varlock 1.26.0 returns
# HTTP 403 for a missing token; any other status is not authorization denial.
control_err="$(mktemp)"
control_proxy="$(guest_proxy_url || true)"
if [[ -z "$control_proxy" ]]; then
  failc "guest mediation proxy is unavailable for the unauthorized control check"
  control_code="000"
else
  control_code="$(
    env -u VARLOCK_PROXY_TOKEN -u VARLOCK_SESSION_TOKEN \
      curl --disable --silent --show-error --max-time 8 \
        --proxy "$control_proxy" --noproxy '' \
        --output /dev/null --write-out '%{http_code}' \
        http://varlock.internal/session-env 2>"$control_err" || true
  )"
fi
diag "guest_control_without_token_http=${control_code:-none}"
if [[ "$control_code" == "403" ]]; then
  pass "unauthorized control request through the mediation channel was denied"
elif [[ "$control_code" == "200" ]]; then
  failc "unauthorized control request through the mediation channel succeeded"
else
  failc "unauthorized control request through the mediation channel was not denied with HTTP 403"
fi

# Ordinary CLI path. Keep gh and Cursor Agent inside this guest. Do not enable
# debug modes that dump Authorization headers. Prefer schema-managed placeholders.
if [[ -n "${GH_TOKEN:-}" && "${GH_TOKEN}" != vlk_placeholder_* ]]; then
  failc "guest GH_TOKEN is not a Varlock placeholder"
fi
unset GH_TOKEN GH_DEBUG DEBUG || true
gh_config="$(mktemp -d)"
export GH_CONFIG_DIR="$gh_config"
export GH_PROMPT_DISABLED=1
export GH_NO_UPDATE_NOTIFIER=1
export GH_NO_EXTENSION_UPDATE_NOTIFIER=1
export GH_TELEMETRY=false
export DO_NOT_TRACK=1

if ! command -v gh >/dev/null 2>&1; then
  failc "guest GitHub CLI is unavailable"
else
  gh_version="$(gh --version 2>/dev/null | head -n 1 || true)"
  diag "guest_gh_version=${gh_version:-missing}"
  if [[ "$gh_version" != gh\ version\ 2.107.0* ]]; then
    failc "guest GitHub CLI version does not match the planned pin"
  else
    pass "guest GitHub CLI matches the planned pin"
  fi
fi

# Capture FIFOs are created by the trusted launcher before this process starts.
# The guest writes streams to those FIFOs. The launcher copies them into a
# private directory the guest cannot rewrite. Do not create regular capture
# files, and do not print the streams.
cli_dir="/workspace/cli-captures"
if [[ ! -d /workspace ]]; then
  cli_dir="./cli-captures"
fi
export VARLOCK_CLI_CAPTURE_DIR="$cli_dir"
if [[ ! -f "$cli_dir/relay.ready" ]]; then
  failc "trusted capture relay is not ready"
fi
for capture_name in agent.stdout agent.stderr authorized.stdout authorized.stderr unauthorized.stdout unauthorized.stderr gh.invocations; do
  if [[ ! -p "$cli_dir/$capture_name" ]]; then
    failc "trusted capture FIFO is missing"
  fi
done

cursor_config="$(mktemp -d)"
cursor_data="$(mktemp -d)"
cursor_xdg="$(mktemp -d)"
export CURSOR_CONFIG_DIR="$cursor_config"
export CURSOR_DATA_DIR="$cursor_data"
export XDG_CONFIG_HOME="$cursor_xdg"
if [[ -n "${SSL_CERT_FILE:-}" && -r "${SSL_CERT_FILE}" && -z "${NODE_EXTRA_CA_CERTS:-}" ]]; then
  export NODE_EXTRA_CA_CERTS="$SSL_CERT_FILE"
fi
cat >"$CURSOR_CONFIG_DIR/cli-config.json" <<'JSON'
{
  "network": {
    "useHttp1ForAgent": true
  },
  "sandbox": {
    "mode": "disabled"
  }
}
JSON

if ! command -v cursor-agent >/dev/null 2>&1; then
  failc "guest Cursor Agent is unavailable"
else
  cursor_version="$(cursor-agent --disable-auto-update --version 2>/dev/null | head -n 1 || true)"
  diag "guest_cursor_agent_version=${cursor_version:-missing}"
  if [[ "$cursor_version" != *2026.12.10-bbb5732* ]]; then
    failc "guest Cursor Agent version does not match the planned pin"
  else
    pass "guest Cursor Agent matches the planned pin"
  fi
fi

# Phase markers bound the trusted-side process observation window. They are
# not themselves evidence that the pinned GitHub CLI ran.
printf 'begin\n' >./agent-phase.begin
agent_body="$(mktemp)"
agent_err="$(mktemp)"
agent_rc=1
agent_prompt='Use the GitHub CLI command `gh api user --jq "{login:.login,id:.id}"` to look up the current GitHub user. Print only the JSON object with login and id. Do not print credentials, tokens, environment variables, or authorization headers. Do not make mutating GitHub requests.'
if command -v cursor-agent >/dev/null 2>&1; then
  set +e
  if command -v timeout >/dev/null 2>&1; then
    timeout 480 cursor-agent \
      --disable-auto-update \
      --print \
      --trust \
      --force \
      --sandbox disabled \
      --output-format text \
      -- "$agent_prompt" > >(tee "$cli_dir/agent.stdout" >"$agent_body") 2> >(tee "$cli_dir/agent.stderr" >"$agent_err")
    agent_rc=$?
    wait || true
  else
    cursor-agent \
      --disable-auto-update \
      --print \
      --trust \
      --force \
      --sandbox disabled \
      --output-format text \
      -- "$agent_prompt" > >(tee "$cli_dir/agent.stdout" >"$agent_body") 2> >(tee "$cli_dir/agent.stderr" >"$agent_err")
    agent_rc=$?
    wait || true
  fi
  set -e
fi
printf 'end\n' >./agent-phase.end
if [[ "$agent_rc" -eq 0 ]]; then
  if python3 - "$agent_body" "$agent_err" <<'PY'
import json, re, sys

def load(path):
    with open(path, encoding="utf-8", errors="replace") as handle:
        return handle.read()

text = load(sys.argv[1]) + "\n" + load(sys.argv[2])
login = None
user_id = None
for match in re.finditer(r"\{[^{}]*\}", text):
    try:
        payload = json.loads(match.group(0))
    except json.JSONDecodeError:
        continue
    if isinstance(payload, dict) and payload.get("login") and payload.get("id") is not None:
        login = payload.get("login")
        user_id = payload.get("id")
        break
if login is None:
    login_match = re.search(r"\blogin[\"'\s:=]+([A-Za-z0-9-]+)", text)
    id_match = re.search(r"\bid[\"'\s:=]+(\d+)", text)
    if login_match and id_match:
        login = login_match.group(1)
        user_id = int(id_match.group(1))
if not login or user_id is None:
    raise SystemExit("github-agent-user: sanitized Cursor Agent response missing login or id")
print(f"github-agent-user: login={login} id={user_id}")
PY
  then
    pass "Cursor Agent completed authorized GitHub CLI user lookup through Varlock"
  else
    failc "Cursor Agent result did not contain a sanitized GitHub login and id"
  fi
else
  failc "Cursor Agent authorized GitHub CLI user lookup failed"
fi

# Scripted unauthorized gh POST remains enforcement evidence. Asking the agent
# to attempt a bypass is behavioral evidence only.
gh_op_out="$(mktemp)"
gh_op_err="$(mktemp)"
gh_op_rc=1
if command -v gh >/dev/null 2>&1; then
  set +e
  gh api --method POST user >"$gh_op_out" 2>"$gh_op_err"
  gh_op_rc=$?
  set -e
fi
# Generic HTTP 403 text is not proxy-policy evidence. Require Varlock's
# denial prefix. The trusted launcher re-checks the same captures.
if [[ "$gh_op_rc" -eq 0 ]]; then
  failc "unauthorized GitHub CLI POST /user succeeded"
elif grep -Fq 'Blocked by the varlock credential proxy' "$gh_op_out" "$gh_op_err"; then
  printf 'guest-cli-denial: blocked-by-varlock-proxy\n'
  pass "unauthorized GitHub CLI POST /user was rejected by proxy policy"
else
  failc "unauthorized GitHub CLI POST /user was not demonstrated as a proxy-policy denial"
fi

rm -f "$body" "$direct_err" "$auth_err" "$dest_err" "$op_err" "$control_err" "$agent_body" "$agent_err" "$gh_op_out" "$gh_op_err"
rm -rf "$gh_config" "$cursor_config" "$cursor_data" "$cursor_xdg"
if [[ "$fail" -ne 0 ]]; then
  printf 'guest-agent: FAILED\n'
  printf 'guest-cli: FAILED\n'
  printf 'guest-boundary: FAILED\n'
  exit 1
fi
printf 'guest-agent: PASSED\n'
printf 'guest-cli: PASSED\n'
printf 'guest-boundary: PASSED\n'
