#!/usr/bin/env bash
_cs_boot="${COMMUNITY_SCRIPTS_CORE_DIR:-$(dirname "${BASH_SOURCE[0]}")/../../core}/core/build.func"
source "$_cs_boot" 2>/dev/null || source <(curl -fsSL "${COMMUNITY_SCRIPTS_CORE_URL:-https://raw.githubusercontent.com/community-scripts/core/main}/core/build.func")
# Copyright (c) 2021-2026 community-scripts ORG
# Author: MickLesk (CanbiZ)
# License: MIT | https://github.com/community-scripts/ProxmoxVE/raw/main/LICENSE
# Source: https://penpot.app/

APP="Penpot"
var_tags="${var_tags:-design;prototyping}"
var_cpu="${var_cpu:-4}"
var_ram="${var_ram:-8192}"
var_disk="${var_disk:-20}"
var_os="${var_os:-debian}"
var_version="${var_version:-13}"
#var_arm64="${var_arm64:-no}" # unset = ask the user; set yes/no only when verified
var_unprivileged="${var_unprivileged:-1}"

export var_admin_email="${var_admin_email:-}"
export var_admin_password="${var_admin_password:-}"

header_info "$APP"
variables
color
catch_errors

function update_script() {
  header_info
  check_container_storage
  check_container_resources

  if [[ ! -d /opt/penpot ]]; then
    msg_error "No ${APP} Installation Found!"
    exit
  fi

  if check_for_gh_release "penpot" "penpot/penpot"; then
    msg_info "Stopping Penpot"
    systemctl stop penpot-exporter penpot-backend
    msg_ok "Stopped Penpot"

    CLEAN_INSTALL=1 fetch_and_deploy_gh_release "penpot" "penpot/penpot" "tarball"

    RUST_TOOLCHAIN="$(sed -n 's/^export RUST_VERSION=//p' /opt/penpot/render-wasm/_build_env)" RUST_PROFILE="minimal" setup_rust
    fetch_and_deploy_gh_tag "emsdk" "emscripten-core/emsdk" "$(sed -n 's/.*EMSCRIPTEN_VERSION=\([0-9.]*\).*/\1/p' /opt/penpot/docker/devenv/Dockerfile)" "/opt/emsdk"

    msg_info "Updating Build Toolchain"
    $STD /opt/emsdk/emsdk install "$(cat ~/.emsdk)"
    $STD /opt/emsdk/emsdk activate "$(cat ~/.emsdk)"
    msg_ok "Updated Build Toolchain"

    msg_info "Building Penpot Frontend (Patience)"
    cd /opt/penpot/frontend
    $STD ./scripts/build "$(cat ~/.penpot)"
    msg_ok "Built Penpot Frontend"

    msg_info "Building Penpot Backend"
    cd /opt/penpot/backend
    $STD ./scripts/build "$(cat ~/.penpot)"
    msg_ok "Built Penpot Backend"

    msg_info "Building Penpot Exporter"
    cd /opt/penpot/exporter
    $STD ./scripts/build "$(cat ~/.penpot)"
    cd /opt/penpot/exporter/target
    $STD ./setup
    rm -rf /opt/penpot/render-wasm/target /tmp/emsdk_cache
    msg_ok "Built Penpot Exporter"

    msg_info "Starting Penpot"
    systemctl start penpot-backend penpot-exporter
    msg_ok "Started Penpot"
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
echo -e "${INFO}${YW}Admin login: ADMIN_EMAIL / ADMIN_PASSWORD in /opt/penpot_data/.env${CL}"
