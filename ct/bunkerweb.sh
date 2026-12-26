#!/usr/bin/env bash
_cs_boot="${COMMUNITY_SCRIPTS_CORE_DIR:-$(dirname "${BASH_SOURCE[0]}")/../../core}/core/build.func"
source "$_cs_boot" 2>/dev/null || source <(curl -fsSL "${COMMUNITY_SCRIPTS_CORE_URL:-https://raw.githubusercontent.com/community-scripts/core/main}/core/build.func")
# Copyright (c) 2021-2026 tteck | community-scripts ORG
# Author: tteck (tteckster)
# License: MIT | https://github.com/community-scripts/ProxmoxVE/raw/main/LICENSE
# Source: https://www.bunkerweb.io/ | Github: https://github.com/bunkerity/bunkerweb

APP="BunkerWeb"
var_tags="${var_tags:-webserver}"
var_cpu="${var_cpu:-2}"
var_ram="${var_ram:-8192}"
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
  if [[ ! -d /etc/bunkerweb ]]; then
    msg_error "No ${APP} Installation Found!"
    exit
  fi

  $STD apt-mark hold bunkerweb nginx

  if check_for_gh_release "bunkerweb" "bunkerity/bunkerweb"; then
    msg_info "Updating BunkerWeb"
    RELEASE=$(get_latest_github_release "bunkerity/bunkerweb")
    cat <<EOF >/etc/apt/preferences.d/bunkerweb
Package: bunkerweb
Pin: version ${RELEASE}
Pin-Priority: 1001
EOF
    apt_update_safe
    NGINX_VERSION=$(apt-cache show "bunkerweb=${RELEASE}" | sed -n 's/^Depends:.*nginx (= \([^)]*\)).*/\1/p')
    $STD apt install -y --allow-downgrades --allow-change-held-packages bunkerweb="${RELEASE}" ${NGINX_VERSION:+"nginx=${NGINX_VERSION}"}
    $STD apt-mark hold bunkerweb nginx
    echo "${RELEASE}" >~/.bunkerweb
    msg_ok "Updated BunkerWeb"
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
echo -e "${GATEWAY}${BGN}http://${IP}/setup${CL}"
