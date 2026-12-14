data "coder_parameter" "machine_type" {
  name         = "machine_type"
  display_name = "GCE machine type"
  description  = "An x86-64 machine type available in the selected zone."
  type         = "string"
  default      = "e2-medium"
  mutable      = true

  validation {
    regex = "^[a-z][a-z0-9-]*$"
    error = "Enter a GCE machine type such as e2-medium."
  }
}

data "coder_parameter" "boot_disk_size" {
  name         = "boot_disk_size"
  display_name = "Boot disk size (GiB)"
  description  = "Persistent Debian boot disk. The disk can grow after creation."
  type         = "number"
  default      = "20"
  mutable      = true

  validation {
    min       = 10
    max       = 65536
    monotonic = "increasing"
  }
}
