#!/usr/bin/env bash
_cs_boot="${COMMUNITY_SCRIPTS_CORE_DIR:-$(dirname "${BASH_SOURCE[0]}")/../../core}/core/build.func"
source "$_cs_boot" 2>/dev/null || source <(curl -fsSL "${COMMUNITY_SCRIPTS_CORE_URL:-https://raw.githubusercontent.com/community-scripts/core/main}/core/build.func")
# Copyright (c) 2021-2026 community-scripts ORG
# Author: Slaviša Arežina (tremor021)
# License: MIT | https://github.com/community-scripts/ProxmoxVE/raw/main/LICENSE
# Source: https://rclone.org/ | Github: https://github.com/rclone/rclone

APP="Rclone"
var_tags="${var_tags:-os}"
var_cpu="${var_cpu:-1}"
var_arm64="${var_arm64:-yes}"
var_unprivileged="${var_unprivileged:-1}"
if [[ -z "${var_os:-}" ]] && command -v pveversion >/dev/null 2>&1; then
  var_os=$(msg_menu "Choose the container OS" \
    "debian" "Debian 13" \
    "alpine" "Alpine (smaller footprint)")
fi

if [[ "${var_os:-}" == "alpine" ]]; then
  var_ram="${var_ram:-256}"
  var_disk="${var_disk:-1}"
  var_version="${var_version:-3.24}"
else
  var_ram="${var_ram:-512}"
  var_disk="${var_disk:-2}"
  var_version="${var_version:-13}"
fi

header_info "$APP"
variables
color
catch_errors

update_deb_based() {
  if [[ ! -d /opt/rclone ]]; then
    msg_error "No ${APP} Installation Found!"
    exit
  fi
  if grep -q -- '--rc-web-gui' /etc/systemd/system/rclone-web.service; then
    sed -i 's/rcd --rc-web-gui --rc-web-gui-no-open-browser --rc-addr/gui --no-open-browser --api-addr :5572 --addr/' /etc/systemd/system/rclone-web.service
    systemctl daemon-reload
    systemctl reset-failed rclone-web
  fi
  if check_for_gh_release "rclone" "rclone/rclone"; then
    msg_info "Stopping Service"
    systemctl stop rclone-web
    msg_ok "Stopped Service"

    fetch_and_deploy_gh_release "rclone" "rclone/rclone" "prebuild" "latest" "/opt/rclone" "rclone*linux-$(arch_resolve).zip"

    msg_info "Starting Service"
    systemctl start rclone-web
    msg_ok "Started Service"
    msg_ok "Updated successfully!"
  fi
  systemctl is-active -q rclone-web || systemctl start rclone-web
}

update_alpine() {
  if [ ! -d /opt/rclone ]; then
    msg_error "No ${APP} Installation Found!"
    exit
  fi
  if [[ -f /opt/rclone_version.txt ]]; then
    mv /opt/rclone_version.txt ~/.rclone
  fi
  if check_for_gh_release "rclone" "rclone/rclone"; then
    fetch_and_deploy_gh_release "rclone" "rclone/rclone" "prebuild" "latest" "/opt/rclone" "rclone*linux-$(arch_resolve).zip"
    msg_ok "Updated successfully!"
  fi
  if grep -q -- '--rc-web-gui' /etc/init.d/rclone; then
    sed -i 's/rcd --rc-web-gui --rc-web-gui-no-open-browser --rc-addr/gui --no-open-browser --api-addr :5572 --addr/' /etc/init.d/rclone
    $STD rc-service rclone restart
  fi
}

function update_script() {
  header_info
  check_container_storage
  check_container_resources
  run_os_update
}

start
build_container
description

msg_ok "Completed successfully!\n"
echo -e "${CREATING}${GN}${APP} setup has been successfully initialized!${CL}"
echo -e "${INFO}${YW}Access it using the following URL:${CL}"
echo -e "${GATEWAY}${BGN}http://${IP}:3000/login?url=http://${IP}:5572/${CL}"
