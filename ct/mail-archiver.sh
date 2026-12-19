#!/usr/bin/env bash
_cs_boot="${COMMUNITY_SCRIPTS_CORE_DIR:-$(dirname "${BASH_SOURCE[0]}")/../../core}/core/build.func"
source "$_cs_boot" 2>/dev/null || source <(curl -fsSL "${COMMUNITY_SCRIPTS_CORE_URL:-https://raw.githubusercontent.com/community-scripts/core/main}/core/build.func")
# Copyright (c) 2021-2026 community-scripts ORG
# Author: Slaviša Arežina (tremor021)
# License: MIT | https://github.com/community-scripts/ProxmoxVE/raw/main/LICENSE
# Source: https://github.com/s1t5/mail-archiver

APP="Mail-Archiver"
var_tags="${var_tags:-mail-archiver}"
var_cpu="${var_cpu:-1}"
var_ram="${var_ram:-2048}"
var_disk="${var_disk:-8}"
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
  if [[ ! -d /opt/mail-archiver ]]; then
    msg_error "No ${APP} Installation Found!"
    exit
  fi

  ensure_dependencies libgssapi-krb5-2 jq

  if check_for_gh_release "mail-archiver" "s1t5/mail-archiver"; then
    msg_info "Stopping Mail-Archiver"
    systemctl stop mail-archiver
    msg_ok "Stopped Mail-Archiver"

    create_backup /opt/mail-archiver/appsettings.json /opt/mail-archiver/.env /opt/mail-archiver/DataProtection-Keys

    CLEAN_INSTALL=1 fetch_and_deploy_gh_release "mail-archiver" "s1t5/mail-archiver" "tarball"

    msg_info "Updating Mail-Archiver"
    mv /opt/mail-archiver /opt/mail-archiver-build
    cd /opt/mail-archiver-build
    $STD dotnet restore
    $STD dotnet publish -c Release -o /opt/mail-archiver
    cp /opt/mail-archiver-build/appsettings.json /opt/mail-archiver-appsettings.json
    rm -rf /opt/mail-archiver-build
    msg_ok "Updated Mail-Archiver"

    restore_backup
    jq -s '.[0] as $new | ($new * .[1]) | .ReleaseNotes.AppVersion = $new.ReleaseNotes.AppVersion' \
      /opt/mail-archiver-appsettings.json /opt/mail-archiver/appsettings.json >/opt/mail-archiver-appsettings.merged &&
      mv /opt/mail-archiver-appsettings.merged /opt/mail-archiver/appsettings.json
    rm -f /opt/mail-archiver-appsettings.json /opt/mail-archiver-appsettings.merged

    msg_info "Starting Mail-Archiver"
    systemctl start mail-archiver
    msg_ok "Started Mail-Archiver"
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
echo -e "${GATEWAY}${BGN}http://${IP}:5000${CL}"
