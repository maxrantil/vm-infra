#!/bin/bash
# ABOUTME: Tests for inventory cleanup after VM destroy (Issue #5)

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m'

# Test counters
TESTS_RUN=0
TESTS_PASSED=0
TESTS_FAILED=0

# Test helper functions
assert_equals() {
    local expected="$1"
    local actual="$2"
    local message="${3:-Assertion failed}"

    TESTS_RUN=$((TESTS_RUN + 1))

    if [ "$expected" = "$actual" ]; then
        TESTS_PASSED=$((TESTS_PASSED + 1))
        echo -e "${GREEN}✓${NC} $message"
        return 0
    else
        TESTS_FAILED=$((TESTS_FAILED + 1))
        echo -e "${RED}✗${NC} $message"
        echo "  Expected: $expected"
        echo "  Actual:   $actual"
        return 1
    fi
}

assert_file_not_exists() {
    local file="$1"
    local message="${2:-File should not exist: $file}"

    TESTS_RUN=$((TESTS_RUN + 1))

    if [ ! -f "$file" ]; then
        TESTS_PASSED=$((TESTS_PASSED + 1))
        echo -e "${GREEN}✓${NC} $message"
        return 0
    else
        TESTS_FAILED=$((TESTS_FAILED + 1))
        echo -e "${RED}✗${NC} $message"
        return 1
    fi
}

assert_file_contains() {
    local file="$1"
    local pattern="$2"
    local message="${3:-File should contain pattern: $pattern}"

    TESTS_RUN=$((TESTS_RUN + 1))

    if grep -q "$pattern" "$file"; then
        TESTS_PASSED=$((TESTS_PASSED + 1))
        echo -e "${GREEN}✓${NC} $message"
        return 0
    else
        TESTS_FAILED=$((TESTS_FAILED + 1))
        echo -e "${RED}✗${NC} $message"
        return 1
    fi
}

assert_file_not_contains() {
    local file="$1"
    local pattern="$2"
    local message="${3:-File should not contain pattern: $pattern}"

    TESTS_RUN=$((TESTS_RUN + 1))

    if ! grep -q "$pattern" "$file"; then
        TESTS_PASSED=$((TESTS_PASSED + 1))
        echo -e "${GREEN}✓${NC} $message"
        return 0
    else
        TESTS_FAILED=$((TESTS_FAILED + 1))
        echo -e "${RED}✗${NC} $message"
        return 1
    fi
}

PROJECT_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

# Setup test environment
setup() {
    TEST_DIR=$(mktemp -d)
    mkdir -p "$TEST_DIR/ansible/inventory.d"
}

# Cleanup test environment
teardown() {
    if [ -n "$TEST_DIR" ] && [ -d "$TEST_DIR" ]; then
        rm -rf "$TEST_DIR"
    fi
}

# Run the real destroy-vm.sh in the test directory, with a stand-in terraform
destroy_vm() {
    local vm_name="$1"

    mkdir -p "$TEST_DIR/bin" "$TEST_DIR/terraform"
    cp "$PROJECT_ROOT/destroy-vm.sh" "$TEST_DIR/"
    cat > "$TEST_DIR/bin/terraform" << EOF
#!/bin/bash
case "\$1 \$2" in
    "workspace list") printf '* default\n  %s\n' "$vm_name" ;;
    "show "*) printf '"vm_name" = "%s"\n"vm_username" = "mr"\n' "$vm_name" ;;
esac
EOF
    chmod +x "$TEST_DIR/bin/terraform"

    PATH="$TEST_DIR/bin:$PATH" "$TEST_DIR/destroy-vm.sh" "$vm_name" <<< "y" > "$TEST_DIR/destroy.log" 2>&1 ||
        cat "$TEST_DIR/destroy.log"
}

# Test 1: Destroy removes fragment
test_destroy_removes_fragment() {
    echo ""
    echo "Test 1: Destroy operation removes VM fragment"

    setup

    # Create two fragments
    cat > "$TEST_DIR/ansible/inventory.d/vm1.ini" << EOF
192.168.122.100 ansible_user=mr vm_name=vm1
EOF

    cat > "$TEST_DIR/ansible/inventory.d/vm2.ini" << EOF
192.168.122.101 ansible_user=mr vm_name=vm2
EOF

    # Destroy vm1
    destroy_vm "vm1"

    # Verify vm1.ini is removed
    assert_file_not_exists "$TEST_DIR/ansible/inventory.d/vm1.ini" \
        "destroy-vm.sh should remove vm1 fragment"

    teardown
}

