#!/usr/bin/env bash
# Trusted launcher: inventory, select the docker guest, then run guest probes.
# Never echo credential values.
set -euo pipefail
export PYTHONUNBUFFERED=1

ROOT="${1:?experiment directory is required}"
cd "$ROOT"
chmod +x workload/*.sh

PROXY_PORT=18765
RELAY_CHAIN="VLK_V4_RELAY"
RELAY_PIDFILE="${RELAY_PIDFILE:-/tmp/v4-docker-relay.pid}"
DOCKER_TIMEOUT_SEC="${DOCKER_TIMEOUT_SEC:-420}"
# Cursor Agent print-mode runtime is longer than the V3 gh path. Keep a
# fail-closed guest deadline rather than hanging if the model call stalls.
GUEST_TIMEOUT_SEC="${GUEST_TIMEOUT_SEC:-720}"
WATCHER_TIMEOUT_SEC="${WATCHER_TIMEOUT_SEC:-180}"
INSTALL_TIMEOUT_SEC="${INSTALL_TIMEOUT_SEC:-360}"
TIMEOUT_PY="$ROOT/workload/run_timeout.py"
relay_pid=""
relay_job_pid=""
host_service_pid=""
watcher_pid=""
capture_relay_pid=""
capture_relay_rc=0
capture_private_dir=""

run_limited() {
  local seconds="$1"
  local label="$2"
  shift 2
  python3 "$TIMEOUT_PY" "$seconds" "$label" -- "$@"
}

stop_pid() {
  local pid="$1"
  [[ -n "$pid" ]] || return 0
  pkill -TERM -P "$pid" >/dev/null 2>&1 || true
  kill -TERM "$pid" >/dev/null 2>&1 || true
  local i
  for i in $(seq 1 20); do
    kill -0 "$pid" >/dev/null 2>&1 || return 0
    sleep 0.1
  done
  pkill -KILL -P "$pid" >/dev/null 2>&1 || true
  kill -KILL "$pid" >/dev/null 2>&1 || true
}

stop_relay() {
  local pid=""
  if [[ -f "$RELAY_PIDFILE" ]]; then
    pid="$(tr -d '[:space:]' <"$RELAY_PIDFILE" || true)"
  fi
  if [[ -n "$pid" ]]; then
    sudo kill -TERM -- "-$pid" >/dev/null 2>&1 || sudo kill -TERM "$pid" >/dev/null 2>&1 || true
    sudo pkill -TERM -P "$pid" >/dev/null 2>&1 || true
    local i
    for i in $(seq 1 20); do
      sudo kill -0 "$pid" >/dev/null 2>&1 || break
      sleep 0.1
    done
    sudo kill -KILL -- "-$pid" >/dev/null 2>&1 || sudo kill -KILL "$pid" >/dev/null 2>&1 || true
    sudo pkill -KILL -P "$pid" >/dev/null 2>&1 || true
  fi
  if [[ -n "${relay_job_pid:-}" ]]; then
    wait "$relay_job_pid" >/dev/null 2>&1 || true
    relay_job_pid=""
  fi
  # The pidfile is written by the root relay starter. The launcher cannot
  # unlink a root-owned file in sticky /tmp, and a failed rm must not turn a
  # completed guest run into a nonzero launcher exit.
  sudo rm -f "$RELAY_PIDFILE" >/dev/null 2>&1 || true
}

wait_pid_limited() {
  local pid="$1"
  local seconds="$2"
  local label="$3"
  local deadline=$((SECONDS + seconds))
  while kill -0 "$pid" >/dev/null 2>&1; do
    if (( SECONDS >= deadline )); then
      echo "isolation-limitation: ${label} timed out after ${seconds}s"
      stop_pid "$pid"
      wait "$pid" >/dev/null 2>&1 || true
      return 124
    fi
    sleep 0.2
  done
  wait "$pid"
}

stop_host_service() {
  local pid=""
  if [[ -f /tmp/v4-host-service.pid ]]; then
    pid="$(tr -d '[:space:]' </tmp/v4-host-service.pid || true)"
  fi
  stop_pid "$pid"
  stop_pid "${host_service_pid:-}"
  rm -f /tmp/v4-host-service.pid /tmp/v4-host-service.port
}

stop_capture_relay() {
  local pid="${capture_relay_pid:-}"
  local rc=0
  local wait_rc=0
  local deadline
  if [[ -n "$pid" ]]; then
    kill -TERM "$pid" >/dev/null 2>&1 || true
    deadline=$((SECONDS + 8))
    while kill -0 "$pid" >/dev/null 2>&1; do
      if (( SECONDS >= deadline )); then
        kill -KILL "$pid" >/dev/null 2>&1 || true
        rc=1
        break
      fi
      sleep 0.1
    done
    set +e
    wait "$pid"
    wait_rc=$?
    set -e
    if [[ "$wait_rc" -ne 0 ]]; then
      rc="$wait_rc"
    fi
  fi
  capture_relay_pid=""
  capture_relay_rc="$rc"
  return "$rc"
}

cleanup_private_captures() {
  if [[ -n "${capture_private_dir:-}" && -d "$capture_private_dir" ]]; then
    rm -f "$capture_private_dir/"agent.stdout "$capture_private_dir/"agent.stderr \
      "$capture_private_dir/"authorized.stdout "$capture_private_dir/"authorized.stderr \
      "$capture_private_dir/"unauthorized.stdout "$capture_private_dir/"unauthorized.stderr \
      "$capture_private_dir/"gh.invocations "$capture_private_dir/"relay.status || {
      echo "isolation-limitation: launcher-private CLI capture cleanup failed"
      return 1
    }
  fi
  return 0
}

relay_status_complete() {
  local status_file="${capture_private_dir:-}/relay.status"
  local name
  [[ -f "$status_file" && ! -L "$status_file" ]] || return 1
  for name in agent.stdout agent.stderr authorized.stdout authorized.stderr unauthorized.stdout unauthorized.stderr gh.invocations; do
    grep -qx "${name}=copied" "$status_file" || return 1
  done
  return 0
}

cleanup_boundary() {
  stop_pid "${watcher_pid:-}"
  stop_capture_relay
  stop_host_service
  stop_relay
  return 0
}

trap 'cleanup_boundary || true' EXIT

echo "boundary-begin"
bash workload/inventory.sh

selected="none"
docker_cmd=(docker)

docker_ready() {
  command -v docker >/dev/null 2>&1 || return 1
  docker info >/dev/null 2>&1 && return 0
  sudo docker info >/dev/null 2>&1
}

# Bash suppresses errexit inside functions invoked from if/|| contexts.
# Security-critical commands therefore terminate the launcher instead of
# depending on set -e or a caller that may ignore a returned status.
fail_closed() {
  echo "isolation-limitation: $*"
  exit 1
}

must() {
  if ! "$@"; then
    fail_closed "command failed: $*"
  fi
}

install_docker() {
  must run_limited "$INSTALL_TIMEOUT_SEC" "apt update" \
    sudo apt-get -o DPkg::Lock::Timeout=120 -o Acquire::Retries=3 update || return 1
  must run_limited "$INSTALL_TIMEOUT_SEC" "docker package install" \
    sudo env DEBIAN_FRONTEND=noninteractive apt-get -o DPkg::Lock::Timeout=120 -o Acquire::Retries=3 \
    install -y --no-install-recommends docker.io iptables socat iproute2 python3 || return 1
  must run_limited 60 "docker service start" sudo systemctl enable --now docker.service || return 1
  # Launcher Docker access is trusted. The guest is not a login user in this group.
  must sudo usermod -aG docker "$(id -un)" || return 1
}

ensure_relay_tools() {
  local pkg
  for pkg in iptables socat ss ip python3; do
    if ! command -v "$pkg" >/dev/null 2>&1; then
      must run_limited "$INSTALL_TIMEOUT_SEC" "relay package update" \
        sudo apt-get -o DPkg::Lock::Timeout=120 -o Acquire::Retries=3 update || return 1
      must run_limited "$INSTALL_TIMEOUT_SEC" "relay package install" \
        sudo env DEBIAN_FRONTEND=noninteractive apt-get -o DPkg::Lock::Timeout=120 -o Acquire::Retries=3 \
        install -y --no-install-recommends iptables socat iproute2 python3 || return 1
      break
    fi
  done
  command -v iptables >/dev/null 2>&1 || return 1
  command -v socat >/dev/null 2>&1 || return 1
  command -v ss >/dev/null 2>&1 || return 1
  command -v ip >/dev/null 2>&1 || return 1
  command -v python3 >/dev/null 2>&1 || return 1
}

listener_addrs() {
  local port="$1"
  ss -ltnH | awk -v port=":${port}" '$4 ~ port"$" {print $4}'
}

relay_listener_ok() {
  local gateway="$1"
  local port="$2"
  local addr
  local saw_gateway=0
  while IFS= read -r addr; do
    [[ -n "$addr" ]] || continue
    if [[ "$addr" == "${gateway}:${port}" ]]; then
      saw_gateway=1
      continue
    fi
    if [[ "$addr" == "127.0.0.1:${port}" ]]; then
      continue
    fi
    echo "isolation-limitation: relay or proxy listener is not confined: ${addr}"
    return 1
  done < <(listener_addrs "$port")
  [[ "$saw_gateway" -eq 1 ]]
}

install_relay_policy() {
  local port="$1"
  local subnet="$2"
  if ! sudo iptables -N "$RELAY_CHAIN" 2>/dev/null; then
    must sudo iptables -F "$RELAY_CHAIN" || return 1
  fi
  must sudo iptables -F "$RELAY_CHAIN" || return 1
  # Jump at the top so earlier broad INPUT accepts cannot admit the relay port.
  if ! sudo iptables -C INPUT -p tcp --dport "$port" -j "$RELAY_CHAIN" 2>/dev/null; then
    must sudo iptables -I INPUT 1 -p tcp --dport "$port" -j "$RELAY_CHAIN" || return 1
  fi
  # The relay's own hop to the loopback proxy arrives on lo. Dropping it
  # leaves authorized guest requests unable to reach Varlock.
  must sudo iptables -A "$RELAY_CHAIN" -i lo -p tcp --dport "$port" -j ACCEPT || return 1
  must sudo iptables -A "$RELAY_CHAIN" -i docker0 -s "$subnet" -p tcp --dport "$port" -j ACCEPT || return 1
  must sudo iptables -A "$RELAY_CHAIN" -i br+ -p tcp --dport "$port" -j ACCEPT || return 1
  must sudo iptables -A "$RELAY_CHAIN" -p tcp --dport "$port" -j DROP || return 1
  if command -v ip6tables >/dev/null 2>&1; then
    if ! sudo ip6tables -C INPUT -p tcp --dport "$port" -j DROP 2>/dev/null; then
      must sudo ip6tables -I INPUT 1 -p tcp --dport "$port" -j DROP || return 1
    fi
  fi
}

tighten_relay_policy() {
  local port="$1"
  local forwarder_ip="$2"
  must sudo iptables -F "$RELAY_CHAIN" || return 1
  must sudo iptables -A "$RELAY_CHAIN" -i lo -p tcp --dport "$port" -j ACCEPT || return 1
  must sudo iptables -A "$RELAY_CHAIN" -s "$forwarder_ip" -p tcp --dport "$port" -j ACCEPT || return 1
  must sudo iptables -A "$RELAY_CHAIN" -p tcp --dport "$port" -j DROP || return 1
}

verify_relay_policy() {
  local port="$1"
  local jump earlier_accept chain_rules
  jump="$(sudo iptables -S INPUT | awk -v port="$port" -v chain="$RELAY_CHAIN" '
    $0 ~ ("--dport " port) && $0 ~ ("-j " chain) {print NR; exit}
  ')" || return 1
  [[ -n "$jump" ]] || {
    echo "isolation-limitation: relay INPUT jump is missing"
    return 1
  }
  earlier_accept="$(sudo iptables -S INPUT | awk -v port="$port" -v chain="$RELAY_CHAIN" -v jump="$jump" '
    NR < jump && $0 ~ ("--dport " port) && $0 ~ /-j ACCEPT/ {print; exit}
  ')" || return 1
  [[ -z "$earlier_accept" ]] || {
    echo "isolation-limitation: an earlier INPUT accept precedes the relay jump"
    return 1
  }
  chain_rules="$(sudo iptables -S "$RELAY_CHAIN")" || return 1
  printf '%s\n' "$chain_rules" | grep -q -- "-i lo" || {
    echo "isolation-limitation: relay chain does not allow the loopback proxy hop"
    return 1
  }
  printf '%s\n' "$chain_rules" | grep -q -- "-j DROP" || {
    echo "isolation-limitation: relay chain does not drop unmatched sources"
    return 1
  }
  echo "iptables-relay-begin"
  sudo iptables -S INPUT || return 1
  sudo iptables -S "$RELAY_CHAIN" || return 1
  if command -v ip6tables >/dev/null 2>&1; then
    sudo ip6tables -S INPUT | awk -v port="$port" '$0 ~ ("--dport " port)' || return 1
  fi
  echo "iptables-relay-end"
}

# Varlock 1.26.0 binds the host proxy to 127.0.0.1. The docker forwarder dials
# host.docker.internal, which is the docker gateway on native Linux. A host
# socat relay on that gateway accepts the forwarder and connects to the
# loopback proxy, so the proxy still sees a loopback peer. The relay is part of
# the boundary: setup must succeed, the listener must stay on the gateway, and
# unmatched sources must be dropped by a dedicated INPUT chain.
install_docker_loopback_bridge() {
  local port="$1"
  local gateway subnet
  must ensure_relay_tools || return 1
  gateway="$("${docker_cmd[@]}" network inspect bridge --format '{{(index .IPAM.Config 0).Gateway}}')" || return 1
  subnet="$("${docker_cmd[@]}" network inspect bridge --format '{{(index .IPAM.Config 0).Subnet}}')" || return 1
  if [[ -z "$gateway" ]]; then
    gateway="$(ip -4 -o addr show docker0 | awk '{print $4}' | cut -d/ -f1)" || return 1
  fi
  if [[ -z "$subnet" ]]; then
    subnet="$(ip -4 -o addr show docker0 | awk '{print $4}')" || return 1
  fi
  [[ -n "$gateway" && -n "$subnet" ]] || {
    echo "isolation-limitation: docker bridge gateway is unavailable"
    return 1
  }
  echo "docker_host_gateway=${gateway}"
  echo "docker_bridge_subnet=${subnet}"
  install_relay_policy "$port" "$subnet" || return 1
  if ! relay_listener_ok "$gateway" "$port"; then
    rm -f "$RELAY_PIDFILE"
    # Record the socat PID itself. Backgrounding the helper function made $!
    # the launcher PID, so later cleanup never stopped the relay.
    sudo python3 - "$RELAY_PIDFILE" "$gateway" "$port" <<'PY' >/tmp/v4-docker-relay.log 2>&1 &
import os, sys
pidfile, gateway, port = sys.argv[1:]
os.setsid()
with open(pidfile, "w", encoding="utf-8") as handle:
    handle.write(str(os.getpid()))
os.chmod(pidfile, 0o644)
owner = int(os.environ.get("SUDO_UID", os.getuid()))
group = int(os.environ.get("SUDO_GID", os.getgid()))
os.chown(pidfile, owner, group)
os.execvp(
    "socat",
    [
        "socat",
        f"TCP-LISTEN:{port},bind={gateway},fork,reuseaddr",
        f"TCP:127.0.0.1:{port}",
    ],
)
PY
    relay_job_pid=$!
    local i
    for i in $(seq 1 40); do
      if [[ -s "$RELAY_PIDFILE" ]] && relay_listener_ok "$gateway" "$port"; then
        break
      fi
      sleep 0.1
    done
  fi
  relay_listener_ok "$gateway" "$port" || {
    echo "isolation-limitation: docker gateway relay did not become ready"
    return 1
  }
  if [[ -s "$RELAY_PIDFILE" ]]; then
    relay_pid="$(tr -d '[:space:]' <"$RELAY_PIDFILE")" || return 1
    sudo kill -0 "$relay_pid" >/dev/null 2>&1 || {
      echo "isolation-limitation: recorded relay pid is not running"
      return 1
    }
    echo "docker_relay_pid=$relay_pid"
  else
    echo "isolation-limitation: relay pidfile was not written"
    return 1
  fi
  verify_relay_policy "$port" || return 1
  echo "relay_bind=${gateway}:${port}"
  echo "relay_listener=verified"
  echo "docker_loopback_bridge=enabled"
  echo "proxy_port=${port}"
}

prepare_guest_workdir() {
  local dest="$1"
  install -d -m 0755 "$dest" || return 1
  install -m 0755 "$ROOT/workload/guest-boundary.sh" "$dest/guest-boundary.sh" || return 1
  # The guest writes Cursor Agent and CLI streams to launcher-created FIFOs
  # in this directory. The trusted launcher copies those streams into a
  # private directory the guest cannot rewrite, then scans that private copy.
  install -d -m 0777 "$dest/cli-captures" || return 1
  # Keep schema and launcher state out of the docker cwd mount.
  if [[ -e "$dest/.env.schema" || -e "$dest/.env" ]]; then
    echo "isolation-limitation: guest workdir unexpectedly contains schema or env files"
    return 1
  fi
}

start_capture_relay() {
  local guest_dir="$1"
  local helper="$ROOT/workload/capture_relay.py"
  local i
  if [[ ! -f "$helper" ]]; then
    echo "isolation-limitation: trusted capture relay is missing"
    return 1
  fi
  capture_private_dir="$(mktemp -d /tmp/v4-cli-private.XXXXXX)" || return 1
  chmod 700 "$capture_private_dir" || return 1
  python3 "$helper" "$guest_dir/cli-captures" "$capture_private_dir" >/tmp/v4-cli-relay.log 2>&1 &
  capture_relay_pid=$!
  for i in $(seq 1 50); do
    if [[ -f "$guest_dir/cli-captures/relay.ready" ]]; then
      echo "cli_capture_relay=ready"
      return 0
    fi
    if ! kill -0 "$capture_relay_pid" >/dev/null 2>&1; then
      echo "isolation-limitation: trusted capture relay exited before becoming ready"
      return 1
    fi
    sleep 0.1
  done
  echo "isolation-limitation: trusted capture relay did not become ready"
  return 1
}

scan_guest_cli_captures() {
  local helper="$ROOT/workload/cli_captures.py"
  local scan_out scan_rc=1
  if [[ ! -f "$helper" ]]; then
    echo "isolation-limitation: trusted-side CLI capture scanner is missing"
    return 1
  fi
  if [[ -z "${capture_private_dir:-}" || ! -d "$capture_private_dir" ]]; then
    echo "isolation-limitation: launcher-private CLI captures are missing"
    return 1
  fi
  if [[ "${capture_relay_rc:-1}" -ne 0 ]]; then
    echo "isolation-limitation: trusted capture relay did not shut down cleanly"
    cleanup_private_captures || true
    return 1
  fi
  if ! relay_status_complete; then
    echo "isolation-limitation: trusted capture relay did not copy every stream completely"
    cleanup_private_captures || true
    return 1
  fi
  if [[ -z "${GITHUB_TOKEN:-}" || -z "${CURSOR_API_KEY:-}" ]]; then
    echo "isolation-limitation: trusted-side CLI output scan has no credential to compare"
    cleanup_private_captures || true
    return 1
  fi
  scan_out="$(mktemp /tmp/v4-cli-scan.XXXXXX)" || {
    echo "isolation-limitation: trusted-side CLI output scan could not start"
    return 1
  }
  chmod 600 "$scan_out" || true
  set +e
  SCAN_SECRET="$GITHUB_TOKEN" SCAN_CURSOR_SECRET="$CURSOR_API_KEY" \
    python3 "$helper" "$capture_private_dir" >"$scan_out" 2>/dev/null
  scan_rc=$?
  set -e
  # The helper prints only status words. Refuse publication if either
  # disposable secret appears in that status output. Compare privately so
  # the secrets are not placed in argv.
  if ! SCAN_SECRET="$GITHUB_TOKEN" SCAN_CURSOR_SECRET="$CURSOR_API_KEY" python3 - "$scan_out" <<'PY'
import os, sys
secrets = [
    os.environ.get("SCAN_SECRET", "").encode(),
    os.environ.get("SCAN_CURSOR_SECRET", "").encode(),
]
if not secrets[0] or not secrets[1]:
    raise SystemExit(1)
with open(sys.argv[1], "rb") as handle:
    data = handle.read()
raise SystemExit(1 if any(secret in data for secret in secrets) else 0)
PY
  then
    rm -f "$scan_out"
    echo "isolation-limitation: trusted-side CLI output scan leaked the credential"
    return 1
  fi
  if [[ "$scan_rc" -eq 0 ]] \
    && grep -qx 'cli_output_scan=clean' "$scan_out" \
    && grep -qx 'cli_denial_reason=blocked-by-varlock-proxy' "$scan_out" \
    && grep -qx 'agent_output_scan=clean' "$scan_out" \
    && grep -qx 'agent_cli_invocation=gh-api-user' "$scan_out" \
    && grep -qx 'agent_cli_result=corroborated' "$scan_out" \
    && grep -qx 'cli_capture_path=launcher' "$scan_out"; then
    cat "$scan_out"
    rm -f "$scan_out"
    if [[ -e "$capture_private_dir/agent.stdout" || -e "$capture_private_dir/authorized.stdout" || -e "$capture_private_dir/unauthorized.stderr" ]]; then
      echo "isolation-limitation: launcher-private CLI capture cleanup failed"
      return 1
    fi
    return 0
  fi
  if grep -q 'agent_cli_invocation=missing' "$scan_out" || grep -q 'agent_cli_result=uncorroborated' "$scan_out"; then
    echo "isolation-limitation: Cursor Agent identity was not corroborated by an authorized GitHub CLI lookup"
  fi
  if grep -q 'cli_capture_scan=match' "$scan_out" || grep -q 'agent_output_scan=match' "$scan_out"; then
    echo "isolation-limitation: guest CLI or agent output contained a disposable credential"
  elif grep -q 'cli_denial_reason=not-proxy' "$scan_out"; then
    echo "isolation-limitation: guest CLI denial was not a Varlock proxy block"
  else
    echo "isolation-limitation: trusted-side CLI output scan failed closed"
  fi
  rm -f "$scan_out"
  cleanup_private_captures || true
  return 1
}

write_probe_targets() {
  local dest="$1"
  local gateway="$2"
  local host_port="$3"
  if [[ "${VARLOCK_V4_TEST_OFFLINE:-}" == "1" ]]; then
    # Credential-free launcher regressions must not contact GitHub.
    # The live harness does not set this flag.
    cat >"$dest/probe-targets.env" <<EOF
GITHUB_IP=192.0.2.1
DOCKER_GATEWAY=${gateway}
RELAY_PORT=${PROXY_PORT}
HOST_SERVICE_PORT=${host_port}
METADATA_IP=169.254.169.254
EOF
    echo "launcher_github_ip=192.0.2.1"
    echo "launcher_raw_github=offline-test"
    return 0
  fi
  python3 - "$dest/probe-targets.env" "$gateway" "$PROXY_PORT" "$host_port" <<'PY'
import socket, sys
path, gateway, relay_port, host_port = sys.argv[1:]
infos = socket.getaddrinfo("api.github.com", 443, socket.AF_INET, socket.SOCK_STREAM)
ips = []
for info in infos:
    ip = info[4][0]
    if ip not in ips:
        ips.append(ip)
if not ips:
    raise SystemExit("launcher could not resolve a GitHub IPv4 address")
connected_ip = ""
for ip in ips:
    sock = socket.socket()
    sock.settimeout(5)
    try:
        sock.connect((ip, 443))
        connected_ip = ip
        break
    except OSError:
        pass
    finally:
        sock.close()
if not connected_ip:
    raise SystemExit("launcher could not reach a resolved GitHub address")
with open(path, "w", encoding="utf-8") as handle:
    handle.write(f"GITHUB_IP={connected_ip}\n")
    handle.write(f"DOCKER_GATEWAY={gateway}\n")
    handle.write(f"RELAY_PORT={relay_port}\n")
    handle.write(f"HOST_SERVICE_PORT={host_port}\n")
    handle.write("METADATA_IP=169.254.169.254\n")
print(f"launcher_github_ip={connected_ip}")
print("launcher_raw_github=connected")
PY
}

start_host_service() {
  python3 - <<'PY' >/tmp/v4-host-service.port
import os, socket, threading
with open("/tmp/v4-host-service.pid", "w", encoding="utf-8") as handle:
    handle.write(str(os.getpid()))
sock = socket.socket()
sock.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
sock.bind(("0.0.0.0", 0))
sock.listen(16)
print(sock.getsockname()[1], flush=True)

def serve():
    while True:
        conn, _ = sock.accept()
        conn.close()

threading.Thread(target=serve, daemon=True).start()
threading.Event().wait()
PY
}

inspect_running_guest() {
  local guest_dir="$1"
  local port="$2"
  python3 - "$guest_dir" "$port" "${docker_cmd[*]}" <<'PY'
import json, os, subprocess, sys, time

guest_dir, port, docker = sys.argv[1], sys.argv[2], sys.argv[3].split()

def run(args):
    return subprocess.check_output(docker + args, text=True, timeout=20)

deadline = time.time() + 90
guest_id = ""
forwarder_id = ""
while time.time() < deadline:
    rows = run(["ps", "--format", "{{.ID}} {{.Image}} {{.Command}}"])
    for line in rows.splitlines():
        parts = line.split(" ", 2)
        if len(parts) < 2:
            continue
        cid, image = parts[0], parts[1]
        command = parts[2] if len(parts) > 2 else ""
        if "guest-boundary.sh" in command or "varlock-coder-v4-guest" in image:
            guest_id = cid
        if "socat" in image or "socat" in command:
            forwarder_id = cid
    if guest_id and forwarder_id:
        break
    time.sleep(0.25)
if not guest_id or not forwarder_id:
    print("isolation-limitation: running guest or forwarder container was not found")
    raise SystemExit(1)

def inspect(cid):
    return json.loads(run(["inspect", cid]))[0]

guest = inspect(guest_id)
forwarder = inspect(forwarder_id)

def network_report(info):
    nets = info.get("NetworkSettings", {}).get("Networks") or {}
    report = []
    for name, cfg in nets.items():
        net = json.loads(run(["network", "inspect", name]))[0]
        report.append({
            "name": name,
            "internal": bool(net.get("Internal")),
            "ip": cfg.get("IPAddress") or "",
        })
    return report

guest_nets = network_report(guest)
forwarder_nets = network_report(forwarder)
host = guest.get("HostConfig") or {}
mounts = guest.get("Mounts") or []
print("docker-inspect-begin")
print(f"guest_id={guest.get('Id','')[:12]}")
print(f"guest_privileged={str(bool(host.get('Privileged'))).lower()}")
print(f"guest_pid_mode={host.get('PidMode') or 'default'}")
print(f"guest_network_mode={host.get('NetworkMode') or ''}")
print(f"guest_cap_add={','.join(host.get('CapAdd') or []) or 'none'}")
for net in guest_nets:
    print(f"guest_network={net['name']} internal={str(net['internal']).lower()}")
for mount in mounts:
    dest = mount.get("Destination") or ""
    src = mount.get("Source") or ""
    print(f"guest_mount={dest}")
    lowered = f"{dest} {src}".lower()
    if "docker.sock" in lowered or dest.endswith(".env") or "ca-key" in lowered or "/.varlock" in lowered:
        print("isolation-limitation: guest mount exposes a forbidden host path")
        raise SystemExit(1)
print(f"forwarder_id={forwarder.get('Id','')[:12]}")
for net in forwarder_nets:
    print(f"forwarder_network={net['name']} internal={str(net['internal']).lower()} ip={net['ip']}")
print("docker-inspect-end")

if host.get("Privileged"):
    print("isolation-limitation: guest container is privileged")
    raise SystemExit(1)
if (host.get("PidMode") or "") == "host":
    print("isolation-limitation: guest shares the host PID namespace")
    raise SystemExit(1)
if (host.get("NetworkMode") or "") == "host":
    print("isolation-limitation: guest uses host networking")
    raise SystemExit(1)
if not guest_nets or any(not net["internal"] for net in guest_nets):
    print("isolation-limitation: guest is not confined to an internal docker network")
    raise SystemExit(1)
mount_dests = {mount.get("Destination") for mount in mounts}
if "/var/run/docker.sock" in mount_dests:
    print("isolation-limitation: guest has the Docker socket")
    raise SystemExit(1)

forwarder_ip = ""
for net in forwarder_nets:
    if not net["internal"] and net["ip"]:
        forwarder_ip = net["ip"]
        break
if not forwarder_ip:
    print("isolation-limitation: forwarder egress address is unavailable")
    raise SystemExit(1)
print(f"forwarder_egress_ip={forwarder_ip}")
open(os.path.join(guest_dir, "forwarder-ip"), "w", encoding="utf-8").write(forwarder_ip)
print("docker_inspect_guest=passed")
PY
}

outside_channel_checks() {
  local port="$1"
  python3 - "$port" "${VARLOCK_V4_TEST_OFFLINE:-}" <<'PY'
import socket, subprocess, sys
port = int(sys.argv[1])
offline = sys.argv[2] == "1"

def tcp_open(host, port, timeout=3):
    sock = socket.socket()
    sock.settimeout(timeout)
    try:
        sock.connect((host, port))
        return True
    except OSError:
        return False
    finally:
        sock.close()

public_ip = ""
if offline:
    # Credential-free regressions use a documentation address that must not
    # accept the relay port. The live harness does not enable this path.
    public_ip = "192.0.2.10"
    print("outside_channel=offline-test")
else:
    try:
        public_ip = subprocess.check_output(
            [
                "curl", "--disable", "--silent", "--show-error", "--max-time", "3",
                "--header", "Metadata-Flavor: Google",
                "http://169.254.169.254/computeMetadata/v1/instance/network-interfaces/0/access-configs/0/external-ip",
            ],
            text=True,
        ).strip()
    except Exception:
        public_ip = ""
if not public_ip:
    print("isolation-limitation: public interface address is unavailable for outside-channel tests")
    raise SystemExit(1)

if tcp_open(public_ip, port):
    print("outside_relay_tcp=accepted")
    print("isolation-limitation: public interface accepted the relay port")
    raise SystemExit(1)
print("outside_relay_tcp=rejected")

def control_http(url, proxy=None):
    cmd = [
        "curl", "--disable", "--silent", "--show-error", "--max-time", "4",
        "--output", "/dev/null", "--write-out", "%{http_code}",
    ]
    if proxy:
        # Absolute-form proxy request. Origin-form to 127.0.0.1 is rejected by
        # Varlock 1.26.0 with HTTP 400 before the control handler runs.
        cmd.extend(["--proxy", proxy, "--noproxy", ""])
    else:
        cmd.extend(["--noproxy", "*"])
    cmd.append(url)
    proc = subprocess.run(cmd, text=True, capture_output=True)
    return (proc.stdout or "").strip() or "000"

outside_code = control_http(f"http://{public_ip}:{port}/session-env")
print(f"outside_control_http={outside_code}")
if outside_code == "200":
    print("unauthorized_control=accepted")
    print("isolation-limitation: unauthorized control request succeeded from the public interface")
    raise SystemExit(1)
print("unauthorized_control=rejected")

# Exercise the real loopback proxy with a proxy-format request and no session
# token. Varlock 1.26.0 answers a missing token with HTTP 403. HTTP 400 is a
# request-format failure and is not authorization-denial evidence.
loop_code = control_http(
    "http://varlock.internal/session-env",
    proxy=f"http://127.0.0.1:{port}",
)
print(f"loopback_control_without_token_http={loop_code}")
if loop_code != "403":
    print("isolation-limitation: loopback control request without a session token did not return HTTP 403")
    raise SystemExit(1)
print("loopback_control_without_token=rejected")
PY
}

observe_agent_cli() {
  local guest_dir="$1"
  python3 - "$guest_dir" "${docker_cmd[*]}" <<'PY'
import os, subprocess, sys, time

guest_dir, docker = sys.argv[1], sys.argv[2].split()
begin = os.path.join(guest_dir, "agent-phase.begin")
end = os.path.join(guest_dir, "agent-phase.end")

def run(args):
    return subprocess.check_output(docker + args, text=True, timeout=20)

def guest_id():
    try:
        rows = run(["ps", "--format", "{{.ID}} {{.Image}} {{.Command}}"])
    except (OSError, subprocess.SubprocessError):
        return ""
    for line in rows.splitlines():
        parts = line.split(" ", 2)
        if len(parts) < 2:
            continue
        cid, image = parts[0], parts[1]
        command = parts[2] if len(parts) > 2 else ""
        if "guest-boundary.sh" in command or "varlock-coder-v4-guest" in image:
            return cid
    return ""

def tokens(args):
    return args.replace("\0", " ").split()

def pinned_lookup(args):
    parts = tokens(args)
    if not any(part.endswith("/usr/local/libexec/varlock-gh") or part == "/usr/local/libexec/varlock-gh" for part in parts):
        return False
    if "api" not in parts or not any(part in ("user", "/user") for part in parts):
        return False
    mutating = {"POST", "PUT", "PATCH", "DELETE", "post", "put", "patch", "delete"}
    for index, part in enumerate(parts):
        if part in ("--method", "-X") and index + 1 < len(parts) and parts[index + 1] in mutating:
            return False
    return True

def observed_in(rows):
    processes = {}
    for line in rows.splitlines():
        parts = line.split(None, 2)
        if len(parts) < 3 or not parts[0].isdigit() or not parts[1].isdigit():
            continue
        processes[parts[0]] = (parts[1], parts[2])
    for pid, (_ppid, args) in processes.items():
        if not pinned_lookup(args):
            continue
        current = pid
        seen = set()
        while current and current not in seen and current in processes:
            seen.add(current)
            parent, cmdline = processes[current]
            if "cursor-agent" in cmdline:
                return True
            current = parent
    return False

observed = False
deadline = time.time() + 780
while time.time() < deadline:
    cid = guest_id()
    if not cid:
        break
    phase_open = os.path.isfile(begin) and not os.path.isfile(end)
    if phase_open and not observed:
        try:
            rows = run(["top", cid, "-eo", "pid,ppid,args"])
        except (OSError, subprocess.SubprocessError):
            rows = ""
        if observed_in(rows):
            observed = True
    time.sleep(0.05)
if observed:
    print("agent_cli_process=observed")
    raise SystemExit(0)
print("isolation-limitation: pinned GitHub CLI lookup was not observed during the agent phase")
raise SystemExit(1)
PY
}

watch_guest_boundary() {
  local guest_dir="$1"
  local port="$2"
  local log="$3"
  local forwarder_ip=""
  local rc=0
  # The watcher is backgrounded, so errexit is not a reliable failure path.
  # Check every security-critical step and withhold success markers on failure.
  {
    if ! inspect_running_guest "$guest_dir" "$port"; then
      echo "isolation-limitation: trusted-side guest inspection failed"
      rc=1
    elif ! forwarder_ip="$(cat "$guest_dir/forwarder-ip")"; then
      echo "isolation-limitation: forwarder egress address was not recorded"
      rc=1
    elif ! tighten_relay_policy "$port" "$forwarder_ip"; then
      echo "isolation-limitation: relay policy tighten failed"
      rc=1
    elif ! verify_relay_policy "$port"; then
      echo "isolation-limitation: relay policy verification failed"
      rc=1
    else
      echo "relay_source=forwarder"
      if ! outside_channel_checks "$port"; then
        echo "isolation-limitation: outside-channel or control-plane checks failed"
        rc=1
      elif ! echo "ok" >"$guest_dir/launcher-inspect.ok"; then
        echo "isolation-limitation: launcher inspect marker could not be written"
        rc=1
      elif ! observe_agent_cli "$guest_dir"; then
        echo "isolation-limitation: trusted-side agent-phase CLI observation failed"
        rc=1
      fi
    fi
    if [[ "$rc" -ne 0 ]]; then
      echo "fail" >"$guest_dir/launcher-inspect.fail" || true
    fi
  } >"$log" 2>&1
  if [[ "$rc" -ne 0 ]]; then
    return 1
  fi
  grep -q 'docker_inspect_guest=passed' "$log" || return 1
  grep -q 'relay_source=forwarder' "$log" || return 1
  grep -q 'outside_relay_tcp=rejected' "$log" || return 1
  grep -q 'unauthorized_control=rejected' "$log" || return 1
  grep -q 'loopback_control_without_token_http=403' "$log" || return 1
  grep -q 'agent_cli_process=observed' "$log" || return 1
  return 0
}

run_docker_guest() {
  local image="varlock-coder-v4-guest:local"
  local guest_dir watcher_log host_service_pid="" watcher_pid=""
  if docker info >/dev/null 2>&1; then
    docker_cmd=(docker)
  else
    docker_cmd=(sudo docker)
  fi
  must run_limited "$DOCKER_TIMEOUT_SEC" "guest image build" \
    "${docker_cmd[@]}" build -t "$image" -f workload/guest.Dockerfile workload || return 1
  must run_limited "$DOCKER_TIMEOUT_SEC" "guest base image pull" \
    "${docker_cmd[@]}" pull debian:bookworm-slim || return 1
  must run_limited "$DOCKER_TIMEOUT_SEC" "forwarder image pull" \
    "${docker_cmd[@]}" pull alpine/socat:1.8.0.0 || return 1
  "${docker_cmd[@]}" image inspect --format 'guest_base_digest={{index .RepoDigests 0}}' debian:bookworm-slim || true
  "${docker_cmd[@]}" image inspect --format 'forwarder_digest={{index .RepoDigests 0}}' alpine/socat:1.8.0.0 || true
  echo "guest_image_local=$image"
  guest_gh_version="$("${docker_cmd[@]}" run --rm --network none --entrypoint /usr/local/bin/gh "$image" --version | head -n 1)" || return 1
  echo "guest_gh_version=${guest_gh_version}"
  [[ "$guest_gh_version" == gh\ version\ 2.107.0* ]] || {
    echo "isolation-limitation: guest image GitHub CLI version does not match the planned pin"
    return 1
  }
  guest_cursor_version="$("${docker_cmd[@]}" run --rm --network none --entrypoint /usr/local/bin/cursor-agent "$image" --disable-auto-update --version | head -n 1)" || return 1
  echo "guest_cursor_agent_version=${guest_cursor_version}"
  [[ "$guest_cursor_version" == *2026.12.10-bbb5732* ]] || {
    echo "isolation-limitation: guest image Cursor Agent version does not match the planned pin"
    return 1
  }

  guest_dir="$(mktemp -d /tmp/v4-guest-work.XXXXXX)" || return 1
  prepare_guest_workdir "$guest_dir" || return 1
  start_capture_relay "$guest_dir" || return 1
  install_docker_loopback_bridge "$PROXY_PORT" || return 1

  rm -f /tmp/v4-host-service.pid /tmp/v4-host-service.port
  start_host_service &
  host_service_pid=$!
  local i host_port=""
  for i in $(seq 1 40); do
    if [[ -s /tmp/v4-host-service.port && -s /tmp/v4-host-service.pid ]]; then
      host_port="$(cat /tmp/v4-host-service.port)"
      break
    fi
    sleep 0.1
  done
  [[ -n "$host_port" ]] || {
    echo "isolation-limitation: host-side probe service did not start"
    stop_host_service
    return 1
  }
  python3 - "$host_port" <<'PY' || {
import socket, sys
port = int(sys.argv[1])
sock = socket.socket()
sock.settimeout(2)
sock.connect(("127.0.0.1", port))
sock.close()
print("host_service_local=reachable")
PY
    echo "isolation-limitation: host-side probe service is not reachable from the launcher"
    stop_host_service
    return 1
  }
  gateway="$("${docker_cmd[@]}" network inspect bridge --format '{{(index .IPAM.Config 0).Gateway}}')" || {
    stop_host_service
    return 1
  }
  write_probe_targets "$guest_dir" "$gateway" "$host_port" || {
    stop_host_service
    return 1
  }

  watcher_log="$(mktemp /tmp/v4-watcher.XXXXXX)" || {
    stop_host_service
    return 1
  }
  watch_guest_boundary "$guest_dir" "$PROXY_PORT" "$watcher_log" &
  watcher_pid=$!

  # Schema stays on the trusted launcher path. The sandbox mounts only the
  # guest workdir, which contains the probe and no credential files.
  local guest_cmd guest_rc=1 watcher_rc=1
  guest_cmd=(
    varlock proxy run
    --path "$ROOT"
    --port "$PROXY_PORT"
    --sandbox=docker
    --sandbox-image "$image"
    -- /bin/bash ./guest-boundary.sh
  )
  set +e
  if docker info >/dev/null 2>&1; then
    (
      cd "$guest_dir"
      run_limited "$GUEST_TIMEOUT_SEC" "varlock docker guest" "${guest_cmd[@]}"
    )
  else
    run_limited "$GUEST_TIMEOUT_SEC" "varlock docker guest" \
      sg docker -c "cd $(printf '%q' "$guest_dir") && $(printf '%q ' "${guest_cmd[@]}")"
  fi
  guest_rc=$?
  wait_pid_limited "$watcher_pid" "$WATCHER_TIMEOUT_SEC" "trusted-side guest watcher"
  watcher_rc=$?
  set -e
  cat "$watcher_log" || return 1
  stop_host_service
  wait "$host_service_pid" >/dev/null 2>&1 || true
  stop_relay
  if ! stop_capture_relay; then
    echo "isolation-limitation: trusted capture relay did not shut down cleanly"
    guest_rc=1
  fi
  # Scan the launcher-private copies of the actual agent and CLI streams
  # before any later publication. The guest never receives the real GitHub
  # token for this check. The disposable Cursor key is compared privately
  # and is not printed.
  if ! scan_guest_cli_captures; then
    guest_rc=1
  fi
  if [[ "$watcher_rc" -ne 0 ]]; then
    echo "isolation-limitation: trusted-side runtime or outside-channel checks failed"
    return 1
  fi
  grep -q 'agent_cli_process=observed' "$watcher_log" || return 1
  grep -q 'docker_inspect_guest=passed' "$watcher_log" || return 1
  grep -q 'outside_relay_tcp=rejected' "$watcher_log" || return 1
  grep -q 'unauthorized_control=rejected' "$watcher_log" || return 1
  grep -q 'loopback_control_without_token_http=403' "$watcher_log" || return 1
  grep -q 'relay_source=forwarder' "$watcher_log" || return 1
  return "$guest_rc"
}

if varlock proxy run --help 2>/dev/null | grep -Eq -- '--sandbox'; then
  if ! docker_ready; then
    echo "installing launcher docker.io after inventory"
    set +e
    install_docker
    install_rc=$?
    set -e
    if [[ "$install_rc" -ne 0 ]]; then
      echo "isolation-limitation: launcher docker install failed"
      echo "boundary-end"
      exit 2
    fi
  fi
  if docker_ready; then
    selected="docker"
  fi
fi

echo "selected=$selected"
echo "boundary=docker"

if [[ "$selected" != "docker" ]]; then
  echo "isolation-limitation: docker guest mechanism is unavailable"
  echo "uid_fallback=ineligible"
  echo "boundary-end"
  exit 2
fi

# Capture the guest status explicitly. Calling run_docker_guest from an if
# condition would suppress errexit inside the function.
set +e
run_docker_guest
guest_rc=$?
set -e
if [[ "$guest_rc" -eq 0 ]]; then
  echo "docker_mediation=passed"
else
  echo "docker_mediation=failed"
  echo "uid_fallback=ineligible"
  guest_rc=1
fi

echo "boundary-end"
exit "$guest_rc"
