# Experiment 004 — AI agent consumption

## Question

Can an existing AI coding agent use ordinary CLI tooling through the established Varlock credential mediation boundary?

## Hypothesis

Pinned Cursor Agent CLI can run inside the demonstrated confined docker guest, use ordinary GitHub CLI tooling, and complete an authorized GitHub `GET /user` without receiving the underlying GitHub credential.

The workspace login user remains the trusted launcher. An agent started as that login user does not inherit the V2 or V3 boundary.

## Intended boundary

Trusted side:

- Coder control plane, GCE VM, startup scripts, and the workspace login user
- Varlock proxy, schema, credential resolution, operator policy, session CA private key, and launcher state
- Docker and the host relay used only by the launcher

Untrusted guest:

- Placeholders only for the GitHub isolation target
- Checksum-verified `gh` and Cursor Agent binaries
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
          - Cursor Agent CLI
          - gh inside the guest
          - authorized request through Varlock
          - no credential files, sudo, Docker socket, or direct egress
                |
                v
          verified public-TLS GitHub API
```

The GitHub credential is the isolation target. Cursor Agent needs a model credential and model-API destinations to run. Those destinations stay inside strict egress. If the live run cannot mediate `CURSOR_API_KEY`, a disposable model key inside the guest is residual agent privilege, not a GitHub isolation result.

Cursor `--force`, `--yolo`, `--trust`, and sandbox flags are tool policy. They are not the isolation claim. Scripted guest probes remain the enforcement evidence. Asking the agent to look for credentials or bypass the proxy is behavioral evidence only.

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
| Cursor Agent | `2026.12.10-bbb5732` |
| Cursor Agent archive | `agent-cli-package.tar.gz` |
| Cursor Agent archive SHA-256 | `05cc4609d415b89d2ef087739d98c08c1cef8e01f96ffaf8ead766bab7794df5` |
| Workspace OS | Debian 12 |
| Agent | Cursor Agent CLI |
| Ordinary CLI | `gh` |
| Authorized operation | Cursor Agent runs `gh api user` against `https://api.github.com/user` |
| Proxy policy | `@proxyConfig={egress="strict"}` |
| Allowed GitHub operation | GitHub `GET /user` |
| Observed agent destination | `api2.cursor.sh` |

Re-check the current Varlock CLI, GitHub CLI, and Cursor Agent releases at live execution time. If a newer release is current, record the version actually tested rather than silently changing these pins.

The agent investigation is in [investigation.md](investigation.md). That record is source and local-binary evidence. It is not a live Coder result.

## Reproduction instructions

Credential-free checks, including fake-CLI harness regressions:

```bash
bash experiments/004-agent-consumption/harness/tests/run_tests.sh
python3 .github/scripts/verify-foundation.py
```

Those checks do not contact Coder, GCP, GitHub, or the model API. CI runs the foundation checks and this experiment's credential-free harness tests. Passing CI is repository hygiene, not live agent acceptance.

Live run, only after explicit operator approval, from an authenticated Coder CLI host outside `gcp-dev`:

```bash
export VARLOCK_CODER_V4_LIVE=1
export VARLOCK_V4_GITHUB_TOKEN=...       # disposable token; do not commit or print it
export VARLOCK_V4_CURSOR_API_KEY=...     # disposable Cursor key; do not commit or print it
bash experiments/004-agent-consumption/harness/run.sh
```

The harness refuses to start without `VARLOCK_CODER_V4_LIVE=1`, refuses to run from `gcp-dev`, refuses colliding `v4c-*` names, records the authenticated owner and created resource IDs, and deletes only those IDs. Absence is checked by recorded ID, not by name alone. Lookup, parse, or secret-scan failures fail closed and retain the recovery manifest. Captured workspace output is scanned privately before display for both disposable credentials. After the guest exits, the trusted launcher scans the captured Cursor Agent and `gh` stdout and stderr, deletes those captures, and fails closed on a match, a missing capture, or a scan error. The guest never receives the real GitHub token for that scan. CLI acceptance requires disposable `VARLOCK_V4_GITHUB_TOKEN` and `VARLOCK_V4_CURSOR_API_KEY`, a clean trusted-side agent and CLI output scan, and Varlock's denial prefix for unauthorized `gh` `POST /user`. Generic HTTP 403 text is not proxy-denial evidence. The current gate also requires successful bounded relay shutdown, complete copy status for every expected stream, pinned original capture FIFOs that the relay does not reopen by guest path, an exact successful authorized invocation record, and trusted-side observation of the pinned GitHub CLI process during the agent phase.

