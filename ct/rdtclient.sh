#!/usr/bin/env bash
_cs_boot="${COMMUNITY_SCRIPTS_CORE_DIR:-$(dirname "${BASH_SOURCE[0]}")/../../core}/core/build.func"
source "$_cs_boot" 2>/dev/null || source <(curl -fsSL "${COMMUNITY_SCRIPTS_CORE_URL:-https://raw.githubusercontent.com/community-scripts/core/main}/core/build.func")
# Copyright (c) 2021-2026 tteck | community-scripts ORG
# Author: tteck (tteckster)
# License: MIT | https://github.com/community-scripts/ProxmoxVE/raw/main/LICENSE
# Source: https://github.com/rogerfar/rdt-client

APP="RDTClient"
var_tags="${var_tags:-torrent}"
var_cpu="${var_cpu:-1}"
var_ram="${var_ram:-1024}"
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
  if [[ ! -d /opt/rdtc/ ]]; then
    msg_error "No ${APP} Installation Found!"
    exit
  fi
  if check_for_gh_release "rdt-client" "rogerfar/rdt-client"; then
    msg_info "Stopping Service"
    systemctl stop rdtc
    msg_ok "Stopped Service"

    msg_info "Creating backup"
    mkdir -p /opt/rdtc-backup
    cp -R /opt/rdtc/appsettings.json /opt/rdtc-backup/
    msg_ok "Backup created"

    fetch_and_deploy_gh_release "rdt-client" "rogerfar/rdt-client" "prebuild" "latest" "/opt/rdtc" "RealDebridClient.zip"
    cp -R /opt/rdtc-backup/appsettings.json /opt/rdtc/
    rm -rf /opt/rdtc-backup

    msg_info "Starting Service"
    systemctl start rdtc
    msg_ok "Started Service"
    msg_ok "Updated successfully!"
  fi

  DOTNET_VERSION="$(grep -oP '"tfm": "net\K[0-9]+' /opt/rdtc/RdtClient.Web.runtimeconfig.json)"
  if ! dpkg -s "aspnetcore-runtime-${DOTNET_VERSION}.0" &>/dev/null; then
    msg_info "Installing .NET ${DOTNET_VERSION} Runtime"
    $STD apt update
    $STD apt install -y "aspnetcore-runtime-${DOTNET_VERSION}.0"
    OLD_RUNTIMES="$(dpkg-query -W -f='${db:Status-Abbrev}${Package}\n' 'aspnetcore-runtime-*' | awk -v keep="aspnetcore-runtime-${DOTNET_VERSION}.0" '$1 == "ii" && $2 != keep {print $2}')"
    if [[ -n "$OLD_RUNTIMES" ]]; then
      $STD apt purge -y $OLD_RUNTIMES
    fi
    systemctl restart rdtc
    msg_ok "Installed .NET ${DOTNET_VERSION} Runtime"
  fi
  exit
}

start
build_container
description

msg_ok "Completed successfully!\n"
echo -e "${CREATING}${GN}${APP} setup has been successfully initialized!${CL}"
echo -e "${INFO}${YW}Access it using the following URL:${CL}"
echo -e "${GATEWAY}${BGN}http://${IP}:6500${CL}"
