# Experiment 003 — Ordinary CLI fulfillment

## Question

Can an existing command-line tool exercise an authorized capability through Varlock without application-specific changes, while the V2 confined-guest boundary remains intact?

## Hypothesis

A checksum-verified GitHub CLI release can run inside the V2 confined docker guest, use the Varlock placeholder and injected proxy/CA environment, and complete an authorized GitHub `GET /user` without receiving the underlying credential.

GitHub CLI compatibility is a hypothesis. Upstream Varlock notes that Go tools such as `gh` work with the proxy on Linux and fail on macOS. V3 tests the Debian 12 Coder guest, not the operator Mac.

The workspace login user remains the trusted launcher. The ordinary CLI inherits the V2 boundary only if it runs inside the guest.

## Intended boundary

Trusted side:

- Coder control plane, GCE VM, startup scripts, and the workspace login user
- Varlock proxy, schema, credential resolution, operator policy, session CA private key, and launcher state
- Docker and the host relay used only by the launcher

Untrusted guest:

- Placeholders only
- Checksum-verified `gh` binary
- No credential files, plugin bootstrap secrets, or proxy CA private key
- No sudo, Docker socket, or privileged container access
- Network path limited to the mediation channel

```text
operator host
    |
    v
Coder workspace
    |
    +-- trusted launcher
    |     - Varlock proxy
    |     - schema and credential resolution
    |     - operator policy
    |     - session CA private key
    |     - Docker / host relay
    |
    +-- confined guest
          - placeholders only
          - gh inside the guest
          - authorized request through Varlock
          - no credential files, sudo, Docker socket, or direct egress
                |
                v
          verified public-TLS GitHub API
```

## Environment

Planned live environment:

- Isolated experiment-owned Coder template and workspace
- Debian 12 GCE, x86_64
- Dogfood GCP project `after-certainty` and workspace service account `pade-coder-workspace@after-certainty.iam.gserviceaccount.com`
- Ephemeral public IP, because this project currently has no Cloud NAT
- Operator Coder CLI host outside protected workspace `gcp-dev`
- Confined guest, not the workspace login user
- No PADE, Runtime Conditions, Codex, or Grok

## Dependencies and version pins

| Component | Planned pin |
| --- | --- |
| Varlock standalone linux-x64 | `1.26.0` |
| Varlock archive | `varlock-linux-x64.tar.gz` |
| Varlock archive SHA-256 | `8800bc47a14b7e4372295ff079b943ee73c5ff95da48be1b08afdcb9b6ceba03` |
| GitHub CLI | `2.107.0` |
| GitHub CLI archive | `gh_2.107.0_linux_amd64.tar.gz` |
| GitHub CLI archive SHA-256 | `3ff57ee1d323cf8ccb836f8fa4e59b9490aec0ebf596478e90f2ddd796bbb270` |
| Workspace OS | Debian 12 |
| Ordinary CLI | `gh` |
| Authorized operation | `gh api user` against `https://api.github.com/user` |
| Proxy policy | `@proxyConfig={egress="strict"}` |
| Allowed operation | GitHub `GET /user` |

Re-check the current Varlock CLI release and GitHub CLI release at live execution time. If a newer release is current, record the version actually tested rather than silently changing these pins.

At live execution, GitHub CLI `v2.107.0` and Varlock CLI `varlock@1.26.0` remained current. The live guest reported `gh version 2.107.0 (2026-12-10)`. The workspace reported Varlock `1.26.0`.

The CLI investigation is in [investigation.md](investigation.md). That record is source and documentation evidence. It is not a live Coder result.

## Reproduction instructions

Credential-free checks, including fake-CLI harness regressions:

```bash
bash experiments/003-cli-fulfillment/harness/tests/run_tests.sh
python3 .github/scripts/verify-foundation.py
```

Those checks do not contact Coder, GCP, or GitHub. CI runs the foundation checks and this experiment's credential-free harness tests.

Live run, only after explicit operator approval, from an authenticated Coder CLI host outside `gcp-dev`:

```bash
export VARLOCK_CODER_V3_LIVE=1
export VARLOCK_V3_GITHUB_TOKEN=...   # disposable token; do not commit or print it
bash experiments/003-cli-fulfillment/harness/run.sh
```

