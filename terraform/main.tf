# ============================================================
# wazuh-lab — the Wazuh VM on Proxmox (OpenTofu, bpg/proxmox)
# ============================================================
# OpenTofu owns the VM (hardware, disks, cloud-init); Ansible
# (ansible/02_install_wazuh.yml) owns everything inside it.
#
# Settings come from the Ansible host_vars (read with yamldecode):
# main.yml (sizing, versions; committed) merged with local.yml (site:
# addresses, users, storages; gitignored). Token: PROXMOX_VE_API_TOKEN, set by
# ./tf.sh from the ansible-vault file — never stored on disk.
#
# Prerequisite (one-time, root on Proxmox, see README): the Ubuntu
# cloud image as local:import/<ubuntu_image_file>.
# ============================================================

locals {
  hv = "${path.module}/../ansible/host_vars/wazuh_vm"
  cfg = merge(
    yamldecode(file("${local.hv}/main.yml")),
    yamldecode(file("${local.hv}/local.yml")),
  )
  image_file = "ubuntu-24.04-cloudimg-${local.cfg.ubuntu_release}.qcow2"
}

provider "proxmox" {
  endpoint = "https://${local.cfg.proxmox_host}:8006/"
  insecure = true # self-signed Proxmox certificate on the LAN
}

resource "proxmox_virtual_environment_vm" "wazuh" {
  node_name   = local.cfg.proxmox_node
  vm_id       = local.cfg.vm_id
  name        = local.cfg.vm_name
  description = "Wazuh all-in-one (wazuh-lab). Managed by OpenTofu + Ansible."
  tags        = ["wazuh", "wazuh-lab"]

  on_boot = false # runs only for audits
  started = true
  machine = "q35"
  bios    = "seabios"

  operating_system { type = "l26" }
  agent { enabled = false } # no guest agent: Ansible needs only SSH

  cpu {
    cores = local.cfg.vm_cores
    type  = "host"
  }

  memory {
    dedicated = local.cfg.vm_memory_mb
    floating  = 0 # ballooning off: the indexer JVM wants fixed memory
  }

  scsi_hardware = "virtio-scsi-single"
  boot_order    = ["scsi0"]

  # System disk on NVMe: OS, Wazuh, indexer data.
  disk {
    interface    = "scsi0"
    datastore_id = local.cfg.vm_os_storage
    import_from  = "${local.cfg.ubuntu_image_storage}:import/${local.image_file}"
    size         = local.cfg.vm_os_disk_gb
    discard      = "on"
    ssd          = true
    iothread     = true
  }

  # Log disk on the HDD, mounted at /var/ossec/logs by Ansible.
  disk {
    interface    = "scsi1"
    datastore_id = local.cfg.vm_logs_storage
    file_format  = "qcow2"
    size         = local.cfg.vm_logs_disk_gb
    discard      = "on"
    iothread     = true
  }

  network_device {
    bridge = local.cfg.vm_bridge
    model  = "virtio"
  }

  serial_device {}
  vga { type = "serial0" }

  initialization {
    datastore_id = local.cfg.vm_os_storage
    interface    = "ide2"
    upgrade      = false
    ip_config {
      ipv4 {
        address = local.cfg.vm_ip_cidr
        gateway = local.cfg.vm_gateway
      }
    }
    dns { servers = split(" ", local.cfg.vm_nameservers) }
    user_account {
      username = local.cfg.vm_user
      keys     = [trimspace(file(pathexpand("${local.cfg.vm_ssh_key_file}.pub")))]
    }
  }

  lifecycle {
    # Deleting the VM loses all Wazuh data: remove this guard on purpose first.
    prevent_destroy = true
  }
}

output "vm" {
  value = {
    id   = proxmox_virtual_environment_vm.wazuh.vm_id
    name = proxmox_virtual_environment_vm.wazuh.name
    ip   = local.cfg.vm_ip_cidr
  }
  sensitive = true # keep the site address out of logs and CI output
}
