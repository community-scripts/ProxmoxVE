#!/usr/bin/env bash

# Copyright (c) 2021-2026 community-scripts ORG
# Author: MickLesk (CanbiZ)
# License: MIT | https://github.com/community-scripts/ProxmoxVE/raw/main/LICENSE
# Source: https://github.com/7ritn/VaulTLS

source /dev/stdin <<<"$FUNCTIONS_FILE_PATH"
color
verb_ip6
catch_errors
setting_up_container
network_check
update_os

msg_info "Installing Dependencies"
$STD apt install -y \
  build-essential \
  pkg-config \
  libssl-dev \
  nginx
msg_ok "Installed Dependencies"

fetch_and_deploy_gh_release "vaultls" "7ritn/VaulTLS" "tarball"
RUST_PROFILE="minimal" setup_rust
NODE_VERSION="26" setup_nodejs

msg_info "Building VaulTLS"
cd /opt/vaultls/frontend
$STD npm ci
$STD npm run build
cd /opt/vaultls/backend
$STD cargo build --release --locked
cp target/release/backend /opt/vaultls/vaultls
rm -rf /opt/vaultls/backend/target /opt/vaultls/frontend/node_modules
msg_ok "Built VaulTLS"

msg_info "Configuring VaulTLS"
mkdir -p /opt/vaultls_data
cat <<EOF >/opt/vaultls_data/.env
VAULTLS_API_SECRET=$(openssl rand -base64 32)
VAULTLS_URL=https://${LOCAL_IP}/
VAULTLS_LOG_LEVEL=info
EOF
chmod 600 /opt/vaultls_data/.env
create_self_signed_cert "vaultls"
cat <<'EOF' >/etc/nginx/sites-available/vaultls
server {
    listen 80 default_server;
    server_name _;
    return 301 https://$host$request_uri;
}

server {
    listen 443 ssl default_server;
    http2 on;
    server_name _;

    ssl_certificate /etc/ssl/vaultls/vaultls.crt;
    ssl_certificate_key /etc/ssl/vaultls/vaultls.key;

    root /opt/vaultls/frontend/dist;
    index index.html;

    location / {
        try_files $uri /index.html;
    }

    location /api/ {
        proxy_pass http://127.0.0.1:3737;
        proxy_set_header Host $host;
        proxy_set_header X-Real-IP $remote_addr;
        proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto $scheme;
    }
}

server {
    listen 2277;
    server_name _;

    location /crl/ {
        alias /opt/vaultls_data/crl/;
        types { application/pkix-crl crl; }
        try_files $uri =404;
        add_header Cache-Control "public, max-age=3600";
    }

    location / {
        return 404;
    }
}
EOF
nginx_enable_site "vaultls"
msg_ok "Configured VaulTLS"

msg_info "Creating Service"
cat <<EOF >/etc/systemd/system/vaultls.service
[Unit]
Description=VaulTLS
After=network.target

[Service]
Type=simple
WorkingDirectory=/opt/vaultls_data
EnvironmentFile=/opt/vaultls_data/.env
ExecStart=/opt/vaultls/vaultls
Restart=on-failure
RestartSec=5

[Install]
WantedBy=multi-user.target
EOF
systemctl enable -q --now vaultls
msg_ok "Created Service"

motd_ssh
customize
cleanup_lxc
