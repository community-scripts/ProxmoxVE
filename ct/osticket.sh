#!/usr/bin/env bash
_cs_boot="${COMMUNITY_SCRIPTS_CORE_DIR:-$(dirname "${BASH_SOURCE[0]}")/../../core}/core/build.func"
source "$_cs_boot" 2>/dev/null || source <(curl -fsSL "${COMMUNITY_SCRIPTS_CORE_URL:-https://raw.githubusercontent.com/community-scripts/core/main}/core/build.func")

# Copyright (c) 2021-2026 community-scripts ORG
# Author: MickLesk (CanbiZ)
# License: MIT | https://github.com/community-scripts/ProxmoxVE/raw/main/LICENSE
# Source: https://github.com/osTicket/osTicket

APP="osTicket"
var_tags="${var_tags:-helpdesk;ticketing}"
var_cpu="${var_cpu:-1}"
var_ram="${var_ram:-1024}"
var_disk="${var_disk:-4}"
var_os="${var_os:-debian}"
var_version="${var_version:-13}"
var_arm64="${var_arm64:-yes}"
var_unprivileged="${var_unprivileged:-1}"

export var_admin_user="${var_admin_user:-}"
export var_admin_pass="${var_admin_pass:-}"
export var_admin_email="${var_admin_email:-}"

header_info "$APP"
variables
color
catch_errors

function update_script() {
  header_info
  check_container_storage
  check_container_resources

  if [[ ! -f /opt/osticket/upload/include/ost-config.php ]]; then
    msg_error "No ${APP} Installation Found!"
    exit
  fi

  if check_for_gh_release "osticket" "osticket/osticket"; then
    msg_info "Stopping osTicket"
    systemctl stop cron nginx php8.4-fpm
    msg_ok "Stopped osTicket"

    CLEAN_INSTALL=1 CLEAN_INSTALL_KEEP="upload/include/ost-config.php upload/include/plugins upload/include/i18n" fetch_and_deploy_gh_release "osticket" "osticket/osticket" "prebuild" "latest" "/opt/osticket" "osTicket-v*.zip"

    msg_info "Upgrading osTicket Database"
    rm -rf /opt/osticket/upload/setup
    cd /opt/osticket/upload
    $STD php manage.php upgrade
    msg_ok "Upgraded osTicket Database"

    msg_info "Starting osTicket"
    systemctl start php8.4-fpm nginx cron
    msg_ok "Started osTicket"
    if ! php manage.php upgrade --summary 2>&1 | grep -q "No upgrade is pending"; then
      msg_warn "The osTicket database upgrade did not finish, log in as admin and complete it at /scp/upgrade.php"
    fi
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
echo -e "${GATEWAY}${BGN}http://${IP}/scp/${CL}"
echo -e "${INFO}${YW}Admin login: /opt/osticket_data/.env (inside the container)${CL}"
