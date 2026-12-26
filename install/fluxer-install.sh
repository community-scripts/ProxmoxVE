#!/usr/bin/env bash

# Copyright (c) 2021-2026 community-scripts ORG
# Author: MickLesk (CanbiZ)
# License: MIT | https://github.com/community-scripts/ProxmoxVE/raw/main/LICENSE
# Source: https://fluxer.com/ | Github: https://github.com/fluxerapp/fluxer

source /dev/stdin <<<"$FUNCTIONS_FILE_PATH"
color
verb_ip6
catch_errors
setting_up_container
network_check
update_os

msg_info "Installing Dependencies"
$STD apt install -y \
  zstd \
  postgresql-common
sed -ri 's/^#?[[:space:]]*create_main_cluster[[:space:]]*=.*/create_main_cluster = false/' /etc/postgresql-common/createcluster.conf
msg_ok "Installed Dependencies"

fetch_and_deploy_gh_release "fluxer" "fluxerapp/fluxer" "prebuild" "latest" "/opt/fluxer/current" "fluxer-*-linux-$(arch_resolve).tar.zst" "fluxer-release@"

msg_info "Installing Fluxer Runtime Packages"
$STD apt install -y $(cat /opt/fluxer/current/share/runtime-packages)
systemctl disable -q --now postgresql
$STD apt-mark manual "postgresql-$(ls /usr/lib/postgresql | sort -n | tail -n 1)"
msg_ok "Installed Fluxer Runtime Packages"

msg_info "Configuring Fluxer"
# fluxerd runs its own PostgreSQL cluster, which refuses to run as root
groupadd --system fluxer
useradd --system --gid fluxer --home-dir /var/lib/fluxer --no-create-home --shell /usr/sbin/nologin fluxer
install -d -o root -g fluxer -m 0750 /etc/fluxer /etc/fluxer/caddy.d /etc/fluxer/caddy.d/sites /etc/fluxer/certs
install -d -o fluxer -g fluxer -m 0750 /var/lib/fluxer
cat <<EOF >/etc/fluxer/fluxer.env
FLUXER_DOMAIN=${var_fluxer_domain:-${LOCAL_IP}}
EOF
chown root:fluxer /etc/fluxer/fluxer.env
chmod 0640 /etc/fluxer/fluxer.env
msg_ok "Configured Fluxer"

msg_info "Starting Fluxer"
install -m 0644 /opt/fluxer/current/share/systemd/fluxerd.service /etc/systemd/system/fluxerd.service
systemctl enable -q --now fluxerd
msg_ok "Started Fluxer"

motd_ssh
customize
cleanup_lxc
