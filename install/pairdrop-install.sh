#!/usr/bin/env bash

# Copyright (c) 2021-2026 tteck | community-scripts ORG
# Author: tteck (tteckster)
# License: MIT | https://github.com/community-scripts/ProxmoxVE/raw/main/LICENSE
# Source: https://pairdrop.net/ | Github: https://github.com/schlagmichdoch/PairDrop

source /dev/stdin <<<"$FUNCTIONS_FILE_PATH"
color
verb_ip6
catch_errors
setting_up_container
network_check
update_os

NODE_VERSION="22" setup_nodejs
fetch_and_deploy_gh_release "pairdrop" "schlagmichdoch/PairDrop" "tarball"

msg_info "Configuring PairDrop"
cd /opt/pairdrop
sed -i 's|^import parser from "ua-parser-js"|import { UAParser as parser } from "ua-parser-js"|' /opt/pairdrop/server/peer.js
$STD npm install
msg_ok "Installed PairDrop"

msg_info "Creating Service"
cat <<EOF >/etc/systemd/system/pairdrop.service
[Unit]
Description=PairDrop Service
After=network.target

[Service]
ExecStart=npm start
WorkingDirectory=/opt/pairdrop
Restart=always

[Install]
WantedBy=multi-user.target
EOF
systemctl enable -q --now pairdrop
msg_ok "Created Service"

motd_ssh
customize
cleanup_lxc
