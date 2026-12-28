#!/usr/bin/env bash
# ABOUTME: Tests that VMs receive only the dedicated dotfiles deploy key, never personal SSH keys
# Parses the playbook, so reformatting it does not break these checks (CVE-2024-ANSIBLE-001)

set -euo pipefail

PROJECT_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TESTS_FAILED=0

check() {
    local description="$1"
    shift
    if "$@"; then
        echo "✓ $description"
    else
        echo "✗ $description"
        TESTS_FAILED=$((TESTS_FAILED + 1))
    fi
}

# Evaluate a Python expression against the vars and copy tasks of a playbook
playbook_satisfies() {
    python3 - "$PROJECT_ROOT/ansible/$1" "$2" << 'EOF'
import sys

import yaml


def short_names(task):
    """Return the task with module names such as ansible.builtin.copy shortened to copy."""
    return {key.rpartition(".")[2]: value for key, value in task.items()}


with open(sys.argv[1]) as playbook:
    play = yaml.safe_load(playbook)[0]

variables = play["vars"]
tasks = [short_names(task) for task in play["tasks"][0]["block"]]
copies = [task["copy"] for task in tasks if "copy" in task]
copy_tasks = {task["name"]: task["copy"] for task in tasks if "copy" in task}
from_host = [args["src"] for args in copies if "src" in args]
private = copy_tasks.get("Copy dotfiles deploy key (private)", {})
public = copy_tasks.get("Copy dotfiles deploy key (public)", {})
clones = [task["git"]["repo"] for task in tasks if "git" in task]

sys.exit(0 if eval(sys.argv[2]) else 1)
EOF
}

for playbook in playbook.yml playbook-minimal-test.yml; do
    echo "== $playbook"
    check "Only the dotfiles deploy key is copied from the host" \
        playbook_satisfies "$playbook" 'sorted(from_host) == ["{{ dotfiles_deploy_key_pub_src }}", "{{ dotfiles_deploy_key_src }}"]'
    check "Deploy key source is the dedicated key, not a personal one" \
        playbook_satisfies "$playbook" 'variables["dotfiles_deploy_key_src"].endswith("/.ssh/dotfiles_deploy_key") and variables["dotfiles_deploy_key_pub_src"].endswith("/.ssh/dotfiles_deploy_key.pub")'
    check "Private key is readable by the VM user only" \
        playbook_satisfies "$playbook" 'private.get("mode") == "0600" and private.get("owner") == "{{ ansible_user }}"'
    check "Private and public keys are installed as a pair" \
        playbook_satisfies "$playbook" 'private.get("dest") == "{{ ssh_key_path }}" and public.get("dest") == "{{ ssh_pub_key_path }}"'
    check "Dotfiles are cloned with the deploy key's repository URL" \
        playbook_satisfies "$playbook" 'clones == ["{{ dotfiles_repo }}"] and variables["dotfiles_repo"].startswith("git@github.com:")'
done

[ "$TESTS_FAILED" -eq 0 ]
