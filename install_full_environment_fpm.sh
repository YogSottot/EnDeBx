#!/usr/bin/env bash
set -euo pipefail
# Install full environment
# MASTER branch

# use curl
# bash <(curl -sL https://raw.githubusercontent.com/YogSottot/EnDeBx/main/install_full_environment_fpm.sh)

# use wget
# apt install wget -y
# wget https://raw.githubusercontent.com/YogSottot/EnDeBx/main/.env.menu.example -O /root/.env.menu
# edit .env.menu with your settings.
# bash <(wget -qO- https://raw.githubusercontent.com/YogSottot/EnDeBx/main/install_full_environment_fpm.sh)

generate_password() {
    local length=$1
    local specials='!@#$%^&*()-_=+[]|;:,.<>?/~'
    local all_chars="abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789${specials}"

    local password=""
    for _ in $(seq 1 "$length"); do
        local char=${all_chars:RANDOM % ${#all_chars}:1}
        password+=$char
    done

    echo "$password"
}

get_distribution_postgresql_version() {
    apt-cache depends postgresql 2>/dev/null |
        awk '/Depends: postgresql-[0-9]+/ {sub("postgresql-", "", $2); print $2; exit}'
}

get_effective_postgresql_version() {
    local repository_source=$1
    local configured_version=$2

    if [ "$repository_source" = "distro" ]; then
        get_distribution_postgresql_version
    else
        printf '%s\n' "$configured_version"
    fi
}

get_debian_major_version() {
    local os_id version_id major_version

    if [ -r /etc/os-release ]; then
        os_id=$(sed -n 's/^ID=//p' /etc/os-release | tr -d '"')
        version_id=$(sed -n 's/^VERSION_ID=//p' /etc/os-release | tr -d '"')

        if [ "${os_id}" = "debian" ] && [[ "${version_id}" =~ ^[0-9]+([.][0-9]+)?$ ]]; then
            printf '%s\n' "${version_id%%.*}"
            return 0
        fi
    fi

    if [ -r /etc/debian_version ]; then
        major_version=$(cut -d. -f1 /etc/debian_version)
        if [[ "${major_version}" =~ ^[0-9]+$ ]]; then
            printf '%s\n' "${major_version}"
        fi
    fi
}

get_ubuntu_major_version() {
    local os_id version_id

    if [ -r /etc/os-release ]; then
        os_id=$(sed -n 's/^ID=//p' /etc/os-release | tr -d '"')
        version_id=$(sed -n 's/^VERSION_ID=//p' /etc/os-release | tr -d '"')

        if [ "${os_id}" = "ubuntu" ] && [[ "${version_id}" =~ ^[0-9]+([.][0-9]+)?$ ]]; then
            printf '%s\n' "${version_id%%.*}"
        fi
    fi
}

is_astra_linux() {
    local os_id

    if [ -r /etc/os-release ]; then
        os_id=$(sed -n 's/^ID=//p' /etc/os-release | tr -d '"')
        [ "${os_id}" = "astra" ]
    else
        return 1
    fi
}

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

BRANCH="main"
REPO_URL="https://github.com/YogSottot/EnDeBx"
INSTALLER_DOWNLOAD_VM_MENU="${INSTALLER_DOWNLOAD_VM_MENU:-Y}"

DB_NAME="bitrix"
DB_USER="bitrix"
DBPASS=$(generate_password 24)

DIR_NAME_MENU="vm_menu"
DEST_DIR_MENU="/root"

FULL_PATH_MENU_FILE="$DEST_DIR_MENU/$DIR_NAME_MENU/menu.sh"
PIPX_BOOTSTRAP_VENV="$HOME/.local/share/endebx-pipx-venv"

# shellcheck source=/dev/null
if [ -e "$DEST_DIR_MENU/.env.menu" ]; then
  source "$DEST_DIR_MENU/.env.menu"
fi

export DEBIAN_FRONTEND=noninteractive
export APT_LISTCHANGES_FRONTEND=none
apt-get update -y
apt-get upgrade -y -o Dpkg::Options::="--force-confdef" -o Dpkg::Options::="--force-confold"

if is_astra_linux; then
    apt install -y git locales-all python3-debian python3-pip python3-venv
    python3 -m venv "$PIPX_BOOTSTRAP_VENV"
    "$PIPX_BOOTSTRAP_VENV/bin/python" -m pip install --upgrade pipx
    mkdir -p "$HOME/.local/bin"
    ln -fs "$PIPX_BOOTSTRAP_VENV/bin/pipx" "$HOME/.local/bin/pipx"
    "$PIPX_BOOTSTRAP_VENV/bin/pipx" ensurepath
else
    apt-get install -y pipx git locales-all python3-debian python3-requests
fi

site_user_password=$(generate_password 24)

# default = Y если не задана или пустая
INSTALLER_DOWNLOAD_VM_MENU="${INSTALLER_DOWNLOAD_VM_MENU:-Y}"

case "${INSTALLER_DOWNLOAD_VM_MENU}" in
  Y)
    # Clone directory vm_menu with repositories
    endebx_clone "$BRANCH" "$DEST_DIR_MENU/EnDeBx" "$DIR_NAME_MENU" "$REPO_URL"
    cd "$DEST_DIR_MENU/EnDeBx"

    # Move vm_menu in /root and clean
    rm -rf "${DEST_DIR_MENU:?}/${DIR_NAME_MENU:?}"
    mv -f "$DIR_NAME_MENU" "$DEST_DIR_MENU"
    rm -rf "${DEST_DIR_MENU:?}/EnDeBx"
    ;;
  N)
    if [ ! -d "$DEST_DIR_MENU/$DIR_NAME_MENU" ]; then
      echo "Directory $DEST_DIR_MENU/$DIR_NAME_MENU not found. Upload it first or set INSTALLER_DOWNLOAD_VM_MENU=Y."
      exit 1
    fi
    ;;
  *)
    echo "Unsupported INSTALLER_DOWNLOAD_VM_MENU value: ${INSTALLER_DOWNLOAD_VM_MENU}. Use Y or N."
    exit 1
    ;;
