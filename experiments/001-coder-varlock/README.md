# Experiment 001 — Coder Varlock proxy compatibility

## Question

Can the currently released Varlock credential proxy operate successfully within infrastructure provisioned by Coder?

## Hypothesis

A fresh Debian 12 GCE Coder workspace can install a pinned standalone Varlock binary and run `varlock proxy run` with a controlled `curl` workload against the public-TLS GitHub API.

A successful same-workspace proxy run is compatibility evidence. It is not an isolation claim.

## Environment

Planned live environment:

- Isolated experiment-owned Coder template and workspace
- Debian 12 GCE, x86_64
- Dogfood GCP project `after-certainty` and workspace service account `pade-coder-workspace@after-certainty.iam.gserviceaccount.com`
- Ephemeral public IP, because this project currently has no Cloud NAT and `gcp-dev` uses the same egress path
- Operator Coder CLI host outside protected workspace `gcp-dev`
- No PADE, Runtime Conditions, Docker, or agent runtime

The recorded Experiment 001 runs used that environment. A later template revision added pinned Codex and Grok CLIs for operator workspace use. That later tooling is not part of the recorded V1 proxy-compatibility result and is not an isolation or agent-consumption claim.

## Dependencies and version pins

| Component | Planned pin |
| --- | --- |
| Varlock standalone linux-x64 | `1.26.0` |
| Archive | `varlock-linux-x64.tar.gz` |
| Archive SHA-256 | `8800bc47a14b7e4372295ff079b943ee73c5ff95da48be1b08afdcb9b6ceba03` |
| Workspace OS | Debian 12 |
| Controlled client | `curl` |
| Upstream | `https://api.github.com/user` |

Re-check the current Varlock CLI release at live execution time. If a newer CLI release is current, record the version actually tested rather than silently changing this pin.

## Reproduction instructions

Credential-free checks, including fake-CLI harness regressions:

```bash
bash experiments/001-coder-varlock/harness/tests/run_tests.sh
python3 .github/scripts/verify-foundation.py
```

Those checks do not contact Coder, GCP, or GitHub. CI runs both.

Live run, only after explicit operator approval, from an authenticated Coder CLI host outside `gcp-dev`:

```bash
export VARLOCK_CODER_V1_LIVE=1
export VARLOCK_V1_GITHUB_TOKEN=...   # disposable token; do not commit or print it
bash experiments/001-coder-varlock/harness/run.sh
```

The harness refuses to start without `VARLOCK_CODER_V1_LIVE=1`, refuses to run from `gcp-dev`, refuses colliding `v1c-*` names, records the authenticated owner and created resource IDs, and deletes only those IDs. Absence is checked by recorded ID, not by name alone. Lookup, parse, or secret-scan failures fail closed and retain the recovery manifest. Captured workspace output is scanned privately before display. The GitHub proxy exercise additionally requires a disposable `VARLOCK_V1_GITHUB_TOKEN`. Template provision, Varlock install, and stop/start can still be recorded without that token, but V1 acceptance remains incomplete until the controlled workload succeeds.

## Positive and negative acceptance cases

Positive, live:

- Fresh isolated workspace provisions the pinned Varlock binary — demonstrated on 2026-12-12
- `varlock proxy run` exercises `curl` against `https://api.github.com/user` — demonstrated on 2026-12-12
- Child process sees a Varlock placeholder rather than the disposable token — demonstrated; the workload refuses a non-placeholder `GITHUB_TOKEN`
- Workspace stop/start and owned-resource cleanup succeeded on 2026-12-12

Negative / refusal, credential-free:

- Live harness exits unless `VARLOCK_CODER_V1_LIVE=1`
- Protected template `gcp-development` and workspace `gcp-dev` are refused
- Colliding template or workspace names are refused and left intact
- Cleanup fails closed on unavailable API responses, malformed JSON, invalid list rows, renamed IDs, ID mismatch, and resources that remain after delete
- Captured output that contains the disposable token is not displayed or retained
- A failed secret scan does not publish captured output
- Evidence is rejected if the disposable token appears in the captured log

## Sanitized evidence

See [evidence/README.md](evidence/README.md), [evidence/RUN-20261213001440-fc58a8.md](evidence/RUN-20261213001440-fc58a8.md), [evidence/RUN-20261213002546-b93c0a.md](evidence/RUN-20261213002546-b93c0a.md), and [evidence/RUN-20261213004229-af1a42.md](evidence/RUN-20261213004229-af1a42.md).

