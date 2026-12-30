#!/usr/bin/env bash
_cs_boot="${COMMUNITY_SCRIPTS_CORE_DIR:-$(dirname "${BASH_SOURCE[0]}")/../../core}/core/build.func"
source "$_cs_boot" 2>/dev/null || source <(curl -fsSL "${COMMUNITY_SCRIPTS_CORE_URL:-https://raw.githubusercontent.com/community-scripts/core/main}/core/build.func")
# Copyright (c) 2021-2026 community-scripts ORG
# Author: MickLesk
# License: MIT | https://github.com/community-scripts/ProxmoxVE/raw/main/LICENSE
# Source: https://github.com/Pouzor/homelable

APP="Homelable"
var_tags="${var_tags:-monitoring;network;visualization}"
var_cpu="${var_cpu:-2}"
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

  if [[ ! -d /opt/homelable ]]; then
    msg_error "No ${APP} Installation Found!"
    exit
  fi

  if check_for_gh_release "homelable" "Pouzor/homelable"; then
    NODE_VERSION="20" setup_nodejs

    msg_info "Stopping Service"
    systemctl stop homelable
    msg_ok "Stopped Service"

    create_backup /opt/homelable/backend/.env /opt/homelable/mcp/.env

    CLEAN_INSTALL=1 CLEAN_INSTALL_KEEP="data" fetch_and_deploy_gh_release "homelable" "Pouzor/homelable" "tarball" "latest" "/opt/homelable"

    restore_backup

    PYTHON_VERSION="3.13" setup_uv
    msg_info "Updating Python Dependencies"
    cd /opt/homelable/backend
    $STD uv venv --python 3.13 --clear /opt/homelable/backend/.venv
    $STD uv pip install --python /opt/homelable/backend/.venv/bin/python -r requirements.txt
    msg_ok "Updated Python Dependencies"

    msg_info "Rebuilding Frontend"
    cd /opt/homelable/frontend
    $STD npm ci
    $STD npm run build
    msg_ok "Rebuilt Frontend"

    if [[ -f /opt/homelable/mcp/.env ]]; then
      msg_info "Restoring MCP Server"
      MCP_OWNER=$(stat -c '%U' /opt/homelable/mcp/.env)
      cd /opt/homelable/mcp
      $STD uv venv --python /usr/bin/python3 --clear /opt/homelable/mcp/.venv
      $STD uv pip install --python /opt/homelable/mcp/.venv/bin/python -r requirements.txt
      chown -R "$MCP_OWNER":"$MCP_OWNER" /opt/homelable/mcp
      systemctl restart homelable-mcp
      msg_ok "Restored MCP Server"
    fi

    msg_info "Starting Service"
    systemctl start homelable
    msg_ok "Started Service"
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
echo -e "${GATEWAY}${BGN}http://${IP}:3000${CL}"
