#!/usr/bin/env bash
_cs_boot="${COMMUNITY_SCRIPTS_CORE_DIR:-$(dirname "${BASH_SOURCE[0]}")/../../core}/core/build.func"
source "$_cs_boot" 2>/dev/null || source <(curl -fsSL "${COMMUNITY_SCRIPTS_CORE_URL:-https://raw.githubusercontent.com/community-scripts/core/main}/core/build.func")
# Copyright (c) 2021-2026 community-scripts ORG
# Author: quantumryuu | Co-Author: Slaviša Arežina (tremor021)
# License: MIT | https://github.com/community-scripts/ProxmoxVE/raw/main/LICENSE
# Source: https://firefly-iii.org/ | Github: https://github.com/firefly-iii/firefly-iii

APP="Firefly"
var_tags="${var_tags:-finance}"
var_cpu="${var_cpu:-1}"
var_ram="${var_ram:-1024}"
var_disk="${var_disk:-4}"
var_os="${var_os:-debian}"
var_version="${var_version:-13}"
var_arm64="${var_arm64:-yes}"
var_unprivileged="${var_unprivileged:-1}"

header_info "$APP"
variables
color
catch_errors

function update_script() {
  header_info
  check_container_storage
  check_container_resources

  if [[ ! -d /opt/firefly ]]; then
    msg_error "No ${APP} Installation Found!"
    exit
  fi

  setup_mariadb
  PHP_VERSION="8.6" PHP_APACHE="YES" setup_php

  if check_for_gh_release "firefly" "firefly-iii/firefly-iii"; then
    systemctl stop apache2

    create_backup /opt/firefly/.env /opt/firefly/storage
    CLEAN_INSTALL=1 CLEAN_INSTALL_KEEP="dataimporter" fetch_and_deploy_gh_release "firefly" "firefly-iii/firefly-iii" "prebuild" "latest" "/opt/firefly" "FireflyIII-*.zip"
    restore_backup
    setup_composer

    msg_info "Updating Firefly"
    chown -R www-data:www-data /opt/firefly
    chmod -R 775 /opt/firefly/storage
    mkdir -p /opt/firefly/storage/framework/cache/data
    mkdir -p /opt/firefly/storage/framework/sessions
    mkdir -p /opt/firefly/storage/framework/views
    mkdir -p /opt/firefly/storage/logs
    mkdir -p /opt/firefly/bootstrap/cache
    chown -R www-data:www-data /opt/firefly/{storage,bootstrap/cache}
    cd /opt/firefly
    $STD runuser -u www-data -- composer install --no-dev --optimize-autoloader
    $STD runuser -u www-data -- composer dump-autoload -o

    $STD runuser -u www-data -- php artisan cache:clear
    $STD runuser -u www-data -- php artisan config:clear
    $STD runuser -u www-data -- php artisan route:clear
    $STD runuser -u www-data -- php artisan view:clear

    $STD runuser -u www-data -- php artisan migrate --seed --force
    $STD runuser -u www-data -- php artisan firefly-iii:upgrade-database
    $STD runuser -u www-data -- php artisan firefly-iii:laravel-passport-keys

    $STD runuser -u www-data -- php artisan storage:link || true
    $STD runuser -u www-data -- php artisan optimize
    msg_ok "Updated Firefly"

    if [[ -f /opt/firefly/dataimporter/.env && (-f /opt/firefly/dataimporter/artisan || -f "$HOME/.dataimporter.pending") ]]; then
      create_backup /opt/firefly/dataimporter/.env /opt/firefly/dataimporter/storage
      CLEAN_INSTALL=1 fetch_and_deploy_gh_release "dataimporter" "firefly-iii/data-importer" "prebuild" "latest" "/opt/firefly/dataimporter" "DataImporter-v*.tar.gz"
      restore_backup

      msg_info "Updating Firefly Importer"
      chown -R www-data:www-data /opt/firefly/dataimporter
      cd /opt/firefly/dataimporter
      $STD runuser -u www-data -- php artisan cache:clear file
      $STD runuser -u www-data -- php artisan view:clear
      msg_ok "Updated Firefly Importer"
    elif [[ -d /opt/firefly/dataimporter ]]; then
      msg_warn "Skipping incomplete Firefly Data Importer installation in /opt/firefly/dataimporter"
    fi
    systemctl start apache2
    msg_ok "Updated successfully!"
  fi
  exit
}

start
build_container
description

msg_ok "Completed successfully!\n"
echo -e "${CREATING}${GN}${APP} setup has been successfully initialized!${CL}"
echo -e "${INFO}${YW}Access it using the following URL:${CL}"
echo -e "${GATEWAY}${BGN}http://${IP}${CL}"
