resource "coder_agent" "main" {
  auth = "google-instance-identity"
  arch = "amd64"
  os   = "linux"
}

resource "coder_script" "agents" {
  count              = data.coder_workspace.me.start_count
  agent_id           = coder_agent.main.id
  display_name       = "Install Codex and Grok CLIs"
  run_on_start       = true
  start_blocks_login = false
  timeout            = 1800
  script = join("\n", [
    "#!/bin/bash\nset -euo pipefail",
    file("${path.module}/scripts/install-release.sh"),
    file("${path.module}/scripts/agents-pin.sh"),
    file("${path.module}/scripts/codex-permissions.sh"),
    file("${path.module}/scripts/install-agents.sh"),
    "install_workspace_agents",
  ])
}
