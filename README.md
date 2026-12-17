# wazuh-lab

Infrastructure as code for a self-hosted **Wazuh** (SIEM/XDR) used to audit the security of
[Cyber Sentinel](https://github.com/lukaszFD/cyber-sentinel) and of the computers on the home LAN.

| Part | Tool | Where |
|---|---|---|
| VM on Proxmox (hardware, disks, cloud-init) | OpenTofu + `bpg/proxmox` | `terraform/` |
| Everything inside the VM (log disk, firewall, Wazuh, tuning) | Ansible | `ansible/` |
| Acceptance test | Ansible | `tests/test_wazuh.yml` |

Settings live in the Ansible host_vars of `wazuh_vm`, and OpenTofu reads the same files:

| File | What | In git |
|---|---|---|
| `main.yml` | sizing, pinned versions | yes |
| `local.yml` | this site: Proxmox address/node/storages, VM IP, DNS, SSH user and key | **no** — copy `local.yml.example` |
| `vault.yml` | Proxmox token secret (ansible-vault) | **no** — template `vault.yml.example` |

## The VM

| | |
|---|---|
| Proxmox | VM `wazuh`, VMID from `local.yml` (default 103) |
| OS | Ubuntu 24.04 cloud image (pinned release + SHA256) |
| CPU / RAM | 4 cores (`host`), 8 GB, no ballooning |
| Disk `scsi0` | 30 GB on the fast storage (`vm_os_storage`) — system, Wazuh, indexer data (alerts kept 30 days) |
| Disk `scsi1` | 100 GB on the big storage (`vm_logs_storage`) — mounted at `/var/ossec/logs` (full alert/archive history) |
| Network | static IP, gateway and DNS from `local.yml` (cloud-init) |
| Wazuh | 4.14.11 all-in-one: indexer, server (manager + filebeat), dashboard |
| Firewall | ufw: deny incoming; 22, 443, 1514, 1515, 55000 only from `wazuh_allowed_net` |
| Start on boot | off — start the VM for an audit |

## One-time setup (root on Proxmox)

Replace `<fast-storage>`, `<hdd-storage>` and `<node>` with your values (the same as in `local.yml`).

```bash
# API token with access only to VM 103, its storages and vmbr0
pveum role add WazuhLab -privs "VM.Allocate VM.Audit VM.Console VM.PowerMgmt VM.Config.CDROM VM.Config.CPU VM.Config.Cloudinit VM.Config.Disk VM.Config.HWType VM.Config.Memory VM.Config.Network VM.Config.Options Datastore.AllocateSpace Datastore.Audit SDN.Use"
pveum user add wazuh-lab@pve --comment "wazuh-lab Ansible"
for p in /vms/103 /storage/local /storage/<fast-storage> /storage/<hdd-storage> /sdn/zones/localnetwork/vmbr0; do pveum acl modify $p -user wazuh-lab@pve -role WazuhLab; done
pveum user token add wazuh-lab@pve ansible --privsep 0

# Storage content types (needs Sys.Modify, so not done by the token)
pvesm set local --content vztmpl,iso,backup,import
pvesm set <hdd-storage> --content backup,images

# Ubuntu cloud image as an import volume (needs Datastore.AllocateTemplate + Sys.Modify)
pvesh create /nodes/<node>/storage/local/download-url --content import \
  --filename ubuntu-24.04-cloudimg-release-20261213.qcow2 \
  --url https://cloud-images.ubuntu.com/releases/noble/release-20261213/ubuntu-24.04-server-cloudimg-amd64.img \
  --checksum ce8aacfc51dca2628edf87901336f21d0443bb9961d8523e727f33d76c2c77e2 --checksum-algorithm sha256
```

## One-time setup (Mac)

```bash
brew install opentofu
cd ansible
cp host_vars/wazuh_vm/local.yml.example host_vars/wazuh_vm/local.yml   # then edit: addresses, user, key, storages
openssl rand -base64 32 > .vault_pass && chmod 600 .vault_pass     # keep a copy in a password manager
ansible-vault create host_vars/wazuh_vm/vault.yml                  # proxmox_token_secret: "..."
ansible-playbook tools/check_proxmox_token.yml                     # token + storages, read-only
cd ../terraform && tofu init
```

## Build, test, change

```bash
./deploy.sh                                   # tofu apply (VM) + ansible-playbook site.yml (Wazuh)
terraform/tf.sh plan                          # VM drift / planned changes
cd ansible && ansible-playbook ../tests/test_wazuh.yml   # acceptance test, read-only
```

`terraform/tf.sh` passes the Proxmox token from ansible-vault to OpenTofu through the environment only.
The VM has `prevent_destroy`: deleting it (and all Wazuh data) means removing that guard on purpose.

## Logging in

Dashboard: `https://<vm-ip>` (self-signed certificate), user `admin`. The installer generates all
passwords and keeps them only on the VM:

```bash
ssh <vm_user>@<vm-ip> \
  "sudo tar -O -xf /root/wazuh-install-files.tar wazuh-install-files/wazuh-passwords.txt"
```

## Versions

Wazuh is pinned in `host_vars/wazuh_vm/main.yml` (`wazuh_version`); the playbook refuses an installer
that would install anything else. Ubuntu is pinned by release and SHA256. Bumping either is its own tested change.
