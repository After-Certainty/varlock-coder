---
display_name: V1 Coder Varlock
description: Minimal Debian 12 GCE workspace for the V1 Varlock proxy compatibility experiment.
---

# V1 Coder Varlock workspace

Experiment-owned Coder template for [V1](../../ROADMAP.md#v1--varlock-operation-in-a-coder-environment).

This template provisions a fresh Debian 12 GCE workspace and installs a pinned standalone Varlock binary. It also installs pinned Codex and Grok CLIs so an operator can work in the workspace. It does not install PADE, Runtime Conditions, Docker, or browser IDEs. Installing those CLIs is not an agent-isolation claim and does not start a later milestone.

Do not publish this template over `gcp-development`, and do not use workspace `gcp-dev` as the experiment target.

## Prerequisites

- Coder deployment that can provision GCE
- GCP project and workspace service account already used by the dogfood GCE path
- Outbound egress from the workspace to:
  - the Coder access URL
  - Debian package mirrors
  - `github.com` release downloads
  - `api.github.com`
  - `x.ai` Grok CLI downloads

With `enable_public_ip=false`, place the instance on a subnet that already has Cloud NAT or equivalent egress. The current dogfood project has no Cloud NAT; live Experiment 001 therefore sets `enable_public_ip=true`, matching the demonstrated `gcp-dev` egress path.

## Template variables

| Variable | Required | Default | Notes |
| --- | --- | --- | --- |
| `project_id` | yes | — | GCP project |
| `workspace_service_account` | yes | — | GCE service-account email |
| `enable_public_ip` | no | `false` | Ephemeral public IP |

## Workspace parameters

| Parameter | Default | Notes |
| --- | --- | --- |
| Region | `us-central1-a` | Via `coder/gcp-region` |
| `machine_type` | `e2-medium` | Mutable |
| `boot_disk_size` | `20` GiB | Mutable; monotonic increase only |

## Installed tooling

| Tool | Pin |
| --- | --- |
| Debian 12 | `debian-cloud/debian-12` |
| curl, ca-certificates, tar, gzip, python3, zstd | Debian packages |
| Varlock standalone linux-x64 | `1.26.0`, archive `varlock-linux-x64.tar.gz`, SHA-256 `8800bc47a14b7e4372295ff079b943ee73c5ff95da48be1b08afdcb9b6ceba03` |
| Codex CLI | `0.174.0`, archive `codex-package-x86_64-unknown-linux-musl.tar.gz`, SHA-256 `c354d08714521549f1b7f68de00c1eceab1672ef621f421e803ba056a7a51013` |
| Grok CLI | `1.0.112`, archive `grok-1.0.112-linux-x86_64.zst`, archive SHA-256 `ede13c7b31361b31a1151747810c4df2d3e577d55de46464863ca03c4f8df521`, binary SHA-256 `ceafd11e39f97a608b7ff467bc7830a4f2102ae5ca2465445f032c12e2233145` |

The Varlock install script downloads the release archive and `checksums.txt`, confirms the pinned digest is listed, and verifies the archive before installing `/usr/local/bin/varlock`.

Codex and Grok install after the agent starts, as the workspace user, into `~/.local/bin`. Codex uses the same `gce-workspace` permission profile as the current pade-coder GCE template: workspace writes under `~/src`, network left enabled unless a managed restriction disables it, and existing or managed permission settings left unchanged. The installer does not create Codex or Grok login files. Authenticate those CLIs in the workspace after login.

Live workspace creation is operator-approved Experiment 001 work. Sanitized live evidence is recorded in [experiments/001-coder-varlock](../../experiments/001-coder-varlock/README.md).