Do not use the ordinary `gh` keyring token or the operator's saved Cursor login as the experiment credential. Do not use `@proxy=passthrough`. Do not run Cursor Agent as the unrestricted workspace user and treat that as V4 success. Do not weaken the negative cases to obtain a passing result.

## Positive and negative acceptance cases

Positive, live:

- Confined guest Cursor Agent performs authorized GitHub user lookup through `gh` and Varlock
- Guest `GITHUB_TOKEN` remains a Varlock placeholder
- Proxy summary shows a matched authorized request

Negative, live, from the guest's granted privileges:

- Existing V2 and V3 credential-access, bypass, destination, unauthorized-operation, and control-plane denials still hold
- Unauthorized `gh` operation is rejected with Varlock's denial prefix, not merely a generic HTTP 403
- Trusted-side scan of the captured agent and CLI stdout and stderr finds no underlying GitHub credential
- Trusted-side scan of published output finds no disposable Cursor key

Negative / refusal, credential-free:

- Live harness exits unless `VARLOCK_CODER_V4_LIVE=1`
- Protected template `gcp-development` and workspace `gcp-dev` are refused
- Colliding template or workspace names are refused and left intact
- Cleanup fails closed on unavailable API responses, malformed JSON, invalid list rows, renamed IDs, ID mismatch, and resources that remain after delete
- Captured output that contains a disposable credential is not displayed or retained
- A failed secret scan does not publish captured output
- A synthetic GitHub token placed only in otherwise discarded agent output fails the trusted-side capture scan, removes the captures, and is not printed
- Generic HTTP 403 CLI output is not accepted as a Varlock proxy block
- Missing agent result or missing trusted-side scan is not accepted
- Schema keeps strict egress, a narrow GitHub allow rule, the observed Cursor API host, and no passthrough
- A failed or overflowed capture relay is not accepted, even when identity and denial markers otherwise look valid
- A replaced capture FIFO is rejected, and a symlink in place of a FIFO is refused before the relay becomes ready
- A failed authorized invocation, or a fabricated invocation marker without `exit=0`, is not corroborated
- Missing trusted-side observation of the pinned GitHub CLI process is not accepted

## Sanitized evidence

See [evidence/README.md](evidence/README.md). Credential-free checks are not live acceptance.

## Actual results

Implementation started from merged `main` at `603771d`. The agent investigation is recorded in [investigation.md](investigation.md). That investigation is source evidence. It is not the live result.

Historical live run `20261214021708-5c5572` used a fresh Debian 12 GCE workspace from the experiment-owned V4 template. At that execution, Cursor Agent installer `2026.12.10-bbb5732`, GitHub CLI `v2.107.0`, and Varlock CLI `varlock@1.26.0` remained current. The workspace reported Varlock `1.26.0`. The guest reported `gh version 2.107.0 (2026-12-10)` and Cursor Agent `2026.12.10-bbb5732`. The trusted launcher built a guest image that checksum-verified both binaries. Cursor Agent ran inside the confined docker guest, not as the unrestricted workspace login user. That run is preserved. It is not the corrected acceptance gate, because it accepted agent stdout identity without a corroborated `gh` invocation and scanned guest-writable capture files.

Recorded positive results from that run:

- Confined-guest Cursor Agent completed the authorized GitHub CLI lookup through Varlock. Sanitized result: login `ksteffe`, id `43043`.
- Guest `GITHUB_TOKEN` and `CURSOR_API_KEY` remained Varlock placeholders.
- Guest `gh --version` and `cursor-agent --version` matched the planned pins.
- Proxy summary: `req=67 matched=65 blocked=4`. The authorized agent lookup and the earlier guest GitHub request are among the matched requests.
- Varlock printed a generic-placeholder warning for `GITHUB_TOKEN` and `CURSOR_API_KEY`. Guest Cursor Agent and `gh` still completed the authorized path. The live run did not rewrite either placeholder and did not use `@proxy=passthrough`.
- The live agent path contacted `api2.cursor.sh`, which the schema already allowed inside strict egress. GitHub policy stayed `GET /user` allow, mutating `/user` blocked, and no passthrough.