esac

cd "$DEST_DIR_MENU"

chmod -R +x "$DEST_DIR_MENU/$DIR_NAME_MENU"

ln -fs "$FULL_PATH_MENU_FILE" "$DEST_DIR_MENU/menu.sh"

# Final actions
# shellcheck source=/dev/null
source "$DEST_DIR_MENU/$DIR_NAME_MENU/bash_scripts/config.sh"

# shellcheck source=/dev/null
if [ -e "$DEST_DIR_MENU/.env.menu" ]; then
  source "$DEST_DIR_MENU/.env.menu"
fi

# https://docs.ansible.com/ansible/latest/reference_appendices/release_and_maintenance.html
BIN_DIR="$HOME/.local/bin"
export PATH="$BIN_DIR:$PATH"

run_ansible_playbook() {
    if [ "${BS_ANSIBLE_DEBUG_MODE^^}" = "Y" ]; then
        command ansible-playbook -v "$@"
    else
        command ansible-playbook "$@"
    fi
}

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

case "${BS_INSTALL_DATABASE}" in
  mysql|pgsql) ;;
  *)
    echo "Unsupported BS_INSTALL_DATABASE value: ${BS_INSTALL_DATABASE}"
    exit 1
    ;;
esac

case "${BS_POSTGRESQL_REPOSITORY_SOURCE}" in
  distro|official) ;;
  *)
    echo "Unsupported BS_POSTGRESQL_REPOSITORY_SOURCE value: ${BS_POSTGRESQL_REPOSITORY_SOURCE}"
    exit 1
    ;;
esac

DEBIAN_MAJOR_VERSION=$(get_debian_major_version)
UBUNTU_MAJOR_VERSION=$(get_ubuntu_major_version)