# Test 2: Destroy regenerates inventory
test_destroy_regenerates_inventory() {
    echo ""
    echo "Test 2: Destroy regenerates inventory.ini"

    setup

    # Create two fragments
    cat > "$TEST_DIR/ansible/inventory.d/vm1.ini" << EOF
192.168.122.100 ansible_user=mr vm_name=vm1
EOF

    cat > "$TEST_DIR/ansible/inventory.d/vm2.ini" << EOF
192.168.122.101 ansible_user=mr vm_name=vm2
EOF

    # Initial merge
    cat "$TEST_DIR/ansible/inventory.d"/*.ini > "$TEST_DIR/ansible/inventory.ini"

    # Destroy vm1
    destroy_vm "vm1"

    # Verify inventory no longer contains vm1
    assert_file_not_contains "$TEST_DIR/ansible/inventory.ini" "vm_name=vm1" \
        "Inventory should not contain destroyed VM"

    # Verify inventory still contains vm2
    assert_file_contains "$TEST_DIR/ansible/inventory.ini" "vm_name=vm2" \
        "Inventory should still contain remaining VM"

    # Fragments have no group header, so regeneration must write it
    assert_equals "[vms]" "$(head -1 "$TEST_DIR/ansible/inventory.ini")" \
        "Regenerated inventory should keep the [vms] group"

    teardown
}

# Test 3: Destroy last VM creates empty inventory
test_destroy_last_vm_creates_empty_inventory() {
    echo ""
    echo "Test 3: Destroying last VM creates empty inventory"

    setup

    # Create single fragment
    cat > "$TEST_DIR/ansible/inventory.d/vm-only.ini" << EOF
192.168.122.100 ansible_user=mr vm_name=vm-only
EOF

    # Destroy the only VM
    destroy_vm "vm-only"

    # Verify fragment removed
    assert_file_not_exists "$TEST_DIR/ansible/inventory.d/vm-only.ini" \
        "Last VM fragment should be removed"

    # Verify inventory has minimal [vms] header
    assert_file_contains "$TEST_DIR/ansible/inventory.ini" "[vms]" \
        "Empty inventory should have [vms] header"

    # Verify no VM entries remain
    VM_COUNT=$(grep -c "vm_name=" "$TEST_DIR/ansible/inventory.ini" 2> /dev/null) || VM_COUNT=0
    assert_equals "0" "$VM_COUNT" \
        "Empty inventory should have 0 VMs"

    teardown
}

# Test 4: Destroy preserves other fragments
test_destroy_preserves_other_fragments() {
    echo ""
    echo "Test 4: Destroy preserves other VM fragments"

    setup

    # Create three fragments
    for i in {1..3}; do
        cat > "$TEST_DIR/ansible/inventory.d/vm${i}.ini" << EOF
192.168.122.$((99 + i)) ansible_user=mr vm_name=vm${i}
EOF
    done

    # Merge
    cat "$TEST_DIR/ansible/inventory.d"/*.ini > "$TEST_DIR/ansible/inventory.ini"

    # Destroy vm2 (middle VM)
    destroy_vm "vm2"

    # Verify vm2 fragment removed
    assert_file_not_exists "$TEST_DIR/ansible/inventory.d/vm2.ini" \
        "Destroyed VM fragment should be removed"

    # Verify vm1 and vm3 fragments still exist
    assert_file_contains "$TEST_DIR/ansible/inventory.ini" "vm_name=vm1" \
        "VM1 should still exist"

    assert_file_contains "$TEST_DIR/ansible/inventory.ini" "vm_name=vm3" \
        "VM3 should still exist"

    # Verify inventory has exactly 2 VMs
    VM_COUNT=$(grep -c "vm_name=" "$TEST_DIR/ansible/inventory.ini")
    assert_equals "2" "$VM_COUNT" \
        "Inventory should have 2 remaining VMs"

    teardown
}

# Run all tests
main() {
    echo "========================================="
    echo "Inventory Cleanup Tests"
    echo "Issue #5: Multi-VM Inventory Support"
    echo "========================================="

    test_destroy_removes_fragment
    test_destroy_regenerates_inventory
    test_destroy_last_vm_creates_empty_inventory
    test_destroy_preserves_other_fragments

    echo ""
    echo "========================================="
    echo "Test Results:"
    echo "  Total:  $TESTS_RUN"
    echo -e "  ${GREEN}Passed: $TESTS_PASSED${NC}"
    echo -e "  ${RED}Failed: $TESTS_FAILED${NC}"
    echo "========================================="

    if [ $TESTS_FAILED -gt 0 ]; then
        echo -e "${YELLOW}Some tests may be failing${NC}"
        echo "This is expected in RED phase before destroy-vm.sh updates"
        exit 1
    else
        echo -e "${GREEN}All tests passing (GREEN Phase)${NC}"
        exit 0
    fi
}

# Run tests
main