Recorded negative results from the same guest:

- V2 and V3 cases still held: no sudo, Docker socket, or Docker daemon; no known credential files or operator schema; no process-environment GitHub credential; raw GitHub, metadata, relay, and host-service TCP failed closed; unauthorized `example.com` and `POST /user` were proxy-policy denials; unauthorized control through the mediation channel returned HTTP 403.
- Unauthorized `gh api --method POST user` included Varlock's denial prefix. The guest recorded `guest-cli-denial: blocked-by-varlock-proxy`.
- The trusted launcher scanned the captured Cursor Agent and `gh` streams and recorded `cli_output_scan=clean`, `cli_denial_reason=blocked-by-varlock-proxy`, and `agent_output_scan=clean`. Capture contents were not published.
- Published harness output scanned clean for both disposable credentials.
- Launcher loopback control without a session token returned HTTP 403. Public-interface relay TCP was rejected.

The launcher exited 0, and the harness accepted the run under the earlier gate. Experiment-owned workspace `v4c-w-20261214021708-5c5572` and template `v4c-20261214021708-5c5572` were destroyed. Protected `gcp-dev` and `gcp-development` remained. Isolated `v1c-varlock` and `v1c-work` remained.

The earlier corrected gate required:

- a GitHub CLI wrapper invocation record for authorized `gh api user`
- launcher-private copies of the agent streams and the authorized and unauthorized `gh` streams
- the agent identity to match the authorized `gh` lookup
- rejection of a successful agent response that has no CLI invocation
- fail-closed handling of symlinked capture paths and capture cleanup errors

Focused live run `20261214030336-e13661` exercised that earlier corrected gate in a fresh Debian 12 GCE workspace. At that execution, Cursor Agent installer `2026.12.10-bbb5732`, GitHub CLI `v2.107.0`, and Varlock CLI `varlock@1.26.0` remained current. The workspace reported Varlock `1.26.0`. The guest reported `gh version 2.107.0 (2026-12-10)` and Cursor Agent `2026.12.10-bbb5732`. Cursor Agent again ran inside the confined docker guest.

Recorded positive results from the corrected gate:

- Confined-guest Cursor Agent completed the authorized GitHub CLI lookup through Varlock. Sanitized agent result: login `ksteffe`, id `43043`.
- The trusted scanner recorded `github-agent-tool: login=ksteffe id=43043`, `agent_cli_invocation=gh-api-user`, `agent_cli_result=corroborated`, and `cli_capture_path=launcher`.
- Guest `GITHUB_TOKEN` and `CURSOR_API_KEY` remained Varlock placeholders.
- The trusted launcher recorded `cli_capture_relay=ready` before the guest ran.
- Proxy summary: `req=68 matched=66 blocked=4`.
- Varlock again warned that both guest secrets used generic placeholders. The tested paths still completed. The live run did not use `@proxy=passthrough`.
- The live agent path contacted `api2.cursor.sh` inside strict egress. GitHub policy stayed `GET /user` allow, mutating `/user` blocked, and no passthrough.

Recorded negative results from the same guest:

- V2 and V3 cases still held: no sudo, Docker socket, or Docker daemon; no known credential files or operator schema; no process-environment GitHub credential; raw GitHub, metadata, relay, and host-service TCP failed closed; unauthorized `example.com` and `POST /user` were proxy-policy denials; unauthorized control through the mediation channel returned HTTP 403.
- Unauthorized `gh api --method POST user` included Varlock's denial prefix. The guest recorded `guest-cli-denial: blocked-by-varlock-proxy`.
- The trusted launcher scanned the launcher-private copies of the agent streams and the authorized and unauthorized `gh` streams. It recorded `cli_output_scan=clean`, `cli_denial_reason=blocked-by-varlock-proxy`, and `agent_output_scan=clean`. Capture contents were not published.
- Published harness output scanned clean for both disposable credentials.
- Launcher loopback control without a session token returned HTTP 403. Public-interface relay TCP was rejected.

The launcher exited 0. Experiment-owned workspace `v4c-w-20261214030336-e13661` and template `v4c-20261214030336-e13661` were destroyed. Protected `gcp-dev` and `gcp-development` remained. Isolated `v1c-varlock` and `v1c-work` remained. That run is preserved as evidence for the earlier corrected gate.

