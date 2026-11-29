output "file_id" {
  description = "PVE file ID of the downloaded Talos image (used as VM install media)"
  value       = proxmox_download_file.this.id
}
