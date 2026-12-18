#!/usr/bin/env bash
_cs_boot="${COMMUNITY_SCRIPTS_CORE_DIR:-$(dirname "${BASH_SOURCE[0]}")/../../core}/core/build.func"
source "$_cs_boot" 2>/dev/null || source <(curl -fsSL "${COMMUNITY_SCRIPTS_CORE_URL:-https://raw.githubusercontent.com/community-scripts/core/main}/core/build.func")
# Copyright (c) 2021-2026 community-scripts ORG
# Author: Don Locke (DonLocke)
# License: MIT | https://github.com/community-scripts/ProxmoxVE/raw/main/LICENSE
# Source: https://www.wavelog.org/ | Github: https://github.com/wavelog/wavelog

APP="Wavelog"
var_tags="${var_tags:-radio-logging}"
var_cpu="${var_cpu:-1}"
var_ram="${var_ram:-512}"
var_disk="${var_disk:-2}"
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
  if [[ ! -d /opt/wavelog ]]; then
    msg_error "No ${APP} Installation Found!"
    exit
  fi
  setup_mariadb
  if check_for_gh_release "wavelog" "wavelog/wavelog"; then
    msg_info "Stopping Services"
    systemctl stop apache2
    msg_ok "Services Stopped"

    msg_info "Creating backup"
    cp /opt/wavelog/application/config/config.php /opt/config.php
    cp /opt/wavelog/application/config/database.php /opt/database.php
    cp -r /opt/wavelog/userdata /opt/userdata
    if [[ -f /opt/wavelog/assets/js/sections/custom.js ]]; then
      cp /opt/wavelog/assets/js/sections/custom.js /opt/custom.js
    fi
    msg_ok "Backup created"

    rm -rf /opt/wavelog
    PHP_VERSION="8.5" PHP_APACHE="YES" PHP_MAX_EXECUTION_TIME="600" setup_php
    fetch_and_deploy_gh_release "wavelog" "wavelog/wavelog" "tarball"

    msg_info "Updating Wavelog"
    rm -rf /opt/wavelog/install
    mv /opt/config.php /opt/wavelog/application/config/config.php
    mv /opt/database.php /opt/wavelog/application/config/database.php
    cp -r /opt/userdata/* /opt/wavelog/userdata
    rm -rf /opt/userdata
    if [[ -f /opt/custom.js ]]; then
      mv /opt/custom.js /opt/wavelog/assets/js/sections/custom.js
    fi
    chown -R www-data:www-data /opt/wavelog/
    find /opt/wavelog/ -type d -exec chmod 755 {} \;
    find /opt/wavelog/ -type f -exec chmod 664 {} \;
    msg_ok "Updated Wavelog"

    msg_info "Starting Services"
    systemctl start apache2
    msg_ok "Started Services"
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