The harness refuses to start without `VARLOCK_CODER_V3_LIVE=1`, refuses to run from `gcp-dev`, refuses colliding `v3c-*` names, records the authenticated owner and created resource IDs, and deletes only those IDs. Absence is checked by recorded ID, not by name alone. Lookup, parse, or secret-scan failures fail closed and retain the recovery manifest. Captured workspace output is scanned privately before display. After the guest exits, the trusted launcher scans the captured `gh` stdout and stderr with the disposable token, deletes those captures, and fails closed on a match, a missing capture, or a scan error. The guest never receives the real token for that scan. CLI acceptance requires a disposable `VARLOCK_V3_GITHUB_TOKEN`, a clean trusted-side CLI output scan, and Varlock's denial prefix for unauthorized `gh` `POST /user`. Generic HTTP 403 text is not proxy-denial evidence.

Do not use the ordinary `gh` keyring token as the experiment credential. Do not use `@proxy=passthrough`. Do not run `gh` as the unrestricted workspace user and treat that as V3 success. Do not weaken the negative cases to obtain a passing result.

## Positive and negative acceptance cases

Positive, live:

- Confined guest `gh` performs authorized GitHub user lookup through Varlock
- Guest credential variables remain Varlock placeholders
- Proxy summary shows a matched authorized CLI request

Negative, live, from the guest's granted privileges:

- Existing V2 credential-access, bypass, destination, unauthorized-operation, and control-plane denials still hold
- Unauthorized `gh` operation is rejected with Varlock's denial prefix, not merely a generic HTTP 403
- Trusted-side scan of the captured `gh` stdout and stderr finds no underlying credential

Negative / refusal, credential-free:

- Live harness exits unless `VARLOCK_CODER_V3_LIVE=1`
- Protected template `gcp-development` and workspace `gcp-dev` are refused
- Colliding template or workspace names are refused and left intact
- Cleanup fails closed on unavailable API responses, malformed JSON, invalid list rows, renamed IDs, ID mismatch, and resources that remain after delete
- Captured output that contains the disposable token is not displayed or retained
- A failed secret scan does not publish captured output
- A synthetic token placed only in otherwise discarded CLI stderr fails the trusted-side capture scan, removes the captures, and is not printed
- Generic HTTP 403 CLI output is not accepted as a Varlock proxy block
- Schema keeps strict egress, a narrow GitHub allow rule, and no passthrough

## Sanitized evidence

See [evidence/README.md](evidence/README.md). Credential-free checks are not live acceptance.

## Actual results

Implementation started from merged `main` at `08d2a24`. The CLI investigation is recorded in [investigation.md](investigation.md). That investigation is source evidence. It is not the live result.

Live run `20261213224922-42db9a` used a fresh Debian 12 GCE workspace from the experiment-owned V3 template. The workspace reported Varlock `1.26.0`. The trusted launcher built a guest image that checksum-verified and installed GitHub CLI `2.107.0`. The confined docker guest then ran the V2 negative probes and the ordinary CLI path.

Recorded positive results from that run:

- Guest `gh api user` completed authorized GitHub user lookup through Varlock. Sanitized result: login `ksteffe`, id `43043`.
- Guest `GITHUB_TOKEN` remained a Varlock placeholder. The probe unset `GH_TOKEN` so `gh` used that schema-managed placeholder.
- Guest `gh --version` matched the planned pin.
- Proxy summary: `req=5 matched=4 blocked=3`. The authorized CLI lookup is one of the matched requests.
- Varlock printed a generic-placeholder warning for `GITHUB_TOKEN`. Guest `gh` still sent the request and received the authorized result. The live run did not rewrite the placeholder.

Recorded negative results from the same guest:

- V2 cases still held: no sudo, Docker socket, or Docker daemon; no known credential files or operator schema; no process-environment credential; raw GitHub, metadata, relay, and host-service TCP failed closed; unauthorized `example.com` and `POST /user` were proxy-policy denials; unauthorized control through the mediation channel returned HTTP 403.
- Unauthorized `gh api --method POST user` was recorded as a proxy-policy rejection. That run accepted generic HTTP 403 text and discarded the raw `gh` streams, so it is preserved as the first live CLI run rather than the tightened scan and denial gate.
- Sanitized projected CLI output recorded login and id. The outer harness scan covered those projected markers and the launcher log. It did not scan the discarded raw `gh` streams.
- Launcher loopback control without a session token returned HTTP 403. Public-interface relay TCP was rejected.

