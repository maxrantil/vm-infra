# Session Handoff: Faster Provisioning, Safer Re-runs, Ansible Checks and Terraform Lock File

**Date**: 2026-12-30
**PRs**: #136 (ShellCheck), #134 (faster provisioning), #135 (keep existing VMs on failure), #137
(inventory group and test repairs), #138 (report failed playbook runs), #141
and #142 (Ansible checks), #144 (Terraform lock file), #146 (keep resized disks), #147
(cloud-init script removed), #148 (keep existing dotfiles), #149 (stop before overwriting them)
and #150 (tests in CI)
**Branch**: `ci/run-tests`

## ✅ Completed Work

- One apt install transaction instead of four, one cache refresh
- Disk flushes and dpkg fsync suspended during first provisioning only, then restored
- Coding CLI installs alongside apt; SSH pipelining enabled in `ansible/ansible.cfg`
- New VMs use `ubuntu-22.04-base-20261213.qcow2` (signature and checksum verified)
- `ignore_changes` stops a base image change from replacing existing VM disks
- Docs no longer advise deleting the base image, which existing VMs depend on
- A failed `provision-vm.sh` re-run no longer destroys a VM that already existed
- A failed playbook run now exits with an error, so `provision-vm.sh` no longer announces
  success for a broken VM. New VMs are destroyed on failure unless `--keep-on-failure` is set
- `destroy-vm.sh` keeps the `[vms]` group when it regenerates the inventory
- 66 `command | grep -q` races fixed, so CI's ShellCheck passes again
- `test_inventory_fragments.sh` no longer deletes the real `ansible/inventory.d/*.ini`

## ✅ Issue #140: Ansible Checks, PRs #141 and #142 (merged 2026-12-30)

- PR #141: the Ansible checks run again, and Terraform is pinned to 1.17.3
- `ansible/requirements.yml` lists `ansible.posix`, which the shared workflow installs since
  `maxrantil/.github` PR #64
- `playbook.yml` passes ansible-lint (86 findings before). Almost all changes are full module names,
  `true`/`false` and `become: true` next to `become_user`. A comparison of the parsed playbooks shows
  four changed commands: two installers run without a shell, and the two release lookups use `pipefail`
- `noqa` comments on eight tasks mark deliberate choices: remounting without touching `/etc/fstab`, the newest
  dotfiles, a clone without the user's git config, two release lookups with `curl`, and a rollback
  that continues after errors
- `pr-validation.yml` runs again when a draft is marked ready, so the handoff check is not skipped
- Three test scripts accept full module names. `test_playbook_failure_status.sh` also failed to notice
  a missing error report, because the undefined `ansible_user` made the run fail anyway; fixed
- `test_playbook_edits.sh` checks the edits that `test_rollback_integration.sh` makes to the playbook.
  Renaming `yes` to `true` had broken two of them; fixed
- The seven test scripts that read the playbook without a VM pass. They run in CI since PR #150.
  `test_rollback_integration.sh` passed 6/6 on real VMs after the merge (2026-12-30, 36 minutes)
- Tested on a real VM on 2026-12-30 (2 GB, deleted afterwards): `provision-vm.sh` finished in 228 seconds
  with 46 tasks ok and none failed, and a second playbook run also finished without failures
- code-quality-analyzer: 4.4/5 for code, 4.3/5 for security, 4.2/5 for tests (first 3.0/5) and
  4.6/5 for documentation (first 4.2/5)

## ✅ Terraform Lock File, PR #144 (merged 2026-12-30)

- `terraform/.terraform.lock.hcl` is committed, so every copy uses the provider versions of the VM tests above:
  libvirt 0.8.3, local 2.9.1 and null 3.3.2
- Terraform refuses to run while other versions are installed. `provision-vm.sh`, `destroy-vm.sh` and
  `vm-ssh.sh` now run `terraform init` in that case. Before, the first did so only without `.terraform`
