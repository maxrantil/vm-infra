#!/bin/bash
# ABOUTME: Tests that base image updates cannot destroy existing VM disks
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

ignores_base_image_changes() {
    vm_disk_block | grep -qE 'ignore_changes\s*=\s*\[.*base_volume_name.*\]'
}

base_image_is_dated() {
    vm_disk_block | grep -qE 'base_volume_name\s*=\s*"ubuntu-22\.04-base-20[0-9]{6}\.qcow2"'
}

docs_never_delete_base_image() {
    ! grep -rnE 'vol-delete +ubuntu-[0-9.]+-base' "$PROJECT_ROOT/docs" "$PROJECT_ROOT/README.md"
}

check "Existing VM disks survive a base image change" ignores_base_image_changes
check "Base image filename carries its release date" base_image_is_dated
check "Docs never instruct deleting a base image" docs_never_delete_base_image

[ "$TESTS_FAILED" -eq 0 ]
