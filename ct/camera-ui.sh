#!/usr/bin/env bash
_cs_boot="${COMMUNITY_SCRIPTS_CORE_DIR:-$(dirname "${BASH_SOURCE[0]}")/../../core}/core/build.func"
source "$_cs_boot" 2>/dev/null || source <(curl -fsSL "${COMMUNITY_SCRIPTS_CORE_URL:-https://raw.githubusercontent.com/community-scripts/core/main}/core/build.func")
# Copyright (c) 2021-2026 community-scripts ORG
# Author: MickLesk (CanbiZ)
# License: MIT | https://github.com/community-scripts/ProxmoxVE/raw/main/LICENSE
# Source: https://cameraui.com/ | Github: https://github.com/cameraui/camera.ui

APP="Camera-UI"
var_tags="${var_tags:-nvr;camera;homekit}"
var_cpu="${var_cpu:-2}"
var_ram="${var_ram:-2048}"
var_disk="${var_disk:-20}"
var_os="${var_os:-debian}"
var_version="${var_version:-13}"
var_unprivileged="${var_unprivileged:-1}"
var_gpu="${var_gpu:-yes}"
var_arm64="${var_arm64:-yes}"

header_info "$APP"
variables
color
catch_errors

function update_script() {
  header_info
  check_container_storage
  check_container_resources

  if [[ ! -f /etc/systemd/system/cameraui.service ]]; then
    msg_error "No camera.ui Installation Found!"
    exit
  fi

  NODE_VERSION="24" setup_nodejs

  if ! grep -q 'npm_config_legacy_peer_deps' /etc/systemd/system/cameraui.service; then
    sed -i '/^WorkingDirectory=/a Environment=npm_config_legacy_peer_deps=true' /etc/systemd/system/cameraui.service
    systemctl daemon-reload
    systemctl restart cameraui
  fi

  CURRENT=$(cameraui -v)
  LATEST=$(npm view camera.ui version 2>/dev/null)
  if [[ -z "$LATEST" ]]; then
    msg_error "Could not determine the latest camera.ui version from npm"
    exit
  fi
  if [[ "${CURRENT#v}" != "$LATEST" ]]; then
    msg_info "Stopping camera.ui"
    systemctl stop cameraui
    msg_ok "Stopped camera.ui"

    msg_info "Updating camera.ui launcher from ${CURRENT} to v${LATEST}"
    $STD npm install -g "camera.ui@${LATEST}"
    msg_ok "Updated camera.ui launcher"

    msg_info "Starting camera.ui"
    systemctl start cameraui
    msg_ok "Started camera.ui"
    msg_ok "Updated successfully!"
  else
    msg_ok "No update required. camera.ui launcher is already at v${LATEST}"
  fi
  exit
}

start
build_container
description

msg_ok "Completed Successfully!\n"
echo -e "${CREATING}${GN}${APP} setup has been successfully initialized!${CL}"
echo -e "${INFO}${YW}Access it using the following URL:${CL}"
echo -e "${GATEWAY}${BGN}https://${IP}:3443${CL}"
