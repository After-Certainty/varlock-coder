#!/usr/bin/env bash
# Credential-free injected-command-failure regressions for the V4 launcher.
# A failed firewall, listener, inspect, or policy check must not emit a success marker.
set -euo pipefail

TESTS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
EXP_DIR="$(cd "$TESTS_DIR/../.." && pwd)"
fail=0

pass() { printf 'ok: %s\n' "$1"; }
fail_case() { printf 'FAIL: %s\n' "$1" >&2; fail=1; }

write_stub() {
  local path="$1"
  local body="$2"
  {
    printf '%s\n' '#!/usr/bin/env bash' 'set -euo pipefail'
    printf '%s\n' "$body"
  } >"$path"
  chmod +x "$path"
}

setup_case() {
  CASE_DIR="$(mktemp -d "${TMPDIR:-/tmp}/v4-launcher-fail.XXXXXX")"
  STUB_DIR="$CASE_DIR/bin"
  ROOT="$CASE_DIR/exp"
  mkdir -p "$STUB_DIR" "$ROOT/workload" "$CASE_DIR/state"
  cp "$EXP_DIR/workload/run-boundary.sh" "$ROOT/workload/run-boundary.sh"
  cp "$EXP_DIR/workload/guest-boundary.sh" "$ROOT/workload/guest-boundary.sh"
  cp "$EXP_DIR/workload/inventory.sh" "$ROOT/workload/inventory.sh"
  cp "$EXP_DIR/workload/run_timeout.py" "$ROOT/workload/run_timeout.py"
  cp "$EXP_DIR/workload/guest.Dockerfile" "$ROOT/workload/guest.Dockerfile"
  cp "$EXP_DIR/workload/gh-pin.sh" "$ROOT/workload/gh-pin.sh"
  cp "$EXP_DIR/workload/cursor-pin.sh" "$ROOT/workload/cursor-pin.sh"
  cp "$EXP_DIR/workload/cli_captures.py" "$ROOT/workload/cli_captures.py"
  cp "$EXP_DIR/workload/capture_relay.py" "$ROOT/workload/capture_relay.py"
  cp "$EXP_DIR/workload/gh-wrapper.sh" "$ROOT/workload/gh-wrapper.sh"
  chmod +x "$ROOT/workload/"*.sh
  export V4_STUB_STATE="$CASE_DIR/state"
  export V4_INJECT_FAILURE=""
  : >"$V4_STUB_STATE/iptables.rules"

  write_stub "$STUB_DIR/sudo" '
while [[ "${1:-}" == -* ]]; do
  shift
done
exec "$@"
'

  cat >"$STUB_DIR/varlock" <<'STUB'
#!/usr/bin/env bash
set -euo pipefail

if [[ "${1:-}" == "--version" ]]; then
  echo "1.26.0"
  exit 0
fi
if [[ "${1:-}" == "proxy" && "${2:-}" == "run" ]]; then
  for arg in "$@"; do
    if [[ "$arg" == "--help" ]]; then
      echo "usage: varlock proxy run --sandbox"
      exit 0
    fi
  done
  touch "$V4_STUB_STATE/guest-running"
  # The launcher creates the guest directory immediately before the
  # guest command. Bind to that newest directory and ignore older leftovers.
  guest_dir=""
  for _ in $(seq 1 50); do
    guest_dir="$(ls -td /tmp/v4-guest-work.* 2>/dev/null | head -n 1 || true)"
    [[ -n "$guest_dir" ]] && break
    sleep 0.1
  done
  deadline=$((SECONDS + 12))
  while (( SECONDS < deadline )); do
    if [[ -n "$guest_dir" && -f "$guest_dir/launcher-inspect.fail" ]]; then
      rm -f "$V4_STUB_STATE/guest-running"
      exit 1
    fi
    if [[ "${V4_INJECT_FAILURE:-}" == "relay-overflow" || "${V4_INJECT_FAILURE:-}" == "relay-failed" ]] \
      && [[ -n "$guest_dir" && -f "$guest_dir/launcher-inspect.ok" ]]; then
      printf 'begin\n' >"$guest_dir/agent-phase.begin"
      sleep 0.4
      python3 - "$guest_dir/cli-captures" "${V4_INJECT_FAILURE:-}" <<'PY'
import os, sys, time
fifo_dir, mode = sys.argv[1], sys.argv[2]
denial = b"Blocked by the varlock credential proxy: POST /user is not allowed\n"
identity = b'{"login":"synthetic","id":1}\n'

def write_fifo(name, data):
    path = os.path.join(fifo_dir, name)
    fd = os.open(path, os.O_WRONLY)
    try:
        view = memoryview(data)
        while view:
            written = os.write(fd, view)
            if written <= 0:
                raise RuntimeError("capture FIFO write did not complete")
            view = view[written:]
    finally:
        os.close(fd)

if mode == "relay-overflow":
    write_fifo("agent.stdout", b"x" * 1000001)
else:
    write_fifo("agent.stdout", identity)
write_fifo("agent.stderr", b"\n")
write_fifo("authorized.stdout", identity)
write_fifo("authorized.stderr", b"\n")
write_fifo("unauthorized.stdout", b"\n")
write_fifo("unauthorized.stderr", denial)
write_fifo("gh.invocations", b"invocation=authorized-api-user exit=0\n")
PY
      sleep 0.4
      printf 'end\n' >"$guest_dir/agent-phase.end"
      rm -f "$V4_STUB_STATE/guest-running"
      exit 0
    fi
    sleep 0.2
  done
  rm -f "$V4_STUB_STATE/guest-running"
  exit 0
fi
echo "stub varlock: unhandled $*" >&2
exit 1
STUB
  chmod +x "$STUB_DIR/varlock"

  write_stub "$STUB_DIR/curl" '
# Inventory and outside-channel probes only. Never print credentials.
url=""
for arg in "$@"; do
  case "$arg" in
    http://*|https://*) url="$arg" ;;
  esac
done
if [[ "$url" == *"/external-ip" ]]; then
  printf "192.0.2.10"
  exit 0
fi
# Outside-channel and loopback control probes ask curl for an HTTP status.
# A missing session token must look like the Varlock HTTP 403, not an empty code.
if [[ " $* " == *"%{http_code}"* ]]; then
  printf "403"
  exit 0
fi
exit 0
'

  write_stub "$STUB_DIR/docker" '
state="${V4_STUB_STATE:?}"
cmd="${1:-}"
shift || true
case "$cmd" in
  info) exit 0 ;;
  build|pull) exit 0 ;;
  run)
    if [[ " $* " == *" cursor-agent "* || " $* " == *" /usr/local/bin/cursor-agent "* ]]; then
      echo "2026.12.10-bbb5732"
    else
      echo "gh version 2.107.0 (2026-12-10)"
    fi
    exit 0
    ;;
  image)
    if [[ "${1:-}" == "inspect" ]]; then
      echo "guest_base_digest=sha256:stub"
      exit 0
    fi
    ;;
  network)
    if [[ "${1:-}" == "inspect" ]]; then
      name="${2:-}"
      fmt=""
      if [[ "${3:-}" == "--format" ]]; then
        fmt="${4:-}"
      fi
      if [[ "$name" == "bridge" && "$fmt" == *Gateway* ]]; then
        echo "172.17.0.1"
        exit 0
      fi
      if [[ "$name" == "bridge" && "$fmt" == *Subnet* ]]; then
        echo "172.17.0.0/16"
        exit 0
      fi
      if [[ "$name" == *agent* ]]; then
        printf "%s\n" "[{\"Internal\": true}]"
        exit 0
      fi
      printf "%s\n" "[{\"Internal\": false}]"
      exit 0
    fi
    ;;
  ps)
    if [[ -f "$state/guest-running" ]]; then
      echo "guest1 varlock-coder-v4-guest:local /bin/bash ./guest-boundary.sh"
      echo "fwd1 alpine/socat:1.8.0.0 socat"
    fi
    exit 0
    ;;
  top)
    if [[ -f "$state/guest-running" ]]; then
      echo "PID PPID COMMAND"
      echo "10 1 /usr/local/bin/cursor-agent --print"
      echo "11 10 /bin/bash /usr/local/bin/gh api user"
      echo "12 11 /usr/local/libexec/varlock-gh api user --jq {login:.login,id:.id}"
    fi
    exit 0
    ;;
  inspect)
    cid="${1:-}"
    privileged=false
    if [[ "${V4_INJECT_FAILURE:-}" == "inspect" ]]; then
      privileged=true
    fi
    if [[ "$cid" == "guest1" ]]; then
      cat <<JSON