# Disable tmp.mount to avoid issues with Bitrix environment
systemctl mask tmp.mount || true

if [ "${BS_INSTALL_DATABASE}" = "mysql" ] &&
   [ "${BS_DB_FLAVOR}" = "percona" ] &&
   [ -n "${DEBIAN_MAJOR_VERSION}" ] &&
   [ "${DEBIAN_MAJOR_VERSION}" -ge 13 ] &&
   [ "${BS_DB_VERSION}" = "8.0" ]; then
  echo "Percona ${BS_DB_VERSION} is not available on Debian ${DEBIAN_MAJOR_VERSION}. Use Percona 8.4 or MariaDB."
  exit 1
fi

if [ "${BS_INSTALL_DATABASE}" = "mysql" ] &&
   [ "${BS_DB_FLAVOR}" = "percona" ] &&
   [ -n "${UBUNTU_MAJOR_VERSION}" ] &&
   [ "${UBUNTU_MAJOR_VERSION}" -ge 26 ] &&
   [ "${BS_DB_VERSION}" = "8.0" ]; then
  echo "Percona ${BS_DB_VERSION} is not available on Ubuntu ${UBUNTU_MAJOR_VERSION}.04+. Use Percona 8.4 or MariaDB."
  exit 1
fi

POSTGRESQL_VERSION_EFFECTIVE=""
SITE_DB_TYPE="${BS_INSTALL_DATABASE}"
SITE_DB_HOST="localhost"
SITE_DB_PORT="3306"
INSTALL_PGBOUNCER=false

if [ "${BS_INSTALL_DATABASE}" = "pgsql" ]; then
  POSTGRESQL_VERSION_EFFECTIVE=$(get_effective_postgresql_version "${BS_POSTGRESQL_REPOSITORY_SOURCE}" "${BS_POSTGRESQL_VERSION}")
  if [ -z "${POSTGRESQL_VERSION_EFFECTIVE}" ]; then
    echo "Unable to determine PostgreSQL version for repository source: ${BS_POSTGRESQL_REPOSITORY_SOURCE}"
    exit 1
  fi

  SITE_DB_HOST="127.0.0.1"
  SITE_DB_PORT="5432"

  if [ "${BS_INSTALL_PGBOUNCER}" = "Y" ]; then
    INSTALL_PGBOUNCER=true
    SITE_DB_PORT="6432"
  fi
fi

if [ "${BS_HTACCESS_SUPPORT}" == Y ]; then
  htaccess_support=1
else
  htaccess_support=0
fi

if [ "${BS_INSTALL_PUSH_SERVER}" == Y ]; then
  bx_install_push_server=true
  push_server_bx_settings="${BS_PUSH_SERVER_BX_SETTINGS}"
else
  bx_install_push_server=false
  push_server_bx_settings=N
fi

if [ "${BS_ADD_MENU_IN_BASH_PROFILE}" == 'Y' ]; then
    # Check script in .profile and add to .profile if not exist
    if ! grep -qF "$FULL_PATH_MENU_FILE" /root/.profile; then
      cat << INSTALL_MENU >> /root/.profile

if [ -n "\$SSH_CONNECTION" ]; then
    $FULL_PATH_MENU_FILE
fi

INSTALL_MENU
    fi
fi

# set timezone
run_ansible_playbook "$DEST_DIR_MENU/$DIR_NAME_MENU/ansible/playbooks/${BS_ANSIBLE_PB_CHANGE_TIMEZONE}" "${BS_ANSIBLE_RUN_PLAYBOOKS_PARAMS}" -e "server_timezone=${BS_SERVER_TIMEZONE}"

DOCUMENT_ROOT="${BS_PATH_DEFAULT_SITE}"

