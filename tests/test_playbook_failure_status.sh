#!/bin/bash
# ABOUTME: Tests that a failed playbook run is reported as a failure
# Runs each playbook's real rescue and always sections against localhost with a failing task

set -euo pipefail

PROJECT_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
WORK_DIR=$(mktemp -d)
trap 'rm -rf "$WORK_DIR"' EXIT
TESTS_FAILED=0

# Keep only the messages and the log; the other handlers change the machine they run on
extract_handlers() {
    python3 - "$1" "$2" << 'EOF'
import sys

import yaml

with open(sys.argv[1]) as playbook:
    block = yaml.safe_load(playbook)[0]["tasks"][0]


def is_safe(task):
    modules = {key.rpartition(".")[2] for key in task}
    return bool(modules & {"debug", "fail"}) or task["name"] == "Log provisioning result"


play = {
    "hosts": "localhost",
    "connection": "local",
    # The recovery message uses it; undefined, it would fail and hide a missing error report
    "vars": {"ansible_user": "tester"},
    "tasks": [
        {
            "block": [{"name": "Broken step", "command": "false"}],
            "rescue": [task for task in block["rescue"] if is_safe(task)],
            "always": [task for task in block["always"] if is_safe(task)],
        }
    ],
}
with open(sys.argv[2], "w") as output:
    yaml.safe_dump([play], output, sort_keys=False)
EOF
}

for playbook in playbook.yml playbook-minimal-test.yml; do
    extract_handlers "$PROJECT_ROOT/ansible/$playbook" "$WORK_DIR/play.yml"
    rm -f "$WORK_DIR/provisioning.log"

    status=0
    (cd "$WORK_DIR" && ansible-playbook -i localhost, play.yml > output.log 2>&1) || status=$?

    if [ "$status" -ne 0 ]; then
        echo "✓ $playbook: failed run exits with an error"
    else
        echo "✗ $playbook: failed run exits with success"
        TESTS_FAILED=$((TESTS_FAILED + 1))
    fi

    if grep -q 'Failed task: Broken step' "$WORK_DIR/provisioning.log"; then
        echo "✓ $playbook: log names the task that failed"
    else
        echo "✗ $playbook: log does not name the task that failed"
        TESTS_FAILED=$((TESTS_FAILED + 1))
    fi
done

[ "$TESTS_FAILED" -eq 0 ]
