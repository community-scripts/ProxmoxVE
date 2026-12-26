#!/usr/bin/env bash
_cs_boot="${COMMUNITY_SCRIPTS_CORE_DIR:-$(dirname "${BASH_SOURCE[0]}")/../../core}/core/build.func"
source "$_cs_boot" 2>/dev/null || source <(curl -fsSL "${COMMUNITY_SCRIPTS_CORE_URL:-https://raw.githubusercontent.com/community-scripts/core/main}/core/build.func")
# Copyright (c) 2021-2026 community-scripts ORG
# Author: bvdberg01
# License: MIT | https://github.com/community-scripts/ProxmoxVE/raw/main/LICENSE
# Source: https://pterodactyl.io/ | Github: https://github.com/pterodactyl/panel

APP="Pterodactyl-Panel"
var_tags="${var_tags:-gaming}"
var_cpu="${var_cpu:-2}"
var_ram="${var_ram:-1024}"
var_disk="${var_disk:-4}"
var_os="${var_os:-debian}"
var_version="${var_version:-13}"
var_arm64="${var_arm64:-yes}"
var_unprivileged="${var_unprivileged:-1}"

export var_pterodactyl_panel_admin_email="${var_pterodactyl_panel_admin_email:-}"
export var_pterodactyl_panel_first_name="${var_pterodactyl_panel_first_name:-}"
export var_pterodactyl_panel_last_name="${var_pterodactyl_panel_last_name:-}"

header_info "$APP"
variables
color
catch_errors

function update_script() {
  header_info
  check_container_storage
  check_container_resources
  if [[ ! -d /opt/pterodactyl-panel ]]; then
    msg_error "No ${APP} Installation Found!"
    exit
  fi
  setup_mariadb
  PHP_VERSION="8.4" PHP_APACHE="YES" PHP_FPM="YES" PHP_MODULE="mysql" setup_php
  setup_composer

  if [[ -f /opt/${APP}_version.txt ]]; then
    mv /opt/"${APP}_version.txt" ~/.pterodactyl-panel
  fi

  if check_for_gh_release "pterodactyl-panel" "pterodactyl/panel"; then
    msg_info "Stopping Service"
    cd /opt/pterodactyl-panel
    $STD php artisan down
    msg_ok "Stopped Service"

    create_backup /opt/pterodactyl-panel/.env
    CLEAN_INSTALL=1 fetch_and_deploy_gh_release "pterodactyl-panel" "pterodactyl/panel" "prebuild" "latest" "/opt/pterodactyl-panel" "panel.tar.gz"
    restore_backup

    msg_info "Updating ${APP}"
    cd /opt/pterodactyl-panel
    $STD composer install --no-dev --optimize-autoloader --no-interaction
    $STD php artisan view:clear
    $STD php artisan config:clear
    $STD php artisan migrate --seed --force --no-interaction
    chown -R www-data:www-data /opt/pterodactyl-panel/*
    chmod -R 755 /opt/pterodactyl-panel/storage /opt/pterodactyl-panel/bootstrap/cache/
    ln -s /opt/pterodactyl-panel /var/www/pterodactyl
    msg_ok "Updated ${APP}"

    msg_info "Starting Service"
    $STD php artisan queue:restart
    $STD php artisan up
    msg_ok "Started Service"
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
