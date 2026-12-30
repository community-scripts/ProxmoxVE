#!/usr/bin/env bash

# Copyright (c) 2021-2026 tteck | community-scripts ORG
# Author: tteck (tteckster)
# License: MIT | https://github.com/community-scripts/ProxmoxVE/raw/main/LICENSE
# Source: https://github.com/dani-garcia/vaultwarden

source /dev/stdin <<<"$FUNCTIONS_FILE_PATH"
color
verb_ip6
catch_errors
setting_up_container
network_check
update_os

setup_deb_based() {
  msg_info "Installing Dependencies"
  $STD apt install -y \
    build-essential \
    pkgconf \
    libssl-dev \
    libmariadb-dev-compat \
    libpq-dev \
    argon2 \
    ssl-cert
  msg_ok "Installed Dependencies"

  setup_rust
  fetch_and_deploy_gh_release "vaultwarden" "dani-garcia/vaultwarden" "tarball" "latest" "/var/tmp/vaultwarden-src"

  msg_info "Building Vaultwarden (Patience)"
  cd /var/tmp/vaultwarden-src
  VW_VERSION=$(get_latest_github_release "dani-garcia/vaultwarden")
  export VW_VERSION
  CARGO_BUILD_JOBS="$(get_parallel_jobs)" CARGO_PROFILE_RELEASE_LTO=false CARGO_PROFILE_RELEASE_CODEGEN_UNITS=16 $STD cargo build --features "sqlite,mysql,postgresql" --release
  msg_ok "Built Vaultwarden"

  msg_info "Setting up Vaultwarden"
  $STD addgroup --system vaultwarden
  $STD adduser --system --home /opt/vaultwarden --shell /usr/sbin/nologin --no-create-home --gecos 'vaultwarden' --ingroup vaultwarden --disabled-login --disabled-password vaultwarden
  mkdir -p /opt/vaultwarden/{bin,data,web-vault}
  cp target/release/vaultwarden /opt/vaultwarden/bin/
  cd ~ && rm -rf /var/tmp/vaultwarden-src
  msg_ok "Set up Vaultwarden"

  fetch_and_deploy_gh_release "vaultwarden_webvault" "dani-garcia/bw_web_builds" "prebuild" "latest" "/opt/vaultwarden/web-vault" "bw_web_*.tar.gz"

  msg_info "Configuring Vaultwarden"
  cat <<EOF >/opt/vaultwarden/.env
ADMIN_TOKEN=''
ROCKET_ADDRESS=0.0.0.0
ROCKET_TLS='{certs="/opt/vaultwarden/ssl-cert-snakeoil.pem",key="/opt/vaultwarden/ssl-cert-snakeoil.key"}'
DATA_FOLDER=/opt/vaultwarden/data
DATABASE_MAX_CONNS=10
WEB_VAULT_FOLDER=/opt/vaultwarden/web-vault
WEB_VAULT_ENABLED=true
EOF
  mv /etc/ssl/certs/ssl-cert-snakeoil.pem /opt/vaultwarden/
  mv /etc/ssl/private/ssl-cert-snakeoil.key /opt/vaultwarden/

  chown -R vaultwarden:vaultwarden /opt/vaultwarden/
  chown root:root /opt/vaultwarden/bin/vaultwarden
  chmod +x /opt/vaultwarden/bin/vaultwarden
  chown -R root:root /opt/vaultwarden/web-vault/
  chmod +r /opt/vaultwarden/.env
  msg_ok "Configured Vaultwarden"

  msg_info "Creating Service"
  cat <<EOF >/etc/systemd/system/vaultwarden.service
[Unit]
Description=Bitwarden Server (Powered by Vaultwarden)
Documentation=https://github.com/dani-garcia/vaultwarden
After=network.target

[Service]
User=vaultwarden
Group=vaultwarden
EnvironmentFile=-/opt/vaultwarden/.env
ExecStart=/opt/vaultwarden/bin/vaultwarden
LimitNOFILE=65535
LimitNPROC=4096
PrivateTmp=true
PrivateDevices=true
ProtectHome=true
ProtectSystem=strict
DevicePolicy=closed
ProtectControlGroups=yes
ProtectKernelModules=yes
ProtectKernelTunables=yes
RestrictNamespaces=yes
RestrictRealtime=yes
MemoryDenyWriteExecute=yes
LockPersonality=yes
WorkingDirectory=/opt/vaultwarden
ReadWriteDirectories=/opt/vaultwarden/data
AmbientCapabilities=CAP_NET_BIND_SERVICE

[Install]
WantedBy=multi-user.target
EOF
  systemctl enable -q --now vaultwarden
  msg_ok "Created Service"
}

setup_alpine() {
  msg_info "Installing Dependencies"
  $STD apk add --no-cache \
    openssl \
    argon2
  msg_ok "Installed Dependencies"

  msg_info "Installing Alpine-Vaultwarden"
  $STD apk add --no-cache vaultwarden
  sed -i 's|export WEB_VAULT_ENABLED=.*|export WEB_VAULT_ENABLED=true|' /etc/conf.d/vaultwarden
  echo -e "export ADMIN_TOKEN=''" >>/etc/conf.d/vaultwarden
  echo -e "export ROCKET_ADDRESS=0.0.0.0" >>/etc/conf.d/vaultwarden
  echo -e "export ROCKET_TLS='{certs=\"/etc/ssl/certs/vaultwarden-selfsigned.crt\",key=\"/etc/ssl/private/vaultwarden-selfsigned.key\"}'" >>/etc/conf.d/vaultwarden
  $STD openssl req -x509 -nodes -days 365 -newkey rsa:4096 -keyout /etc/ssl/private/vaultwarden-selfsigned.key -out /etc/ssl/certs/vaultwarden-selfsigned.crt -subj "/CN=localhost" -addext "subjectAltName=DNS:localhost"
  chown vaultwarden:vaultwarden /etc/ssl/certs/vaultwarden-selfsigned.crt
  chown vaultwarden:vaultwarden /etc/ssl/private/vaultwarden-selfsigned.key
  # The openssl package ships /etc/ssl/private as root:root 0750, so the
  # service user cannot traverse to its key file (fixes #19410).
  chgrp vaultwarden /etc/ssl/private
  chmod 0710 /etc/ssl/private
  msg_ok "Installed Alpine-Vaultwarden"

  msg_info "Installing Web-Vault"
  $STD apk add --no-cache vaultwarden-web-vault
  msg_ok "Installed Web-Vault"

  msg_info "Starting Alpine-Vaultwarden"
  $STD rc-service vaultwarden start
  $STD rc-update add vaultwarden default
  msg_ok "Started Alpine-Vaultwarden"
}

run_os_setup

motd_ssh
customize
cleanup_lxc
