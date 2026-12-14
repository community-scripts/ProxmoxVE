#!/usr/bin/env bash

# Copyright (c) 2021-2026 community-scripts ORG
# Author: MrYadro
# License: MIT | https://github.com/community-scripts/ProxmoxVE/raw/main/LICENSE
# Source: https://recyclarr.dev/wiki/ | Github: https://github.com/recyclarr/recyclarr

source /dev/stdin <<<"$FUNCTIONS_FILE_PATH"
color
verb_ip6
catch_errors
setting_up_container
network_check
update_os

msg_info "Installing Dependencies"
$STD apt install -y git libicu-dev openssl
msg_ok "Installed Dependencies"

fetch_and_deploy_gh_release "recyclarr" "recyclarr/recyclarr" "prebuild" "latest" "/usr/local/bin" "recyclarr-linux-$(arch_resolve "x64" "arm64").tar.xz"

msg_info "Configuring Recyclarr"
RECYCLARR_DIR="/root/.config/recyclarr"
mkdir -p "$RECYCLARR_DIR"/{configs,includes}
$STD recyclarr config create
API_KEY=$(openssl rand -hex 32)
ADMIN_PASS=$(openssl rand -hex 12)
cat <<EOF >"$RECYCLARR_DIR/server.env"
RECYCLARR_CONFIG_DIR=$RECYCLARR_DIR
RECYCLARR_API_KEY=$API_KEY
RECYCLARR_AUTH_USERNAME=admin
RECYCLARR_AUTH_PASSWORD=$ADMIN_PASS
EOF
chmod 600 "$RECYCLARR_DIR/server.env"
cat <<EOF >"$RECYCLARR_DIR/settings.yml"
server:
  bind_address: 0.0.0.0
  port: 7982
  schedule:
    enabled: true
    cron: "@daily"
EOF
cat <<EOF >"$RECYCLARR_DIR/cli.yml"
server:
  base_url: http://localhost:7982
  api_key: $API_KEY
EOF
chmod 600 "$RECYCLARR_DIR/cli.yml"
{
  echo "Recyclarr Web UI"
  echo "Username: admin"
  echo "Password: $ADMIN_PASS"
  echo "API Key: $API_KEY"
} >~/recyclarr.creds
msg_ok "Configured Recyclarr"

msg_info "Creating Service"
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
systemctl enable -q --now recyclarr
msg_ok "Created Service"

motd_ssh
customize
cleanup_lxc