# setup swap
if [ "$BS_SETUP_SWAP" == 'Y'  ]; then
    run_ansible_playbook "$DEST_DIR_MENU/$DIR_NAME_MENU/ansible/playbooks/${BS_ANSIBLE_PS_SWAP}" "$BS_ANSIBLE_RUN_PLAYBOOKS_PARAMS" \
    -e "swap_file_state='present' \
    swap_file_size_mb=${BS_SWAP_SIZE}"
fi

if [ "$BS_SETUP_REPOS" == 'Y'  ]; then
# setup repos
run_ansible_playbook "$DEST_DIR_MENU/$DIR_NAME_MENU/ansible/playbooks/${BS_ANSIBLE_PB_SETUP_REPOS}" "$BS_ANSIBLE_RUN_PLAYBOOKS_PARAMS"
fi

# setup nginx modules repo
run_ansible_playbook "$DEST_DIR_MENU/$DIR_NAME_MENU/ansible/playbooks/${BS_ANSIBLE_PB_NGINX_MOD_REPO}" "$BS_ANSIBLE_RUN_PLAYBOOKS_PARAMS"

# install deps
run_ansible_playbook "$DEST_DIR_MENU/$DIR_NAME_MENU/ansible/playbooks/${BS_ANSIBLE_PB_INSTALL_DEPS}" "$BS_ANSIBLE_RUN_PLAYBOOKS_PARAMS"

if [ "$BS_USER_SERVER_SITES" != 'www-data' ]; then
    if ! id "$BS_PATH_USER_HOME" &>/dev/null; then
        useradd --user-group --create-home --home-dir "$BS_PATH_USER_HOME_PREFIX/$BS_PATH_USER_HOME" --shell /usr/bin/bash "$BS_PATH_USER_HOME"
        chmod 775 "$BS_PATH_USER_HOME_PREFIX/$BS_PATH_USER_HOME"
    else
        echo "User $BS_PATH_USER_HOME already exists. Skipping user creation."
    fi
fi

if [ "$BS_INSTALL_BASH_ALIASES" == Y  ]; then
  # setup bashrc
  run_ansible_playbook "$DEST_DIR_MENU/$DIR_NAME_MENU/ansible/playbooks/${BS_ANSIBLE_PB_SETUP_BASHRC}" "$BS_ANSIBLE_RUN_PLAYBOOKS_PARAMS" \
    -e "user_server_sites=${BS_USER_SERVER_SITES} \
    group_user_server_sites=${BS_GROUP_USER_SERVER_SITES} \
    default_user_server_sites=${BS_DEFAULT_USER_SERVER_SITES} \
    path_sites=${BS_PATH_SITES} "
fi

if [ "$BS_OPTIMIZE_SYSCTL" == Y  ]; then
  # setup sysctl
  run_ansible_playbook "$DEST_DIR_MENU/$DIR_NAME_MENU/ansible/playbooks/${BS_ANSIBLE_PB_SYSCTL}" "$BS_ANSIBLE_RUN_PLAYBOOKS_PARAMS"
fi

# setup postfix
run_ansible_playbook "$DEST_DIR_MENU/$DIR_NAME_MENU/ansible/playbooks/${BS_ANSIBLE_PB_SETUP_POSTFIX}" "$BS_ANSIBLE_RUN_PLAYBOOKS_PARAMS"

