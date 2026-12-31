#!/usr/bin/env bash

# Copyright (c) 2021-2026 community-scripts ORG
# Author: MickLesk (CanbiZ)
# License: MIT | https://github.com/community-scripts/ProxmoxVE/raw/main/LICENSE
# Source: https://www.ironclaw.com/ | Github: https://github.com/nearai/ironclaw

source /dev/stdin <<<"$FUNCTIONS_FILE_PATH"
color
verb_ip6
catch_errors
setting_up_container
network_check
update_os

setup_deb_based() {
  fetch_and_deploy_gh_release "ironclaw-bin" "nearai/ironclaw" "prebuild" "latest" "/usr/local/bin" \
    "ironclaw-$(uname -m)-unknown-linux-gnu.tar.gz"
  chmod +x /usr/local/bin/ironclaw

  msg_info "Configuring IronClaw"
  GATEWAY_TOKEN=$(openssl rand -hex 32)
  mkdir -p /root/.ironclaw/reborn/workspace
  chmod 700 /root/.ironclaw /root/.ironclaw/reborn
  cat <<EOF >/root/.ironclaw/gateway.creds
Gateway-Token
Token: $GATEWAY_TOKEN
EOF
  printf '%s' "$GATEWAY_TOKEN" >/root/.ironclaw/reborn/webui-token
  touch /root/.ironclaw/reborn/service.env
  chmod 600 /root/.ironclaw/gateway.creds /root/.ironclaw/reborn/{webui-token,service.env}
  $STD /usr/local/bin/ironclaw onboard --no-service </dev/null
  msg_ok "Configured IronClaw"

  msg_info "Creating Service"
  cat <<EOF >/etc/systemd/system/ironclaw.service
[Unit]
Description=IronClaw AI Agent
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
WorkingDirectory=/root/.ironclaw/reborn/workspace
Environment=HOME=/root
EnvironmentFile=/root/.ironclaw/reborn/service.env
ExecStart=/usr/local/bin/ironclaw serve --host 0.0.0.0 --port 3000
Restart=on-failure
RestartSec=5

[Install]
WantedBy=multi-user.target
EOF
  systemctl enable -q --now ironclaw
  msg_ok "Created Service"
}

setup_alpine() {
  msg_info "Installing Dependencies"
  $STD apk add openssl
  msg_ok "Installed Dependencies"

  fetch_and_deploy_gh_release "ironclaw-bin" "nearai/ironclaw" "prebuild" "latest" "/usr/local/bin" \
    "ironclaw-$(uname -m)-unknown-linux-musl.tar.gz"
  chmod +x /usr/local/bin/ironclaw

  msg_info "Configuring IronClaw"
  GATEWAY_TOKEN=$(openssl rand -hex 32)
  mkdir -p /root/.ironclaw/reborn/workspace
  chmod 700 /root/.ironclaw /root/.ironclaw/reborn
  cat <<EOF >/root/.ironclaw/gateway.creds
Gateway-Token
Token: $GATEWAY_TOKEN
EOF
  printf '%s' "$GATEWAY_TOKEN" >/root/.ironclaw/reborn/webui-token
  touch /root/.ironclaw/reborn/service.env
  chmod 600 /root/.ironclaw/gateway.creds /root/.ironclaw/reborn/{webui-token,service.env}
  $STD /usr/local/bin/ironclaw onboard --no-service </dev/null
  msg_ok "Configured IronClaw"

  msg_info "Creating Service"
  cat <<EOF >/etc/init.d/ironclaw
#!/sbin/openrc-run

name="IronClaw"
description="IronClaw AI Agent"
supervisor="supervise-daemon"
command="/usr/local/bin/ironclaw"
command_args="serve --host 0.0.0.0 --port 3000"
output_log="/var/log/ironclaw.log"
error_log="/var/log/ironclaw.log"
directory="/root/.ironclaw/reborn/workspace"

set -a
HOME=/root
. /root/.ironclaw/reborn/service.env
set +a

depend() {
  need net
}
EOF
  chmod +x /etc/init.d/ironclaw
  $STD rc-update add ironclaw default
  $STD rc-service ironclaw start
  msg_ok "Created Service"
}

run_os_setup

motd_ssh
customize
cleanup_lxc
