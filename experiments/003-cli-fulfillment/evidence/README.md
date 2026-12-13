# Evidence

Sanitized live evidence belongs in this directory. Do not commit credential values, tokens, private keys, or identity JWTs.

- [RUN-20261213224922-42db9a.md](RUN-20261213224922-42db9a.md) — live confined-guest CLI run. Pinned GitHub CLI `2.107.0` completed authorized `gh api user` through Varlock, the V2 negative cases still held, unauthorized `gh` `POST /user` was rejected by proxy policy, and cleanup destroyed the owned resources.

Credential-free checks are not live CLI fulfillment evidence.
