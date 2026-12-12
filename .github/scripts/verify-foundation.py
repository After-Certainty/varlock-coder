#!/usr/bin/env python3
"""Repository hygiene and documentation checks for the V0 foundation."""

from pathlib import Path
import re
import sys

root = Path(".")
errors = []

required_files = [
    "README.md",
    "AGENTS.md",
    "ROADMAP.md",
    "LICENSE",
    ".gitignore",
    "docs/README.md",
    "docs/architecture.md",
    "experiments/README.md",
    ".github/workflows/ci.yml",
    ".github/scripts/verify-foundation.py",
]
for rel in required_files:
    if not (root / rel).is_file():
        errors.append(f"missing required file: {rel}")

forbidden_paths = [
    "modules",
    "templates",
    "package.json",
    "go.mod",
    "pyproject.toml",
    "requirements.txt",
    "Cargo.toml",
    "experiments/001-coder-varlock",
    "experiments/002-agent-trust-boundary",
    "experiments/003-cli-fulfillment",
    "experiments/004-agent-consumption",
]
for rel in forbidden_paths:
    if (root / rel).exists():
        errors.append(f"V0 must not start later implementation path: {rel}")

license_text = (root / "LICENSE").read_text(encoding="utf-8")
if "Apache License" not in license_text or "Version 2.0, January 2004" not in license_text:
    errors.append("LICENSE is not Apache License 2.0")

required_sections = {
    "README.md": [
        "Motivation",
        "Status",
        "Relationship to related projects",
        "Architectural responsibilities",
        "Current implementation",
        "Documentation",
        "Security limitations",
        "Independent project",
    ],
    "AGENTS.md": [
        "Before implementation",
        "Milestone workflow",
        "Experimental discipline",
        "Evidence",
        "Secrets and identity",
        "Infrastructure and Coder",
    ],
    "ROADMAP.md": [
        "Status values",
        "V0 — Repository foundation",
        "V1 — Varlock operation in a Coder environment",
        "V2 — Agent credential trust boundary",
        "V3 — Ordinary CLI fulfillment",
        "V4 — AI agent consumption",
        "V5 — Runtime Conditions interoperability",
        "V6 — Reusable Coder integration",
        "V7 — Remote proxy and workload identity",
    ],
    "docs/architecture.md": [
        "Responsibility boundaries",
        "Distinct layers",
        "Why installing Varlock beside an unrestricted agent is not isolation",
        "Open questions",
        "Non-claims",
    ],
    "experiments/README.md": [
        "Index",
        "Required experiment record",
        "Evidence rules",
    ],
}
for rel, headings in required_sections.items():
    text = (root / rel).read_text(encoding="utf-8")
    for heading in headings:
        if heading not in text:
            errors.append(f"{rel} missing required section text: {heading}")

roadmap = (root / "ROADMAP.md").read_text(encoding="utf-8")
allowed_statuses = {"PLANNED", "IN PROGRESS", "BLOCKED", "COMPLETE", "DEFERRED"}
for status in re.findall(r"\*\*Status:\*\* `([^`]+)`", roadmap):
    if status not in allowed_statuses:
        errors.append(f"ROADMAP.md uses unsupported status: {status}")
for milestone in ["V0", "V1", "V2", "V3", "V4", "V5", "V6", "V7"]:
    if f"| [{milestone}]" not in roadmap and f"| {milestone} |" not in roadmap:
        if f"[{milestone}](" not in roadmap:
            errors.append(f"ROADMAP.md missing sequence entry for {milestone}")

readme = (root / "README.md").read_text(encoding="utf-8")
for target in ["ROADMAP.md", "AGENTS.md", "docs/architecture.md", "experiments/README.md"]:
    if target not in readme:
        errors.append(f"README.md must link to {target}")

gitignore = (root / ".gitignore").read_text(encoding="utf-8")
for pattern in [
    ".terraform/",
    "*.tfstate",
    "*.tfvars",
    ".env",
    ".env.local",
    "*.pem",
    "*.key",
    "credentials.json",
    "ca-key.pem",
    "experiments/**/runs/",
]:
    if pattern not in gitignore:
        errors.append(f".gitignore missing required pattern: {pattern}")
if "!.env.schema" not in gitignore:
    errors.append(".gitignore must keep .env.schema commitable")

workflow = (root / ".github/workflows/ci.yml").read_text(encoding="utf-8")
if "contents: read" not in workflow:
    errors.append("CI workflow must set permissions.contents: read")
if "persist-credentials: false" not in workflow:
    errors.append("CI workflow must disable persisted checkout credentials")
if re.search(r"uses:\s+actions/checkout@v\d", workflow):
    errors.append("CI workflow must pin actions/checkout to an immutable commit SHA")
if "actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1" not in workflow:
    errors.append("CI workflow checkout pin does not match the reviewed SHA")
secret_expr = "$" + "{{ secrets"
if secret_expr in workflow:
    errors.append("CI workflow must not consume repository or cloud secrets")
if re.search(r"^\s+[A-Z0-9_]*(TOKEN|SECRET|PASSWORD|CREDENTIALS)[A-Z0-9_]*\s*:", workflow, re.M):
    errors.append("CI workflow must not declare credential environment variables")

link_re = re.compile(r"\[[^\]]+\]\(([^)]+)\)")
for md in sorted(root.rglob("*.md")):
    if ".git" in md.parts:
        continue
    text = md.read_text(encoding="utf-8")
    for raw in link_re.findall(text):
        target = raw.split()[0].strip("<>")
        if target.startswith(("http://", "https://", "mailto:")):
            continue
        if target.startswith("#"):
            continue
        path_part = target.split("#", 1)[0]
        if not path_part:
            continue
        resolved = (md.parent / path_part).resolve()
        try:
            resolved.relative_to(root.resolve())
        except ValueError:
            errors.append(f"{md}: relative link escapes repository: {target}")
            continue
        if not resolved.exists():
            errors.append(f"{md}: broken relative link: {target}")

secret_name_re = re.compile(
    r"(^|/)(\.env|\.env\..+|id_rsa|id_ed25519|credentials\.json|.+\.pem|.+\.key|.+\.jwt)$"
)
for path in root.rglob("*"):
    if not path.is_file() or ".git" in path.parts:
        continue
    rel = path.as_posix()
    if secret_name_re.search(rel) and path.name not in {".env.schema", ".env.example"}:
        errors.append(f"refusing committed secret-like path: {rel}")

if errors:
    print("Foundation checks failed:")
    for error in errors:
        print(f"- {error}")
    sys.exit(1)

print("Foundation checks passed.")
