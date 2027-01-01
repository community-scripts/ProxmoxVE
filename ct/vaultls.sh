#!/usr/bin/env bash
_cs_boot="${COMMUNITY_SCRIPTS_CORE_DIR:-$(dirname "${BASH_SOURCE[0]}")/../../core}/core/build.func"
source "$_cs_boot" 2>/dev/null || source <(curl -fsSL "${COMMUNITY_SCRIPTS_CORE_URL:-https://raw.githubusercontent.com/community-scripts/core/main}/core/build.func")
# Copyright (c) 2021-2026 community-scripts ORG
# Author: MickLesk (CanbiZ)
# License: MIT | https://github.com/community-scripts/ProxmoxVE/raw/main/LICENSE
# Source: https://github.com/7ritn/VaulTLS

APP="VaulTLS"
var_tags="${var_tags:-certificates;mtls;security}"
var_cpu="${var_cpu:-2}"
var_ram="${var_ram:-3072}"
var_disk="${var_disk:-6}"
var_os="${var_os:-debian}"
var_version="${var_version:-13}"
#var_arm64="${var_arm64:-no}" # unset = ask the user; set yes/no only when verified
var_unprivileged="${var_unprivileged:-1}"

header_info "$APP"
variables
color
catch_errors

function update_script() {
  header_info
  check_container_storage
  check_container_resources

  if [[ ! -d /opt/vaultls ]]; then
    msg_error "No ${APP} Installation Found!"
    exit
  fi

  if check_for_gh_release "vaultls" "7ritn/VaulTLS"; then
    msg_info "Stopping VaulTLS"
    systemctl stop vaultls
    msg_ok "Stopped VaulTLS"

    CLEAN_INSTALL=1 fetch_and_deploy_gh_release "vaultls" "7ritn/VaulTLS" "tarball"
    RUST_PROFILE="minimal" setup_rust
    NODE_VERSION="26" setup_nodejs

    msg_info "Building VaulTLS"
    cd /opt/vaultls/frontend
    $STD npm ci
    $STD npm run build
    cd /opt/vaultls/backend
    $STD cargo build --release --locked
    cp target/release/backend /opt/vaultls/vaultls
    rm -rf /opt/vaultls/backend/target /opt/vaultls/frontend/node_modules
    msg_ok "Built VaulTLS"

    msg_info "Starting VaulTLS"
    systemctl start vaultls
    msg_ok "Started VaulTLS"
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
echo -e "${GATEWAY}${BGN}https://${IP}${CL}"
