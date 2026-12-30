#!/bin/bash
# ABOUTME: Tests that a re-run keeps work in the dotfiles directory of an existing VM
# Runs each playbook's own dotfiles and rollback tasks against throwaway directories

set -euo pipefail

PROJECT_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
WORK_DIR=$(mktemp -d)
trap 'rm -rf "$WORK_DIR"' EXIT
TESTS_FAILED=0

# The user's own git settings must not affect the test
export GIT_CONFIG_GLOBAL=/dev/null
export GIT_AUTHOR_NAME=tester GIT_AUTHOR_EMAIL=tester@example.com
export GIT_COMMITTER_NAME=tester GIT_COMMITTER_EMAIL=tester@example.com

create_source() {
    local version
    git init -q "$WORK_DIR/source"
    for version in first second third; do
        echo "$version" > "$WORK_DIR/source/.zshrc"
        git -C "$WORK_DIR/source" add .zshrc
        git -C "$WORK_DIR/source" commit -q -m "Set zshrc to $version"
        git -C "$WORK_DIR/source" tag "$version"
    done
}

# Keep the tasks that check, copy, clone and remove the dotfiles; the others change the machine they run on
extract_dotfiles_tasks() {
    python3 - "$1" "$2" "$WORK_DIR" << 'EOF'
import sys

import yaml

with open(sys.argv[1]) as playbook:
    source = yaml.safe_load(playbook)[0]
block = source["tasks"][0]


def dotfiles_tasks(tasks, modules):
    for task in tasks:
        used = {key.rpartition(".")[2] for key in task}
        uses_directory = "{{ dotfiles_dir }}" in map(str, find_paths(task))
        if used & modules and (uses_directory or "dotfiles_work" in str(task.get("when"))):
            yield stand_in_for_copy(
                {key: value for key, value in task.items() if not key.startswith("become")}
            )


# Copying from the host needs a VM; this overwrites the same file
def stand_in_for_copy(task):
    for key in list(task):
        if key.rpartition(".")[2] == "synchronize":
            del task[key]
            task["ansible.builtin.shell"] = "mkdir -p {{ dotfiles_dir }} && echo host > {{ dotfiles_dir }}/.zshrc"
    return task


def find_paths(task):
    for value in task.values():
        if isinstance(value, dict):
            yield from (value[key] for key in ("path", "dest", "chdir") if key in value)


for task in source.get("pre_tasks", []):
    # Git refuses to work in a directory of another user
    if any(key.endswith("shell") for key in task) and task.get("become_user") != "{{ ansible_user }}":
        sys.exit("The check for unsaved work must run as the VM user")
checks = list(dotfiles_tasks(source.get("pre_tasks", []), {"stat", "shell", "fail"}))
tasks = list(dotfiles_tasks(block["block"], {"synchronize", "git"}))
rescue = list(dotfiles_tasks(block["rescue"], {"file"}))
if not tasks or not rescue:
    sys.exit("The playbook has no dotfiles tasks")
tasks.append({"name": "Later step", "ansible.builtin.command": "false", "when": "later_step_fails | bool"})
play = {
    "hosts": "localhost",
    "connection": "local",
    "gather_facts": False,
    "vars": {"dotfiles_repo": f"file://{sys.argv[3]}/source", "dotfiles_dir": f"{sys.argv[3]}/vm"},
    "pre_tasks": checks,
    "tasks": [{"block": tasks, "rescue": rescue}],
}
with open(sys.argv[2], "w") as output:
    yaml.safe_dump([play], output, sort_keys=False)
EOF
}

# Run the tasks; $1 tells whether a later step fails, the rest are extra options
run_tasks() {
    ansible-playbook -i localhost, "$WORK_DIR/play.yml" -e "later_step_fails=$1" "${@:2}" \
        > "$WORK_DIR/output.log" 2>&1 || true
}

stopped() {
    grep -qE '(failed|rescued)=1' "$WORK_DIR/output.log"
}

# The failure message of the rollback recommends destroying the VM, which would lose the work
stopped_before_provisioning() {
    stopped && ! grep -q 'rescued=1' "$WORK_DIR/output.log"
}

report() {
    if "${@:2}"; then
        echo "✓ $playbook: $1"
    else
        echo "✗ $playbook: $1"
        TESTS_FAILED=$((TESTS_FAILED + 1))
    fi
}

vm_git() {
    git -C "$WORK_DIR/vm" "$@"
}

change_kept() {
    stopped && grep -q "my change" "$WORK_DIR/vm/.zshrc" 2> /dev/null
}

commit_kept() {
    stopped && grep -q "my commit" <<< "$(vm_git log --format=%s -1 2> /dev/null)"
}

topic_kept() {
    stopped && grep -q "my commit" <<< "$(vm_git log --format=%s -1 topic 2> /dev/null)" &&
        ! grep -q host "$WORK_DIR/vm/.zshrc"
}

