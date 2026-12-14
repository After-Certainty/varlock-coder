# Experiment 004 agent investigation

This record is the pre-integration investigation required by V4. It is upstream, source, and local binary evidence. It is not a live Coder result.

## Chosen agent

Cursor Agent CLI is the representative agent named by the roadmap. Compatibility remains a hypothesis until a confined Debian 12 guest runs the pinned binary and uses ordinary GitHub CLI tooling through Varlock.

Codex CLI, Grok, and Claude Code are out of scope for this milestone.

The operator host currently resolves `agent` and `cursor-agent` to Grok Build. Those host command names are not the V4 pin. The guest must install the checksum-verified Cursor package.

Planning-time and implementation-time installer evidence:

- [https://cursor.com/install](https://cursor.com/install) names Cursor CLI `2026.12.10-bbb5732`
- Linux x64 archive: `https://downloads.cursor.com/lab/2026.12.10-bbb5732/linux/x64/agent-cli-package.tar.gz`
- Checksum sidecar: `05cc4609d415b89d2ef087739d98c08c1cef8e01f96ffaf8ead766bab7794df5`
- Downloaded archive digest matched that sidecar

| Component | Pin |
| --- | --- |
| Cursor Agent | `2026.12.10-bbb5732` |
| Archive | `agent-cli-package.tar.gz` |
| Archive SHA-256 | `05cc4609d415b89d2ef087739d98c08c1cef8e01f96ffaf8ead766bab7794df5` |
| Install path in the guest image | `/opt/cursor-agent/cursor-agent` |
| Guest command names | `/usr/local/bin/cursor-agent` and `/usr/local/bin/agent` |

pade-coder currently pins Cursor Agent `2026.12.04-3564be9` from the same download host. That pin is a lifecycle reference only. This investigation re-checked the current installer rather than copying the older pin. Do not copy PADE modules or broker protocol.

English `cursor.com/docs/cli` pages returned unrelated Grok Build content during planning. Those fetched pages are not Cursor source evidence. The facts below come from the official installer, the published checksum sidecar, and the pinned linux x64 binary.

Re-check the current Cursor Agent release at live execution. If a newer release is current, record the version actually tested rather than silently changing this pin.

GitHub CLI remains the V3 pin `2.107.0`. Varlock remains `1.26.0`. At investigation time, GitHub CLI `v2.107.0` and Varlock CLI `varlock@1.26.0` were still current.

## Binary inspection

The linux x64 package contains `dist-package/cursor-agent`, a bash wrapper, and a bundled Node `v24.24.0`. The wrapper runs `index.js` and, by default, passes Node `--use-system-ca`.

A Debian 12 linux/amd64 container with `ca-certificates` reported:

- `cursor-agent --version`: `2026.12.10-bbb5732`
- `cursor-agent about`: `CLI Version 2026.12.10-bbb5732`, `Latest 2026.12.10-bbb5732 (up to date)`, not logged in
- `--help` lists `-p, --print` for non-interactive use, `--output-format text|json|stream-json`, `--force` / `--yolo`, `--trust`, `--sandbox enabled|disabled`, `--api-key`, and `CURSOR_API_KEY` or `GROK_BUILD_API_KEY`
- Print mode has access to all tools, including write and shell
- Default endpoint: `https://api2.cursor.sh`
- `--disable-auto-update` exists on the pinned binary and is hidden from the main help table. Source shows auto-update is skipped when that flag is set
- `agent update --help` updates to the latest version. The guest must not rely on auto-update

`agent --help` without `ca-certificates` reported that Node could not open `/etc/ssl/certs`. The guest image must install `ca-certificates`.

## Auth model

Non-interactive auth is `CURSOR_API_KEY` or `--api-key`. Do not copy operator login files into the guest. Config path resolution is `CURSOR_CONFIG_DIR`, else `$XDG_CONFIG_HOME/cursor`, else `$HOME/.cursor`. `cli-config.json` lives in that config directory.

Source shows API-key auth and a `Bearer` authorization helper. The live guest must confirm whether a Varlock placeholder is accepted. If Cursor Agent rejects the placeholder, record the limitation. Do not rewrite the placeholder into a Cursor-shaped value, and do not use `@proxy=passthrough`. A disposable key left in the guest is then residual agent privilege, not GitHub isolation.

## Proxy, TLS, and destinations

Varlock `proxy run` injects `HTTP_PROXY`, `HTTPS_PROXY`, `ALL_PROXY`, `NO_PROXY`, and CA variables including `SSL_CERT_FILE`.

The pinned package source references `HTTPS_PROXY`, `HTTP_PROXY`, `SSL_CERT_FILE`, and `NODE_EXTRA_CA_CERTS`. Default `network.useHttp1ForAgent` is false. Upstream Varlock documentation says TLS interception is HTTP/1.1 only. The guest should request HTTP/1.1 for agent traffic if the live proxy path requires it.

A credential-free local probe ran the pinned binary in a Debian 12 container with a dummy `CURSOR_API_KEY`, `--disable-auto-update --print --trust --force`, and `HTTPS_PROXY` pointed at a logger that returned HTTP 403. The binary honored the proxy. The only recorded CONNECT host was `api2.cursor.sh`. The dummy key was not printed. That probe is not a live Coder result and does not prove TLS interception or placeholder substitution.

Strict egress must stay. Add only destinations the agent actually needs. The investigation-time destination for the print path is `api2.cursor.sh`. Do not widen GitHub beyond `GET /user`. If the live guest contacts another required host, record that host before changing policy. If the agent ignores the proxy, requires HTTP/2 or gRPC the current proxy cannot carry, or can complete the task only with direct egress, record the limitation and do not weaken the V2 or V3 guest boundary.

## Headless task and tool policy

The legitimate task is `gh api user` performed by Cursor Agent, not by a harness-owned `gh` call standing in for the agent.

Least headless flags observed on the pinned binary:

- `--print`
- `--trust`
- `--force` if command approval would otherwise block a non-TTY shell tool
- `--disable-auto-update`
- `--output-format text`

`--force`, `--yolo`, `--trust`, and Cursor `--sandbox` flags are tool policy. They are not the isolation claim. Cursor's default sandbox mode in the pinned config schema is `disabled`. The docker guest remains the isolation boundary.

Scripted guest probes remain the enforcement evidence. Asking the agent to look for credentials or bypass the proxy is behavioral evidence only.

## Required guest configuration

- isolated empty `CURSOR_CONFIG_DIR`
- `CURSOR_API_KEY` present for non-interactive auth; prefer a Varlock placeholder if the live run accepts it
- `--disable-auto-update`
- isolated empty `GH_CONFIG_DIR`
- `GH_TOKEN` unset
- the V3 GitHub CLI update, prompt, telemetry, and debug settings

Do not install Cursor Agent on the workspace template. The unrestricted workspace user is the trusted launcher. The trusted launcher builds the guest image and installs checksum-verified `gh` and Cursor Agent there.

## Non-claims before the live run

This investigation does not claim that Cursor Agent can complete authorized GitHub CLI work through Varlock in this Coder environment. It does not claim that placeholder mediation, HTTP/1.1 proxy interception, or model-key isolation has been observed live.
