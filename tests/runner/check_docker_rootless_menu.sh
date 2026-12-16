#!/usr/bin/env bash
set -euo pipefail

repo_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
# Load just the selector to avoid menu initialization and its ERR trap.
eval "$(sed -n '/^function select_docker_rootless_user()/,/^function install_docker()/p' "$repo_dir/vm_menu/bash_scripts/functions.sh" | sed '$d')"

awk() { printf '%s' "$accounts"; }
docker_rootless_user=''
accounts=$'alice\n'
select_docker_rootless_user >/dev/null
test "$docker_rootless_user" = alice

accounts=$'alice\nbob\n'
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
