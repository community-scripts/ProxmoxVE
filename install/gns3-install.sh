#!/usr/bin/env bash

# Copyright (c) 2021-2026 community-scripts ORG
# Author: Yumgi
# License: MIT | https://github.com/community-scripts/ProxmoxVE/raw/main/LICENSE
# Source: https://github.com/GNS3/gns3-server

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
  cmake \
  libpcap-dev \
  libelf-dev \
  libcap2-bin \
  qemu-system-x86 \
  qemu-utils
msg_ok "Installed Dependencies"

fetch_and_deploy_gh_release "ubridge" "GNS3/ubridge" "tarball"

msg_info "Building uBridge"
cd /opt/ubridge
$STD make
$STD make install
msg_ok "Built uBridge"

fetch_and_deploy_gh_release "dynamips" "GNS3/dynamips" "tarball"

msg_info "Building Dynamips"
cd /opt/dynamips
$STD cmake -B build -DDYNAMIPS_CODE=stable
$STD cmake --build build
$STD cmake --install build
msg_ok "Built Dynamips"

fetch_and_deploy_gh_release "vpcs" "GNS3/vpcs" "tarball"

msg_info "Building VPCS"
cd /opt/vpcs
$STD make
$STD make install
msg_ok "Built VPCS"

PYTHON_VERSION="3.13" setup_uv

GNS3_VERSION=$(get_latest_github_release "GNS3/gns3-server")
msg_info "Installing GNS3 Server ${GNS3_VERSION#v}"
$STD uv venv --python 3.13 /opt/gns3-server/.venv
$STD uv pip install --python /opt/gns3-server/.venv/bin/python "gns3-server==${GNS3_VERSION#v}"
cat <<EOF >~/.gns3-server
${GNS3_VERSION#v}
EOF
msg_ok "Installed GNS3 Server ${GNS3_VERSION#v}"

msg_info "Configuring GNS3 Server"
mkdir -p /etc/gns3 /opt/gns3/{images,projects,appliances,symbols,configs}
cat <<EOF >/etc/gns3/gns3_server.conf
[Server]
host = 0.0.0.0
port = 3080
images_path = /opt/gns3/images
projects_path = /opt/gns3/projects
appliances_path = /opt/gns3/appliances
symbols_path = /opt/gns3/symbols
configs_path = /opt/gns3/configs
report_errors = False
auth = True
user = admin
password = ${var_gns3_password:-$(random_password)}

[Qemu]
enable_hardware_acceleration = True
require_hardware_acceleration = False
EOF
chmod 600 /etc/gns3/gns3_server.conf
msg_ok "Configured GNS3 Server"

msg_info "Creating Service"
cat <<EOF >/etc/systemd/system/gns3-server.service
[Unit]
Description=GNS3 Server
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
User=root
ExecStart=/opt/gns3-server/.venv/bin/gns3server --config /etc/gns3/gns3_server.conf
Restart=on-failure
RestartSec=5
LimitNOFILE=16384

[Install]
WantedBy=multi-user.target
EOF
systemctl enable -q --now gns3-server
msg_ok "Created Service"

motd_ssh
customize
cleanup_lxc
