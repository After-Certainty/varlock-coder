# Pinned operator CLIs for the V1 workspace.
# Codex pins match the current everyday GCE workspace template.
# Grok pins the stable linux-x86_64 release observed at template update time.
# shellcheck shell=bash

CODEX_VERSION="0.174.0"
CODEX_ARCHIVE="codex-package-x86_64-unknown-linux-musl.tar.gz"
CODEX_SHA256="c354d08714521549f1b7f68de00c1eceab1672ef621f421e803ba056a7a51013"
CODEX_URL="https://github.com/openai/codex/releases/download/rust-v${CODEX_VERSION}/${CODEX_ARCHIVE}"

GROK_VERSION="1.0.112"
GROK_ARTIFACT="grok-${GROK_VERSION}-linux-x86_64.zst"
GROK_ZST_SHA256="ede13c7b31361b31a1151747810c4df2d3e577d55de46464863ca03c4f8df521"
GROK_BIN_SHA256="ceafd11e39f97a608b7ff467bc7830a4f2102ae5ca2465445f032c12e2233145"
GROK_URL="https://x.ai/cli/${GROK_ARTIFACT}"
