.PHONY: help tofu-init tofu-plan tofu-apply tofu-output tofu-destroy \
	wait-ssh bootstrap-host upload-repo install-env smoke menu-sites menu-certs \
	menu-php-version menu-site-options menu-ftp menu-smtp prepare-bitrix bitrix-install menu-transformer \
	menu-extensions menu-snapd menu-ntlm menu-security-settings menu-security-tools \
	menu-firewall menu-security menu-timezone collect-logs e2e ensure-upload-repo check-opensearch-menu check-opensearch-dashboards \
	check-menu-extensions-config

.PHONY: check-update-fzf check-netdata-versions check-postgresql-virtualenv

.PHONY: check-certbot-virtualenv

.PHONY: check-percona-versions check-seo-redirects check-repository-mirrors

.PHONY: check-cloudflare-ips check-maldet-yara

.PHONY: check-menu-releases check-site-permissions

.PHONY: release public_release check-release

check-menu-releases:
	python3 tests/runner/check_menu_releases.py

check-site-permissions:
	python3 -B tests/runner/check_site_migration.py
	bash tests/runner/check_docker_rootless_menu.sh

release:
	bash tools/release.sh create

public_release:
	bash tools/release.sh publish

check-release:
	python3 tests/runner/check_release.py

check-repository-mirrors:
	bash tests/runner/check_repository_mirrors.sh

check-cloudflare-ips:
	bash tests/runner/check_cloudflare_ips.sh

check-maldet-yara:
	python3 tests/runner/check_maldet_yara.py

check-percona-versions:
	python3 tests/runner/check_percona_versions.py

check-seo-redirects:
	python3 tests/runner/check_seo_redirects.py

check-certbot-virtualenv:
	python3 tests/runner/check_postgresql_virtualenv.py --certbot

check-postgresql-virtualenv:
	python3 tests/runner/check_postgresql_virtualenv.py

check-netdata-versions:
	python3 tests/runner/check_netdata_versions.py

.PHONY: check-push-archive

check-push-archive:
	python3 tests/runner/check_push_archive.py

check-update-fzf:
	python3 tests/runner/check_update_fzf.py

TOFU ?= tofu
TOFU_DIR := tests/opentofu
RUNNER_DIR := tests/runner
DISTRO ?= debian12
RUN_ID ?= $(shell date +%Y%m%d-%H%M%S)

help:
	@printf '%s\n' \
	'Targets:' \
	'  release         - create a local annotated tag from BS_VERSION_MENU' \
	'  public_release  - push main and the prepared release tag to origin' \
	'  check-release   - test release creation and publication locally' \
	'  check-menu-releases - check release selection and OS support limits locally' \
	'  check-site-permissions - check site permission migration and rootless Docker locally' \
	'  check-seo-redirects - check per-site SEO redirects with local Ansible and nginx' \
	'  check-cloudflare-ips - check the Cloudflare extension and nginx updates locally' \
	'  check-maldet-yara - check YARA-X updates and CPU compatibility fallback locally' \
	'  check-percona-versions - check installer and MySQL menu version restrictions locally' \
	'  check-certbot-virtualenv - check Certbot virtualenv creation and repair locally' \
	'  check-postgresql-virtualenv - check PostgreSQL virtualenv creation and repair locally' \
	'  check-netdata-versions - check Netdata version selection locally with Ansible' \
	'  check-push-archive - check Push server archive download and local fallback' \
	'  check-update-fzf - check bashrc fzf guards locally' \
	'  tofu-init       - initialize OpenTofu in tests/opentofu' \
	'  tofu-plan       - show plan for DISTRO=$(DISTRO) RUN_ID=$(RUN_ID)' \
	'  tofu-apply      - create VM and DNS record' \
	'  tofu-output     - print current OpenTofu outputs' \
	'  wait-ssh        - wait until root SSH becomes available' \
	'  bootstrap-host  - install minimal remote packages needed by the runner' \
	'  upload-repo     - rsync current repository to the test VM' \
	'  install-env     - render .env.test and run install_full_environment_fpm.sh remotely' \
	'  smoke           - run basic post-install smoke checks' \
	'  menu-php-version - set the latest available PHP version as global default through menu.sh' \
	'  menu-sites      - configure default cert and create link/full/link sites through menu.sh' \
	'  menu-certs      - configure certs for default/link-default/full/link-full on existing sites' \
	'  menu-site-options - toggle redirect/IP block/basic auth/bot blocker through menu.sh' \
	'  menu-ftp        - create and delete an FTP user through menu.sh' \
	'  menu-smtp       - configure SMTP for the default site and verify mail() delivery through msmtp' \
	'  menu-ntlm       - first run configures NTLM and registers AD DNS, second run removes AD DNS and restores resolver' \
	'  prepare-bitrix  - download Bitrix Enterprise files to the default site' \
	'  bitrix-install  - run Bitrix24 Enterprise install plus post-install nginx accel option' \
	'  menu-transformer - first run installs transformer, second run deletes it' \
	'  menu-extensions - install and delete Memcached, Push server, Sphinx, OpenSearch, Netdata, Docker and mydumper through menu.sh' \
	'  check-opensearch-menu - check OpenSearch and optional Dashboards prompts locally' \
	'  check-opensearch-dashboards - check Dashboards permissions, index blocks, readiness and login page locally' \
	'  check-menu-extensions-config - check Dashboards test configuration and validation diagnostics locally' \
	'  menu-snapd      - install and delete Snapd through menu.sh' \
	'  menu-security-settings - apply SSH/Updates security settings through menu.sh and validate them' \
	'  menu-security-tools - install and delete Crowdsec, Rkhunter, Maldet and AIDE through menu.sh' \
	'  menu-firewall   - add and delete a test firewalld port rule through menu.sh' \
	'  menu-security   - run all security menu tests' \
	'  menu-timezone   - change server timezone through menu.sh and restore it' \
	'  collect-logs    - fetch logs and basic diagnostics from the VM' \
	'  tofu-destroy    - destroy current VM and DNS record manually' \
	'  e2e             - full flow without auto-destroy'

