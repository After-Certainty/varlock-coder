# Evidence

Sanitized live evidence belongs in this directory. Do not commit credential values, tokens, private keys, or identity JWTs.

- [RUN-20261214021708-5c5572.md](RUN-20261214021708-5c5572.md) — live confined-guest Cursor Agent run. Pinned Cursor Agent `2026.12.10-bbb5732` completed the authorized GitHub CLI lookup through Varlock, guest `GITHUB_TOKEN` and `CURSOR_API_KEY` remained placeholders, the trusted launcher recorded clean agent and CLI output scans, unauthorized `gh` `POST /user` recorded `cli_denial_reason=blocked-by-varlock-proxy`, the V2 and V3 negative cases still held, and cleanup destroyed the owned resources.

Credential-free checks are not live agent-consumption evidence.
