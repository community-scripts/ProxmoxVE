#!/usr/bin/env bash
_cs_boot="${COMMUNITY_SCRIPTS_CORE_DIR:-$(dirname "${BASH_SOURCE[0]}")/../../core}/core/build.func"
source "$_cs_boot" 2>/dev/null || source <(curl -fsSL "${COMMUNITY_SCRIPTS_CORE_URL:-https://raw.githubusercontent.com/community-scripts/core/main}/core/build.func")
# Copyright (c) 2021-2026 community-scripts ORG
# Author: prop4n
# License: MIT | https://github.com/community-scripts/ProxmoxVE/raw/main/LICENSE
# Source: https://docs.sonarsource.com/sonarqube-server | Github: https://github.com/SonarSource/sonarqube

APP="SonarQube"
var_tags="${var_tags:-automation}"
var_cpu="${var_cpu:-4}"
var_ram="${var_ram:-6144}"
var_disk="${var_disk:-25}"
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
  if [[ ! -d /opt/sonarqube ]]; then
    msg_error "No ${APP} Installation Found!"
    exit
  fi

  if check_for_gh_release "sonarqube" "SonarSource/sonarqube"; then
    msg_info "Stopping Service"
    systemctl stop sonarqube
    msg_ok "Stopped Service"

    # Older updates copied data/ and extensions/ into themselves on every run
    rm -rf /opt/sonarqube/data/data /opt/sonarqube/extensions/extensions
    create_backup \
      /opt/sonarqube/data \
      /opt/sonarqube/extensions \
      /opt/sonarqube/conf/sonar.properties

    msg_info "Updating SonarQube"
    RELEASE=$(curl -fsSL "https://binaries.sonarsource.com/s3api?prefix=Distribution/sonarqube/sonarqube-&delimiter=/" |
      grep -oP 'sonarqube-[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+\.zip' |
      sort -V | tail -n1)
    CLEAN_INSTALL=1 fetch_and_deploy_from_url "https://binaries.sonarsource.com/Distribution/sonarqube/${RELEASE}" /opt/sonarqube
    RELEASE="${RELEASE#sonarqube-}"
    echo "${RELEASE%.zip}" >~/.sonarqube
    msg_ok "Updated SonarQube"

    restore_backup
    chmod +x /opt/sonarqube/bin/linux-x86-64/sonar.sh
    chown -R sonarqube:sonarqube /opt/sonarqube

    msg_info "Starting Service"
    systemctl start sonarqube
    msg_ok "Service Started"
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
echo -e "${GATEWAY}${BGN}http://${IP}:9000${CL}"
