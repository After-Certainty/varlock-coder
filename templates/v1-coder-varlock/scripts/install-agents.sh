# Install pinned Codex and Grok CLIs for the workspace user.
# Does not create Codex or Grok login files.
# shellcheck shell=bash

install_grok() {
  local destination="$1"
  local stage="$destination.partial"
  local version_out

  if [[ ! "$GROK_ZST_SHA256" =~ ^[a-f0-9]{64}$ || ! "$GROK_BIN_SHA256" =~ ^[a-f0-9]{64}$ ]]; then
    printf 'install-agents: Grok checksum pins are invalid\n' >&2
    return 1
  fi
  if ! command -v zstd >/dev/null 2>&1; then
    printf 'install-agents: zstd is required to install Grok\n' >&2
    return 1
  fi

  mkdir -p "$(dirname "$destination")"
  exec 8> "$destination.lock"
  flock 8
  rm -rf "$stage"
  if [[ -x "$destination/grok" && -f "$destination/.artifact-sha256" ]] \
    && [[ "$(cat "$destination/.artifact-sha256")" == "$GROK_BIN_SHA256" ]]; then
    printf 'install-agents: grok already installed (version=%s)\n' "$GROK_VERSION" >&2
  else
    mkdir -p "$stage"
    download_file "$GROK_URL" "$stage/artifact.zst" 80
    if ! printf '%s  %s\n' "$GROK_ZST_SHA256" "$stage/artifact.zst" | sha256sum --check --status; then
      printf 'install-agents: Grok archive checksum mismatch\n' >&2
      rm -rf "$stage"
      return 1
    fi
    zstd -q -d -o "$stage/grok" "$stage/artifact.zst"
    if ! printf '%s  %s\n' "$GROK_BIN_SHA256" "$stage/grok" | sha256sum --check --status; then
      printf 'install-agents: Grok binary checksum mismatch\n' >&2
      rm -rf "$stage"
      return 1
    fi
    chmod 0755 "$stage/grok"
    version_out="$("$stage/grok" --version)"
    case "$version_out" in
      *"$GROK_VERSION"*) ;;
      *)
        printf 'install-agents: Grok version mismatch want=%s got=%s\n' "$GROK_VERSION" "$version_out" >&2
        rm -rf "$stage"
        return 1
        ;;
    esac
    printf '%s\n' "$GROK_BIN_SHA256" > "$stage/.artifact-sha256"
    rm -rf "$destination"
    mv "$stage" "$destination"
  fi
}

install_workspace_agents() {
  local releases="$HOME/.local/share/varlock-coder/releases"
  local bin_dir="$HOME/.local/bin"
  local codex_dir grok_dir version_out

  mkdir -p "$bin_dir" "$HOME/src" "$releases"

  codex_dir="$releases/codex-$CODEX_VERSION"
  install_release "$codex_dir" bin/codex "$CODEX_URL" "$CODEX_SHA256" 0 220
  ln -sfn "$codex_dir/bin/codex" "$bin_dir/codex"
  version_out="$("$bin_dir/codex" --version)"
  case "$version_out" in
    *"$CODEX_VERSION"*) ;;
    *)
      printf 'install-agents: Codex version mismatch want=%s got=%s\n' "$CODEX_VERSION" "$version_out" >&2
      return 1
      ;;
  esac
  provision_codex_permissions

  grok_dir="$releases/grok-$GROK_VERSION"
  install_grok "$grok_dir"
  ln -sfn "$grok_dir/grok" "$bin_dir/grok"
  version_out="$("$bin_dir/grok" --version)"
  case "$version_out" in
    *"$GROK_VERSION"*) ;;
    *)
      printf 'install-agents: Grok version mismatch want=%s got=%s\n' "$GROK_VERSION" "$version_out" >&2
      return 1
      ;;
  esac

  # Keep the pinned build in place unless the operator later edits this file.
  if [[ ! -e "$HOME/.grok/config.toml" && ! -L "$HOME/.grok/config.toml" ]]; then
    install -d -m 0700 "$HOME/.grok"
    umask 077
    printf '%s\n' '[cli]' 'auto_update = false' > "$HOME/.grok/config.toml"
    chmod 0600 "$HOME/.grok/config.toml"
  fi

  printf 'install-agents: codex=%s grok=%s\n' "$CODEX_VERSION" "$GROK_VERSION"
}