# setup user / nginx / mysql / apache2 / firewalld / php-fpm
extra_vars="domain=${BS_DEFAULT_SITE_NAME} \
  default_domain=${BS_DEFAULT_SITE_NAME} \
  database_type=${BS_INSTALL_DATABASE} \
  db_name=${DB_NAME} \
  db_user=${DB_USER} \
  db_password=${DBPASS} \
  mysql_flavor=${BS_DB_FLAVOR} \
  mysql_version=${BS_DB_VERSION} \
  mysql_character_set_server=${BS_DB_CHARACTER_SET_SERVER} \
  mysql_collation_server=${BS_DB_COLLATION} \
  postgresql_repository_source=${BS_POSTGRESQL_REPOSITORY_SOURCE} \
  postgresql_version=${POSTGRESQL_VERSION_EFFECTIVE} \
  postgresql_port=5432 \
  postgresql_db_encoding=UTF-8 \
  install_pgbouncer=${INSTALL_PGBOUNCER} \
  site_user_password=${site_user_password} \
  path_sites=${BS_PATH_SITES} \
  document_root=${DOCUMENT_ROOT} \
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
  htaccess_support=${htaccess_support} \
  service_apache_name=${BS_SERVICE_APACHE_NAME} \
  path_apache=${BS_PATH_APACHE} \
  path_apache_sites_conf=${BS_PATH_APACHE_SITES_CONF} \
  path_apache_sites_enabled=${BS_PATH_APACHE_SITES_ENABLED} \
  smtp_path_wrapp_script_sh=${BS_SMTP_PATH_WRAPP_SCRIPT_SH} \
  bx_cron_agents_path_file_after_document_root=${BS_BX_CRON_AGENTS_PATH_FILE_AFTER_DOCUMENT_ROOT} \
  bx_cron_logs_path_dir=${BS_BX_CRON_LOGS_PATH_DIR} \
  bx_cron_logs_path_file=${BS_BX_CRON_LOGS_PATH_FILE} \
  push_server_config=${BS_PUSH_SERVER_CONFIG} \
  bx_install_push_server=${bx_install_push_server} \
  php_version=${BX_PHP_DEFAULT_VERSION} \
  php_enable_php_fpm_xdebug=false \
  php_default_version_debian=${BX_PHP_DEFAULT_VERSION} \
  php_current_default_version=${BX_PHP_DEFAULT_VERSION} \
  php_force_install='true' \
  server_timezone=${BS_SERVER_TIMEZONE}"

if [ -n "${BX_ADDITIONAL_PHP_EXTENSIONS}" ]; then
  cat > /tmp/php_extra.yml <<EOF
php_packages_extra: ${BX_ADDITIONAL_PHP_EXTENSIONS}
EOF
  run_ansible_playbook "$DEST_DIR_MENU/$DIR_NAME_MENU/ansible/playbooks/${BS_ANSIBLE_PB_INITIAL_SETUP}" "$BS_ANSIBLE_RUN_PLAYBOOKS_PARAMS" -e "${extra_vars}" -e @/tmp/php_extra.yml
else
  run_ansible_playbook "$DEST_DIR_MENU/$DIR_NAME_MENU/ansible/playbooks/${BS_ANSIBLE_PB_INITIAL_SETUP}" "$BS_ANSIBLE_RUN_PLAYBOOKS_PARAMS" -e "${extra_vars}"
fi

# SMTP
run_ansible_playbook "$DEST_DIR_MENU/$DIR_NAME_MENU/ansible/playbooks/${BS_ANSIBLE_PB_SETTINGS_SMTP_SITES}" "$BS_ANSIBLE_RUN_PLAYBOOKS_PARAMS" \
  -e "is_new_install_env=Y \
  account_name='' \
  smtp_file_sites_config=${BS_SMTP_FILE_SITES_CONFIG} \
  smtp_file_user_config=${BS_SMTP_FILE_USER_CONFIG} \
  smtp_file_group_user_config=${BS_SMTP_FILE_GROUP_USER_CONFIG} \
  smtp_file_permissions_config=${BS_SMTP_FILE_PERMISSIONS_CONFIG} \
  smtp_file_user_log=${BS_SMTP_FILE_USER_LOG} \
  smtp_file_group_user_log=${BS_SMTP_FILE_GROUP_USER_LOG} \
  smtp_path_wrapp_script_sh=${BS_SMTP_PATH_WRAPP_SCRIPT_SH}"

