# VM Infrastructure

Automated Ubuntu VM provisioning using Terraform (libvirt) and Ansible.

## Overview

This infrastructure automates the setup of Ubuntu 24.04 VMs with:

- Core development tools (zsh, neovim, tmux, git, etc.)
- Starship prompt and git-delta
- Personal dotfiles from [maxrantil/dotfiles](https://github.com/maxrantil/dotfiles)
- Tmux Plugin Manager (TPM) and vim-plug

## Architecture & Patterns

For detailed information about the project's architectural patterns, see:

- **[docs/ARCHITECTURE.md](docs/ARCHITECTURE.md)** - Comprehensive guide to implementing optional features
  - Optional feature pattern (demonstrated by `--test-dotfiles`)
  - Security validation approach with CVE mitigations
  - Testing strategy (TDD workflow with 69 automated tests)
  - Complete implementation checklist for new features

This document serves as a template for implementing similar features like `--test-ansible`, `--test-configs`, or any feature that modifies provisioning behavior while maintaining security and backward compatibility.

## Prerequisites

- **libvirt/KVM** - Virtualization
- **Terraform** - Infrastructure provisioning
- **Ansible** - Configuration management
- **SSH keys**:
  - `vm_key` - For SSH access to VMs
  - **Deploy key** - Dedicated GitHub key for the dotfiles repository (see Deploy Key Setup)

## Quick Start

### One-Command Provisioning

```bash
# Clone the repository
git clone https://github.com/maxrantil/vm-infra.git
cd vm-infra

# Generate VM access key (if needed)
ssh-keygen -t ed25519 -f ~/.ssh/vm_key -C "vm-access"

# Provision a VM
./provision-vm.sh my-vm-name developer

# Or with custom resources
./provision-vm.sh my-vm developer 8192 4  # VM name, username, 8GB RAM, 4 vCPUs
```

### Multi-VM Provisioning

Provision and manage multiple VMs in the same environment:

```bash
# Provision multiple VMs
./provision-vm.sh web-vm developer 4096 2
./provision-vm.sh db-vm developer 8192 4
./provision-vm.sh cache-vm developer 2048 1

# All VMs are now in the shared inventory
cat ansible/inventory.ini

# Run playbook against all VMs
ansible-playbook -i ansible/inventory.ini ansible/playbook.yml

# Or target specific VM
ansible-playbook -i ansible/inventory.ini ansible/playbook.yml --limit web-vm

# Destroy individual VMs (others remain)
./destroy-vm.sh web-vm
```

**How it works**: Each VM writes to its own inventory fragment (`ansible/inventory.d/${vm_name}.ini`), which are merged into `ansible/inventory.ini` automatically. Destroying a VM removes its fragment and regenerates the inventory.

That's it! The script will:

1. Create the VM with Terraform
2. Wait for cloud-init to complete
3. Run Ansible playbook
4. Display SSH connection info

### Destroy a VM

```bash
./destroy-vm.sh my-vm-name
```

## Manual Setup

### 1. Install Dependencies

```bash
# Arch Linux
sudo pacman -S terraform ansible libvirt qemu-base

# Ubuntu/Debian
sudo apt install terraform ansible libvirt-daemon-system qemu-kvm
```

### 2. Generate SSH Keys

```bash
# VM access key
ssh-keygen -t ed25519 -f ~/.ssh/vm_key -C "vm-access"

# Deploy key for the dotfiles repository
# Add the .pub file to GitHub once, see "Deploy Key Setup" below
ssh-keygen -t ed25519 -f ~/.ssh/dotfiles_deploy_key -N "" -C "dotfiles-deploy"
```

### 3. Create a VM

```bash
cd terraform
terraform init
# Each VM has its own workspace. In the workspace of another VM, apply would replace that VM
terraform workspace select -or-create my-vm &&
    terraform apply -var="vm_name=my-vm" -var="vm_username=developer"
```

The VM IP will be output and automatically added to `ansible/inventory.ini`.

### 4. Provision with Ansible

```bash
cd ../ansible
ansible-playbook -i inventory.ini playbook.yml
```

## Configuration

### Terraform Variables

Create `terraform/terraform.tfvars` (gitignored):

```hcl
vm_name = "dev-vm"
memory = 4096          # MB
vcpus = 2
disk_size = 21474836480  # 20GB in bytes, new VMs only

# Optional: override SSH key
# ssh_public_key_file = "~/.ssh/custom_key.pub"
```

To grow the disk of an existing VM, see
[Growing a VM Disk](docs/MULTI-VM-WORKFLOW.md#growing-a-vm-disk).

### Cloud-init

Customize `cloud-init/user-data.yaml` for:

- User configuration
- Package installation
- Timezone settings

### Ansible Playbook

The playbook (`ansible/playbook.yml`) installs:

- Core packages (git, curl, build-essential, python3)
- CLI tools (fzf, bat, ripgrep, fd-find, jq, tree, htop)
- Development tools (neovim, zsh, tmux, starship, git-delta)
- Your dotfiles and configurations

#### Customizing Ansible Variables

All paths in the Ansible playbook are configurable via variables. Override defaults in `ansible/group_vars/all.yml` (uncomment and modify variables as needed):

```yaml
---
# Use your own dotfiles repository
dotfiles_repo: "git@github.com:your-username/dotfiles.git"

# Change dotfiles location
dotfiles_dir: "{{ user_home }}/.config/dotfiles"

# Customize SSH key paths
ssh_key_path: "{{ user_home }}/.ssh/custom_key"
ssh_pub_key_path: "{{ user_home }}/.ssh/custom_key.pub"
```

**Available variables** (from `playbook.yml` defaults):

- `user_home` - User home directory (computed from `ansible_user`)
- `ssh_key_path` - SSH private key destination on VM
- `ssh_pub_key_path` - SSH public key destination on VM
- `ssh_dir` - SSH directory path (for known_hosts and config files)
- `dotfiles_repo` - Git repository URL for dotfiles
- `dotfiles_dir` - Dotfiles clone destination
- `nvim_undo_dir` - Neovim undo directory
- `nvim_autoload_dir` - Neovim autoload directory
- `tmux_plugins_dir` - Tmux Plugin Manager directory

## Testing Dotfiles Changes

Test local dotfiles changes before pushing to GitHub:

### Quick Test Workflow

```bash
# 1. Make changes in your local dotfiles repo
cd ../dotfiles
# ... make changes to .zshrc, starship config, etc. ...

# 2. Test in fresh VM without committing/pushing
cd ../vm-infra
./provision-vm.sh test-vm testuser --test-dotfiles ../dotfiles

# 3. SSH and validate changes
ssh -i ~/.ssh/vm_key testuser@<VM_IP>
# ... test your changes ...

# 4. Destroy VM when done
./destroy-vm.sh test-vm
```

### Test Mode Features

- ✅ Uses local dotfiles (no git push needed)
- ✅ Needs no GitHub access (dotfiles are copied from your machine)
- ✅ Validates dotfiles directory exists
- ✅ Warns if install.sh missing
- ✅ Converts relative to absolute paths
- ✅ Falls back to GitHub if flag not provided
- ✅ Security validations (symlink detection, shell injection prevention)

### Security Validations

The `--test-dotfiles` flag includes automatic security checks:

- **Terraform Variable Validation**: Enforces absolute paths at infrastructure level (rejects relative paths like `../dotfiles`)
- **Symlink Detection**: Prevents symlink attacks that could redirect to system directories
- **Shell Injection Prevention**: Blocks paths with shell metacharacters (`;`, `|`, `` ` ``, `$()`)
- **install.sh Content Inspection**: Detects dangerous patterns (`rm -rf /`, `curl | bash`, etc.)
- **Git Repository Validation**: Ensures valid .git directory if present

**Note**: Path validation occurs at multiple layers (Terraform → Bash → Ansible) for defense in depth.

### Use Cases

- Testing starship configuration changes
- Validating new shell aliases
- Debugging dotfiles installation issues
- Rapid iteration on complex changes
- Testing PR branches locally

### Examples

```bash
# Test with relative path
./provision-vm.sh test-vm testuser --test-dotfiles ../dotfiles

# Test with absolute path
./provision-vm.sh test-vm testuser --test-dotfiles /home/user/dotfiles

# Test with path containing spaces
./provision-vm.sh test-vm testuser --test-dotfiles "/home/user/my dotfiles"

# Normal provisioning (uses GitHub)
./provision-vm.sh prod-vm developer
```

## Deploy Key Setup

VMs clone the dotfiles repository with a dedicated deploy key. You create it once on your machine, and the playbook copies it to every VM.

- **Limited access** - The key only works for the dotfiles repository
- **Protected account** - Your personal SSH key never leaves your machine
- **Shared by all VMs** - Revoking it on GitHub cuts off every VM at once

### One-Time Setup

1. Create the key:

   ```bash
   ssh-keygen -t ed25519 -f ~/.ssh/dotfiles_deploy_key -N "" -C "dotfiles-deploy"
   cat ~/.ssh/dotfiles_deploy_key.pub
   ```

2. Go to: <https://github.com/maxrantil/dotfiles/settings/keys>
3. Click "Add deploy key" and paste the public key
4. Leave "Allow write access" unchecked, unless you push from VMs

### Key Rotation

1. Delete the old key from the GitHub repository settings
2. Remove `~/.ssh/dotfiles_deploy_key` and its `.pub` file, then repeat the one-time setup
3. Re-run Ansible to replace the key on existing VMs:

   ```bash
   cd ansible
   ansible-playbook -i inventory.ini playbook.yml
   ```

## SSH Access

### Recommended: Use vm-ssh.sh Helper Script

```bash
# Auto-starts VM and connects (one command)
./vm-ssh.sh <vm-name>
```

**Benefits**: Automatic startup, smart IP discovery, SSH verification, helpful error messages.
**Documentation**: See [VM-SSH-HELPER.md](docs/VM-SSH-HELPER.md) for full guide and [VM-QUICK-REFERENCE.md](VM-QUICK-REFERENCE.md) for daily operations.

### Manual SSH Connection

If you prefer manual connection:

```bash
# Replace <username> with the VM's username (specified during provisioning)
ssh -i ~/.ssh/vm_key <username>@<VM_IP>
```

## Directory Structure

```text
vm-infrastructure/
├── terraform/
│   ├── main.tf           # Main Terraform configuration
│   ├── inventory.tpl     # Ansible inventory template
│   └── terraform.tfvars  # Your variables (gitignored)
├── cloud-init/
│   └── user-data.yaml    # Cloud-init configuration
├── ansible/
│   ├── inventory.d/      # Per-VM inventory fragments (generated)
│   ├── playbook.yml      # Main Ansible playbook
│   └── inventory.ini     # Merged inventory (auto-generated)
└── README.md
```

## Library Organization

The project uses a modular library structure for shared functionality:

### lib/validation.sh

Security-hardened validation functions for:

- **SSH key validation**: Directory permissions, key content, keypair completeness
- **Dotfiles security**: Symlink detection (CVE-1), shell injection prevention (CVE-3), TOCTOU protection (SEC-001)
- **install.sh safety**: Malicious pattern detection (CVE-2), permission validation (SEC-005), whitelist validation (SEC-006)
- **Git repository validation**: Repository integrity checks (BUG-006)

**Usage:**

```bash
#!/bin/bash
source "$(dirname "$0")/lib/validation.sh"
validate_dotfiles_path_exists "/path/to/dotfiles"
```

**Documentation**: See [lib/README.md](lib/README.md) for complete function reference and security coverage.

**Testing**: The validation library is validated via `tests/test_local_dotfiles.sh` (69 tests, 100% passing).

## Security Notes

- **Never commit**:
  - Private SSH keys
  - Terraform state files (`*.tfstate`)
  - `terraform.tfvars` if it contains sensitive data
- **Safe to commit**:
  - Public SSH keys
  - Configuration templates
  - Example files

## Destroying VMs

```bash
./destroy-vm.sh my-vm
```

## Error Handling and Rollback

The Ansible playbook includes automatic error handling and rollback mechanisms:

### Automatic Rollback on Failure

If provisioning fails, the playbook automatically attempts to:

- **Remove partially installed packages** (if tracked)
- **Delete dotfiles directory** (if this run created it; an existing one is kept)
- **Display recovery guidance** with clear next steps

The run then exits with an error, and `provision-vm.sh` destroys a VM it created in that run.
Pass `--keep-on-failure` to keep it for debugging. VMs that already existed are never destroyed.

### Recovery Options

When provisioning fails, you have two options:

#### Option 1: Destroy and Recreate (Recommended)

```bash
./destroy-vm.sh <vm-name>
./provision-vm.sh <vm-name> <username>
```

#### Option 2: Fix and Re-run

```bash
# Fix the underlying issue, then:
cd ansible
ansible-playbook -i inventory.ini playbook.yml
```

On a VM that is already in use, the run stops before Ansible changes anything in it when `~/.dotfiles` has uncommitted
changes, unpushed commits or stashes. Commit and push them first, or pass `--overwrite-dotfiles` to `provision-vm.sh`
to replace them (`-e dotfiles_overwrite=true` for `ansible-playbook`).

- Repeated runs with `--test-dotfiles` need the option when your local directory has uncommitted or unpushed work,
  because the VM gets a copy of it
- A directory that is not a git repository also stops the run. The option is enough with `--test-dotfiles`. To clone from
  GitHub, move the directory in the VM aside first
- Untracked files are not checked. A file with the same name in the new version replaces them
- Runs stopped by this check are not recorded in `provisioning.log`

### Provisioning Logs

All provisioning attempts (success or failure) are logged to `provisioning.log` in the ansible directory with timestamps and failure details.

## Integration Tests

The project includes comprehensive integration tests that validate the Ansible playbook's error handling and rollback mechanisms using real VM provisioning.

### Test Coverage

The integration test suite (`tests/test_rollback_integration.sh`) includes 6 tests:

1. **Rescue block executes on package failure** - Verifies rollback when package installation fails
2. **Rescue cleans dotfiles on git clone failure** - Ensures dotfiles directory is removed when cloning fails
3. **Always block logs success** - Confirms `provisioning.log` is created with COMPLETED status on success
4. **Always block logs failure** - Confirms `provisioning.log` is created with FAILED status and error details on failure
5. **Rescue block is idempotent** - Verifies rescue can run multiple times without errors
6. **VM usability after rescue** - Ensures VM remains SSH-accessible and functional after rollback

### Running Tests

#### Full Test Suite

Run all 6 integration tests (estimated runtime: 15-30 minutes):

```bash
cd tests
./test_rollback_integration.sh
```

**Requirements**:

- libvirt/KVM running
- Terraform and Ansible installed
- SSH key at `~/.ssh/vm_key`
- About 5GB of free disk space and 2GB of memory (one VM runs at a time)

**What happens**:

- Provisions real VMs using Terraform
- Runs Ansible playbook with injected failures
- Validates rollback behavior
- Cleans up test VMs automatically (even on Ctrl+C)

#### Isolated Test Execution

Run individual tests for faster iteration:

```bash
# Any test by number (see the list above)
./test_rollback_integration.sh 2

# Several tests in one run
./test_rollback_integration.sh 1 4
```

**Runtime**: 2-5 minutes per isolated test

### Test Patterns

The integration tests use these patterns:

1. **Playbook Mutation** - Injects failures into a private copy of the playbook (e.g., invalid package names, broken git URLs)
2. **Real VM Provisioning** - Creates actual VMs using Terraform to test against real infrastructure
3. **Isolation** - Each VM gets its own Terraform workspace, and the project's playbook and logs are never modified
4. **Cleanup on Exit** - Destroys test VMs even on interruption (Ctrl+C) or failure
5. **Output Validation** - Checks Ansible output, log files, and VM state for expected behavior

### Troubleshooting Test Failures

#### Test VMs Not Cleaning Up

**Symptom**: Test VMs remain after test failure

**Solution**:

```bash
# List test VMs
virsh list --all | grep "test-vm-"

# Manually clean up
sudo virsh destroy test-vm-rescue-pkg-<PID>
sudo virsh undefine test-vm-rescue-pkg-<PID>

# Clean up storage volumes
sudo virsh vol-list default | grep "test-vm-"
sudo virsh vol-delete <volume-name> default
```

#### Tests Timing Out

**Symptom**: Tests hang waiting for cloud-init or SSH

**Cause**: Network issues or slow VM startup

**Solution**:

```bash
# Check VM console
virsh console test-vm-<name>
# Exit console: Ctrl+]

# Check cloud-init status in VM
sudo cloud-init status

# Increase timeout in test (edit test_rollback_integration.sh)
# Change: wait_for_vm_ready "$vm_ip" 180
# To:     wait_for_vm_ready "$vm_ip" 300
```

#### Playbook Not Restored

**Symptom**: `ansible/playbook.yml` contains test mutations after failure

**Cause**: Trap didn't execute or backup file missing

**Solution**:

```bash
# Check for backup file
ls -la /tmp/playbook-backup-*

# Restore manually from git
git checkout ansible/playbook.yml

# Or restore from backup
mv /tmp/playbook-backup-<PID> ansible/playbook.yml
```

#### Insufficient Disk Space

**Symptom**: Terraform fails with volume creation errors

**Cause**: Not enough space for a test VM (they run one at a time)

**Solution**:

```bash
# Check available space
virsh pool-info default

# Free space by removing VMs you no longer need
./destroy-vm.sh <vm-name>
```

### CI/CD Integration

Integration tests are **not** run automatically in CI/CD due to resource requirements (real VMs). Run them manually before major releases or after changes to:

- Ansible playbook structure
- Error handling logic
- Rollback mechanisms
- Logging functionality

## Troubleshooting

### Common Issues

#### 1. libvirt Connection Failed

**Error**:

```text
Error: error connecting to libvirt: Failed to connect socket to '/var/run/libvirt/libvirt-sock'
```

**Cause**: libvirt daemon not running or user lacks permissions

**Solutions**:

```bash
# Start libvirt
sudo systemctl start libvirtd
sudo systemctl enable libvirtd

# Add user to libvirt group
sudo usermod -aG libvirt $USER
newgrp libvirt

# Verify connection
virsh list --all
```

---

#### 2. SSH Key Permission Error

**Error**:

```text
ERROR: SSH key /home/user/.ssh/id_ed25519 has insecure permissions (644)
```

**Cause**: SSH key file permissions too permissive

**Solution**:

```bash
chmod 600 ~/.ssh/id_ed25519
chmod 644 ~/.ssh/id_ed25519.pub
```

---

#### 3. Terraform Provider Not Found

**Error**:

```text
Error: Failed to query available provider packages
```

**Cause**: Terraform providers not installed, or the registry cannot be reached

The scripts install the providers when needed. That takes a network connection the first time, and again
after a `git pull` that changes `terraform/.terraform.lock.hcl`.

**Solution**:

```bash
# Installs the versions in terraform/.terraform.lock.hcl
terraform -chdir=terraform init

# Updates to newer versions: test them, then commit the changed lock file
terraform -chdir=terraform init -upgrade
```

---

#### 4. VM Already Exists

**Error**:

```text
Error: error creating libvirt domain: virError(Code=9, Domain=20)
```

**Cause**: VM with same name already exists

**Solution**:

```bash
# List existing VMs
virsh list --all

# Destroy existing VM
./destroy-vm.sh <vm-name>

# Or manually
virsh destroy <vm-name>
virsh undefine <vm-name>
```

---

#### 5. Ansible Inventory Not Generated

**Error**:

```text
ERROR! Ansible could not read inventory file: ansible/inventory.ini
```

**Cause**: Terraform didn't complete successfully

**Solution**:

```bash
# Check Terraform state
terraform -chdir=terraform show

# Regenerate inventory manually
terraform -chdir=terraform output -raw ansible_inventory > ansible/inventory.ini

# Or re-run provision script
./provision-vm.sh <vm-name> <username>
```

---

#### 6. Cloud-init Timeout

**Symptom**: Ansible hangs waiting for SSH connection

**Cause**: Cloud-init taking too long or failed

**Solution**:

```bash
# Check VM console
virsh console <vm-name>
# Press Ctrl+] to exit console

# Check cloud-init status in VM
virsh console <vm-name>
# After login:
sudo cloud-init status

# View cloud-init logs
sudo cat /var/log/cloud-init.log
```

---

#### 7. Dotfiles Clone Failed

**Error**:

```text
fatal: could not read from remote repository
```

**Cause**: The dotfiles deploy key is missing or not added to GitHub

**Solution**:

1. Show the public key: `cat ~/.ssh/dotfiles_deploy_key.pub`
2. Add it to GitHub: <https://github.com/maxrantil/dotfiles/settings/keys>
3. Re-run Ansible: `ansible-playbook -i ansible/inventory.ini ansible/playbook.yml`

---

#### 8. Disk Space Full

**Error**:

```text
Error: error creating libvirt volume: virError(Code=1, Domain=18)
```

**Cause**: Insufficient disk space in libvirt pool

**Solution**:

```bash
# Check pool space
virsh pool-info default

# Clean up old images. Never delete a base image or a disk that a VM still uses
virsh vol-list default
virsh vol-delete <old-image> default

# Or provision a new VM with a disk of 10GB instead of 20GB
# A disk_size in terraform/terraform.tfvars takes precedence over this
TF_VAR_disk_size=10737418240 ./provision-vm.sh <new-vm-name> <username>
```

---

### Logs and Debugging

**Terraform Logs**:

```bash
# Enable debug logging
TF_LOG=DEBUG terraform -chdir=terraform plan
```

**Ansible Logs**:

```bash
# Verbose output
ansible-playbook -i ansible/inventory.ini ansible/playbook.yml -vvv
```

**VM Console Access**:

```bash
# Connect to VM console
virsh console <vm-name>
# Exit: Ctrl+]
```

**SSH Access**:

```bash
# SSH to VM (after provisioning) - use vm-ssh.sh for automatic username detection
./vm-ssh.sh <vm-name>

# Or manually with username:
ssh <username>@$(virsh domifaddr <vm-name> | awk '/192/ {print $4}' | cut -d/ -f1)
```

---

### Getting Help

If issues persist:

1. Check logs in `terraform/` and `ansible/` directories
2. Verify all prerequisites installed (see Prerequisites section)
3. Open GitHub issue with:
   - Command run
   - Full error output
   - `terraform version`, `ansible --version`, `virsh version`
   - OS and distribution

## Known Issues

### libvirt Provider Cloud-Init Race Condition

**Issue**: The terraform-provider-libvirt has a race condition bug where `libvirt_cloudinit_disk` resources fail with "Storage volume not found" errors when the VM domain tries to reference the cloudinit ISO before it's fully uploaded.

**Error Message**:

```text
Error: can't retrieve volume /var/lib/libvirt/images/<vm-name>-cloudinit.iso;<UUID>:
Storage volume not found: no storage vol with matching key
```

**Upstream Tracking**:

- GitHub Issue: [dmacvicar/terraform-provider-libvirt#973](https://github.com/dmacvicar/terraform-provider-libvirt/issues/973)
- Affected Versions: 0.7.x - 0.8.3 (current)

**Root Cause**: The provider generates random UUID suffixes for cloudinit volumes, but the domain creation races with ISO upload, causing lookup failures.

**Our Workaround**: Manual ISO creation using `genisoimage` bypasses the provider's cloudinit_disk resource entirely:

- `terraform/create-cloudinit-iso.sh` - Generates cloud-init ISO manually
- `terraform/main.tf` - Uses `null_resource` + `libvirt_volume` instead of `libvirt_cloudinit_disk`
- This approach eliminates the race condition and UUID suffix issues

**When to Remove Workaround**: Monitor the upstream issue. When a fix is released (likely > v0.8.3), we can migrate back to native `libvirt_cloudinit_disk` resources.

**Testing**: Our workaround has been validated to work reliably across multiple VM provisions. Cloud-init completes successfully within 30 seconds in normal conditions.

---

## License

MIT
