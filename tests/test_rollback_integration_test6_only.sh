#!/usr/bin/env bash
# ABOUTME: Isolated test runner for Test 6 (VM usability after rescue)

set -euo pipefail

exec "$(dirname "${BASH_SOURCE[0]}")/test_rollback_integration.sh" 6
