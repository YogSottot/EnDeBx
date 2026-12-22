#!/usr/bin/env bash
set -euo pipefail
root=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
# shellcheck source=/dev/null
source "$root/vm_menu/helpers/repository.sh"
temporary=$(mktemp -d)
trap 'rm -rf -- "$temporary"' EXIT

# Test without contacting external servers.
timeout() {
    [[ $1 == 30 ]]
    shift
    "$@"
}
git() {
    printf '%s\n' "$*" >> "$temporary/calls"
    if [[ $1 == ls-remote ]]; then
        [[ $* == *"$available"* ]]
    elif [[ " $* " == *" clone "* ]]; then
        mkdir -p "${@: -1}"
        [[ ${clone_failure:-N} == N ]]
    elif [[ " $* " == *" sparse-checkout "* ]]; then
        [[ ${checkout_failure:-N} == N ]] || return 1
        local checkout_path="${!#}"
        mkdir -p "$6/$(dirname "${checkout_path#/}")"
        printf 'mirror\n' > "$6/${checkout_path#/}"
    else
        return 1
    fi
}
curl() {
    [[ $* == *"--connect-timeout 30"* ]]
    [[ ${curl_success:-N} == Y ]] || return 22
    printf 'downloaded\n' > "${@: -1}"
}

for available in github.com gitlab.com gitverse.ru gitflic.ru missing; do
    : > "$temporary/calls"
    if endebx_clone main "$temporary/clone" vm_menu https://github.com/YogSottot/EnDeBx.git; then
        [[ $available != missing ]]
        [[ $(tail -1 "$temporary/calls") == *sparse-checkout* ]]
    else
        [[ $available == missing ]]
    fi
    expected=1
    case $available in
        gitlab.com) expected=2 ;;
        gitverse.ru) expected=3 ;;
        gitflic.ru|missing) expected=4 ;;
    esac
    [[ $(grep -c '^ls-remote' "$temporary/calls") == "$expected" ]]
done

available=https
for failure in clone_failure checkout_failure; do
    printf -v "$failure" Y
    if endebx_clone main "$temporary/clone" vm_menu https://github.com/YogSottot/EnDeBx.git; then
        exit 1
    fi
    printf -v "$failure" N
done

curl_success=Y
endebx_download https://example.invalid main update_menu.sh "$temporary/output"
[[ $(cat "$temporary/output") == downloaded ]]
curl_success=N
available=gitverse.ru
endebx_download https://example.invalid main update_menu.sh "$temporary/output"
[[ $(cat "$temporary/output") == mirror ]]
printf 'downloaded\n' > "$temporary/output"
available=missing
if endebx_download https://example.invalid main update_menu.sh "$temporary/output"; then
    exit 1
fi
[[ $(cat "$temporary/output") == downloaded ]]

(
    unset -f git timeout
    git init --quiet --initial-branch=main "$temporary/source"
    mkdir -p "$temporary/source/vm_menu"
    printf 'fixture\n' > "$temporary/source/vm_menu/config.sh"
    git -C "$temporary/source" add .
    git -C "$temporary/source" -c user.name=Test -c user.email=test@example.invalid commit --quiet -m fixture
    endebx_clone main "$temporary/real-clone" vm_menu/config.sh "file://$temporary/source"
    cmp "$temporary/source/vm_menu/config.sh" "$temporary/real-clone/vm_menu/config.sh"
)

# Standalone entrypoints need the same bootstrap before the helper exists.
for script in install_full_environment_fpm.sh \
    repositories/bitrix-gt/security.sh repositories/bitrix-gt/reset_passwords.sh; do
    diff -u <(sed -n '/^endebx_clone() {/,/^}/p' "$root/vm_menu/helpers/repository.sh") \
        <(sed -n '/^endebx_clone() {/,/^}/p' "$root/$script")
done
diff -u <(sed -n '/^endebx_clone() {/,/^}/p' "$root/vm_menu/helpers/repository.sh" | sed 's@refs/heads/@refs/tags/@') \
    <(sed -n '/^endebx_clone() {/,/^}/p' "$root/update_menu.sh")
echo "Repository mirror checks passed"
