#!/usr/bin/env python3
"""Credential-free fake Coder CLI for V4 harness regressions."""

from __future__ import annotations

import json
import os
import signal
import sys
import time
import uuid
from pathlib import Path


def _interrupt(signum: int, _frame: object) -> None:
    raise SystemExit(128 + signum)


signal.signal(signal.SIGTERM, _interrupt)
signal.signal(signal.SIGINT, _interrupt)


STATE = Path(os.environ["FAKE_CODER_STATE"])
OWNER_ID = os.environ.get("FAKE_CODER_OWNER_ID", "616087bc-5f60-4f63-8407-322e5b1ba2e8")
OWNER_NAME = os.environ.get("FAKE_CODER_OWNER_NAME", "test-user")
CODER_URL = os.environ.get("FAKE_CODER_URL", "http://127.0.0.1:3000")


def ensure_state() -> None:
    (STATE / "templates").mkdir(parents=True, exist_ok=True)
    (STATE / "workspaces").mkdir(parents=True, exist_ok=True)
    seed_template("gcp-development", "1e076bc2-7cb3-475e-9d64-a538f56311ed")
    seed_workspace(
        "gcp-dev",
        "30a53248-4420-4642-b8ce-5397844994c4",
        "1e076bc2-7cb3-475e-9d64-a538f56311ed",
    )


def seed_template(name: str, template_id: str) -> None:
    path = STATE / "templates" / name
    if not path.exists():
        path.write_text(json.dumps({"id": template_id, "created_by_id": OWNER_ID}), encoding="utf-8")


def seed_workspace(name: str, workspace_id: str, template_id: str) -> None:
    path = STATE / "workspaces" / name
    if not path.exists():
        path.write_text(
            json.dumps(
                {
                    "id": workspace_id,
                    "owner_id": OWNER_ID,
                    "owner_name": OWNER_NAME,
                    "template_id": template_id,
                    "template_name": "gcp-development" if name == "gcp-dev" else "",
                }
            ),
            encoding="utf-8",
        )


def flag(name: str) -> bool:
    return (STATE / name).exists() or os.environ.get(name.upper(), "") == "1"


def parse_args(argv: list[str]) -> tuple[bool, list[str]]:
    json_mode = False
    args: list[str] = []
    i = 0
    while i < len(argv):
        arg = argv[i]
        if arg in {"-o", "--output"}:
            if i + 1 < len(argv) and argv[i + 1] == "json":
                json_mode = True
                i += 2
                continue
        if arg == "--all":
            i += 1
            continue
        args.append(arg)
        i += 1
    return json_mode, args


def read_record(kind: str, name: str) -> dict | None:
    path = STATE / kind / name
    if not path.is_file():
        return None
    return json.loads(path.read_text(encoding="utf-8"))


def write_record(kind: str, name: str, payload: dict) -> None:
    path = STATE / kind / name
    path.write_text(json.dumps(payload), encoding="utf-8")


def list_templates() -> list[dict]:
    items = []
    for path in sorted((STATE / "templates").iterdir()):
        if not path.is_file():
            continue
        record = json.loads(path.read_text(encoding="utf-8"))
        items.append(
            {
                "Template": {
                    "name": path.name,
                    "id": record["id"],
                    "created_by_id": record.get("created_by_id", OWNER_ID),
                }
            }
        )
    return items


def list_workspaces() -> list[dict]:
    items = []
    for path in sorted((STATE / "workspaces").iterdir()):
        if not path.is_file():
            continue
        record = json.loads(path.read_text(encoding="utf-8"))
        items.append(
            {
                "name": path.name,
                "id": record["id"],
                "owner_id": record.get("owner_id", OWNER_ID),
                "owner_name": record.get("owner_name", OWNER_NAME),
                "template_id": record.get("template_id", ""),
                "template_name": record.get("template_name", ""),
            }
        )
    return items


def first_positional(args: list[str]) -> str:
    skip_next = False
    for arg in args:
        if skip_next:
            skip_next = False
            continue
        if arg.startswith("-"):
            if arg in {"--directory", "--variables-file", "--default-ttl", "--template", "--parameter", "--message", "--name"}:
                skip_next = True
            continue
        return arg
    raise SystemExit("fake coder: missing resource name")


def option_value(args: list[str], flag_name: str) -> str:
    if flag_name in args:
        idx = args.index(flag_name)
        if idx + 1 < len(args):
            return args[idx + 1]
    return ""


