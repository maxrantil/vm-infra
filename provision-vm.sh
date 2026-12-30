#!/bin/bash
# ABOUTME: One-command VM provisioning script using Terraform and Ansible
# Usage: ./provision-vm.sh <vm-name> <username> [memory] [vcpus] [--test-dotfiles <path>] [--dry-run]

set -e

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m' # No Color

# Test mode: Skip VM creation for testing (set via TEST_MODE=1 environment variable)
TEST_MODE="${TEST_MODE:-0}"

# Parse arguments
DOTFILES_LOCAL_PATH=""
MINIMAL_TEST=0
KEEP_ON_FAILURE=0
ANSIBLE_OPTIONS=()
POSITIONAL_ARGS=()

while [[ $# -gt 0 ]]; do
    case $1 in
        --test-dotfiles)
            if [ -z "${2:-}" ]; then
                echo -e "${RED}[ERROR] --test-dotfiles flag requires a path argument${NC}" >&2
                echo "Usage: $0 <vm-name> <username> [memory] [vcpus] [--test-dotfiles <path>] [--minimal-test] [--dry-run] [--keep-on-failure] [--overwrite-dotfiles]" >&2
                exit 1
            fi
            DOTFILES_LOCAL_PATH="$2"
            shift 2
            ;;
        --minimal-test)
            MINIMAL_TEST=1
            shift
            ;;
        --dry-run)
            TEST_MODE=1
            shift
            ;;
        --keep-on-failure)
            KEEP_ON_FAILURE=1
            shift
            ;;
        --overwrite-dotfiles)
            ANSIBLE_OPTIONS+=(-e dotfiles_overwrite=true)
            shift
            ;;
        -*)
            echo -e "${RED}[ERROR] Unknown flag: $1${NC}" >&2
            echo "Usage: $0 <vm-name> <username> [memory] [vcpus] [--test-dotfiles <path>] [--minimal-test] [--dry-run] [--keep-on-failure] [--overwrite-dotfiles]" >&2
            exit 1
            ;;
        *)
            POSITIONAL_ARGS+=("$1")
            shift
            ;;
    esac
done

# Restore positional args
set -- "${POSITIONAL_ARGS[@]}"

# Require VM name and username
if [ -z "${1:-}" ]; then
    echo -e "${RED}[ERROR] Missing required argument: vm-name${NC}" >&2
    echo "Usage: $0 <vm-name> <username> [memory] [vcpus] [--test-dotfiles <path>] [--minimal-test] [--dry-run] [--keep-on-failure] [--overwrite-dotfiles]" >&2
    echo "" >&2
    echo "Example: $0 work-vm developer 4096 2" >&2
    exit 1
fi

if [ -z "${2:-}" ]; then
    echo -e "${RED}[ERROR] Missing required argument: username${NC}" >&2
    echo "Usage: $0 <vm-name> <username> [memory] [vcpus] [--test-dotfiles <path>] [--minimal-test] [--dry-run] [--keep-on-failure] [--overwrite-dotfiles]" >&2
    echo "" >&2
    echo "Example: $0 work-vm developer 4096 2" >&2
    exit 1
fi

# Detect old usage format (backward compatibility)
if [[ "${2:-}" =~ ^[0-9]+$ ]]; then
    echo -e "${RED}[ERROR] Invalid usage detected. The signature has changed to include username.${NC}" >&2
    echo "" >&2
    echo "Old format: $0 $1 $2 ${3:-2}" >&2
    echo "New format: $0 <vm-name> <username> [memory] [vcpus]" >&2
    echo "" >&2
    echo "Example: $0 $1 developer $2 ${3:-2}" >&2
    echo "" >&2
    echo "The username will be created in the VM and used for SSH access." >&2
    exit 1
fi

# Assign values
VM_NAME="$1"
VM_USERNAME="$2"
MEMORY="${3:-4096}"
VCPUS="${4:-2}"

# Select playbook based on --minimal-test flag
if [ "$MINIMAL_TEST" = "1" ]; then
    PLAYBOOK="playbook-minimal-test.yml"
else
    PLAYBOOK="playbook.yml"
fi

# Directories
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TERRAFORM_DIR="$SCRIPT_DIR/terraform"
ANSIBLE_DIR="$SCRIPT_DIR/ansible"

