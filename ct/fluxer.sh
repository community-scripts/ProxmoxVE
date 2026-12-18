#!/usr/bin/env bash
_cs_boot="${COMMUNITY_SCRIPTS_CORE_DIR:-$(dirname "${BASH_SOURCE[0]}")/../../core}/core/build.func"
source "$_cs_boot" 2>/dev/null || source <(curl -fsSL "${COMMUNITY_SCRIPTS_CORE_URL:-https://raw.githubusercontent.com/community-scripts/core/main}/core/build.func")
# Copyright (c) 2021-2026 community-scripts ORG
# Author: MickLesk (CanbiZ)
# License: MIT | https://github.com/community-scripts/ProxmoxVE/raw/main/LICENSE
# Source: https://fluxer.com/ | Github: https://github.com/fluxerapp/fluxer

APP="Fluxer"
var_tags="${var_tags:-chat;voip}"
var_cpu="${var_cpu:-2}"
var_ram="${var_ram:-2048}"
var_disk="${var_disk:-12}"
var_os="${var_os:-debian}"
var_version="${var_version:-13}"
var_arm64="${var_arm64:-yes}"
var_unprivileged="${var_unprivileged:-1}"

export var_fluxer_domain="${var_fluxer_domain:-}"

header_info "$APP"
variables
color
catch_errors

function update_script() {
  header_info
  check_container_storage
  check_container_resources

  if [[ ! -d /opt/fluxer/current ]]; then
    msg_error "No ${APP} Installation Found!"
    exit
  fi

  if check_for_gh_release "fluxer" "fluxerapp/fluxer" "" "" "fluxer-release@"; then
    msg_info "Stopping Fluxer"
    systemctl stop fluxerd
    msg_ok "Stopped Fluxer"

    CLEAN_INSTALL=1 fetch_and_deploy_gh_release "fluxer" "fluxerapp/fluxer" "prebuild" "latest" "/opt/fluxer/current" "fluxer-*-linux-$(arch_resolve).tar.zst" "fluxer-release@"

    msg_info "Updating Fluxer Runtime Packages"
    $STD apt update
    $STD apt install -y $(cat /opt/fluxer/current/share/runtime-packages)
    install -m 0644 /opt/fluxer/current/share/systemd/fluxerd.service /etc/systemd/system/fluxerd.service
    systemctl daemon-reload
    msg_ok "Updated Fluxer Runtime Packages"

    msg_info "Starting Fluxer"
    systemctl start fluxerd
    msg_ok "Started Fluxer"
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
echo -e "${GATEWAY}${BGN}https://${var_fluxer_domain:-${IP}}${CL}"
