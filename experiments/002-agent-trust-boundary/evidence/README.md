# Evidence

Sanitized live evidence belongs in this directory. Do not commit credential values, tokens, private keys, or identity JWTs.

- [RUN-20261213024350-fb492b.md](RUN-20261213024350-fb492b.md) — first live run. Inventory succeeded. Docker sandbox started, but the guest could not execute the probe because the host absolute path was not present in the sandbox. Isolation was not demonstrated. Cleanup destroyed the owned resources.
- [RUN-20261213025028-c6e800.md](RUN-20261213025028-c6e800.md) — second live run. Guest probes executed. Direct egress failed closed, but a credential-adjacent path was readable and authorized CONNECT aborted with proxy `req=0`. Isolation was not demonstrated. Cleanup destroyed the owned resources.
- [RUN-20261213030654-720cb6.md](RUN-20261213030654-720cb6.md) — third live run. Docker CONNECT reached the proxy and received `407`. UID fallback did not start because `proxy env --path` is not a valid flag. Isolation was not demonstrated. Cleanup destroyed the owned resources.
- [RUN-20261213031445-48ba28.md](RUN-20261213031445-48ba28.md) — fourth live run. Docker gateway discovery failed, so docker mediation aborted. The UID/iptables guest then passed the positive and negative probes. The harness did not accept the run because no proxy request summary was recorded. Cleanup destroyed the owned resources.
- [RUN-20261213032138-b6ad60.md](RUN-20261213032138-b6ad60.md) — accepted live run. The confined docker guest completed authorized GitHub `GET /user`, failed the credential-access and bypass probes closed, and received proxy-policy denials for an unauthorized destination and `POST /user`. Cleanup destroyed the owned resources.
