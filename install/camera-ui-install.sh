#!/usr/bin/env bash

# Copyright (c) 2021-2026 community-scripts ORG
# Author: MickLesk (CanbiZ)
# License: MIT | https://github.com/community-scripts/ProxmoxVE/raw/main/LICENSE
# Source: https://cameraui.com/ | Github: https://github.com/cameraui/camera.ui

source /dev/stdin <<<"$FUNCTIONS_FILE_PATH"
color
verb_ip6
catch_errors
setting_up_container
network_check
update_os

setup_hwaccel

NODE_VERSION="24" setup_nodejs

msg_info "Installing camera.ui"
$STD npm install -g "camera.ui@${var_appversion:-latest}"
msg_ok "Installed camera.ui"

msg_info "Creating Service"
cat <<EOF >/etc/systemd/system/cameraui.service
[Unit]
Description=camera.ui
Wants=network-online.target
After=network-online.target

[Service]
Type=simple
User=root
WorkingDirectory=/root
Environment=npm_config_legacy_peer_deps=true
ExecStartPre=-/usr/bin/cameraui before-start
ExecStart=/usr/bin/cameraui run --allow-root
Restart=always
RestartSec=3
KillMode=mixed
TimeoutStopSec=30

[Install]
WantedBy=multi-user.target
EOF
systemctl enable -q --now cameraui
msg_ok "Created Service"

msg_info "Initializing camera.ui server"
timeout 900 bash -c 'until curl -fsk https://127.0.0.1:3443/api/health | grep -q "\"ok\""; do sleep 5; done'
msg_ok "Initialized camera.ui server"

motd_ssh
customize
cleanup_lxc
