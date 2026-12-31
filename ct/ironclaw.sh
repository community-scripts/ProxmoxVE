#!/usr/bin/env bash
_cs_boot="${COMMUNITY_SCRIPTS_CORE_DIR:-$(dirname "${BASH_SOURCE[0]}")/../../core}/core/build.func"
source "$_cs_boot" 2>/dev/null || source <(curl -fsSL "${COMMUNITY_SCRIPTS_CORE_URL:-https://raw.githubusercontent.com/community-scripts/core/main}/core/build.func")
# Copyright (c) 2021-2026 community-scripts ORG
# Author: MickLesk (CanbiZ)
# License: MIT | https://github.com/community-scripts/ProxmoxVE/raw/main/LICENSE
# Source: https://www.ironclaw.com/ | Github: https://github.com/nearai/ironclaw

APP="IronClaw"
var_tags="${var_tags:-ai;agent;security}"
var_arm64="${var_arm64:-yes}"
var_unprivileged="${var_unprivileged:-1}"
if [[ -z "${var_os:-}" ]] && command -v pveversion >/dev/null 2>&1; then
  var_os=$(msg_menu "Choose the container OS" \
    "debian" "Debian 13" \
    "alpine" "Alpine (smaller footprint)")
fi

if [[ "${var_os:-}" == "alpine" ]]; then
  var_cpu="${var_cpu:-1}"
  var_ram="${var_ram:-1024}"
  var_disk="${var_disk:-8}"
  var_version="${var_version:-3.24}"
else
  var_cpu="${var_cpu:-2}"
  var_ram="${var_ram:-2048}"
  var_disk="${var_disk:-8}"
  var_version="${var_version:-13}"
fi

header_info "$APP"
variables
color
catch_errors

update_deb_based() {
  if [[ ! -f /usr/local/bin/ironclaw ]]; then
    msg_error "No ${APP} Installation Found!"
    exit
  fi

  if ! grep -qs "serve --host" /etc/systemd/system/ironclaw.service; then
    msg_warn "IronClaw 1.x is a rewrite and cannot read the data of 0.29: chats, settings and channels start empty"
    msg_warn "Kept are the access token, LLM settings from .env and your memory files, exported to /root/ironclaw-0.29/memory"
    if ! prompt_confirm "${TAB3}Move this install to IronClaw 1.x now?" "n"; then
      msg_ok "Staying on IronClaw 0.29, run update again to move later"
      exit
    fi

    if [[ ! -f /root/ironclaw-0.29/ironclaw ]]; then
      msg_info "Exporting Memory"
      mkdir -p /root/ironclaw-0.29/memory
      chmod 700 /root/ironclaw-0.29
      while IFS= read -r doc; do
        [[ -n "$doc" && "$doc" != *..* ]] || continue
        mkdir -p "/root/ironclaw-0.29/memory/$(dirname "$doc")"
        RUST_LOG=off /usr/local/bin/ironclaw --no-onboard memory read "$doc" </dev/null >"/root/ironclaw-0.29/memory/$doc" 2>/dev/null || msg_warn "Could not export ${doc}"
      done < <(cd /tmp && sudo -u postgres sh -c "psql -d ironclaw -Atc 'SELECT DISTINCT path FROM memory_documents'")
      cp -a /usr/local/bin/ironclaw /root/ironclaw-0.29/ironclaw
      msg_ok "Exported Memory"
    fi
    systemctl stop ironclaw

    fetch_and_deploy_gh_release "ironclaw-bin" "nearai/ironclaw" "prebuild" "latest" "/usr/local/bin" \
      "ironclaw-$(uname -m)-unknown-linux-gnu.tar.gz"
    chmod +x /usr/local/bin/ironclaw

    msg_info "Setting up IronClaw 1.x"
    mkdir -p /root/.ironclaw/reborn/workspace
    chmod 700 /root/.ironclaw/reborn
    (umask 077 && { grep -E '^(LLM_[A-Z_]+|[A-Z0-9_]+_(API_KEY|BASE_URL|MODEL))=' /root/.ironclaw/.env || true; } >/root/.ironclaw/reborn/service.env)
    (umask 077 && sed -n 's/^GATEWAY_AUTH_TOKEN=//p' /root/.ironclaw/.env | tr -d '"\n' >/root/.ironclaw/reborn/webui-token)
    $STD /usr/local/bin/ironclaw onboard --no-service </dev/null
    cat <<EOF >/etc/systemd/system/ironclaw.service
[Unit]
Description=IronClaw AI Agent
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
WorkingDirectory=/root/.ironclaw/reborn/workspace
Environment=HOME=/root
EnvironmentFile=/root/.ironclaw/reborn/service.env
ExecStart=/usr/local/bin/ironclaw serve --host 0.0.0.0 --port 3000
Restart=on-failure
RestartSec=5

[Install]
WantedBy=multi-user.target
EOF
    systemctl daemon-reload
    systemctl enable -q --now ironclaw
    msg_ok "Set up IronClaw 1.x"
    msg_warn "The old binary is in /root/ironclaw-0.29, the old data stays in the PostgreSQL database 'ironclaw'"
    msg_warn "Choose a provider in the web UI or with: ironclaw onboard --no-service"
    msg_ok "Updated successfully!"
    exit
  fi

  if check_for_gh_release "ironclaw-bin" "nearai/ironclaw"; then
    msg_info "Stopping Service"
    systemctl stop ironclaw
    msg_ok "Stopped Service"

    fetch_and_deploy_gh_release "ironclaw-bin" "nearai/ironclaw" "prebuild" "latest" "/usr/local/bin" \
      "ironclaw-$(uname -m)-unknown-linux-gnu.tar.gz"
    chmod +x /usr/local/bin/ironclaw

    msg_info "Starting Service"
    systemctl start ironclaw
    msg_ok "Started Service"
    msg_ok "Updated successfully!"
  fi
}

