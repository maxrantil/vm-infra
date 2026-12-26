# Session Handoff: Faster VM Provisioning

**Date**: 2026-12-26
**PRs**: #134 (faster provisioning) and the `fix/keep-existing-vm-on-failure` PR, both drafts
**Branch**: `perf/faster-provisioning`

## ✅ Completed Work

- One apt install transaction instead of four, one cache refresh
- Disk flushes and dpkg fsync suspended during first provisioning only, then restored
- Coding CLI installs alongside apt; SSH pipelining enabled in `ansible/ansible.cfg`
- New VMs use `ubuntu-22.04-base-20261213.qcow2` (signature and checksum verified)
- `ignore_changes` stops a base image change from replacing existing VM disks
- Docs no longer advise deleting the base image, which existing VMs depend on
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

1. Review and merge both draft PRs. They touch different files and merge in any order
2. Clear the 66 ShellCheck warnings in older test files that fail CI on every PR
3. `destroy-vm.sh`: regenerated inventory loses its `[vms]` header when VMs remain
4. Repair the three suites that fail on master

## 📝 Startup Prompt for Next Session

```text
Read CLAUDE.md to understand our workflow, then continue from the provisioning speed work (complete on perf/faster-provisioning).

**Immediate priority**: Merge PR #134 and the fix/keep-existing-vm-on-failure PR, then clear old ShellCheck warnings
**Context**: Provisioning takes about 5 minutes, and failed re-runs no longer destroy existing VMs
**Reference docs**: SESSION_HANDOVER.md, both PR descriptions
**Ready state**: Clean working tree, three suites already failing on master

**Expected scope**: CI green again, with the grep pipe pattern fixed across tests/
```
