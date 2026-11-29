variable "pve_node" {
  description = "Proxmox VE node name"
  type        = string
}

variable "pve_iso_datastore" {
  description = "PVE datastore that holds ISO/template content (must allow the 'iso' content type)"
  type        = string
  default     = "local"
}

variable "talos_version" {
  description = "Talos Linux version string (e.g. v1.14.5)"
  type        = string
}

variable "talos_image_url" {
  description = "Direct download URL for the Talos nocloud image"
  type        = string
}

variable "schematic_id" {
  description = "Talos Image Factory schematic ID (must include siderolabs/qemu-guest-agent, siderolabs/drbd, siderolabs/amd-ucode, and siderolabs/amdgpu)"
  type        = string
}
