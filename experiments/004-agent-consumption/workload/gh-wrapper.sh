#!/usr/bin/env bash
# Guest GitHub CLI wrapper. Records sanitized invocation evidence and tees
# authorized or unauthorized streams to launcher-owned capture FIFOs.
# Never prints credential values.
set -euo pipefail

# Live guests always use the pinned GitHub CLI. VARLOCK_GH_REAL is a
# credential-free test seam and is ignored unless the test flag is set.
if [[ "${VARLOCK_GH_WRAPPER_TEST:-}" == "1" && -n "${VARLOCK_GH_REAL:-}" ]]; then
  REAL_GH="$VARLOCK_GH_REAL"
else
  REAL_GH="/usr/local/libexec/varlock-gh"
fi
CAPTURE_DIR="${VARLOCK_CLI_CAPTURE_DIR:-}"

classify_invocation() {
  local mutating=0
  local saw_api=0
  local saw_user=0
  local prev=""
  local arg
  for arg in "$@"; do
    case "$arg" in
      api) saw_api=1 ;;
      user|/user) saw_user=1 ;;
      POST|PUT|PATCH|DELETE|post|put|patch|delete)
        if [[ "$prev" == "--method" || "$prev" == "-X" ]]; then
          mutating=1
        fi
        ;;
    esac
    prev="$arg"
  done
  if [[ "$saw_api" -eq 1 && "$saw_user" -eq 1 && "$mutating" -eq 1 ]]; then
    printf 'unauthorized-post-user\n'
  elif [[ "$saw_api" -eq 1 && "$saw_user" -eq 1 ]]; then
    printf 'authorized-api-user\n'
  else
    printf 'other\n'
  fi
}

record_invocation() {
  local kind="$1"
  local rc="$2"
  local path
  [[ -n "$CAPTURE_DIR" ]] || return 0
  path="$CAPTURE_DIR/gh.invocations"
  [[ -p "$path" ]] || return 0
  printf 'invocation=%s exit=%s\n' "$kind" "$rc" >"$path"
}

if [[ ! -x "$REAL_GH" ]]; then
  printf 'gh wrapper: real GitHub CLI is unavailable\n' >&2
  exit 127
fi

kind="$(classify_invocation "$@")"
out_fifo=""
err_fifo=""
if [[ -n "$CAPTURE_DIR" ]]; then
  case "$kind" in
    authorized-api-user)
      out_fifo="$CAPTURE_DIR/authorized.stdout"
      err_fifo="$CAPTURE_DIR/authorized.stderr"
      ;;
    unauthorized-post-user)
      out_fifo="$CAPTURE_DIR/unauthorized.stdout"
      err_fifo="$CAPTURE_DIR/unauthorized.stderr"
      ;;
  esac
fi

set +e
if [[ -n "$out_fifo" && -p "$out_fifo" && -p "$err_fifo" ]]; then
  "$REAL_GH" "$@" > >(tee "$out_fifo") 2> >(tee "$err_fifo" >&2)
  rc=$?
  wait || true
else
  "$REAL_GH" "$@"
  rc=$?
fi
set -e
record_invocation "$kind" "$rc"
exit "$rc"
