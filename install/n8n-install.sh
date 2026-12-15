#!/usr/bin/env bash

# Copyright (c) 2021-2026 tteck
# Author: tteck (tteckster) | Co-Author: CrazyWolf13
# License: MIT | https://github.com/community-scripts/ProxmoxVE/raw/main/LICENSE
# Source: https://n8n.io/ | Github: https://github.com/n8n-io/n8n

source /dev/stdin <<<"$FUNCTIONS_FILE_PATH"
color
verb_ip6
catch_errors
setting_up_container
network_check
update_os

# n8n 3.x is no longer published to npm, only as a Docker image. Its Debian
# variant (n8nio/n8n:<version>-debian) is Node.js plus a prebuilt app folder, so
# pull it with skopeo (no container runtime) and run that folder natively. n8n
# 2.x has no Debian image for every release and still comes from npm. The
# version follows the image's "latest" tag, so new installs switch to 3.x when
# n8n promotes it.
# var_n8n_image_tag set to a version (e.g. 3.3.0) pins that release instead.
N8N_IMAGE_TAG="${var_n8n_image_tag:-latest}"
# Opt-in extras for n8n's AI assistant (Instance AI), both off by default:
# var_n8n_sandbox=yes runs n8n's code sandbox service in Docker next to n8n,
# var_n8n_searxng=yes adds a SearXNG web search for it (only used with the sandbox).
N8N_SANDBOX="${var_n8n_sandbox:-no}"
N8N_SEARXNG="${var_n8n_searxng:-no}"

msg_info "Installing Dependencies"
$STD apt install -y \
  graphicsmagick \
  git \
  openssh-client \
  tzdata \
  ca-certificates \
  jq
$STD apt install -y --no-install-recommends skopeo
msg_ok "Installed Dependencies"

msg_info "Checking the latest n8n release"
N8N_VERSION="$(skopeo inspect --override-os linux --override-arch "$(arch_resolve amd64 arm64)" "docker://docker.io/n8nio/n8n:${N8N_IMAGE_TAG}" 2>/dev/null |
  jq -r '.Labels["org.opencontainers.image.version"] // empty')" || true
