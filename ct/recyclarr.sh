#!/usr/bin/env bash
_cs_boot="${COMMUNITY_SCRIPTS_CORE_DIR:-$(dirname "${BASH_SOURCE[0]}")/../../core}/core/build.func"
source "$_cs_boot" 2>/dev/null || source <(curl -fsSL "${COMMUNITY_SCRIPTS_CORE_URL:-https://raw.githubusercontent.com/community-scripts/core/main}/core/build.func")
# Copyright (c) 2021-2026 community-scripts ORG
# Author: MrYadro
# License: MIT | https://github.com/community-scripts/ProxmoxVE/raw/main/LICENSE
# Source: https://recyclarr.dev/wiki/ | Github: https://github.com/recyclarr/recyclarr

APP="Recyclarr"
var_tags="${var_tags:-arr}"
var_cpu="${var_cpu:-1}"
var_ram="${var_ram:-512}"
var_disk="${var_disk:-2}"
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
  RECYCLARR_DIR="/root/.config/recyclarr"
  if [[ ! -f "$RECYCLARR_DIR/recyclarr.yml" ]] && [[ ! -d "$RECYCLARR_DIR/configs" ]]; then
    msg_error "No ${APP} Installation Found!"
    exit
  fi
  if check_for_gh_release "recyclarr" "recyclarr/recyclarr"; then
    if [[ -f /etc/systemd/system/recyclarr.service ]]; then
      msg_info "Stopping Service"
      systemctl stop recyclarr
      msg_ok "Stopped Service"
    fi

    fetch_and_deploy_gh_release "recyclarr" "recyclarr/recyclarr" "prebuild" "latest" "/usr/local/bin" "recyclarr-linux-$(arch_resolve "x64" "arm64").tar.xz"

    # Migrate includes from configs/ to includes/ (recyclarr v8)
    mkdir -p "$RECYCLARR_DIR/includes"
    if [[ -d "$RECYCLARR_DIR/configs" ]]; then
      for item in "$RECYCLARR_DIR/configs"/*/; do
        [[ -d "$item" ]] || continue
        dir_name=$(basename "$item")
        # Only move subdirs that look like include dirs (not the configs themselves)
        if [[ "$dir_name" != "configs" ]] && [[ ! -d "$RECYCLARR_DIR/includes/$dir_name" ]]; then
          mv "$item" "$RECYCLARR_DIR/includes/"
        fi
      done
    fi

    if [[ -f /etc/systemd/system/recyclarr.service ]]; then
      msg_info "Starting Service"
      systemctl start recyclarr
      msg_ok "Started Service"
    fi
    msg_ok "Updated successfully!"
  fi

  # Migrate the v8 cron setup to the v9 server with web UI
  if [[ ! -f /etc/systemd/system/recyclarr.service ]]; then
    msg_info "Migrating to Recyclarr Server (Web UI)"
    ensure_dependencies git openssl
    mkdir -p "$RECYCLARR_DIR"/{configs,includes}
    rm -f /etc/cron.d/recyclarr

    if [[ -f "$RECYCLARR_DIR/server.env" ]]; then
      API_KEY=$(sed -n 's/^RECYCLARR_API_KEY=//p' "$RECYCLARR_DIR/server.env")
    else
      API_KEY=$(openssl rand -hex 32)
      ADMIN_PASS=$(openssl rand -hex 12)
      cat <<EOF >"$RECYCLARR_DIR/server.env"
RECYCLARR_CONFIG_DIR=$RECYCLARR_DIR
RECYCLARR_API_KEY=$API_KEY
RECYCLARR_AUTH_USERNAME=admin
RECYCLARR_AUTH_PASSWORD=$ADMIN_PASS
EOF
      chmod 600 "$RECYCLARR_DIR/server.env"
      {
        echo "Recyclarr Web UI"
        echo "Username: admin"
        echo "Password: $ADMIN_PASS"
        echo "API Key: $API_KEY"
      } >~/recyclarr.creds
    fi

    if [[ -f "$RECYCLARR_DIR/settings.yml" ]] && grep -q '^server:' "$RECYCLARR_DIR/settings.yml"; then
      msg_warn "settings.yml already has a 'server:' section; make sure it sets bind_address: 0.0.0.0 and enables the schedule"
    else
      [[ -s "$RECYCLARR_DIR/settings.yml" ]] && echo "" >>"$RECYCLARR_DIR/settings.yml"
      cat <<EOF >>"$RECYCLARR_DIR/settings.yml"
server:
  bind_address: 0.0.0.0
  port: 7982
  schedule:
    enabled: true
    cron: "@daily"
EOF
    fi

    if [[ ! -f "$RECYCLARR_DIR/cli.yml" ]]; then
      cat <<EOF >"$RECYCLARR_DIR/cli.yml"
server:
  base_url: http://localhost:7982
  api_key: $API_KEY
EOF
      chmod 600 "$RECYCLARR_DIR/cli.yml"
    fi

    cat <<EOF >/etc/systemd/system/recyclarr.service
[Unit]
Description=Recyclarr Server
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
WorkingDirectory=$RECYCLARR_DIR
EnvironmentFile=$RECYCLARR_DIR/server.env
ExecStart=/usr/local/bin/recyclarr serve
Restart=on-failure
RestartSec=10

[Install]
WantedBy=multi-user.target
EOF
    systemctl daemon-reload
    systemctl enable -q --now recyclarr
    msg_ok "Migrated to Recyclarr Server"
    msg_ok "Web UI: http://$(hostname -I | awk '{print $1}'):7982 (credentials in ~/recyclarr.creds)"
  fi
  exit
}

start
build_container
description

msg_ok "Completed successfully!\n"
echo -e "${CREATING}${GN}${APP} setup has been successfully initialized!${CL}"
echo -e "${INFO}${YW}Access it using the following URL:${CL}"
echo -e "${GATEWAY}${BGN}http://${IP}:7982${CL}"
