# Architecture

This document records the conceptual architecture and trust boundaries for varlock-coder. It describes intended ownership, recorded experiment outcomes, and remaining open questions. Compatibility or isolation claims exist only where a numbered experiment recorded live evidence.

## Purpose

The project investigates how Varlock’s credential proxy can securely fulfill the requirements of AI agents operating in Coder-provisioned development environments. Later milestones may optionally connect that fulfillment to portable Runtime Conditions demand.

The longer-term objective is reproducible implementation evidence. The project does not presuppose architectural changes in Varlock, Coder, or Runtime Conditions.

## Responsibility boundaries

| Concern | Owner |
| --- | --- |
| Development environment provisioning and lifecycle | Coder |
| Credential mediation and proxy behavior | Varlock |
| Portable workload demand | Runtime Conditions |
| Workload identity | Identity providers / the underlying runtime |
| Authorization policy, credential configuration, and trust decisions | Operators |
| Consumption of the resulting development environment | Agent frameworks |
| Credential isolation, where mediation is supported | The composed runtime boundary, not the agent process |

Runtime Conditions integration remains optional. PADE must not become a runtime dependency. Existing tools and interfaces should be preferred over new abstractions.

Do not assume that Varlock must implement PADE protocols, or that Runtime Conditions must adopt Varlock-specific vocabulary.

## Distinct layers

These layers must not be collapsed:

| Layer | Meaning in this project |
| --- | --- |
| Declared demand | What a workload or operator says is needed. A Runtime Conditions Profile, when used, is demand. Demand is not a grant. |
| Authentication | Proof of who or what is calling. Workload identity, if present, authenticates a caller. It does not by itself authorize a destination or operation. |
| Authorization | Operator-owned policy that decides whether an authenticated caller may use a credential, destination, or operation. |
| Credential storage | Where the real credential lives: a secret manager, local encrypted file, process environment of a trusted resolver, or another operator-chosen store. |
| Credential mediation | Varlock proxy behavior that gives an untrusted process a placeholder and applies the real credential only on a matching, verified upstream request. |
| Capability fulfillment | Successful exercise of an authorized operation through that mediation path, or an explicit rejection when the operation is unsupported or unauthorized. |
| Workspace lifecycle | Coder create, start, stop, and destroy of the development environment, including cleanup of experiment-owned resources. |

A declared operation is not enforced authorization. A configured Varlock rule is not proof that the agent cannot obtain the underlying credential.

## Conceptual flow

The intended later composition, not an implemented system, is:

```text
operator policy / credential configuration
        |
        | optional Runtime Conditions demand
        v
Coder workspace lifecycle
        |
        v
trusted mediation components
        |
        | placeholders, proxy wiring, restricted runtime
        v
agent / CLI / workload
        |
        | authorized request through Varlock
        v
verified upstream API
```

Until later milestones produce evidence, this diagram is a question map. It is not a supported architecture.

## Varlock surfaces

Varlock is broader than the credential proxy.

- `.env.schema`, validation, plugins, and local encryption describe and resolve configuration.
- `varlock run` and framework integrations can inject resolved values into a child process. That is useful for trusted workloads. It puts real credentials in that child’s environment.
- `varlock proxy` is the mediation path under investigation. The child receives placeholders. Matching HTTPS requests can have the real value applied at the wire, subject to Varlock’s current rules, client compatibility, and limitations.

This project must not treat ordinary `varlock run` injection as agent isolation.

`@proxy=passthrough` is an explicit escape hatch that injects the real value into the child. That mode is incompatible with an isolation claim.

The credential proxy is documented by Varlock as a preview. Flags, decorators, and behavior may change across minor releases. Later experiments must pin a released version.

## Why installing Varlock beside an unrestricted agent is not isolation

A common but insufficient composition is: provision a Coder workspace, install Varlock, start the proxy, and run the agent as the same workspace user.

That arrangement does not establish credential isolation.

Upstream Varlock documentation states that the proxy, on its own, runs as the same user as the agent. It can stop trivial reading of a secret the agent is using. It does not isolate the filesystem, other processes, or memory. A determined agent can spawn a process outside the proxy’s view, for example by reparenting, and attempt to resolve secrets from their source. In-tree guards such as placeholder isolation and schema-fingerprint checks raise the bar. They are not a hard boundary.

Varlock’s sandbox overview also states that running the proxy inside the agent’s own sandbox is not recommended as a hard boundary. Isolation requires a runtime that cannot reach credential sources, plus the proxy as the authorized network path.

