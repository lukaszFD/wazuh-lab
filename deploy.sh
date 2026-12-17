#!/usr/bin/env bash
# wazuh-lab — whole build: VM by OpenTofu, then Wazuh by Ansible.
set -euo pipefail
cd "$(dirname "$0")"
terraform/tf.sh apply -input=false -auto-approve
cd ansible && ~/ansible_mac_venv/bin/ansible-playbook site.yml
