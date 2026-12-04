#!/usr/bin/env bash
_cs_boot="${COMMUNITY_SCRIPTS_CORE_DIR:-$(dirname "${BASH_SOURCE[0]}")/../../core}/core/build.func"
source "$_cs_boot" 2>/dev/null || source <(curl -fsSL "${COMMUNITY_SCRIPTS_CORE_URL:-https://raw.githubusercontent.com/community-scripts/core/main}/core/build.func")
# Copyright (c) 2021-2026 community-scripts ORG
# Authors: MickLesk (CanbiZ) | Co-Author: remz1337
# License: MIT | https://github.com/community-scripts/ProxmoxVE/raw/main/LICENSE
# Source: https://frigate.video/ | Github: https://github.com/blakeblackshear/frigate

APP="Frigate"
var_tags="${var_tags:-nvr}"
var_cpu="${var_cpu:-8}"
var_ram="${var_ram:-6144}"
var_disk="${var_disk:-25}"
var_os="${var_os:-debian}"
var_version="${var_version:-12}"
var_arm64="${var_arm64:-no}"
var_unprivileged="${var_unprivileged:-0}"
var_gpu="${var_gpu:-yes}"

header_info "$APP"
variables
color
catch_errors

function update_script() {
    header_info
    check_container_storage
    check_container_resources
    if [[ ! -f /etc/systemd/system/frigate.service ]]; then
        msg_error "No ${APP} Installation Found!"
        exit
    fi
    # bash was the main process, so a stop sent SIGTERM to the whole cgroup and
    # Frigate hung on its dead multiprocessing helpers until the 90 s SIGKILL
    if grep -q '^ExecStart=.*frigate/run 2>' /etc/systemd/system/frigate.service; then
        msg_info "Updating frigate.service"
        sed -i "s|^ExecStart=.*frigate/run 2>.*|ExecStart=/bin/bash -c 'exec > >(/usr/bin/ts \"%%Y-%%m-%%d %%H:%%M:%%.S \") 2>\&1; exec bash /opt/frigate/docker/main/rootfs/etc/s6-overlay/s6-rc.d/frigate/run'\nKillMode=mixed\nTimeoutStopSec=60|" /etc/systemd/system/frigate.service
        systemctl daemon-reload
        msg_ok "Updated frigate.service (takes effect after the next reboot)"
    fi
    msg_error "To update Frigate, create a new container and transfer your configuration."
    exit
}

start
build_container
description

msg_ok "Completed successfully!\n"
echo -e "${CREATING}${GN}${APP} setup has been successfully initialized!${CL}"
echo -e "${INFO}${YW}Access it using the following URL:${CL}"
echo -e "${GATEWAY}${BGN}http://${IP}:5000${CL}"
