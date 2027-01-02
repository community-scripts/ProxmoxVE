#!/usr/bin/env bash

# Copyright (c) 2021-2026 community-scripts ORG
# Author: MickLesk (CanbiZ)
# License: MIT | https://github.com/community-scripts/ProxmoxVE/raw/main/LICENSE
# Source: https://penpot.app/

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
  git \
  python3 \
  python3-tabulate \
  rsync \
  xz-utils \
  nginx \
  valkey-server \
  imagemagick \
  fontconfig \
  fontforge \
  woff-tools \
  woff2 \
  fonts-liberation \
  fonts-noto-color-emoji \
  fonts-freefont-ttf \
  libasound2t64 \
  libatk-bridge2.0-0t64 \
  libatk1.0-0t64 \
  libatspi2.0-0t64 \
  libcairo2 \
  libcups2t64 \
  libdrm2 \
  libgbm1 \
  libnspr4 \
  libnss3 \
  libpango-1.0-0 \
  libxcomposite1 \
  libxdamage1 \
  libxkbcommon0 \
  libxrandr2
msg_ok "Installed Dependencies"

JAVA_VERSION="25" setup_java
NODE_VERSION="24" NODE_MODULE="corepack" setup_nodejs
PG_VERSION="17" setup_postgresql
PG_DB_NAME="penpot" PG_DB_USER="penpot" PG_DB_CREDS_FILE="/dev/null" setup_postgresql_db

fetch_and_deploy_gh_release "penpot" "penpot/penpot" "tarball"

RUST_TOOLCHAIN="$(sed -n 's/^export RUST_VERSION=//p' /opt/penpot/render-wasm/_build_env)" RUST_PROFILE="minimal" setup_rust
fetch_and_deploy_gh_tag "emsdk" "emscripten-core/emsdk" "$(sed -n 's/.*EMSCRIPTEN_VERSION=\([0-9.]*\).*/\1/p' /opt/penpot/docker/devenv/Dockerfile)" "/opt/emsdk"
fetch_and_deploy_gh_release "clojure-cli" "clojure/brew-install" "singlefile" "latest" "/opt/clojure-cli" "linux-install.sh"
fetch_and_deploy_gh_release "bb" "babashka/babashka" "prebuild" "latest" "/opt/bb" "babashka-*-linux-$(arch_resolve "amd64" "aarch64")-static.tar.gz"

msg_info "Installing Build Toolchain"
$STD bash /opt/clojure-cli/clojure-cli --prefix /usr/local
ln -sf /opt/bb/bb /usr/local/bin/bb
$STD /opt/emsdk/emsdk install "$(cat ~/.emsdk)"
$STD /opt/emsdk/emsdk activate "$(cat ~/.emsdk)"
msg_ok "Installed Build Toolchain"

msg_info "Building Penpot Frontend (Patience)"
cd /opt/penpot/frontend
$STD ./scripts/build "$(cat ~/.penpot)"
msg_ok "Built Penpot Frontend"

msg_info "Building Penpot Backend"
cd /opt/penpot/backend
$STD ./scripts/build "$(cat ~/.penpot)"
msg_ok "Built Penpot Backend"

msg_info "Building Penpot Exporter"
cd /opt/penpot/exporter
$STD ./scripts/build "$(cat ~/.penpot)"
cd /opt/penpot/exporter/target
$STD ./setup
rm -rf /opt/penpot/render-wasm/target /tmp/emsdk_cache
msg_ok "Built Penpot Exporter"

msg_info "Configuring Penpot"
ADMIN_EMAIL="${var_admin_email:-admin@penpot.local}"
ADMIN_PASSWORD="${var_admin_password:-$(random_password)}"
mkdir -p /opt/penpot_data/assets
cat <<EOF >/opt/penpot_data/.env
PENPOT_PUBLIC_URI=http://${LOCAL_IP}
PENPOT_INTERNAL_URI=http://127.0.0.1
PENPOT_FLAGS="disable-registration enable-login-with-password disable-email-verification disable-secure-session-cookies disable-admin-console enable-prepl-server"
PENPOT_SECRET_KEY=$(openssl rand -hex 64)
PENPOT_HTTP_SERVER_HOST=127.0.0.1
PENPOT_HTTP_SERVER_MAX_BODY_SIZE=367001600
PENPOT_HTTP_SERVER_MAX_MULTIPART_BODY_SIZE=367001600
PENPOT_DATABASE_URI=postgresql://127.0.0.1/penpot
PENPOT_DATABASE_USERNAME=penpot
PENPOT_DATABASE_PASSWORD=${PG_DB_PASS}
PENPOT_REDIS_URI=redis://127.0.0.1/0
PENPOT_OBJECTS_STORAGE_BACKEND=fs
PENPOT_OBJECTS_STORAGE_FS_DIRECTORY=/opt/penpot_data/assets
PENPOT_TELEMETRY_ENABLED=false
ADMIN_EMAIL=${ADMIN_EMAIL}
ADMIN_PASSWORD=${ADMIN_PASSWORD}
EOF
chmod 600 /opt/penpot_data/.env
cat <<EOF >/opt/penpot_data/config.js
var penpotFlags = "disable-registration enable-login-with-password";
EOF
msg_ok "Configured Penpot"

