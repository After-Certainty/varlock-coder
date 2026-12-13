#!/usr/bin/env bash
# Controlled V1 workload: one public-TLS GitHub HTTPS request through the proxy.
# Prints only sanitized fields. Never prints credential values.
set -euo pipefail

: "${GITHUB_TOKEN:?GITHUB_TOKEN must be set to a Varlock placeholder in the proxied child}"

if [[ "$GITHUB_TOKEN" != vlk_placeholder_* ]]; then
  printf 'github-user: child GITHUB_TOKEN is not a Varlock placeholder\n' >&2
  exit 1
fi

body="$(mktemp)"
trap 'rm -f "$body"' EXIT

http_code="$(
  curl --silent --show-error --output "$body" --write-out '%{http_code}' \
    --header 'Accept: application/vnd.github+json' \
    --header "Authorization: Bearer ${GITHUB_TOKEN}" \
    --header 'X-GitHub-Api-Version: 2022-11-28' \
    --header 'User-Agent: varlock-coder-v1' \
    https://api.github.com/user
)"

if [[ "$http_code" != 200 ]]; then
  printf 'github-user: GitHub HTTPS request failed with HTTP %s\n' "$http_code" >&2
  exit 1
fi

python3 - "$body" <<'PY'
import json
import sys

with open(sys.argv[1], encoding="utf-8") as handle:
    payload = json.load(handle)

login = payload.get("login")
user_id = payload.get("id")
if not login or user_id is None:
    raise SystemExit("github-user: sanitized GitHub response missing login or id")

print(f"github-user: HTTP 200 login={login} id={user_id}")
PY
