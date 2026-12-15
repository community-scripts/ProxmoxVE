#!/usr/bin/env bash
_cs_boot="${COMMUNITY_SCRIPTS_CORE_DIR:-$(dirname "${BASH_SOURCE[0]}")/../../core}/core/build.func"
source "$_cs_boot" 2>/dev/null || source <(curl -fsSL "${COMMUNITY_SCRIPTS_CORE_URL:-https://raw.githubusercontent.com/community-scripts/core/main}/core/build.func")
# Copyright (c) 2021-2026 tteck
# Author: tteck (tteckster)
# License: MIT | https://github.com/community-scripts/ProxmoxVE/raw/main/LICENSE
# Source: https://n8n.io/ | Github: https://github.com/n8n-io/n8n

APP="n8n"

# Optional AI sandbox for n8n's AI assistant (Instance AI), off by default. It
# runs in Docker inside the container, so it needs nesting and more room.
# var_n8n_sandbox=yes installs it, var_n8n_searxng=yes adds a SearXNG web search.
export var_n8n_sandbox="${var_n8n_sandbox:-no}"
export var_n8n_searxng="${var_n8n_searxng:-no}"
N8N_SEARXNG="$var_n8n_searxng"
if [[ "${var_n8n_sandbox,,}" =~ ^(1|yes|true|on)$ ]]; then
  var_nesting="${var_nesting:-1}"
  var_keyctl="${var_keyctl:-1}"
  n8n_default_ram=4096
  n8n_default_disk=20
fi

var_tags="${var_tags:-automation}"
var_cpu="${var_cpu:-2}"
var_ram="${var_ram:-${n8n_default_ram:-2048}}"
var_disk="${var_disk:-${n8n_default_disk:-10}}"
var_os="${var_os:-debian}"
var_version="${var_version:-13}"
var_arm64="${var_arm64:-yes}"
var_unprivileged="${var_unprivileged:-1}"

# The n8nio/n8n image tag to follow: "latest" is n8n's current stable release.
# var_n8n_image_tag set to a version (e.g. 3.3.0) pins that release,
# prereleases included.
N8N_IMAGE_TAG="${var_n8n_image_tag:-latest}"
# Moving from 2.x to 3.x cannot be undone, so the update asks first. Unattended,
# var_force_breaking_update=yes answers yes; anything else keeps 2.x.
N8N_FORCE_MAJOR="${var_force_breaking_update:-no}"

header_info "$APP"
variables
color
catch_errors

