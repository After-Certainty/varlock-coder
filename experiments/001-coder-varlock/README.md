# Experiment 001 — Coder Varlock proxy compatibility

## Question

Can the currently released Varlock credential proxy operate successfully within infrastructure provisioned by Coder?

## Hypothesis

A fresh Debian 12 GCE Coder workspace can install a pinned standalone Varlock binary and run `varlock proxy run` with a controlled `curl` workload against the public-TLS GitHub API.

A successful same-workspace proxy run is compatibility evidence. It is not an isolation claim.

## Environment

Planned live environment, not yet executed:

- Isolated experiment-owned Coder template and workspace
- Debian 12 GCE, x86_64
- Dogfood GCP project, workspace service account, and existing subnet egress
- Operator Coder CLI host outside protected workspace `gcp-dev`
- No PADE, Runtime Conditions, Docker, or agent runtime

This repository currently contains scaffolding only. Live create/stop/destroy has not been run from this pull request.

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

Repository scaffolding can be checked without credentials:

```bash
bash experiments/001-coder-varlock/harness/tests/run_tests.sh
python3 .github/scripts/verify-foundation.py
```

Live run, only after explicit operator approval, from an authenticated Coder CLI host outside `gcp-dev`:

```bash
export VARLOCK_CODER_V1_LIVE=1
export VARLOCK_V1_GITHUB_TOKEN=...   # disposable token; do not commit or print it
bash experiments/001-coder-varlock/harness/run.sh
```

The harness refuses to start without `VARLOCK_CODER_V1_LIVE=1`, refuses to run from `gcp-dev`, creates unique `v1c-*` template and workspace names, and destroys only those owned resources.

## Positive and negative acceptance cases

Positive, live, not yet executed:

- Fresh isolated workspace provisions the pinned Varlock binary
- `varlock proxy run` exercises `curl` against `https://api.github.com/user`
- Child process sees a Varlock placeholder rather than the disposable token
- Workspace stop/start and owned-resource cleanup succeed

Negative / refusal, credential-free:

- Live harness exits unless `VARLOCK_CODER_V1_LIVE=1`
- Protected template `gcp-development` and workspace `gcp-dev` are refused
- Evidence is rejected if the disposable token appears in the captured log

## Sanitized evidence

See [evidence/README.md](evidence/README.md). No live evidence file is present yet.

## Actual results

Not run. This pull request adds scaffolding only.

## Limitations

- V1 does not test agent isolation, ordinary CLI compatibility beyond `curl`, or Runtime Conditions.
- Same-host, same-user proxy operation is not a sandbox.
- Default proxy egress is permissive.
- Wire injection requires a verified public-TLS upstream.
- The current development session is on `gcp-dev` and is not a valid live-run host.

## Architectural findings

None yet. Compatibility has not been demonstrated in this repository.

## Recommended next steps

After scaffolding review, run the live harness from an operator Coder CLI host, record sanitized evidence, and update this record with actual results. Do not start V2 from an unproven substrate.
