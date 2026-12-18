#!/usr/bin/env bash
_cs_boot="${COMMUNITY_SCRIPTS_CORE_DIR:-$(dirname "${BASH_SOURCE[0]}")/../../core}/core/build.func"
source "$_cs_boot" 2>/dev/null || source <(curl -fsSL "${COMMUNITY_SCRIPTS_CORE_URL:-https://raw.githubusercontent.com/community-scripts/core/main}/core/build.func")
# Copyright (c) 2021-2026 community-scripts ORG
# Author: Slaviša Arežina (tremor021)
# License: MIT | https://github.com/community-scripts/ProxmoxVE/raw/main/LICENSE
# Source: https://www.powerdns.com/ | Github: https://github.com/poweradmin/poweradmin

APP="PowerDNS"
var_tags="${var_tags:-dns}"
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
  if [[ ! -d /opt/poweradmin ]]; then
    msg_error "No ${APP} Installation Found!"
    exit
  fi

  if [[ -f /opt/poweradmin/powerdns.db ]]; then
    msg_info "Moving PowerDNS database out of the web root"
    systemctl stop pdns apache2
    mkdir -p /var/lib/powerdns
    mv /opt/poweradmin/powerdns.db /var/lib/powerdns/powerdns.db
    sed -i 's#/opt/poweradmin/powerdns.db#/var/lib/powerdns/powerdns.db#' \
      /etc/powerdns/pdns.d/gsqlite3.conf /opt/poweradmin/config/settings.php
    chown pdns:pdns /var/lib/powerdns/powerdns.db
    chmod 664 /var/lib/powerdns/powerdns.db
    systemctl start pdns apache2
    msg_ok "Moved PowerDNS database out of the web root"
  fi

  msg_info "Updating PowerDNS"
  apt_update_safe
  $STD apt install -y --only-upgrade pdns-server pdns-backend-sqlite3
  msg_ok "Updated PowerDNS"

  if check_for_gh_release "poweradmin" "poweradmin/poweradmin"; then
    create_backup /opt/poweradmin/config/settings.php

    PHP_VERSION="8.3" PHP_APACHE="YES" PHP_FPM="YES" PHP_MODULE="gettext,tokenizer,sqlite3,ldap" setup_php
    CLEAN_INSTALL=1 fetch_and_deploy_gh_release "poweradmin" "poweradmin/poweradmin" "tarball"

    restore_backup

    msg_info "Updating Poweradmin"
    rm -rf /opt/poweradmin/install
    chown -R www-data:pdns /opt/poweradmin
    chmod 775 /opt/poweradmin
    msg_ok "Updated Poweradmin"

    msg_info "Restarting Services"
    systemctl restart pdns apache2
    msg_ok "Restarted Services"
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
echo -e "${GATEWAY}${BGN}http://${IP}${CL}"
