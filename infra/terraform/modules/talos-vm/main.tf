terraform {
  required_providers {
    proxmox = {
      source  = "bpg/proxmox"
      version = "~> 0.119"
    }
  }
}

# ---------------------------------------------------------------------------
# Provision one VM per node using for_each. Each VM gets:
#   scsi0 — OS disk (Talos system + ephemeral), blank: the nocloud ISO installs
#           onto it via UnattendedInstallConfig
#   scsi1 — Data disk dedicated to LINSTOR/DRBD, only when data_disk_gb > 0
#           (the control plane has no LINSTOR satellite, so it gets none)
#
# Boot order is disk-first so the installed system boots normally; the ISO is
# only used when scsi0 has no bootable OS yet.
# ---------------------------------------------------------------------------

resource "proxmox_virtual_environment_vm" "talos" {
  for_each = var.nodes

  name      = each.key
  node_name = var.pve_node
  vm_id     = each.value.vmid

  description = "Talos Linux node — managed by Terraform"
  tags        = ["talos", "kubernetes"]

  on_boot = true
  started = true

  machine = each.value.gpu_mapping != null ? "q35" : "pc"
  # virtio-scsi-single is required for per-disk iothreads to take effect.
  scsi_hardware = "virtio-scsi-single"

  boot_order = ["scsi0", "ide2"]

  agent {
    enabled = true # QEMU guest agent installed via Talos extension
    trim    = true
    type    = "virtio"
    timeout = "10s"

    wait_for_ip {
      disabled = true
    }
  }

  cpu {
    cores = each.value.cpu_cores
    type  = var.cpu_type
  }

  memory {
    dedicated = each.value.memory_mb
  }

  # OS disk — blank; the Talos nocloud ISO installs onto /dev/sda.
  disk {
    datastore_id = var.pve_storage_pool
    interface    = "scsi0"
    size         = each.value.os_disk_gb
    discard      = "on"
    iothread     = true
    ssd          = true
    file_format  = "raw"
  }

  # Data disk — dedicated to LINSTOR/DRBD (blank, unformatted). Nodes with
  # data_disk_gb = 0 (the control plane) get no second disk.
  dynamic "disk" {
    for_each = each.value.data_disk_gb > 0 ? [each.value.data_disk_gb] : []
    content {
      datastore_id = var.pve_storage_pool
      interface    = "scsi1"
      size         = disk.value
      discard      = "on"
      iothread     = true
      ssd          = true
      file_format  = "raw"
    }
  }

  # Talos nocloud ISO — install media only, never a writable disk.
  cdrom {
    file_id   = var.image_file_id
    interface = "ide2"
  }

  network_device {
    bridge      = "vmbr0"
    model       = "virtio"
    firewall    = false
    mac_address = each.value.mac_address
  }

  # Optional GPU passthrough via a PVE PCI resource mapping.
  # Only attached to the node whose `gpu_mapping` is set.
  # The mapping includes only the GPU function (function 0)
  dynamic "hostpci" {
    for_each = each.value.gpu_mapping != null ? [1] : []
    content {
      device  = "hostpci0"
      mapping = each.value.gpu_mapping
      pcie    = true
      rombar  = true
      xvga    = false
    }
  }

  # Talos boots from the nocloud image; no cloud-init block needed.
  # Machine config is applied via talosctl after bootstrap.

  operating_system {
    type = "l26" # Linux 6.x kernel
  }

  # Ensure clean shutdown via QEMU guest agent
  stop_on_destroy     = true
  timeout_stop_vm     = 30
  timeout_shutdown_vm = 30
}
