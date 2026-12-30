#!/bin/bash
# ABOUTME: Runs every test script that needs no VM, four at a time, and reports the failures
# New test scripts are included automatically. CI runs this too

set -uo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 1

# Commit hooks set GIT_DIR, which would point Git commands in the tests at the real repository
# shellcheck disable=SC2046  # One variable name per word
unset $(git rev-parse --local-env-vars)

# These create, start or stop real VMs
NEEDS_VM='^tests/test_(rollback_integration.*|vm_ssh.*)\.sh$'

LOG_DIR=$(mktemp -d)
export LOG_DIR
trap 'rm -rf "$LOG_DIR"' EXIT

# A temporary directory per script, because some use fixed names in it
# shellcheck disable=SC2016  # Expanded by the inner shell
printf '%s\n' tests/test_*.sh | grep -vE "$NEEDS_VM" | xargs -P 4 -I{} bash -c '
    name=$(basename "$1" .sh)
    mkdir "$LOG_DIR/$name"
    if TMPDIR="$LOG_DIR/$name" timeout 300 bash "$1" > "$LOG_DIR/$name.log" 2>&1 < /dev/null; then
        echo "✓ $1"
    else
        echo "✗ $1"
        touch "$LOG_DIR/$name.failed"
    fi' _ {}

status=0
for failed in "$LOG_DIR"/*.failed; do
    [ -e "$failed" ] || continue
    echo
    echo "=== $(basename "$failed" .failed) ==="
    cat "${failed%.failed}.log"
    status=1
done
exit "$status"