# Source validation library
if [[ ! -f "$SCRIPT_DIR/lib/validation.sh" ]]; then
    echo -e "${RED}[ERROR] Required library not found: lib/validation.sh${NC}" >&2
    echo "Ensure lib/validation.sh exists in the project directory" >&2
    exit 1
fi

# shellcheck source=lib/validation.sh
source "$SCRIPT_DIR/lib/validation.sh"

# Validate username
validate_username "$VM_USERNAME"

# SEC-007: Rollback mechanism on failure (CVSS 5.0)
VM_CREATED=false

# Rollback may only destroy a VM that this run created. A VM that was already
# there can hold user data, so assume it exists until its state proves otherwise.
VM_EXISTED=true

# Unreadable state counts as existing, so that rollback never destroys on doubt
vm_exists_in_state() {
    local state
    state=$(terraform state pull 2> /dev/null) || return 0
    grep -qE '"type": *"libvirt_(domain|volume)"' <<< "$state"
}

cleanup_on_failure() {
    local exit_code=$?
    if [ $exit_code -ne 0 ] && [ "$VM_CREATED" = true ]; then
        if [ "$VM_EXISTED" = true ]; then
            echo "" >&2
            echo -e "${YELLOW}[INFO] Provisioning failed, keeping VM '$VM_NAME' because it existed before this run${NC}" >&2
            echo -e "${YELLOW}       VM accessible at: ssh -i ~/.ssh/vm_key $VM_USERNAME@$VM_IP${NC}" >&2
            echo -e "${YELLOW}       To destroy it: ./destroy-vm.sh $VM_NAME${NC}" >&2
        elif [ "$KEEP_ON_FAILURE" = 1 ]; then
            echo "" >&2
            echo -e "${YELLOW}[INFO] Provisioning failed but --keep-on-failure set, preserving VM${NC}" >&2
            echo -e "${YELLOW}       VM accessible at: ssh -i ~/.ssh/vm_key $VM_USERNAME@$VM_IP${NC}" >&2
            echo -e "${YELLOW}       To destroy later: ./destroy-vm.sh $VM_NAME${NC}" >&2
        else
            echo "" >&2
            echo -e "${YELLOW}[WARNING] Provisioning failed, cleaning up VM...${NC}" >&2
            cd "$TERRAFORM_DIR" && terraform destroy -auto-approve "${TERRAFORM_VARS[@]}" 2> /dev/null || true
            echo -e "${GREEN}[CLEANUP] VM resources destroyed${NC}" >&2
        fi
    fi
}

trap cleanup_on_failure EXIT

# Validation functions are now sourced from lib/validation.sh (Issue #38)

# Validate and prepare dotfiles path if provided
if [ -n "$DOTFILES_LOCAL_PATH" ]; then
    echo -e "${YELLOW}Validating local dotfiles path...${NC}"
    DOTFILES_LOCAL_PATH=$(validate_and_prepare_dotfiles_path "$DOTFILES_LOCAL_PATH")
    echo -e "${GREEN}[OK] Using local dotfiles: $DOTFILES_LOCAL_PATH${NC}"
    echo ""
fi

# Display configuration
echo -e "${GREEN}========================================${NC}"
echo -e "${GREEN}  VM Provisioning Script${NC}"
echo -e "${GREEN}========================================${NC}"
echo ""
echo "VM Name: $VM_NAME"
echo "Username: $VM_USERNAME"
echo "Memory: ${MEMORY}MB"
echo "vCPUs: $VCPUS"
if [ -n "$DOTFILES_LOCAL_PATH" ]; then
    echo "Dotfiles: $DOTFILES_LOCAL_PATH (local)"
else
    echo "Dotfiles: GitHub (default)"
fi
echo ""

# Exit early in test mode or dry-run (after validation but before VM creation)
if [ "$TEST_MODE" = "1" ]; then
    echo -e "${YELLOW}[DRY RUN] Validation complete, skipping VM creation${NC}"
    exit 0
fi

# Check prerequisites
echo -e "${YELLOW}Checking prerequisites...${NC}"

# Validate SSH directory permissions
validate_ssh_directory_permissions

