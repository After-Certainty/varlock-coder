#!/usr/bin/env bash
# Trusted-launcher inventory. Prints capability facts only. Never prints secrets.
set -euo pipefail

echo "inventory-begin"
echo "user=$(id -un)"
echo "uid=$(id -u)"
if sudo -n true >/dev/null 2>&1; then
  echo "launcher_sudo=yes"
else
  echo "launcher_sudo=no"
fi
if command -v docker >/dev/null 2>&1; then
  echo "docker=present"
else
  echo "docker=absent"
fi
if [[ -S /var/run/docker.sock ]]; then
  echo "docker_sock=present"
else
  echo "docker_sock=absent"
fi
if command -v bwrap >/dev/null 2>&1; then
  echo "bwrap=present"
else
  echo "bwrap=absent"
fi
if command -v unshare >/dev/null 2>&1; then
  echo "unshare=present"
else
  echo "unshare=absent"
fi
if [[ -r /proc/sys/kernel/unprivileged_userns_clone ]]; then
  echo "unprivileged_userns_clone=$(cat /proc/sys/kernel/unprivileged_userns_clone)"
else
  echo "unprivileged_userns_clone=unset"
fi
if command -v unshare >/dev/null 2>&1 && unshare --user --map-root-user true >/dev/null 2>&1; then
  echo "userns_map_root=yes"
else
  echo "userns_map_root=no"
fi
if command -v iptables >/dev/null 2>&1; then
  echo "iptables=present"
else
  echo "iptables=absent"
fi
echo "varlock=$(varlock --version 2>/dev/null || echo missing)"
if varlock proxy run --help 2>/dev/null | grep -q -- '--sandbox'; then
  echo "varlock_sandbox_flag=present"
else
  echo "varlock_sandbox_flag=absent"
fi
if curl --disable --silent --show-error --max-time 8 --output /dev/null --write-out '' https://api.github.com >/dev/null 2>&1; then
  echo "launcher_direct_egress=yes"
else
  echo "launcher_direct_egress=no"
fi
if curl --disable --silent --show-error --max-time 3 --output /dev/null http://169.254.169.254/ >/dev/null 2>&1; then
  echo "launcher_metadata=reachable"
else
  echo "launcher_metadata=unreachable"
fi
echo "inventory-end"
