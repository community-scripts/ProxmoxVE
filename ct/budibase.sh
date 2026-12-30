#!/usr/bin/env bash
_cs_boot="${COMMUNITY_SCRIPTS_CORE_DIR:-$(dirname "${BASH_SOURCE[0]}")/../../core}/core/build.func"
source "$_cs_boot" 2>/dev/null || source <(curl -fsSL "${COMMUNITY_SCRIPTS_CORE_URL:-https://raw.githubusercontent.com/community-scripts/core/main}/core/build.func")
# Copyright (c) 2021-2026 community-scripts ORG
# Author: MickLesk (CanbiZ)
# License: MIT | https://github.com/community-scripts/ProxmoxVE/raw/main/LICENSE
# Source: https://budibase.com/ | Github: https://github.com/Budibase/budibase

APP="Budibase"
var_tags="${var_tags:-low-code;apps;automation}"
var_cpu="${var_cpu:-4}"
var_ram="${var_ram:-6144}"
var_disk="${var_disk:-16}"
var_os="${var_os:-debian}"
var_version="${var_version:-13}"
#var_arm64="${var_arm64:-no}" # unset = ask the user; set yes/no only when verified
var_unprivileged="${var_unprivileged:-1}"

header_info "$APP"
variables
color
catch_errors

function update_script() {
  header_info
  check_container_storage
  check_container_resources

  if [[ ! -d /opt/budibase ]]; then
    msg_error "No ${APP} Installation Found!"
    exit
  fi

  [[ -f ~/.silo ]] && mv ~/.silo ~/.silo_s3
  if check_for_gh_release "silo_s3" "pgsty/silo"; then
    msg_info "Stopping Budibase Silo"
    systemctl stop budibase-silo
    msg_ok "Stopped Budibase Silo"

    CLEAN_INSTALL=1 fetch_and_deploy_gh_release "silo_s3" "pgsty/silo" "prebuild" "latest" "/opt/silo" "silo_*_linux_$(arch_resolve).tar.gz"

    msg_info "Starting Budibase Silo"
    systemctl start budibase-silo
    msg_ok "Started Budibase Silo"
  fi

  if check_for_gh_release "budibase" "Budibase/budibase"; then
    msg_info "Stopping Budibase"
    systemctl stop budibase-server budibase-worker budibase-sqs
    msg_ok "Stopped Budibase"

    NODE_VERSION="26" NODE_MODULE="yarn@1.22.22" setup_nodejs
    CLEAN_INSTALL=1 fetch_and_deploy_gh_release "budibase" "Budibase/budibase" "tarball"

    msg_info "Building Budibase"
    cd /opt/budibase
    $STD yarn install --frozen-lockfile
    CI=true $STD yarn build:apps
    $STD yarn cache clean
    sed -i "s/^BUDIBASE_VERSION=.*/BUDIBASE_VERSION=$(cat ~/.budibase)/" /opt/budibase_data/.env
    msg_ok "Built Budibase"

    msg_info "Starting Budibase"
    systemctl start budibase-sqs budibase-worker budibase-server
    msg_ok "Started Budibase"
    msg_ok "Updated Budibase successfully!"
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
