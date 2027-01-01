#!/usr/bin/env bash
_cs_boot="${COMMUNITY_SCRIPTS_CORE_DIR:-$(dirname "${BASH_SOURCE[0]}")/../../core}/core/build.func"
source "$_cs_boot" 2>/dev/null || source <(curl -fsSL "${COMMUNITY_SCRIPTS_CORE_URL:-https://raw.githubusercontent.com/community-scripts/core/main}/core/build.func")

# Copyright (c) 2021-2026 community-scripts ORG
# Author: MickLesk (CanbiZ)
# License: MIT | https://github.com/community-scripts/ProxmoxVE/raw/main/LICENSE
# Source: https://github.com/Novik/ruTorrent

APP="ruTorrent"
var_tags="${var_tags:-torrent;downloader}"
var_cpu="${var_cpu:-1}"
var_ram="${var_ram:-1024}"
var_disk="${var_disk:-8}"
var_os="${var_os:-debian}"
var_version="${var_version:-13}"
var_arm64="${var_arm64:-yes}"
var_unprivileged="${var_unprivileged:-1}"

export var_admin_user="${var_admin_user:-}"
export var_admin_pass="${var_admin_pass:-}"

header_info "$APP"
variables
color
catch_errors

function update_script() {
  header_info
  check_container_storage
  check_container_resources

  if [[ ! -f /opt/rutorrent/conf/config.local.php ]]; then
    msg_error "No ${APP} Installation Found!"
    exit
  fi

  msg_info "Updating rTorrent"
  apt_update_safe
  $STD apt install --only-upgrade -y rtorrent
  msg_ok "Updated rTorrent"

  if check_for_gh_release "rutorrent" "Novik/ruTorrent"; then
    msg_info "Stopping ruTorrent"
    systemctl stop nginx
    msg_ok "Stopped ruTorrent"

    CLEAN_INSTALL=1 CLEAN_INSTALL_KEEP="conf/config.local.php" fetch_and_deploy_gh_release "rutorrent" "Novik/ruTorrent" "tarball" "latest" "/opt/rutorrent"
    rm -rf /opt/rutorrent/plugins/_cloudflare
    chown -R www-data:www-data /opt/rutorrent

    msg_info "Starting ruTorrent"
    systemctl restart rtorrent
    systemctl start nginx
    msg_ok "Started ruTorrent"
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
echo -e "${INFO}${YW}Login: /opt/rutorrent_data/.env (inside the container)${CL}"
