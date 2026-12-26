#!/usr/bin/env bash
# ABOUTME: Test runner for Test 3 only (always block creates log on success)

set -euo pipefail

exec "$(dirname "${BASH_SOURCE[0]}")/test_rollback_integration.sh" 3
