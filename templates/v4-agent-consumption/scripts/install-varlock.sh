# Install the pinned standalone Varlock binary after verifying the release archive.
# shellcheck shell=bash

install_varlock() {
  local pin_file="$1"
  # shellcheck disable=SC1090
  source "$pin_file"

  export DEBIAN_FRONTEND=noninteractive
  apt-get -o DPkg::Lock::Timeout=120 -o Acquire::Retries=3 update
  apt-get -o DPkg::Lock::Timeout=120 -o Acquire::Retries=3 install -y --no-install-recommends \
    ca-certificates curl tar gzip python3 zstd

  local stage
  stage="$(mktemp -d /tmp/varlock-install.XXXXXX)"
  trap 'rm -rf "$stage"' RETURN

  curl --proto '=https' --proto-redir '=https' --fail --silent --show-error --location \
    --retry 2 --connect-timeout 10 --max-time 300 \
    -o "$stage/$VARLOCK_ARCHIVE" \
    "${VARLOCK_RELEASE_BASE}/${VARLOCK_ARCHIVE}"
  curl --proto '=https' --proto-redir '=https' --fail --silent --show-error --location \
    --retry 2 --connect-timeout 10 --max-time 60 \
    -o "$stage/checksums.txt" \
    "${VARLOCK_RELEASE_BASE}/checksums.txt"

  grep " ${VARLOCK_ARCHIVE}\$" "$stage/checksums.txt" | grep -q "^${VARLOCK_SHA256} " \
    || {
      printf 'install-varlock: pinned sha256 is absent from release checksums.txt\n' >&2
      return 1
    }
  printf '%s  %s\n' "$VARLOCK_SHA256" "$stage/$VARLOCK_ARCHIVE" | sha256sum --check --status \
    || {
      printf 'install-varlock: archive checksum mismatch\n' >&2
      return 1
    }

  tar -xzf "$stage/$VARLOCK_ARCHIVE" -C "$stage"
  test -x "$stage/varlock"
  install -m 0755 "$stage/varlock" /usr/local/bin/varlock
  /usr/local/bin/varlock --version
}