# Full enviroment
run_ansible_playbook "$DEST_DIR_MENU/$DIR_NAME_MENU/ansible/playbooks/${BS_ANSIBLE_PB_INSTALL_NEW_FULL_ENVIRONMENT}" "$BS_ANSIBLE_RUN_PLAYBOOKS_PARAMS" \
  -e "domain=${BS_DEFAULT_SITE_NAME} \
  default_domain=${BS_DEFAULT_SITE_NAME} \

  db_type=${SITE_DB_TYPE} \
  db_name=${DB_NAME} \
  db_user=${DB_USER} \
  db_password=${DBPASS} \
  db_host=${SITE_DB_HOST} \
  db_port=${SITE_DB_PORT} \
  mysql_character_set_server=${BS_DB_CHARACTER_SET_SERVER} \
  mysql_collation_server=${BS_DB_COLLATION} \
  postgresql_port=5432 \
  pgbouncer_use=${INSTALL_PGBOUNCER} \

  site_user_password=${site_user_password} \

  path_sites=${BS_PATH_SITES} \
  document_root=${DOCUMENT_ROOT} \
  default_site_name=${BS_DEFAULT_SITE_NAME} \

  delete_files=$(IFS=,; echo "${DELETE_FILES[*]}") \

  download_bitrixsetup=${BX_DOWNLOAD_BITRIXSETUP} \
  seo_force_https=${BS_SEO_FORCE_HTTPS} \
  seo_remove_www=${BS_SEO_REMOVE_WWW} \
  seo_add_slash=${BS_SEO_ADD_SLASH} \
  seo_merge_slashes=${BS_SEO_MERGE_SLASHES} \
  seo_remove_empty_query=${BS_SEO_REMOVE_EMPTY_QUERY} \
  seo_remove_trailing_space=${BS_SEO_REMOVE_TRAILING_SPACE} \
  seo_remove_index=${BS_SEO_REMOVE_INDEX} \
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
  htaccess_support=${htaccess_support} \

  service_apache_name=${BS_SERVICE_APACHE_NAME} \
  path_apache=${BS_PATH_APACHE} \
  path_apache_sites_conf=${BS_PATH_APACHE_SITES_CONF} \
  path_apache_sites_enabled=${BS_PATH_APACHE_SITES_ENABLED} \

  smtp_path_wrapp_script_sh=${BS_SMTP_PATH_WRAPP_SCRIPT_SH} \

  bx_cron_agents_path_file_after_document_root=${BS_BX_CRON_AGENTS_PATH_FILE_AFTER_DOCUMENT_ROOT} \
  bx_cron_logs_path_dir=${BS_BX_CRON_LOGS_PATH_DIR} \
  bx_cron_logs_path_file=${BS_BX_CRON_LOGS_PATH_FILE} \

  push_server_config=${BS_PUSH_SERVER_CONFIG} \
  push_server_bx_settings=${push_server_bx_settings} \

  php_version=${BX_PHP_DEFAULT_VERSION} \
  php_current_default_version=${BX_PHP_DEFAULT_VERSION} \
  php_enable_php_fpm_xdebug=false \
  php_default_version_debian=${BX_PHP_DEFAULT_VERSION} \
  php_current_default_version=${BX_PHP_DEFAULT_VERSION} \
  server_timezone=${BS_SERVER_TIMEZONE}"

