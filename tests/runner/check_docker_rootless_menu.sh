#!/usr/bin/env bash
set -euo pipefail

repo_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
# shellcheck source=/dev/null
source "$repo_dir/vm_menu/bash_scripts/utils.sh"
# Load just the selector to avoid menu initialization and its ERR trap.
eval "$(sed -n '/^function select_docker_rootless_user()/,/^function install_docker()/p' "$repo_dir/vm_menu/bash_scripts/functions.sh" | sed '$d')"

getent() {
  [[ "$*" == "-s files passwd" ]] || return 1
  printf '%s\n' 'ftp:x:1002:1004::/dev/null:/usr/sbin/nologin' \
    'missing:x:1003:1005::/dev/null/missing:/bin/bash' 'nobody:x:65534:65534::/tmp:/bin/false' \
    'system:x:999:999::/tmp:/bin/bash'
  printf '%s' "$accounts"
}
docker_rootless_user=''
accounts=$'alice:x:1000:1000::/tmp:/bin/bash\n'
select_docker_rootless_user >/dev/null
test "$docker_rootless_user" = alice

accounts+=$'bob:x:1001:1001::/tmp:/bin/bash\n'
select_docker_rootless_user <<< $'invalid\n3\n2' >/dev/null
test "$docker_rootless_user" = bob

if select_docker_rootless_user <<< 0 >/dev/null; then
  echo 'Cancellation unexpectedly succeeded' >&2
  exit 1
fi
test -z "$docker_rootless_user"
if select_docker_rootless_user </dev/null >/dev/null; then
  echo 'EOF unexpectedly succeeded' >&2
  exit 1
fi

accounts=''
if select_docker_rootless_user >/dev/null; then
  echo 'Empty user list unexpectedly succeeded' >&2
  exit 1
fi
test -z "$docker_rootless_user"
echo 'Docker rootless menu checks passed'

# Exercise home preservation and unit discovery without changing services or packages.
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
mkdir -p "$work/alice/.config/systemd/user" "$work/bob"
chmod 0710 "$work/alice"
touch "$work/alice/.config/systemd/user/docker.service"
{
  cat <<'YAML'
- name: Check rootless Docker service discovery
  hosts: localhost
  gather_facts: false
  vars:
    docker_rootless_home: "{{ playbook_dir }}/alice"
    ansible_facts:
      getent_passwd:
        ftp: [x, '1002', '1004', '', /dev/null, /usr/sbin/nologin]
        missing: [x, '1003', '1005', '', "{{ playbook_dir }}/missing", /bin/bash]
        alice: [x, '1000', '1000', '', "{{ playbook_dir }}/alice", /bin/bash]
        bob: [x, '1001', '1001', '', "{{ playbook_dir }}/bob", /bin/bash]
  tasks:
YAML
  sed -n '/^- name: Check for an existing rootless user home directory\./,/^  when: not docker_rootless_home_stat.stat.exists$/s/^/    /p' \
    "$repo_dir/vm_menu/ansible/playbooks/roles/geerlingguy.docker/tasks/rootless.yml"
  cat <<'YAML'
      register: home_result
    - name: Check that the existing site home was left alone
      ansible.builtin.assert:
        that:
          - docker_rootless_home_stat.stat.mode == '0710'
          - home_result is skipped
YAML
  sed -n '/^- name: Find rootless Docker service units$/,/^$/s/^/    /p' \
    "$repo_dir/vm_menu/ansible/playbooks/tasks/delete_docker.yaml"
  cat <<'YAML'
    - name: Check that only existing home directories were searched
      ansible.builtin.assert:
        that:
          - docker_user_units.results | selectattr('stat', 'defined') | map(attribute='item.key') | sort == ['alice', 'bob']
          - docker_user_units.results | selectattr('stat', 'defined') | selectattr('stat.exists') | map(attribute='item.key') | list == ['alice']
YAML
} > "$work/check.yml"
ANSIBLE_LOCAL_TEMP="$work/local" ANSIBLE_REMOTE_TEMP="$work/remote" \
  ansible-playbook --check -i localhost, -c local "$work/check.yml"
