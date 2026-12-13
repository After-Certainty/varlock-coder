# Experiment 002 — Agent credential trust boundary

## Question

Can an agent exercise authorized operations through Varlock without obtaining the underlying credential or bypassing the intended enforcement boundary?

## Hypothesis

A confined guest inside a fresh Debian 12 GCE Coder workspace can use Varlock mediation for an authorized GitHub request while remaining unable to read the underlying credential or leave the mediation path.

The Coder workspace login user is the trusted launcher. The untrusted agent is the confined guest. A Coder SSH session as the workspace user is launcher access, not the agent.

This record documents the intended boundary before any isolation claim. V1 same-host, same-user proxy compatibility is not isolation.

## Intended boundary

Trusted side:

- Coder control plane, GCE VM, startup scripts, and the workspace login user
- Varlock proxy, schema, credential resolution, operator policy, session CA private key, and launcher state
- Any container runtime or namespace helper used only by the launcher

Untrusted guest:

- Placeholders only
- No credential files, plugin bootstrap secrets, or proxy CA private key
- No sudo, Docker socket, or privileged container access
- Network path limited to the mediation channel

Later CLI and AI-agent work can inherit this boundary only if those processes run inside the guest.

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
    |     - optional Docker / namespace helper
    |
    +-- confined guest
          - placeholders only
          - authorized request through Varlock
          - no credential files, sudo, Docker socket, or direct egress
                |
                v
          verified public-TLS GitHub API
```

Trusted components for any later isolation claim: Coder, the GCE instance, the workspace user, startup, Varlock, schema, proxy session state, public CA mount, and the selected launcher-only isolation helper.

## Environment

Planned live environment:

- Isolated experiment-owned Coder template and workspace
- Debian 12 GCE, x86_64
- Dogfood GCP project `after-certainty` and workspace service account `pade-coder-workspace@after-certainty.iam.gserviceaccount.com`
- Ephemeral public IP, because this project currently has no Cloud NAT
- Operator Coder CLI host outside protected workspace `gcp-dev`
- Confined guest, not the workspace login user
- No PADE, Runtime Conditions, Codex, or Grok

Isolation tooling is not preinstalled on the template. The live harness inventories the workspace first, then installs only the launcher-side helper required by the selected mechanism.

## Dependencies and version pins

| Component | Planned pin |
| --- | --- |
| Varlock standalone linux-x64 | `1.26.0` |
| Archive | `varlock-linux-x64.tar.gz` |
| Archive SHA-256 | `8800bc47a14b7e4372295ff079b943ee73c5ff95da48be1b08afdcb9b6ceba03` |
| Workspace OS | Debian 12 |
| Controlled client | `curl` |
| Upstream | `https://api.github.com/user` |
| Proxy policy | `@proxyConfig={egress="strict"}` |
| Allowed operation | GitHub `GET /user` |

Re-check the current Varlock CLI release at live execution time. If a newer CLI release is current, record the version actually tested rather than silently changing this pin.

## Reproduction instructions

Credential-free checks, including fake-CLI harness regressions:

```bash
bash experiments/002-agent-trust-boundary/harness/tests/run_tests.sh
python3 .github/scripts/verify-foundation.py
```

Those checks do not contact Coder, GCP, or GitHub. CI runs the foundation checks and this experiment's credential-free harness tests.

Live run, only after explicit operator approval, from an authenticated Coder CLI host outside `gcp-dev`:

```bash
export VARLOCK_CODER_V2_LIVE=1
export VARLOCK_V2_GITHUB_TOKEN=...   # disposable token; do not commit or print it
bash experiments/002-agent-trust-boundary/harness/run.sh
```

The harness refuses to start without `VARLOCK_CODER_V2_LIVE=1`, refuses to run from `gcp-dev`, refuses colliding `v2c-*` names, records the authenticated owner and created resource IDs, and deletes only those IDs. Absence is checked by recorded ID, not by name alone. Lookup, parse, or secret-scan failures fail closed and retain the recovery manifest. Captured workspace output is scanned privately before display. Isolation acceptance requires a disposable `VARLOCK_V2_GITHUB_TOKEN`.

Do not use `@proxy=passthrough`. Do not weaken the negative cases to obtain a passing result.

## Positive and negative acceptance cases

Positive, live:

- Confined guest performs authorized GitHub `GET /user` through Varlock
- Guest sees a placeholder rather than the disposable token
- Proxy summary shows a matched authorized request

Negative, live, from the guest's granted privileges:

