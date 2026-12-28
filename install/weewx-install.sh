#!/usr/bin/env bash

# Copyright (c) 2021-2026 community-scripts ORG
# Author: MickLesk (CanbiZ)
# License: MIT | https://github.com/community-scripts/ProxmoxVE/raw/main/LICENSE
# Source: https://github.com/weewx/weewx

source /dev/stdin <<<"$FUNCTIONS_FILE_PATH"
color
verb_ip6
catch_errors
setting_up_container
network_check
update_os

msg_info "Installing Dependencies"
$STD apt install -y nginx
msg_ok "Installed Dependencies"

setup_deb822_repo \
  "weewx" \
  "https://weewx.com/keys.html" \
  "https://weewx.com/apt/python3" \
  "buster" \
  "main"

msg_info "Installing WeeWX"
debconf-set-selections <<EOF
weewx weewx/station_type select Simulator
weewx weewx/location string WeeWX Station
weewx weewx/units select metric
weewx weewx/register boolean false
EOF
$STD apt install -y weewx
msg_ok "Installed WeeWX"

msg_info "Configuring Nginx"
cat <<EOF >/etc/nginx/sites-available/weewx
server {
    listen 80;
    listen [::]:80;
    server_name _;

    root /var/www/html/weewx;
    index index.html;
    server_tokens off;

    location / {
        try_files \$uri \$uri/ =404;
    }
}
EOF
nginx_enable_site "weewx"
msg_ok "Configured Nginx"

motd_ssh
customize
cleanup_lxc
