#!/usr/bin/env bash
_cs_boot="${COMMUNITY_SCRIPTS_CORE_DIR:-$(dirname "${BASH_SOURCE[0]}")/../../core}/core/build.func"
source "$_cs_boot" 2>/dev/null || source <(curl -fsSL "${COMMUNITY_SCRIPTS_CORE_URL:-https://raw.githubusercontent.com/community-scripts/core/main}/core/build.func")
# Copyright (c) 2021-2026 community-scripts ORG
# Author: MickLesk (CanbiZ)
# License: MIT | https://github.com/community-scripts/ProxmoxVE/raw/main/LICENSE
# Source: https://github.com/freqtrade/freqtrade

APP="Freqtrade"
var_tags="${var_tags:-trading;crypto;bot}"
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

  if [[ ! -d /opt/freqtrade ]]; then
    msg_error "No ${APP} Installation Found!"
    exit
  fi

  if check_for_gh_release "freqtrade" "freqtrade/freqtrade"; then
    msg_info "Stopping Freqtrade"
    systemctl stop freqtrade
    msg_ok "Stopped Freqtrade"

    PYTHON_VERSION="3.13" setup_uv

    msg_info "Updating Freqtrade"
    $STD uv pip install --python /opt/freqtrade/.venv/bin/python --only-binary ta-lib "freqtrade==${CHECK_UPDATE_RELEASE}"
    $STD freqtrade install-ui
    cat <<EOF >~/.freqtrade
${CHECK_UPDATE_RELEASE}
EOF
    msg_ok "Updated Freqtrade"

    msg_info "Starting Freqtrade"
    systemctl start freqtrade
    msg_ok "Started Freqtrade"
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
echo -e "${GATEWAY}${BGN}http://${IP}:8080${CL}"
echo -e "${INFO}${YW}Login: api_server username/password in /opt/freqtrade_data/config.json${CL}"
