#!/usr/bin/env bash
_cs_boot="${COMMUNITY_SCRIPTS_CORE_DIR:-$(dirname "${BASH_SOURCE[0]}")/../../core}/core/build.func"
source "$_cs_boot" 2>/dev/null || source <(curl -fsSL "${COMMUNITY_SCRIPTS_CORE_URL:-https://raw.githubusercontent.com/community-scripts/core/main}/core/build.func")
# Copyright (c) 2021-2026 tteck | community-scripts ORG
# Author: tteck (tteckster)
# License: MIT | https://github.com/community-scripts/ProxmoxVE/raw/main/LICENSE
# Source: https://mafl.hywax.space/ | Github: https://github.com/hywax/mafl

APP="Mafl"
var_tags="${var_tags:-dashboard}"
var_cpu="${var_cpu:-2}"
var_ram="${var_ram:-2048}"
var_disk="${var_disk:-6}"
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
  if [[ ! -d /opt/mafl ]]; then
    msg_error "No ${APP} Installation Found!"
    exit
  fi
  if check_for_gh_release "mafl" "hywax/mafl"; then
    if [[ ! -f /opt/mafl/data/config.yml ]]; then
      msg_error "Missing /opt/mafl/data/config.yml. Check /opt/mafl/data/data/ for a misplaced copy."
      exit 1
    fi

    # A clean install keeps data/ but removes other files a link might depend on.
    local app_dir path link target
    app_dir=$(realpath /opt/mafl)
    for path in /opt/mafl/data /opt/mafl/data/config.yml; do
      [[ -L "$path" ]] || continue
      link=$(readlink "$path")
      [[ "$link" == /* ]] || link="$(realpath "${path%/*}")/$link"
      for target in "$(realpath -s "$link")" "$(realpath "$path")"; do
        [[ "$target" != /opt/mafl/* ]] || target="$app_dir/${target#/opt/mafl/}"
        if [[ "$target/" == "$app_dir/"* && "$target" != "$app_dir/data/"* ]]; then
          msg_error "$path links to files the update would remove. Move the target outside /opt/mafl first."
          exit 1
        fi
      done
    done

    NODE_VERSION="22" NODE_MODULE="yarn@latest" setup_nodejs

    msg_info "Stopping Mafl service"
    systemctl stop mafl
    msg_ok "Service stopped"

    CLEAN_INSTALL=1 CLEAN_INSTALL_KEEP="data" fetch_and_deploy_gh_release "mafl" "hywax/mafl" "tarball"

    msg_info "Updating Mafl"
    cd /opt/mafl
    $STD yarn install
    $STD yarn build
    msg_ok "Mafl updated"

    msg_info "Starting Service"
    systemctl start mafl
    msg_ok "Service started"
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