function update_script() {
  header_info
  check_container_storage
  check_container_resources
  if [[ ! -f /etc/systemd/system/n8n.service ]]; then
    msg_error "No ${APP} Installation Found!"
    exit
  fi

  if [ ! -f /opt/n8n.env ]; then
    sed -i 's|^Environment="N8N_SECURE_COOKIE=false"$|EnvironmentFile=/opt/n8n.env|' /etc/systemd/system/n8n.service
    mkdir -p /opt
    cat <<EOF >/opt/n8n.env
N8N_SECURE_COOKIE=false
N8N_PORT=5678
N8N_PROTOCOL=http
N8N_HOST=$LOCAL_IP
EOF
    systemctl daemon-reload
  fi

  # The optional AI sandbox (var_n8n_sandbox) is a Docker stack: pull its images.
  if [[ -f /opt/stacks/n8n-sandbox/compose.yml ]]; then
    msg_info "Updating the n8n AI sandbox"
    (cd /opt/stacks/n8n-sandbox && $STD docker compose pull && $STD docker compose up -d --remove-orphans)
    msg_ok "Updated the n8n AI sandbox"
  fi

  ensure_dependencies jq
  if ! command -v skopeo >/dev/null 2>&1 &&
    ! $STD apt install -y --no-install-recommends skopeo; then
    msg_error "Could not install skopeo, which n8n needs for its updates. n8n was not updated."
    exit 105
  fi

  # n8n 3.x is no longer published to npm, only as a Docker image. 2.x still
  # updates through npm; 3.x comes from the image (see fetch_n8n_image).
  msg_info "Checking the latest n8n release"
  local target
  target="$(skopeo inspect --override-os linux --override-arch "$(arch_resolve amd64 arm64)" "docker://docker.io/n8nio/n8n:${N8N_IMAGE_TAG}" 2>/dev/null |
    jq -r '.Labels["org.opencontainers.image.version"] // empty')" || true
  if [[ ! "$target" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
    msg_error "Could not read the n8n version of n8nio/n8n:${N8N_IMAGE_TAG}. n8n was not updated."
    exit 115
  fi
  msg_ok "Latest n8n release is ${target}"

  local current="" want_sandbox=no
  if [[ -f /opt/n8n/package.json ]]; then
    current="$(cat ~/.n8n-version 2>/dev/null)" || true
    [[ -n "$current" ]] || current="$(jq -r '.version // empty' /opt/n8n/package.json)"
    if [[ "$current" == "$target" ]]; then
      msg_ok "n8n is already at ${target}"
      exit
    fi
    if ((${target%%.*} < 3)); then
      msg_warn "n8n ${current} cannot go back to ${target}; nothing was changed."
      exit
    fi
  else
    if ((${target%%.*} < 3)); then
      update_n8n_npm
      exit
    fi
    local npm_root
    npm_root="$(npm root -g 2>/dev/null)" || true
    [[ -n "$npm_root" && -f "${npm_root}/n8n/package.json" ]] && current="$(jq -r '.version // empty' "${npm_root}/n8n/package.json")"
    echo
    msg_warn "n8n ${target} is out. From 3.0 on, n8n is not published to npm any more."
    echo -e "${TAB}This update moves n8n ${current:-2.x} to ${target}, unpacked from the official Docker image."
    echo -e "${TAB}There is no way back to 2.x afterwards. 3.0 removes legacy nodes (Function, Cron,"
    echo -e "${TAB}Interval, Read/Write Binary File, ...). Check Settings > Migration Report in n8n first."
    echo -e "${TAB}The SQLite data in /.n8n is backed up first; an external database is not."
    echo -e "${TAB}Declining keeps n8n on 2.x, which gets security fixes for 12 months after 3.x."
    echo
    if [[ ! "${N8N_FORCE_MAJOR,,}" =~ ^(1|yes|true|on)$ ]] && ! prompt_confirm "Upgrade n8n to ${target}?" "n" 300; then
      msg_warn "Staying on n8n 2.x"
      update_n8n_npm
      exit
    fi
    # Asked once, here, since the move to 3.x is the one time this update asks anything.
    # Unattended runs (var_force_breaking_update=yes) only follow var_n8n_sandbox.
    if [[ ! -f /opt/stacks/n8n-sandbox/compose.yml ]]; then
      if [[ "${var_n8n_sandbox,,}" =~ ^(1|yes|true|on)$ ]]; then
        want_sandbox=yes
      elif [[ ! "${N8N_FORCE_MAJOR,,}" =~ ^(1|yes|true|on)$ ]] &&
        prompt_confirm "Also set up n8n's AI sandbox (needs Docker and nesting, about 2 GB)?" "n" 300; then
        want_sandbox=yes
        [[ "${N8N_SEARXNG,,}" =~ ^(1|yes|true|on)$ ]] ||
          ! prompt_confirm "Add a SearXNG web search for it?" "n" 300 || N8N_SEARXNG=yes
      fi
    fi
  fi

  fetch_n8n_image "$target"

  msg_info "Stopping n8n"
  systemctl stop n8n
  msg_ok "Stopped n8n"

  if [[ ! -f /opt/n8n/package.json ]]; then
    # The unit sets no HOME, so n8n (2.x and 3.x alike) keeps its data in
    # <working directory>/.n8n, i.e. /.n8n, unless N8N_USER_FOLDER says otherwise.
    local data_parent backup
    data_parent="$(sed -n 's/^N8N_USER_FOLDER=//p' /opt/n8n.env | tail -n1)"
    data_parent="${data_parent:-/}"
    if [[ -d "${data_parent}/.n8n" ]]; then
      msg_info "Backing up n8n data"
      backup="/root/n8n-backup-${current:-2.x}-$(date +%Y%m%d-%H%M%S).tar.gz"
      tar -czf "$backup" -C "$data_parent" .n8n
      msg_ok "Backed up n8n data to ${backup}"
    fi
    msg_info "Removing the npm install of n8n"
    $STD npm uninstall -g n8n || true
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
    systemctl daemon-reload
    msg_ok "Removed the npm install of n8n"
  fi

  NODE_VERSION="$N8N_NODE_MAJOR" setup_nodejs
  install_n8n_image "$target"

  # Patch an optional oidc_hook, that may exist: https://github.com/cweagans/n8n-oidc/ 
  if grep -qs '/usr/lib/node_modules/n8n' /opt/n8n_oidc_hook.js; then
    sed -i 's#/usr/lib/node_modules/n8n#/opt/n8n#g' /opt/n8n_oidc_hook.js
  fi

  msg_info "Starting n8n"
  systemctl start n8n
  msg_ok "Started n8n"
  [[ "$want_sandbox" == "yes" ]] && setup_n8n_sandbox
  msg_ok "Updated successfully!"
  exit
}

# n8n 2.x: the npm package, as before.
function update_n8n_npm() {
  ensure_dependencies build-essential python3-setuptools graphicsmagick
  NODE_VERSION="24" setup_nodejs

  local installed latest
  installed="$(jq -r '.version // empty' "$(npm root -g)/n8n/package.json" 2>/dev/null)" || true
  latest="$(npm view n8n@latest version 2>/dev/null)" || true
  if [[ -n "$latest" && "$installed" == "$latest" ]]; then
    msg_ok "n8n is already at ${latest}"
    return 0
  fi

  msg_info "Updating n8n"
  # n8n-nodes-base 2.46.0 pins both @napi-rs/canvas musl binaries as hard
  # dependencies, which no os/cpu/libc combination can satisfy. Drop --force
  # once upstream makes them optional again.
  $STD npm install -g n8n@latest --force
  systemctl restart n8n
  msg_ok "Updated n8n"
  msg_ok "Updated successfully!"
}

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

# Same as in install/n8n-install.sh (the update runs without it): n8n's AI sandbox is only published as Docker images: an API service, plus a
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

function install_n8n_image() {
  local version="$1"
  msg_info "Installing n8n ${version}"
  # The runtime libraries the n8n base image adds on top of Node.js.
  ensure_dependencies git openssh-client tzdata ca-certificates graphicsmagick \
    libaio1t64 libsasl2-2 libssl3t64 liblz4-1 libzstd1 libxxhash0 zlib1g
  rm -rf /opt/n8n
  mv "${N8N_BUNDLE}/usr/local/lib/node_modules/n8n" /opt/n8n
  if [[ -d "${N8N_BUNDLE}/usr/share/fonts/truetype/msttcorefonts" ]]; then
    mkdir -p /usr/share/fonts/truetype
    rm -rf /usr/share/fonts/truetype/msttcorefonts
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
  if ! /usr/local/bin/n8n --version 2>/dev/null | grep -qxF "$version"; then
    msg_error "n8n ${version} does not start in this container."
    exit 1
  fi
  echo "$version" >~/.n8n-version
  msg_ok "Installed n8n ${version}"
}

start
build_container
description

msg_ok "Completed successfully!\n"
echo -e "${CREATING}${GN}${APP} setup has been successfully initialized!${CL}"
echo -e "${INFO}${YW}Access it using the following URL:${CL}"
echo -e "${GATEWAY}${BGN}http://${IP}:5678${CL}"