if [ "$BS_INSTALL_CROWDSEC" == Y  ]; then
  CROWDSEC_INSTALL_APPSEC=false
  if [[ "${BS_INSTALL_CROWDSEC_APPSEC:-N}" =~ ^[Yy]$ ]]; then
    CROWDSEC_INSTALL_APPSEC=true
  fi

  run_ansible_playbook "$DEST_DIR_MENU/$DIR_NAME_MENU/ansible/playbooks/${BS_ANSIBLE_PB_CROWDSEC}" "$BS_ANSIBLE_RUN_PLAYBOOKS_PARAMS" \
  -e 'crowdsec_action="'"INSTALL"'" \
      crowdsec_install_appsec="'"${CROWDSEC_INSTALL_APPSEC}"'" \
      cs_parsers_mywhitelists_ip="'"$(echo "${BS_CROWDESC_WHITELIST_IP}" | sed 's/,/"\n- "/g; s/^/- "/; s/$/"/;')"'" \
      cs_parsers_mywhitelists_cidr="'"$(echo "${BS_CROWDESC_WHITELIST_CIDR}" | sed 's/,/"\n- "/g; s/^/- "/; s/$/"/;')"'" \
      cs_collections_list="'"$(echo "${BS_CROWDSEC_COLLECTION_INSTALL}" | sed 's/,/\n  /g; s/^/  /;')"'" \
      cs_scenarios_list="'"$(echo "${BS_CROWDSEC_SCENARIOS_INSTALL}" | sed 's/,/\n  /g; s/^/  /;')"'" \
      crowdsec_enroll_key="'"${BS_CROWDSEC_ENROLL_KEY}"'"'

fi

if [ "$BS_SETUP_RKHUNTER" == Y  ]; then
  run_ansible_playbook "$DEST_DIR_MENU/$DIR_NAME_MENU/ansible/playbooks/${BS_ANSIBLE_PB_RKHUNTER}" "$BS_ANSIBLE_RUN_PLAYBOOKS_PARAMS" \
  -e "rkhunter_action='INSTALL' \
      rkhunter_notification_email=${BS_EMAIL_ADMIN_FOR_NOTIFY} \
      rkhunter_ssh_permit_root_login=${BS_SSH_PERMIT_ROOT_LOGIN}"
fi

if [ "$BS_SETUP_MALDET" == Y  ]; then
  MALDET_MONITORING_VARS=""
  if [ "${BS_SETUP_MALDET_MONITORING_SERVICE}" == Y ]; then
    MALDET_MONITORING_VARS=" \
      maldet_default_monitor_mode=/usr/local/maldetect/monitor_paths \
      maldet_service_enabled=true"
  fi

  run_ansible_playbook "$DEST_DIR_MENU/$DIR_NAME_MENU/ansible/playbooks/${BS_ANSIBLE_PB_MALDET}" "$BS_ANSIBLE_RUN_PLAYBOOKS_PARAMS" \
  -e "maldet_action='INSTALL' \
      maldet_email_addr=${BS_EMAIL_ADMIN_FOR_NOTIFY} \
      maldet_home_prefix=${BS_PATH_USER_HOME_PREFIX}${MALDET_MONITORING_VARS}"
fi

if [ "$BS_SETUP_SECURITY" == "Y" ]; then
  run_ansible_playbook "$DEST_DIR_MENU/$DIR_NAME_MENU/ansible/playbooks/${BS_ANSIBLE_PB_SECURITY}" "${BS_ANSIBLE_RUN_PLAYBOOKS_PARAMS}" \
  -e "security_ssh_port=${BS_SSH_PORT} \
      security_ssh_password_authentication=${BS_SSH_PASSWORD_AUTHENTICATION} \
      security_ssh_permit_root_login=${BS_SSH_PERMIT_ROOT_LOGIN} \
      security_admin_user=${BS_SSH_ADMIN_USER} \
      security_admin_user_passwordless_sudo=${BS_SSH_ADMIN_USER_PASSWORDLESS_SUDO} \
      security_admin_user_password=\"${BS_SSH_ADMIN_USER_PASSWORD}\" \
      security_autoupdate_enabled=${BS_AUTOUPDATE_ENABLED} \
      security_sudoers_passwordless_ssh_key=\"${BS_SSH_ADMIN_USER_SSH_KEY}\" \
      security_autoupdate_reboot=${BS_AUTOUPDATE_REBOOT_ENABLE} \
      security_autoupdate_reboot_time=${BS_AUTOUPDATE_REBOOT_TIME} \
      security_autoupdate_mail_to=${BS_EMAIL_ADMIN_FOR_NOTIFY} \
      security_hidepid_enabled=${BS_SECRITY_HIDEPID} \
      security_hidepid_monitoring_user=${BS_SECRITY_HIDEPID_MONITORING_USER}"