- To update the providers: `terraform -chdir=terraform init -upgrade`, test, commit the changed lock file
- `test_terraform_lock.sh` runs the three scripts with a stand-in Terraform. `destroy-vm.sh` and the username
  lookup of `vm-ssh.sh` were also tried with the real one and the wrong providers installed
- Tested on real VMs after the merge (2026-12-30): `provision-vm.sh` installed two missing providers and set up a
  VM (46 tasks ok, none failed), `vm-ssh.sh` connected to it and `destroy-vm.sh` deleted it.
  `test_vm_ssh.sh` passed 14 of 14 checks in 22 minutes
- After pulling this, run one of the scripts or `terraform -chdir=terraform init` while online. The aliases that
  call Terraform directly, such as `vmplan`, do not install the providers
- code-quality-analyzer: 4.5/5 for code, 4.3/5 for tests (first 3.5/5), 4.5/5 for security and 4.6/5 for
  documentation

## ✅ Resized VM Disks, PR #146 (merged 2026-12-30)

- The disk of the VM `web` was grown from 37 to 42 GiB on 2026-12-30 while it ran: `virsh blockresize`
  on the host, then `growpart` and `resize2fs` in the VM. This was done outside Terraform
- Terraform planned to replace that disk to get back to the default 20 GB, which would have deleted its data.
  `ignore_changes` in `terraform/main.tf` now covers `size` too, so `disk_size` applies to new VMs only
- `terraform plan` for `web` reports no changes with its real memory and vCPUs (6144 MB, 4). With other
  values it still replaces the VM definition, but keeps the disk. Nothing was applied
- `test_base_image.sh` checks the setting. It runs in CI since PR #150
- `docs/MULTI-VM-WORKFLOW.md` describes how to grow a disk
- Re-provision `web` only with its real values, `6144 4`. The defaults would shut it down and recreate it around its disk
- The docs could lead to data loss in other ways too. Growing a disk now uses `--extend`, which refuses to shrink it,
  and no documented command applies or destroys in whatever Terraform workspace happens to be selected
- code-quality-analyzer: 4.5/5 for code, 4.4/5 for tests, 4.4/5 for security and 4.5/5 for documentation (first 3.0/5)
- The host disk is 95% full (14 GB free), and VM disks can still grow into that space

## ✅ Existing Dotfiles, PR #148 (merged 2026-12-30)

- A failed re-run deleted `~/.dotfiles` in an existing VM. Uncommitted changes there were enough, because the clone step
  fails on them. Both playbooks now check first whether the directory exists, and the rollback only removes it when the
  same run created it
- `test_existing_dotfiles.sh` runs the playbooks' own dotfiles and rollback tasks in a throwaway directory. It does not
  run in CI. No VM was re-provisioned with this change
- PR #149 closes the two gaps it left: a successful re-run dropped unpushed commits, and `--test-dotfiles` overwrote the directory
- code-quality-analyzer: 4.5/5 for code, 4.4/5 for tests, 4.2/5 for security and 4.6/5 for documentation (first 4.0/5)

## ✅ Unsaved Dotfiles, PR #149 (merged 2026-12-30)

- A re-run on an existing VM stops when `~/.dotfiles` there has uncommitted changes, unpushed commits or stashes. The check
  is in `pre_tasks`, so Ansible has not changed anything yet, and the rescue message that recommends destroying the VM does not appear
- `provision-vm.sh --overwrite-dotfiles` skips the check and replaces the work. Repeated runs with `--test-dotfiles` need it
  when the directory on the host has uncommitted or unpushed work, because the VM gets a copy of it
- A directory that is not a git repository stops the run too
- Not checked: untracked files. The install script creates some itself
- `test_existing_dotfiles.sh` covers this with the playbooks' own tasks, and `test_rollback_existing_vm.sh` the option. They do
  not run in CI. No VM was re-provisioned with this change
- code-quality-analyzer: 4.5/5 for code, tests and security, and 4.6/5 for documentation (first 4.2/5)

## 🔄 Tests in CI, PR #150