if [[ ! "$N8N_VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
  msg_error "Could not read the n8n version of n8nio/n8n:${N8N_IMAGE_TAG}."
  exit 115
fi
msg_ok "Latest n8n release is ${N8N_VERSION}"

# Downloads n8nio/n8n:<version>-debian and extracts only its app folder
# (/usr/local/lib/node_modules/n8n) and fonts into N8N_BUNDLE, a folder under
# /opt laid out like the image; sets N8N_NODE_MAJOR. n8n compresses the layers
# with zstd, which the umoci in Debian cannot read, so skopeo stores them
# uncompressed and tar applies them in order, whiteouts included. Only regular
# files, folders and symlinks are written, so no container runtime is needed.
function fetch_n8n_image() {
  local version="$1" image blob list wh dir name p config
  local -a paths=(usr/local/lib/node_modules/n8n usr/share/fonts/truetype/msttcorefonts) members
  msg_info "Downloading n8n ${version} (Patience)"
  # Under /opt, on the same filesystem as /opt/n8n: the app folder is moved, not copied.
  image="$(mktemp -d -p /opt)"
  N8N_BUNDLE="$(mktemp -d -p /opt)"
  if ! $STD skopeo copy --dest-decompress --override-os linux --override-arch "$(arch_resolve amd64 arm64)" \
    "docker://docker.io/n8nio/n8n:${version}-debian" "dir:${image}/img"; then
    rm -rf "$image" "$N8N_BUNDLE"
    msg_error "Could not download n8nio/n8n:${version}-debian."
    exit 115
  fi
  while read -r blob; do
    blob="${image}/img/${blob#sha256:}"
    list="$(tar -tf "$blob")" || list=""
    while read -r wh; do
      [[ -n "$wh" ]] || continue
      dir="$(dirname "$wh")" name="$(basename "$wh")"
      if [[ "$name" == ".wh..wh..opq" ]]; then
        [[ -d "${N8N_BUNDLE}/${dir}" ]] && find "${N8N_BUNDLE}/${dir}" -mindepth 1 -delete
      else
        rm -rf "${N8N_BUNDLE:?}/${dir}/${name#.wh.}"
      fi
    done < <(grep -E '(^|/)\.wh\.[^/]*$' <<<"$list" | grep -E "^($(
      IFS='|'
      echo "${paths[*]}"
    ))(/|$)" || true)
    members=()
    for p in "${paths[@]}"; do
      grep -qE "^${p}(/|$)" <<<"$list" && members+=("$p")
    done
    ((${#members[@]})) || continue
    if ! tar -xf "$blob" -C "$N8N_BUNDLE" --no-same-owner --exclude='.wh.*' "${members[@]}"; then
      rm -rf "$image" "$N8N_BUNDLE"
      msg_error "Could not unpack the n8n ${version} image."
      exit 1
    fi
  done < <(jq -r '.layers[].digest' "${image}/img/manifest.json")
  # The native modules in the image are built for its Node.js major version.
  config="${image}/img/$(jq -r '.config.digest | ltrimstr("sha256:")' "${image}/img/manifest.json")"
  N8N_NODE_MAJOR="$(jq -r '.config.Env[] | select(startswith("NODE_VERSION=")) | ltrimstr("NODE_VERSION=") | split(".")[0]' "$config" 2>/dev/null)" || true
  rm -rf "$image"
  if [[ ! "$N8N_NODE_MAJOR" =~ ^[0-9]+$ || ! -f "${N8N_BUNDLE}/usr/local/lib/node_modules/n8n/package.json" ]]; then
    rm -rf "$N8N_BUNDLE"
    msg_error "The n8n ${version} image does not have the expected layout."
    exit 1
  fi
  msg_ok "Downloaded n8n ${version}"
}

if ((${N8N_VERSION%%.*} >= 3)); then
  fetch_n8n_image "$N8N_VERSION"

  NODE_VERSION="$N8N_NODE_MAJOR" setup_nodejs

  msg_info "Installing n8n ${N8N_VERSION}"
  # The runtime libraries the n8n base image adds on top of Node.js.
  $STD apt install -y --no-install-recommends libaio1t64 libsasl2-2 libssl3t64 liblz4-1 libzstd1 libxxhash0 zlib1g
  mv "${N8N_BUNDLE}/usr/local/lib/node_modules/n8n" /opt/n8n
  if [[ -d "${N8N_BUNDLE}/usr/share/fonts/truetype/msttcorefonts" ]]; then
    mkdir -p /usr/share/fonts/truetype
    cp -a "${N8N_BUNDLE}/usr/share/fonts/truetype/msttcorefonts" /usr/share/fonts/truetype/
  fi
  rm -rf "$N8N_BUNDLE"
  # Not a symlink: n8n finds its modules from the path it was started as
  # (process.argv[1]/../../dist), which must be /opt/n8n/bin/n8n.
  mkdir -p /usr/local/bin
  rm -f /usr/local/bin/n8n
  cat <<'EOF' >/usr/local/bin/n8n
#!/bin/sh
exec node /opt/n8n/bin/n8n "$@"
EOF
  chmod 755 /usr/local/bin/n8n
  if ! /usr/local/bin/n8n --version 2>/dev/null | grep -qxF "$N8N_VERSION"; then
    msg_error "n8n ${N8N_VERSION} does not start in this container."
    exit 1
  fi
  echo "$N8N_VERSION" >~/.n8n-version
  msg_ok "Installed n8n ${N8N_VERSION}"
else
  $STD apt install -y build-essential python3-setuptools
  NODE_VERSION="24" setup_nodejs

  msg_info "Installing n8n (Patience)"
  # n8n-nodes-base 2.46.0 pins both @napi-rs/canvas musl binaries as hard
  # dependencies, which no os/cpu/libc combination can satisfy. Drop --force
  # once upstream makes them optional again.
  $STD npm install -g n8n@latest --force
  msg_ok "Installed n8n"
fi

# n8n's AI sandbox is only published as Docker images: an API service, plus a
# runner that starts a Docker daemon of its own (hence privileged, and the
# container needs nesting). Everything listens on 127.0.0.1 only, where n8n
# reaches it. The model for the AI assistant is not set here, that is n8n's
# N8N_INSTANCE_AI_MODEL* settings in /opt/n8n.env.
# https://docs.n8n.io/deploy/host-n8n/configure-n8n/set-up-ai-assistant
function setup_n8n_sandbox() {
  local dir=/opt/stacks/n8n-sandbox api_key i
  setup_docker
  $STD apt install -y openssl curl

  msg_info "Setting up the n8n AI sandbox"
  mkdir -p "$dir"
  umask 077
  api_key="$(openssl rand -hex 32)"
  cat <<EOF >"${dir}/.env"
SANDBOX_API_KEYS=${api_key}
SANDBOX_API_RUNNER_REGISTRATION_TOKEN=$(openssl rand -hex 32)
SANDBOX_API_RUNNER_API_KEY=$(openssl rand -hex 32)
SEARXNG_SECRET=$(openssl rand -hex 32)
EOF
  umask 022
  cat <<'EOF' >"${dir}/compose.yml"
volumes:
  sandbox-tls:

services:
  sandbox-certs:
    image: ghcr.io/n8n-io/n8n-sandbox-service-api:latest
    user: '0:0'
    entrypoint: ['sh', '-c']
    command:
      - >
        bootstrap-mtls.sh --out-dir /tls --api-san sandbox-api
        --control-san-prefix sandbox-runner &&
        chown -R sandbox-api:sandbox-api /tls/api
    environment:
      NUM_RUNNERS: '1'
    volumes:
      - sandbox-tls:/tls

  sandbox-api:
    image: ghcr.io/n8n-io/n8n-sandbox-service-api:latest
    depends_on:
      sandbox-certs:
        condition: service_completed_successfully
    restart: unless-stopped
    environment:
      SANDBOX_API_KEYS: ${SANDBOX_API_KEYS}
      SANDBOX_API_RUNNER_REGISTRATION_TOKEN: ${SANDBOX_API_RUNNER_REGISTRATION_TOKEN}
      SANDBOX_API_RUNNER_API_KEY: ${SANDBOX_API_RUNNER_API_KEY}
      SANDBOX_API_GRPC_TLS_CERT_FILE: /tls/api/grpc-server.crt
      SANDBOX_API_GRPC_TLS_KEY_FILE: /tls/api/grpc-server.key
      SANDBOX_API_GRPC_TLS_CLIENT_CA_FILE: /tls/api/ca.crt
      SANDBOX_API_RUNNER_CONTROL_GRPC_TLS_CA_FILE: /tls/api/ca.crt
      SANDBOX_API_RUNNER_CONTROL_GRPC_TLS_CERT_FILE: /tls/api/control-grpc-api-client.crt
      SANDBOX_API_RUNNER_CONTROL_GRPC_TLS_KEY_FILE: /tls/api/control-grpc-api-client.key
      SANDBOX_API_RUNNER_CONTROL_GRPC_TLS_SERVER_NAME: sandbox-runner-1
    volumes:
      - sandbox-tls:/tls:ro
    healthcheck:
      test: ["CMD", "wget", "-qO-", "http://localhost:8080/healthz"]
      interval: 5s
      timeout: 3s
      retries: 5
      start_period: 10s
    ports:
      - "127.0.0.1:8080:8080"

  sandbox-runner-1:
    image: ghcr.io/n8n-io/n8n-sandbox-service-runner-dind:latest
    privileged: true
    depends_on:
      sandbox-api:
        condition: service_healthy
    restart: unless-stopped
    environment:
      SANDBOX_RUNNER_API_KEYS: ${SANDBOX_API_RUNNER_API_KEY}
      SANDBOX_RUNNER_REGISTRATION_TOKEN: ${SANDBOX_API_RUNNER_REGISTRATION_TOKEN}
      SANDBOX_RUNNER_API_GRPC_ADDR: sandbox-api:9090
      SANDBOX_RUNNER_HTTP_BASE_URL: http://sandbox-runner-1:8080
      SANDBOX_RUNNER_CONTROL_GRPC_LISTEN_ADDR: ':9091'
      SANDBOX_RUNNER_CONTROL_GRPC_ADVERTISE_ADDR: sandbox-runner-1:9091
      SANDBOX_RUNNER_ID: runner-1
      SANDBOX_RUNNER_DOCKER_SANDBOX_IMAGE: ghcr.io/n8n-io/n8n-sandbox-service-sandbox:latest
      SANDBOX_RUNNER_REGISTRATION_GRPC_CA_FILE: /tls/runner/ca.crt
      SANDBOX_RUNNER_REGISTRATION_GRPC_CERT_FILE: /tls/runner/grpc-client.crt
      SANDBOX_RUNNER_REGISTRATION_GRPC_KEY_FILE: /tls/runner/grpc-client.key
      SANDBOX_RUNNER_REGISTRATION_GRPC_SERVER_NAME: sandbox-api
      SANDBOX_RUNNER_CONTROL_GRPC_TLS_CERT_FILE: /tls/runner/control-grpc-server.crt
      SANDBOX_RUNNER_CONTROL_GRPC_TLS_KEY_FILE: /tls/runner/control-grpc-server.key
      SANDBOX_RUNNER_CONTROL_GRPC_TLS_CLIENT_CA_FILE: /tls/runner/ca.crt
    volumes:
      - sandbox-tls:/tls:ro
EOF
  if [[ "${N8N_SEARXNG,,}" =~ ^(1|yes|true|on)$ ]]; then
    cat <<'EOF' >>"${dir}/compose.yml"

  searxng:
    image: ghcr.io/searxng/searxng:latest
    environment:
      SEARXNG_SECRET: ${SEARXNG_SECRET}
    restart: unless-stopped
    volumes:
      - ./searxng-settings.yml:/etc/searxng/settings.yml:ro
    ports:
      - "127.0.0.1:8081:8080"
EOF
    cat <<'EOF' >"${dir}/searxng-settings.yml"
use_default_settings: true
search:
  formats:
    - html
    - json
EOF
  fi
  (cd "$dir" && $STD docker compose up -d) || {
    msg_error "The n8n AI sandbox did not start. Docker inside the container needs nesting=1 and keyctl=1. n8n itself is installed."
    return 0
  }
  for i in {1..30}; do
    curl -fsS http://127.0.0.1:8080/healthz &>/dev/null && break
    sleep 3
  done
  # The runner needs a few seconds to register with the API.
  for i in {1..20}; do
    (cd "$dir" && docker compose logs sandbox-api 2>/dev/null | grep -q "runner registered") && break
    sleep 3
  done
  if ! (cd "$dir" && docker compose logs sandbox-api 2>/dev/null | grep -q "runner registered"); then
    msg_warn "The sandbox runner did not register. Docker inside the container needs nesting=1 and keyctl=1 (Options > Features)."
  fi
  if grep -q '^N8N_ENABLED_MODULES=' /opt/n8n.env; then
    grep -q '^N8N_ENABLED_MODULES=.*instance-ai' /opt/n8n.env ||
      sed -i -E "/^N8N_ENABLED_MODULES=/ s/([\"']?)\$/,instance-ai\1/" /opt/n8n.env
  else
    echo "N8N_ENABLED_MODULES=instance-ai" >>/opt/n8n.env
  fi
  cat <<EOF >>/opt/n8n.env

# n8n AI sandbox (${dir})
N8N_INSTANCE_AI_SANDBOX_ENABLED=true
N8N_INSTANCE_AI_SANDBOX_PROVIDER=n8n-sandbox
N8N_SANDBOX_SERVICE_URL=http://127.0.0.1:8080
N8N_SANDBOX_SERVICE_API_KEY=${api_key}
EOF
  if [[ "${N8N_SEARXNG,,}" =~ ^(1|yes|true|on)$ ]]; then
    echo "N8N_INSTANCE_AI_SEARXNG_URL=http://127.0.0.1:8081" >>/opt/n8n.env
  fi
  systemctl restart n8n
  msg_ok "Set up the n8n AI sandbox"
}

msg_info "Creating Service"
cat <<EOF >/opt/n8n.env
N8N_SECURE_COOKIE=false
N8N_PORT=5678
N8N_PROTOCOL=http
N8N_HOST=${LOCAL_IP}
EOF

cat <<EOF >/etc/systemd/system/n8n.service
[Unit]
Description=n8n
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
Environment=NODE_ENV=production
EnvironmentFile=/opt/n8n.env
ExecStart=/usr/bin/env n8n start
Restart=on-failure

[Install]
WantedBy=multi-user.target
EOF
systemctl enable -q --now n8n
msg_ok "Created Service"

if [[ "${N8N_SANDBOX,,}" =~ ^(1|yes|true|on)$ ]]; then
  setup_n8n_sandbox
fi

motd_ssh
customize
cleanup_lxc