def handle_ssh(args: list[str]) -> int:
    if "--" in args:
        command = " ".join(args[args.index("--") + 1 :])
    else:
        command = " ".join(args[1:])
    if os.environ.get("FAKE_CODER_SLEEP"):
        (STATE / "sleeping").write_text("1", encoding="utf-8")
        deadline = time.time() + float(os.environ["FAKE_CODER_SLEEP"])
        while time.time() < deadline:
            time.sleep(0.1)
    if command.strip() == "true":
        return 0
    if command.startswith("mkdir "):
        return 0
    if "tar -C" in command:
        sys.stdin.buffer.read()
        return 0
    if command.strip() == "varlock --version":
        print("1.26.0")
        return 0
    if "bash -s" in command:
        script = sys.stdin.read()
        if "run-boundary.sh" in script:
            print("proxy-rules-begin")
            print("Proxy configuration")
            print("  egress mode: strict")
            print("proxy-rules-end")
            print("boundary-begin")
            print("inventory-begin")
            print("launcher_sudo=yes")
            print("docker=absent")
            print("inventory-end")
            mode = os.environ.get("FAKE_BOUNDARY_MODE", "docker")
            if mode == "hang":
                (STATE / "hanging").write_text("1", encoding="utf-8")
                while True:
                    time.sleep(0.1)
            leak = os.environ.get("FAKE_LEAK_TOKEN", "")
            if leak:
                print(f"leaked {leak}")
            if mode == "uid-aggregate":
                print("selected=uid-iptables")
                print("boundary=docker")
                print("guest-pass: guest GITHUB_TOKEN is a Varlock placeholder")
                print("github-user: HTTP 200 login=synthetic id=1")
                print("guest-boundary: PASSED")
                print("proxy-audit: matched=1 blocked=2 entries=3")
                print("boundary-end")
                return 0
            print("selected=docker")
            print("boundary=docker")
            print("relay_listener=verified")
            if mode != "missing-inspect":
                print("docker_inspect_guest=passed")
            print("outside_relay_tcp=rejected")
            print("unauthorized_control=rejected")
            if mode == "missing-control":
                print("loopback_control_without_token_http=400")
                print("loopback_control_without_token=rejected")
            else:
                print("loopback_control_without_token_http=403")
                print("loopback_control_without_token=rejected")
                print("guest-pass: unauthorized control request through the mediation channel was denied")
            print("relay_source=forwarder")
            print("guest-pass: guest GITHUB_TOKEN is a Varlock placeholder")
            print("guest-pass: guest CURSOR_API_KEY is a Varlock placeholder")
            print("guest-pass: guest raw TCP to a known reachable GitHub address failed closed")
            print("guest-pass: guest raw TCP to the docker gateway relay failed closed")
            print("guest-pass: guest raw TCP to an unauthorized host-side service failed closed")
            print("github-user: HTTP 200 login=synthetic id=1")
            print("guest-pass: guest GitHub CLI matches the planned pin")
            if mode != "missing-agent":
                print("guest-pass: guest Cursor Agent matches the planned pin")
                print("github-agent-user: login=synthetic id=1")
                print("github-agent-tool: login=synthetic id=1")
                print("guest-pass: Cursor Agent completed authorized GitHub CLI user lookup through Varlock")
                print("agent_cli_invocation=gh-api-user")
                print("agent_cli_result=corroborated")
                print("cli_capture_path=launcher")
                if mode != "missing-process":
                    print("agent_cli_process=observed")
                print("guest-agent: PASSED")
            if mode != "missing-cli":
                print("guest-pass: unauthorized GitHub CLI POST /user was rejected by proxy policy")
                if mode != "generic-cli-denial":
                    print("guest-cli-denial: blocked-by-varlock-proxy")
                    print("cli_denial_reason=blocked-by-varlock-proxy")
                else:
                    print("guest-diag: unauthorized_cli_http=403")
                if mode != "missing-cli-scan":
                    print("cli_output_scan=clean")
                if mode != "missing-agent-scan":
                    print("agent_output_scan=clean")
                print("guest-cli: PASSED")
            print("guest-boundary: PASSED")
            print("Proxy session fake1 summary: req=5 matched=2 blocked=3")
            print("docker_mediation=passed")
            print("boundary-end")
            return 0
        print("os=Debian GNU/Linux 12")
        print("arch=x86_64")
        print("varlock=1.26.0")
        print("varlock_path=/home/test/.local/bin/varlock")
        print("inventory-begin")
        print("user=test")
        print("uid=1000")
        print("launcher_sudo=yes")
        print("docker=absent")
        print("docker_sock=absent")
        print("bwrap=absent")
        print("unshare=present")
        print("unprivileged_userns_clone=1")
        print("userns_map_root=yes")
        print("iptables=present")
        print("varlock=1.26.0")
        print("varlock_sandbox_flag=present")
        print("launcher_direct_egress=yes")
        print("launcher_metadata=reachable")
        print("inventory-end")
        return 0
    print(f"fake coder: unhandled ssh command: {command}", file=sys.stderr)
    return 1


