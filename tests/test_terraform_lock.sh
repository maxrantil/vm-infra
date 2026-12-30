#!/bin/bash
# ABOUTME: Tests that every copy of the project uses the Terraform provider versions in the lock file
# Terraform refuses to run while the installed providers differ from the lock file

set -euo pipefail

PROJECT_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
LOCK_FILE="terraform/.terraform.lock.hcl"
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

lock_file_is_committed() {
    git -C "$PROJECT_ROOT" ls-files --error-unmatch "$LOCK_FILE" > /dev/null 2>&1
}

# Resource and data types start with the name of their provider
lock_file_covers_every_provider() {
    local provider
    for provider in $(sed -nE 's/^(resource|data) "([a-z]+)_.*/\2/p' "$PROJECT_ROOT"/terraform/*.tf | sort -u); do
        grep -qE "^provider \"registry.terraform.io/[a-z]+/$provider\"" "$PROJECT_ROOT/$LOCK_FILE" || return 1
    done
}

# The first Terraform command must be the check that installs missing providers
installs_locked_providers_first() {
    local commands
    commands=$(grep -E '^\s*(if )?(! )?(\(cd "\$terraform_dir" && )?terraform |\$\((cd "\$terraform_dir" && )?terraform ' "$PROJECT_ROOT/$1" | grep -v 'state pull\|terraform destroy.*|| true')
    [[ "$(sed -n 1p <<< "$commands")" =~ !.*terraform\ (validate|workspace\ list)\ \> ]] &&
        [[ "$(sed -n 2p <<< "$commands")" == *"terraform init -input=false"* ]]
}

never_upgrades_providers() {
    ! grep -nE 'terraform init.*-upgrade' "$PROJECT_ROOT"/*.sh "$PROJECT_ROOT"/tests/test_rollback*.sh
}

check "Lock file is committed" lock_file_is_committed
check "Lock file covers every provider in use" lock_file_covers_every_provider
check "provision-vm.sh installs the locked providers first" installs_locked_providers_first provision-vm.sh
check "destroy-vm.sh installs the locked providers first" installs_locked_providers_first destroy-vm.sh
check "vm-ssh.sh installs the locked providers first" installs_locked_providers_first vm-ssh.sh
check "Scripts never upgrade providers" never_upgrades_providers

[ "$TESTS_FAILED" -eq 0 ]
