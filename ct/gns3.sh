#!/usr/bin/env bash
_cs_boot="${COMMUNITY_SCRIPTS_CORE_DIR:-$(dirname "${BASH_SOURCE[0]}")/../../core}/core/build.func"
source "$_cs_boot" 2>/dev/null || source <(curl -fsSL "${COMMUNITY_SCRIPTS_CORE_URL:-https://raw.githubusercontent.com/community-scripts/core/main}/core/build.func")
# Copyright (c) 2021-2026 community-scripts ORG
# Author: Yumgi
# License: MIT | https://github.com/community-scripts/ProxmoxVE/raw/main/LICENSE
# Source: https://github.com/GNS3/gns3-server

APP="GNS3"
var_tags="${var_tags:-network;emulation;lab}"
var_cpu="${var_cpu:-4}"
var_ram="${var_ram:-4096}"
var_disk="${var_disk:-20}"
var_os="${var_os:-debian}"
var_version="${var_version:-13}"
var_arm64="${var_arm64:-yes}"
var_unprivileged="${var_unprivileged:-0}"
var_tun="${var_tun:-yes}"

export var_gns3_password="${var_gns3_password:-}"

header_info "$APP"
variables
color
catch_errors

function update_script() {
  header_info
  check_container_storage
  check_container_resources

  if [[ ! -d /opt/gns3-server ]]; then
    msg_error "No ${APP} Installation Found!"
    exit
  fi

  if check_for_gh_release "ubridge" "GNS3/ubridge"; then
    CLEAN_INSTALL=1 fetch_and_deploy_gh_release "ubridge" "GNS3/ubridge" "tarball"

    msg_info "Building uBridge"
    cd /opt/ubridge
    $STD make
    $STD make install
    msg_ok "Built uBridge"
  fi

  if check_for_gh_release "dynamips" "GNS3/dynamips"; then
    CLEAN_INSTALL=1 fetch_and_deploy_gh_release "dynamips" "GNS3/dynamips" "tarball"

    msg_info "Building Dynamips"
    cd /opt/dynamips
    $STD cmake -B build -DDYNAMIPS_CODE=stable
    $STD cmake --build build
    $STD cmake --install build
    msg_ok "Built Dynamips"
  fi

  if check_for_gh_release "vpcs" "GNS3/vpcs"; then
    CLEAN_INSTALL=1 fetch_and_deploy_gh_release "vpcs" "GNS3/vpcs" "tarball"

    msg_info "Building VPCS"
    cd /opt/vpcs
    $STD make
    $STD make install
    msg_ok "Built VPCS"
  fi

  if check_for_gh_release "gns3-server" "GNS3/gns3-server"; then
    msg_info "Stopping GNS3 Server"
    systemctl stop gns3-server
    msg_ok "Stopped GNS3 Server"

    PYTHON_VERSION="3.13" setup_uv

    msg_info "Updating GNS3 Server"
    $STD uv pip install --upgrade --python /opt/gns3-server/.venv/bin/python "gns3-server==${CHECK_UPDATE_RELEASE#v}"
    cat <<EOF >~/.gns3-server
${CHECK_UPDATE_RELEASE#v}
EOF
    msg_ok "Updated GNS3 Server"

    msg_info "Starting GNS3 Server"
    systemctl start gns3-server
    msg_ok "Started GNS3 Server"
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
echo -e "${GATEWAY}${BGN}http://${IP}:3080${CL}"
echo -e "${INFO}${YW}Credentials: /etc/gns3/gns3_server.conf${CL}"
