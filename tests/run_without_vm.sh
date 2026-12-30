#!/bin/bash
# ABOUTME: Runs every test script that needs no VM, four at a time, and reports the failures
# New test scripts are included automatically. CI runs this too

set -uo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 1

# Commit hooks set GIT_DIR, which would point Git commands in the tests at the real repository
# shellcheck disable=SC2046  # One variable name per word
unset $(git rev-parse --local-env-vars)

# These create, start or stop real VMs. Name a new test like that to match, or it runs here
NEEDS_VM='^tests/test_(rollback_integration.*|vm_ssh.*)\.sh$'

mapfile -t scripts < <(printf '%s\n' tests/test_*.sh | grep -vE "$NEEDS_VM")
if [ "${#scripts[@]}" -eq 0 ]; then
    echo "✗ No test scripts found" >&2
    exit 1
fi

LOG_DIR=$(mktemp -d)
export LOG_DIR
trap 'rm -rf "$LOG_DIR"' EXIT

# A temporary directory per script, because some use fixed names in it
# shellcheck disable=SC2016  # Expanded by the inner shell
printf '%s\n' "${scripts[@]}" | xargs -P 4 -I{} bash -c '
    name=$(basename "$1" .sh)
    mkdir "$LOG_DIR/$name"
    if TMPDIR="$LOG_DIR/$name" timeout 300 bash "$1" > "$LOG_DIR/$name.log" 2>&1 < /dev/null; then
        touch "$LOG_DIR/$name.passed"
        echo "✓ $1"
        grep SKIP "$LOG_DIR/$name.log"
    else
        echo "✗ $1"
    fi
    exit 0' _ {}

# Only a script that finished and passed counts, so one that never ran is a failure too
status=0
for script in "${scripts[@]}"; do
    name=$(basename "$script" .sh)
    [ -e "$LOG_DIR/$name.passed" ] && continue
    echo
    echo "=== $script failed or did not run ==="
    cat "$LOG_DIR/$name.log" 2> /dev/null
    status=1
done
exit "$status"
