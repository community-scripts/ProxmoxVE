#!/usr/bin/env bash
_cs_boot="${COMMUNITY_SCRIPTS_CORE_DIR:-$(dirname "${BASH_SOURCE[0]}")/../../core}/core/build.func"
source "$_cs_boot" 2>/dev/null || source <(curl -fsSL "${COMMUNITY_SCRIPTS_CORE_URL:-https://raw.githubusercontent.com/community-scripts/core/main}/core/build.func")
# Copyright (c) 2021-2026 community-scripts ORG
# Author: MickLesk (CanbiZ)
# License: MIT | https://github.com/community-scripts/ProxmoxVE/raw/main/LICENSE
# Source: https://aurral.org/ | Github: https://github.com/lklynet/aurral

APP="Aurral"
var_tags="${var_tags:-music;lidarr;discovery}"
var_cpu="${var_cpu:-2}"
var_ram="${var_ram:-4096}"
var_disk="${var_disk:-10}"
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

  if [[ ! -d /opt/aurral ]]; then
    msg_error "No ${APP} Installation Found!"
    exit
  fi

  if check_for_gh_release "aurral" "lklynet/aurral"; then
    local env_file=/opt/aurral/aurral.env
    if [[ -L "$env_file" || (-e "$env_file" && ! -f "$env_file") ]] || mountpoint -q "$env_file"; then
      msg_error "Cannot safely update a linked, mounted or non-regular Aurral environment file: $env_file"
      exit 1
    fi

    msg_info "Stopping Service"
    systemctl stop aurral
    msg_ok "Stopped Service"

    create_backup "$env_file"
    CLEAN_INSTALL=1 fetch_and_deploy_gh_release "aurral" "lklynet/aurral" "tarball"
    restore_backup
    NODE_VERSION="26" NODE_MODULE="pnpm" setup_nodejs
    ensure_dependencies git

    msg_info "Updating Aurral"
    cd /opt/aurral || exit 1
    if ! VITE_APP_VERSION=$(cat ~/.aurral) || [[ -z "$VITE_APP_VERSION" || "$VITE_APP_VERSION" == *[[:cntrl:]]* ]]; then
      msg_error "Cannot determine the deployed Aurral version"
      exit 1
    fi
    export VITE_APP_VERSION
    export VITE_GITHUB_REPO="lklynet/aurral"
    export VITE_RELEASE_CHANNEL="stable"
    $STD pnpm install --frozen-lockfile --config.engine-strict=false --filter aurral-frontend --filter aurral-backend
    $STD pnpm --config.engine-strict=false --filter aurral-frontend run build
    mkdir -p /opt/aurral_data
    if [[ -L "$env_file" || (-e "$env_file" && ! -f "$env_file") ]]; then
      msg_error "Expected a regular Aurral environment file at $env_file"
      exit 1
    fi
    if [[ -s "$env_file" ]]; then
      local env_tmp
      env_tmp=$(mktemp "${env_file}.XXXXXX") || exit 1
      if ! awk '
        /^[[:blank:]]*APP_VERSION[[:blank:]]*=/ {
          if (!seen++) print "APP_VERSION=" ENVIRON["VITE_APP_VERSION"]
          next
        }
        { print }
        END { if (!seen) print "APP_VERSION=" ENVIRON["VITE_APP_VERSION"] }
      ' "$env_file" >"$env_tmp" ||
        ! chown --reference="$env_file" "$env_tmp" ||
        ! chmod --reference="$env_file" "$env_tmp" ||
        ! mv -fT "$env_tmp" "$env_file"; then
        rm -f "$env_tmp"
        msg_error "Failed to update Aurral APP_VERSION in $env_file"
        exit 1
      fi
    else
      cat <<EOF >"$env_file"
NODE_ENV=production
PORT=3001
AURRAL_DATA_DIR=/opt/aurral_data
APP_VERSION=${VITE_APP_VERSION}
EOF
    fi
    sed -i 's#backend/server.js#backend/server.ts#' /etc/systemd/system/aurral.service
    systemctl daemon-reload
    msg_ok "Updated Aurral"

    msg_info "Starting Service"
    systemctl start aurral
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
echo -e "${GATEWAY}${BGN}http://${IP}:3001${CL}"
