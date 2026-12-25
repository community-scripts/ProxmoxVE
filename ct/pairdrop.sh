#!/usr/bin/env bash
_cs_boot="${COMMUNITY_SCRIPTS_CORE_DIR:-$(dirname "${BASH_SOURCE[0]}")/../../core}/core/build.func"
source "$_cs_boot" 2>/dev/null || source <(curl -fsSL "${COMMUNITY_SCRIPTS_CORE_URL:-https://raw.githubusercontent.com/community-scripts/core/main}/core/build.func")
# Copyright (c) 2021-2026 tteck | community-scripts ORG
# Author: tteck (tteckster)
# License: MIT | https://github.com/community-scripts/ProxmoxVE/raw/main/LICENSE
# Source: https://pairdrop.net/ | Github: https://github.com/schlagmichdoch/PairDrop

APP="PairDrop"
var_tags="${var_tags:-sharing}"
var_cpu="${var_cpu:-1}"
var_ram="${var_ram:-512}"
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
  if [[ ! -d /opt/pairdrop ]]; then
    msg_error "No ${APP} Installation Found!"
    exit
  fi
  if check_for_gh_release "pairdrop" "schlagmichdoch/PairDrop"; then
    NODE_VERSION="22" setup_nodejs

    msg_info "Stopping Service"
    systemctl stop pairdrop
    msg_ok "Stopped Service"

    fetch_and_deploy_gh_release "pairdrop" "schlagmichdoch/PairDrop" "tarball"

    msg_info "Configuring PairDrop"
    cd /opt/pairdrop
    sed -i 's|^import parser from "ua-parser-js"|import { UAParser as parser } from "ua-parser-js"|' /opt/pairdrop/server/peer.js
    $STD npm install
    msg_ok "Configured PairDrop"

    msg_info "Starting Service"
    systemctl start pairdrop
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
echo -e "${GATEWAY}${BGN}http://${IP}:3000${CL}"