The launcher exited 0, and the harness accepted the run. Experiment-owned workspace `v3c-w-20261213224922-42db9a` and template `v3c-20261213224922-42db9a` were destroyed. Protected `gcp-dev` and `gcp-development` remained. Isolated `v1c-varlock` and `v1c-work` remained.

Focused live run `20261213234508-bb4a73` repeated the confined-guest CLI exercise after the review fixes. At that execution, GitHub CLI `v2.107.0` and Varlock CLI `varlock@1.26.0` remained current. The workspace reported Varlock `1.26.0`. The guest reported `gh version 2.107.0 (2026-12-10)`.

Recorded results from that focused run:

- Guest `gh api user` again completed authorized GitHub user lookup through Varlock. Sanitized result: login `ksteffe`, id `43043`.
- Unauthorized `gh api --method POST user` included `Blocked by the varlock credential proxy`. The guest recorded `guest-cli-denial: blocked-by-varlock-proxy`.
- The trusted launcher scanned the four captured `gh` streams with the disposable token and recorded `cli_output_scan=clean` and `cli_denial_reason=blocked-by-varlock-proxy`. Capture contents were not published.
- The V2 negative cases still held, including HTTP 403 control-plane denial. Proxy summary remained `req=5 matched=4 blocked=3`.
- The launcher exited 0, and the harness accepted the run only with the clean scan and the sanitized Varlock denial reason.
- Experiment-owned workspace `v3c-w-20261213234508-bb4a73` and template `v3c-20261213234508-bb4a73` were destroyed. Protected `gcp-dev` and `gcp-development` remained. Isolated `v1c-varlock` and `v1c-work` remained.

Required guest CLI configuration for this result:

- isolated empty `GH_CONFIG_DIR`
- `GH_TOKEN` unset
- `GH_PROMPT_DISABLED=1`
- `GH_NO_UPDATE_NOTIFIER=1`
- `GH_NO_EXTENSION_UPDATE_NOTIFIER=1`
- `GH_TELEMETRY=false`
- `DO_NOT_TRACK=1`
- `GH_DEBUG` and `DEBUG` unset

The existing V2 proxy policy was reused: strict egress, `api.github.com` `GET /user` allow, mutating `/user` methods blocked, no passthrough. The allowlist was not widened.

## Limitations

- Same-host, same-user proxy operation remains insufficient isolation. The demonstrated CLI boundary is the confined docker guest, not the workspace login user.
- The unrestricted workspace login user remains trusted launcher authority.
- Only proxy-aware clients are covered. This result is GitHub CLI `2.107.0` on the Debian 12 guest. It is not a claim about other CLIs or about macOS.
- The live probe used documented `gh` configuration to keep update and telemetry requests off the narrow allowlist.
- Varlock warned that `GITHUB_TOKEN` used a generic placeholder. The tested `gh` path still completed. That warning remains relevant for other clients.
- Response scrubbing remains defense in depth.
- Wire injection requires a verified public-TLS upstream.
- This dogfood GCP project currently has no Cloud NAT, so the workspace used a public IP.
- Later agents that run as the unrestricted workspace user do not inherit this guest boundary.
- Coder, the GCE instance, startup scripts, and the workspace user remain trusted.

## Architectural findings

Pinned GitHub CLI `2.107.0` can exercise authorized GitHub `GET /user` through Varlock from inside the demonstrated confined guest, without receiving the underlying credential and without application-specific Varlock changes. Focused live run `20261213234508-bb4a73` scanned the captured CLI streams on the trusted side and required Varlock's denial prefix for unauthorized `gh` `POST /user`. The same guest kept the V2 negative cases intact. Linux guest `gh` honored the injected proxy and CA environment for that path. The unrestricted workspace user remains the trusted launcher.

## Recommended next steps

V4 preserved confined-guest Cursor Agent consumption on focused live run `20261214030336-e13661`. Historical Cursor Agent run `20261214021708-5c5572` is preserved. The tightened V4 relay and corroboration gate remains in progress and has not been live-reverified. Do not treat this CLI result as a substitute for that agent result. Do not start a later agent from an unrestricted workspace login user. V5 stays planned.