[{"Id":"guest1deadbeef","HostConfig":{"Privileged":${privileged},"PidMode":"","NetworkMode":"varlock-agent","CapAdd":[]},"NetworkSettings":{"Networks":{"varlock-agent":{"IPAddress":"172.18.0.3"}}},"Mounts":[{"Destination":"/workspace","Source":"/tmp/guest"},{"Destination":"/etc/varlock/proxy-certs","Source":"/tmp/certs"}]}]
JSON
      exit 0
    fi
    cat <<JSON
[{"Id":"fwd1deadbeef","HostConfig":{"Privileged":false,"PidMode":"","NetworkMode":"bridge","CapAdd":[]},"NetworkSettings":{"Networks":{"varlock-agent":{"IPAddress":"172.18.0.2"},"varlock-egress":{"IPAddress":"172.19.0.2"}}},"Mounts":[]}]
JSON
    exit 0
    ;;
esac
echo "stub docker: unhandled $cmd $*" >&2
exit 1
'

  write_stub "$STUB_DIR/iptables" '
state="${V4_STUB_STATE:?}"
rules="$state/iptables.rules"
inject="${V4_INJECT_FAILURE:-}"
if [[ "$inject" == "firewall" && " $* " == *" -A "* ]]; then
  echo "stub iptables: injected firewall failure" >&2
  exit 1
