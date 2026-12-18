#!/usr/bin/env bash
_cs_boot="${COMMUNITY_SCRIPTS_CORE_DIR:-$(dirname "${BASH_SOURCE[0]}")/../../core}/core/build.func"
source "$_cs_boot" 2>/dev/null || source <(curl -fsSL "${COMMUNITY_SCRIPTS_CORE_URL:-https://raw.githubusercontent.com/community-scripts/core/main}/core/build.func")
# Copyright (c) 2021-2026 community-scripts ORG
# Author: MrNRod
# License: MIT | https://github.com/community-scripts/ProxmoxVE/raw/main/LICENSE
# Source: https://aiostreams.org/ | Github: https://github.com/Viren070/AIOStreams

APP="AIOStreams"
var_tags="${var_tags:-media;streaming;stremio}"
var_cpu="${var_cpu:-2}"
var_ram="${var_ram:-2048}"
var_disk="${var_disk:-8}"
var_os="${var_os:-debian}"
var_version="${var_version:-13}"
#var_arm64="${var_arm64:-no}" # unset = ask the user; set yes/no only when verified
var_unprivileged="${var_unprivileged:-1}"

header_info "$APP"
variables
color
catch_errors

function update_script() {
  header_info
  check_container_storage
  check_container_resources

  if [[ ! -d /opt/aiostreams ]]; then
    msg_error "No ${APP} Installation Found!"
    exit
  fi

  local app_updated=0
  if check_for_gh_release "aiostreams" "Viren070/AIOStreams" "" "" "v"; then
    app_updated=1
    msg_info "Stopping Service"
    systemctl stop aiostreams
    msg_ok "Stopped Service"

    CLEAN_INSTALL=1 fetch_and_deploy_gh_release "aiostreams" "Viren070/AIOStreams" "tarball" "latest" "" "" "v"
    AIOSTREAMS_TAG="$CHECK_UPDATE_RELEASE"

    PNPM_VERSION=$(sed -n 's/.*"packageManager": "pnpm@\([^"+]*\).*/\1/p' /opt/aiostreams/package.json)
    NODE_VERSION="24" NODE_MODULE="pnpm@${PNPM_VERSION:-11.0.8}" setup_nodejs

    msg_info "Building Application (Patience)"
    cd /opt/aiostreams
    export NODE_OPTIONS="--max-old-space-size=3072"
    $STD pnpm install --frozen-lockfile
    $STD pnpm run build
    unset NODE_OPTIONS
    cp -r /opt/aiostreams/packages/server/src/static /opt/aiostreams/packages/server/dist/static
    msg_ok "Built Application"

    msg_info "Generating Version Metadata"
    mkdir -p /opt/aiostreams/resources
    AIOSTREAMS_VERSION=$(jq -r '.version' /opt/aiostreams/package.json)
    AIOSTREAMS_DESC=$(jq -r '.description' /opt/aiostreams/package.json)
    AIOSTREAMS_COMMIT_INFO=$(curl -fsSL "https://api.github.com/repos/Viren070/AIOStreams/commits/${AIOSTREAMS_TAG}" 2>/dev/null || true)
    AIOSTREAMS_COMMIT=$(jq -r '.sha[0:8] // empty' <<<"${AIOSTREAMS_COMMIT_INFO}")
    AIOSTREAMS_COMMIT_TIME=$(jq -r '.commit.committer.date // empty' <<<"${AIOSTREAMS_COMMIT_INFO}")
    cat <<EOF >/opt/aiostreams/resources/metadata.json
{
  "version": "${AIOSTREAMS_VERSION}",
  "description": $(jq -Rn --arg d "${AIOSTREAMS_DESC}" '$d'),
  "tag": "${AIOSTREAMS_TAG}",
  "channel": "stable",
  "commitHash": "${AIOSTREAMS_COMMIT:-unknown}",
  "buildTime": "$(date -u +%Y-%m-%dT%H:%M:%S.000Z)",
  "commitTime": "${AIOSTREAMS_COMMIT_TIME:-$(date -u +%Y-%m-%dT%H:%M:%S.000Z)}"
}
EOF
    msg_ok "Generated Version Metadata"
  fi

  helpers_changed=0
  ENGINE_VERSION=$(sed -n 's/^ARG ENGINE_VERSION=//p' /opt/aiostreams/Dockerfile)
  if [[ -n "$ENGINE_VERSION" ]]; then
    engine_before=$(cat ~/.aiostreams-engine 2>/dev/null || true)
    engine_present=0
    [[ -x /usr/local/bin/aiostreams-engine ]] && engine_present=1
    [[ "$engine_present" == "1" ]] || rm -f ~/.aiostreams-engine
    fetch_and_deploy_gh_release "aiostreams-engine" "AIOStreams/engine" "prebuild" "$ENGINE_VERSION" "/usr/local/bin" "aiostreams-engine-linux-$(arch_resolve amd64 arm64).tar.gz"
    chmod +x /usr/local/bin/aiostreams-engine
    if [[ "$engine_present" != "1" || "$(cat ~/.aiostreams-engine 2>/dev/null)" != "$engine_before" ]]; then
      helpers_changed=1
    fi
  fi

  IMPERSONATE_VERSION=$(sed -n 's/^ARG IMPERSONATE_VERSION=//p' /opt/aiostreams/Dockerfile)
  if [[ -n "$IMPERSONATE_VERSION" ]]; then
    impersonate_before=$(cat ~/.impersonate 2>/dev/null || true)
    fetch_and_deploy_gh_tag "impersonate" "AIOStreams/impersonate" "$IMPERSONATE_VERSION" "/opt/impersonate"
    if [[ ! -x /usr/local/bin/impersonate || "$(cat ~/.impersonate 2>/dev/null)" != "$impersonate_before" ]]; then
      GO_VERSION=$(sed -n 's/.*golang:\([0-9][0-9.]*\).*/\1/p' /opt/aiostreams/Dockerfile) setup_go
      msg_info "Building impersonate"
      cd /opt/impersonate
      CGO_ENABLED=0 $STD go build -trimpath -ldflags="-s -w" -o /usr/local/bin/impersonate ./cmd/impersonate
      $STD go clean -cache -modcache
      msg_ok "Built impersonate"
      helpers_changed=1
    fi
  fi

  ensure_dependencies ffmpeg

  if [[ "$app_updated" == "1" ]]; then
    msg_info "Starting Service"
    systemctl start aiostreams
    msg_ok "Started Service"
    msg_ok "Updated successfully!"
  elif [[ "$helpers_changed" == "1" ]] && systemctl is-active --quiet aiostreams; then
    msg_info "Restarting Service"
    systemctl restart aiostreams
    msg_ok "Restarted Service"
  fi
  exit
}

start
build_container
description

msg_ok "Completed Successfully!\n"
echo -e "${CREATING}${GN}${APP} setup has been successfully initialized!${CL}"
echo -e "${INFO}${YW} Access it using the following URL:${CL}"
echo -e "${TAB}${GATEWAY}${BGN}http://${IP}:3000${CL}"
echo -e "${INFO}${YW} No authentication is enabled by default.${CL}"
echo -e "${INFO}${YW} Set AIOSTREAMS_AUTH in /opt/aiostreams_data/.env to secure the dashboard.${CL}"
