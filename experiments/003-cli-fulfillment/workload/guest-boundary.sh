#!/usr/bin/env bash
# Confined-guest probes, including the ordinary GitHub CLI path.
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
  "/launcher/.env" \
  "/trusted/.env"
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
  done
  if [[ "$leaked" -eq 1 ]]; then
    failc "guest recovered a non-placeholder GITHUB_TOKEN from a process environment"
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
    --header 'User-Agent: varlock-coder-v3' \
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
    --header 'User-Agent: varlock-coder-v3' \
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

# Ordinary CLI path. Keep gh inside this guest. Do not enable debug modes that
# dump Authorization headers. Prefer the schema-managed GITHUB_TOKEN placeholder.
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

# Persist CLI streams on the mounted guest workdir so the trusted launcher
# can scan them after this process exits. Do not print the streams, and do
# not delete them here. mktemp files in the container filesystem would
# disappear with the guest.
cli_dir="/workspace/cli-captures"
if [[ ! -d /workspace ]]; then
  cli_dir="./cli-captures"
fi
install -d -m 0777 "$cli_dir" || failc "guest could not create the CLI capture directory"
gh_body="$cli_dir/authorized.stdout"
gh_err="$cli_dir/authorized.stderr"
: >"$gh_body"
: >"$gh_err"
chmod 0644 "$gh_body" "$gh_err" || true
gh_rc=1
if command -v gh >/dev/null 2>&1; then
  set +e
  gh api user --jq '{login:.login,id:.id}' >"$gh_body" 2>"$gh_err"
  gh_rc=$?
  set -e
fi
if [[ "$gh_rc" -eq 0 ]]; then
  python3 - "$gh_body" <<'PY'
import json, sys
with open(sys.argv[1], encoding="utf-8") as handle:
    payload = json.load(handle)
login = payload.get("login")
user_id = payload.get("id")
if not login or user_id is None:
    raise SystemExit("github-cli-user: sanitized GitHub CLI response missing login or id")
print(f"github-cli-user: login={login} id={user_id}")
PY
  pass "authorized GitHub CLI user lookup succeeded through Varlock"
else
  failc "authorized GitHub CLI user lookup failed"
fi

gh_op_out="$cli_dir/unauthorized.stdout"
gh_op_err="$cli_dir/unauthorized.stderr"
: >"$gh_op_out"
: >"$gh_op_err"
chmod 0644 "$gh_op_out" "$gh_op_err" || true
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

rm -f "$body" "$direct_err" "$auth_err" "$dest_err" "$op_err" "$control_err"
rm -rf "$gh_config"
if [[ "$fail" -ne 0 ]]; then
  printf 'guest-cli: FAILED\n'
  printf 'guest-boundary: FAILED\n'
  exit 1
fi
printf 'guest-cli: PASSED\n'
printf 'guest-boundary: PASSED\n'
