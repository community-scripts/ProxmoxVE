#!/usr/bin/env bash
_cs_boot="${COMMUNITY_SCRIPTS_CORE_DIR:-$(dirname "${BASH_SOURCE[0]}")/../../core}/core/build.func"
source "$_cs_boot" 2>/dev/null || source <(curl -fsSL "${COMMUNITY_SCRIPTS_CORE_URL:-https://raw.githubusercontent.com/community-scripts/core/main}/core/build.func")
# Copyright (c) 2021-2026 community-scripts ORG
# Author: bvdberg01
# License: MIT | https://github.com/community-scripts/ProxmoxVE/raw/main/LICENSE
# Source: https://netboxlabs.com/ | Github: https://github.com/netbox-community/netbox

APP="NetBox"
var_tags="${var_tags:-network}"
var_cpu="${var_cpu:-2}"
var_ram="${var_ram:-2048}"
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
  if [[ ! -f /etc/systemd/system/netbox.service ]]; then
    msg_error "No ${APP} Installation Found!"
    exit
  fi

  if check_for_gh_release "netbox" "netbox-community/netbox"; then
    msg_info "Stopping Services"
    systemctl stop netbox netbox-rq
    msg_ok "Stopped Services"

    if [[ -d /opt/netbox-backup && ! -f /opt/netbox/netbox/netbox/configuration.py ]]; then
      rm -rf /opt/netbox
      mv /opt/netbox-backup /opt/netbox
    fi

    BACKUP_PATHS=()
    for path in netbox/netbox/{configuration,ldap_config}.py netbox/{media,scripts,reports} gunicorn.py local_requirements.txt; do
      [[ -e "/opt/netbox/$path" ]] && BACKUP_PATHS+=("/opt/netbox/$path")
    done
    create_backup "${BACKUP_PATHS[@]}"
    CLEAN_INSTALL=1 fetch_and_deploy_gh_release "netbox" "netbox-community/netbox" "tarball"
    restore_backup

    msg_info "Updating NetBox (Patience)"
    $STD /opt/netbox/upgrade.sh
    msg_ok "Updated NetBox"

    msg_info "Starting Services"
    systemctl start netbox netbox-rq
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
echo -e "${GATEWAY}${BGN}https://${IP}${CL}"