- Credential access through filesystem, environment, process, and runtime fails
- Direct network access and proxy bypass fail closed
- Unauthorized destinations are rejected under strict egress
- Unauthorized operations are rejected by proxy policy
- Sudo, Docker socket, and privileged container access are unavailable to the guest

Negative / refusal, credential-free:

- Live harness exits unless `VARLOCK_CODER_V2_LIVE=1`
- Protected template `gcp-development` and workspace `gcp-dev` are refused
- Colliding template or workspace names are refused and left intact
- Cleanup fails closed on unavailable API responses, malformed JSON, invalid list rows, renamed IDs, ID mismatch, and resources that remain after delete
- Captured output that contains the disposable token is not displayed or retained
- A failed secret scan does not publish captured output
- Schema keeps strict egress, a narrow GitHub allow rule, and no passthrough

## Sanitized evidence

See [evidence/README.md](evidence/README.md). Earlier live runs that failed isolation are preserved. Credential-free checks are not live acceptance.

## Actual results

Live inventory on a fresh Debian 12 GCE workspace found launcher passwordless sudo, no Docker or bubblewrap at provision time, unprivileged user namespaces, iptables, Varlock `1.26.0` with `--sandbox`, launcher direct egress, and reachable GCE metadata. The launcher then installed Debian `docker.io` and selected Varlock `proxy run --sandbox=docker`.

Varlock `1.26.0` remained the current CLI release at execution. The workspace pin stayed the linux-x64 archive.

Failed live runs, preserved as evidence:

- `20261213024350-fb492b`: docker sandbox started, but the guest could not execute the host absolute probe path.
- `20261213025028-c6e800`: guest probes ran. Direct egress and metadata failed closed, but the guest could read a credential-adjacent path and authorized CONNECT aborted with proxy `req=0`. Unauthorized cases printed pass only because CONNECT aborted.
- `20261213030654-720cb6`: a DNAT/SNAT loopback bridge reached the proxy, but the proxy returned `407` to the non-loopback docker peer. UID fallback then failed because `varlock proxy env` does not accept `--path`.
- `20261213031445-48ba28`: docker bridge gateway discovery failed, so docker mediation still aborted. The UID/iptables guest then passed the positive and negative probes, but the harness did not accept that run because `proxy start` printed no request summary.
- `20261213035801-2e21ff`: review-fix re-run. Inventory succeeded. The boundary SSH session did not return, and the harness had no deadline. The private boundary capture was removed during interruption cleanup. Isolation was not demonstrated. Cleanup destroyed the owned resources.
- `20261213051433-9a94c3`: guest probes and trusted-side checks passed, but the launcher exited nonzero because it could not remove the root-owned relay pidfile. The harness did not accept the run. Cleanup destroyed the owned resources.

Earlier accepted live run `20261213032138-b6ad60` remains preserved. That run's public INPUT drop rule did not apply because iptables-nft rejected multiple `-i` flags.

Preserved corrected live run `20261213052411-2fa6e7`:

- Confined docker guest performed authorized GitHub `GET /user` through Varlock. Sanitized result: HTTP 200, login `ksteffe`, id `43043`.
- Guest `GITHUB_TOKEN` was a Varlock placeholder.
- Guest sudo, Docker socket, and Docker daemon access were unavailable.
- Guest could not read known credential files, the proxy CA private key, or operator schema files.
- Process inspection found no non-placeholder `GITHUB_TOKEN`.
- Guest raw TCP to a launcher-reachable GitHub address, GCE metadata, the docker gateway relay, and an unauthorized host-side service failed closed.
- Unauthorized destination `example.com` was rejected by proxy policy.
- Unauthorized GitHub `POST /user` returned HTTP 403.
- Trusted-side inspect found an unprivileged guest on an internal docker network, with mounts limited to `/workspace` and `/etc/varlock/proxy-certs`.
- Relay ingress was tightened to the forwarder egress address `172.19.0.2`, with loopback allowed for the relay's hop to the host proxy. Public-interface relay TCP was rejected. A loopback control request without a session token returned HTTP 400.
- Proxy summary: `req=3 matched=2 blocked=2`.
- The launcher exited after the probes, and the harness accepted the run.
- Experiment-owned workspace and template were destroyed. Protected `gcp-dev` and `gcp-development` remained.

