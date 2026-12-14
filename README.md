# varlock-coder

Independent, open-source experiment investigating whether [Varlock](https://varlock.dev/) credential mediation can fulfill the needs of AI agents that run inside [Coder](https://github.com/coder/coder)-provisioned development environments.

This repository records V1 Varlock proxy compatibility in a Coder workspace, a V2 confined-guest credential boundary, V3 ordinary GitHub CLI fulfillment inside that guest, and V4 confined-guest Cursor Agent consumption of that CLI path. Runtime Conditions interoperability is not demonstrated.

## Motivation

AI coding agents in remote development environments often need to call authenticated APIs. Giving those agents the underlying credential puts durable authority inside an untrusted, prompt-injectable process.

Varlock’s credential proxy is designed to give an untrusted process placeholders and apply the real credential at the network boundary. Coder owns provisioning and lifecycle of the development environment. The open question is whether those two systems can be composed so that an agent can exercise authorized operations without obtaining the underlying credential, and whether later work can optionally drive that fulfillment from portable [Runtime Conditions](https://runtimeconditions.github.io/) demand.

The longer-term objective is reproducible implementation evidence that can inform collaboration among the Runtime Conditions, Varlock, and Coder communities. This project does not presuppose changes to those communities’ architectures.

## Status

**Experimental. V0, V1, V2, and V3 are merged. V4 AI agent consumption is in progress.**

This repository has documentation, architectural principles, contribution conventions, experimental methodology, and minimal CI. V1 installed pinned Varlock `1.26.0` in a fresh Debian 12 GCE Coder workspace and exercised the credential proxy with a controlled `curl` request to the GitHub API. That result is compatibility evidence. V2 then ran a confined docker guest in a fresh workspace of the same class. Focused live run `20261213212247-2d4605` used a placeholder, completed authorized GitHub `GET /user` through Varlock, failed credential-access, bypass, destination, and unauthorized-operation probes, and denied an unauthorized control request with HTTP 403. Historical run `20261213052411-2fa6e7` is preserved. V3 ran pinned GitHub CLI `2.107.0` inside that confined guest. Focused live run `20261213234508-bb4a73` completed authorized `gh api user` through Varlock, scanned the captured CLI streams on the trusted side, kept the V2 negative cases intact, and recorded Varlock's denial of unauthorized `gh` `POST /user`. Historical run `20261213224922-42db9a` is preserved. V4 ran pinned Cursor Agent `2026.12.10-bbb5732` inside that confined guest. Focused live run `20261214030336-e13661` completed authorized `gh api user` through Varlock, corroborated that GitHub CLI invocation on the trusted side, scanned launcher-private copies of the agent and CLI streams, and kept the V2 and V3 negative cases intact. Historical run `20261214021708-5c5572` is preserved. Review then required a tighter gate: successful bounded relay shutdown, complete status for every expected stream, pinned original capture FIFOs, an exact successful invocation record, and trusted-side observation of the pinned GitHub CLI process during the agent phase. Credential-free regressions cover that gate. The operator declined another live run, so the tightened gate has not been live-reverified. Runtime Conditions interoperability has not been demonstrated here.

See [ROADMAP.md](ROADMAP.md) for the sequential milestones and [experiments/README.md](experiments/README.md) for the experiment index.

## Relationship to related projects

| Project | Relationship |
| --- | --- |
| [Varlock](https://varlock.dev/) | Owns credential resolution, placeholder isolation, and proxy mediation. This repo investigates using released Varlock tooling. It does not reimplement Varlock. |
| [Coder](https://github.com/coder/coder) | Owns development-environment provisioning and lifecycle. This repo investigates isolated Coder workspaces. It does not replace Coder. |
| [Coder Registry](https://github.com/coder/registry) | Possible later distribution path for reusable Coder modules, only after experiments show a recurring need. |
| [Runtime Conditions](https://github.com/runtimeconditions/spec) | Describes portable workload demand. Integration is optional. This repo will not invent a new Runtime Conditions extension as part of the initial sequence. |
| [rc-demos Varlock credential fulfillment](https://github.com/runtimeconditions/rc-demos/tree/main/varlock-credential-fulfillment) | External evidence that a validated Runtime Conditions Profile and an isolated Docker guest can exercise Varlock-mediated API access. That evidence is not a Coder result and is not this repository’s experiment. |
| [PADE](https://github.com/After-Certainty/pade), [pade-coder](https://github.com/After-Certainty/pade-coder), [rc-pade](https://github.com/After-Certainty/rc-pade) | Reference experiments for repository discipline, Coder workspace patterns, and later identity lessons. They are not runtime dependencies. This project does not copy PADE protocol, capability, or broker assumptions. |

Varlock also provides schema validation, local encryption, secret-provider plugins, leak scanning, and `varlock run`. Those features can inject resolved values into a trusted process. That is configuration delivery. It is not the credential-mediation path this project investigates. The relevant Varlock surface is `varlock proxy`.

## Architectural responsibilities

1. Coder owns development environment provisioning and lifecycle.
2. Varlock owns credential mediation and proxy behavior.
3. Runtime Conditions describes portable workload demand.
4. Identity providers establish workload identity.
5. Operators own authorization policy, credential configuration, and trust decisions.
6. Agent frameworks consume the resulting development environment.
7. The underlying credential should remain outside the agent’s trust boundary wherever mediation is supported.
8. Runtime Conditions integration must remain optional.
9. PADE must not become a runtime dependency.
10. Existing tools and interfaces should be preferred over new abstractions.

These layers remain distinct:

- Declared demand
- Authentication
- Authorization
- Credential storage
- Credential mediation
- Capability fulfillment
- Workspace lifecycle

Conceptual architecture and trust boundaries are in [docs/architecture.md](docs/architecture.md).

## Current implementation

| Area | Status |
| --- | --- |
| Repository documentation and agent conventions | Complete |
| Minimal documentation/hygiene CI | Complete |
| Varlock operation in a Coder workspace | Live proxy compatibility recorded; isolation not claimed by V1 |
| Agent credential trust boundary | Confined docker guest boundary recorded; residual risks documented |
| Ordinary CLI fulfillment | Confined-guest GitHub CLI fulfillment recorded; residual risks documented |
| AI agent consumption | In progress; focused live runs preserved; tightened relay and corroboration gate awaits live re-verification |
| Runtime Conditions interoperability | Not started |
| Reusable Coder modules | Not started |
| Remote proxy / workload identity | Not started |

The V1, V2, V3, and V4 templates are experiment-owned. They are not active everyday templates. Live Experiment 001 created and destroyed isolated `v1c-*` resources only for the recorded proxy exercise. Isolated `v1c-varlock` and `v1c-work` remain available for operator workspace use. Live Experiment 002 created and destroyed isolated `v2c-*` resources only. Live Experiment 003 created and destroyed isolated `v3c-*` resources only. Live Experiment 004 created and destroyed isolated `v4c-*` resources only for the recorded agent exercises. `gcp-development` and `gcp-dev` were left unchanged.

## Documentation

- [AGENTS.md](AGENTS.md) — repository-wide instructions for coding agents
- [ROADMAP.md](ROADMAP.md) — authoritative planned work
- [docs/README.md](docs/README.md) — documentation index
- [docs/architecture.md](docs/architecture.md) — conceptual architecture, trust boundaries, and open questions
- [experiments/README.md](experiments/README.md) — experiment index and evidence rules
- [experiments/001-coder-varlock/README.md](experiments/001-coder-varlock/README.md) — V1 experiment record
- [experiments/002-agent-trust-boundary/README.md](experiments/002-agent-trust-boundary/README.md) — V2 experiment record
- [experiments/003-cli-fulfillment/README.md](experiments/003-cli-fulfillment/README.md) — V3 experiment record
- [experiments/004-agent-consumption/README.md](experiments/004-agent-consumption/README.md) — V4 experiment record
- [templates/v1-coder-varlock/README.md](templates/v1-coder-varlock/README.md) — experiment-owned V1 Coder template
- [templates/v2-agent-trust-boundary/README.md](templates/v2-agent-trust-boundary/README.md) — experiment-owned V2 Coder template
- [templates/v3-cli-fulfillment/README.md](templates/v3-cli-fulfillment/README.md) — experiment-owned V3 Coder template
- [templates/v4-agent-consumption/README.md](templates/v4-agent-consumption/README.md) — experiment-owned V4 Coder template

## Security limitations

V2 recorded a confined-guest isolation result for one live Coder workspace class, including the fail-closed launcher gate and HTTP 403 control-plane denial on run `20261213212247-2d4605`. V3 recorded GitHub CLI `2.107.0` fulfillment inside that guest on focused live run `20261213234508-bb4a73`, including a trusted-side scan of the captured CLI streams. Historical run `20261213224922-42db9a` is preserved. V4 preserved confined-guest Cursor Agent consumption of that GitHub CLI path on focused live run `20261214030336-e13661`, including a corroborated authorized `gh` invocation and launcher-private capture scans. Historical run `20261214021708-5c5572` is preserved. The later relay, FIFO-pin, exact-invocation, and process-observation gate has credential-free regressions and has not been live-reverified. Runtime Conditions interoperability is not claimed. The unrestricted workspace login user is the trusted launcher, and it is outside the demonstrated agent and CLI boundary. Observed Cursor Agent compliance is not the isolation claim.

Installing Varlock beside an unrestricted agent process does not establish credential isolation. Upstream Varlock documentation describes the credential proxy as a preview whose flags and behavior may change, and states that a same-host, same-user proxy raises the bar rather than drawing a hard boundary. A determined process with the same user identity can still attempt to reach credential sources, bypass proxy environment variables, or leave the proxy’s process tree.

Additional documented Varlock limitations that this project must treat as open constraints, not solved properties:

- Default proxy egress is permissive and does not contain destinations.
- Only proxy-aware clients are covered. A client that ignores proxy or CA environment variables bypasses mediation.
- Response and stream scrubbing is defense in depth, not a security boundary.
- Wire injection currently requires a verified public-TLS upstream.
- Interactive terminal output is not redacted by default.
- `@proxy=passthrough` injects the real credential into the child and is incompatible with an isolation claim.
- Remote proxy mode uses a shared data-plane token. That token is authority to use the broker, not workload identity.

Output redaction, placeholder values, and schema hygiene do not replace an enforced trust boundary. Declared operations are not the same thing as enforced authorization.

Never commit credentials, tokens, private keys, or identity JWTs. Never print credential values in logs or evidence. Do not provision, modify, or destroy live infrastructure without explicit operator approval.

## Independent project

This is an independent experiment. It is not an official Varlock, Cloudflare, Coder, Runtime Conditions, or PADE project. Upstream names are used to describe the systems under investigation, not to claim endorsement.

## License

Apache License 2.0. See [LICENSE](LICENSE).
