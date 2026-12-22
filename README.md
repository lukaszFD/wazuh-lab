# wazuh-lab

**Self-hosted Wazuh SIEM/XDR on Proxmox, as code.** OpenTofu builds the VM, Ansible installs and hardens
Wazuh, and an acceptance test proves the result. Made for auditing the security of a home lab:
the [Cyber Sentinel](https://github.com/lukaszFD/cyber-sentinel) stack and the computers on the LAN.

- **Rebuildable** — one command from an empty Proxmox to a working Wazuh; re-running changes nothing.
- **Pinned** — Wazuh version and the Ubuntu cloud image (release + SHA256) are fixed; upgrades are deliberate.
- **Least privilege** — a dedicated Proxmox API token that can touch only this VM, its storages and its bridge.
- **No site data in git** — addresses, users, keys and storages live in a gitignored `local.yml`; secrets in ansible-vault.
- **Tested** — 13 read-only checks, run before (baseline) and after every change.

## How it fits together

```mermaid
flowchart LR
  subgraph mac["Control machine"]
    tf["terraform/ (OpenTofu)"]
    an["ansible/"]
    t["tests/test_wazuh.yml"]
    cfg["host_vars/wazuh_vm<br/>main.yml · local.yml · vault.yml"]
  end
  subgraph pve["Proxmox VE"]
    vm["VM wazuh<br/>Ubuntu 24.04"]
    ssd[("fast storage<br/>system + indexer")]
    hdd[("HDD storage<br/>/var/ossec/logs<br/>vulnerability feed")]
  end
  agents["Wazuh agents<br/>(servers, PCs)"]
  cfg --> tf & an & t
  tf -- "Proxmox API (token)" --> vm
  an -- SSH --> vm
  t -- "API, HTTPS, SSH" --> vm
  vm --- ssd & hdd
  agents -- "1514/1515" --> vm
```

| Layer | Tool | Owns |
|---|---|---|
| VM | OpenTofu + [`bpg/proxmox`](https://registry.terraform.io/providers/bpg/proxmox) | hardware, disks, cloud-init (IP, user, SSH key), power state |
| Inside the VM | Ansible | log disk, firewall, Wazuh install, indexer tuning, retention |
| Proof | Ansible (`tests/`) | Proxmox config, ports, services, versions, disks, cluster health, firewall |

## What gets built

| | |
|---|---|
| OS | Ubuntu 24.04 LTS cloud image |
| CPU / RAM | 4 cores (`host`), 8 GB, ballooning off (the indexer JVM wants fixed memory) |
| System disk | 30 GB on fast storage — OS, Wazuh, indexer data |
| Log disk | 100 GB on HDD storage at `/var/ossec/logs` — full alert/archive history (JSON); also the vulnerability feed (`/var/ossec/queue/vd`, `vd_updater`, ~11 GB and as much again during an update), bind-mounted from `/var/ossec/logs/vd-store` — on the 30 GB system disk it filled `/` |
| Wazuh | 4.14.11 all-in-one: indexer, server (manager + Filebeat), dashboard |
| Indexer | heap 4g; alert indices deleted after 30 days (history stays on the HDD); single-node replica settings, so the cluster stays green |
| Firewall | ufw, deny incoming; SSH 22, dashboard 443, agents 1514/1515, API 55000 — only from your LAN |
| Access | SSH with your key only (no passwords); Wazuh passwords generated on the VM |
| Power | not started with Proxmox — run it when you audit |

## Requirements

- Proxmox VE 8.3+ (tested on 9.1) with: a fast storage for VM disks, an HDD storage that may hold VM disks, a dir storage with content `import`, a bridge.
- About 8 GB of free RAM while the VM runs, ~30 GB fast + 100 GB HDD space.
- Control machine: [OpenTofu](https://opentofu.org) ≥ 1.8, Ansible (ansible-core 2.17+, collections `community.general`, `ansible.posix`), Python with PyYAML, an SSH key.

## Quick start

### 1. Proxmox (once, as root)

Replace `<fast-storage>`, `<hdd-storage>` and `<node>` with your values (the same you put in `local.yml`).

```bash
# Role + user + token limited to VM 103, its storages and vmbr0
pveum role add WazuhLab -privs "VM.Allocate VM.Audit VM.Console VM.PowerMgmt VM.Config.CDROM VM.Config.CPU VM.Config.Cloudinit VM.Config.Disk VM.Config.HWType VM.Config.Memory VM.Config.Network VM.Config.Options Datastore.AllocateSpace Datastore.Audit SDN.Use"
pveum user add wazuh-lab@pve --comment "wazuh-lab automation"
for p in /vms/103 /storage/local /storage/<fast-storage> /storage/<hdd-storage> /sdn/zones/localnetwork/vmbr0; do pveum acl modify $p -user wazuh-lab@pve -role WazuhLab; done
pveum user token add wazuh-lab@pve ansible --privsep 0          # note the secret

# Storage content types (needs Sys.Modify, which the token does not get)
pvesm set local --content vztmpl,iso,backup,import
pvesm set <hdd-storage> --content backup,images

# Pinned Ubuntu cloud image as an import volume (checksum verified by Proxmox)
pvesh create /nodes/<node>/storage/local/download-url --content import \
  --filename ubuntu-24.04-cloudimg-release-20261213.qcow2 \
  --url https://cloud-images.ubuntu.com/releases/noble/release-20261213/ubuntu-24.04-server-cloudimg-amd64.img \
  --checksum ce8aacfc51dca2628edf87901336f21d0443bb9961d8523e727f33d76c2c77e2 --checksum-algorithm sha256
```

### 2. Control machine (once)

```bash
cd ansible
cp host_vars/wazuh_vm/local.yml.example host_vars/wazuh_vm/local.yml   # edit: Proxmox, IP, DNS, user, key, storages
openssl rand -base64 32 > .vault_pass && chmod 600 .vault_pass        # keep a copy in a password manager
ansible-vault create host_vars/wazuh_vm/vault.yml                     # proxmox_token_secret: "<secret>"
ansible-playbook tools/check_proxmox_token.yml                        # read-only: token rights + storages
cd ../terraform && tofu init
```

### 3. Build and test

```bash
./deploy.sh                                              # tofu apply (VM), then Ansible (Wazuh) — ~20 min first time
cd ansible && ansible-playbook ../tests/test_wazuh.yml   # expect: RESULT: 13/13 passed
```

## Day to day

| Task | Command |
|---|---|
| Start the VM for an audit / reconcile everything | `./deploy.sh` (OpenTofu starts the VM; Ansible fixes any drift inside) |
| See VM drift without changing anything | `terraform/tf.sh plan` |
| Check the whole setup | `cd ansible && ansible-playbook ../tests/test_wazuh.yml` |
| Stop the VM after an audit | Proxmox UI → Shutdown (or `qm shutdown <vm_id>` on the node) |
| Wazuh admin password | see [Logging in](#logging-in) |

`terraform/tf.sh` runs `tofu` with the token read from ansible-vault into the process environment only — it is never written
to disk or printed. The VM has `prevent_destroy`: deleting it (and all Wazuh data) means removing that guard on purpose.

## Logging in

- **Dashboard:** `https://<vm-ip>` (self-signed certificate), user `admin`.
- **Passwords:** generated by the Wazuh installer and kept only on the VM (`/root/wazuh-install-files.tar`, root, 0600):

  ```bash
  ssh <vm_user>@<vm-ip> "sudo tar -O -xf /root/wazuh-install-files.tar wazuh-install-files/wazuh-passwords.txt"
  ```
- **SSH:** `<vm_user>@<vm-ip>` with the key from `local.yml`; `sudo` without a password. The host key is pinned on first contact
  (`StrictHostKeyChecking=accept-new`); after rebuilding the VM remove the old one with `ssh-keygen -R <vm-ip>`.

## Cyber Sentinel monitoring

The Cyber Sentinel hosts report to this manager as agents `dev_vm`, `uat_vm` and `rpi5-prod`, group `cyber-sentinel`.
The agents were installed by hand (Wazuh 4.14.11, `apt-mark hold`, enrollment password) — see
[lukaszFD/cyber-sentinel#173](https://github.com/lukaszFD/cyber-sentinel/issues/173). What runs on the manager for them is
kept here as copies of the live files; `tests/test_cs_monitoring.yml` checks that they are still equal.

| Copy | Live on the manager | What |
|---|---|---|
| `config/manager/shared/cyber-sentinel/agent.conf` | `/var/ossec/etc/shared/cyber-sentinel/agent.conf` | FIM in real time with diffs for configuration, hashes only for `.env`, keys, certificates, Vault config, `pki-renew.json`, SSH host keys; syscollector every 15 min; SSH and sudo from journald |
| `config/manager/rules/local_rules.xml` | `/var/ossec/etc/rules/local_rules.xml` | 100200 (level 7) stack configuration changed; 100201 (level 12) security-relevant file changed |
| `config/dashboard/cyber-sentinel-after-deploy.ndjson` | dashboard saved objects `cs-*` | dashboard *Cyber Sentinel — after deploy* and three saved searches |

Enrollment password: `/var/ossec/etc/authd.pass` on the manager (`use_password yes` in `ossec.conf`); its value is
`vault_wazuh_enrollment_password` in `host_vars/wazuh_vm/vault.yml`.

Restore after a rebuild (on the VM, from a checkout of this repo copied there):

```bash
sudo /var/ossec/bin/agent_groups -a -g cyber-sentinel -q
sudo install -o wazuh -g wazuh -m 660 config/manager/shared/cyber-sentinel/agent.conf /var/ossec/etc/shared/cyber-sentinel/agent.conf
sudo install -o wazuh -g wazuh -m 660 config/manager/rules/local_rules.xml /var/ossec/etc/rules/local_rules.xml
sudo /var/ossec/bin/wazuh-analysisd -t && sudo systemctl restart wazuh-manager
# dashboard: Dashboard Management → Saved objects → Import → config/dashboard/cyber-sentinel-after-deploy.ndjson (overwrite)
```

After a change in the UI or on the manager, export the live file again so the copy and the test stay right.

## Configuration

All settings are Ansible host_vars of `wazuh_vm`; OpenTofu reads the same YAML.

| File | Content | In git |
|---|---|---|
| `ansible/host_vars/wazuh_vm/main.yml` | sizing, pinned Wazuh and Ubuntu versions, retention, heap | yes |
| `ansible/host_vars/wazuh_vm/local.yml` | your site: Proxmox address/node/storages, VMID, VM IP, gateway, DNS, allowed network, SSH user and key | **no** — from `local.yml.example` |
| `ansible/host_vars/wazuh_vm/vault.yml` | Proxmox token secret (ansible-vault) | **no** — from `vault.yml.example` |
| `ansible/.vault_pass` | vault password | **no** |
| `terraform/*.tfstate` | OpenTofu state (local) | **no** |

## Security model

- The Proxmox token has a custom role on `/vms/<vm_id>`, three storages and one bridge — no `Sys.Modify`, no other VMs.
- Secrets exist only in ansible-vault (token) and on the VM (Wazuh passwords). Playbooks that touch them use `no_log`.
- SSH: key only, host key pinned. Wazuh ports and SSH are reachable only from `wazuh_allowed_net`.
- Wazuh is installed by its official installer for the pinned version; the playbook refuses an installer for any other version.
- The public repo carries no site data; `local.yml.example` uses the documentation range `192.0.2.0/24`.

## Testing

`tests/test_wazuh.yml` is read-only and prints `PASS`/`FAIL` per check, then `RESULT: n/15 passed`:

| Check | What |
|---|---|
| P1–P3 | VM exists and runs; cores, memory, no ballooning, not on boot; disk sizes and storages |
| N1–N3 | dashboard login page 200, Wazuh API 401 (up, needs auth), agent ports 1514/1515 open |
| V1–V9 | services active; Wazuh version; log disk mounted and owned by `wazuh`; indexer green with the set heap; retention policy; ufw active with deny incoming; system-index replica template; vulnerability feed on the HDD and the manager bound to those mounts; system disk below 85% used |

Every change: run the test first (baseline must show the problem), deploy, run it again, deploy once more (must be `changed=0`).

## Versions and upgrades

Bumping Wazuh (`wazuh_major`, `wazuh_version`) or Ubuntu (`ubuntu_release`, `ubuntu_image_sha256`) in `main.yml` is its own change,
tested like any other. The installer is only run on a VM without Wazuh; upgrading an existing installation is not automated yet.

## Layout

```
LICENSE                      MIT
deploy.sh                    tofu apply + ansible-playbook site.yml
terraform/                   main.tf (VM), versions.tf (pinned provider), tf.sh (token from vault)
ansible/
  02_install_wazuh.yml       everything inside the VM
  site.yml                   entry point
  hosts.ini                  inventory (no site data)
  host_vars/wazuh_vm/        main.yml, local.yml.example, vault.yml.example
  tools/check_proxmox_token.yml
tests/test_wazuh.yml         acceptance test
tests/test_cs_monitoring.yml live Cyber Sentinel rules / group config / dashboard equal the copies
config/manager/              copies: local_rules.xml, shared/cyber-sentinel/agent.conf
config/dashboard/            copy: Cyber Sentinel dashboard (saved objects, ndjson)
```

## Roadmap

- Wazuh agents for the LAN computers (Cyber Sentinel hosts: done by hand, see Cyber Sentinel monitoring)
- Wazuh passwords moved into ansible-vault
- CI: `tofu validate`, `ansible-lint`, secret scan
- Automated Wazuh upgrades

## License

[MIT](LICENSE). Wazuh itself is licensed separately by its authors (GPLv2); this repository only automates its installation.
