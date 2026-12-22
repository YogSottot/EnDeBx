#!/usr/bin/env bash
set -euo pipefail

root=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
export work

if grep -qi cloudflare "$root/install_full_environment_fpm.sh"; then
    echo "Cloudflare must be installed only through the menu" >&2
    exit 1
fi

scripts="$work/EnDeBx/repositories/bitrix-gt"
mkdir -p "$scripts" "$work/bash_scripts" "$work/helpers"
sed "s|/etc/nginx/bx/maps/cloudflare.conf|$work/cloudflare.conf|" \
    "$root/repositories/bitrix-gt/cloudflare_ip_updater.sh" > "$scripts/cloudflare_ip_updater.sh"
printf '#!/bin/bash\ntouch "%s/firewall-ran"\n' "$work" > "$scripts/cloudflare_firewalld.sh"
cp "$root/vm_menu/bash_scripts/"{functions,utils}.sh "$work/bash_scripts/"
cp "$root/vm_menu/helpers/repository.sh" "$work/helpers/"
sed -e "s|/root/EnDeBx|$work/EnDeBx|g" -e "s|/etc/cron.monthly|$work/cron.monthly|g" \
    -e "s|/opt/backup|$work/backup|g" "$root/vm_menu/bash_scripts/actions.sh" > "$work/bash_scripts/actions.sh"

cat > "$work/menu" <<'MENU'
source "$work/bash_scripts/functions.sh"
BS_BRANCH_UPDATE_MENU=main
clear() { :; }
detect_os() { OS_DISTRO=$distro; }
main_menu() { echo returned; }
install_deadsnakes_ppa() { echo ubuntu-repo; }
install_debian_repo_on_astra_linux() { echo astra-repo; }
endebx_download() {
    echo "$3" >> "$work/downloads"
    [[ "$2" == main && "$1" == "https://raw.githubusercontent.com/YogSottot/EnDeBx/main/$3" ]] || return 1
    cp "$work/source/$3" "$4"
}
menu_install_extensions
MENU

curl() {
    [[ "$*" == *"--connect-timeout 5 --max-time 15 https://api.cloudflare.com/client/v4/ips"* ]] || return 2
    echo request >> "$work/calls"
    case "$scenario" in
        timeout) echo "curl: timeout" >&2; return 28 ;;
        retry) if [ "$(wc -l < "$work/calls")" -lt 3 ]; then return 22; fi ;;
        invalid) echo 'not json' > "${!#}"; return ;;
        error) echo '{"success":false}' > "${!#}"; return ;;
        local_error) return 23 ;;
    esac
    local v6='"2001:db8::/32"'
    case "$scenario" in
        empty) v6='' ;;
        wrong_family) v6='"192.0.2.0/24"' ;;
        bad_cidr) v6='"2001:db8::/129"' ;;
    esac
    printf '{"success":true,"result":{"ipv4_cidrs":["192.0.2.0/24"],"ipv6_cidrs":[%s]}}\n' "$v6" > "${!#}"
}
sleep() { [[ $1 == 2 ]]; }
nginx() {
    echo "nginx $*" >> "$work/services"
    [[ "$scenario" != nginx_error ]]
}
systemctl() {
    echo "systemctl $*" >> "$work/services"
    [[ "$scenario" != reload_error ]]
}
export -f curl sleep nginx systemctl
export scenario distro=debian
run_menu() {
    timeout 10 bash -euo pipefail "$work/menu" <<< "$1" > "$work/log" 2>&1 || { cat "$work/log"; exit 1; }
    grep -Fq '10) Install/Update Cloudflare IP scripts' "$work/log"
    grep -q returned "$work/log"
}

run_menu $'10\nN\n0'
[[ ! -e "$work/cron.monthly" && ! -e "$work/backup" && ! -e "$work/downloads" ]]
for distro in ubuntu astra; do
    run_menu $'11\n0'
    grep -q "11) Install/Delete" "$work/log"
    grep -q "$distro-repo" "$work/log"
done
distro=debian

for scenario in success retry timeout invalid error empty wrong_family bad_cidr local_error nginx_error reload_error; do
    echo "Testing Cloudflare update: $scenario"
    echo original > "$work/cloudflare.conf"
    : > "$work/calls"
    : > "$work/services"
    run_menu $'10\nY\n\n0'
    [[ -x "$work/cron.monthly/cloudflare_ip_updater.sh" && -x "$work/backup/cloudflare_firewalld.sh" ]]
    [[ ! -e "$work/firewall-ran" && -f "$work/backup/cloudflare_custom_ip.txt" ]]
    if [[ $scenario == success ]]; then
        echo custom > "$work/backup/cloudflare_custom_ip.txt"
    else
        grep -Fxq custom "$work/backup/cloudflare_custom_ip.txt"
    fi
    attempts=$(wc -l < "$work/calls")
    case "$scenario" in
        success|retry)
            grep -q 'nginx trusted networks updated' "$work/log"
            if [[ "$scenario" == retry ]]; then [[ $attempts == 3 ]]; else [[ $attempts == 1 ]]; fi
            grep -Fxq 'set_real_ip_from 192.0.2.0/24;' "$work/cloudflare.conf"
            grep -Fxq 'set_real_ip_from 2001:db8::/32;' "$work/cloudflare.conf"
            [[ $(cat "$work/services") == $'nginx -t\nsystemctl reload nginx.service' ]]
            ;;
        local_error|nginx_error|reload_error)
            [[ $attempts == 1 && $(cat "$work/cloudflare.conf") == original ]]
            grep -q 'updating nginx failed' "$work/log"
            ;;
        *)
            [[ $attempts == 3 && ! -s "$work/services" ]]
            [[ $(cat "$work/cloudflare.conf") == original ]]
            grep -q 'WARNING:.*Cloudflare' "$work/log"
            if [[ "$scenario" == timeout ]]; then
                grep -q 'curl: timeout' "$work/log"
            else
                grep -q 'Invalid Cloudflare API response' "$work/log"
            fi
            ;;
    esac
done

[[ ! -e "$work/downloads" ]]
mv "$work/EnDeBx" "$work/source"
scenario=success
run_menu $'10\ny\n\n0'
[[ $(wc -l < "$work/downloads") == 2 ]]
grep -q 'nginx trusted networks updated' "$work/log"
mv "$work/source/repositories/bitrix-gt/cloudflare_firewalld.sh" "$work/unavailable"
: > "$work/calls"
run_menu $'10\nY\n\n0'
grep -q 'Failed to install Cloudflare' "$work/log"
[[ ! -s "$work/calls" && ! -e "$work/firewall-ran" ]]
echo "Cloudflare IP checks passed"