tofu-init:
	$(TOFU) -chdir=$(TOFU_DIR) init

tofu-plan:
	$(TOFU) -chdir=$(TOFU_DIR) plan -var="distro=$(DISTRO)" -var="run_id=$(RUN_ID)"

tofu-apply:
	$(TOFU) -chdir=$(TOFU_DIR) apply -var="distro=$(DISTRO)" -var="run_id=$(RUN_ID)"

tofu-output:
	$(TOFU) -chdir=$(TOFU_DIR) output

tofu-destroy:
	$(TOFU) -chdir=$(TOFU_DIR) destroy

wait-ssh:
	$(RUNNER_DIR)/wait_ssh.sh

bootstrap-host:
	$(RUNNER_DIR)/bootstrap_host.sh

upload-repo:
	$(RUNNER_DIR)/upload_repo.sh

ensure-upload-repo:
	@if [ "$(SKIP_UPLOAD_REPO)" != "1" ]; then $(MAKE) upload-repo; fi

install-env:
	$(RUNNER_DIR)/run_install.sh

smoke:
	$(RUNNER_DIR)/run_smoke.sh

menu-php-version:
	$(RUNNER_DIR)/run_menu_php_version.sh

menu-sites:
	$(RUNNER_DIR)/run_menu_create_sites.sh

menu-certs:
	$(RUNNER_DIR)/run_menu_certs.sh

menu-site-options:
	$(RUNNER_DIR)/run_menu_site_options.sh

menu-ftp:
	$(RUNNER_DIR)/run_menu_ftp.sh

menu-smtp:
	$(RUNNER_DIR)/run_menu_smtp.sh

menu-ntlm:
	$(RUNNER_DIR)/run_menu_ntlm.sh

prepare-bitrix:
	$(RUNNER_DIR)/prepare_bitrix_enterprise.sh

bitrix-install:
	$(RUNNER_DIR)/install_bitrix_enterprise.sh

menu-transformer:
	$(RUNNER_DIR)/run_menu_transformer.sh

menu-extensions:
	$(RUNNER_DIR)/run_menu_extensions.sh

check-opensearch-menu:
	bash $(RUNNER_DIR)/check_opensearch_menu.sh

check-opensearch-dashboards:
	python3 $(RUNNER_DIR)/check_opensearch_dashboards.py

check-menu-extensions-config:
	python3 $(RUNNER_DIR)/check_menu_extensions_config.py

menu-snapd:
	$(RUNNER_DIR)/run_menu_snapd.sh

menu-security-settings:
	$(RUNNER_DIR)/run_menu_security_settings.sh

menu-security-tools:
	$(RUNNER_DIR)/run_menu_security_tools.sh

menu-firewall:
	$(RUNNER_DIR)/run_menu_firewall.sh

menu-security:
	$(RUNNER_DIR)/run_menu_security.sh

menu-timezone:
	$(RUNNER_DIR)/run_menu_timezone.sh

collect-logs:
	$(RUNNER_DIR)/collect_logs.sh

install-env smoke menu-php-version menu-sites menu-certs menu-site-options \
menu-ftp menu-smtp menu-ntlm prepare-bitrix bitrix-install menu-transformer menu-extensions \
menu-snapd menu-security-settings menu-security-tools menu-firewall \
menu-security menu-timezone: ensure-upload-repo

e2e:
	$(MAKE) tofu-init DISTRO=$(DISTRO) RUN_ID=$(RUN_ID)
	$(MAKE) tofu-apply DISTRO=$(DISTRO) RUN_ID=$(RUN_ID)
	$(MAKE) wait-ssh
	$(MAKE) bootstrap-host
	$(MAKE) upload-repo
	$(MAKE) install-env SKIP_UPLOAD_REPO=1
	$(MAKE) smoke SKIP_UPLOAD_REPO=1
	$(MAKE) menu-sites SKIP_UPLOAD_REPO=1
	$(MAKE) prepare-bitrix SKIP_UPLOAD_REPO=1
	$(MAKE) bitrix-install SKIP_UPLOAD_REPO=1
	$(MAKE) menu-transformer SKIP_UPLOAD_REPO=1
	$(MAKE) menu-site-options SKIP_UPLOAD_REPO=1
	$(MAKE) menu-ftp SKIP_UPLOAD_REPO=1
	$(MAKE) menu-extensions SKIP_UPLOAD_REPO=1
	$(MAKE) menu-security SKIP_UPLOAD_REPO=1
	$(MAKE) menu-timezone SKIP_UPLOAD_REPO=1
	$(MAKE) menu-smtp SKIP_UPLOAD_REPO=1
	$(MAKE) collect-logs
