# ---------------------------------------------------------------------------
# Proxmox VE
# ---------------------------------------------------------------------------
variable "pve_endpoint" {
  description = "Proxmox VE API endpoint (e.g. https://192.168.10.2:8006)"
  type        = string
}

variable "pve_api_token" {
  description = "Proxmox API token (e.g. terraform@pve!terraform=uuid)"
  type        = string
  sensitive   = true
}

variable "pve_node" {
  description = "Proxmox VE node name"
  type        = string
  default     = "pve01"
}

variable "pve_storage_pool" {
  description = "PVE storage pool for VM disks"
  type        = string
  default     = "local-lvm"
}

variable "pve_iso_datastore" {
  description = "PVE datastore holding ISO/template content (must allow the 'iso' content type)"
  type        = string
  default     = "local"
}

variable "cpu_type" {
  description = "QEMU CPU type for VMs. Use 'x86-64-v2-AES' or 'host' on bare-metal PVE. Use 'kvm64' when PVE runs inside a VM."
  type        = string
  default     = "x86-64-v2-AES"
}

# ---------------------------------------------------------------------------
# Talos Image (no re-download if present)
# ---------------------------------------------------------------------------
variable "talos_version" {
  description = "Talos Linux version (e.g. v1.14.5)"
  type        = string
}

variable "talos_schematic_id" {
  description = "Talos Image Factory schematic ID (must include siderolabs/qemu-guest-agent, siderolabs/drbd, siderolabs/amd-ucode, and siderolabs/amdgpu)"
  type        = string
}

# ---------------------------------------------------------------------------
# Cluster — control-plane / worker nodes
# ---------------------------------------------------------------------------
variable "nodes" {
  description = "Map of Talos node definitions for the prod environment."
  type = map(object({
    vmid         = number
    ip           = string
    hostname     = string
    controlplane = bool
    cpu_cores    = number
    memory_mb    = number
    os_disk_gb   = number
    data_disk_gb = optional(number, 0) # LINSTOR/DRBD data disk; 0 = no data disk (control plane)
    mac_address  = string
    region       = string
    zone         = string
    gpu_mapping  = optional(string) # PVE PCI resource mapping name, e.g. "amdgpu"
  }))
}

variable "gateway" {
  description = "Default gateway IP"
  type        = string
  default     = "192.168.10.1"
}

variable "cluster_vip" {
  description = "Kubernetes API endpoint IP (Talos L2 VIP)"
  type        = string
  default     = "192.168.10.80"
}

variable "cluster_name" {
  description = "Talos cluster name"
  type        = string
  default     = "homelab"
}

variable "pve_ssh_key_path" {
  description = "SSH private key used to reach the Proxmox host"
  type        = string
  default     = "~/.ssh/pve.id_ed25519"
}
