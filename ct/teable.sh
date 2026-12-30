#!/usr/bin/env bash
_cs_boot="${COMMUNITY_SCRIPTS_CORE_DIR:-$(dirname "${BASH_SOURCE[0]}")/../../core}/core/build.func"
source "$_cs_boot" 2>/dev/null || source <(curl -fsSL "${COMMUNITY_SCRIPTS_CORE_URL:-https://raw.githubusercontent.com/community-scripts/core/main}/core/build.func")
# Copyright (c) 2021-2026 community-scripts ORG
# Author: MickLesk (CanbiZ)
# License: MIT | https://github.com/community-scripts/ProxmoxVE/raw/main/LICENSE
# Source: https://teable.ai/ | Github: https://github.com/teableio/teable

APP="Teable"
var_tags="${var_tags:-database;no-code;spreadsheet}"
var_cpu="${var_cpu:-4}"
var_ram="${var_ram:-10240}"
var_disk="${var_disk:-25}"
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

  if [[ ! -d /opt/teable ]]; then
    msg_error "No ${APP} Installation Found!"
    exit
  fi

  ensure_dependencies redis-server
  systemctl enable -q --now redis-server
  if ! grep -q "BACKEND_CACHE_REDIS_URI" /opt/teable/.env; then
    sed -i '/^BACKEND_CACHE_SQLITE_URI=/d' /opt/teable/.env
    sed -i 's|^BACKEND_CACHE_PROVIDER=.*|BACKEND_CACHE_PROVIDER=redis\nBACKEND_CACHE_REDIS_URI=redis://127.0.0.1:6379/0|' /opt/teable/.env
    sed -i 's|^After=network.target postgresql.service$|After=network.target postgresql.service redis-server.service|' /etc/systemd/system/teable.service
    systemctl daemon-reload
    systemctl restart teable
  fi

  if check_for_gh_release "teable" "teableio/teable"; then
    NODE_VERSION="24" NODE_MODULE="pnpm" setup_nodejs

    msg_info "Stopping Service"
    systemctl stop teable
    msg_ok "Stopped Service"

    create_backup /opt/teable/.env

    CLEAN_INSTALL=1 CLEAN_INSTALL_KEEP=".assets" fetch_and_deploy_gh_release "teable" "teableio/teable" "tarball"

    restore_backup

    msg_info "Rebuilding Teable"
    cd /opt/teable
    TEABLE_VERSION=$(cat ~/.teable)
    echo "NEXT_PUBLIC_BUILD_VERSION=\"${TEABLE_VERSION}\"" >>apps/nextjs-app/.env
    export HUSKY=0
    export NODE_OPTIONS="--max-old-space-size=8192"
    $STD pnpm install --frozen-lockfile
    $STD pnpm -F @teable/db-main-prisma prisma-generate --schema ./prisma/postgres/schema.prisma
    NODE_ENV=production NEXT_BUILD_ENV_TYPECHECK=false \
      $STD pnpm -r --filter '!playground' run build
    msg_ok "Rebuilt Teable"

    msg_info "Running Database Migrations"
    PRISMA_DATABASE_URL=$(sed -n 's/^PRISMA_DATABASE_URL=//p' /opt/teable/.env)
    export PRISMA_DATABASE_URL
    $STD pnpm -F @teable/db-main-prisma prisma-migrate deploy --schema ./prisma/postgres/schema.prisma
    $STD pnpm -F @teable/db-data-prisma prisma-migrate deploy --schema ./prisma/schema.prisma
    msg_ok "Ran Database Migrations"

    msg_info "Starting Service"
    systemctl start teable
    msg_ok "Started Service"
    msg_ok "Updated successfully!"
  else
    msg_ok "No update available."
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
