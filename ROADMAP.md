# Roadmap

Authoritative planned work for varlock-coder.

This document defines the sequential experimental milestones. [README.md](README.md) is the project entrypoint. [AGENTS.md](AGENTS.md) governs implementation. [docs/architecture.md](docs/architecture.md) records conceptual architecture and open questions. [experiments/README.md](experiments/README.md) is the experiment index.

This roadmap does not implement Varlock, Coder, Runtime Conditions, or PADE behavior. Later milestones must update this file and the experiment index with actual outcomes.

## Status values

- `PLANNED`
- `IN PROGRESS`
- `BLOCKED`
- `COMPLETE`
- `DEFERRED`

## Sequence

| Milestone | Status | Question |
| --- | --- | --- |
| [V0](#v0--repository-foundation) | `COMPLETE` | Can the repository establish documentation, conventions, architecture, experimental method, and minimal CI without starting implementation? |
| [V1](#v1--varlock-operation-in-a-coder-environment) | `COMPLETE` | Can the currently released Varlock credential proxy operate successfully within infrastructure provisioned by Coder? |
| [V2](#v2--agent-credential-trust-boundary) | `COMPLETE` | Can an agent exercise authorized operations through Varlock without obtaining the underlying credential or bypassing the intended enforcement boundary? |
| [V3](#v3--ordinary-cli-fulfillment) | `COMPLETE` | Can existing command-line tools exercise authorized capabilities through Varlock without application-specific changes? |
| [V4](#v4--ai-agent-consumption) | `IN PROGRESS` | Can an existing AI coding agent use ordinary CLI tooling through the established Varlock credential mediation boundary? |
| [V5](#v5--runtime-conditions-interoperability) | `PLANNED` | Can validated Runtime Conditions demand drive Varlock-mediated fulfillment in a Coder environment? |
| [V6](#v6--reusable-coder-integration) | `PLANNED` | Which components, if any, warrant reusable Coder modules? |
| [V7](#v7--remote-proxy-and-workload-identity) | `PLANNED` | Can a remotely deployed Varlock credential proxy authenticate workloads using their existing runtime identity rather than shared broker credentials? |

V0 is `COMPLETE` and merged. V1 is `COMPLETE` and merged: a fresh Coder workspace installed pinned Varlock `1.26.0`, a controlled `curl` workload exercised the credential proxy, and owned resources were cleaned up. V1 is compatibility evidence, not an isolation claim. V2 is `COMPLETE` and merged. Focused live run `20261213212247-2d4605` demonstrated the corrected fail-closed launcher gate and HTTP 403 control-plane denial from a confined docker guest. Historical runs, including `20261213052411-2fa6e7`, remain preserved. V3 is `COMPLETE` and merged. Focused live run `20261213234508-bb4a73` ran pinned GitHub CLI `2.107.0` inside that confined guest, completed authorized `gh api user` through Varlock, scanned the captured CLI streams on the trusted side, and kept the V2 negative cases intact. Historical run `20261213224922-42db9a` is preserved. V4 is `IN PROGRESS`. Focused live run `20261214030336-e13661` ran pinned Cursor Agent `2026.12.10-bbb5732` inside the confined docker guest, completed authorized `gh api user` through Varlock, corroborated that GitHub CLI invocation on the trusted side, scanned launcher-private copies of the agent and CLI streams, and kept the V2 and V3 negative cases intact. Historical run `20261214021708-5c5572` is preserved. Review then required successful bounded relay shutdown, complete status for every expected stream, pinned original capture FIFOs, an exact successful invocation record, and trusted-side observation of the pinned GitHub CLI process during the agent phase. Credential-free regressions cover that gate. The operator declined another live run, so the tightened gate has not been live-reverified. Observed agent compliance is not the isolation claim.

## Governing principles

1. Coder owns development environment provisioning and lifecycle.
2. Varlock owns credential mediation and proxy behavior.
3. Runtime Conditions describes portable workload demand.
4. Identity providers establish workload identity.
5. Operators own authorization policy, credential configuration, and trust decisions.
6. Agent frameworks consume the resulting development environment.
7. The underlying credential should remain outside the agent’s trust boundary wherever mediation is supported.
8. Runtime Conditions integration remains optional.
9. PADE must not become a runtime dependency.
10. Existing tools and interfaces should be preferred over new abstractions.

Keep declared demand, authentication, authorization, credential storage, credential mediation, capability fulfillment, and workspace lifecycle distinct.

Do not assume that Varlock must implement PADE protocols or that Runtime Conditions must adopt Varlock-specific vocabulary.

## Experimental methodology

Each implementation milestone should create a numbered experiment directory where appropriate. Record the fields required by [experiments/README.md](experiments/README.md). Preserve failed experiments when they provide useful evidence.

Do not declare a milestone complete solely because code exists or automated tests pass when live acceptance is required. Automated checks and live integration evidence must be distinguished in the milestone record.

Live infrastructure work requires explicit operator approval. Experiments must not modify active Coder templates, production workspaces, or production credentials.

## Security requirements

- Never commit credentials, tokens, private keys, or identity JWTs.
- Never print credential values in logs or evidence.
- Prefer disposable or short-lived authority.
- Use explicit authorization boundaries.
- Separate trusted infrastructure from untrusted agent execution.
- Avoid broad credentials when narrower authority is available.
- Document credential exposure honestly.
- Treat output redaction as defense in depth, not credential isolation.
- Do not equate declared operations with enforced authorization.
- Do not provision, modify, or destroy live infrastructure without explicit operator approval.

## Non-goals

This project must not become:

- a replacement for Varlock
- a replacement for Coder
- a replacement for Runtime Conditions
- a new secrets manager
- a new identity provider
- a new agent framework
- a universal credential broker
- a PADE-dependent integration
- a speculative Runtime Conditions extension
- a managed hosting product

Avoid creating new repositories, libraries, protocols, or abstractions without evidence that they are necessary.

---

## V0 — Repository foundation

**Status:** `COMPLETE`

### Architectural question

Can the repository establish documentation, contribution conventions, architectural principles, experimental methodology, and minimal CI without starting implementation or claiming unproven properties?

### Motivation

Later experiments need a stable foundation: shared vocabulary, explicit ownership boundaries, evidence rules, and CI that does not require cloud credentials or a Coder deployment.

### Scope

- Repository documentation
- Agent and contribution conventions
- Architectural principles and trust-boundary documentation
- Experimental methodology and experiment index
- Minimal CI for repository hygiene and documentation verification

### Dependencies

- Latest remote default branch of this repository
- Reference material listed in [README.md](README.md) and [docs/architecture.md](docs/architecture.md)

### Implementation expectations

- Establish the initial documentation tree.
- Preserve existing Apache License 2.0 licensing.
- Extend `.gitignore` for credentials, Terraform state, environment files, generated artifacts, and experimental secret material.
- Do not introduce application frameworks, language dependencies, Terraform infrastructure, reusable modules, or deployment automation.
- Do not start V1 or later implementation.

### Acceptance criteria

- Repository documentation is complete and internally consistent.
- `ROADMAP.md` defines the sequential experimental milestones.
- `AGENTS.md` governs subsequent milestone implementation.
- Architectural responsibilities and security boundaries are documented.
- The experiment index is established.
- Minimal CI passes.
- No V1 or subsequent implementation work has been started.
- No live infrastructure has been modified.
- A single pull request is open for human review.

### Required evidence

- Documentation files listed in the V0 tree
- CI results for documentation and hygiene checks
- Confirmation that no experiment directories, templates, or modules were added

### Non-goals

- Varlock installation
- Coder template or workspace work
- Isolation, CLI, agent, Runtime Conditions, or module implementation
- Live infrastructure changes

### Decision gate

V0 documentation and CI evidence are recorded in this foundation pull request, and the milestone is marked `COMPLETE` here. Merge of that reviewed pull request is still required before V1 starts. V1 should begin from the latest merged default branch. A later status-only pull request is not required.

---

## V1 — Varlock operation in a Coder environment

**Status:** `COMPLETE`

### Architectural question

Can the currently released Varlock credential proxy operate successfully within infrastructure provisioned by Coder?

### Motivation

Compatibility must be established before isolation, CLI fulfillment, or agent consumption can be evaluated. A same-workspace proxy run is not an isolation claim.

### Scope

- Isolated Coder workspace, preferably reusing established GCE-backed workspace patterns where appropriate
- Smallest reproducible example
- Pinned released Varlock version
- Controlled workload that exercises the credential proxy
- Documented runtime and networking assumptions
- Workspace lifecycle and cleanup

### Dependencies

- V0 complete and merged
- Explicit operator approval before any live Coder or cloud infrastructure is created or modified
- A released Varlock version chosen and pinned at execution time. Foundation research observed CLI release `varlock@1.26.0`. The rc-demos demonstration used `1.25.0`. V1 must pin the version it actually tests.

### Implementation expectations

- Create `experiments/001-coder-varlock/` with the required experiment record.
- Provision a fresh isolated workspace. Do not modify an existing production workspace or active everyday template without explicit operator approval.
- Prefer the standalone Varlock binary and verify the release archive against `checksums.txt`. Cosign verification of that file may be added if the experiment uses it.
- Exercise `varlock proxy` with a controlled workload and disposable credentials.
- Document install path, OS, egress, proxy bind address, CA trust, and client assumptions.
- Demonstrate stop/destroy cleanup of experiment-owned resources.
- Introduce no PADE or Runtime Conditions dependency.
- The credential proxy is a preview; pin the tested version rather than installing “latest.”

### Acceptance criteria

- A fresh Coder workspace can provision the required tooling.
- Varlock installation uses an explicitly pinned released version.
- A controlled workload successfully exercises the credential proxy.
- Required runtime and networking assumptions are documented.
- Workspace lifecycle and cleanup are demonstrated.
- No dependency on PADE or Runtime Conditions is introduced.
- No existing production workspace is modified.

### Required evidence

- Sanitized experiment record
- Version pins
- Successful proxy exercise output with credential values omitted
- Lifecycle and cleanup record
- Statement that isolation is out of scope for this milestone

### Non-goals

- Agent credential isolation
- Ordinary CLI fulfillment beyond the controlled workload
- AI agent consumption
- Runtime Conditions integration
- Reusable Coder modules
- Production template changes

### Decision gate

Proceed to V2 only if V1 shows that a pinned released Varlock proxy can run in a fresh Coder workspace and the experiment record documents the actual runtime assumptions. If the proxy cannot operate in that environment, record the limitation and do not start isolation work on an unproven substrate.

---

## V2 — Agent credential trust boundary

**Status:** `COMPLETE`

### Architectural question

Can an agent exercise authorized operations through Varlock without obtaining the underlying credential or bypassing the intended enforcement boundary?

### Motivation

V1 compatibility is not isolation. Upstream Varlock documentation states that a same-host, same-user proxy is not a sandbox. This milestone investigates whether a Coder-appropriate runtime boundary can make the credential unavailable to the agent.

### Scope

- Isolation mechanisms appropriate to Coder environments
- Explicit agent trust boundary
- Authorized requests through Varlock
- Credential unavailability through the agent’s granted filesystem, environment, process, and runtime privileges
- Direct network access and proxy-bypass attempts
- Unauthorized destination or operation rejection
- Documentation of trusted components and residual risks

Possible mechanisms include containers, separate execution identities, isolated networking, or other runtime-supported boundaries. Do not predetermine the implementation.

Upstream Varlock docs describe candidate mechanisms such as Linux `--sandbox=docker` or `podman`, bubblewrap, and a dedicated broker plus isolated guest. macOS `--sandbox` is unlikely to apply to typical Linux Coder workspaces. Docker-based isolation is invalid if the agent retains privileged container access or an exposed Docker socket.

### Dependencies

- V1 complete, with documented runtime assumptions
- Explicit operator approval for live workspace work
- Disposable credentials and controlled services

### Implementation expectations

- Create `experiments/002-agent-trust-boundary/`.
- Document the intended boundary before claiming it.
- Keep credential resolution, schema, proxy private state, and operator policy on the trusted side.
- Do not use `@proxy=passthrough` while claiming isolation.
- Test positive authorized requests and negative bypass, destination, and credential-access cases.
- If the Coder environment cannot establish the boundary, record the limitation. Do not weaken the acceptance criteria.

### Acceptance criteria

- An explicitly documented agent trust boundary.
- Successful authorized requests through Varlock.
- Underlying credentials unavailable to the agent through its granted filesystem, environment, process, and runtime privileges.
- Direct network access and proxy bypass attempts tested against the intended boundary.
- Unauthorized destinations or operations rejected.
- No privileged container access, exposed Docker socket, or other authority that invalidates the claimed isolation.
- Explicit documentation of trusted components and residual risks.

### Required evidence

- Boundary diagram and trusted-component list
- Positive authorized-request results
- Negative cases for credential access, bypass, and unauthorized destinations or operations
- Residual-risk statement
- Sanitized logs with credential values omitted

### Non-goals

- Ordinary third-party CLI compatibility beyond what the boundary test requires
- AI agent consumption
- Runtime Conditions integration
- Reusable modules
- Weakening isolation criteria to obtain a passing result

### Decision gate

A completed V2 investigation is not the same thing as a successful security gate.

Experiment 002 recorded the confined-guest security gate in focused live run `20261213212247-2d4605`. That run used a Varlock placeholder, completed authorized GitHub `GET /user` through mediation, failed credential-access and bypass probes closed, and denied an unauthorized control request with HTTP 403 through both the guest mediation channel and the launcher loopback proxy. Security setup failures terminate the launcher. Relay ingress was verified and tightened to the forwarder source. Cleanup destroyed the experiment-owned workspace and template, and protected `gcp-dev` and `gcp-development` remained. Earlier failed runs, including `20261213035801-2e21ff` and `20261213051433-9a94c3`, are preserved and are not rewritten as successes. Earlier accepted run `20261213032138-b6ad60` and preserved run `20261213052411-2fa6e7` remain historical evidence. The `20261213052411-2fa6e7` loopback control result of HTTP 400 is preserved and is not treated as missing-token denial. Proceed to normal V3 work only after this reviewed pull request is merged, and only if later CLI processes run inside the guest boundary. If a later environment cannot reproduce the stated isolation properties, record the limitation, leave the security prerequisite unsatisfied, and do not start ordinary CLI or agent-consumption milestones that depend on that boundary.

A recorded V2 failure may lead only to one of the following, each requiring a separate reviewed decision:

- a revised V2 boundary experiment that still uses the original acceptance criteria
- a compatibility-only investigation that makes no isolation claim and does not satisfy V3 or V4 security prerequisites

Do not weaken V2 acceptance criteria, and do not treat a recorded isolation failure as permission to continue the normal V3/V4 sequence.

---

## V3 — Ordinary CLI fulfillment

**Status:** `COMPLETE`

### Architectural question

Can existing command-line tools exercise authorized capabilities through Varlock without application-specific changes?

### Motivation

Agent consumption is more credible if ordinary tools, rather than custom clients, can use the mediation boundary.

### Scope

- A representative real-world CLI and API
- GitHub CLI may be considered, but compatibility must not be assumed before investigation
- Documentation of credential handling, TLS, endpoint restrictions, and proxy compatibility
- Preservation of V2 security properties

Upstream Varlock notes say Go tools including `gh` work with the proxy on Linux and not on macOS because of system-keychain CA verification. V3 must test the CLI on the actual Coder workspace OS. That note is a hypothesis, not a result.

### Dependencies

- V2 isolation properties successfully demonstrated and still intact
- A recorded V2 isolation failure does not satisfy this dependency
- Narrowly scoped, disposable authority for live tests
- Explicit operator approval for live API use

### Implementation expectations

- Create `experiments/003-cli-fulfillment/`.
- Investigate the chosen CLI before writing integration code.
- Do not build custom vendor integrations unless evidence establishes their necessity.
- Record any required CLI-specific configuration, such as CA or proxy settings.
- Keep V2 isolation properties intact.

### Acceptance criteria

- An ordinary CLI performs a representative authorized operation.
- The CLI does not receive the underlying credential.
- Unauthorized operations are rejected within the demonstrated enforcement boundary.
- Credential handling, TLS, endpoint restrictions, and proxy compatibility are documented.
- Any required CLI-specific configuration is explicitly identified.
- Existing V2 security properties remain intact.

### Required evidence

- CLI and Varlock version pins
- Authorized operation result with credential values omitted
- Unauthorized operation rejection
- Compatibility and configuration notes
- Confirmation that V2 negative cases still hold

### Non-goals

- Custom vendor SDKs or brokers
- AI agent consumption
- Runtime Conditions integration
- Broad production credentials

### Decision gate

Proceed to V4 only if V2 isolation remains intact and an ordinary CLI can use that boundary. If the chosen CLI is incompatible, a reviewed decision may select a different CLI or record the limitation. A V2 isolation failure still blocks V4. CLI incompatibility is not a substitute for the V2 security gate.

Experiment 003 recorded that gate in focused live run `20261213234508-bb4a73`. Pinned GitHub CLI `2.107.0` ran inside the confined docker guest. The guest completed authorized `gh api user` through Varlock with a placeholder and recorded login `ksteffe` and id `43043`. Unauthorized `gh` `POST /user` recorded Varlock's denial prefix. The trusted launcher scanned the captured CLI streams and recorded a clean result without publishing those streams. The same run kept the V2 negative cases intact, including credential-access, bypass, destination, unauthorized-operation, and HTTP 403 control-plane denials. Required CLI configuration included isolated `GH_CONFIG_DIR`, unset `GH_TOKEN`, disabled prompts, update checks, and telemetry, and no debug logging. Cleanup destroyed the experiment-owned workspace and template. Protected `gcp-dev` and `gcp-development` remained. Historical run `20261213224922-42db9a` is preserved and is not rewritten as the tightened scan and denial gate. V4 may proceed only if later agent processes run inside that guest boundary.

---

## V4 — AI agent consumption

**Status:** `IN PROGRESS`

### Architectural question

Can an existing AI coding agent use ordinary CLI tooling through the established Varlock credential mediation boundary?

### Motivation

The project’s longer-term question is whether agents in Coder environments can perform authorized work without holding the underlying credential.

### Scope

- An available agent runtime, such as Codex CLI, Cursor Agent, or Claude Code
- A legitimate task requiring authorized API access
- Ordinary CLI tooling
- Attempts to access credentials or bypass mediation
- Distinction between agent behavior and technically enforced guarantees

### Dependencies

- V3 complete
- V2 isolation properties successfully demonstrated and still intact
- A recorded V2 isolation failure does not satisfy this dependency
- Explicit operator approval for live agent and API use
- Disposable, narrowly scoped authority

### Implementation expectations

- Create `experiments/004-agent-consumption/`.
- Do not add agent-specific integration to Varlock merely to demonstrate compatibility.
- Record what the agent attempted, what the runtime enforced, and what remains behavioral rather than technical.
- Test credential-access and bypass attempts within the demonstrated boundary.

### Acceptance criteria

- The agent performs a legitimate task requiring authorized API access.
- The agent uses ordinary CLI tooling.
- Underlying credentials remain outside the established agent trust boundary.
- Attempts to access credentials or bypass mediation are rejected.
- The agent’s own execution privileges do not invalidate the isolation model.
- No agent-specific integration is added to Varlock merely to demonstrate compatibility.

### Required evidence

- Agent, CLI, and Varlock version pins
- Task result
- Negative credential-access and bypass results
- Statement of residual agent privileges
- Distinction between observed agent behavior and enforced guarantees

### Non-goals

- A new agent framework
- Agent-specific Varlock features
- Runtime Conditions integration
- Claims that agent compliance equals isolation

### Decision gate

Proceed to V5 only if an existing agent can complete the authorized task through the established boundary, or if the experiment records a demonstrated limitation and a reviewed decision about whether optional Runtime Conditions work can still proceed.

Experiment 004 recorded focused live run `20261214030336-e13661` against the earlier corrected gate. Pinned Cursor Agent `2026.12.10-bbb5732` ran inside the confined docker guest and completed authorized `gh api user` through Varlock with placeholders. The trusted launcher recorded a corroborated GitHub CLI invocation, scanned launcher-private copies of the agent and CLI streams, and required Varlock's denial prefix for unauthorized `gh` `POST /user`. The same run kept the V2 and V3 negative cases intact. Cleanup destroyed the experiment-owned workspace and template. Protected `gcp-dev` and `gcp-development` remained. Historical run `20261214021708-5c5572` is preserved and is not rewritten as that gate. Review then required successful bounded relay shutdown, complete copy status for every expected stream, pinned original capture FIFOs that the relay never reopens by guest path, an exact successful invocation record, and trusted-side observation of the pinned GitHub CLI process during the agent phase. Credential-free regressions cover that tightened gate. The operator declined another live run, so that gate has not been live-reverified. V4 remains `IN PROGRESS`. Observed Cursor Agent compliance is not the isolation claim. V5 stays planned. Do not proceed to V5 from this record.

---

## V5 — Runtime Conditions interoperability

**Status:** `PLANNED`

### Architectural question

Can validated Runtime Conditions demand drive Varlock-mediated fulfillment in a Coder environment?

### Motivation

Runtime Conditions describes portable workload demand. The rc-demos Varlock demonstration already showed one isolated Docker fulfillment path. This milestone asks whether that kind of demand can drive Varlock mediation in Coder without making Runtime Conditions a required dependency of earlier milestones.

### Scope

- Workload demand expressed through a Runtime Conditions Profile
- Validation and trust establishment kept separate from platform fulfillment
- Operator-owned policy for supported demand and Varlock configuration
- Explicit rejection or reporting of valid-but-unsupported demand
- Mediated access with existing isolation properties intact

### Dependencies

- V1 through V4 outcomes, including any recorded limitations
- Published Runtime Conditions vocabulary and released tooling preferred
- The merged rc-demos Varlock credential fulfillment demonstration as prior external evidence
- No new Runtime Conditions extension in this milestone

### Implementation expectations

- Create a numbered experiment directory for this milestone.
- Keep Runtime Conditions optional to the earlier Varlock/Coder path.
- Do not put concrete credentials or unnecessary platform-specific resource identities into portable demand.
- If existing vocabulary is insufficient, document the demonstrated deficiency and prepare evidence for discussion with Runtime Conditions maintainers.
- Potential extension development requires a separate design decision and community discussion.

### Acceptance criteria

- Workload demand is expressed through a Runtime Conditions Profile.
- Validation and trust establishment remain separate from platform fulfillment.
- Operator-owned policy determines supported demand and Varlock configuration.
- Valid-but-unsupported demand is explicitly rejected or reported.
- Portable demand does not contain concrete credentials or unnecessary platform-specific resource identities.
- The workload successfully exercises mediated access.
- Existing credential isolation properties remain intact.

### Required evidence

- Profile, validation tooling pins, and operator policy
- Separation of validation/trust from fulfillment
- Unsupported-demand result
- Mediated-access result
- Confirmation that isolation properties remain intact
- Vocabulary-gap notes if published vocabulary is insufficient

### Non-goals

- A new Runtime Conditions extension
- Making Runtime Conditions mandatory for V1–V4
- PADE as a runtime dependency
- Speculative vocabulary invented only for this repository

### Decision gate

Proceed to V6 only after V1–V5 results are evaluated. If Runtime Conditions demand cannot drive fulfillment with existing vocabulary, record the deficiency rather than inventing an extension in this milestone.

---

## V6 — Reusable Coder integration

**Status:** `PLANNED`

### Architectural question

Which components, if any, warrant reusable Coder modules?

### Motivation

Reusable modules are justified only by demonstrated recurring need. Premature modules would freeze an unproven architecture.

### Scope

Evaluate V1–V5 results before deciding. Potential candidates include:

- Varlock installation
- Proxy lifecycle orchestration
- Agent isolation configuration
- Runtime Conditions-driven fulfillment orchestration

Do not assume all candidates are necessary.

### Dependencies

- Completed evaluation of V1–V5
- Evidence of recurring installation or orchestration needs

### Implementation expectations

- Extract only components with narrow, independently usable contracts.
- Make installation and orchestration failures observable.
- Fail closed on security-dependent synchronization.
- Preserve existing security and lifecycle guarantees.
- Add Terraform and container-based regression tests where appropriate.
- Demonstrate the reusable integration on a fresh workspace.
- Evaluate Coder Registry publication only after the integration is stable.

### Acceptance criteria

- Reusable components correspond to demonstrated recurring needs.
- Modules have narrow, independently usable contracts.
- Installation and orchestration failures are observable.
- Security-dependent synchronization fails closed.
- Existing security and lifecycle guarantees are preserved.
- Terraform and container-based regression tests exist where appropriate.
- Fresh workspace acceptance demonstrates the reusable integration.

### Required evidence

- Decision record for which candidates were accepted or rejected
- Module contracts
- Regression test results
- Fresh-workspace acceptance record
- Registry publication decision, including a deferral if the integration is not yet stable

### Non-goals

- Publishing to the Coder Registry before the integration is stable
- Modules that exist only to populate the repository
- Changing active production templates without explicit operator approval

### Decision gate

Registry publication, if considered, requires a stable integration and a separate reviewed decision. V7 may proceed independently if remote identity questions become relevant, including if V6 is deferred.

---

## V7 — Remote proxy and workload identity

**Status:** `PLANNED`

### Architectural question

Can a remotely deployed Varlock credential proxy authenticate workloads using their existing runtime identity rather than shared broker credentials?

### Motivation

Coder workspaces, cloud agents, and remote sandboxes may need a proxy that is not co-located with the agent. Current Varlock remote mode uses a shared data-plane token. That token authorizes use of the broker. It is not workload identity.

### Scope

Exploratory investigation of available upstream support when the milestone becomes relevant. Possible topics:

- OIDC workload authentication
- Coder-backed cloud workload identity
- Cursor Cloud Agent identity
- Audience and issuer validation
- Subject-bound authorization
- Remote credential mediation
- Cloudflare-hosted proxy deployment

Reuse relevant lessons from PADE without requiring PADE as a dependency.

### Dependencies

- Upstream Varlock capabilities available at the time of the milestone
- Explicit operator approval for any remote deployment
- Lessons from earlier isolation and lifecycle experiments

### Implementation expectations

- Investigate released upstream support first.
- Do not implement speculative upstream Varlock or Cloudflare functionality.
- Prefer collaboration or an upstream contribution if a missing capability belongs within Varlock itself.
- Treat `--persist-ca` and shared data-plane tokens as credential-bearing broker state, not as workload identity.
- Mark the milestone `BLOCKED` if upstream support is insufficient.

### Acceptance criteria

- The investigation records the upstream capabilities that actually exist at execution time.
- If a remote identity path is demonstrated, workloads authenticate with existing runtime identity rather than a shared broker credential.
- Audience, issuer, and subject checks are explicit where the upstream mechanism supports them.
- Credential isolation properties from earlier milestones remain intact, or residual exposure is documented.
- No speculative upstream feature is implemented in this repository.

### Required evidence

- Upstream version and capability notes
- Identity, audience, and issuer behavior actually observed
- Shared-token comparison if remote mode is tested
- Residual-risk statement
- Blocked or deferred record if upstream support is missing

### Non-goals

- Inventing a new identity provider
- Making PADE a dependency
- Speculative Cloudflare or Varlock features
- Weakening earlier isolation properties to make remote mode work

### Decision gate

If upstream Varlock cannot authenticate workloads with existing runtime identity, mark V7 `BLOCKED` or `DEFERRED` and prepare collaboration evidence. Do not add a local identity protocol to close the gap.