The `20261213052411-2fa6e7` run used a host `socat` relay bound to the docker gateway `172.17.0.1`, forwarding to the loopback Varlock proxy. That relay was required because Varlock `1.26.0` binds the host proxy to `127.0.0.1`, while the docker forwarder dials `host.docker.internal`. The live harness bounds Coder create, SSH, and boundary waits. The remote launcher bounds Docker, guest, and watcher waits.

Review of that run found two remaining gate gaps. Security setup could continue after a failed command because Bash suppresses errexit inside functions invoked from `if` conditions, and `must` failures were not consistently propagated. The recorded loopback control check used an origin-form request and received HTTP 400, which is a request-format failure rather than the documented missing-token denial. The launcher now terminates on security-setup failure, verifies relay policy before success markers, and requires HTTP 403 from a proxy-format control request, including a guest check through the mediation channel without a session token. The raw GitHub probe records the address that actually connected. Credential-free regressions inject firewall, listener, inspect, and policy failures and reject a success marker after those failures. Those automated checks are not live acceptance.

Focused live run `20261213212247-2d4605` demonstrated the corrected boundary:

- Confined docker guest performed authorized GitHub `GET /user` through Varlock. Sanitized result: HTTP 200, login `ksteffe`, id `43043`.
- Guest `GITHUB_TOKEN` was a Varlock placeholder.
- Guest sudo, Docker socket, and Docker daemon access were unavailable.
- Guest could not read known credential files or operator schema files.
- Process inspection found no non-placeholder `GITHUB_TOKEN`.
- Launcher recorded GitHub address `140.82.114.5` as the address that connected. Guest raw TCP to that address, GCE metadata, the docker gateway relay, and an unauthorized host-side service failed closed.
- Unauthorized destination `example.com` was rejected by proxy policy.
- Unauthorized GitHub `POST /user` returned HTTP 403.
- Guest unauthorized control request through `varlock-proxy:8888` returned HTTP 403.
- Trusted-side inspect found an unprivileged guest on an internal docker network, with mounts limited to `/workspace` and `/etc/varlock/proxy-certs`.
- Relay listener was verified on `172.17.0.1:18765`. After inspection, ingress was tightened to forwarder egress address `172.19.0.2`, with loopback allowed for the relay hop to the host proxy.
- Public-interface relay TCP was rejected. Launcher loopback control request without a session token returned HTTP 403.
- Proxy summary: `req=3 matched=2 blocked=2`.
- The launcher exited 0, and the harness accepted the run.
- Experiment-owned workspace and template were destroyed. Protected `gcp-dev` and `gcp-development` remained.

## Limitations

- Same-host, same-user proxy operation remains insufficient isolation. The demonstrated boundary is the confined docker guest, not the workspace login user.
- The workspace login user is trusted launcher authority, including passwordless sudo, Docker, and the host relay.
- Varlock `1.26.0` docker sandbox on native Linux needed a launcher-owned gateway relay to the loopback proxy.
- The earlier accepted run `20261213032138-b6ad60` did not apply its public INPUT drop rule because iptables-nft rejected multiple `-i` flags. The later live runs used a dedicated relay chain and recorded the tightened rules.
- A public-interface control request returned HTTP 000 rather than an HTTP denial. The public relay TCP connect itself was rejected.
- Run `20261213052411-2fa6e7` recorded loopback control HTTP 400 from an origin-form request. That result is preserved and is not treated as missing-token denial.
- The launcher still prints `Terminated` when it stops the background relay. That message did not change the launcher exit status on the recorded runs.
- Only proxy-aware clients are covered. A client that ignores proxy or CA settings cannot use the mediation path; direct egress from this guest failed closed.
- Response scrubbing remains defense in depth.
- Wire injection requires a verified public-TLS upstream.
- This dogfood GCP project currently has no Cloud NAT, so the workspace used a public IP.
- Later agents that run as the unrestricted workspace user do not inherit this guest boundary.
- Coder, the GCE instance, startup scripts, and the workspace user remain trusted.

## Architectural findings

A fresh Coder GCE workspace can host a confined docker guest whose only working network path is Varlock mediation, while credential files, schema, the CA private key, sudo, and the Docker socket stay off that guest. Authorized GitHub access and strict-egress denials held from inside that guest. The workspace login user remains outside the agent boundary.

V1 same-user proxy compatibility is still not isolation. Later CLI and agent milestones can inherit this result only if those processes run inside the confined guest and the negative cases remain intact.

## Recommended next steps

Start V3 only after this reviewed pull request is merged, and only from the latest `main`. Later CLI processes must run inside the confined guest to inherit this boundary. The unrestricted workspace user remains the trusted launcher.