Additional documented limitations that prevent an unrestricted same-user process from being treated as isolated:

- Default proxy egress is `permissive`. Unmatched destinations pass through. The proxy does not contain the agent unless egress and the runtime boundary both constrain it.
- `NO_PROXY` excludes localhost by default. Loopback services remain a residual path unless the runtime also restricts them.
- Only proxy-aware clients are covered. A client that ignores `HTTP(S)_PROXY` or pins its own CA bypasses mediation.
- Some clients, including older Node `fetch`, can silently send placeholders upstream instead of using the proxy.
- gRPC and WebSocket upgrades are unsupported on hosts with a matching `@proxy` rule because TLS interception is HTTP/1.1 only.
- Response scrubbing applies to small, uncompressed text bodies by exact match. Compressed, large, partial-content, transformed, or non-UTF-8 copies can pass through. Scrubbing is defense in depth.
- Interactive terminal streams are not redacted by default.
- Reload refusal from inside a proxied child is a self-reported signal, not authentication, on a shared user identity.
- Wire injection currently requires a verified public-TLS host. Cleartext HTTP and self-signed local upstreams are refused by design.
- `--persist-ca` writes the proxy CA private key to disk. That is documented as appropriate only where the proxy runs alone, not beside the agent it proxies.

Installing Varlock in a Coder workspace may later prove compatibility. Compatibility is not isolation.

## External isolation evidence