## Actual results

2026-12-12 live run `20261213001440-fc58a8`, from operator host `kevins-mbp.lan` against local Coder `2.39.4`:

- Isolated template `v1c-20261213001440-fc58a8` and workspace `v1c-w-20261213001440-fc58a8` were created.
- Workspace reported Debian GNU/Linux 12, `x86_64`, and Varlock `1.26.0` at `/home/ksteffe/.local/bin/varlock`.
- Stop/start succeeded. Varlock `1.26.0` remained available after restart.
- Workspace delete destroyed the GCE instance and disk.
- First cleanup pass failed to delete the owned template because `coder templates list --output json` wraps each item in `Template`. The owned template was then deleted by name after confirming `v1c-*` ownership. A later cleanup retry reported both owned resources absent and left `gcp-dev` / `gcp-development` intact.
- Proxy exercise was not run. No disposable `VARLOCK_V1_GITHUB_TOKEN` was present in the operator environment.
- `gcp-dev` and `gcp-development` were not modified.

This is template and lifecycle evidence. It is not a proxy-compatibility result and not an isolation claim.

2026-12-12 live run `20261213002546-b93c0a`:

- Isolated template and workspace were created. The workspace again reported Debian 12, `x86_64`, and Varlock `1.26.0`.
- `varlock proxy rules` reported `api.github.com` injecting `GITHUB_TOKEN` as a placeholder.
- The harness log did not contain `github-user: HTTP 200`. Stop/start was not reached.
- Cleanup deleted workspace `v1c-w-20261213002546-b93c0a` and template `v1c-20261213002546-b93c0a`. `gcp-dev` and `gcp-development` remained.
- After cleanup, the same disposable token received GitHub HTTP 401 `Bad credentials` from the operator host. A local Varlock `1.26.0` reproduction matched `api.github.com` and then failed the workload with HTTP 401.
- This run does not demonstrate proxy compatibility. It records a failed credential check.

2026-12-12 live run `20261213004229-af1a42`:

- Isolated template `v1c-20261213004229-af1a42` and workspace `v1c-w-20261213004229-af1a42` were created.
- Workspace reported Debian GNU/Linux 12, `x86_64`, and Varlock `1.26.0`.
- `varlock proxy rules` reported `api.github.com` injecting `GITHUB_TOKEN` as a placeholder.
- `varlock proxy run` executed the controlled `curl` workload. The child saw a placeholder. GitHub returned HTTP 200 for login `ksteffe`. Proxy summary: `req=1 matched=1 blocked=0`.
- Stop/start succeeded. Varlock `1.26.0` remained available after restart.
- Cleanup deleted the owned workspace and template. `gcp-dev` and `gcp-development` remained. The only remaining GCE instance was `coder-ksteffe-gcp-dev-root`.
- This run demonstrates V1 proxy compatibility in a fresh Coder workspace. It is not an isolation claim.



## Limitations

- V1 does not test agent isolation, ordinary CLI compatibility beyond `curl`, or Runtime Conditions.
- Same-host, same-user proxy operation is not a sandbox.
- Default proxy egress is permissive.
- Wire injection requires a verified public-TLS upstream.
- This dogfood GCP project currently has no Cloud NAT, so live V1 workspaces use an ephemeral public IP for egress.
- The earlier scaffolding session was on `gcp-dev` and was not a valid live-run host.

## Architectural findings

- A fresh Coder workspace on this dogfood GCE path can install the pinned Varlock `1.26.0` standalone binary.
- This project currently has no Cloud NAT. Live V1 egress used an ephemeral public IP, the same path already used by `gcp-dev`.
- Coder `2.39.4` SSH reports startup scripts as non-blocking. In this run Varlock was already installed by the first post-create SSH, but later runs should still treat install completion as an observed fact rather than an assumption.
- Same-workspace Varlock install is not a sandbox. A successful same-workspace proxy run is compatibility evidence only.
- `curl` accepted Varlock's generic `vlk_placeholder_` value. That does not establish ordinary CLI compatibility.
- Default proxy egress remained permissive.

## Recommended next steps

V1 live acceptance is recorded. Leave this pull request open for human review. Do not start V2 until that review accepts the V1 substrate. V2 must still treat same-host, same-user proxy operation as an unproven isolation boundary.
