#!/bin/bash
# ABOUTME: Tests for the provisioning speed properties of the playbook and Ansible config
# Parses the real configuration files instead of matching text, so reformatting does not break them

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

# Evaluate a Python expression against the parsed playbook
playbook_satisfies() {
    python3 - "$PROJECT_ROOT/ansible/playbook.yml" "$1" << 'EOF'
import sys

import yaml


def short_names(task):
    """Return the task with module names such as ansible.builtin.copy shortened to copy."""
    return {key.rpartition(".")[2]: value for key, value in task.items()}


with open(sys.argv[1]) as playbook:
    block = yaml.safe_load(playbook)[0]["tasks"][0]

tasks = [short_names(task) for task in block["block"]]
always = [short_names(task) for task in block["always"]]
names = [task["name"] for task in tasks]
apt = [task["apt"] for task in tasks if "apt" in task]
installs = [args for args in apt if "name" in args]


def position(name):
    return names.index(name) if name in names else -1


def touches_unsafe_io(task, state):
    text = str(task)
    return "vm-infra-unsafe-io" in text and (state in text)


sys.exit(0 if eval(sys.argv[2]) else 1)
EOF
}

pipelining_enabled() {
    local config
    config=$(cd "$PROJECT_ROOT/ansible" && ansible-config dump --only-changed 2> /dev/null)
    grep -qE '^ANSIBLE_PIPELINING\(.*= True' <<< "$config"
}

check "Packages are installed in a single apt transaction" \
    playbook_satisfies 'len(installs) == 1'
check "Single transaction includes LibreWolf and the zsh plugins" \
    playbook_satisfies '{"librewolf", "zsh-autosuggestions", "zsh-syntax-highlighting"} <= set(installs[0]["name"])'
check "Apt cache is refreshed exactly once" \
    playbook_satisfies 'sum(bool(args.get("update_cache")) for args in apt) == 1'
check "LibreWolf key is verified before its repository is added" \
    playbook_satisfies '0 <= position("Verify LibreWolf signing key fingerprint") < position("Add LibreWolf apt repository")'
check "LibreWolf repository is added before the apt cache refresh" \
    playbook_satisfies '0 <= position("Add LibreWolf apt repository") < position("Ensure system is up to date")'
check "dpkg fsync is relaxed before the system upgrade" \
    playbook_satisfies 'any(touches_unsafe_io(task, "force-unsafe-io") for task in tasks[:position("Ensure system is up to date")])'
check "dpkg fsync is restored on success and failure" \
    playbook_satisfies 'any(touches_unsafe_io(task, "absent") for task in always)'
check "Disk flushes are suspended before the system upgrade" \
    playbook_satisfies 'any("barrier=0" in str(task) for task in tasks[:position("Ensure system is up to date")])'
check "Already provisioned VMs keep full disk safety" \
    playbook_satisfies 'all("provisioned.stat.exists" in str(task.get("when")) for task in tasks if touches_unsafe_io(task, "force-unsafe-io") or "barrier=0" in str(task)) and tasks[0].get("register") == "provisioned"'
check "Disk flushes are restored before the final sync" \
    playbook_satisfies '["barrier=1" in str(t) for t in always].index(True) < [t.get("command") == "sync" for t in always].index(True)'
check "Claude Code installs in the background and is awaited" \
    playbook_satisfies 'any(task.get("async") and task.get("poll") == 0 for task in tasks) and any("async_status" in task for task in tasks)'
check "Ansible SSH pipelining is enabled" pipelining_enabled

[ "$TESTS_FAILED" -eq 0 ]
