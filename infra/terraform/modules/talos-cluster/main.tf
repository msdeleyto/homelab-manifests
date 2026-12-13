terraform {
  required_providers {
    talos = {
      source  = "siderolabs/talos"
      version = "~> 0.12"
    }
  }
}

locals {
  first_controlplane = sort([for name, node in var.nodes : name if node.controlplane])[0]

  base_kernel_modules = [
    {
      name = "drbd"
      parameters = [
        "usermode_helper=disabled"
      ]
    },
    {
      name = "drbd_transport_tcp"
    }
  ]

  # amdgpu firmware/module is only needed on the node that owns the GPU.
  gpu_kernel_modules = [
    {
      name = "amdgpu"
    }
  ]

  common_patches = { for name, node in var.nodes : name => concat([
    # Static addressing for the primary interface.
    yamlencode({
      apiVersion = "v1alpha1"
      kind       = "LinkConfig"
      name       = "eth0"
      up         = true
      addresses = [
        { address = node.ip }
      ]
      routes = [
        { gateway = var.gateway }
      ]
    }),

    # DRBD modules for Piraeus / LINSTOR replicated storage, plus amdgpu on the
    # node that owns the GPU. Emitted as separate KernelModuleConfig documents.
    join("---\n", [
      for kmod in concat(
        local.base_kernel_modules,
        node.gpu_mapping != null ? local.gpu_kernel_modules : []
        ) : yamlencode(merge(
          {
            apiVersion = "v1alpha1"
            kind       = "KernelModuleConfig"
            name       = kmod.name
          },
          try({ parameters = kmod.parameters }, {}),
      ))
    ]),

    yamlencode({
      apiVersion = "v1alpha1"
      kind       = "UnattendedInstallConfig"
      installer = {
        image = "factory.talos.dev/nocloud-installer/${var.talos_schematic_id}:${var.talos_version}"
      }
      provisioning = {
        diskSelector = {
          match = "disk.dev_path == \"/dev/sda\""
        }
      }
    }),

    # Local-path-provisioner user volume — carved from free space on the
    # system (OS) disk.  Mounted at /var/mnt/local-path-provisioner and
    # used by the Rancher Local Path Provisioner for dynamic PVCs.
    yamlencode({
      apiVersion = "v1alpha1"
      kind       = "UserVolumeConfig"
      name       = "local-path-provisioner"
      provisioning = {
        diskSelector = {
          match = "system_disk"
        }
        minSize = var.local_path_volume_size
        maxSize = var.local_path_volume_size
      }
    }),

    yamlencode({
      apiVersion = "v1alpha1"
      kind       = "HostnameConfig"
      auto       = "off"
      hostname   = node.hostname
    }),

    yamlencode({
      apiVersion = "v1alpha1"
      kind       = "KubeNodeConfig"
      labels     = {
        "topology.kubernetes.io/region" = node.region
        "topology.kubernetes.io/zone"   = node.zone
      }
    })
  ]) }
}

# ---------------------------------------------------------------------------
# Machine secrets — generated once and stored in Terraform state.
# These contain the Talos PKI, etcd encryption key, etc.
# ---------------------------------------------------------------------------
resource "talos_machine_secrets" "this" {}

# ---------------------------------------------------------------------------
# Machine configuration — one per node, templated from patches
# ---------------------------------------------------------------------------
data "talos_machine_configuration" "controlplane" {
  for_each = { for name, node in var.nodes : name => node if node.controlplane }

  cluster_name     = var.cluster_name
  cluster_endpoint = "https://${var.cluster_vip}:6443"
  machine_type     = "controlplane"
  machine_secrets  = talos_machine_secrets.this.machine_secrets

  # Pinned so a provider upgrade (which bumps the embedded Talos SDK) cannot
  # silently regenerate every node's machine configuration.
  talos_version      = var.talos_version
  kubernetes_version = var.kubernetes_version

  config_patches = concat(local.common_patches[each.key], [
    # Control-plane VIP (Talos L2 VIP).
    yamlencode({
      apiVersion = "v1alpha1"
      kind       = "Layer2VIPConfig"
      name       = var.cluster_vip
      link       = "eth0"
    }),

    yamlencode({
      apiVersion = "v1alpha1"
      kind       = "KubeFlannelCNIConfig"
      "$patch"   = "delete"
    }),

    yamlencode({
      apiVersion = "v1alpha1"
      kind       = "KubeProxyConfig"
      enabled    = false
    }),
  ])
}

data "talos_machine_configuration" "worker" {
  for_each = { for name, node in var.nodes : name => node if !node.controlplane }

  cluster_name     = var.cluster_name
  cluster_endpoint = "https://${var.cluster_vip}:6443"
  machine_type     = "worker"
  machine_secrets  = talos_machine_secrets.this.machine_secrets

  # Pinned so a provider upgrade (which bumps the embedded Talos SDK) cannot
  # silently regenerate every node's machine configuration.
  talos_version      = var.talos_version
  kubernetes_version = var.kubernetes_version

  config_patches = local.common_patches[each.key]
}

# Apply configuration to each control plane node
resource "talos_machine_configuration_apply" "controlplane" {
  for_each = { for name, node in var.nodes : name => node if node.controlplane }

  client_configuration        = talos_machine_secrets.this.client_configuration
  machine_configuration_input = data.talos_machine_configuration.controlplane[each.key].machine_configuration
  node                        = var.node_addresses[each.key]
  endpoint                    = var.node_addresses[each.key]
}

resource "talos_machine_configuration_apply" "worker" {
  for_each = { for name, node in var.nodes : name => node if !node.controlplane }

  client_configuration        = talos_machine_secrets.this.client_configuration
  machine_configuration_input = data.talos_machine_configuration.worker[each.key].machine_configuration
  node                        = var.node_addresses[each.key]
  endpoint                    = var.node_addresses[each.key]
}

# ---------------------------------------------------------------------------
# Bootstrap Kubernetes — run once on the first control plane node
# ---------------------------------------------------------------------------
resource "talos_machine_bootstrap" "this" {
  client_configuration = talos_machine_secrets.this.client_configuration
  node                 = var.node_addresses[local.first_controlplane]
  endpoint             = var.node_addresses[local.first_controlplane]

  depends_on = [talos_machine_configuration_apply.controlplane]

  lifecycle {
    # Bootstrap is a one-shot operation: etcd is already initialized, so
    # re-running it against a different node would fail. Ignore node changes
    # caused by renaming/reordering nodes in `var.nodes`.
    ignore_changes = [node, endpoint]
  }
}

# ---------------------------------------------------------------------------
# Extract kubeconfig + talosconfig after bootstrap
# ---------------------------------------------------------------------------
resource "talos_cluster_kubeconfig" "this" {
  client_configuration = talos_machine_secrets.this.client_configuration
  node                 = var.node_addresses[local.first_controlplane]
  endpoint             = var.cluster_vip

  depends_on = [talos_machine_bootstrap.this]
}

data "talos_client_configuration" "this" {
  cluster_name         = var.cluster_name
  client_configuration = talos_machine_secrets.this.client_configuration

  # Sorted so the rendered talosconfig is stable across plans.
  nodes     = [for name in sort(keys(var.node_addresses)) : var.node_addresses[name]]
  endpoints = [var.cluster_vip]
}
