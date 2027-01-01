#!/usr/bin/env bash

# Copyright (c) 2021-2026 community-scripts ORG
# Author: MickLesk (CanbiZ)
# License: MIT | https://github.com/community-scripts/ProxmoxVE/raw/main/LICENSE
# Source: https://github.com/osTicket/osTicket

source /dev/stdin <<<"$FUNCTIONS_FILE_PATH"
color
verb_ip6
catch_errors
setting_up_container
network_check
update_os

var_admin_user="${var_admin_user:-ostadmin}"
if [[ ! "$var_admin_user" =~ ^[A-Za-z0-9._-]{2,32}$ || "$var_admin_user" =~ ^[0-9.]+$ || "${var_admin_user,,}" =~ ^(admin|admins|username|osticket)$ ]]; then
  msg_warn "Invalid admin username '${var_admin_user}', using ostadmin"
  var_admin_user="ostadmin"
fi
var_admin_email="${var_admin_email:-admin@example.com}"
if [[ ! "$var_admin_email" =~ ^[^@[:space:]]+@[^@[:space:]]+\.[^@[:space:]]+$ || "${var_admin_email,,}" == "helpdesk@example.com" ]]; then
  msg_warn "Invalid admin email '${var_admin_email}', using admin@example.com"
  var_admin_email="admin@example.com"
fi
var_admin_pass="${var_admin_pass:-$(random_password)}"

msg_info "Installing Dependencies"
$STD apt install -y nginx
msg_ok "Installed Dependencies"

setup_mariadb
MARIADB_DB_NAME="osticket" MARIADB_DB_USER="osticket" MARIADB_DB_CREDS_FILE="/dev/null" setup_mariadb_db
PHP_VERSION="8.4" PHP_FPM="YES" setup_php
fetch_and_deploy_gh_release "osticket" "osticket/osticket" "prebuild" "latest" "/opt/osticket" "osTicket-v*.zip"

msg_info "Configuring Nginx"
PHP_SOCK=$(get_php_fpm_socket)
cat <<EOF >/etc/nginx/sites-available/osticket
server {
    listen 80;
    listen [::]:80;
    server_name _;

    root /opt/osticket/upload;
    index index.php;

    client_max_body_size 32M;
    server_tokens off;

    location ~ ^/include/ {
        deny all;
    }
    location ~ /\. {
        deny all;
    }
    location ~ \.php(/|\$) {
        fastcgi_split_path_info ^(.+?\.php)(/.*)\$;
        set \$path_info \$fastcgi_path_info;
        try_files \$fastcgi_script_name =404;
        include fastcgi_params;
        fastcgi_param SCRIPT_FILENAME \$document_root\$fastcgi_script_name;
        fastcgi_param PATH_INFO \$path_info;
        fastcgi_pass unix:${PHP_SOCK};
    }
    location /api/ {
        try_files \$uri \$uri/ @api;
    }
    location @api {
        rewrite ^/api/(.*)\$ /api/http.php/\$1 last;
    }
    location /apps/ {
        try_files \$uri \$uri/ @apps;
    }
    location @apps {
        rewrite ^/apps/(.*)\$ /apps/dispatcher.php/\$1 last;
    }
    location /scp/apps/ {
        try_files \$uri \$uri/ @scpapps;
    }
    location @scpapps {
        rewrite ^/scp/apps/(.*)\$ /scp/apps/dispatcher.php/\$1 last;
    }
    location /pages/ {
        try_files \$uri \$uri/ @pages;
    }
    location @pages {
        rewrite ^/pages/(.*)\$ /pages/index.php/\$1 last;
    }
    location / {
        try_files \$uri \$uri/ /index.php?\$query_string;
    }
}
EOF
nginx_enable_site "osticket"
msg_ok "Configured Nginx"

msg_info "Installing osTicket"
cp /opt/osticket/upload/include/ost-sampleconfig.php /opt/osticket/upload/include/ost-config.php
chown www-data:www-data /opt/osticket/upload/include/ost-config.php
$STD curl -fsS -o /dev/null http://127.0.0.1/setup/install.php \
  --data-urlencode "s=install" \
  --data-urlencode "name=osTicket Helpdesk" \
  --data-urlencode "email=helpdesk@example.com" \
  --data-urlencode "helpdesk_url=http://${LOCAL_IP}/" \
  --data-urlencode "lang_id=en_US" \
  --data-urlencode "fname=Admin" \
  --data-urlencode "lname=osTicket" \
  --data-urlencode "admin_email=${var_admin_email}" \
  --data-urlencode "username=${var_admin_user}" \
  --data-urlencode "passwd=${var_admin_pass}" \
  --data-urlencode "passwd2=${var_admin_pass}" \
  --data-urlencode "prefix=ost_" \
  --data-urlencode "dbhost=localhost" \
  --data-urlencode "dbname=${MARIADB_DB_NAME}" \
  --data-urlencode "dbuser=${MARIADB_DB_USER}" \
  --data-urlencode "dbpass=${MARIADB_DB_PASS}"
if ! grep -q "define('OSTINSTALLED',TRUE);" /opt/osticket/upload/include/ost-config.php; then
  msg_error "The osTicket installer did not finish"
  exit 1
fi
rm -rf /opt/osticket/upload/setup
chown root:root /opt/osticket/upload/include/ost-config.php
chmod 0644 /opt/osticket/upload/include/ost-config.php
mkdir -p /opt/osticket_data
cat <<EOF >/opt/osticket_data/.env
OSTICKET_ADMIN_USER=${var_admin_user}
OSTICKET_ADMIN_PASS=${var_admin_pass}
OSTICKET_ADMIN_EMAIL=${var_admin_email}
OSTICKET_DB_NAME=${MARIADB_DB_NAME}
OSTICKET_DB_USER=${MARIADB_DB_USER}
OSTICKET_DB_PASS=${MARIADB_DB_PASS}
EOF
chmod 600 /opt/osticket_data/.env
msg_ok "Installed osTicket"

msg_info "Setting up Cron"
cat <<EOF >/etc/cron.d/osticket
*/5 * * * * www-data /usr/bin/php /opt/osticket/upload/api/cron.php >/dev/null 2>&1
EOF
systemctl enable -q --now cron
msg_ok "Set up Cron"

motd_ssh
customize
cleanup_lxc
