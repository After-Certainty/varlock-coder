# Evidence

Sanitized live evidence belongs in this directory. Do not commit credential values, tokens, private keys, or identity JWTs.

- [RUN-20261214021708-5c5572.md](RUN-20261214021708-5c5572.md) — historical first live confined-guest Cursor Agent run. Pinned Cursor Agent `2026.12.10-bbb5732` produced a sanitized GitHub identity, guest `GITHUB_TOKEN` and `CURSOR_API_KEY` remained placeholders, the trusted launcher recorded clean agent and CLI output scans, unauthorized `gh` `POST /user` recorded `cli_denial_reason=blocked-by-varlock-proxy`, and the V2 and V3 negative cases still held. That run did not require a corroborated `gh` invocation or launcher-private capture copies, so it is preserved and is not the corrected V4 acceptance gate.
- [RUN-20261214030336-e13661.md](RUN-20261214030336-e13661.md) — focused live run of the corrected gate. The trusted launcher recorded `github-agent-tool: login=ksteffe id=43043`, `agent_cli_invocation=gh-api-user`, `agent_cli_result=corroborated`, and `cli_capture_path=launcher`. Guest placeholders, clean trusted-side scans, Varlock denial of unauthorized `gh` `POST /user`, and the V2 and V3 negative cases still held. Cleanup destroyed the owned resources.

Credential-free checks are not live agent-consumption evidence.
