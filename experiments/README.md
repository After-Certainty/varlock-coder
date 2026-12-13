# Experiments

Index of reproducible experiments for varlock-coder.

V0 established the index, numbering convention, and evidence rules. Experiment 001 recorded a successful Varlock proxy exercise in a fresh Coder workspace. That result is compatibility evidence, not isolation. Experiment 002 recorded a confined docker guest that used Varlock mediation without obtaining the underlying credential or bypassing the recorded enforcement boundary. Live run `20261213052411-2fa6e7` is preserved. The fail-closed V2 gate still needs a focused live re-run after the launcher and control-plane corrections.

## Index

| ID | Directory | Milestone | Status | Result |
| --- | --- | --- | --- | --- |
| — | — | V0 | No experiment | Repository foundation only |
| 001 | [001-coder-varlock](001-coder-varlock/README.md) | V1 | Recorded | Proxy `curl` to GitHub succeeded; cleanup completed; isolation not claimed |
| 002 | [002-agent-trust-boundary](002-agent-trust-boundary/README.md) | V2 | In progress | Live run `20261213052411-2fa6e7` completed authorized GitHub access from a confined docker guest; fail-closed and control-plane corrections still need a focused live re-run |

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
