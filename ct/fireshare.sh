#!/usr/bin/env bash
_cs_boot="${COMMUNITY_SCRIPTS_CORE_DIR:-$(dirname "${BASH_SOURCE[0]}")/../../core}/core/build.func"
source "$_cs_boot" 2>/dev/null || source <(curl -fsSL "${COMMUNITY_SCRIPTS_CORE_URL:-https://raw.githubusercontent.com/community-scripts/core/main}/core/build.func")
# Copyright (c) 2021-2026 community-scripts ORG
# Author: Slaviša Arežina (tremor021)
# License: MIT | https://github.com/community-scripts/ProxmoxVE/raw/main/LICENSE
# Source: https://fireshare.net/ | Github: https://github.com/ShaneIsrael/fireshare

APP="Fireshare"
var_tags="${var_tags:-sharing;video}"
var_cpu="${var_cpu:-2}"
var_ram="${var_ram:-2048}"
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
  if [[ ! -d /opt/fireshare ]]; then
    msg_error "No ${APP} Installation Found!"
    exit
  fi

  if check_for_gh_release "fireshare" "ShaneIsrael/fireshare"; then
    NODE_VERSION=24 setup_nodejs

    msg_info "Stopping Service"
    systemctl stop fireshare
    msg_ok "Stopped Service"

    create_backup /opt/fireshare/fireshare.env
    CLEAN_INSTALL=1 fetch_and_deploy_gh_release "fireshare" "ShaneIsrael/fireshare" "tarball"
    PYTHON_VERSION="3.14" UV_PROJECT_DIR="/opt/fireshare" setup_uv
    restore_backup
    rm -f /usr/local/bin/fireshare

    if ! grep -q "__FIRESHARE_PORT__" /etc/nginx/nginx.conf; then
      cp /opt/fireshare/app/nginx/prod.conf /etc/nginx/nginx.conf
      sed -i 's|root /processed/|root /opt/fireshare-processed/|g' /etc/nginx/nginx.conf
      sed -i 's|alias /data/|alias /opt/fireshare-data/|g' /etc/nginx/nginx.conf
      sed -i 's/^user[[:space:]]\+[^;]*;/user  root;/' /etc/nginx/nginx.conf
      sed -i 's|root[[:space:]]\+/app/build;|root /opt/fireshare/app/client/build;|' /etc/nginx/nginx.conf
      sed -i 's/__FIRESHARE_PORT__/80/g' /etc/nginx/nginx.conf
      sed -i 's/__NGINX_WORKER_PROCESSES__/2/g' /etc/nginx/nginx.conf
      sed -i 's|__S3_CA_BUNDLE__|/etc/ssl/certs/ca-certificates.crt|g' /etc/nginx/nginx.conf
      mkdir -p /var/cache/nginx
      cp /opt/fireshare/app/nginx/error.html /etc/nginx/
      cp /opt/fireshare/app/nginx/api_unavailable.html /etc/nginx/
    fi
    msg_info "Configuring Fireshare"

    cd /opt/fireshare
    $STD uv venv --python 3.14 --clear
    $STD .venv/bin/python -m ensurepip --upgrade
    $STD .venv/bin/python -m pip install --upgrade --break-system-packages pip
    $STD .venv/bin/python -m pip install --no-cache-dir --break-system-packages --ignore-installed app/server
    cp .venv/bin/fireshare /usr/local/bin/fireshare
    export LD_LIBRARY_PATH="${LD_LIBRARY_PATH:-}"
    set -a
    source /opt/fireshare/fireshare.env
    set +a
    $STD uv run flask db upgrade
    cd /opt/fireshare/app/client
    $STD npm install
    $STD npm run build
    msg_ok "Configured Fireshare"

    msg_info "Starting Service"
    systemctl start fireshare
    systemctl restart nginx
    msg_ok "Started Service"
    msg_ok "Updated successfully!"
  fi
  cleanup_lxc

  exit
}

start
build_container
description

msg_ok "Completed successfully!\n"
echo -e "${CREATING}${GN}${APP} setup has been successfully initialized!${CL}"
echo -e "${INFO}${YW}Access it using the following URL:${CL}"
echo -e "${GATEWAY}${BGN}http://${IP}${CL}"
