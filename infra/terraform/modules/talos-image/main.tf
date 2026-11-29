terraform {
  required_providers {
    proxmox = {
      source  = "bpg/proxmox"
      version = "~> 0.119"
    }
  }
}

# ---------------------------------------------------------------------------
# Download the Talos nocloud ISO from the Image Factory directly into
# Proxmox storage via the PVE API. This avoids downloading it manually.
#
# Required Talos Image Factory system extensions in the schematic:
#   - siderolabs/qemu-guest-agent (Proxmox VM lifecycle & IP reporting)
#   - siderolabs/drbd             (Piraeus / LINSTOR replicated storage)
#   - siderolabs/amd-ucode        (AMD CPU microcode)
#   - siderolabs/amdgpu           (AMD GPU firmware for iGPU passthrough)
# ---------------------------------------------------------------------------

resource "proxmox_download_file" "this" {
  node_name    = var.pve_node
  content_type = "iso"
  datastore_id = var.pve_iso_datastore # PVE "local" datastore holds ISO/template images

  file_name = "talos-${var.talos_version}-${var.schematic_id}-nocloud-amd64.iso"
  url       = var.talos_image_url
  overwrite = false
}
