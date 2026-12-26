#!/usr/bin/env bash

# Copyright (c) 2021-2026 tteck | community-scripts ORG
# Author: tteck (tteckster) | MickLesk (CanbiZ)
# License: MIT | https://github.com/community-scripts/ProxmoxVE/raw/main/LICENSE
# Source: https://redis.io/

source /dev/stdin <<<"$FUNCTIONS_FILE_PATH"
color
verb_ip6
catch_errors
setting_up_container
network_check
update_os

setup_deb_based() {
  msg_info "Installing Dependencies"
  $STD apt install -y apt-transport-https
  msg_ok "Installed Dependencies"

  msg_info "Setting up Redis Repository"
  setup_deb822_repo \
    "redis" \
    "https://packages.redis.io/keys/deb" \
    "https://packages.redis.io/deb" \
    "trixie"
  msg_ok "Setup Redis Repository"

  msg_info "Setting up Redis"
  $STD apt install -y redis
  sed -i 's/^bind .*/bind 0.0.0.0/' /etc/redis/redis.conf
  systemctl enable -q --now redis-server
  msg_ok "Setup Redis"
}

setup_alpine() {
  msg_info "Installing Redis"
  $STD apk add redis
  $STD sed -i 's/^bind .*/bind 0.0.0.0/' /etc/redis.conf
  $STD rc-update add redis default
  $STD rc-service redis start
  msg_ok "Installed Redis"
}

run_os_setup

motd_ssh
customize
cleanup_lxc