The merged Runtime Conditions demonstration in [varlock-credential-fulfillment](https://github.com/runtimeconditions/rc-demos/tree/main/varlock-credential-fulfillment) is evidence of credential mediation and workload isolation outside this repository:

- The same validated Profile ran with direct token delivery and with Varlock 1.25.0.
- In the Varlock mode, the guest received a placeholder.
- Docker gave the guest no network except loopback, a read-only scratch filesystem, and a read-only mount of a Unix socket and public certificate.
- The trusted launcher kept the schema directory, proxy session configuration, and Docker socket out of the guest.
- Denied requests did not reach the API.
- Direct guest access to the API failed.

That demonstration trusted the Docker host, gateway, Varlock, and API. It used a disposable local HTTPS service. It did not run in a Coder workspace, did not involve an AI agent, and did not establish Coder isolation.

pade-coder GCE-backed workspace patterns are relevant later for Coder lifecycle, isolated acceptance, and cleanup. Those experiments used PADE’s broker and workload-identity model. This project should reuse lifecycle and evidence discipline without copying PADE protocol assumptions.

## Trust-boundary sketch

Experiment 002 tested this confined-guest boundary in a fresh Debian 12 GCE Coder workspace. The workspace login user remained the trusted launcher. The untrusted agent was the docker guest.

```text
untrusted agent runtime
  - placeholders only
  - no credential files
  - no plugin bootstrap secrets
  - no proxy CA private key
  - no Docker socket
  - no privileged container access
  - network path limited to the mediation channel

trusted mediation side
  - Varlock proxy
  - credential resolution
  - operator policy
  - public CA for upstream verification
```

The V2 mechanism is Varlock `1.26.0` `proxy run --sandbox=docker`, with a launcher-owned host relay from the docker gateway to the loopback proxy. Focused live run `20261213212247-2d4605` demonstrated confined-guest GitHub mediation on that path, including fail-closed launcher setup and HTTP 403 denial of an unauthorized control request. Historical run `20261213052411-2fa6e7` is preserved. Its loopback control result of HTTP 400 came from an origin-form request and is not treated as missing-token denial. Earlier docker attempts that could not complete authorized mediation, and the hung review-fix re-run, are preserved as failed evidence. A UID/iptables guest also passed the probe set in one unaccepted run; the recorded isolation result remains the docker guest.

Experiment 003 reused that guest boundary for ordinary CLI fulfillment. Focused live run `20261213234508-bb4a73` ran pinned GitHub CLI `2.107.0` inside the confined guest. The CLI completed authorized `gh api user` through Varlock. The trusted launcher scanned the captured CLI streams and found no underlying credential. Unauthorized `gh` `POST /user` was denied with Varlock's proxy prefix. The same run kept the V2 negative cases intact. Historical run `20261213224922-42db9a` is preserved.

Candidate mechanisms described by upstream Varlock docs, none of them chosen here:

- macOS `--sandbox` jail. Typical GCE Coder workspaces are Linux, so this may be inapplicable.
- Linux `--sandbox=docker` or `--sandbox=podman`, which requires a container runtime and a suitable image. This is invalid if the agent also receives privileged Docker access or the Docker socket.
- Linux namespace tools such as bubblewrap, possibly wrapped by Fence.
- A dedicated broker plus an isolated guest, including Varlock remote mode (`proxy start --expose` and `proxy run --url`).

Remote mode currently uses a shared data-plane token. That token is authority to use the broker. It is not workload identity.

## Open questions

These remain questions until experiments produce evidence:

1. Can a currently released Varlock proxy operate in a fresh isolated Coder workspace, and what runtime and networking assumptions does that require? Experiment 001 recorded yes for pinned Varlock `1.26.0` on Debian 12 GCE with public-IP egress.
2. Which Coder workspace runtime, if any, can keep the agent from reading credentials, proxy private state, or credential-resolution sources? Experiment 002 recorded a confined docker guest that could not read the tested credential files, schema, or CA private key. The workspace login user remains trusted launcher authority.
3. Does enabling Docker in a Coder workspace, or exposing the Docker socket, invalidate a claimed isolation boundary? Docker on the trusted launcher did not by itself invalidate the guest boundary, because the guest could not use the Docker socket or daemon. Giving the guest that socket would invalidate the claim.
4. Can the agent be denied direct egress so that proxy bypass and `NO_PROXY` localhost exceptions fail closed? Experiment 002 recorded direct GitHub and metadata failure from the docker guest with proxy variables unset.
5. Which ordinary CLIs honor the proxy and CA environment on the chosen workspace OS? Experiment 003 recorded that pinned GitHub CLI `2.107.0` honored the injected proxy and CA environment inside the Debian 12 confined guest and completed authorized `gh api user`. That result is one CLI on one workspace OS. It is not a catalog of other CLIs, and it is not a macOS result.
6. How should early experiments handle Varlock’s public-TLS injection requirement if they use controlled local APIs?
7. Which trusted components must remain outside the agent boundary: proxy process, schema, session CA, plugin caches, operator policy files, and Coder agent material?
8. Can an existing AI coding agent use ordinary CLI tooling through the same boundary without agent-specific Varlock changes? Experiment 004 preserved a yes for pinned Cursor Agent `2026.12.10-bbb5732` inside the Debian 12 confined guest on focused live run `20261214030336-e13661`, under the gate that required a corroborated GitHub CLI invocation and launcher-private capture copies. Historical run `20261214021708-5c5572` is preserved. The later gate also requires successful bounded relay shutdown, complete status for every expected stream, pinned original capture FIFOs, an exact successful invocation record, and trusted-side observation of the pinned GitHub CLI process during the agent phase. That gate has credential-free regressions and has not been live-reverified. Observed agent compliance is not the isolation claim.
9. Can validated Runtime Conditions demand later drive operator-owned Varlock configuration without putting concrete credentials or unnecessary platform identities into portable demand?
10. Does current Runtime Conditions vocabulary need a portable way to express non-exportable or identity-based authentication, as already noted as an open question by the rc-demos Varlock demonstration?
11. Can a remotely deployed proxy later authenticate workloads with existing runtime identity rather than a shared broker token? That depends on upstream Varlock capabilities and must not be implemented speculatively.
12. Which recurring components, if any, later warrant reusable Coder modules?

## Non-claims

This repository does not currently claim:

- that any ordinary CLI other than the tested GitHub CLI `2.107.0` guest path is proxy-compatible in this environment
- that any AI agent other than the tested confined-guest Cursor Agent `2026.12.10-bbb5732` path can complete authorized API work through the mediation boundary
- that observed agent compliance is the same thing as enforced isolation
- that Runtime Conditions demand can drive Varlock fulfillment here
- that a remote proxy can authenticate Coder or Cursor Cloud Agent identity
- that an unrestricted workspace login user is isolated from credentials

Those claims require later milestone evidence. V1 recorded Varlock proxy compatibility in Coder. V2 recorded confined-guest credential unavailability for the tested docker guest only. V3 recorded GitHub CLI fulfillment inside that guest only. V4 preserved confined-guest Cursor Agent consumption of that CLI path on focused live run `20261214030336-e13661`. Historical run `20261214021708-5c5572` is preserved. The tightened V4 relay and corroboration gate has not been live-reverified.
