#!/bin/bash
# ABOUTME: Test cleanup utilities for VM test lifecycle management

# Array to track VMs that need cleanup
CLEANUP_VMS=()

#####################################
# Register a VM for automatic cleanup on script exit
#
# Arguments:
#   $1 - VM name to register for cleanup
#
# Side Effects:
#   - Adds VM to CLEANUP_VMS array
#   - Sets EXIT trap to destroy all registered VMs
#####################################
register_cleanup_on_exit() {
    local vm_name="$1"

    # Add to cleanup array
    CLEANUP_VMS+=("$vm_name")

    # Set trap to cleanup all VMs on exit
    trap cleanup_registered_vms EXIT
}

#####################################
# Cleanup all registered VMs
#
# Called automatically on script exit via trap
# Destroys all VMs in CLEANUP_VMS array
#####################################
cleanup_registered_vms() {
    if [ ${#CLEANUP_VMS[@]} -gt 0 ]; then
        echo ""
        echo "========================================="
        echo "Cleaning up test VMs..."
        echo "========================================="

        for vm in "${CLEANUP_VMS[@]}"; do
            if echo "y" | "$PROJECT_ROOT/destroy-vm.sh" "$vm" > /dev/null 2>&1; then
                echo "✓ Cleaned up VM: $vm"
            else
                echo "⚠ Failed to cleanup VM: $vm (may need manual cleanup)"
            fi
        done
    fi
}

#####################################
# Destroy a test VM and its Terraform workspace
#
# Does nothing if the VM was never provisioned.
# Refuses names without the test- prefix, so it can never destroy a real VM.
#
# Arguments:
#   $1 - VM name (must start with "test-")
#####################################
cleanup_test_vm() {
    local vm_name="$1"

    if [[ "$vm_name" != test-* ]]; then
        echo "✗ Refusing to clean up non-test VM: $vm_name" >&2
        return 1
    fi

    if [ ! -d "$PROJECT_ROOT/terraform/terraform.tfstate.d/$vm_name" ]; then
        return 0
    fi

    if "$PROJECT_ROOT/destroy-vm.sh" "$vm_name" <<< "y" > /dev/null 2>&1; then
        echo "✓ Cleaned up VM: $vm_name"
    else
        echo "⚠ Failed to cleanup VM: $vm_name (may need manual cleanup)" >&2
        return 1
    fi
}

#####################################
# Remove the temporary directory of a test run
#
# Arguments:
#   $1 - Directory created by mktemp -d
#####################################
cleanup_test_artifacts() {
    local artifact_dir="$1"

    if [[ "$artifact_dir" == "${TMPDIR:-/tmp}"/?* && -d "$artifact_dir" ]]; then
        rm -rf "$artifact_dir"
    fi
}

# Export functions
export -f cleanup_test_vm
export -f cleanup_test_artifacts
export -f register_cleanup_on_exit
export -f cleanup_registered_vms
