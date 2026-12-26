#!/usr/bin/env bash

# Copyright (c) 2021-2026 community-scripts ORG
# Author: MickLesk (CanbiZ)
# License: MIT | https://github.com/community-scripts/ProxmoxVE/raw/main/LICENSE
# Source: https://edgeever.org/ | Github: https://github.com/tianma-if/edgeever

source /dev/stdin <<<"$FUNCTIONS_FILE_PATH"
color
verb_ip6
catch_errors
setting_up_container
network_check
update_os

fetch_and_deploy_gh_release "edgeever" "tianma-if/edgeever" "tarball"
NODE_VERSION="24" NODE_MODULE="$(jq -r '.packageManager' /opt/edgeever/package.json)" setup_nodejs

msg_info "Building EdgeEver"
cd /opt/edgeever
$STD bun install --frozen-lockfile \
  --filter edgeever \
  --filter @edgeever/api \
  --filter @edgeever/connectors \
  --filter @edgeever/public-network \
  --filter @edgeever/web
$STD bun run build:web
$STD bun scripts/precompress-self-hosted-assets.mjs
$STD bun run build:self-hosted
cp dist/self-hosted/self-hosted-server.js scripts/self-hosted-server.js
rm -rf node_modules apps/*/node_modules packages/*/node_modules dist ~/.bun/install/cache
msg_ok "Built EdgeEver"

msg_info "Configuring EdgeEver"
mkdir -p /opt/edgeever_data
cat <<EOF >/opt/edgeever_data/.env
NODE_ENV=production
PORT=8787
EDGE_EVER_DATA_DIR=/opt/edgeever_data
EDGE_EVER_AUTH_USERNAME=admin
EDGE_EVER_AUTH_PASSWORD=$(random_password)
EOF
chmod 600 /opt/edgeever_data/.env
msg_ok "Configured EdgeEver"

msg_info "Creating Service"
cat <<EOF >/etc/systemd/system/edgeever.service
[Unit]
Description=EdgeEver
After=network.target

[Service]
Type=simple
WorkingDirectory=/opt/edgeever
EnvironmentFile=/opt/edgeever_data/.env
ExecStart=/usr/bin/bun scripts/self-hosted-server.js
Restart=on-failure
RestartSec=5
TimeoutStopSec=30

[Install]
WantedBy=multi-user.target
EOF
systemctl enable -q --now edgeever
msg_ok "Created Service"

motd_ssh
customize
cleanup_lxc
