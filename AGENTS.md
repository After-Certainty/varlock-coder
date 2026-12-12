# AGENTS.md

Repository-wide instructions for coding agents and humans implementing varlock-coder.

Read this file and [ROADMAP.md](ROADMAP.md) before changing the repository. [README.md](README.md) is the project entrypoint. [docs/architecture.md](docs/architecture.md) records conceptual architecture, trust boundaries, and open questions. [experiments/README.md](experiments/README.md) is the experiment index.

## Purpose

This repository investigates how Varlock credential mediation can serve AI agents in Coder-provisioned environments, and later whether optional Runtime Conditions demand can drive that fulfillment.

It is not a replacement for Varlock, Coder, or Runtime Conditions. It is not a secrets manager, identity provider, agent framework, universal credential broker, PADE-dependent integration, or managed hosting product.

## Before implementation

1. Read [ROADMAP.md](ROADMAP.md).
2. Identify the current milestone and confirm its status, dependencies, acceptance criteria, required evidence, non-goals, and decision gate.
3. Work on one milestone at a time.
4. Do not start a later milestone because an earlier one looks easy, because code exists, or because CI is green.

V0 is repository foundation only. Do not begin V1 or later implementation in the V0 pull request.

## Milestone workflow

- Start each milestone from the latest merged default branch.
- Create one pull request per milestone.
- Target `main`. Do not stack a milestone pull request on another feature branch unless an operator explicitly asks for that.
- Do not merge pull requests. Do not push commits to `main`. Leave the pull request open for human review.
- Never merge, squash, or push to `main` because CI is green, because a follow-up “should land,” or because a previous pull request targeted the wrong base.
- If CI fails or is still running, fix the branch and update the pull request. Do not bypass failing checks.
- Subsequent milestones must update [ROADMAP.md](ROADMAP.md) and [experiments/README.md](experiments/README.md) with actual outcomes.

## Experimental discipline

- Keep findings reproducible.
- Record actual test evidence. Do not invent results, rewrite historical outcomes, or convert a failed run into a success by editing the original record.
- Distinguish automated tests from live integration evidence. Passing CI is not live Coder, Varlock, agent, or infrastructure acceptance.
- Do not declare a milestone complete solely because code exists or automated tests pass when live acceptance is required.
- Preserve historical experiment results, including failed experiments that provide useful evidence.
- Prefer existing tools and interfaces. Avoid premature abstraction, new protocols, new libraries, and new repositories unless evidence shows they are necessary.
- If existing tools cannot establish a required boundary, record the limitation. Do not weaken acceptance criteria to claim success.
- A completed investigation is not a successful security gate. A recorded isolation failure does not satisfy later milestones that require that boundary.
- Runtime Conditions integration remains optional. Do not introduce a new Runtime Conditions extension without a separate design decision and community discussion.
- PADE, pade-coder, and rc-pade may inform method and later identity lessons. They must not become runtime dependencies, and PADE-specific protocol assumptions must not be copied into this project.

## Evidence

Each implementation milestone should create a numbered experiment directory when it produces experimental work. Follow the required fields in [experiments/README.md](experiments/README.md).

Record:

- question, hypothesis, environment, and version pins
- reproduction instructions
- positive and negative acceptance cases
- sanitized evidence
- actual results, limitations, architectural findings, and recommended next steps

Sanitize evidence before committing it. Do not include credential values, tokens, private keys, identity JWTs, or unredacted secret material.

## Secrets and identity

- Never commit credentials, tokens, private keys, or identity JWTs.
- Never print credential values in logs, chat, evidence, or error messages.
- Do not read or edit gitignored value files such as `.env`, `.env.local`, or `.env.*.local`. Inspect `.env.schema` or redacted Varlock output such as `varlock load --agent` instead.
- Do not `cat` environment files or dump process environments that may contain secrets.
- Prefer disposable or short-lived authority for live tests.
- Treat `VARLOCK_PROXY_TOKEN`, persisted proxy CA private keys, plugin bootstrap secrets, Coder tokens, and workload identity JWTs as credentials.
- Treat output redaction as defense in depth, not credential isolation.
- Do not equate declared operations with enforced authorization.
- Document credential exposure honestly.

## Infrastructure and Coder

- Do not provision, modify, or destroy live infrastructure without explicit operator approval.
- Never modify active Coder templates or production infrastructure without explicit operator approval.
- Prefer isolated, disposable templates and workspaces for experiments.
- Do not use a production workspace or the maintained everyday template as an experiment target unless an operator explicitly approves that exception.
- Workspace lifecycle and cleanup are part of acceptance when a milestone creates live resources.

## Scope control

Do not introduce application frameworks, language dependencies, Terraform infrastructure, reusable modules, or deployment automation merely to populate the repository. Add those only when a milestone’s evidence requires them.

Do not add agent-specific integration to Varlock merely to demonstrate compatibility.

Do not implement speculative upstream Varlock or Cloudflare functionality. Prefer collaboration or an upstream contribution if a missing capability belongs in Varlock itself.

## Pull request contents

A milestone pull request should:

- implement only the current milestone
- update the roadmap and experiment index with actual outcomes
- state what was verified by automation and what still requires live evidence
- avoid claiming interoperability or security properties that have not been demonstrated
- conclude with a summary, decisions or deviations, verification performed, and the recommended next milestone