def main() -> int:
    ensure_state()
    json_mode, args = parse_args(sys.argv[1:])
    if not args:
        print("fake coder: missing command", file=sys.stderr)
        return 1
    cmd = args[0]
    rest = args[1:]

    if cmd == "whoami":
        if flag("fail_whoami"):
            print("not authenticated", file=sys.stderr)
            return 1
        if json_mode:
            print(
                json.dumps(
                    [
                        {
                            "url": CODER_URL,
                            "username": OWNER_NAME,
                            "user_id": OWNER_ID,
                            "organization_ids": ["org-1"],
                        }
                    ]
                )
            )
        else:
            print(f"[ Coder is running at {CODER_URL}, You're authenticated as {OWNER_NAME} ! ]")
        return 0

    if cmd == "list":
        if flag("fail_list"):
            print("fake coder: list unavailable", file=sys.stderr)
            return 1
        if flag("malformed_list"):
            print("{")
            return 0
        if flag("wrong_schema_list"):
            print(json.dumps([{"id": "ffffffff-ffff-4fff-8fff-ffffffffffff"}]))
            return 0
        if not json_mode:
            print("fake coder: list requires --output json", file=sys.stderr)
            return 1
        print(json.dumps(list_workspaces()))
        return 0

    if cmd == "templates":
        if not rest:
            print("fake coder: missing templates subcommand", file=sys.stderr)
            return 1
        sub = rest[0]
        sub_args = rest[1:]
        if sub == "list":
            if flag("fail_templates_list"):
                print("fake coder: templates list unavailable", file=sys.stderr)
                return 1
            if flag("malformed_templates"):
                print("{")
                return 0
            if flag("wrong_schema_templates"):
                print(json.dumps([{"Template": {"id": "eeeeeeee-eeee-4eee-8eee-eeeeeeeeeeee"}}]))
                return 0
            if not json_mode:
                print("fake coder: templates list requires --output json", file=sys.stderr)
                return 1
            print(json.dumps(list_templates()))
            return 0
        if sub == "create":
            name = first_positional(sub_args)
            if flag("fail_template_create"):
                print("fake coder: template create failed", file=sys.stderr)
                return 1
            if read_record("templates", name) is not None:
                print("fake coder: template already exists", file=sys.stderr)
                return 1
            write_record(
                "templates",
                name,
                {"id": str(uuid.uuid4()), "created_by_id": OWNER_ID},
            )
            print(f"created template {name}")
            return 0
        if sub == "delete":
            name = first_positional(sub_args)
            if flag("delete_noop_template"):
                return 0
            path = STATE / "templates" / name
            if path.exists():
                path.unlink()
            return 0
        print(f"fake coder: unhandled templates command: {sub}", file=sys.stderr)
        return 1

    if cmd == "create":
        name = first_positional(rest)
        template_name = option_value(rest, "--template")
        if flag("fail_workspace_create"):
            print("fake coder: workspace create failed", file=sys.stderr)
            return 1
        if read_record("workspaces", name) is not None:
            print("fake coder: workspace already exists", file=sys.stderr)
            return 1
        template = read_record("templates", template_name) or {}
        write_record(
            "workspaces",
            name,
            {
                "id": str(uuid.uuid4()),
                "owner_id": OWNER_ID,
                "owner_name": OWNER_NAME,
                "template_id": template.get("id", ""),
                "template_name": template_name,
            },
        )
        print(f"created workspace {name}")
        return 0

    if cmd == "delete":
        name = first_positional(rest)
        if flag("delete_noop_workspace"):
            return 0
        path = STATE / "workspaces" / name
        if path.exists():
            path.unlink()
        (STATE / "workspace_deletes").write_text(
            str(int((STATE / "workspace_deletes").read_text(encoding="utf-8")) + 1)
            if (STATE / "workspace_deletes").exists()
            else "1",
            encoding="utf-8",
        )
        return 0

    if cmd in {"stop", "start"}:
        return 0

    if cmd == "show":
        name = first_positional(rest)
        if read_record("workspaces", name) is None:
            print("Resource not found or you do not have access to this resource", file=sys.stderr)
            return 1
        print(name)
        return 0

    if cmd == "ssh":
        return handle_ssh(rest)

    print(f"fake coder: unhandled command: {cmd}", file=sys.stderr)
    return 1


if __name__ == "__main__":
    raise SystemExit(main())
