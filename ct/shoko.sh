#!/usr/bin/env bash
_cs_boot="${COMMUNITY_SCRIPTS_CORE_DIR:-$(dirname "${BASH_SOURCE[0]}")/../../core}/core/build.func"
source "$_cs_boot" 2>/dev/null || source <(curl -fsSL "${COMMUNITY_SCRIPTS_CORE_URL:-https://raw.githubusercontent.com/community-scripts/core/main}/core/build.func")
# Copyright (c) 2021-2026 community-scripts ORG
# Author: MickLesk (CanbiZ)
# License: MIT | https://github.com/community-scripts/ProxmoxVE/raw/main/LICENSE
# Source: https://shokoanime.com/ | Github: https://github.com/ShokoAnime/ShokoServer

APP="Shoko"
var_tags="${var_tags:-media;anime}"
var_cpu="${var_cpu:-2}"
var_ram="${var_ram:-2048}"
var_disk="${var_disk:-10}"
var_os="${var_os:-debian}"
var_version="${var_version:-13}"
var_arm64="${var_arm64:-no}"
var_unprivileged="${var_unprivileged:-1}"

header_info "$APP"
variables
color
catch_errors

function update_script() {
  header_info
  check_container_storage
  check_container_resources

  if [[ ! -d /opt/shoko ]]; then
    msg_error "No ${APP} Installation Found!"
    exit
  fi

  # Shoko 6 may already be installed with only the .NET 8 runtime.
  local runtime_installed=false
  if ! is_package_installed "aspnetcore-runtime-10.0"; then
    DOTNET_VERSION="10" DOTNET_TYPE="aspnetcore" setup_dotnet
    runtime_installed=true
  fi

  if check_for_gh_release "shoko" "ShokoAnime/ShokoServer"; then
    msg_info "Stopping Service"
    systemctl stop shoko
    msg_ok "Stopped Service"

    CLEAN_INSTALL=1 fetch_and_deploy_gh_release "shoko" "ShokoAnime/ShokoServer" "prebuild" "latest" "/opt/shoko" "Shoko.CLI_Framework_any-x64.zip"
    chmod +x /opt/shoko/Shoko.CLI

    msg_info "Starting Service"
    systemctl start shoko
    msg_ok "Started Service"
    msg_ok "Updated successfully!"
  elif [[ "$runtime_installed" == true ]] && systemctl is-failed --quiet shoko; then
    systemctl start shoko
  fi
  exit
}

start
build_container
description

msg_ok "Completed Successfully!\n"
echo -e "${CREATING}${GN}${APP} setup has been successfully initialized!${CL}"
echo -e "${INFO}${YW}Access it using the following URL:${CL}"
echo -e "${GATEWAY}${BGN}http://${IP}:8111${CL}"
