#!/usr/bin/env bash
set -euo pipefail

export DEBIAN_FRONTEND=noninteractive
export APT_LISTCHANGES_FRONTEND=none

endebx_clone() {
    local branch="$1" destination="$2" path="$3" primary="$4"
    local repository previous=""
    for repository in "$primary" \
        "https://gitlab.com/YogSottot/EnDeBx.git" \
        "https://gitverse.ru/YogSottot/EnDeBx.git" \
        "https://gitflic.ru/project/yogsottot/endebx.git"; do
        [[ "$repository" == "$previous" ]] && continue
        previous="$repository"
        echo "Trying repository: $repository" >&2
        if GIT_TERMINAL_PROMPT=0 timeout 30 git ls-remote --exit-code "$repository" "refs/tags/$branch" >/dev/null; then
            rm -rf -- "${destination:?}"
            if GIT_TERMINAL_PROMPT=0 git -c http.lowSpeedLimit=1 -c http.lowSpeedTime=30 clone \
                --branch="$branch" --depth=1 --filter=blob:none --sparse \
                "$repository" "$destination" &&
                GIT_TERMINAL_PROMPT=0 git -c http.lowSpeedLimit=1 -c http.lowSpeedTime=30 \
                    -C "$destination" sparse-checkout set --no-cone "/$path"; then
                return 0
            fi
        fi
        echo "Repository unavailable: $repository" >&2
    done
    echo "Unable to download EnDeBx from any repository" >&2
    return 1
}

readonly REPO_URL="https://github.com/YogSottot/EnDeBx.git"

# Empty values track the latest release; otherwise specify the final supported tag.
declare -A LAST_SUPPORTED_MENU_TAG=(
    ["debian:12"]=""
    ["debian:13"]=""
    ["ubuntu:24.04"]=""
    ["ubuntu:26.04"]=""
    ["astra:1.8"]=""
)

menu_release_info() {
    local ID="" VERSION_ID="" repository tags tag os_key limit
    # shellcheck source=/dev/null
    source /etc/os-release
    os_key="${ID}:${VERSION_ID}"
    if [[ "$ID" == astra && "$VERSION_ID" == 1.8* ]]; then
        os_key="astra:1.8"
    fi
    limit="${LAST_SUPPORTED_MENU_TAG[$os_key]:-}"
    for repository in "$REPO_URL" \
        "https://gitlab.com/YogSottot/EnDeBx.git" \
        "https://gitverse.ru/YogSottot/EnDeBx.git" \
        "https://gitflic.ru/project/yogsottot/endebx.git"; do
        if ! tags=$(GIT_TERMINAL_PROMPT=0 timeout 30 git ls-remote --tags --refs "$repository"); then
            continue
        fi
        tags=$(printf '%s\n' "$tags" | awk '{sub("refs/tags/", "", $2); print $2}' |
            LC_ALL=C sort -Vr)
        if [[ -n "$limit" ]]; then
            tag=$(printf '%s\n' "$tags" | awk -v tag="$limit" '$0 == tag {print; exit}')
        else
            tag=$(printf '%s\n' "$tags" | awk '/^v?[0-9]+\.[0-9]+\.[0-9]+(-stable)?$/ {print; exit}')
        fi
        [[ -n "$tag" ]] || continue
        printf '%s\n%s\n' "$tag" "$limit"
        return 0
    done
    echo "Unable to find a supported EnDeBx release tag" >&2
    return 1
}

readonly DIR_NAME="vm_menu"
readonly DEST_DIR="/root"
readonly BACKUP_DIR="${DEST_DIR}/backup_vm_menu"
readonly TMP_CLONE_DIR="${DEST_DIR}/EnDeBx"

readonly FULL_MENU_PATH="${DEST_DIR}/${DIR_NAME}/menu.sh"

log() {
    echo "[INFO] $*"
}

die() {
    echo "[ERROR] $*" >&2
    exit 1
}

require_root() {
    [[ $EUID -eq 0 ]] || die "Run as root"
}

timestamp() {
    date "+%Y-%m-%d_%H-%M-%S"
}

backup_menu() {
    local source="${DEST_DIR}/${DIR_NAME}"
    archive="${BACKUP_DIR}/${DIR_NAME}_$(timestamp).tar.gz"

    if [[ -d "${source}" ]]; then
        mkdir -p "${BACKUP_DIR}" || return 1

        if tar -czf "${archive}" -C "${DEST_DIR}" "${DIR_NAME}"; then
            rm -rf -- "${source}"
            log "Backup created: ${archive}"
        else
            rm -f -- "${archive}"
            log "ERROR: Failed to create backup"
            return 1
        fi
    else
        log "No existing menu to backup"
    fi
}

