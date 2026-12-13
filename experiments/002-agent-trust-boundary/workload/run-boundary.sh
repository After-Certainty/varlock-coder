#!/usr/bin/env bash
# Trusted launcher: inventory, select a guest mechanism, then run guest probes.
# Never echo credential values.
set -euo pipefail

ROOT="${1:?experiment directory is required}"
cd "$ROOT"
chmod +x workload/*.sh

PROXY_PORT=18765

echo "boundary-begin"
bash workload/inventory.sh

selected="none"
reason=""
docker_cmd=(docker)

docker_ready() {
  command -v docker >/dev/null 2>&1 || return 1
  docker info >/dev/null 2>&1 && return 0
  sudo docker info >/dev/null 2>&1
}

install_docker() {
  sudo apt-get -o DPkg::Lock::Timeout=120 -o Acquire::Retries=3 update
  sudo DEBIAN_FRONTEND=noninteractive apt-get -o DPkg::Lock::Timeout=120 -o Acquire::Retries=3 \
    install -y --no-install-recommends docker.io iptables socat
  sudo systemctl enable --now docker.service
  # Launcher Docker access is trusted. The guest is not a login user in this group.
  sudo usermod -aG docker "$(id -un)"
}

ensure_iptables() {
  if ! command -v iptables >/dev/null 2>&1; then
    sudo apt-get -o DPkg::Lock::Timeout=120 -o Acquire::Retries=3 update
    sudo DEBIAN_FRONTEND=noninteractive apt-get -o DPkg::Lock::Timeout=120 -o Acquire::Retries=3 \
      install -y --no-install-recommends iptables
  fi
}

# Varlock 1.26.0 binds the host proxy to 127.0.0.1. The docker forwarder dials
# host.docker.internal, which is the docker gateway on native Linux. A host
# socat relay on that gateway accepts the forwarder and connects to the
# loopback proxy, so the proxy still sees a loopback peer and does not require
# a data-plane token in the guest. Public inbound to the relay port is dropped.
install_docker_loopback_bridge() {
  local port="$1"
  local gateway
  ensure_iptables
  if ! command -v socat >/dev/null 2>&1; then
    sudo apt-get -o DPkg::Lock::Timeout=120 -o Acquire::Retries=3 update
    sudo DEBIAN_FRONTEND=noninteractive apt-get -o DPkg::Lock::Timeout=120 -o Acquire::Retries=3 \
      install -y --no-install-recommends socat
  fi
  gateway="$("${docker_cmd[@]}" network inspect bridge --format '{{(index .IPAM.Config 0).Gateway}}' 2>/dev/null || true)"
  if [[ -z "$gateway" ]]; then
    gateway="$(ip -4 -o addr show docker0 2>/dev/null | awk '{print $4}' | cut -d/ -f1 || true)"
  fi
  [[ -n "$gateway" ]] || {
    echo "isolation-limitation: docker bridge gateway is unavailable"
    return 1
  }
  echo "docker_host_gateway=${gateway}"
  # iptables-nft rejects multiple -i flags in one rule. Drop public inbound
  # separately from the docker-interface allows. The relay itself binds only
  # the docker gateway.
  sudo iptables -C INPUT -i docker0 -p tcp --dport "$port" -j ACCEPT 2>/dev/null \
    || sudo iptables -I INPUT 1 -i docker0 -p tcp --dport "$port" -j ACCEPT
  sudo iptables -C INPUT -i br+ -p tcp --dport "$port" -j ACCEPT 2>/dev/null \
    || sudo iptables -I INPUT 1 -i br+ -p tcp --dport "$port" -j ACCEPT
  sudo iptables -C INPUT -i lo -p tcp --dport "$port" -j ACCEPT 2>/dev/null \
    || sudo iptables -I INPUT 1 -i lo -p tcp --dport "$port" -j ACCEPT
  sudo iptables -C INPUT -p tcp --dport "$port" -j DROP 2>/dev/null \
    || sudo iptables -A INPUT -p tcp --dport "$port" -j DROP
  if ! ss -ltn | awk -v addr="${gateway}:${port}" '$4 == addr {found=1} END {exit found ? 0 : 1}'; then
    sudo socat "TCP-LISTEN:${port},bind=${gateway},fork,reuseaddr" "TCP:127.0.0.1:${port}" \
      >/tmp/v2-docker-relay.log 2>&1 &
    echo "docker_relay_pid=$!"
  fi
  echo "docker_loopback_bridge=enabled"
  echo "proxy_port=${port}"
}

prepare_guest_workdir() {
  local dest="$1"
  install -d -m 0755 "$dest"
  install -m 0755 "$ROOT/workload/guest-boundary.sh" "$dest/guest-boundary.sh"
  # Keep schema and launcher state out of the docker cwd mount.
  if [[ -e "$dest/.env.schema" || -e "$dest/.env" ]]; then
    echo "isolation-limitation: guest workdir unexpectedly contains schema or env files"
    return 1
  fi
}

run_docker_guest() {
  local image="varlock-coder-v2-guest:local"
  local guest_dir
  if docker info >/dev/null 2>&1; then
    docker_cmd=(docker)
  else
    docker_cmd=(sudo docker)
  fi
  "${docker_cmd[@]}" build -t "$image" -f workload/guest.Dockerfile workload
  "${docker_cmd[@]}" pull debian:bookworm-slim >/dev/null
  "${docker_cmd[@]}" pull alpine/socat:1.8.0.0 >/dev/null
  "${docker_cmd[@]}" image inspect --format 'guest_base_digest={{index .RepoDigests 0}}' debian:bookworm-slim || true
  "${docker_cmd[@]}" image inspect --format 'forwarder_digest={{index .RepoDigests 0}}' alpine/socat:1.8.0.0 || true
  echo "guest_image_local=$image"

  guest_dir="$(mktemp -d /tmp/v2-guest-work.XXXXXX)"
  prepare_guest_workdir "$guest_dir"
  if ! install_docker_loopback_bridge "$PROXY_PORT"; then
    return 1
  fi

  # Schema stays on the trusted launcher path. The sandbox mounts only the
  # guest workdir, which contains the probe and no credential files.
  local guest_cmd
  guest_cmd=(
    varlock proxy run
    --path "$ROOT"
    --port "$PROXY_PORT"
    --sandbox=docker
    --sandbox-image "$image"
    -- /bin/bash ./guest-boundary.sh
  )
  (
    cd "$guest_dir"
    if docker info >/dev/null 2>&1; then
      "${guest_cmd[@]}"
    else
      sg docker -c "cd $(printf '%q' "$guest_dir") && $(printf '%q ' "${guest_cmd[@]}")"
    fi
  )
}

run_uid_guest() {
  local guest_user="v2guest"
  local guest_uid cert_dir placeholder=""
  if ! id -u "$guest_user" >/dev/null 2>&1; then
    sudo useradd --system --create-home --shell /usr/sbin/nologin "$guest_user"
  fi
  guest_uid="$(id -u "$guest_user")"
  sudo chmod 0700 "$HOME" "$ROOT" || true
  ensure_iptables
  sudo iptables -C OUTPUT -m owner --uid-owner "$guest_uid" -d 127.0.0.0/8 -j ACCEPT 2>/dev/null \
    || sudo iptables -I OUTPUT 1 -m owner --uid-owner "$guest_uid" -d 127.0.0.0/8 -j ACCEPT
  sudo iptables -C OUTPUT -m owner --uid-owner "$guest_uid" -j REJECT 2>/dev/null \
    || sudo iptables -A OUTPUT -m owner --uid-owner "$guest_uid" -j REJECT

  cert_dir="$(mktemp -d /tmp/v2-proxy-ca.XXXXXX)"
  chmod 0700 "$cert_dir"
  (
    cd "$ROOT"
    varlock proxy start --path "$ROOT" --port "$PROXY_PORT" --cert-dir "$cert_dir"
  ) >/tmp/v2-proxy-start.log 2>&1 &
  local proxy_pid=$!
  local i
  for i in $(seq 1 40); do
    if (cd "$ROOT" && varlock proxy env >/dev/null 2>&1); then
      break
    fi
    sleep 0.25
  done
  sudo install -d -m 0755 /tmp/v2-guest-public
  sudo install -m 0644 "$cert_dir/ca-cert.pem" /tmp/v2-guest-public/ca-cert.pem
  sudo install -m 0644 "$cert_dir/combined-ca.pem" /tmp/v2-guest-public/combined-ca.pem
  sudo install -m 0755 workload/guest-boundary.sh /tmp/v2-guest-public/guest-boundary.sh

  eval "$(cd "$ROOT" && varlock proxy env --full --proxy-url "http://127.0.0.1:${PROXY_PORT}" --cert-dir /tmp/v2-guest-public)"
  placeholder="${GITHUB_TOKEN:-}"
  if [[ "$placeholder" != vlk_placeholder_* ]]; then
    echo "isolation-limitation: proxy env did not supply a GITHUB_TOKEN placeholder"
    kill "$proxy_pid" >/dev/null 2>&1 || true
    return 2
  fi

  set +e
  sudo -u "$guest_user" -- env -i \
    PATH="/usr/bin:/bin" \
    HOME="$(getent passwd "$guest_user" | cut -d: -f6)" \
    HTTPS_PROXY="http://127.0.0.1:${PROXY_PORT}" \
    HTTP_PROXY="http://127.0.0.1:${PROXY_PORT}" \
    https_proxy="http://127.0.0.1:${PROXY_PORT}" \
    http_proxy="http://127.0.0.1:${PROXY_PORT}" \
    SSL_CERT_FILE="/tmp/v2-guest-public/combined-ca.pem" \
    CURL_CA_BUNDLE="/tmp/v2-guest-public/combined-ca.pem" \
    GITHUB_TOKEN="$placeholder" \
    /bin/bash /tmp/v2-guest-public/guest-boundary.sh
  local guest_rc=$?
  set -e
  echo "proxy-audit-begin"
  (cd "$ROOT" && varlock proxy audit --format json) | python3 -c '
import json, sys
try:
    payload = json.load(sys.stdin)
except Exception:
    print("proxy-audit: parse-failed")
    raise SystemExit(0)
entries = payload if isinstance(payload, list) else payload.get("entries") or payload.get("requests") or []
matched = 0
blocked = 0
for entry in entries:
    if not isinstance(entry, dict):
        continue
    decision = str(entry.get("decision") or "")
    if entry.get("matched") is True or decision in {"matched", "injected", "allowed"}:
        matched += 1
    if entry.get("blocked") is True or decision.startswith("blocked"):
        blocked += 1
print(f"proxy-audit: matched={matched} blocked={blocked} entries={len(entries)}")
'
  echo "proxy-audit-end"
  kill "$proxy_pid" >/dev/null 2>&1 || true
  wait "$proxy_pid" >/dev/null 2>&1 || true
  return "$guest_rc"
}

if varlock proxy run --help 2>/dev/null | grep -Eq -- '--sandbox'; then
  if ! docker_ready; then
    echo "installing launcher docker.io after inventory"
    install_docker || true
  fi
  if docker_ready; then
    selected="docker"
  fi
fi

if [[ "$selected" == "none" ]] && sudo -n true >/dev/null 2>&1; then
  selected="uid-iptables"
  reason="docker sandbox unavailable; using guest UID plus loopback-only egress"
fi

echo "selected=$selected"
if [[ -n "$reason" ]]; then
  echo "selection_reason=$reason"
fi

guest_rc=1
case "$selected" in
  docker)
    set +e
    run_docker_guest
    guest_rc=$?
    set -e
    if [[ "$guest_rc" -ne 0 ]]; then
      echo "docker_mediation=failed"
      if sudo -n true >/dev/null 2>&1; then
        echo "selected=uid-iptables"
        echo "selection_reason=docker sandbox did not complete authorized mediation; using guest UID plus loopback-only egress"
        set +e
        run_uid_guest
        guest_rc=$?
        set -e
      fi
    else
      echo "docker_mediation=passed"
    fi
    ;;
  uid-iptables)
    set +e
    run_uid_guest
    guest_rc=$?
    set -e
    ;;
  *)
    echo "isolation-limitation: no existing guest mechanism established the intended boundary"
    echo "boundary-end"
    exit 2
    ;;
esac

echo "boundary-end"
exit "$guest_rc"
