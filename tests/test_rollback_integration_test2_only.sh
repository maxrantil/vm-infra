#!/bin/bash
# ABOUTME: Quick test runner for Test 2 only (git clone failure rescue)

set -euo pipefail

exec "$(dirname "${BASH_SOURCE[0]}")/test_rollback_integration.sh" 2
