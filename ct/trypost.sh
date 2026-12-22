#!/usr/bin/env bash
_cs_boot="${COMMUNITY_SCRIPTS_CORE_DIR:-$(dirname "${BASH_SOURCE[0]}")/../../core}/core/build.func"
source "$_cs_boot" 2>/dev/null || source <(curl -fsSL "${COMMUNITY_SCRIPTS_CORE_URL:-https://raw.githubusercontent.com/community-scripts/core/main}/core/build.func")
# Copyright (c) 2021-2026 community-scripts ORG
# Author: MickLesk (CanbiZ)
# License: MIT | https://github.com/community-scripts/ProxmoxVE/raw/main/LICENSE
# Source: https://github.com/trypostit/trypost

APP="TryPost"
var_tags="${var_tags:-social-media;scheduler}"
var_cpu="${var_cpu:-2}"
var_ram="${var_ram:-3072}"
var_disk="${var_disk:-6}"
var_os="${var_os:-debian}"
var_version="${var_version:-13}"
var_arm64="${var_arm64:-yes}"
var_unprivileged="${var_unprivileged:-1}"

export var_admin_email="${var_admin_email:-}"
export var_admin_pass="${var_admin_pass:-}"

header_info "$APP"
variables
color
catch_errors

function update_script() {
  header_info
  check_container_storage
  check_container_resources

  if [[ ! -d /opt/trypost ]]; then
    msg_error "No ${APP} Installation Found!"
    exit
  fi

  if check_for_gh_release "trypost" "trypostit/trypost"; then
    PHP_VERSION="8.5" PHP_FPM="YES" setup_php
    msg_info "Stopping TryPost"
    systemctl stop trypost-horizon trypost-scheduler trypost-reverb
    msg_ok "Stopped TryPost"

    setup_composer
    NODE_VERSION="22" setup_nodejs
    CLEAN_INSTALL=1 fetch_and_deploy_gh_release "trypost" "trypostit/trypost" "tarball"

    msg_info "Updating TryPost"
    rm -rf /opt/trypost/storage
    ln -s /opt/trypost_data/storage /opt/trypost/storage
    ln -sf /opt/trypost_data/.env /opt/trypost/.env
    cd /opt/trypost
    $STD composer install --no-dev --no-interaction --prefer-dist --optimize-autoloader
    $STD php artisan migrate --force
    $STD php artisan changelog:sync
    $STD php artisan db:seed --class='Database\Seeders\PassportSeeder' --force
    $STD php artisan storage:link --force
    $STD php artisan wayfinder:generate --with-form
    $STD npm ci --no-audit --no-fund
    $STD npm run build
    rm -rf /opt/trypost/node_modules
    $STD php artisan optimize:clear
    $STD php artisan optimize
    chown -R www-data:www-data /opt/trypost /opt/trypost_data
    msg_ok "Updated TryPost"

    msg_info "Starting TryPost"
    systemctl reload php8.5-fpm
    systemctl start trypost-horizon trypost-scheduler trypost-reverb
    msg_ok "Started TryPost"
    msg_ok "Updated successfully!"
  fi
  exit
}

start
build_container
description

msg_ok "Completed Successfully!\n"
echo -e "${CREATING}${GN}${APP} setup has been successfully initialized!${CL}"
echo -e "${INFO}${YW}Access it using the following URL:${CL}"
echo -e "${GATEWAY}${BGN}http://${IP}${CL}"
echo -e "${INFO}${YW}Admin login: /opt/trypost_data/.env (inside the container)${CL}"
