#!/usr/bin/env bash
set +x
set -euo pipefail

export HOME=/root

MYSQL="/usr/bin/mysql"
MYCNF="/root/.my.cnf"
SOCKET="/run/mysqld/mysqld.sock"
TIMEOUT=120
INTERVAL=5
ELAPSED=0

echo "Waiting for MySQL socket..."
while [[ ! -S "$SOCKET" ]]; do
    sleep "$INTERVAL"
    ELAPSED=$((ELAPSED + INTERVAL))
    if (( ELAPSED >= TIMEOUT )); then
        echo "ERROR: MySQL socket not found after ${TIMEOUT}s"
        exit 1
    fi
done

echo "Socket exists, waiting for MySQL to accept root connections..."

ELAPSED=0
while true; do
    if ${MYSQL} --defaults-file="$MYCNF" --protocol=socket --socket="$SOCKET" -NBe "SELECT 1" >/dev/null 2>&1 ; then
        echo "MySQL is fully operational"
        break
    fi

    sleep "$INTERVAL"
    ELAPSED=$((ELAPSED + INTERVAL))
    if (( ELAPSED >= TIMEOUT )); then
        echo "ERROR: MySQL root auth not ready after ${TIMEOUT}s and interval ${INTERVAL}"
        exit 1
    fi
done

generate_password() {
    local length=$1
    local specials='!@#$%^&*()-_=+[]|;:,.<>?/~'
    local all_chars="abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789${specials}"

    local password=""
    for i in $(seq 1 $length); do
        local char=${all_chars:RANDOM % ${#all_chars}:1}
        password+=$char
    done

    echo "$password"
}

DB_NAME="bitrix"
DB_USER="bitrix"
DBPASS=$(generate_password 24)

DIR_NAME_MENU="vm_menu"
DEST_DIR_MENU="/root"

site_user_password=$(generate_password 24)

cd $DEST_DIR_MENU

# shellcheck source=/dev/null
source $DEST_DIR_MENU/$DIR_NAME_MENU/bash_scripts/config.sh

# shellcheck source=/dev/null
if [ -e /root/.env.menu ]; then
    source /root/.env.menu
fi

# set timezone
timedatectl set-timezone "${BS_SERVER_TIMEZONE}"

DOCUMENT_ROOT="${BS_PATH_DEFAULT_SITE}"

/root/.local/bin/ansible-playbook "$DEST_DIR_MENU/$DIR_NAME_MENU/ansible/playbooks/${BS_ANSIBLE_PS_RESET_PASSWORDS}" "$BS_ANSIBLE_RUN_PLAYBOOKS_PARAMS" \
    -e "domain=${BS_DEFAULT_SITE_NAME} \
    default_domain=${BS_DEFAULT_SITE_NAME} \

    db_name=${DB_NAME} \
    db_user=${DB_USER} \
    db_password=${DBPASS} \
    mysql_character_set_server=${BS_DB_CHARACTER_SET_SERVER} \
    mysql_collation_server=${BS_DB_COLLATION} \
    mysql_flavor=${BS_DB_FLAVOR} \
    mysql_version=${BS_DB_VERSION} \

    site_user_password=${site_user_password} \

    path_sites=${BS_PATH_SITES} \
    document_root=${DOCUMENT_ROOT} \
    default_site_name=${BS_DEFAULT_SITE_NAME} \

    delete_files=$(IFS=,; echo "${DELETE_FILES[*]}") \

    download_bitrix_install_files_new_site=$(IFS=,; echo "${BS_DOWNLOAD_BITRIX_INSTALL_FILES_NEW_SITE[*]}") \
    timeout_download_bitrix_install_files_new_site=${BS_TIMEOUT_DOWNLOAD_BITRIX_INSTALL_FILES_NEW_SITE} \

    user_server_sites=${BS_USER_SERVER_SITES} \
    group_user_server_sites=${BS_GROUP_USER_SERVER_SITES} \
    default_user_server_sites=${BS_DEFAULT_USER_SERVER_SITES} \

    permissions_sites_dirs=${BS_PERMISSIONS_SITES_DIRS} \
    permissions_sites_files=${BS_PERMISSIONS_SITES_FILES} \

    service_nginx_name=${BS_SERVICE_NGINX_NAME} \
    path_nginx=${BS_PATH_NGINX} \
    path_nginx_sites_conf=${BS_PATH_NGINX_SITES_CONF} \
    path_nginx_sites_enabled=${BS_PATH_NGINX_SITES_ENABLED} \
    htaccess_support=${BS_HTACCESS_SUPPORT} \

    service_apache_name=${BS_SERVICE_APACHE_NAME} \
    path_apache=${BS_PATH_APACHE} \
    path_apache_sites_conf=${BS_PATH_APACHE_SITES_CONF} \
    path_apache_sites_enabled=${BS_PATH_APACHE_SITES_ENABLED} \

    smtp_path_wrapp_script_sh=${BS_SMTP_PATH_WRAPP_SCRIPT_SH} \

    bx_cron_agents_path_file_after_document_root=${BS_BX_CRON_AGENTS_PATH_FILE_AFTER_DOCUMENT_ROOT} \
    bx_cron_logs_path_dir=${BS_BX_CRON_LOGS_PATH_DIR} \
    bx_cron_logs_path_file=${BS_BX_CRON_LOGS_PATH_FILE} \

    push_server_config=${BS_PUSH_SERVER_CONFIG} \
    push_server_bx_settings=${BS_PUSH_SERVER_BX_SETTINGS} \

    php_version=${BX_PHP_DEFAULT_VERSION} \
    php_current_default_version=${BX_PHP_DEFAULT_VERSION} \
    php_enable_php_fpm_xdebug=false \
    php_default_version_debian=${BX_PHP_DEFAULT_VERSION} \
    php_force_install='true' \
    server_timezone=${BS_SERVER_TIMEZONE}"

echo "Password for the user ${BS_USER_SERVER_SITES}:" > /root/passwords.txt;
echo "${site_user_password}" >> /root/passwords.txt;

export DEBIAN_FRONTEND=noninteractive
export APT_LISTCHANGES_FRONTEND=none
apt-get update -y
apt-get upgrade -y -o Dpkg::Options::="--force-confdef" -o Dpkg::Options::="--force-confold"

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
        if GIT_TERMINAL_PROMPT=0 timeout 30 git ls-remote --exit-code "$repository" "refs/heads/$branch" >/dev/null; then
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

readonly BRANCH="main"
readonly REPO_URL="https://github.com/YogSottot/EnDeBx.git"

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
    if [[ -d "${DEST_DIR}/${DIR_NAME}" ]]; then
        backup_path="${BACKUP_DIR}/$(timestamp)"
        mkdir -p "${backup_path}"
        mv "${DEST_DIR}/${DIR_NAME}" "${backup_path}/"
        log "Backup created: ${backup_path}"
    else
        log "No existing menu to backup"
    fi
}

clone_repo() {
    rm -rf "${TMP_CLONE_DIR}"

    endebx_clone "${BRANCH}" "${TMP_CLONE_DIR}" "${DIR_NAME}" "${REPO_URL}"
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

main() {
    require_root
    backup_menu
    clone_repo
    deploy_menu
    load_config
    fix_fzf_key_bindings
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
    fi
    logrotate_fix_owner
    fix_push_logrotate

    log "Menu updated! Backup directory old menu: $backup_path";
}

main "$@"

echo "Reset passwords is completed successfully!" >> /root/passwords.txt;
