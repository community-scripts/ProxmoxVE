#!/usr/bin/env bash
_cs_boot="${COMMUNITY_SCRIPTS_CORE_DIR:-$(dirname "${BASH_SOURCE[0]}")/../../core}/core/build.func"
source "$_cs_boot" 2>/dev/null || source <(curl -fsSL "${COMMUNITY_SCRIPTS_CORE_URL:-https://raw.githubusercontent.com/community-scripts/core/main}/core/build.func")
# Copyright (c) 2021-2026 community-scripts ORG
# Author: Slaviša Arežina (tremor021)
# License: MIT | https://github.com/community-scripts/ProxmoxVE/raw/main/LICENSE
# Source: https://ipcheck.ing/ | Github: https://github.com/jason5ng32/MyIP

APP="MyIP"
var_tags="${var_tags:-network}"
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
  if [[ ! -d /opt/myip ]]; then
    msg_error "No ${APP} Installation Found!"
    exit
  fi

  NODE_VERSION="26" setup_nodejs

  if check_for_gh_release "myip" "jason5ng32/MyIP"; then
    msg_info "Stopping Services"
    systemctl stop myip
    msg_ok "Stopped Services"

    create_backup /opt/myip/.env
    CLEAN_INSTALL=1 CLEAN_INSTALL_KEEP="common/maxmind-db common/as-org-db common/as-rel-db common/peeringdb-db common/oui-db common/source-limits-db" \
      fetch_and_deploy_gh_release "myip" "jason5ng32/MyIP" "tarball"
    restore_backup

    msg_info "Rebuilding MyIP"
    cd /opt/myip
    $STD npm install
    $STD npm run build
    msg_ok "Rebuilt MyIP"

    msg_info "Starting Services"
    systemctl start myip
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
echo -e "${GATEWAY}${BGN}http://${IP}:18966${CL}"
