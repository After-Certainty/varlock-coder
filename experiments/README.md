# Experiments

Index of reproducible experiments for varlock-coder.

V0 established the index, numbering convention, and evidence rules. Experiment 001 recorded a successful Varlock proxy exercise in a fresh Coder workspace. That result is compatibility evidence, not isolation. Experiment 002 recorded a confined docker guest that used Varlock mediation without obtaining the underlying credential or bypassing the recorded enforcement boundary. Focused live run `20261213212247-2d4605` demonstrated the corrected fail-closed gate and HTTP 403 control-plane denial. Historical run `20261213052411-2fa6e7` is preserved. Experiment 003 recorded pinned GitHub CLI `2.107.0` fulfillment inside that confined guest. Focused live run `20261213234508-bb4a73` scanned the captured CLI streams on the trusted side, required Varlock's denial prefix for unauthorized `gh` `POST /user`, and kept the V2 negative cases intact. Historical run `20261213224922-42db9a` is preserved. Experiment 004 preserved confined-guest Cursor Agent consumption. Focused live run `20261214030336-e13661` corroborated an authorized `gh api user` invocation and scanned launcher-private copies of the agent and CLI streams. Historical run `20261214021708-5c5572` is preserved. The later relay, FIFO-pin, exact-invocation, and process-observation gate has credential-free regressions and has not been live-reverified.

## Index

| ID | Directory | Milestone | Status | Result |
| --- | --- | --- | --- | --- |
| — | — | V0 | No experiment | Repository foundation only |
| 001 | [001-coder-varlock](001-coder-varlock/README.md) | V1 | Recorded | Proxy `curl` to GitHub succeeded; cleanup completed; isolation not claimed |
| 002 | [002-agent-trust-boundary](002-agent-trust-boundary/README.md) | V2 | Recorded | Focused live run `20261213212247-2d4605` demonstrated confined-guest GitHub mediation, fail-closed launcher setup, and HTTP 403 control-plane denial |
| 003 | [003-cli-fulfillment](003-cli-fulfillment/README.md) | V3 | Recorded | Focused live run `20261213234508-bb4a73` demonstrated confined-guest GitHub CLI `2.107.0` fulfillment, a clean trusted-side CLI output scan, and Varlock denial of unauthorized `gh` `POST /user` |
| 004 | [004-agent-consumption](004-agent-consumption/README.md) | V4 | In progress | Focused live run `20261214030336-e13661` remains preserved. The tightened relay, FIFO-pin, exact-invocation, and process-observation gate has credential-free regressions and awaits live re-verification |

Suggested later directories, created only when the corresponding milestone starts:

```text
experiments/
├── README.md
├── 001-coder-varlock/
├── 002-agent-trust-boundary/
├── 003-cli-fulfillment/
├── 004-agent-consumption/
└── ...
```

Create a numbered directory only when the corresponding milestone starts.

## External reference evidence

These results belong to other repositories. They inform this project. They are not varlock-coder experiment outcomes.

- [runtimeconditions/rc-demos Varlock credential fulfillment](https://github.com/runtimeconditions/rc-demos/tree/main/varlock-credential-fulfillment) ([PR #17](https://github.com/runtimeconditions/rc-demos/pull/17)): a validated Runtime Conditions Profile and an isolated Docker guest exercised Varlock 1.25.0 placeholder substitution against a local HTTPS API. The guest had loopback-only networking. The trusted launcher withheld schema, proxy session configuration, and the Docker socket. That is workload-isolation evidence outside Coder.
- [pade-coder](https://github.com/After-Certainty/pade-coder) GCE-backed workspace patterns and isolated acceptance harnesses: useful Coder lifecycle and evidence discipline. Do not copy PADE modules, bindings, or broker protocol into this repository.
- Varlock published documentation, including [llms.txt](https://varlock.dev/llms.txt), describes current proxy, sandbox, and CLI capabilities. Those pages are upstream capability descriptions, not Coder results.

## Required experiment record

Each experiment should document:

- Question
- Hypothesis
- Environment
- Dependencies and version pins
- Reproduction instructions
- Positive and negative acceptance cases
- Sanitized evidence
- Actual results
- Limitations
- Architectural findings
- Recommended next steps

## Evidence rules

- Preserve failed experiments when they provide useful evidence.
- Do not rewrite a historical run to match a later, stronger result. Add a dated follow-up instead.
- Distinguish automated checks from live integration evidence.
- Do not declare a milestone complete solely because code exists or automated tests pass when live acceptance is required.
- Never commit credentials, tokens, private keys, or identity JWTs.
- Never print credential values in logs or evidence.
- Record version pins, including the released Varlock version under test.
- Keep generated runtime artifacts, local harness state, and secret material out of git. See [../.gitignore](../.gitignore).
