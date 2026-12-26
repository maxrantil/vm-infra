#!/bin/bash
# ABOUTME: Verifies inventory test suites never modify the project's real inventory
# Runs each suite inside a sandbox copy that contains a canary VM fragment

set -euo pipefail

PROJECT_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SANDBOX=$(mktemp -d)
trap 'rm -rf "$SANDBOX"' EXIT

FAILED=0

for suite in test_inventory_fragments test_inventory_cleanup test_inventory_merge test_backward_compatibility; do
    root="$SANDBOX/$suite"
    mkdir -p "$root/ansible/inventory.d"
    cp -R "$PROJECT_ROOT/tests" "$root/"
    mkdir -p "$root/terraform"
    cp "$PROJECT_ROOT"/terraform/{main.tf,inventory.tpl} "$root/terraform/"
    cp "$PROJECT_ROOT"/*.sh "$root/"
    echo "192.0.2.1 vm_name=canary" > "$root/ansible/inventory.d/canary.ini"
    printf '[vms]\n192.0.2.1 vm_name=canary\n' > "$root/ansible/inventory.ini"
    before=$(cat "$root/ansible/inventory.d/canary.ini" "$root/ansible/inventory.ini")

    suite_status=0
    bash "$root/tests/$suite.sh" > "$root/output.log" 2>&1 || suite_status=$?
    after=$(cat "$root/ansible/inventory.d/canary.ini" "$root/ansible/inventory.ini" 2> /dev/null || true)

    if [ "$suite_status" -ne 0 ]; then
        echo "✗ $suite: suite failed (exit $suite_status)"
        tail -20 "$root/output.log"
        FAILED=1
    elif [ "$before" != "$after" ]; then
        echo "✗ $suite: modified the project inventory"
        FAILED=1
    else
        echo "✓ $suite: project inventory untouched"
    fi
done

exit "$FAILED"
