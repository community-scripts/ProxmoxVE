#!/usr/bin/env bash
_cs_boot="${COMMUNITY_SCRIPTS_CORE_DIR:-$(dirname "${BASH_SOURCE[0]}")/../../core}/core/build.func"
source "$_cs_boot" 2>/dev/null || source <(curl -fsSL "${COMMUNITY_SCRIPTS_CORE_URL:-https://raw.githubusercontent.com/community-scripts/core/main}/core/build.func")
# Copyright (c) 2021-2026 community-scripts ORG
# Author: Jakub Matraszek (jmatraszek)
# License: MIT | https://github.com/community-scripts/ProxmoxVE/raw/main/LICENSE
# Source: https://www.cross-seed.org | Github: https://github.com/cross-seed/cross-seed

APP="cross-seed"
var_tags="${var_tags:-arr}"
var_cpu="${var_cpu:-1}"
var_ram="${var_ram:-1024}"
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

  NODE_VERSION="26" setup_nodejs
  ensure_dependencies build-essential

  if command -v cross-seed &>/dev/null; then
    current_version=$(node -p "require('$(npm root -g)/cross-seed/package.json').version")
    latest_version=$(npm show cross-seed version)
    if [ "$current_version" != "$latest_version" ]; then
      msg_info "Updating cross-seed from version v${current_version} to v${latest_version}"
      $STD npm install -g cross-seed@latest
      systemctl restart cross-seed
      msg_ok "Updated successfully!"
    elif ! cross-seed --version &>/dev/null; then
      msg_info "Reinstalling cross-seed v${current_version} for Node.js $(node -v)"
      $STD npm install -g "cross-seed@${current_version}"
      systemctl restart cross-seed
      msg_ok "Reinstalled cross-seed"
    else
      msg_ok "cross-seed is already at v${current_version}"
    fi
  else
    msg_error "No cross-seed Installation Found!"
    exit
  fi
  exit
}

start
build_container
description

msg_ok "Completed successfully!\n"
echo -e "${CREATING}${GN}${APP} setup has been successfully initialized!${CL}"
echo -e "${INFO}${YW}Access cross-seed API using the following URL:${CL}"
echo -e "${GATEWAY}${BGN}http://${IP}:2468${CL}"
