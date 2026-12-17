#!/usr/bin/env bash
# ============================================================
# wazuh-lab — run OpenTofu with the Proxmox token from ansible-vault
# ============================================================
# Usage: terraform/tf.sh plan | apply | ...
# The secret goes only into this process's environment
# (PROXMOX_VE_API_TOKEN); it is never written or printed.
# ============================================================
set -euo pipefail
cd "$(dirname "$0")"
PY=~/ansible_mac_venv/bin/python
VAULT=../ansible/host_vars/wazuh_vm/vault.yml
TOKEN_ID=$("$PY" -c 'import yaml;print(yaml.safe_load(open("../ansible/host_vars/wazuh_vm/local.yml"))["proxmox_token_id"])')
SECRET=$(~/ansible_mac_venv/bin/ansible-vault view --vault-password-file ../ansible/.vault_pass "$VAULT" \
  | "$PY" -c 'import sys,yaml;print(yaml.safe_load(sys.stdin)["proxmox_token_secret"])')
export PROXMOX_VE_API_TOKEN="${TOKEN_ID}=${SECRET}"
unset SECRET
exec tofu "$@"
