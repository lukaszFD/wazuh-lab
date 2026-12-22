# CLAUDE.md

Guidance for Claude when working in this repository.

## What this is

wazuh-lab is the infrastructure-as-code of a **Wazuh SIEM/XDR** used to audit the security of the
Cyber Sentinel stack (separate repo `lukaszFD/cyber-sentinel`) and of the computers on the home LAN.
It is a separate project: no code, secrets or inventory is shared with Cyber Sentinel.

- Wazuh all-in-one (indexer, server, dashboard) on one Proxmox VM. **OpenTofu** (`terraform/`, provider `bpg/proxmox`) owns the VM; **Ansible** (`ansible/`) owns everything inside it.
- Site values (Proxmox address/node/storages, VMID, VM IP, SSH user/key) live only in `ansible/host_vars/wazuh_vm/local.yml` (gitignored; template `local.yml.example`). Read them from there; never write them into committed files (README, CLAUDE.md, comments, commit messages) — the repo is public.
- The VM runs only when needed (audits), `onboot=0`.

## Layout

- `deploy.sh` — whole build: `terraform/tf.sh apply`, then `ansible-playbook site.yml`.
- `terraform/` — `main.tf` (VM 103, reads `ansible/host_vars/wazuh_vm/main.yml` + `local.yml`), `tf.sh` (runs `tofu` with the token from ansible-vault in the environment). State is local and gitignored; the VM has `prevent_destroy`.
- `ansible/` — run every command from here (`ansible.cfg` sets the inventory and the vault password file).
  - `site.yml` → `02_install_wazuh.yml`: everything inside the VM (disk, ufw, Wazuh, tuning).
  - `hosts.ini` — group `wazuh`, host `wazuh_vm`.
  - `host_vars/wazuh_vm/main.yml` — VM sizing and pinned versions (committed).
  - `host_vars/wazuh_vm/local.yml` — site settings, gitignored. Template: `local.yml.example` (documentation addresses 192.0.2.0/24).
  - `host_vars/wazuh_vm/vault.yml` — ansible-vault, gitignored, never commit or print. Template: `vault.yml.example`.
  - `tools/check_proxmox_token.yml` — read-only check of the API token and storages.
- `tests/test_wazuh.yml` — the acceptance test (Proxmox config, ports, services, mounts, indexer health).
- `config/` — copies of what runs on the manager for the Cyber Sentinel agents (group `cyber-sentinel` agent.conf, `local_rules.xml`, dashboard ndjson). The live files are the source; after a change on the manager export them again. `tests/test_cs_monitoring.yml` checks copy == live. Never put site values (IPs) into them: an export of the index pattern carries the VM address, so it is left out.

## Proxmox access

- API token `proxmox_token_id` (local.yml), role `WazuhLab`, only on `/vms/<vm_id>`, the three storages from local.yml,
  `/sdn/zones/localnetwork/vmbr0`. No `Sys.Modify`: storage config and image download are one-time root steps (README).
- Disks: `scsi0` 30 GB on `vm_os_storage` (fast: system, Wazuh, indexer data); `scsi1` 100 GB on `vm_logs_storage` (HDD)
  mounted at `/var/ossec/logs` (alerts/archives JSON, long history). The vulnerability feed (`/var/ossec/queue/vd`,
  `vd_updater`, ~11 GB, double during updates) is bind-mounted from `/var/ossec/logs/vd-store` on the HDD: it filled the
  system disk once. wazuh-manager has a drop-in `RequiresMountsFor` those paths.
- SSH to the VM: `vm_user` with `vm_ssh_key_file` from local.yml (cloud-init). The key's passphrase is the user's: if `ssh-add -l` is empty, ask the user to load it (`csk`).

## Running

```bash
./deploy.sh
terraform/tf.sh plan
cd ansible && ~/ansible_mac_venv/bin/ansible-playbook ../tests/test_wazuh.yml
```

Claude may build, test and rebuild the Wazuh VM on its own. Deleting VM 103 or its disks: ask first.
Installing Wazuh agents on other machines (Cyber Sentinel prod RPi, the user's computers): the user does it or approves each one.

## Testing — reliable tests before any merge

Nothing is "ready" or "done" until its test passed on the real VM.

1. Define the test first, with concrete pass/fail criteria, in `tests/`.
2. Baseline: run it before the change; it must show the missing feature or the bug.
3. After: deploy, run the same test until it passes; re-run the deploy to prove it is idempotent.
4. Record baseline and final results (summary lines) in the PR's `## Tested` section.

## Conventions

- Pin versions (Wazuh, Ubuntu cloud image + SHA256) in `host_vars/wazuh_vm/main.yml`; a bump is its own change, tested.
- Playbooks stay idempotent (re-runnable).
- Never commit secrets, `.vault_pass`, decrypted vault files, `local.yml` or OpenTofu state. Before every push: `git grep` the tree and the new commits for private addresses, user names and key names.
- Chat with the user in Polish; repo, commits, PRs and docs in English.

## Issues and pull requests

- Work is tracked in GitHub Issues; branch `YYYYMMDD_<english_name>`; PR title `<type>(<area>): <summary>`; body `Closes #N`.
- `main` takes changes only through PRs. Claude commits locally freely; `git push`, tags and releases only when the user allows it, each time. Claude never merges or approves PRs.
