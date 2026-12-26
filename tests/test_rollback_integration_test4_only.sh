#!/usr/bin/env bash
# ABOUTME: Isolated test runner for Test 4 (always block logs failure)

set -euo pipefail

exec "$(dirname "${BASH_SOURCE[0]}")/test_rollback_integration.sh" 4
