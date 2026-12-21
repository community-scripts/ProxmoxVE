#!/usr/bin/env bash
_cs_boot="${COMMUNITY_SCRIPTS_CORE_DIR:-$(dirname "${BASH_SOURCE[0]}")/../../core}/core/build.func"
source "$_cs_boot" 2>/dev/null || source <(curl -fsSL "${COMMUNITY_SCRIPTS_CORE_URL:-https://raw.githubusercontent.com/community-scripts/core/main}/core/build.func")
# Copyright (c) 2021-2026 tteck | community-scripts ORG
# Author: havardthom | Co-Author: MickLesk (CanbiZ)
# License: MIT | https://github.com/community-scripts/ProxmoxVE/raw/main/LICENSE
# Source: https://ollama.com/ | Github: https://github.com/ollama/ollama

APP="Ollama"
var_tags="${var_tags:-ai}"
var_cpu="${var_cpu:-4}"
var_ram="${var_ram:-4096}"
var_disk="${var_disk:-40}"
var_os="${var_os:-ubuntu}"
var_version="${var_version:-24.04}"
var_arm64="${var_arm64:-yes}"
var_gpu="${var_gpu:-yes}"

header_info "$APP"
variables
color
catch_errors

function update_script() {
  header_info
  check_container_storage
  check_container_resources
  if [[ ! -d /usr/local/lib/ollama ]]; then
    msg_error "No Ollama Installation Found!"
    exit
  fi

  [[ -f /root/.ollama ]] && rm -f /root/.ollama

  if check_for_gh_release "ollama-com" "ollama/ollama"; then
    ensure_dependencies zstd
    OLLAMA_INSTALL_DIR="/usr/local/lib/ollama"
    OLLAMA_STAGING_DIR="${OLLAMA_INSTALL_DIR}.new"
    rm -rf "$OLLAMA_STAGING_DIR"
    mkdir -p "$OLLAMA_STAGING_DIR"
    if ! fetch_and_deploy_gh_release "ollama-com" "ollama/ollama" "prebuild" "latest" "$OLLAMA_STAGING_DIR" "ollama-linux-$(arch_resolve).tar.zst"; then
      rm -rf "$OLLAMA_STAGING_DIR"
      msg_error "Download or deployment failed – check network connectivity and GitHub API availability (installed Ollama left unchanged)"
      exit 250
    fi
    # If /dev/kfd exists assume an AMD GPU is installed, and install ROCm suport for Ollama
    # FORCE_UPDATE: the staging dir is always fresh, but fetch_and_deploy_gh_release skips
    # ROCm if ~/.ollama-rocm-com already holds the latest version, which would leave ROCm out
    if [[ -e /dev/kfd ]]; then
      if ! FORCE_UPDATE=1 fetch_and_deploy_gh_release "ollama-rocm-com" "ollama/ollama" "prebuild" "latest" "$OLLAMA_STAGING_DIR/lib" "ollama-linux-amd64-rocm.tar.zst"; then
        rm -rf "$OLLAMA_STAGING_DIR"
        msg_error "Download or deployment of Ollama ROCm support failed – check network connectivity and GitHub API availability (installed Ollama left unchanged)"
        exit 250
      fi
    fi

    msg_info "Stopping Services"
    systemctl stop ollama
    msg_ok "Services Stopped"

    rm -rf "${OLLAMA_INSTALL_DIR}.old"
    mv "$OLLAMA_INSTALL_DIR" "${OLLAMA_INSTALL_DIR}.old"
    mv "$OLLAMA_STAGING_DIR" "$OLLAMA_INSTALL_DIR"
    ln -sf "$OLLAMA_INSTALL_DIR/bin/ollama" /usr/local/bin/ollama
    rm -rf "${OLLAMA_INSTALL_DIR}.old"
    msg_ok "Updated Ollama"

    msg_info "Starting Services"
    systemctl start ollama
    msg_ok "Started Services"
    msg_ok "Updated successfully!"
  fi
  exit
}

start
build_container
description

msg_ok "Completed successfully!\n"
echo -e "${CREATING}${GN}${APP} setup has been successfully initialized!${CL}"
echo -e "${INFO}${YW}Access it using the following URL:${CL}"
echo -e "${GATEWAY}${BGN}http://${IP}:11434${CL}"
