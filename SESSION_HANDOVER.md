# Session Handoff: Faster Provisioning and Safer Re-runs

**Date**: 2026-12-26
**PRs**: #136 (ShellCheck), #134 (faster provisioning), #135 (keep existing VMs on failure)
**Branch**: `master`, once #135 is merged

## ✅ Completed Work

- One apt install transaction instead of four, one cache refresh
- Disk flushes and dpkg fsync suspended during first provisioning only, then restored
- Coding CLI installs alongside apt; SSH pipelining enabled in `ansible/ansible.cfg`
- New VMs use `ubuntu-22.04-base-20261213.qcow2` (signature and checksum verified)
- `ignore_changes` stops a base image change from replacing existing VM disks
- Docs no longer advise deleting the base image, which existing VMs depend on
- A failed `provision-vm.sh` re-run no longer destroys a VM that already existed
- 66 `command | grep -q` races fixed, so CI's ShellCheck passes again
- `test_inventory_fragments.sh` no longer deletes the real `ansible/inventory.d/*.ini`

## 📊 Measurements (2 GB, 2 vCPU VM)

| Run | Total | System upgrade |
| --- | --- | --- |
| Before, side by side | 791s | 401s |
| After, side by side, old image | 640s | 320s |
| Before, alone | 433s | 217s |
| After, alone, new image | 302s | 115s |

The host is a laptop that throttles under load, so only the side-by-side pair is
a controlled comparison. The runs alone happened at different times.

Tried and dropped: Terraform `wait_for_lease` gave no gain (guest boot is the limit).

## 🎯 Current Project State

**Tests**: 12 suites pass. `test_ansible_variables.sh`, `test_deploy_keys.sh` and
`test_infrastructure_setup.sh` fail identically on master.
**Not run**: `test_rollback_integration.sh`; `test_vm_ssh.sh` was interrupted (both provision real VMs).

### Agent Validation Status

- [x] security-validator: 2 findings, both fixed
- [x] code-quality-analyzer: 2 findings, both fixed
- [ ] Others: not run

## 🚀 Next Session Priorities

1. `destroy-vm.sh`: regenerated inventory loses its `[vms]` header when VMs remain
2. Repair the four suites that fail on master: the three above and `test_precommit_secrets.sh`

## 📝 Startup Prompt for Next Session

```text
Read CLAUDE.md to understand our workflow, then continue from the provisioning speed and safety work (complete, PRs #134, #135, #136).

**Immediate priority**: Keep the [vms] header when destroy-vm.sh regenerates the inventory
**Context**: Provisioning takes about 5 minutes, and failed re-runs no longer destroy existing VMs
**Reference docs**: SESSION_HANDOVER.md, destroy-vm.sh, tests/test_inventory_cleanup.sh
**Ready state**: Clean working tree, four suites already failing on master

**Expected scope**: Header fix done test-first, then the failing suites
```
