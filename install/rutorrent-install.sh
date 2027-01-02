#!/usr/bin/env bash

# Copyright (c) 2021-2026 community-scripts ORG
# Author: MickLesk (CanbiZ)
# License: MIT | https://github.com/community-scripts/ProxmoxVE/raw/main/LICENSE
# Source: https://github.com/Novik/ruTorrent

source /dev/stdin <<<"$FUNCTIONS_FILE_PATH"
color
verb_ip6
catch_errors
setting_up_container
network_check
update_os

var_admin_user="${var_admin_user:-admin}"
if [[ ! "$var_admin_user" =~ ^[A-Za-z0-9._-]{1,32}$ ]]; then
  msg_warn "Invalid username '${var_admin_user}', using admin"
  var_admin_user="admin"
fi
var_admin_pass="${var_admin_pass:-$(random_password)}"

msg_info "Installing Dependencies"
$STD apt install -y \
  nginx \
  rtorrent \
  mediainfo \
  sox \
  unzip
msg_ok "Installed Dependencies"

PHP_VERSION="8.4" PHP_FPM="YES" PHP_MODULE="curl,mbstring,xml,zip" setup_php
fetch_and_deploy_gh_release "rutorrent" "Novik/ruTorrent" "tarball" "latest" "/opt/rutorrent"

msg_info "Configuring rTorrent"
mkdir -p /opt/rutorrent_data/{downloads,session,watch,share}
cat <<EOF >/opt/rutorrent_data/rtorrent.rc
directory.default.set = /opt/rutorrent_data/downloads
session.path.set = /opt/rutorrent_data/session
network.scgi.open_local = /run/rtorrent/rtorrent.sock
execute.nothrow = chmod,770,/run/rtorrent/rtorrent.sock
network.xmlrpc.size_limit.set = 16M
system.daemon.set = true
system.umask.set = 0002
encoding.add = UTF-8
network.port_range.set = 50000-50000
network.port_random.set = no
dht.mode.set = auto
dht.port.set = 6881
protocol.pex.set = yes
trackers.use_udp.set = yes
pieces.hash.on_completion.set = no
schedule2 = watch_directory,5,5,load.start=/opt/rutorrent_data/watch/*.torrent
schedule2 = rutorrent_init,3,0,"execute.nothrow.bg=php,/opt/rutorrent/php/initplugins.php,${var_admin_user}"
log.open_file = "rtorrent", /opt/rutorrent_data/rtorrent.log
log.add_output = "info", "rtorrent"
EOF
chown -R www-data:www-data /opt/rutorrent_data
cat <<EOF >/etc/systemd/system/rtorrent.service
[Unit]
Description=rTorrent
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
User=www-data
Group=www-data
UMask=0002
RuntimeDirectory=rtorrent
WorkingDirectory=/opt/rutorrent_data
ExecStart=/usr/bin/rtorrent -n -o import=/opt/rutorrent_data/rtorrent.rc
Restart=on-failure

[Install]
WantedBy=multi-user.target
EOF
systemctl enable -q --now rtorrent
msg_ok "Configured rTorrent"

msg_info "Configuring ruTorrent"
cat <<EOF >/opt/rutorrent/conf/config.local.php
<?php
\$scgi_port = 0;
\$scgi_host = "unix:///run/rtorrent/rtorrent.sock";
\$profilePath = '/opt/rutorrent_data/share';
\$profileMask = 0770;
\$log_file = '/opt/rutorrent_data/errors.log';
\$topDirectory = '/opt/rutorrent_data/';
\$localHostedMode = true;
EOF
rm -rf /opt/rutorrent/plugins/_cloudflare
chown -R www-data:www-data /opt/rutorrent
cat <<EOF >/opt/rutorrent_data/.env
RUTORRENT_USER=${var_admin_user}
RUTORRENT_PASS=${var_admin_pass}
EOF
chmod 600 /opt/rutorrent_data/.env
cat <<EOF >/opt/rutorrent_data/.htpasswd
${var_admin_user}:$(openssl passwd -apr1 "${var_admin_pass}")
EOF
chown root:www-data /opt/rutorrent_data/.env /opt/rutorrent_data/.htpasswd
chmod 640 /opt/rutorrent_data/.htpasswd
msg_ok "Configured ruTorrent"

msg_info "Configuring Nginx"
PHP_SOCK=$(get_php_fpm_socket)
cat <<EOF >/etc/nginx/sites-available/rutorrent
server {
    listen 80;
    listen [::]:80;
    server_name _;

    root /opt/rutorrent;
    index index.html;

    client_max_body_size 64M;
    server_tokens off;

    auth_basic "ruTorrent";
    auth_basic_user_file /opt/rutorrent_data/.htpasswd;

    location ~ ^/(share|conf|tests)(/|\$) {
        deny all;
        return 403;
    }
    location ~ /\. {
        deny all;
    }
    location ~ \.php\$ {
        try_files \$uri =404;
        include fastcgi_params;
        fastcgi_param SCRIPT_FILENAME \$document_root\$fastcgi_script_name;
        fastcgi_read_timeout 300;
        fastcgi_pass unix:${PHP_SOCK};
    }
    location / {
        try_files \$uri \$uri/ =404;
    }
}
EOF
nginx_enable_site "rutorrent"
msg_ok "Configured Nginx"

motd_ssh
customize
cleanup_lxc
