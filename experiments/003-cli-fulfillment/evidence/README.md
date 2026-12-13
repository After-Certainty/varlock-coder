# Evidence

Sanitized live evidence belongs in this directory. Do not commit credential values, tokens, private keys, or identity JWTs.

- [RUN-20261213224922-42db9a.md](RUN-20261213224922-42db9a.md) — first live confined-guest CLI run. Pinned GitHub CLI `2.107.0` completed authorized `gh api user` through Varlock and the V2 negative cases still held. That run discarded the raw `gh` streams and accepted generic HTTP 403 text for the unauthorized CLI call, so it is preserved and is not the tightened scan and denial gate.
- [RUN-20261213234508-bb4a73.md](RUN-20261213234508-bb4a73.md) — focused live run of the tightened gate. The trusted launcher scanned the captured `gh` streams and recorded `cli_output_scan=clean`. Unauthorized `gh` `POST /user` recorded `cli_denial_reason=blocked-by-varlock-proxy`. The V2 negative cases still held, and cleanup destroyed the owned resources.

Credential-free checks are not live CLI fulfillment evidence.