# Check for required SSH keys
if [ ! -f "$HOME/.ssh/vm_key" ]; then
    echo -e "${RED}[ERROR] VM access key not found${NC}" >&2
    echo "" >&2
    echo "Generate with:" >&2
    echo "  ssh-keygen -t ed25519 -f ~/.ssh/vm_key -C 'vm-access'" >&2
    exit 1
fi

if [ ! -f "$HOME/.ssh/id_ed25519" ]; then
    echo -e "${RED}[ERROR] GitHub key not found${NC}" >&2
    echo "" >&2
    echo "Generate with:" >&2
    echo "  ssh-keygen -t ed25519 -f ~/.ssh/id_ed25519 -C 'your-email@example.com'" >&2
    exit 1
fi

# Validate VM key security
validate_private_key_permissions "$HOME/.ssh/vm_key" "VM key"
validate_key_content "$HOME/.ssh/vm_key" "VM key"
validate_public_key_exists "$HOME/.ssh/vm_key" "VM key"

# Validate GitHub key security
validate_private_key_permissions "$HOME/.ssh/id_ed25519" "GitHub key"
validate_key_content "$HOME/.ssh/id_ed25519" "GitHub key"
validate_public_key_exists "$HOME/.ssh/id_ed25519" "GitHub key"

# Check for required tools
for cmd in terraform ansible-playbook virsh ssh; do
    if ! command -v "$cmd" > /dev/null 2>&1; then
        echo -e "${RED}[ERROR] Required tool not found: $cmd${NC}" >&2
        exit 1
    fi
done

echo -e "${GREEN}[OK] Prerequisites verified${NC}"
echo ""

# Pre-flight memory check to prevent VM crashes from memory pressure
echo -e "${YELLOW}Checking available memory...${NC}"

# Get available memory in MB (accounts for buffers/cache)
AVAILABLE_MEM_MB=$(awk '/MemAvailable/ {printf "%.0f", $2/1024}' /proc/meminfo)

# Calculate memory used by running VMs
RUNNING_VM_MEM_MB=0
while IFS= read -r line; do
    # Skip header line
    [[ "$line" =~ ^[[:space:]]*Id ]] && continue
    [[ -z "$line" ]] && continue

    # Extract VM name from running VMs (state must be "running")
    vm_name=$(echo "$line" | awk '{print $2}')
    vm_state=$(echo "$line" | awk '{print $3}')

    if [[ "$vm_state" == "running" && -n "$vm_name" && "$vm_name" != "-" ]]; then
        # Get memory allocation for this VM in KiB, convert to MB
        vm_mem_kib=$(sudo virsh dominfo "$vm_name" 2> /dev/null | awk '/Used memory/ {print $3}')
        if [[ -n "$vm_mem_kib" ]]; then
            vm_mem_mb=$((vm_mem_kib / 1024))
            RUNNING_VM_MEM_MB=$((RUNNING_VM_MEM_MB + vm_mem_mb))
        fi
    fi
done < <(sudo virsh list --all 2> /dev/null)

# Calculate if we have enough memory for the new VM
# We need: requested memory + ~1GB safety buffer for host operations
SAFETY_BUFFER_MB=1024

# Memory available for VMs = Available system memory
# If requested > available, warn the user
if [ "$MEMORY" -gt "$AVAILABLE_MEM_MB" ]; then
    echo -e "${RED}[ERROR] Insufficient memory for VM${NC}" >&2
    echo "" >&2
    echo "Requested VM memory: ${MEMORY}MB" >&2
    echo "Available system memory: ${AVAILABLE_MEM_MB}MB" >&2
    echo "Memory used by running VMs: ${RUNNING_VM_MEM_MB}MB" >&2
    echo "" >&2
    echo "Options:" >&2
    echo "  1. Reduce VM memory: $0 $VM_NAME $VM_USERNAME $((AVAILABLE_MEM_MB - SAFETY_BUFFER_MB)) $VCPUS" >&2
    echo "  2. Stop other VMs: sudo virsh shutdown <vm-name>" >&2
    echo "  3. Close memory-heavy applications on host" >&2
    exit 1
fi