update_alpine() {
  if [[ ! -f /usr/local/bin/ironclaw ]]; then
    msg_error "No ${APP} Installation Found!"
    exit
  fi

  if ! grep -qs "serve --host" /etc/init.d/ironclaw; then
    msg_warn "IronClaw 1.x is a rewrite and cannot read the data of 0.29: chats, settings and channels start empty"
    msg_warn "Kept are the access token, LLM settings from .env and your memory files, exported to /root/ironclaw-0.29/memory"
    if ! prompt_confirm "${TAB3}Move this install to IronClaw 1.x now?" "n"; then
      msg_ok "Staying on IronClaw 0.29, run update again to move later"
      exit
    fi

    if [[ ! -f /root/ironclaw-0.29/ironclaw ]]; then
      msg_info "Exporting Memory"
      mkdir -p /root/ironclaw-0.29/memory
      chmod 700 /root/ironclaw-0.29
      while IFS= read -r doc; do
        [[ -n "$doc" && "$doc" != *..* ]] || continue
        mkdir -p "/root/ironclaw-0.29/memory/$(dirname "$doc")"
        RUST_LOG=off /usr/local/bin/ironclaw --no-onboard memory read "$doc" </dev/null >"/root/ironclaw-0.29/memory/$doc" 2>/dev/null || msg_warn "Could not export ${doc}"
      done < <(cd /tmp && su -s /bin/sh postgres -c "psql -d ironclaw -Atc 'SELECT DISTINCT path FROM memory_documents'")
      cp -a /usr/local/bin/ironclaw /root/ironclaw-0.29/ironclaw
      msg_ok "Exported Memory"
    fi
    rc-service ironclaw stop 2>/dev/null || true

    fetch_and_deploy_gh_release "ironclaw-bin" "nearai/ironclaw" "prebuild" "latest" "/usr/local/bin" \
      "ironclaw-$(uname -m)-unknown-linux-musl.tar.gz"
    chmod +x /usr/local/bin/ironclaw

    msg_info "Setting up IronClaw 1.x"
    mkdir -p /root/.ironclaw/reborn/workspace
    chmod 700 /root/.ironclaw/reborn
    (umask 077 && { grep -E '^(LLM_[A-Z_]+|[A-Z0-9_]+_(API_KEY|BASE_URL|MODEL))=' /root/.ironclaw/.env || true; } >/root/.ironclaw/reborn/service.env)
    (umask 077 && sed -n 's/^GATEWAY_AUTH_TOKEN=//p' /root/.ironclaw/.env | tr -d '"\n' >/root/.ironclaw/reborn/webui-token)
    $STD /usr/local/bin/ironclaw onboard --no-service </dev/null
    cat <<EOF >/etc/init.d/ironclaw
#!/sbin/openrc-run

name="IronClaw"
description="IronClaw AI Agent"
supervisor="supervise-daemon"
command="/usr/local/bin/ironclaw"
command_args="serve --host 0.0.0.0 --port 3000"
output_log="/var/log/ironclaw.log"
error_log="/var/log/ironclaw.log"
directory="/root/.ironclaw/reborn/workspace"

set -a
HOME=/root
. /root/.ironclaw/reborn/service.env
set +a

depend() {
  need net
}
EOF
    rc-service ironclaw start
    msg_ok "Set up IronClaw 1.x"
    msg_warn "The old binary is in /root/ironclaw-0.29, the old data stays in the PostgreSQL database 'ironclaw'"
    msg_warn "Choose a provider in the web UI or with: ironclaw onboard --no-service"
    msg_ok "Updated successfully!"
    exit
  fi

  if check_for_gh_release "ironclaw-bin" "nearai/ironclaw"; then
    msg_info "Stopping Service"
    rc-service ironclaw stop 2>/dev/null || true
    msg_ok "Stopped Service"

    fetch_and_deploy_gh_release "ironclaw-bin" "nearai/ironclaw" "prebuild" "latest" "/usr/local/bin" \
      "ironclaw-$(uname -m)-unknown-linux-musl.tar.gz"
    chmod +x /usr/local/bin/ironclaw

    msg_info "Starting Service"
    rc-service ironclaw start
    msg_ok "Started Service"
    msg_ok "Updated successfully!"
  fi
}

function update_script() {
  header_info
  check_container_storage
  check_container_resources
  run_os_update
}

start
build_container
description

msg_ok "Completed Successfully!\n"
echo -e "${CREATING}${GN}${APP} setup has been successfully initialized!${CL}"
echo -e "${INFO}${YW} Access it using the following URL:${CL}"
echo -e "${GATEWAY}${BGN}http://${IP}:3000${CL}"
echo -e "${INFO}${YW} Log in with the token from:${CL}"
echo -e "${TAB}${TAB}${BGN}/root/.ironclaw/gateway.creds${CL}"
echo -e "${INFO}${YW} Choose an LLM provider in the web UI, or in the container with:${CL}"
echo -e "${TAB}${TAB}${BGN}ironclaw onboard --no-service${CL}"
