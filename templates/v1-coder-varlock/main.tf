terraform {
  required_version = ">= 1.9"

  required_providers {
    coder = {
      source  = "coder/coder"
      version = "2.20.0"
    }
    google = {
      source  = "hashicorp/google"
      version = "8.12.0"
    }
  }
}

provider "coder" {}

variable "project_id" {
  description = "GCP project for the experiment workspace."
  type        = string
}

variable "workspace_service_account" {
  description = "GCE service account email attached to the experiment VM."
  type        = string

  validation {
    condition     = can(regex("^.+@.+\\.iam\\.gserviceaccount\\.com$", var.workspace_service_account))
    error_message = "workspace_service_account must be a GCP service account email ending in .iam.gserviceaccount.com."
  }
}

variable "enable_public_ip" {
  description = "Attach an ephemeral public IP. Leave false when the selected subnet already has Cloud NAT or equivalent egress."
  type        = bool
  default     = false
}

# Same region helper used by the established GCE-backed Coder path.
module "gcp_region" {
  source  = "registry.coder.com/coder/gcp-region/coder"
  version = "1.0.18"

  regions = ["us", "europe"]
  default = "us-central1-a"
}

provider "google" {
  zone    = module.gcp_region.value
  project = var.project_id
}

data "coder_workspace" "me" {}
data "coder_workspace_owner" "me" {}

resource "google_compute_disk" "root" {
  name  = "coder-${data.coder_workspace.me.id}-root"
  type  = "pd-ssd"
  zone  = module.gcp_region.value
  image = "debian-cloud/debian-12"
  size  = tonumber(data.coder_parameter.boot_disk_size.value)
  lifecycle {
    ignore_changes = [name, image]
  }
}

resource "google_compute_instance" "dev" {
  zone                      = module.gcp_region.value
  count                     = data.coder_workspace.me.start_count
  name                      = "coder-${lower(data.coder_workspace_owner.me.name)}-${lower(data.coder_workspace.me.name)}-v1"
  machine_type              = data.coder_parameter.machine_type.value
  allow_stopping_for_update = true
  network_interface {
    network = "default"
    dynamic "access_config" {
      for_each = var.enable_public_ip ? [1] : []
      content {
        // Ephemeral public IP when explicitly enabled.
      }
    }
  }
  boot_disk {
    auto_delete = false
    source      = google_compute_disk.root.name
  }
  service_account {
    email  = var.workspace_service_account
    scopes = ["cloud-platform"]
  }
  metadata_startup_script = join("\n", [
    "#!/bin/bash\nset -euo pipefail",
    templatefile("${path.module}/scripts/startup.sh.tftpl", {
      linux_user_b64      = base64encode(local.linux_user)
      agent_init_b64      = base64encode(coder_agent.main.init_script)
      varlock_pin_b64     = base64encode(file("${path.module}/scripts/varlock-pin.sh"))
      install_varlock_b64 = base64encode(file("${path.module}/scripts/install-varlock.sh"))
    }),
  ])
}

locals {
  linux_user = lower(substr(data.coder_workspace_owner.me.name, 0, 32))
}

resource "coder_metadata" "workspace_info" {
  count       = data.coder_workspace.me.start_count
  resource_id = google_compute_instance.dev[count.index].id

  item {
    key   = "type"
    value = google_compute_instance.dev[count.index].machine_type
  }
}