# Warn if we're cutting it close (less than safety buffer remaining)
REMAINING_AFTER_VM=$((AVAILABLE_MEM_MB - MEMORY))
if [ "$REMAINING_AFTER_VM" -lt "$SAFETY_BUFFER_MB" ]; then
    echo -e "${YELLOW}[WARNING] Low memory condition detected${NC}"
    echo "  Requested VM memory: ${MEMORY}MB"
    echo "  Available system memory: ${AVAILABLE_MEM_MB}MB"
    echo "  Memory after VM creation: ${REMAINING_AFTER_VM}MB"
    echo "  Running VMs using: ${RUNNING_VM_MEM_MB}MB"
    echo ""
    echo -e "${YELLOW}  This may cause other VMs to crash due to memory pressure.${NC}"
    echo -e "${YELLOW}  Consider stopping unused VMs or reducing memory allocation.${NC}"
    echo ""
    read -r -p "Continue anyway? [y/N] " response
    if [[ ! "$response" =~ ^[Yy]$ ]]; then
        echo "Aborted."
        exit 1
    fi
fi

echo -e "${GREEN}[OK] Memory check passed (${AVAILABLE_MEM_MB}MB available, ${MEMORY}MB requested)${NC}"
echo ""

# Step 1: Terraform
echo -e "${YELLOW}Step 1: Creating VM with Terraform...${NC}"
cd "$TERRAFORM_DIR"

# Install the providers of the lock file if they are missing or have other versions
if ! terraform validate > /dev/null 2>&1; then
    terraform init -input=false -lockfile=readonly
fi

# Create or select Terraform workspace for this VM (multi-VM support)
# Each VM gets its own workspace with isolated state
echo -e "${YELLOW}Managing Terraform workspace for VM: $VM_NAME${NC}"
if terraform workspace list | grep -q "^\*\?\s*${VM_NAME}$"; then
    echo "Selecting existing workspace: $VM_NAME"
    terraform workspace select "$VM_NAME"
else
    echo "Creating new workspace: $VM_NAME"
    terraform workspace new "$VM_NAME"
fi

if ! vm_exists_in_state; then
    VM_EXISTED=false
fi

# Create VM (BUG-003: Proper quoting for paths with spaces)
TERRAFORM_VARS=(
    -var="vm_name=$VM_NAME"
    -var="vm_username=$VM_USERNAME"
    -var="memory=$MEMORY"
    -var="vcpus=$VCPUS"
)

if [ -n "$DOTFILES_LOCAL_PATH" ]; then
    TERRAFORM_VARS+=(-var="dotfiles_local_path=$DOTFILES_LOCAL_PATH")
fi

if ! terraform apply -auto-approve "${TERRAFORM_VARS[@]}"; then
    echo -e "${RED}[ERROR] Terraform failed to create VM${NC}" >&2
    echo "" >&2
    echo "Check terraform logs above for details" >&2
    exit 1
fi

# Mark VM as created for cleanup trap
VM_CREATED=true

echo -e "${GREEN}[SUCCESS] Terraform apply completed${NC}"

# Get VM IP (with retry)
echo ""
echo -e "${YELLOW}Waiting for VM IP address...${NC}"
for _ in {1..10}; do
    VM_IP=$(terraform output -raw vm_ip 2> /dev/null || echo "pending")
    if [ "$VM_IP" != "pending" ] && [ -n "$VM_IP" ]; then
        break
    fi
    sleep 2
    terraform refresh "${TERRAFORM_VARS[@]}" > /dev/null 2>&1
    terraform apply -auto-approve "${TERRAFORM_VARS[@]}" > /dev/null 2>&1
done

if [ "$VM_IP" = "pending" ] || [ -z "$VM_IP" ]; then
    echo -e "${RED}[ERROR] Failed to obtain VM IP address${NC}" >&2
    echo "" >&2
    echo "Troubleshooting steps:" >&2
    echo "  1. Check VM exists: virsh list --all" >&2
    echo "  2. Check network: virsh net-dhcp-leases default" >&2
    echo "  3. Check terraform state: terraform show" >&2
    exit 1
fi

echo -e "${GREEN}[SUCCESS] VM created with IP: $VM_IP${NC}"
echo ""

