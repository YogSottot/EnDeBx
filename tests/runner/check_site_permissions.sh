#!/usr/bin/env bash
# Run on the test VM via remote_ssh bash -s.
set -euo pipefail
# shellcheck source=/dev/null
source /root/vm_menu/bash_scripts/config.sh
if [[ -f /root/.env.menu ]]; then
  # shellcheck source=/dev/null
  source /root/.env.menu
fi

fail() {
  echo "Site permissions check failed: $*" >&2
  exit 1
}

fetch_probe() {
  curl --noproxy '*' --connect-to '::127.0.0.1:' --max-time 15 --max-redirs 3 \
    --proto '=http,https' -kfLsS "http://$1/$2/$3"
}

check_site() (
  local root=$1 domain=$2 user=$3 group=$4 home private probe name
  home=$(dirname "$root")
  echo "Checking site permissions for $domain ($user)"
  [[ $(stat -c '%U:%G:%a' "$home") == "$user:www-data:710" ]] ||
    fail "$(stat -c '%n %U:%G %a' "$home"), expected $user:www-data 710"
  [[ $(stat -c '%U:%G' "$root") == "$user:$group" ]] || fail "wrong owner/group on $root"
  runuser -u www-data -- test -x "$home" || fail "www-data cannot traverse $home"
  if [[ $user != www-data ]] && runuser -u www-data -- test -r "$home"; then
    fail "www-data can list $home"
  fi
  for private in "$root/bitrix/.settings.php" "$root/bitrix/php_interface/dbconn.php"; do
    [[ $(stat -Lc '%U:%G:%a' "$private") == "$user:$group:600" ]] ||
      fail "expected $user:$group 600 on $private"
    runuser -u "$user" -- test -r "$private" || fail "$user cannot read $private"
    if [[ $user != www-data ]] && runuser -u www-data -- test -r "$private"; then
      fail "www-data can read $private"
    fi
  done

  probe=$(runuser -u "$user" -- mktemp -d "$root/endebx-check-XXXXXXXX")
  trap 'runuser -u "$user" -- rm -rf -- "$probe"' EXIT
  name=${probe##*/}
  # The site user's shell expands the positional arguments.
  # shellcheck disable=SC2016
  runuser -u "$user" -- bash -c 'cd "$1" && chmod 0755 . && umask 022 && echo "$2" > probe.css && cat > probe.php' _ "$probe" "$name" <<'PHP'
<?php
if (PHP_SAPI !== 'fpm-fcgi' || !is_readable(dirname(__DIR__) . '/bitrix/.settings.php')
    || file_put_contents(__DIR__ . '/written', 'ok') !== 2) {
    http_response_code(500);
    exit;
}
echo basename(__DIR__);
PHP
  [[ $(fetch_probe "$domain" "$name" probe.css) == "$name" ]] || fail "static file on $domain"
  [[ $(fetch_probe "$domain" "$name" probe.php) == "$name" ]] || fail "PHP-FPM on $domain"
  [[ $(stat -c '%U:%G' "$probe/written") == "$user:$group" ]] || fail "wrong PHP-FPM user on $domain"
)

check_isolation() {
  local user=$1 root=$2
  [[ $user != www-data ]] || return 0
  if runuser -u "$user" -- test -x "$(dirname "$root")" ||
     runuser -u "$user" -- test -r "$root/index.php"; then
    fail "$user can access another user's site $root"
  fi
}

check_site "$BS_PATH_DEFAULT_SITE" "${TEST_MENU_DEFAULT_DOMAIN:-localhost}" "$BS_USER_SERVER_SITES" "$BS_GROUP_USER_SERVER_SITES"
if [[ $1 == default || ( $1 == existing && ! -d ${TEST_MENU_FULL_PATH:-} ) ]]; then
  exit 0
fi
[[ $BS_USER_SERVER_SITES != "$TEST_MENU_FULL_USER" ]] || fail "isolation requires distinct site users"
check_site "$TEST_MENU_FULL_PATH" "$TEST_MENU_FULL_DOMAIN" "$TEST_MENU_FULL_USER" "$TEST_MENU_FULL_USER"
check_isolation "$BS_USER_SERVER_SITES" "$TEST_MENU_FULL_PATH"
check_isolation "$TEST_MENU_FULL_USER" "$BS_PATH_DEFAULT_SITE"
check_site "$BS_PATH_SITES/$TEST_MENU_LINK_DEFAULT_DOMAIN" "$TEST_MENU_LINK_DEFAULT_DOMAIN" "$BS_USER_SERVER_SITES" "$BS_GROUP_USER_SERVER_SITES"
check_site "${TEST_MENU_FULL_PATH%/*}/$TEST_MENU_LINK_FULL_DOMAIN" "$TEST_MENU_LINK_FULL_DOMAIN" "$TEST_MENU_FULL_USER" "$TEST_MENU_FULL_USER"
