#!/bin/bash
# ABOUTME: Tests that base image updates and size mismatches cannot destroy existing VM disks
# Existing disks are copy-on-write overlays: replacing or deleting their base loses data

set -euo pipefail

PROJECT_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
MAIN_TF="$PROJECT_ROOT/terraform/main.tf"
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

vm_disk_block() {
    sed -n '/^resource "libvirt_volume" "vm_disk"/,/^}/p' "$MAIN_TF"
}

# Reads the list without comments, on one line or several
ignores_changes_to() {
    local block
    block="$(vm_disk_block | sed 's/#.*//; s://.*::' | tr '\n\t' '  ' |
        sed -E 's:/\*([^*]|\*+[^*/])*\*+/::g')"
    grep -qE "ignore_changes *= *\[([^]]*[ ,])?$1 *[],]" <<< "$block"
}

base_image_is_dated() {
    grep -qE 'base_volume_name\s*=\s*"ubuntu-22\.04-base-20[0-9]{6}\.qcow2"' <<< "$(vm_disk_block)"
}

docs_never_delete_base_image() {
    ! grep -rnE 'vol-delete +ubuntu-[0-9.]+-base' "$PROJECT_ROOT/docs" "$PROJECT_ROOT/README.md"
}

docs_never_risk_shrinking() {
    ! grep -rn 'virsh blockresize' "$PROJECT_ROOT/docs" "$PROJECT_ROOT/README.md" | grep -v -- '--extend'
}

check "Existing VM disks survive a base image change" ignores_changes_to base_volume_name
check "Existing VM disks survive a size mismatch" ignores_changes_to size
check "Docs never risk shrinking a disk" docs_never_risk_shrinking
check "Base image filename carries its release date" base_image_is_dated
check "Docs never instruct deleting a base image" docs_never_delete_base_image

[ "$TESTS_FAILED" -eq 0 ]