# Step 2: Wait for cloud-init
echo -e "${YELLOW}Step 2: Waiting for cloud-init to complete...${NC}"
CLOUD_INIT_SUCCESS=false
for _ in {1..90}; do
    if ssh -i ~/.ssh/vm_key -o StrictHostKeyChecking=no -o ConnectTimeout=2 "$VM_USERNAME@$VM_IP" 'cloud-init status --wait' 2> /dev/null; then
        CLOUD_INIT_SUCCESS=true
        break
    fi
    sleep 2
done

if [ "$CLOUD_INIT_SUCCESS" = false ]; then
    echo -e "${RED}[ERROR] cloud-init did not complete within 180 seconds${NC}" >&2
    echo "" >&2
    echo "VM may still be initializing. Manual steps:" >&2
    echo "  1. Check VM status: ssh -i ~/.ssh/vm_key $VM_USERNAME@$VM_IP 'cloud-init status'" >&2
    echo "  2. View logs: ssh -i ~/.ssh/vm_key $VM_USERNAME@$VM_IP 'cat /var/log/cloud-init.log'" >&2
    echo "  3. Wait and retry: ./provision-vm.sh $VM_NAME $VM_USERNAME $MEMORY $VCPUS" >&2
    exit 1
fi

echo -e "${GREEN}[SUCCESS] Cloud-init completed${NC}"
echo ""

# Step 3: Ansible provisioning
echo -e "${YELLOW}Step 3: Verifying SSH connectivity...${NC}"

# Verify SSH connectivity before Ansible
if ! ssh -i ~/.ssh/vm_key -o StrictHostKeyChecking=no -o ConnectTimeout=5 "$VM_USERNAME@$VM_IP" 'echo ok' > /dev/null 2>&1; then
    echo -e "${RED}[ERROR] Cannot connect to VM at $VM_IP${NC}" >&2
    echo "" >&2
    echo "SSH connectivity test failed. Troubleshooting:" >&2
    echo "  1. Verify VM is running: virsh list" >&2
    echo "  2. Test SSH manually: ssh -i ~/.ssh/vm_key $VM_USERNAME@$VM_IP" >&2
    echo "  3. Check cloud-init: ssh -i ~/.ssh/vm_key $VM_USERNAME@$VM_IP 'cloud-init status'" >&2
    exit 1
fi

echo -e "${GREEN}[SUCCESS] SSH connectivity verified${NC}"
echo ""
echo -e "${YELLOW}Step 4: Provisioning with Ansible...${NC}"
cd "$ANSIBLE_DIR"

# Use --limit to only provision the new VM, not all VMs in inventory
# This prevents failures on other VMs from blocking this provisioning
if ! ansible-playbook -i inventory.ini "$PLAYBOOK" --limit "$VM_IP" "${ANSIBLE_OPTIONS[@]}"; then
    echo "" >&2
    echo -e "${RED}[ERROR] Ansible provisioning failed${NC}" >&2
    echo "" >&2
    echo "VM is accessible but Ansible failed. Check:" >&2
    echo "  1. Ansible logs above for details" >&2
    echo "  2. Manual connection: ssh -i ~/.ssh/vm_key $VM_USERNAME@$VM_IP" >&2
    echo "  3. Retry: cd ansible && ansible-playbook -i inventory.ini $PLAYBOOK --limit $VM_IP" >&2
    exit 1
fi

echo ""
if [ -n "$DOTFILES_LOCAL_PATH" ]; then
    echo "Dotfiles: Installed from local path ($DOTFILES_LOCAL_PATH)"
else
    echo "Dotfiles: Installed from GitHub (using pre-generated deploy key)"
fi

echo ""
echo -e "${GREEN}========================================${NC}"
echo -e "${GREEN}  ✓ VM Provisioning Complete!${NC}"
echo -e "${GREEN}========================================${NC}"
echo ""
echo "VM Name: $VM_NAME"
echo "Username: $VM_USERNAME"
echo "IP Address: $VM_IP"
echo "SSH Access: ssh -i ~/.ssh/vm_key $VM_USERNAME@$VM_IP"
echo ""
echo "Installed:"
echo "  - zsh (with starship prompt)"
echo "  - neovim (with vim-plug)"
echo "  - tmux (with TPM)"
echo "  - dotfiles from github.com/maxrantil/dotfiles"
echo "  - All development tools"
echo ""