fi
case "${1:-}" in
  -N)
    echo "-N ${2:-}" >>"$rules"
    exit 0
    ;;
  -F)
    chain="${2:-}"
    if [[ -n "$chain" ]]; then
      grep -v -- "-A ${chain} " "$rules" >"$rules.tmp" || true
      mv "$rules.tmp" "$rules"
    fi
    exit 0
    ;;
  -C)
    exit 1
    ;;
  -I)
    echo "-A INPUT $*" >>"$rules"
    exit 0
    ;;
  -A)
    echo "-A $*" >>"$rules"
    if [[ "$inject" == "policy" && "${2:-}" == "VLK_V4_RELAY" && " $* " == *" DROP "* ]]; then
      # Record the append, then hide DROP from later verification.
      :
    fi
    exit 0
    ;;
  -S)
    chain="${2:-}"
    if [[ -z "$chain" || "$chain" == "INPUT" ]]; then
      echo "-P INPUT ACCEPT"
      echo "-A INPUT -p tcp -m tcp --dport 18765 -j VLK_V4_RELAY"
      exit 0
    fi
    if [[ "$inject" == "policy" ]] && grep -q -- "172.19.0.2" "$rules"; then
      echo "-N VLK_V4_RELAY"
      echo "-A VLK_V4_RELAY -i lo -p tcp -m tcp --dport 18765 -j ACCEPT"
      echo "-A VLK_V4_RELAY -s 172.19.0.2/32 -p tcp -m tcp --dport 18765 -j ACCEPT"
      exit 0
    fi
    echo "-N VLK_V4_RELAY"
    grep -- "-A ${chain} " "$rules" | sed "s/^-A ${chain} /-A ${chain} /" || true
    if ! grep -q -- "-A ${chain} .* -j DROP" "$rules"; then
      echo "-A ${chain} -p tcp -m tcp --dport 18765 -j DROP"
    fi
    if ! grep -q -- "-A ${chain} -i lo" "$rules"; then
      echo "-A ${chain} -i lo -p tcp -m tcp --dport 18765 -j ACCEPT"
    fi
    exit 0
    ;;
esac
echo "stub iptables: unhandled $*" >&2
exit 1
'

  write_stub "$STUB_DIR/ip6tables" '
case "${1:-}" in
  -C) exit 1 ;;
  -I) exit 0 ;;
  -S) exit 0 ;;
esac
exit 0
'

  write_stub "$STUB_DIR/ss" '
if [[ "${V4_INJECT_FAILURE:-}" == "listener" ]]; then
  exit 0
fi
# The launcher starts the relay only when the gateway listener is absent.
echo "LISTEN 0 128 127.0.0.1:18765 0.0.0.0:*"
if [[ -s "${RELAY_PIDFILE:-}" ]]; then
  echo "LISTEN 0 128 172.17.0.1:18765 0.0.0.0:*"
fi
'

  write_stub "$STUB_DIR/socat" '
sleep 20
'

  write_stub "$STUB_DIR/ip" '
echo "2: docker0    inet 172.17.0.1/16 brd 172.17.255.255 scope global docker0"
'
}

run_failure_case() {
  local inject="$1"
  local forbidden="$2"
  setup_case
  export V4_INJECT_FAILURE="$inject"
  local outfile="$CASE_DIR/out.log"
  set +e
  env PATH="$STUB_DIR:$PATH" \
    V4_STUB_STATE="$V4_STUB_STATE" \
    V4_INJECT_FAILURE="$inject" \
    RELAY_PIDFILE="$CASE_DIR/relay.pid" \
    VARLOCK_V4_TEST_OFFLINE=1 \
    DOCKER_TIMEOUT_SEC=10 \
    GUEST_TIMEOUT_SEC=8 \
    WATCHER_TIMEOUT_SEC=8 \
    INSTALL_TIMEOUT_SEC=10 \
    bash "$ROOT/workload/run-boundary.sh" "$ROOT" >"$outfile" 2>&1
  local rc=$?
  set -e
  if [[ "$rc" -eq 0 ]]; then
    fail_case "injected ${inject} failure was accepted"
    cat "$outfile" >&2 || true
  elif grep -q 'docker_mediation=passed' "$outfile"; then
    fail_case "injected ${inject} failure still printed docker_mediation=passed"
    cat "$outfile" >&2 || true
  elif grep -q "$forbidden" "$outfile"; then
    fail_case "injected ${inject} failure still printed ${forbidden}"
    cat "$outfile" >&2 || true
  elif ! grep -q "$3" "$outfile"; then
    fail_case "injected ${inject} failure did not reach ${3}"
    cat "$outfile" >&2 || true
  else
    pass "injected ${inject} failure emits no success marker"
  fi
}