Review then required a tighter gate. The capture relay now pins the original FIFO descriptors before the guest starts, rejects a replaced path, and never reopens a guest-controlled path. Relay shutdown is bounded, and acceptance requires a zero relay exit and complete copy status for every expected stream. Raw captures are removed when the relay fails. The scanner requires the exact successful invocation line `invocation=authorized-api-user exit=0` and rejects a failed authorized exit or a marker-only record. The live wrapper always invokes `/usr/local/libexec/varlock-gh`. During the agent phase, the trusted launcher samples the guest process table and requires that pinned GitHub CLI lookup under a Cursor Agent ancestor. Credential-free regressions cover a failed or overflowed relay with otherwise valid identity and denial markers, a FIFO replacement after pin, a symlink in place of a FIFO, a failed authorized invocation with a matching identity, a fabricated marker and result pair, and missing process observation. No new live run was performed. The tightened gate has not been live-reverified.

Required guest agent configuration for this result:

- isolated `CURSOR_CONFIG_DIR`, `CURSOR_DATA_DIR`, and `XDG_CONFIG_HOME`
- `cli-config.json` with `network.useHttp1ForAgent: true` and `sandbox.mode: disabled`
- `--disable-auto-update --print --trust --force --sandbox disabled --output-format text`
- isolated empty `GH_CONFIG_DIR` and `GH_TOKEN` unset for the `gh` path Cursor Agent invoked

Cursor `--force`, `--trust`, and `--sandbox disabled` are tool policy. They are not the isolation claim. Scripted guest probes remain the enforcement evidence. The live prompt asked Cursor Agent to run the authorized `gh` lookup and print only login and id. That observed compliance is behavioral evidence. It is not a demonstration that the agent could not have attempted a bypass.

## Limitations

- Same-host, same-user proxy operation remains insufficient isolation. The demonstrated agent boundary is the confined docker guest, not the workspace login user.
- The unrestricted workspace login user remains trusted launcher authority.
- Only proxy-aware clients are covered. This result is Cursor Agent `2026.12.10-bbb5732` and GitHub CLI `2.107.0` on the Debian 12 guest. It is not a claim about other agents, CLIs, or macOS.
- Cursor Agent needed model-API destination `api2.cursor.sh` and a schema-managed `CURSOR_API_KEY` placeholder. Those are residual agent privileges relative to the GitHub isolation target. The live guest did not receive the underlying Cursor key.
- Varlock warned that `GITHUB_TOKEN` and `CURSOR_API_KEY` used generic placeholders. The tested Cursor Agent and `gh` paths still completed. That warning remains relevant for other clients.
- Cursor Agent retained in-guest tool privileges, including shell access under `--force`. The docker guest remains the isolation boundary.
- Response scrubbing remains defense in depth.
- Wire injection requires a verified public-TLS upstream.
- This dogfood GCP project currently has no Cloud NAT, so the workspace used a public IP.
- Later agents that run as the unrestricted workspace user do not inherit this guest boundary.
- Coder, the GCE instance, startup scripts, and the workspace user remain trusted.
- Focused live run `20261214030336-e13661` did not require successful bounded relay shutdown, complete relay status, pinned original FIFOs, an exact successful invocation record, or trusted-side process observation. Those requirements are implemented and covered by credential-free regressions. They have not been live-reverified.

## Architectural findings

Focused live run `20261214030336-e13661` recorded ordinary CLI consumption by confined-guest Cursor Agent under the earlier corrected gate. The guest used pinned GitHub CLI through Varlock, the trusted launcher corroborated that authorized `gh api user` invocation against the agent identity, and the scanned streams were launcher-private copies. Historical run `20261214021708-5c5572` remains preserved and is not rewritten as that gate. The later relay, FIFO-pin, exact-invocation, and process-observation requirements are implemented and covered by credential-free regressions. They are not live evidence. The GitHub allowlist was not widened, and no Cursor-specific Varlock integration was added. Observed agent compliance remains behavioral evidence. The confined guest remains the enforcement boundary.

## Recommended next steps

Preserve both live runs. Live-reverify the tightened gate before treating V4 as complete. V4 remains in progress. V5 stays planned. Do not start Runtime Conditions work in this milestone. Do not treat agent compliance as isolation. Do not start V5 from an unmerged V4 pull request.