clone_repo() {
    rm -rf "${TMP_CLONE_DIR}"

    endebx_clone "${MENU_TAG}" "${TMP_CLONE_DIR}" "${DIR_NAME}" "${REPO_URL}"
    cd "${TMP_CLONE_DIR}"
}

deploy_menu() {
    rm -rf "${DEST_DIR:?}/${DIR_NAME:?}"
    mv "${TMP_CLONE_DIR}/${DIR_NAME}" "${DEST_DIR}/"
    chmod -R +x "${DEST_DIR}/${DIR_NAME}"
    rm -rf "${TMP_CLONE_DIR}"

    ln -sf "${FULL_MENU_PATH}" "${DEST_DIR}/menu.sh"
    cd "$DEST_DIR"
}

load_config() {
    # shellcheck source=/dev/null
    source "${DEST_DIR}/${DIR_NAME}/bash_scripts/config.sh"

    if [[ -f "${DEST_DIR}/.env.menu" ]]; then
        # shellcheck source=/dev/null
        source "${DEST_DIR}/.env.menu"
    fi
}

migrate_site_permissions() {
    local helper="${DEST_DIR}/${DIR_NAME}/helpers/site_permissions.py"
    if [[ ! -f "$helper" ]]; then
        log "WARNING: release $MENU_TAG does not support site permission migration"
        return 0
    fi
    python3 "$helper" "$BS_PATH_USER_HOME_PREFIX" "$BS_PATH_SITES" \
        "$BS_USER_SERVER_SITES" "$BS_GROUP_USER_SERVER_SITES" \
        --update "$BS_PATH_DEFAULT_SITE" "$BS_PATH_NGINX_SITES_CONF"
}

update_nginx() {
    cp -f \
        "${DEST_DIR}/${DIR_NAME}/ansible/playbooks/roles/geerlingguy.nginx_config/files/nginx/bx/conf/bitrix_general.conf" \
        "${BS_PATH_NGINX}/conf/bitrix_general.conf"

    cp -f \
        "${DEST_DIR}/${DIR_NAME}/ansible/playbooks/roles/geerlingguy.nginx_config/files/nginx/bx/conf_fpm/bitrix_general.conf" \
        "${BS_PATH_NGINX}/conf_fpm/bitrix_general.conf"

    cp -f \
        "${DEST_DIR}/${DIR_NAME}/ansible/playbooks/roles/geerlingguy.nginx_config/files/nginx/bx/maps/resize_cache.conf" \
        "${BS_PATH_NGINX}/maps/resize_cache.conf"

    local roles="${DEST_DIR}/${DIR_NAME}/ansible/playbooks/roles"
    local custom_conf="$roles/create_site/files/nginx_files/custom_conf.d"
    local apache_redirect="$custom_conf/section_listen_https/apache-redirect.conf"
    if [[ -f "$apache_redirect" ]]; then
        install -D -m 0644 "$apache_redirect" "${BS_PATH_NGINX}/../custom_conf.d/section_listen_https/apache-redirect.conf"
    fi

    local seo_map="$roles/geerlingguy.nginx_config/files/nginx/bx/maps/seo-proxy-redirect.conf"
    local seo_rules="section_listen_http_and_https/seo/canonical-redirect.conf"
    if [[ -f "$seo_map" && -f "$BS_PATH_NGINX/maps/canonical-redirect.conf" ]]; then
        install -m 0644 "$seo_map" "$BS_PATH_NGINX/maps/seo-proxy-redirect.conf"
        install -D -m 0644 "$custom_conf/$seo_rules" "$BS_PATH_NGINX/../custom_conf.d/$seo_rules"
    fi

    touch "${BS_PATH_NGINX}/custom_ip.conf"

    "${BS_SERVICE_NGINX_NAME}" -t
    systemctl reload "${BS_SERVICE_NGINX_NAME}.service"
}

remove_zstd() {
    rm -f "/etc/${BS_SERVICE_NGINX_NAME}/custom_conf.d/section_http/zstd.conf"
    apt-get -y -o Dpkg::Options::="--force-confdef" \
            -o Dpkg::Options::="--force-confold" purge libnginx-mod-http-zstd || true
}

