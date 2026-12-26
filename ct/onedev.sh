#!/usr/bin/env bash
_cs_boot="${COMMUNITY_SCRIPTS_CORE_DIR:-$(dirname "${BASH_SOURCE[0]}")/../../core}/core/build.func"
source "$_cs_boot" 2>/dev/null || source <(curl -fsSL "${COMMUNITY_SCRIPTS_CORE_URL:-https://raw.githubusercontent.com/community-scripts/core/main}/core/build.func")
# Copyright (c) 2021-2026 community-scripts ORG
# Author: kristocopani
# License: MIT | https://github.com/community-scripts/ProxmoxVE/raw/main/LICENSE
# Source: https://onedev.io/ | Github: https://github.com/theonedev/onedev

APP="OneDev"
var_tags="${var_tags:-git}"
var_cpu="${var_cpu:-2}"
var_ram="${var_ram:-2048}"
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

  # Installs from before 16.9.0 keep their onedev.service; newer ones get onedev.server.service
  SERVICE="onedev.server"
  [[ -f /etc/systemd/system/onedev.service ]] && SERVICE="onedev"
  if [[ ! -f "/etc/systemd/system/${SERVICE}.service" ]]; then
    msg_error "No ${APP} Installation Found!"
    exit
  fi

  if check_for_gh_release "onedev" "theonedev/onedev"; then
    JAVA_VERSION="21" setup_java

    msg_info "Stopping Service"
    systemctl stop "$SERVICE"
    msg_ok "Stopped Service"

    msg_info "Updating OneDev"
    cd /opt
    curl -fsSL "https://code.onedev.io/onedev/server/~sites/public/onedev-latest.tar.gz" -o onedev-latest.tar.gz
    tar -xzf onedev-latest.tar.gz
    $STD /opt/onedev-latest/bin/upgrade.sh /opt/onedev
    rm -rf /opt/onedev-latest
    rm -rf /opt/onedev-latest.tar.gz
    echo "${CHECK_UPDATE_RELEASE}" >~/.onedev
    msg_ok "Updated OneDev"

    msg_info "Starting Service"
    systemctl start "$SERVICE"
    msg_ok "Started Service"
    msg_ok "Updated successfully!"
    exit
  fi
}

start
build_container
description

msg_ok "Completed successfully!\n"
echo -e "${CREATING}${GN}${APP} setup has been successfully initialized!${CL}"
echo -e "${INFO}${YW}Access it using the following URL:${CL}"
echo -e "${GATEWAY}${BGN}http://${IP}:6610${CL}"
