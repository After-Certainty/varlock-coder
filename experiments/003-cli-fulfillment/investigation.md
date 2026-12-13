# Experiment 003 CLI investigation

This record is the pre-integration investigation required by V3. It is upstream and source evidence. It is not a live Coder result.

## Chosen CLI

GitHub CLI (`gh`) is the representative ordinary CLI named by the roadmap and architecture. Compatibility remains a hypothesis until a confined Debian 12 guest exercises it.

Planning-time and implementation-time current release: `v2.107.0`, published 2026-12-10.

| Component | Pin |
| --- | --- |
| Archive | `gh_2.107.0_linux_amd64.tar.gz` |
| Archive SHA-256 | `3ff57ee1d323cf8ccb836f8fa4e59b9490aec0ebf596478e90f2ddd796bbb270` |
| Checksums file | `gh_2.107.0_checksums.txt` |
| Install path in the guest image | `/usr/local/bin/gh` |

Re-check the current GitHub CLI release at live execution. If a newer release is current, record the version actually tested rather than silently changing this pin.

Operator-host `gh` is `2.87.3` on Darwin. That local version is not the live pin. Upstream Varlock notes say Go tools including `gh` work with the proxy on Linux and fail on macOS because Go verifies TLS against the system keychain. V3 must test the Debian 12 Coder guest.

Varlock CLI release at implementation time remains `varlock@1.26.0`. Keep the V2 linux-x64 pin unless live execution shows a newer CLI release.

## Auth model

`gh` documentation and `cli/go-gh` source say github.com token lookup checks `GH_TOKEN` first, then `GITHUB_TOKEN`. Environment tokens take precedence over stored config or keyring credentials. Tokens from those variables are used as-is and are not refreshed.

The V2 schema proxies `GITHUB_TOKEN`. The V3 guest therefore:

- requires `GITHUB_TOKEN` to be a Varlock placeholder
- unsets `GH_TOKEN` so `gh` cannot prefer a different credential source
- uses an isolated `GH_CONFIG_DIR` with no stored login

`gh api` default method is `GET`. `gh api user` targets `https://api.github.com/user`. `gh api --method POST user` is the unauthorized mutating operation. The existing schema allows `GET /user` and blocks `POST /user`.

`cli/go-gh` attaches `Authorization: token <value>` for the resolved token. Varlock mediation must see the placeholder in that header. V2 `curl` used `Authorization: Bearer`. The live run must confirm injection for the `gh` header form.

## Placeholder handling

Public issue history for `gh` shows that an unexpected token string is still sent and fails at the server if GitHub rejects it. `gh auth status` masks unknown prefixes rather than refusing to send them. That is different from Copilot CLI, which has rejected non-PAT placeholders before making a request.

This remains a hypothesis until the live guest run. If `gh` rejects `vlk_placeholder_` before sending a request, record the limitation. Do not rewrite the placeholder into a GitHub-shaped value, and do not use `@proxy=passthrough`.

## Proxy and TLS

Varlock `proxy run` injects `HTTP_PROXY`, `HTTPS_PROXY`, `ALL_PROXY`, `NO_PROXY`, and CA variables including `SSL_CERT_FILE`.

`gh` HTTP clients start from Go `http.DefaultTransport`. Go honors `HTTPS_PROXY` / `HTTP_PROXY` / `NO_PROXY`. On Linux, Go honors `SSL_CERT_FILE`. On macOS, Go uses the system trust evaluator and may reject the proxy CA. The live guest is Linux.

If the guest `gh` call fails TLS verification or bypasses the proxy, record the limitation. Do not weaken the V2 guest boundary to obtain a pass.

## Extra hosts and CLI-specific configuration

Source for `gh` `v2.107.0`:

- Update checks call `https://api.github.com/repos/cli/cli/releases/latest`. That path is outside the `/user` allow rule.
- `ShouldCheckForUpdate` is false when `GH_NO_UPDATE_NOTIFIER` is set, and also when stdout or stderr is not a terminal. The guest probe captures output, so the update check may already be skipped. Set `GH_NO_UPDATE_NOTIFIER` anyway.
- Telemetry is disabled by `GH_TELEMETRY=false` or `0`. `DO_NOT_TRACK=1` also disables telemetry unless `GH_TELEMETRY` is set.
- `GH_PROMPT_DISABLED` disables interactive prompting.
- `GH_DEBUG=api` logs HTTP request headers, including authorization material. Evidence collection must unset `GH_DEBUG` and `DEBUG`.
- `GH_NO_EXTENSION_UPDATE_NOTIFIER` disables extension update checks. The V3 probe does not run extensions.

Required guest configuration for the live probe:

- isolated empty `GH_CONFIG_DIR`
- `GH_TOKEN` unset
- `GH_PROMPT_DISABLED=1`
- `GH_NO_UPDATE_NOTIFIER=1`
- `GH_NO_EXTENSION_UPDATE_NOTIFIER=1`
- `GH_TELEMETRY=false`
- `DO_NOT_TRACK=1`
- `GH_DEBUG` and `DEBUG` unset

Do not widen the allowlist merely because `gh` can contact other GitHub paths.

## Endpoint restrictions

Authorized operation: `gh api user --jq '{login:.login,id:.id}'` against `api.github.com` `GET /user`.

Unauthorized operation: `gh api --method POST user`. Acceptance requires a proxy-policy denial. A GitHub `404` or `405` is not that denial.

The same live run must still record the V2 negative cases.

## Install boundary

Install `gh` in the guest image during the trusted launcher image build. Verify the published checksum before copying the binary to `/usr/local/bin/gh`. The running guest must not receive download credentials or a path back to launcher secrets.

Do not install `gh` on the workspace template as the agent CLI. The unrestricted workspace user is the trusted launcher.

## Non-claims before the live run

This investigation does not claim that `gh` is proxy-compatible in this Coder environment. It does not claim that Linux `SSL_CERT_FILE` handling or placeholder send behavior has been observed here.

## Live follow-up

Live run `20261213224922-42db9a` later exercised the pinned guest `gh` path. The pre-integration hypotheses above are unchanged. The observed result is recorded in [README.md](README.md) and [evidence/RUN-20261213224922-42db9a.md](evidence/RUN-20261213224922-42db9a.md). At that execution, GitHub CLI `v2.107.0` and Varlock CLI `varlock@1.26.0` remained current.

Focused live run `20261213234508-bb4a73` later repeated that guest path with a trusted-side scan of the captured CLI streams and a Varlock-specific denial check. That result is recorded in [evidence/RUN-20261213234508-bb4a73.md](evidence/RUN-20261213234508-bb4a73.md). At that execution, GitHub CLI `v2.107.0` and Varlock CLI `varlock@1.26.0` remained current.
