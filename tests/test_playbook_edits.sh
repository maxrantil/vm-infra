#!/bin/bash
# ABOUTME: Tests that the playbook edits in test_rollback_integration.sh stay within one task
# A sed range whose end no longer matches would comment out the rest of the playbook on a real VM

set -euo pipefail

PROJECT_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

python3 - "$PROJECT_ROOT/tests/test_rollback_integration.sh" "$PROJECT_ROOT/ansible/playbook.yml" << 'EOF'
import re
import sys

script = open(sys.argv[1]).read()
lines = open(sys.argv[2]).read().splitlines()
ranges = re.findall(r"sed -i '/(- name: .+?)/,/(.+?)/ \{", script)
failed = 0


def check(description, passed):
    global failed
    print("✓" if passed else "✗", description)
    failed += not passed


check(f"Playbook edits are found ({len(ranges)})", len(ranges) > 0)
for start, end in dict.fromkeys(ranges):
    end = end.replace("\\/", "/")
    starts = [number for number, line in enumerate(lines) if re.search(start, line)]
    task = []
    for line in lines[starts[0] + 1 :] if starts else []:
        if re.match(r"\s*- name: ", line):
            break
        task.append(line)
    check(f"{start} ends at {end}", any(re.search(end, line) for line in task))

sys.exit(1 if failed else 0)
EOF
