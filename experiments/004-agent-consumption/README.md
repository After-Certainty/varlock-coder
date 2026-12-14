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

The harness refuses to start without `VARLOCK_CODER_V4_LIVE=1`, refuses to run from `gcp-dev`, refuses colliding `v4c-*` names, records the authenticated owner and created resource IDs, and deletes only those IDs. Absence is checked by recorded ID, not by name alone. Lookup, parse, or secret-scan failures fail closed and retain the recovery manifest. Captured workspace output is scanned privately before display for both disposable credentials. After the guest exits, the trusted launcher scans the captured Cursor Agent and `gh` stdout and stderr, deletes those captures, and fails closed on a match, a missing capture, or a scan error. The guest never receives the real GitHub token for that scan. CLI acceptance requires disposable `VARLOCK_V4_GITHUB_TOKEN` and `VARLOCK_V4_CURSOR_API_KEY`, a clean trusted-side agent and CLI output scan, and Varlock's denial prefix for unauthorized `gh` `POST /user`. Generic HTTP 403 text is not proxy-denial evidence.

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

## Sanitized evidence

See [evidence/README.md](evidence/README.md). Credential-free checks are not live acceptance.

## Actual results

Implementation started from merged `main` at `603771d`. The agent investigation is recorded in [investigation.md](investigation.md). That investigation is source evidence. It is not the live result.

Live Coder, GCP, GitHub, and Cursor Agent use waits for explicit operator approval. No live Experiment 004 run has been recorded yet. Credential-free checks do not demonstrate agent consumption.

## Limitations

- Same-host, same-user proxy operation remains insufficient isolation. The intended agent boundary is the confined docker guest, not the workspace login user.
- The unrestricted workspace login user remains trusted launcher authority.
- Only proxy-aware clients are covered.
- Cursor Agent needs a model credential and model-API destinations. Those are not the GitHub isolation target.
- Response scrubbing remains defense in depth.
- Wire injection requires a verified public-TLS upstream.
- This dogfood GCP project currently has no Cloud NAT, so a live workspace would use a public IP.
- Coder, the GCE instance, startup scripts, and the workspace user remain trusted.

## Architectural findings

No live architectural finding is recorded yet. The investigation shows that the pinned Cursor Agent binary can be checksum-verified, run non-interactively, and, in a local dummy-key probe, honor `HTTPS_PROXY` toward `api2.cursor.sh`. That probe is not a live Coder result.

## Recommended next steps

Do not mark V4 complete unless a live run shows Cursor Agent completing the authorized `gh` task inside the guest, the GitHub credential remaining unavailable to that guest, and the negative probes still holding. If the model key or extra model-API destinations had to remain, record that as residual privilege. V5 stays planned. Do not start Runtime Conditions work in this milestone.
