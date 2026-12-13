---
display_name: V3 Ordinary CLI Fulfillment
description: Minimal Debian 12 GCE workspace for the V3 confined-guest CLI experiment.
---

# V3 ordinary CLI fulfillment workspace

Experiment-owned Coder template for [V3](../../ROADMAP.md#v3--ordinary-cli-fulfillment).

This template provisions a fresh Debian 12 GCE workspace and installs a pinned standalone Varlock binary. It does not install PADE, Runtime Conditions, Docker, GitHub CLI, Codex, Grok, or browser IDEs. Isolation helpers and the guest `gh` image are installed or built later by the trusted launcher after a live inventory. Installing Varlock here is not an isolation or CLI-compatibility claim.

Do not publish this template over `gcp-development`, and do not use workspace `gcp-dev` as the experiment target.

## Prerequisites

- Coder deployment that can provision GCE
- GCP project and workspace service account already used by the dogfood GCE path
- Outbound egress from the workspace to:
  - the Coder access URL
  - Debian package mirrors
  - `github.com` release downloads
  - `api.github.com`

With `enable_public_ip=false`, place the instance on a subnet that already has Cloud NAT or equivalent egress. The current dogfood project has no Cloud NAT; live Experiment 003 therefore sets `enable_public_ip=true`, matching the demonstrated V1 and V2 egress path.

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

The Varlock install script downloads the release archive and `checksums.txt`, confirms the pinned digest is listed, and verifies the archive before installing `/usr/local/bin/varlock`.

The workspace login user is the trusted launcher for Experiment 003. That user currently receives the same passwordless sudo grant used by the established GCE Coder path. The untrusted CLI process runs in a confined guest, not as that login user.

GitHub CLI is installed in the guest image, not on this template. See [experiments/003-cli-fulfillment](../../experiments/003-cli-fulfillment/README.md).
