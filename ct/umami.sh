#!/usr/bin/env bash
_cs_boot="${COMMUNITY_SCRIPTS_CORE_DIR:-$(dirname "${BASH_SOURCE[0]}")/../../core}/core/build.func"
source "$_cs_boot" 2>/dev/null || source <(curl -fsSL "${COMMUNITY_SCRIPTS_CORE_URL:-https://raw.githubusercontent.com/community-scripts/core/main}/core/build.func")
# Copyright (c) 2021-2026 tteck | community-scripts ORG
# Author: tteck (tteckster)
# License: MIT | https://github.com/community-scripts/ProxmoxVE/raw/main/LICENSE
# Source: https://umami.is/ | Github: https://github.com/umami-software/umami

APP="Umami"
var_tags="${var_tags:-analytics}"
var_cpu="${var_cpu:-2}"
var_ram="${var_ram:-4096}"
var_disk="${var_disk:-12}"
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
  if [[ ! -d /opt/umami ]]; then
    msg_error "No ${APP} Installation Found!"
    exit
  fi

  if ! grep -q '^APP_SECRET=' /opt/umami/.env 2>/dev/null; then
    msg_info "Setting APP_SECRET"
    # 3.5 dropped the DATABASE_URL fallback; the same value keeps logins and session IDs valid
    DB_URL=$(sed -n 's/^DATABASE_URL=//p' /opt/umami/.env 2>/dev/null | head -n1)
    echo "APP_SECRET=${DB_URL:-$(openssl rand -hex 32)}" >>/opt/umami/.env
    systemctl restart umami
    msg_ok "Set APP_SECRET"
  fi

  if check_for_gh_release "umami" "umami-software/umami"; then
    msg_info "Stopping Service"
    systemctl stop umami
    msg_ok "Stopped Service"

    create_backup /opt/umami/.env
    CLEAN_INSTALL=1 fetch_and_deploy_gh_release "umami" "umami-software/umami" "tarball"
    restore_backup

    PNPM_VERSION=$(jq -r '.engines.pnpm // "latest"' /opt/umami/package.json)
    NODE_VERSION="22" NODE_MODULE="pnpm@${PNPM_VERSION}" setup_nodejs

    msg_info "Updating Umami"
    cd /opt/umami
    $STD pnpm install
    $STD pnpm run build
    msg_ok "Updated Umami"

    msg_info "Starting Service"
    systemctl start umami
    msg_ok "Started Service"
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
echo -e "${GATEWAY}${BGN}http://${IP}:3000${CL}"
