#!/usr/bin/env bash
_cs_boot="${COMMUNITY_SCRIPTS_CORE_DIR:-$(dirname "${BASH_SOURCE[0]}")/../../core}/core/build.func"
source "$_cs_boot" 2>/dev/null || source <(curl -fsSL "${COMMUNITY_SCRIPTS_CORE_URL:-https://raw.githubusercontent.com/community-scripts/core/main}/core/build.func")
# Copyright (c) 2021-2026 community-scripts ORG
# Author: MickLesk (CanbiZ)
# License: MIT | https://github.com/community-scripts/ProxmoxVE/raw/main/LICENSE
# Source: https://edgeever.org/ | Github: https://github.com/tianma-if/edgeever

APP="EdgeEver"
var_tags="${var_tags:-notes;knowledge-base;markdown}"
var_cpu="${var_cpu:-2}"
var_ram="${var_ram:-3072}"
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

  if [[ ! -d /opt/edgeever ]]; then
    msg_error "No ${APP} Installation Found!"
    exit
  fi

  if check_for_gh_release "edgeever" "tianma-if/edgeever"; then
    msg_info "Stopping EdgeEver"
    systemctl stop edgeever
    msg_ok "Stopped EdgeEver"

    CLEAN_INSTALL=1 fetch_and_deploy_gh_release "edgeever" "tianma-if/edgeever" "tarball"
    NODE_VERSION="24" NODE_MODULE="$(jq -r '.packageManager' /opt/edgeever/package.json)" setup_nodejs

    msg_info "Building EdgeEver"
    cd /opt/edgeever
    $STD bun install --frozen-lockfile \
      --filter edgeever \
      --filter @edgeever/api \
      --filter @edgeever/connectors \
      --filter @edgeever/public-network \
      --filter @edgeever/web
    $STD bun run build:web
    $STD bun scripts/precompress-self-hosted-assets.mjs
    $STD bun run build:self-hosted
    cp dist/self-hosted/self-hosted-server.js scripts/self-hosted-server.js
    rm -rf node_modules apps/*/node_modules packages/*/node_modules dist ~/.bun/install/cache
    msg_ok "Built EdgeEver"

    msg_info "Starting EdgeEver"
    systemctl start edgeever
    msg_ok "Started EdgeEver"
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
echo -e "${GATEWAY}${BGN}http://${IP}:8787${CL}"
echo -e "${INFO}${YW}Admin password: /opt/edgeever_data/.env (inside the container)${CL}"
