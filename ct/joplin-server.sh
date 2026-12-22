#!/usr/bin/env bash
_cs_boot="${COMMUNITY_SCRIPTS_CORE_DIR:-$(dirname "${BASH_SOURCE[0]}")/../../core}/core/build.func"
source "$_cs_boot" 2>/dev/null || source <(curl -fsSL "${COMMUNITY_SCRIPTS_CORE_URL:-https://raw.githubusercontent.com/community-scripts/core/main}/core/build.func")
# Copyright (c) 2021-2026 community-scripts ORG
# Author: Slaviša Arežina (tremor021)
# License: MIT | https://github.com/community-scripts/ProxmoxVE/raw/main/LICENSE
# Source: https://joplinapp.org/ | Github: https://github.com/laurent22/joplin

APP="Joplin-Server"
var_tags="${var_tags:-notes}"
var_cpu="${var_cpu:-2}"
var_ram="${var_ram:-6144}"
var_disk="${var_disk:-20}"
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
  if [[ ! -d /opt/joplin-server ]]; then
    msg_error "No ${APP} Installation Found!"
    exit
  fi

  NODE_VERSION="24" NODE_MODULE="yarn,npm,pm2" setup_nodejs

  if check_for_gh_release "joplin-server" "laurent22/joplin"; then
    msg_info "Stopping Services"
    systemctl stop joplin-server
    msg_ok "Stopped Services"

    STORAGE_KEEP=""
    while IFS= read -r STORAGE_PATH; do
      if [[ "$STORAGE_PATH" == /opt/joplin-server/?* ]]; then
        STORAGE_KEEP+=" ${STORAGE_PATH#/opt/joplin-server/}"
      fi
    done < <(sed -n 's/^STORAGE_DRIVER\(_FALLBACK\)\?=.*Path=\([^;"'"'"']*\).*/\2/p' /opt/joplin-server/.env)

    create_backup /opt/joplin-server/.env
    CLEAN_INSTALL=1 CLEAN_INSTALL_KEEP="${STORAGE_KEEP# }" fetch_and_deploy_gh_release "joplin-server" "laurent22/joplin" "tarball"
    restore_backup

    msg_info "Updating Joplin-Server"
    cd /opt/joplin-server
    sed -i "/onenote-converter/d" packages/lib/package.json
    $STD yarn config set --home enableTelemetry 0
    export BUILD_SEQUENCIAL=1
    $STD yarn workspaces focus @joplin/server
    $STD yarn workspaces foreach -R --topological-dev --from @joplin/server run build
    $STD yarn workspaces foreach -R --topological-dev --from @joplin/server run tsc
    msg_ok "Updated Joplin-Server"

    msg_info "Starting Services"
    systemctl start joplin-server
    msg_ok "Started Services"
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
echo -e "${GATEWAY}${BGN}http://${IP}:22300${CL}"
