#!/usr/bin/env bash
# ABOUTME: Isolated test runner for Test 5 (rescue block idempotency)

set -euo pipefail

exec "$(dirname "${BASH_SOURCE[0]}")/test_rollback_integration.sh" 5