setup_ansible() {
    export DEBIAN_FRONTEND=noninteractive
    export APT_LISTCHANGES_FRONTEND=none
    # check ansible installation
    # --- remove ansible if installed via apt ---
    if dpkg -s ansible >/dev/null 2>&1; then
        echo "Purging system ansible package..."
        apt-get -y \
            -o Dpkg::Options::="--force-confdef" \
            -o Dpkg::Options::="--force-confold" \
            purge ansible
        apt-get -y autoremove
    else
        echo "No apt ansible package installed."
    fi

    # Make sure pipx itself exists
    export PATH="$PATH:/root/.local/bin"
    if ! command -v pipx >/dev/null 2>&1; then
        apt-get update && apt-get -y -o Dpkg::Options::="--force-confdef" \
            -o Dpkg::Options::="--force-confold" install pipx
        pipx ensurepath >/dev/null 2>&1 || true
    fi
    # check ansible installation
    REQUIRED_INJECTS=(
        jmespath
        passlib
        python-debian
        psycopg2-binary
        ipaddress
    )

    if pipx list | grep -q "package ansible "; then
        ANSIBLE_INSTALLED_VERSION=$(pipx list | grep "package ansible " | awk '{print $3}' | tr -d ',')

        if [ "$ANSIBLE_INSTALLED_VERSION" != "$BS_ANSIBLE_REQUIRED_VERSION" ]; then
            echo "Reinstalling ansible $BS_ANSIBLE_REQUIRED_VERSION (found $ANSIBLE_INSTALLED_VERSION)..."
            pipx uninstall ansible
            pipx install --include-deps "ansible==$BS_ANSIBLE_REQUIRED_VERSION"
            pipx inject ansible "${REQUIRED_INJECTS[@]}"
        else
            MISSING_PACKAGES=()

            for pkg in "${REQUIRED_INJECTS[@]}"; do
                if ! pipx runpip ansible show "$pkg" >/dev/null 2>&1; then
                    MISSING_PACKAGES+=("$pkg")
                fi
            done

            if [ ${#MISSING_PACKAGES[@]} -gt 0 ]; then
                echo "Injecting missing packages: ${MISSING_PACKAGES[*]}"
                pipx inject ansible "${MISSING_PACKAGES[@]}"
            else
                echo "Ansible $BS_ANSIBLE_REQUIRED_VERSION already installed with all required packages."
            fi
        fi
    else
        echo "Installing ansible $BS_ANSIBLE_REQUIRED_VERSION..."
        pipx install --include-deps "ansible==$BS_ANSIBLE_REQUIRED_VERSION"
        pipx inject ansible "${REQUIRED_INJECTS[@]}"
    fi
}

reload_php_fpm_services() {
    local php_version="$1"
    local service_name=""

    for service_name in "php${php_version}-fpm.service" "php${php_version}-fpm-xdebug.service"; do
        if systemctl list-unit-files "${service_name}" --no-legend 2>/dev/null | grep -q "^${service_name}[[:space:]]"; then
            systemctl try-reload-or-restart "${service_name}"
        fi
    done
}

disable_xdebug_for_installed_php_versions() {
    local xdebug_found=0
    local php_version=""
    local php_version_dir=""
    local php_sapi=""
    local php_sapi_dir=""

    if [[ ! -d /etc/php ]]; then
        log "Directory /etc/php not found, skipping xdebug disable"
        return 0
    fi
    command -v phpdismod >/dev/null 2>&1 || die "phpdismod not found"

    while IFS= read -r php_version_dir; do
        php_version="${php_version_dir##*/}"

        while IFS= read -r php_sapi_dir; do
            [[ -d "${php_sapi_dir}/conf.d" ]] || continue

            php_sapi="${php_sapi_dir##*/}"
            if compgen -G "${php_sapi_dir}/conf.d/*-xdebug.ini" >/dev/null; then
                phpdismod -v "${php_version}" -s "${php_sapi}" xdebug
                log "Disabled xdebug for PHP ${php_version} (${php_sapi})"
                xdebug_found=1

                if [[ "${php_sapi}" == "fpm" ]]; then
                    reload_php_fpm_services "${php_version}"
                fi
            fi
        done < <(find "${php_version_dir}" -mindepth 1 -maxdepth 1 -type d | sort)
    done < <(find /etc/php -mindepth 1 -maxdepth 1 -type d | sort)

    if [[ "${xdebug_found}" -eq 0 ]]; then
        log "No enabled xdebug configs found for installed PHP versions"
    fi
}

run_a2dismod() {
    # make sure apache modules disabled
    a2dismod --force deflate filter negotiation
}

apache_fix_site() {
    local APACHE_SITE="/etc/apache2/sites-available/${BS_DEFAULT_SITE_NAME}.conf"

    [ -f "$APACHE_SITE" ] || return 0
    # Удалить ServerName * и ServerAlias *
    sed -i -E '/^[[:space:]]*Server(Name|Alias)[[:space:]]+\*/d' "$APACHE_SITE"

    # Заменить *:8090 на 127.0.0.1:8091
    sed -i 's|\*:8090|127.0.0.1:8091|g' "$APACHE_SITE"
}

apache_fix_ports() {
    local APACHE_PORTS="/etc/apache2/ports.conf"
    [ -f "$APACHE_PORTS" ] || return 0
    # Удалить Listen 127.0.0.1:*
    sed -i -E '/^[[:space:]]*Listen[[:space:]]+127\.0\.0\.1:.*/d' "$APACHE_PORTS"

    # Добавить Listen 127.0.0.1:8090 если нет
    grep -q '^Listen 127\.0\.0\.1:8090$' "$APACHE_PORTS" || \
        echo 'Listen 127.0.0.1:8090' >> "$APACHE_PORTS"

    # Добавить Listen 127.0.0.1:8091 если нет
    grep -q '^Listen 127\.0\.0\.1:8091$' "$APACHE_PORTS" || \
        echo 'Listen 127.0.0.1:8091' >> "$APACHE_PORTS"
}

apache_restart() {
    apache2ctl -t
    systemctl restart apache2.service
}

nginx_fix_site() {
    local NGINX_SITE="${BS_PATH_NGINX_SITES_CONF}/${BS_DEFAULT_SITE_NAME}.conf"
    [ -f "$NGINX_SITE" ] || return 0
    # Заменить 127.0.0.1:8090 на 127.0.0.1:8091
    sed -i 's|127\.0\.0\.1:8090|127.0.0.1:8091|g' "$NGINX_SITE"
}

nginx_reload() {
    "${BS_SERVICE_NGINX_NAME}" -t
    systemctl reload "${BS_SERVICE_NGINX_NAME}.service"
}

logrotate_fix_owner() {
    chown root: /etc/logrotate.d/*
}

fix_push_logrotate() {
    local file="/etc/logrotate.d/push-server"

    [ -f "$file" ] || return 0

    sed -i '/systemctl/s/\brestart\b/try-restart/' "$file"
}

fix_fzf_key_bindings() {
    local file

    for file in /root/.bashrc /etc/skel/.bashrc "${BS_PATH_USER_HOME_PREFIX}"/*/.bashrc; do
        [ -f "$file" ] || continue

        sed -i 's|^\([[:space:]]*\)source /usr/share/doc/fzf/examples/key-bindings\.bash[[:space:]]*$|\1[ -f /usr/share/doc/fzf/examples/key-bindings.bash ] \&\& source /usr/share/doc/fzf/examples/key-bindings.bash|' "$file"
    done
}

fix_php_fpm_override() {
    local changed=0
    local file

    shopt -s nullglob

    for file in \
        /etc/systemd/system/php*-fpm.service.d/z_override.conf \
        /etc/systemd/system/php*-fpm-xdebug.service.d/z_override.conf
    do
        [ -f "$file" ] || continue

        if ! grep -Fxq 'ReadWritePaths=/etc/alternatives' "$file"; then
            echo 'ReadWritePaths=/etc/alternatives' >> "$file"
            echo "Updated: $file"
            changed=1
        fi
    done

    shopt -u nullglob

    if [ "$changed" -eq 1 ]; then
        systemctl daemon-reload
        echo "systemctl daemon-reload executed"
    fi
}

configure_phpsessionclean() {
    local override_dir="/etc/systemd/system/phpsessionclean.service.d"
    local override_file="${override_dir}/z_override.conf"
    local changed=0

    if [[ ! -d "${override_dir}" ]]; then
        mkdir -p "${override_dir}" || return 1
        changed=1
    fi

    if [[ ! -f "${override_file}" ]] || \
       ! cmp -s "${override_file}" <(printf '[Service]\nPrivateTmp=false\n'); then

        cat > "${override_file}" <<'EOF' || return 1
[Service]
PrivateTmp=false
EOF
        changed=1
    fi

    if [[ "${changed}" -eq 1 ]]; then
        systemctl daemon-reload || return 1
        echo "phpsessionclean: configuration updated"
    else
        echo "phpsessionclean: configuration already up to date"
    fi
}

main() {
    require_root
    local release_info MENU_TAG
    release_info=$(menu_release_info) || die "Release selection failed"
    MENU_TAG=${release_info%%$'\n'*}
    log "Selected menu release: $MENU_TAG"
    clone_repo
    backup_menu
    deploy_menu
    load_config
    fix_fzf_key_bindings
    migrate_site_permissions
    if [ -d ${BS_PATH_NGINX} ] ; then
    update_nginx
    fi
    remove_zstd
    setup_ansible
    if [ -d ${BS_PATH_NGINX} ] ; then
    disable_xdebug_for_installed_php_versions
    run_a2dismod
    apache_fix_site
    apache_fix_ports
    apache_restart
    nginx_fix_site
    nginx_reload
    fix_php_fpm_override
    configure_phpsessionclean
    fi
    logrotate_fix_owner
    fix_push_logrotate

    log "Menu updated! Backup archive old menu: ${archive}";
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
    if [[ "${1:-}" == --release-info ]]; then
        menu_release_info
    else
        main "$@"
    fi
fi