- `tests/run_without_vm.sh` runs all test scripts that need no VM, in CI too (37 seconds there). New scripts are
  included automatically. Terraform is not installed in CI, so the few checks that need it are skipped there
- `test_cloudinit_iso.sh` replaces three scripts. Two called `create-cloudinit-iso.sh` without a username, so
  their security checks could pass for the wrong reason. All three deleted the ISO of any VM named `test-*`
- `test_local_dotfiles.sh` runs to the end after a failure and ignores the Git variables of commit hooks. Before,
  committing from a Git worktree set `core.bare=true` in the main repository. If `git status` says "must be run in a
  work tree", run `git config core.bare false`
- Fixed: a crafted comment in the SSH key could run commands as root while a VM was created, because
  `create-cloudinit-iso.sh` passed it to `sed` unescaped. Not tried on a real VM; the sandbox test covers it
- code-quality-analyzer: 4.0/5 for code, 4.0/5 for tests, 4.5/5 for security and 4.3/5 for documentation. It found
  the bug above, and that the runner could pass when tests did not run. Both fixed, not scored again
- `issues/troubleshooting-docs.md` still shows a disk argument that `provision-vm.sh` does not have. It is an old
  issue draft; the README has the correct command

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

**Tests**: The scripts that need no VM, `test_rollback_integration.sh`, `test_vm_ssh.sh` and the setup of a new
VM have passed since PR #142.
`test-cloudinit.sh` was removed (PR #147): it could not run, and with a username supplied it reported success after
the first of nine checks. `test_vm_ssh.sh` and the setup of a VM cover cloud-init, SSH login and sudo.
`test_rollback_integration.sh` runs again after repairs: it now sets the username,
gives each VM its own workspace, and works on a private copy of the playbook.
`test_vm_ssh.sh` is repaired too.

### Agent Validation Status

PRs #134 to #138:

- [x] security-validator: 2 findings, both fixed
- [x] code-quality-analyzer: 2 findings, both fixed
- [ ] Others: not run

PR #142:

- [x] code-quality-analyzer: scores in the Ansible section, including security
- [ ] Others, including security-validator: not run

PR #144:

- [x] code-quality-analyzer: scores in the Terraform lock file section, including security
- [ ] Others, including security-validator: not run

PR #146:

- [x] code-quality-analyzer: scores in the resized disks section, including security
- [ ] Others, including security-validator: not run

PR #148:

- [x] code-quality-analyzer: scores in the existing dotfiles section, including security
- [ ] Others, including security-validator: not run

PR #149:

- [x] code-quality-analyzer: scores in the unsaved dotfiles section, including security
- [ ] Others, including security-validator: not run

PR #150:

- [x] code-quality-analyzer: scores in the tests in CI section, including security
- [ ] Others, including security-validator: not run

## 🚀 Next Session Priorities

1. Test a re-run on a temporary VM, with approval: clean, with an uncommitted change, and with `--overwrite-dotfiles`
2. Free up space on the host, which is 95% full
3. Update the pinned Terraform version now and then. It was pinned after the attack on HashiCorp's
   build system on 2026-12-05 (HCSEC-2026-64). On 2026-12-15 HashiCorp reported that all its
   published releases are authentic and that it found no evidence of stolen signing keys

## 📝 Startup Prompt for Next Session

```text
Read CLAUDE.md to understand our workflow, then continue from PR #150 (the tests that need no VM run in CI).

**Immediate priority**: Test re-running `provision-vm.sh` on a temporary VM, with approval because it creates a VM (about 1 hour)
**Context**: Re-provisioning keeps the disks of existing VMs and stops when their `~/.dotfiles` has unsaved work; tested without a VM so far
**Reference docs**: SESSION_HANDOVER.md, docs/MULTI-VM-WORKFLOW.md
**Ready state**: PR #150 may still be open, CI passes

**Expected scope**: The three re-runs behave as described. Then a list of what can be deleted on the host, for Doctor Hubert to approve
```
