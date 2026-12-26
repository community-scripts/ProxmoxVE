#!/usr/bin/env bash
_cs_boot="${COMMUNITY_SCRIPTS_CORE_DIR:-$(dirname "${BASH_SOURCE[0]}")/../../core}/core/build.func"
source "$_cs_boot" 2>/dev/null || source <(curl -fsSL "${COMMUNITY_SCRIPTS_CORE_URL:-https://raw.githubusercontent.com/community-scripts/core/main}/core/build.func")
# Copyright (c) 2021-2026 community-scripts ORG
# Author: MickLesk (CanbiZ)
# License: MIT | https://github.com/community-scripts/ProxmoxVE/raw/main/LICENSE
# Source: https://www.journiv.com/ | Github: https://github.com/journiv/journiv-app

APP="Journiv"
var_tags="${var_tags:-journal;notes}"
var_cpu="${var_cpu:-2}"
var_ram="${var_ram:-2048}"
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

  if [[ ! -d /opt/journiv ]]; then
    msg_error "No ${APP} Installation Found!"
    exit
  fi

  if check_for_gh_release "journiv" "journiv/journiv-app"; then
    msg_info "Stopping Services"
    systemctl stop journiv journiv-worker journiv-beat
    msg_ok "Stopped Services"

    CLEAN_INSTALL=1 fetch_and_deploy_gh_release "journiv" "journiv/journiv-app" "tarball"

    msg_info "Installing Journiv Plus Module"
    ARCH=$(uname -m)
    PLUS_SO="plus_features.cpython-312-${ARCH}-linux-gnu.so"
    VERSION=$(grep -m1 '^version = ' /opt/journiv/pyproject.toml | cut -d'"' -f2 || true)
    PLUS_INSTALLED=false
    if [[ -n "$VERSION" ]]; then
      RELEASE_URL="https://github.com/journiv/journiv-app/releases/download/v${VERSION}"
      if curl -fsSL "${RELEASE_URL}/${PLUS_SO}" -o "/opt/journiv/app/plus/${PLUS_SO}" &&
        curl -fsSL "${RELEASE_URL}/plus_features.sha256" -o /tmp/plus_features.sha256; then
        if (cd /opt/journiv/app/plus && grep " ${PLUS_SO}$" /tmp/plus_features.sha256 | sha256sum -c - >/dev/null 2>&1); then
          PLUS_INSTALLED=true
        else
          rm -f "/opt/journiv/app/plus/${PLUS_SO}"
        fi
        rm -f /tmp/plus_features.sha256
      else
        rm -f "/opt/journiv/app/plus/${PLUS_SO}" /tmp/plus_features.sha256
      fi
    fi
    if [[ "$PLUS_INSTALLED" == true ]]; then
      msg_ok "Installed Journiv Plus Module"
    else
      msg_warn "Journiv Plus Module not available for v${VERSION:-unknown} (${ARCH}); continuing without Plus features"
    fi

    PYTHON_VERSION="3.12" UV_PROJECT_DIR="/opt/journiv" setup_uv

    msg_info "Updating Python Environment"
    cd /opt/journiv
    $STD uv sync --locked --no-editable --no-install-project
    msg_ok "Updated Python Environment"

    NODE_VERSION="24" setup_nodejs
    msg_info "Building Frontend"
    cd /opt/journiv/frontend
    $STD npm ci
    $STD npm run build
    cd /opt/journiv
    msg_ok "Built Frontend"

    grep -q '^ALLOW_INSECURE_COOKIE_AUTH_OVER_HTTP=' /opt/journiv.env ||
      echo 'ALLOW_INSECURE_COOKIE_AUTH_OVER_HTTP=true' >>/opt/journiv.env

    msg_info "Running Database Migrations"
    set -a
    source /opt/journiv.env
    set +a
    $STD /opt/journiv/.venv/bin/python -c "from alembic.config import main; main(['upgrade', 'head'])"
    msg_ok "Ran Database Migrations"

    msg_info "Starting Services"
    systemctl start journiv journiv-worker journiv-beat
    msg_ok "Started Services"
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
echo -e "${GATEWAY}${BGN}http://${IP}:8000${CL}"
