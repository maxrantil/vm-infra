#!/bin/bash
# ABOUTME: Tests that failed provisioning destroys only VMs created by the same run
# Runs the real provision-vm.sh in a sandbox with stand-in infrastructure commands

set -euo pipefail

PROJECT_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SANDBOX=$(mktemp -d)
export SANDBOX
trap 'rm -rf "$SANDBOX"' EXIT
TESTS_FAILED=0

mkdir -p "$SANDBOX"/{bin,home/.ssh,project/terraform/.terraform,project/ansible}
cp -R "$PROJECT_ROOT/provision-vm.sh" "$PROJECT_ROOT/lib" "$SANDBOX/project/"
chmod 700 "$SANDBOX/home/.ssh"
ssh-keygen -q -t ed25519 -N '' -f "$SANDBOX/home/.ssh/vm_key"
ssh-keygen -q -t ed25519 -N '' -f "$SANDBOX/home/.ssh/id_ed25519"

cat > "$SANDBOX/bin/terraform" << 'EOF'
#!/bin/bash
echo "$*" >> "$SANDBOX/terraform.log"
case "$1 ${2:-}" in
    "workspace list")
        echo "* default"
        [ "$SCENARIO" = new_workspace ] || echo "  test-vm"
        ;;
    "state pull")
        case "$SCENARIO" in
            existing_vm) echo '{"resources": [{"type": "libvirt_domain", "name": "vm"}]}' ;;
            leftover_disk) echo '{"resources": [{"type": "libvirt_volume", "name": "vm_disk"}]}' ;;
            empty_workspace) echo '{"resources": []}' ;;
            unreadable_state) exit 1 ;;
        esac
        ;;
    "output -raw") echo "192.0.2.10" ;;
esac
EOF
printf '#!/bin/bash\necho "$*" >> "$SANDBOX/ansible.log"\nexit 1\n' > "$SANDBOX/bin/ansible-playbook"
printf '#!/bin/bash\nexit 0\n' | tee "$SANDBOX/bin/ssh" "$SANDBOX/bin/virsh" "$SANDBOX/bin/sudo" > /dev/null
chmod +x "$SANDBOX"/bin/*

# Provision with a failing playbook; expect the VM to be "kept" or "destroyed"
expect_after_failure() {
    local scenario="$1" expected="$2" actual=kept status=0
    : > "$SANDBOX/terraform.log"
    : > "$SANDBOX/ansible.log"
    SCENARIO="$scenario" HOME="$SANDBOX/home" PATH="$SANDBOX/bin:$PATH" \
        "$SANDBOX/project/provision-vm.sh" test-vm tester 1 1 "${@:3}" \
        > "$SANDBOX/output.log" 2>&1 < /dev/null || status=$?

    if grep -q '^destroy' "$SANDBOX/terraform.log"; then
        actual=destroyed
    fi
    if [ "$status" -ne 0 ] && [ "$actual" = "$expected" ] &&
        grep -q 'Ansible provisioning failed' "$SANDBOX/output.log"; then
        echo "✓ $scenario: VM $expected"
    else
        echo "✗ $scenario: expected VM $expected, got $actual (exit $status)"
        tail -15 "$SANDBOX/output.log"
        TESTS_FAILED=$((TESTS_FAILED + 1))
    fi
}

expect_after_failure new_workspace destroyed
expect_after_failure empty_workspace destroyed
expect_after_failure existing_vm kept
expect_after_failure leftover_disk kept
expect_after_failure unreadable_state kept

# Work in the VM's dotfiles may only be overwritten on request
expect_overwrite() {
    local expected="$1" actual=no
    ! grep -q 'dotfiles_overwrite=true' "$SANDBOX/ansible.log" || actual=yes
    if [ "$actual" = "$expected" ]; then
        echo "✓ overwrites dotfiles: $expected"
    else
        echo "✗ overwrites dotfiles: expected $expected, got $actual"
        TESTS_FAILED=$((TESTS_FAILED + 1))
    fi
}

expect_after_failure existing_vm kept
expect_overwrite no
expect_after_failure existing_vm kept --overwrite-dotfiles
expect_overwrite yes

[ "$TESTS_FAILED" -eq 0 ]
