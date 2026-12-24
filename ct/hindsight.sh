#!/usr/bin/env bash
_cs_boot="${COMMUNITY_SCRIPTS_CORE_DIR:-$(dirname "${BASH_SOURCE[0]}")/../../core}/core/build.func"
source "$_cs_boot" 2>/dev/null || source <(curl -fsSL "${COMMUNITY_SCRIPTS_CORE_URL:-https://raw.githubusercontent.com/community-scripts/core/main}/core/build.func")
# Copyright (c) 2021-2026 community-scripts ORG
# Author: andy-vdg
# License: MIT | https://github.com/community-scripts/ProxmoxVE/raw/main/LICENSE
# Source: https://hindsight.vectorize.io/ | Github: https://github.com/vectorize-io/hindsight

APP="Hindsight"
var_tags="${var_tags:-ai;memory;mcp}"
var_cpu="${var_cpu:-2}"
var_ram="${var_ram:-3072}"
var_disk="${var_disk:-12}"
var_os="${var_os:-debian}"
var_version="${var_version:-13}"
#var_arm64="${var_arm64:-no}" # unset = ask the user; set yes/no only when verified
var_unprivileged="${var_unprivileged:-1}"

export var_llm_provider="${var_llm_provider:-}"
export var_llm_api_key="${var_llm_api_key:-}"
export var_llm_model="${var_llm_model:-}"
export var_llm_base_url="${var_llm_base_url:-}"

header_info "$APP"
variables
color
catch_errors

function update_script() {
  header_info
  check_container_storage
  check_container_resources

  if [[ ! -d /opt/hindsight ]]; then
    msg_error "No Hindsight Installation Found!"
    exit
  fi

  if [[ ! -f /etc/systemd/system/hindsight-control-plane.service ]]; then
    NODE_VERSION="24" setup_nodejs
    msg_info "Adding Control Plane"
    rm -rf /opt/hindsight-control-plane
    mkdir -p /opt/hindsight-control-plane
    $STD npm pack "@vectorize-io/hindsight-control-plane@$(cat ~/.hindsight)" --pack-destination /tmp
    tar -xzf /tmp/vectorize-io-hindsight-control-plane-*.tgz -C /opt/hindsight-control-plane --strip-components=1
    rm -f /tmp/vectorize-io-hindsight-control-plane-*.tgz
    CP_ACCESS_KEY=$(random_password 24)
    cat <<EOF >>/opt/hindsight.env
HINDSIGHT_CP_DATAPLANE_API_URL=http://127.0.0.1:8888
HINDSIGHT_CP_DATAPLANE_API_KEY=$(grep -oP '^HINDSIGHT_API_TENANT_API_KEY=\K.*' /opt/hindsight.env)
HINDSIGHT_CP_ACCESS_KEY=${CP_ACCESS_KEY}
EOF
    cat <<EOF >>~/hindsight.creds
Control Plane Access Key: ${CP_ACCESS_KEY}
EOF
    cat <<EOF >/etc/systemd/system/hindsight-control-plane.service
[Unit]
Description=Hindsight Control Plane
Wants=network-online.target hindsight.service
After=network-online.target hindsight.service

[Service]
Type=simple
User=root
WorkingDirectory=/opt/hindsight-control-plane
EnvironmentFile=/opt/hindsight.env
Environment=PORT=9999
Environment=HOSTNAME=0.0.0.0
ExecStart=/usr/bin/node /opt/hindsight-control-plane/bin/cli.js
Restart=on-failure
RestartSec=10

[Install]
WantedBy=multi-user.target
EOF
    systemctl enable -q --now hindsight-control-plane
    msg_ok "Added Control Plane"
  fi

  if check_for_gh_release "hindsight" "vectorize-io/hindsight"; then
    msg_info "Stopping Services"
    systemctl stop hindsight-control-plane hindsight
    msg_ok "Stopped Services"

    CLEAN_INSTALL=1 fetch_and_deploy_gh_release "hindsight" "vectorize-io/hindsight" "tarball"
    PYTHON_VERSION="3.11" UV_PROJECT_DIR="/opt/hindsight" setup_uv

    msg_info "Updating Python Environment"
    cd /opt/hindsight
    $STD uv sync --locked --package hindsight-api-slim --extra local-ml
    HOME=/opt/hindsight_data $STD /opt/hindsight/.venv/bin/python -c "from sentence_transformers import SentenceTransformer, CrossEncoder; from hindsight_api.config import DEFAULT_EMBEDDINGS_LOCAL_MODEL as E, DEFAULT_RERANKER_LOCAL_MODEL as R; SentenceTransformer(E); CrossEncoder(R)"
    if ! grep -q '^HF_HUB_OFFLINE=' /opt/hindsight.env; then
      cat <<EOF >>/opt/hindsight.env
HF_HUB_OFFLINE=1
EOF
    fi
    msg_ok "Updated Python Environment"

    NODE_VERSION="24" setup_nodejs
    msg_info "Updating Control Plane"
    rm -rf /opt/hindsight-control-plane
    mkdir -p /opt/hindsight-control-plane
    $STD npm pack "@vectorize-io/hindsight-control-plane@$(cat ~/.hindsight)" --pack-destination /tmp
    tar -xzf /tmp/vectorize-io-hindsight-control-plane-*.tgz -C /opt/hindsight-control-plane --strip-components=1
    rm -f /tmp/vectorize-io-hindsight-control-plane-*.tgz
    msg_ok "Updated Control Plane"

    msg_info "Starting Services"
    systemctl start hindsight hindsight-control-plane
    msg_ok "Started Services"
    msg_ok "Updated successfully!"
  fi
  exit
}

start
build_container
description

msg_ok "Completed Successfully!\n"
echo -e "${CREATING}${GN}${APP} setup has been successfully initialized!${CL}"
echo -e "${INFO}${YW}Access the Control Plane using the following URL:${CL}"
echo -e "${GATEWAY}${BGN}http://${IP}:9999${CL}"
echo -e "${INFO}${YW}API and its interactive docs:${CL} ${BGN}http://${IP}:8888/docs${CL}"
echo -e "${INFO}${YW}Access key and API key: ~/hindsight.creds (inside the container)${CL}"