stash_kept() {
    stopped && [ -n "$(vm_git stash list 2> /dev/null)" ] && ! grep -q host "$WORK_DIR/vm/.zshrc"
}

explains_how_to_continue() {
    grep -q "\.zshrc" "$WORK_DIR/output.log" && grep -q -- "--overwrite-dotfiles" "$WORK_DIR/output.log"
}

# The whole run succeeded and the file has this content
updated_to() {
    ! stopped && [ "$(cat "$WORK_DIR/vm/.zshrc")" = "$1" ]
}

directory_kept() {
    stopped && [ -e "$WORK_DIR/vm/.zshrc" ]
}

directory_removed() {
    stopped && [ ! -e "$WORK_DIR/vm" ]
}

# An existing VM, one version behind the source
set_up_vm() {
    rm -rf "$WORK_DIR/vm"
    git -C "$WORK_DIR/source" reset -q --hard first
    git clone -q --depth 1 "file://$WORK_DIR/source" "$WORK_DIR/vm"
    touch "$WORK_DIR/vm/.install_complete"
    git -C "$WORK_DIR/source" reset -q --hard second
}

LOCAL=(-e dotfiles_local_path=/given)
OVERWRITE=(-e dotfiles_overwrite=true)

# Each playbook gets its own directory, so that they can run at the same time
test_playbook() {
    playbook="$1"
    WORK_DIR="$WORK_DIR/$1"
    mkdir "$WORK_DIR"
    create_source
    extract_dotfiles_tasks "$PROJECT_ROOT/ansible/$playbook" "$WORK_DIR/play.yml"

    set_up_vm
    run_tasks false
    report "dotfiles without own work are updated" updated_to "second"
    git -C "$WORK_DIR/source" reset -q --hard third
    run_tasks false
    report "and can be updated again" updated_to "third"

    set_up_vm
    echo "my change" >> "$WORK_DIR/vm/.zshrc"
    run_tasks false
    report "uncommitted changes stop a re-run" change_kept
    report "the error names the file and the way to continue" explains_how_to_continue
    report "the VM is not provisioned or rolled back" stopped_before_provisioning
    run_tasks false "${LOCAL[@]}"
    report "uncommitted changes stop a copy of local dotfiles" change_kept
    run_tasks false "${LOCAL[@]}" "${OVERWRITE[@]}"
    report "a copy of local dotfiles replaces them on request" updated_to "host"

    set_up_vm
    echo "my change" >> "$WORK_DIR/vm/.zshrc"
    run_tasks false "${OVERWRITE[@]}"
    report "a re-run replaces them on request" updated_to "second"

    set_up_vm
    vm_git commit -q --allow-empty -m "my commit"
    run_tasks false
    report "unpushed commits stop a re-run" commit_kept
    run_tasks false "${LOCAL[@]}"
    report "unpushed commits stop a copy of local dotfiles" commit_kept

    set_up_vm
    vm_git switch -q --detach
    vm_git commit -q --allow-empty -m "my commit"
    run_tasks false "${LOCAL[@]}"
    report "unpushed commits outside a branch stop a copy of local dotfiles" commit_kept

    set_up_vm
    vm_git switch -q -c topic
    vm_git commit -q --allow-empty -m "my commit"
    vm_git switch -q -
    run_tasks false "${LOCAL[@]}"
    report "unpushed commits on another branch stop a copy of local dotfiles" topic_kept

    set_up_vm
    echo "my change" >> "$WORK_DIR/vm/.zshrc"
    vm_git stash -q
    run_tasks false "${LOCAL[@]}"
    report "stashed changes stop a copy of local dotfiles" stash_kept

    # The parent directory being a repository must not hide this
    set_up_vm
    git init -q "$WORK_DIR"
    rm -rf "$WORK_DIR/vm/.git"
    echo "my change" >> "$WORK_DIR/vm/.zshrc"
    run_tasks false "${LOCAL[@]}"
    report "a directory without git stops a copy of local dotfiles" change_kept
    report "and the VM is not provisioned or rolled back" stopped_before_provisioning
    report "and the error says why" grep -q "not a git repository" "$WORK_DIR/output.log"

    set_up_vm
    run_tasks true "${OVERWRITE[@]}"
    report "existing dotfiles survive when a later step fails" directory_kept

    rm -rf "$WORK_DIR/vm"
    run_tasks true
    report "a new VM's dotfiles are removed when a later step fails" directory_removed

    run_tasks true "${LOCAL[@]}"
    report "a new VM's copied local dotfiles are removed when a later step fails" directory_removed

    [ "$TESTS_FAILED" -eq 0 ]
}

(test_playbook playbook.yml) > "$WORK_DIR/first.log" 2>&1 &
FIRST=$!
(test_playbook playbook-minimal-test.yml) > "$WORK_DIR/second.log" 2>&1 &
SECOND=$!
STATUS=0
wait "$FIRST" || STATUS=1
wait "$SECOND" || STATUS=1
cat "$WORK_DIR/first.log" "$WORK_DIR/second.log"
exit "$STATUS"
