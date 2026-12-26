#!/usr/bin/env bash

# Copyright (c) 2021-2026 community-scripts ORG
# Author: MickLesk (CanbiZ)
# License: MIT | https://github.com/community-scripts/ProxmoxVE/raw/main/LICENSE
# Source: https://github.com/trypostit/trypost

source /dev/stdin <<<"$FUNCTIONS_FILE_PATH"
color
verb_ip6
catch_errors
setting_up_container
network_check
update_os

var_admin_email="${var_admin_email:-admin@example.com}"
var_admin_pass="${var_admin_pass:-$(random_password 16)}"

msg_info "Installing Dependencies"
$STD apt install -y \
  nginx \
  redis-server \
  unzip
msg_ok "Installed Dependencies"

PG_VERSION="16" setup_postgresql
PG_DB_NAME="trypost" PG_DB_USER="trypost" PG_DB_CREDS_FILE="/dev/null" setup_postgresql_db
PHP_VERSION="8.5" PHP_FPM="YES" setup_php
setup_composer
NODE_VERSION="22" setup_nodejs

fetch_and_deploy_gh_release "trypost" "trypostit/trypost" "tarball"

msg_info "Configuring TryPost"
mkdir -p /opt/trypost_data
mv /opt/trypost/storage /opt/trypost_data/storage
ln -s /opt/trypost_data/storage /opt/trypost/storage
cat <<EOF >/opt/trypost_data/.env
APP_NAME=TryPost
APP_ENV=production
APP_KEY=
APP_DEBUG=false
APP_URL=http://${LOCAL_IP}
SELF_HOSTED=true

DB_CONNECTION=pgsql
DB_HOST=127.0.0.1
DB_PORT=5432
DB_DATABASE=trypost
DB_USERNAME=trypost
DB_PASSWORD=${PG_DB_PASS}

REDIS_CLIENT=phpredis
REDIS_HOST=127.0.0.1
REDIS_PORT=6379
QUEUE_CONNECTION=redis
CACHE_STORE=redis
SESSION_DRIVER=database
BROADCAST_CONNECTION=reverb
FILESYSTEM_DISK=public

REVERB_APP_ID=1001
REVERB_APP_KEY=$(random_password 20)
REVERB_APP_SECRET=$(random_password 32)
REVERB_HOST=127.0.0.1
REVERB_PORT=8080
REVERB_SCHEME=http
REVERB_SERVER_HOST=127.0.0.1
REVERB_SERVER_PORT=8080

VITE_APP_NAME=TryPost
VITE_REVERB_APP_KEY="\${REVERB_APP_KEY}"
VITE_REVERB_HOST=${LOCAL_IP}
VITE_REVERB_PORT=80
VITE_REVERB_SCHEME=http
VITE_POSTHOG_ENABLED=false

MAIL_MAILER=log
MAIL_FROM_ADDRESS=hello@example.com
MAIL_FROM_NAME=TryPost

TRYPOST_ADMIN_EMAIL=${var_admin_email}
TRYPOST_ADMIN_PASSWORD=${var_admin_pass}
EOF
chmod 600 /opt/trypost_data/.env
ln -sf /opt/trypost_data/.env /opt/trypost/.env
cd /opt/trypost
$STD composer install --no-dev --no-interaction --prefer-dist --optimize-autoloader
$STD php artisan key:generate --force
$STD php artisan passport:keys --force
$STD php artisan migrate --force
$STD php artisan changelog:sync
$STD php artisan db:seed --class='Database\Seeders\PassportSeeder' --force
$STD php artisan storage:link --force
TP_NAME="Admin" TP_EMAIL="${var_admin_email}" TP_PASS="${var_admin_pass}" $STD php artisan tinker --execute='App\Actions\User\CreateUser::execute(["name" => getenv("TP_NAME"), "email" => getenv("TP_EMAIL"), "password" => getenv("TP_PASS"), "email_verified_at" => now()]);'
msg_ok "Configured TryPost"

msg_info "Building TryPost Frontend"
$STD php artisan wayfinder:generate --with-form
$STD npm ci --no-audit --no-fund
$STD npm run build
rm -rf /opt/trypost/node_modules
$STD php artisan optimize
chown -R www-data:www-data /opt/trypost /opt/trypost_data
chmod 600 /opt/trypost_data/storage/oauth-private.key
msg_ok "Built TryPost Frontend"

msg_info "Configuring Nginx"
PHP_SOCK=$(get_php_fpm_socket)
cat <<EOF >/etc/nginx/sites-available/trypost
server {
    listen 80;
    listen [::]:80;
    server_name _;

    root /opt/trypost/public;
    index index.php;
    charset utf-8;
    client_max_body_size 1G;

    location /app/ {
        proxy_pass http://127.0.0.1:8080;
        proxy_http_version 1.1;
        proxy_set_header Upgrade \$http_upgrade;
        proxy_set_header Connection "upgrade";
        proxy_set_header Host \$host;
        proxy_set_header X-Forwarded-For \$proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto \$scheme;
        proxy_read_timeout 86400s;
    }
    location /apps/ {
        proxy_pass http://127.0.0.1:8080;
        proxy_set_header Host \$host;
    }
    location / {
        try_files \$uri \$uri/ /index.php?\$query_string;
    }
    location ~ \.php\$ {
        fastcgi_pass unix:${PHP_SOCK};
        fastcgi_param SCRIPT_FILENAME \$realpath_root\$fastcgi_script_name;
        fastcgi_read_timeout 120s;
        include fastcgi_params;
    }
    location ~ /\.(?!well-known).* {
        deny all;
    }
}
EOF
cat <<EOF >/etc/php/8.5/fpm/conf.d/99-trypost.ini
memory_limit = 256M
upload_max_filesize = 1G
post_max_size = 1G
max_execution_time = 60
max_input_vars = 5000
EOF
systemctl restart php8.5-fpm
nginx_enable_site "trypost"
msg_ok "Configured Nginx"

msg_info "Creating Services"
cat <<EOF >/etc/systemd/system/trypost-horizon.service
[Unit]
Description=TryPost Horizon
After=network.target postgresql.service redis-server.service
Requires=redis-server.service

[Service]
Type=simple
User=www-data
WorkingDirectory=/opt/trypost
ExecStart=/usr/bin/php /opt/trypost/artisan horizon
Restart=always
RestartSec=5

[Install]
WantedBy=multi-user.target
EOF
cat <<EOF >/etc/systemd/system/trypost-scheduler.service
[Unit]
Description=TryPost Scheduler
After=network.target postgresql.service redis-server.service

[Service]
Type=simple
User=www-data
WorkingDirectory=/opt/trypost
ExecStart=/usr/bin/php /opt/trypost/artisan schedule:work
Restart=always
RestartSec=5

[Install]
WantedBy=multi-user.target
EOF
cat <<EOF >/etc/systemd/system/trypost-reverb.service
[Unit]
Description=TryPost Reverb
After=network.target redis-server.service

[Service]
Type=simple
User=www-data
WorkingDirectory=/opt/trypost
ExecStart=/usr/bin/php /opt/trypost/artisan reverb:start
Restart=always
RestartSec=5

[Install]
WantedBy=multi-user.target
EOF
systemctl enable -q --now redis-server trypost-horizon trypost-scheduler trypost-reverb
msg_ok "Created Services"

motd_ssh
customize
cleanup_lxc
