#!/usr/bin/env bash
_cs_boot="${COMMUNITY_SCRIPTS_CORE_DIR:-$(dirname "${BASH_SOURCE[0]}")/../../core}/core/build.func"
source "$_cs_boot" 2>/dev/null || source <(curl -fsSL "${COMMUNITY_SCRIPTS_CORE_URL:-https://raw.githubusercontent.com/community-scripts/core/main}/core/build.func")
# Copyright (c) 2021-2026 community-scripts ORG
# Author: Slaviša Arežina (tremor021)
# License: MIT | https://github.com/community-scripts/ProxmoxVE/raw/main/LICENSE
# Source: https://www.drawio.com/ | Github: https://github.com/jgraph/drawio

APP="DrawIO"
var_tags="${var_tags:-diagrams}"
var_cpu="${var_cpu:-1}"
var_ram="${var_ram:-1024}"
var_disk="${var_disk:-4}"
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
  if [[ ! -d /opt/drawio/server && ! -f /var/lib/tomcat11/webapps/draw.war ]]; then
    msg_error "No ${APP} Installation Found!"
    exit
  fi

  if check_for_gh_release "drawio" "jgraph/drawio"; then
    msg_info "Updating Debian LXC"
    apt_update_safe
    $STD apt upgrade -y
    msg_ok "Updated Debian LXC"

    fetch_and_deploy_gh_release "drawio" "jgraph/drawio" "tarball" "latest" "/opt/drawio-src"
    fetch_and_deploy_gh_release "workerd" "cloudflare/workerd" "singlefile" "v$(jq -r '.dependencies.workerd' /opt/drawio-src/src/main/server/selfhost/package.json)" "/usr/local/bin" "workerd-linux-$(arch_resolve "64" "arm64").gz"

    if [[ -f /var/lib/tomcat11/webapps/draw.war ]]; then
      msg_info "Removing Tomcat"
      systemctl disable -q --now tomcat11
      $STD apt purge -y tomcat11
      $STD apt autoremove --purge -y
      rm -rf /var/lib/tomcat11 /etc/tomcat11
      msg_ok "Removed Tomcat"
    else
      msg_info "Stopping service"
      systemctl stop drawio
      msg_ok "Stopped service"
    fi

    msg_info "Updating DrawIO"
    rm -rf /opt/drawio/webapp /opt/drawio/server
    mkdir -p /opt/drawio/server
    mv /opt/drawio-src/src/main/webapp /opt/drawio/webapp
    mv /opt/drawio-src/src/main/server/selfhost /opt/drawio-src/src/main/server/workers /opt/drawio/server/
    rm -rf /opt/drawio-src /opt/drawio/webapp/WEB-INF /opt/drawio/webapp/META-INF
    msg_ok "Updated DrawIO"

    if [[ ! -f /etc/systemd/system/drawio.service ]]; then
      msg_info "Creating Service"
      useradd --system --no-create-home --home-dir /opt/drawio --shell /usr/sbin/nologin drawio
      cat <<EOF >/opt/drawio/.env
DRAWIO_BASE_URL=http://${LOCAL_IP:-$(hostname -I | awk '{print $1}')}:8080/draw
EOF
      chmod 600 /opt/drawio/.env
      cat <<EOF >/etc/systemd/system/drawio.service
[Unit]
Description=draw.io
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
User=drawio
Group=drawio
EnvironmentFile=/opt/drawio/.env
ExecStart=/bin/bash /opt/drawio/server/selfhost/entrypoint.sh /usr/local/bin/workerd serve --verbose /opt/drawio/server/selfhost/config.capnp --directory-path webapp=/opt/drawio/webapp
Restart=on-failure
RestartSec=5

[Install]
WantedBy=multi-user.target
EOF
      systemctl enable -q drawio
      msg_ok "Created Service"
    fi

    msg_info "Starting service"
    systemctl start drawio
    msg_ok "Started service"
    msg_ok "Updated successfully!"
  fi
  exit
}

start
build_container
description

msg_ok "Completed Successfully!\n"
echo -e "${CREATING}${GN}${APP} setup has been successfully initialized!${CL}"
echo -e "${INFO}${YW}Access it using the following URL:${CL}"
echo -e "${GATEWAY}${BGN}http://${IP}:8080/draw${CL}"
