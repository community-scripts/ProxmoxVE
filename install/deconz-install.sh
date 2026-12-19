#!/usr/bin/env bash

# Copyright (c) 2021-2026 tteck | community-scripts ORG
# Author: tteck (tteckster)
# License: MIT | https://github.com/community-scripts/ProxmoxVE/raw/main/LICENSE
# Source: https://www.phoscon.de/en/conbee2/software#deconz

source /dev/stdin <<<"$FUNCTIONS_FILE_PATH"
color
verb_ip6
catch_errors
setting_up_container
network_check
update_os

msg_info "Setting Phoscon Repository"
setup_deb822_repo \
  "deconz" \
  "https://phoscon.de/apt/deconz.pub.key" \
  "https://phoscon.de/apt/deconz" \
  "generic"
msg_ok "Setup Phoscon Repository"

msg_info "Installing deConz"
mirror="$(arch_resolve "https://security.ubuntu.com/ubuntu" "https://ports.ubuntu.com/ubuntu-ports")"
libssl="$(curl -fsSL --proto '=https' "${mirror}/dists/focal-security/main/binary-$(arch_resolve)/Packages.gz" | gunzip | awk '/^Package: libssl1\.1$/ {p = 1} p && !f && /^Filename:/ {print $2; f = 1}')"
curl -fsSL --proto '=https' "${mirror}/${libssl}" -o /tmp/libssl1.1.deb
$STD dpkg -i /tmp/libssl1.1.deb
$STD apt install -y deconz
# The service runs as root; the postinst file caps break exec in privileged Incus containers
setcap -r /usr/bin/deCONZ 2>/dev/null || true
rm -f /tmp/libssl1.1.deb
msg_ok "Installed deConz"

msg_info "Creating Service"
cat <<EOF >/lib/systemd/system/deconz.service
[Unit]
Description=deCONZ: ZigBee gateway -- REST API
Wants=deconz-init.service deconz-update.service
StartLimitIntervalSec=0

[Service]
User=root
ExecStart=/usr/bin/deCONZ -platform minimal --http-port=80
Restart=on-failure
RestartSec=30
AmbientCapabilities=CAP_NET_BIND_SERVICE CAP_KILL CAP_SYS_BOOT CAP_SYS_TIME

[Install]
WantedBy=multi-user.target
EOF
systemctl enable -q --now deconz
msg_ok "Created Service"

motd_ssh
customize
cleanup_lxc
