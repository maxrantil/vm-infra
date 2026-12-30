#!/bin/bash
# ABOUTME: Tests input validation, file contents and failure handling of create-cloudinit-iso.sh
# Runs the real script against a sandbox directory with stand-in system commands, so it needs no root

set -euo pipefail

PROJECT_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SANDBOX=$(mktemp -d)
trap 'rm -rf "$SANDBOX"' EXIT
IMAGES="$SANDBOX/images"
SCRIPT="$SANDBOX/create-cloudinit-iso.sh"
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

mkdir "$SANDBOX/bin" "$IMAGES"
sed "s|/var/lib/libvirt/images|$IMAGES|" "$PROJECT_ROOT/terraform/create-cloudinit-iso.sh" > "$SCRIPT"
if ! grep -qF "ISO_PATH=\"$IMAGES/" "$SCRIPT"; then
    echo "✗ Cannot redirect the ISO directory, refusing to run" >&2
    exit 1
fi

# genisoimage keeps a copy of its input files, so that their contents can be checked
cat > "$SANDBOX/bin/genisoimage" << 'EOF'
#!/bin/bash
[ "${FAIL:-}" = genisoimage ] && exit 1
[ "${FAIL:-}" = missing_iso ] && exit 0
cp "${@: -2}" "$SANDBOX"
echo "$*" > "$SANDBOX/iso_options"
echo iso > "$2"
EOF
cat > "$SANDBOX/bin/chown" << 'EOF'
#!/bin/bash
[ "${FAIL:-}" = chown ] && exit 1
echo "$1" > "$SANDBOX/owner"
EOF
cat > "$SANDBOX/bin/chmod" << 'EOF'
#!/bin/bash
[ "${FAIL:-}" = chmod ] && [ "$1" = 640 ] && exit 1
exec /bin/chmod "$@"
EOF
cat > "$SANDBOX/bin/ssh-keygen" << 'EOF'
#!/bin/bash
stat -c %a "${@: -1}" > "$SANDBOX/key_file_mode"
exec "$REAL_SSH_KEYGEN" "$@"
EOF
chmod +x "$SANDBOX"/bin/*

REAL_SSH_KEYGEN=$(command -v ssh-keygen)
export SANDBOX REAL_SSH_KEYGEN
"$REAL_SSH_KEYGEN" -q -t ed25519 -f "$SANDBOX/key" -N "" -C "test@example.com"
VALID_KEY=$(cat "$SANDBOX/key.pub")

create_iso() {
    rm -rf "${IMAGES:?}"/*
    PATH="$SANDBOX/bin:$PATH" bash "$SCRIPT" "$@" > "$SANDBOX/output" 2>&1
}

no_iso_created() {
    [ -z "$(ls -A "$IMAGES")" ]
}

# The message shows that the intended check rejected the input, not an earlier one
rejects() {
    local message="$1"
    shift
    ! create_iso "$@" && no_iso_created && grep -q "$message" "$SANDBOX/output"
}

fails_when() {
    ! FAIL="$1" create_iso web-vm developer "$VALID_KEY" && grep -q "ERROR: $2" "$SANDBOX/output"
}

runs_no_injected_command() {
    # shellcheck disable=SC2016  # The command must reach the script unexpanded
    ! create_iso "$1"'$(touch '"$SANDBOX/injected"')' developer "$VALID_KEY" && [ ! -e "$SANDBOX/injected" ]
}

# A key comment is free text, so it must reach the user data unchanged and never act as a sed command
keeps_key_comment() {
    local key="${VALID_KEY% *} $1"
    create_iso web-vm developer "$key" && file_contains user-data "      - $key" && [ ! -e "$SANDBOX/injected" ]
}

file_contains() {
    grep -qxF -- "$2" "$SANDBOX/$1"
}

check "Rejects a missing VM name" rejects "Usage:" "" developer "$VALID_KEY"
check "Rejects a missing username" rejects "Usage:" web-vm "" "$VALID_KEY"
check "Rejects a missing SSH key" rejects "Usage:" web-vm developer ""
# shellcheck disable=SC2016  # The command must reach the script unexpanded
check "Rejects a command in the VM name" rejects "invalid characters" 'vm$(id)' developer "$VALID_KEY"
# shellcheck disable=SC2016  # The command must reach the script unexpanded
check "Rejects backticks in the VM name" rejects "invalid characters" 'vm`id`' developer "$VALID_KEY"
check "Rejects a path in the VM name" rejects "invalid characters" "../../etc/passwd" developer "$VALID_KEY"
check "Never runs a command in the VM name" runs_no_injected_command vm
check "Rejects a malformed SSH key" rejects "Invalid SSH public key" web-vm developer "not-a-key"
check "Rejects a private key" rejects "Invalid SSH public key" web-vm developer "-----BEGIN OPENSSH ""PRIVATE KEY-----"
check "Rejects an invalid username" rejects "Invalid username" web-vm "Bad User" "$VALID_KEY"
check "Rejects a space later in the username" rejects "Invalid username" web-vm "bad user" "$VALID_KEY"
check "Rejects a reserved username" rejects "Reserved username" web-vm root "$VALID_KEY"

check "Never runs a command in the key comment" keeps_key_comment "x;touch $SANDBOX/injected;|e;#"
check "Keeps special characters in the key comment" keeps_key_comment 'me & you | a\b'

check "Accepts valid input" create_iso web-vm developer "$VALID_KEY"
check "Prints the ISO path" file_contains output "$IMAGES/web-vm-cloudinit.iso"
check "ISO is not world-readable" test "$(stat -c %a "$IMAGES/web-vm-cloudinit.iso")" = 640
check "ISO belongs to root:libvirt" file_contains owner "root:libvirt"
check "SSH key is only validated in a private file" file_contains key_file_mode 600
check "ISO has the label that cloud-init looks for" grep -q -- "-volid cidata " "$SANDBOX/iso_options"
check "ISO keeps long file names" grep -q -- "-joliet -rock " "$SANDBOX/iso_options"
check "Password login is off" file_contains user-data "ssh_pwauth: false"
check "Root login is off" file_contains user-data "disable_root: true"
check "User data has the username" file_contains user-data "  - name: developer"
check "User data has the SSH key" file_contains user-data "      - $VALID_KEY"
check "User data has the hostname" file_contains user-data "hostname: web-vm"
check "Metadata has the instance ID" file_contains meta-data "instance-id: web-vm"
check "No placeholder is left" test -z "$(grep -h PLACEHOLDER "$SANDBOX/user-data" "$SANDBOX/meta-data")"

check "Fails when the ISO cannot be created" fails_when genisoimage "Failed to create ISO"
check "Fails when no ISO appears" fails_when missing_iso "ISO file not created"
check "Fails when permissions cannot be set" fails_when chmod "Failed to set ISO permissions"
check "Fails when the owner cannot be set" fails_when chown "Failed to set ISO ownership"

[ "$TESTS_FAILED" -eq 0 ]