fi

if [ "$BS_DELETE_SNAPD" == "Y" ]; then
  run_ansible_playbook "$DEST_DIR_MENU/$DIR_NAME_MENU/ansible/playbooks/${BS_ANSIBLE_PB_INSTALL_OR_DELETE_SNAPD}" "${BS_ANSIBLE_RUN_PLAYBOOKS_PARAMS}" \
  -e "snapd_action=DELETE"
fi

# disable httpd access logs
find /etc/apache2/ -type f -print0 | xargs -0 sed -i 's/CustomLog/#CustomLog/g'

if [ "$BS_HTACCESS_SUPPORT" == N ]; then
  systemctl stop apache2.service
  systemctl disable apache2.service
  systemctl stop apache-htcacheclean.service
  systemctl disable apache-htcacheclean.service
else
  systemctl restart apache2.service
fi

# shellcheck source=/dev/null
source "$DEST_DIR_MENU/$DIR_NAME_MENU/helpers/repository.sh"

# fix cloudflare ip detection
endebx_download "https://raw.githubusercontent.com/YogSottot/EnDeBx/${BRANCH}/repositories/bitrix-gt/cloudflare_ip_updater.sh" \
    "$BRANCH" "repositories/bitrix-gt/cloudflare_ip_updater.sh" "/etc/cron.monthly/cloudflare_ip_updater.sh"
chmod +x /etc/cron.monthly/cloudflare_ip_updater.sh
/etc/cron.monthly/cloudflare_ip_updater.sh
mkdir -p /opt/backup/
endebx_download "https://raw.githubusercontent.com/YogSottot/EnDeBx/${BRANCH}/repositories/bitrix-gt/cloudflare_firewalld.sh" \
    "$BRANCH" "repositories/bitrix-gt/cloudflare_firewalld.sh" "/opt/backup/cloudflare_firewalld.sh"
chmod +x /opt/backup/cloudflare_firewalld.sh
touch /opt/backup/cloudflare_custom_ip.txt

# fix services
systemctl restart php"${BX_PHP_DEFAULT_VERSION}"-fpm.service
systemctl try-restart postfix.service
systemctl try-restart postfix@-.service
if command -v firewall-cmd >/dev/null 2>&1; then
    firewall-cmd --reload
fi

# fix journald sizes
mkdir -p /etc/systemd/journald.conf.d
cat > /etc/systemd/journald.conf.d/10-endebx.conf <<'EOF'
[Journal]
SystemMaxUse=100M
RuntimeMaxUse=100M
EOF
systemctl restart systemd-journald

# remove compilers
apt-get remove build-essential gcc gcc-12 -y
apt-get autoremove -y

if [ "${BS_INSTALL_PUSH_SERVER}" == Y ]; then
  if [ "$BS_PUSH_SERVER_STOPPED" == Y  ]; then
    systemctl stop push-server.service
    systemctl disable push-server.service
    systemctl stop redis-server.service
    systemctl disable redis-server.service
  else
    systemctl restart push-server.service
    systemctl restart redis-server.service
  fi
fi

if systemctl is-active --quiet percona-telemetry-agent.service; then
    systemctl stop percona-telemetry-agent.service
    systemctl disable percona-telemetry-agent.service
else
    echo "percona-telemetry-agent not running..."
fi

if [ -n "${BX_ADDITIONAL_PACKAGES}" ]; then
  for package in ${BX_ADDITIONAL_PACKAGES}; do
    apt-get  -o Dpkg::Options::="--force-confdef" -o Dpkg::Options::="--force-confold"  -y install "$package"
  done
fi


echo -e "\n\n";
echo "Full environment installed";
echo -e "\n";
echo "Password for the user ${BS_USER_SERVER_SITES}:";
echo "${site_user_password}";
echo -e "\n";
