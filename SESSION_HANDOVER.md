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
- `destroy-vm.sh` keeps the `[vms]` group when it regenerates the inventory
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

**Tests**: All suites pass locally, including the four that used to fail.
`test_rollback_integration.sh` runs again after repairs: it now sets the username,
gives each VM its own workspace, and works on a private copy of the playbook.

### Agent Validation Status

- [x] security-validator: 2 findings, both fixed
- [x] code-quality-analyzer: 2 findings, both fixed
- [ ] Others: not run

## 🚀 Next Session Priorities

1. Review the `fix/report-playbook-failures` PR. A failed playbook currently reports
   success. With the fix, a new VM whose first run fails is destroyed unless
   `--keep-on-failure` is set

## 📝 Startup Prompt for Next Session

```text
Read CLAUDE.md to understand our workflow, then continue from the provisioning speed and safety work (complete, PRs #134, #135, #136).

**Immediate priority**: Review and merge the fix/report-playbook-failures PR
**Context**: Provisioning takes about 5 minutes, and failed re-runs no longer destroy existing VMs
**Reference docs**: SESSION_HANDOVER.md, tests/test_playbook_failure_status.sh
**Ready state**: Clean working tree, all suites passing

**Expected scope**: Decide whether failed new VMs should be destroyed by default
```
