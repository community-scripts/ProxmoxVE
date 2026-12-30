#!/usr/bin/env bash
_cs_boot="${COMMUNITY_SCRIPTS_CORE_DIR:-$(dirname "${BASH_SOURCE[0]}")/../../core}/core/build.func"
source "$_cs_boot" 2>/dev/null || source <(curl -fsSL "${COMMUNITY_SCRIPTS_CORE_URL:-https://raw.githubusercontent.com/community-scripts/core/main}/core/build.func")
# Copyright (c) 2021-2026 community-scripts ORG
# Author: MickLesk (CanbiZ)
# License: MIT | https://github.com/community-scripts/ProxmoxVE/raw/main/LICENSE
# Source: https://yopass.se/ | Github: https://github.com/jhaals/yopass

APP="Yopass"
var_tags="${var_tags:-security;secrets}"
var_cpu="${var_cpu:-2}"
var_ram="${var_ram:-2048}"
var_disk="${var_disk:-8}"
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

  if [[ ! -d /opt/yopass ]]; then
    msg_error "No ${APP} Installation Found!"
    exit
  fi

  if check_for_gh_release "yopass" "jhaals/yopass"; then
    NODE_VERSION="22" NODE_MODULE="yarn" setup_nodejs
    ensure_dependencies build-essential cmake clang

    msg_info "Stopping Service"
    systemctl stop yopass
    msg_ok "Stopped Service"

    CLEAN_INSTALL=1 CLEAN_INSTALL_KEEP="certificates" fetch_and_deploy_gh_release "yopass" "jhaals/yopass" "tarball"
    RUST_TOOLCHAIN="$(sed -n 's/^channel = "\(.*\)"/\1/p' /opt/yopass/rust-toolchain.toml)" setup_rust

    msg_info "Building Yopass (Patience)"
    cd /opt/yopass/server
    YOPASS_VERSION="$(cat ~/.yopass)" CARGO_BUILD_JOBS="$(get_parallel_jobs)" CARGO_PROFILE_RELEASE_LTO=false CARGO_PROFILE_RELEASE_CODEGEN_UNITS=16 \
      $STD cargo build --release --locked --bin yopass-server
    cp target/release/yopass-server /opt/yopass/yopass-server
    rm -rf target
    cd /opt/yopass/website
    $STD yarn install --frozen-lockfile --network-timeout 600000
    $STD yarn build
    msg_ok "Built Yopass"

    msg_info "Starting Service"
    systemctl start yopass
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
echo -e "${GATEWAY}${BGN}https://${IP}:1337${CL}"
