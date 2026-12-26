#!/usr/bin/env bash

# Copyright (c) 2021-2026 community-scripts ORG
# Author: Slaviša Arežina (tremor021)
# License: MIT | https://github.com/community-scripts/ProxmoxVE/raw/main/LICENSE
# Source: https://www.drawio.com/ | Github: https://github.com/jgraph/drawio

source /dev/stdin <<<"$FUNCTIONS_FILE_PATH"
color
verb_ip6
catch_errors
setting_up_container
network_check
update_os
setup_hwaccel

fetch_and_deploy_gh_release "drawio" "jgraph/drawio" "tarball" "latest" "/opt/drawio-src"
fetch_and_deploy_gh_release "workerd" "cloudflare/workerd" "singlefile" "v$(jq -r '.dependencies.workerd' /opt/drawio-src/src/main/server/selfhost/package.json)" "/usr/local/bin" "workerd-linux-$(arch_resolve "64" "arm64").gz"

msg_info "Setting up DrawIO"
mkdir -p /opt/drawio/server
mv /opt/drawio-src/src/main/webapp /opt/drawio/webapp
mv /opt/drawio-src/src/main/server/selfhost /opt/drawio-src/src/main/server/workers /opt/drawio/server/
rm -rf /opt/drawio-src /opt/drawio/webapp/WEB-INF /opt/drawio/webapp/META-INF
useradd --system --no-create-home --home-dir /opt/drawio --shell /usr/sbin/nologin drawio
cat <<EOF >/opt/drawio/.env
DRAWIO_BASE_URL=http://${LOCAL_IP}:8080/draw
EOF
chmod 600 /opt/drawio/.env
msg_ok "Set up DrawIO"

msg_info "Creating Service"
cat <<EOF >/etc/systemd/system/drawio.service
[Unit]
Description=draw.io
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
User=drawio
Group=drawio
EnvironmentFile=/opt/drawio/.env
ExecStart=/bin/bash /opt/drawio/server/selfhost/entrypoint.sh /usr/local/bin/workerd serve --verbose /opt/drawio/server/selfhost/config.capnp --directory-path webapp=/opt/drawio/webapp
Restart=on-failure
RestartSec=5

[Install]
WantedBy=multi-user.target
EOF
systemctl enable -q --now drawio
msg_ok "Created Service"

motd_ssh
customize
cleanup_lxc