msg_info "Configuring Nginx"
cat <<'EOF' >/etc/nginx/sites-available/penpot
map $http_upgrade $connection_upgrade {
    default upgrade;
    ''      close;
}

server {
    listen 80 default_server;
    server_name _;

    client_max_body_size 367001600;
    charset utf-8;
    etag off;
    root /opt/penpot/frontend/target/dist;

    gzip on;
    gzip_vary on;
    gzip_proxied any;
    gzip_types text/plain text/css text/javascript application/javascript application/json application/transit+json image/svg+xml application/wasm;

    proxy_http_version 1.1;
    proxy_set_header Host $http_host;
    proxy_set_header X-Real-IP $remote_addr;
    proxy_set_header X-Scheme $scheme;
    proxy_set_header X-Forwarded-Proto $scheme;
    proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
    proxy_read_timeout 300s;
    proxy_send_timeout 300s;

    add_header X-Content-Type-Options "nosniff" always;
    add_header X-Frame-Options SAMEORIGIN always;

    location /assets {
        proxy_pass http://127.0.0.1:6060/assets;
    }

    location /internal/assets {
        internal;
        alias /opt/penpot_data/assets;
    }

    location = /link-preview {
        proxy_pass http://127.0.0.1:6060/link-preview$is_args$args;
    }

    location /api/export {
        proxy_pass http://127.0.0.1:6061;
    }

    location /api {
        proxy_pass http://127.0.0.1:6060/api;
        proxy_buffering off;
    }

    location /readyz {
        access_log off;
        proxy_pass http://127.0.0.1:6060$uri$is_args$args;
    }

    location /ws/notifications {
        proxy_set_header Upgrade $http_upgrade;
        proxy_set_header Connection $connection_upgrade;
        proxy_pass http://127.0.0.1:6060/ws/notifications;
    }

    location = /js/config.js {
        alias /opt/penpot_data/config.js;
        add_header Cache-Control "no-store, no-cache, max-age=0" always;
    }

    location ~* \.(js|css|jpg|png|svg|gif|ttf|woff|woff2|wasm|map)$ {
        add_header Cache-Control "public, max-age=604800" always;
    }

    location / {
        add_header Cache-Control "no-store, no-cache, max-age=0" always;
        try_files $uri /index.html$is_args$args /index.html =404;
    }
}
EOF
nginx_enable_site "penpot"
msg_ok "Configured Nginx"

msg_info "Creating Services"
cat <<EOF >/etc/systemd/system/penpot-backend.service
[Unit]
Description=Penpot Backend
After=network.target postgresql.service valkey-server.service
Requires=postgresql.service valkey-server.service

[Service]
Type=simple
WorkingDirectory=/opt/penpot/backend/target/dist
EnvironmentFile=/opt/penpot_data/.env
ExecStart=/bin/bash run.sh
Restart=on-failure
RestartSec=10

[Install]
WantedBy=multi-user.target
EOF
cat <<EOF >/etc/systemd/system/penpot-exporter.service
[Unit]
Description=Penpot Exporter
After=network.target penpot-backend.service valkey-server.service

[Service]
Type=simple
WorkingDirectory=/opt/penpot/exporter/target
EnvironmentFile=/opt/penpot_data/.env
ExecStart=/usr/bin/node app.js
Restart=on-failure
RestartSec=10

[Install]
WantedBy=multi-user.target
EOF
systemctl enable -q --now penpot-backend penpot-exporter
msg_ok "Created Services"

msg_info "Creating Penpot Admin"
for _ in {1..60}; do
  curl -fsS http://127.0.0.1:6060/readyz &>/dev/null && break
  sleep 5
done
$STD python3 /opt/penpot/backend/target/dist/manage.py create-profile --skip-tutorial --skip-walkthrough -n "Admin" -e "$ADMIN_EMAIL" -p "$ADMIN_PASSWORD"
msg_ok "Created Penpot Admin"

motd_ssh
customize
cleanup_lxc
