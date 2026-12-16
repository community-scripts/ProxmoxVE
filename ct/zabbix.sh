#!/usr/bin/env bash
_cs_boot="${COMMUNITY_SCRIPTS_CORE_DIR:-$(dirname "${BASH_SOURCE[0]}")/../../core}/core/build.func"
source "$_cs_boot" 2>/dev/null || source <(curl -fsSL "${COMMUNITY_SCRIPTS_CORE_URL:-https://raw.githubusercontent.com/community-scripts/core/main}/core/build.func")
# Copyright (c) 2021-2026 community-scripts ORG
# Author: MickLesk (CanbiZ)
# License: MIT | https://github.com/community-scripts/ProxmoxVE/raw/main/LICENSE
# Source: https://www.zabbix.com/

APP="Zabbix"
var_tags="${var_tags:-monitoring}"
var_cpu="${var_cpu:-2}"
var_ram="${var_ram:-4096}"
var_disk="${var_disk:-6}"
var_os="${var_os:-debian}"
var_version="${var_version:-13}"
var_arm64="${var_arm64:-yes}"
var_unprivileged="${var_unprivileged:-1}"

header_info "$APP"
variables
color
catch_errors

function update_script() {
  header_info
  check_container_storage
  check_container_resources

  if [[ ! -f /etc/zabbix/zabbix_server.conf ]]; then
    msg_error "No ${APP} Installation Found!"
    exit
  fi

  . /etc/os-release
  if [ "$VERSION_CODENAME" != "trixie" ]; then
    msg_error "Unsupported Debian version: $VERSION_CODENAME – please upgrade to Debian 13 (Trixie) before updating Zabbix."
    exit
  fi

  if systemctl cat zabbix-agent2.service &>/dev/null; then
    AGENT_SERVICE="zabbix-agent2"
  elif systemctl cat zabbix-agent.service &>/dev/null; then
    AGENT_SERVICE="zabbix-agent"
  else
    AGENT_SERVICE=""
    msg_warn "No Zabbix Agent service found, skipping agent actions"
  fi

  ZABBIX_SERIES="$(dpkg-query -W -f='${Version}' zabbix-release 2>/dev/null || true)"
  ZABBIX_SERIES="${ZABBIX_SERIES#*:}"
  ZABBIX_SERIES="${ZABBIX_SERIES%%[!0-9.]*}"
  ZABBIX_CHOICE="${var_zabbix_version:-}"
  if [[ -z "$ZABBIX_CHOICE" ]] && is_unattended; then
    if [[ ! "$ZABBIX_SERIES" =~ ^[0-9]+\.[0-9]+$ ]]; then
      msg_warn "Could not detect the installed Zabbix series - skipping update, set var_zabbix_version or run it interactively"
      exit 75
    fi
    ZABBIX_VERSION="$ZABBIX_SERIES"
    msg_warn "Unattended update: staying on Zabbix ${ZABBIX_VERSION}"
  else
    [[ -n "$ZABBIX_CHOICE" ]] || read -rp "Choose Zabbix version [1] 7.0 LTS  [2] 7.4  [3] 8.0 LTS  [4] Latest available (default: ${ZABBIX_SERIES:-8.0}): " ZABBIX_CHOICE
    ZABBIX_CHOICE=${ZABBIX_CHOICE:-${ZABBIX_SERIES:-8.0}}
    case "$ZABBIX_CHOICE" in
    1 | 7.0) ZABBIX_VERSION="7.0" ;;
    2 | 7.4) ZABBIX_VERSION="7.4" ;;
    3 | 8.0) ZABBIX_VERSION="8.0" ;;
    4 | latest) ZABBIX_VERSION=$(curl -fsSL https://repo.zabbix.com/zabbix/ |
      grep -oP '(?<=href=")[0-9]+\.[0-9]+(?=/")' | sort -V | tail -n1) ;;
    *)
      ZABBIX_VERSION="8.0"
      echo "Invalid choice. Defaulting to 8.0."
      ;;
    esac
  fi

  msg_info "Stopping Services"
  systemctl stop zabbix-server
  [[ -n "$AGENT_SERVICE" ]] && systemctl stop "$AGENT_SERVICE"
  msg_ok "Stopped Services"

  msg_info "Updating Zabbix to $ZABBIX_VERSION"
  mkdir -p /opt/zabbix-backup/
  cp /etc/zabbix/zabbix_server.conf /opt/zabbix-backup/
  cp /etc/apache2/conf-enabled/zabbix.conf /opt/zabbix-backup/
  cp -R /usr/share/zabbix/ /opt/zabbix-backup/

  rm -Rf /etc/apt/sources.list.d/zabbix.list
  cd /tmp

  ZABBIX_REPO_DIR="debian"
  [[ "$ZABBIX_VERSION" == "7.0" && "$(arch_resolve)" == "arm64" ]] && ZABBIX_REPO_DIR="debian-arm64"
  if [[ "$ZABBIX_VERSION" == "7.0" ]]; then
    ZABBIX_DEB_URL="https://repo.zabbix.com/zabbix/${ZABBIX_VERSION}/${ZABBIX_REPO_DIR}/pool/main/z/zabbix-release/zabbix-release_latest_${ZABBIX_VERSION}+debian13_all.deb"
    ZABBIX_DEB_FILE="zabbix-release_latest_${ZABBIX_VERSION}+debian13_all.deb"
  else
    ZABBIX_DEB_URL="https://repo.zabbix.com/zabbix/${ZABBIX_VERSION}/release/debian/pool/main/z/zabbix-release/zabbix-release_latest+debian13_all.deb"
    ZABBIX_DEB_FILE="zabbix-release_latest+debian13_all.deb"
  fi

  curl -fsSL "$ZABBIX_DEB_URL" -o /tmp/"$ZABBIX_DEB_FILE"
  $STD dpkg -i /tmp/"$ZABBIX_DEB_FILE"
  rm -rf /tmp/zabbix-release_*.deb
  apt_update_safe

  $STD apt install --only-upgrade -y -o Dpkg::Options::=--force-confold zabbix-server-pgsql zabbix-frontend-php php8.4-pgsql

  if [[ "$AGENT_SERVICE" == "zabbix-agent2" ]]; then
    $STD apt install --only-upgrade -y -o Dpkg::Options::=--force-confold zabbix-agent2 zabbix-agent2-plugin-postgresql
    if [ -f /etc/zabbix/zabbix_agent2.d/plugins.d/nvidia.conf ]; then
      sed -i 's|^Plugins.NVIDIA.System.Path=.*|# Plugins.NVIDIA.System.Path=/usr/libexec/zabbix/zabbix-agent2-plugin-nvidia-gpu|' \
        /etc/zabbix/zabbix_agent2.d/plugins.d/nvidia.conf
    fi
  elif [[ "$AGENT_SERVICE" == "zabbix-agent" ]]; then
    $STD apt install --only-upgrade -y -o Dpkg::Options::=--force-confold zabbix-agent
  fi

  if command -v fping >/dev/null 2>&1; then
    FPING_PATH=$(command -v fping)
    sed -i "s|^#\?FpingLocation=.*|FpingLocation=$FPING_PATH|" /etc/zabbix/zabbix_server.conf
  fi
  if command -v fping6 >/dev/null 2>&1; then
    FPING6_PATH=$(command -v fping6)
    sed -i "s|^#\?Fping6Location=.*|Fping6Location=$FPING6_PATH|" /etc/zabbix/zabbix_server.conf
  fi
  msg_ok "Updated Zabbix"

  msg_info "Starting Services"
  systemctl start zabbix-server
  [[ -n "$AGENT_SERVICE" ]] && systemctl start "$AGENT_SERVICE"
  systemctl restart apache2
  msg_ok "Started Services"
  msg_ok "Updated successfully!"
  exit
}

start
build_container
description

msg_ok "Completed successfully!\n"
echo -e "${CREATING}${GN}${APP} setup has been successfully initialized!${CL}"
echo -e "${INFO}${YW}Access it using the following URL:${CL}"
echo -e "${GATEWAY}${BGN}http://${IP}/zabbix${CL}"
