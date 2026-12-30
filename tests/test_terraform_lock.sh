#!/bin/bash
# ABOUTME: Tests that the scripts install the Terraform provider versions of the lock file when needed
# Runs the real scripts in a sandbox with a stand-in Terraform that refuses to work without them

set -euo pipefail

PROJECT_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
LOCK_FILE="terraform/.terraform.lock.hcl"
SANDBOX=$(mktemp -d)
export SANDBOX
trap 'rm -rf "$SANDBOX"' EXIT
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
    local provider providers
    providers=$(sed -nE 's/^(resource|data) "([a-z]+)_.*/\2/p' "$PROJECT_ROOT"/terraform/*.tf | sort -u)
    [ -n "$providers" ] || return 1
    for provider in $providers; do
        grep -qE "^provider \"registry.terraform.io/[a-z]+/$provider\"" "$PROJECT_ROOT/$LOCK_FILE" || return 1
    done
}

never_upgrades_providers() {
    ! grep -nE 'terraform .*-upgrade' "$PROJECT_ROOT"/*.sh "$PROJECT_ROOT"/tests/test_rollback*.sh
}

mkdir -p "$SANDBOX"/{bin,home/.ssh,project/terraform/.terraform,project/ansible}
cp -R "$PROJECT_ROOT"/{provision-vm.sh,destroy-vm.sh,vm-ssh.sh,lib} "$SANDBOX/project/"
chmod 700 "$SANDBOX/home/.ssh"
ssh-keygen -q -t ed25519 -N '' -f "$SANDBOX/home/.ssh/vm_key"
ssh-keygen -q -t ed25519 -N '' -f "$SANDBOX/home/.ssh/id_ed25519"

cat > "$SANDBOX/bin/terraform" << 'EOF'
#!/bin/bash
echo "$*" >> "$SANDBOX/terraform.log"
if [ "$1" = init ]; then
    echo "Initializing provider plugins..."
    [ "$INIT_WORKS" = yes ] || exit 1
    touch "$SANDBOX/providers_installed"
    exit 0
fi
if [ ! -e "$SANDBOX/providers_installed" ] && [ "$1 ${2:-}" != "workspace show" ]; then
    echo "Error: Required plugins are not installed" >&2
    exit 1
fi
case "$1 ${2:-}" in
    "workspace list") printf '* default\n  test-vm\n' ;;
    "workspace show") echo "default" ;;
    "state pull") echo '{"resources": []}' ;;
    "output -raw") [ "$3" = vm_username ] && echo "tester" || echo "192.0.2.10" ;;
    "show ") printf '"vm_name" = "test-vm"\n"vm_username" = "tester"\n' ;;
esac
EOF
printf '#!/bin/bash\nexit 0\n' | tee "$SANDBOX"/bin/{ansible-playbook,ssh,virsh,sudo} > /dev/null
chmod +x "$SANDBOX"/bin/*

# Run a script with the providers "missing" or "installed"; sets STATUS, output.log and terraform.log
run_script() {
    local providers="$1" init_works="$2"
    shift 2
    rm -f "$SANDBOX/providers_installed"
    [ "$providers" = missing ] || touch "$SANDBOX/providers_installed"
    : > "$SANDBOX/terraform.log"
    STATUS=0
    INIT_WORKS="$init_works" HOME="$SANDBOX/home" PATH="$SANDBOX/bin:$PATH" \
        "$@" > "$SANDBOX/output.log" 2> "$SANDBOX/error.log" <<< "y" || STATUS=$?
}

terraform_ran() {
    grep -qE -- "^$1" "$SANDBOX/terraform.log"
}

# The tracked lock file may only change on purpose
installs_missing_providers() {
    run_script missing yes "${@:2}"
    [ "$STATUS" -eq 0 ] && terraform_ran 'init .*-lockfile=readonly' && terraform_ran "$1"
}

# Going on would only add misleading errors, such as an unknown VM
stops_when_install_fails() {
    run_script missing no "$@"
    [ "$STATUS" -ne 0 ] && [[ "$(tail -n 1 "$SANDBOX/terraform.log")" == init* ]]
}

leaves_installed_providers_alone() {
    run_script installed no "${@:2}"
    [ "$STATUS" -eq 0 ] && ! terraform_ran init && terraform_ran "$1"
}

cat > "$SANDBOX/username.sh" << 'EOF'
#!/bin/bash
SCRIPT_DIR="$SANDBOX/project"
eval "$(sed -n '/^get_vm_username() {/,/^}/p' "$SCRIPT_DIR/vm-ssh.sh")"
get_vm_username test-vm
EOF
chmod +x "$SANDBOX/username.sh"

prints_only_the_username() {
    run_script missing yes "$SANDBOX/username.sh"
    [ "$(cat "$SANDBOX/output.log")" = tester ]
}

check "Lock file is committed" lock_file_is_committed
check "Lock file covers every provider in use" lock_file_covers_every_provider
check "Scripts never upgrade providers" never_upgrades_providers

while read -r name action command; do
    read -ra command <<< "$command"
    command[0]="$SANDBOX/${command[0]}"
    check "$name: installs missing providers" installs_missing_providers "$action" "${command[@]}"
    check "$name: stops when that fails" stops_when_install_fails "${command[@]}"
    check "$name: leaves installed providers alone" leaves_installed_providers_alone "$action" "${command[@]}"
done << 'EOF'
provision-vm.sh apply project/provision-vm.sh test-vm tester 1 1
destroy-vm.sh destroy project/destroy-vm.sh test-vm
vm-ssh.sh output username.sh
EOF
check "vm-ssh.sh: install messages stay out of the username" prints_only_the_username

[ "$TESTS_FAILED" -eq 0 ]