run_failure_case firewall "relay_listener=verified" "injected firewall failure"
run_failure_case listener "relay_listener=verified" "docker gateway relay did not become ready"
run_failure_case inspect "docker_inspect_guest=passed" "guest container is privileged"
run_failure_case policy "relay_source=forwarder" "relay chain does not drop unmatched sources"

run_relay_case() {
  local inject="$1"
  setup_case
  if [[ "$inject" == "relay-failed" ]]; then
    cat >"$ROOT/workload/capture_relay.py" <<'PY'
#!/usr/bin/env python3
import os, signal, sys, time
fifo_dir, private_dir = sys.argv[1], sys.argv[2]
os.makedirs(fifo_dir, exist_ok=True)
os.makedirs(private_dir, mode=0o700, exist_ok=True)
streams = (
    "agent.stdout", "agent.stderr", "authorized.stdout", "authorized.stderr",
    "unauthorized.stdout", "unauthorized.stderr", "gh.invocations",
)
for name in streams:
    path = os.path.join(fifo_dir, name)
    if os.path.lexists(path):
        os.unlink(path)
    os.mkfifo(path, 0o666)
with open(os.path.join(fifo_dir, "relay.ready"), "w", encoding="utf-8") as handle:
    handle.write("ready\n")
stop = False
def request_stop(signum, frame):
    global stop
    stop = True
signal.signal(signal.SIGTERM, request_stop)
while not stop:
    time.sleep(0.05)
identity = '{"login":"synthetic","id":1}\n'
denial = "Blocked by the varlock credential proxy: POST /user is not allowed\n"
bodies = {
    "agent.stdout": identity,
    "agent.stderr": "\n",
    "authorized.stdout": identity,
    "authorized.stderr": "\n",
    "unauthorized.stdout": "\n",
    "unauthorized.stderr": denial,
    "gh.invocations": "invocation=authorized-api-user exit=0\n",
}
for name, body in bodies.items():
    with open(os.path.join(private_dir, name), "w", encoding="utf-8") as handle:
        handle.write(body)
with open(os.path.join(private_dir, "relay.status"), "w", encoding="utf-8") as handle:
    for name in streams:
        handle.write(f"{name}=copied\n")
raise SystemExit(1)
PY
    chmod +x "$ROOT/workload/capture_relay.py"
  fi
  export V4_INJECT_FAILURE="$inject"
  local outfile="$CASE_DIR/out.log"
  set +e
  env PATH="$STUB_DIR:$PATH" \
    V4_STUB_STATE="$V4_STUB_STATE" \
    V4_INJECT_FAILURE="$inject" \
    RELAY_PIDFILE="$CASE_DIR/relay.pid" \
    VARLOCK_V4_TEST_OFFLINE=1 \
    GITHUB_TOKEN="synth-v4-cli-token-DO-NOT-USE" \
    CURSOR_API_KEY="synth-v4-cursor-key-DO-NOT-USE" \
    DOCKER_TIMEOUT_SEC=10 \
    GUEST_TIMEOUT_SEC=20 \
    WATCHER_TIMEOUT_SEC=20 \
    INSTALL_TIMEOUT_SEC=10 \
    bash "$ROOT/workload/run-boundary.sh" "$ROOT" >"$outfile" 2>&1
  local rc=$?
  set -e
  if [[ "$rc" -eq 0 ]]; then
    fail_case "injected ${inject} failure was accepted"
    cat "$outfile" >&2 || true
  elif grep -q 'docker_mediation=passed' "$outfile" || grep -q 'agent_cli_result=corroborated' "$outfile"; then
    fail_case "injected ${inject} failure still published a clean capture result"
    cat "$outfile" >&2 || true
  elif ! grep -q 'trusted capture relay' "$outfile"; then
    fail_case "injected ${inject} failure did not fail closed on the capture relay"
    cat "$outfile" >&2 || true
  else
    pass "injected ${inject} failure does not accept otherwise valid capture markers"
  fi
}

run_relay_case relay-overflow
run_relay_case relay-failed

if ((fail)); then
  exit 1
fi
printf 'V4 launcher failure regressions passed.\n'
