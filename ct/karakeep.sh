#!/usr/bin/env bash
_cs_boot="${COMMUNITY_SCRIPTS_CORE_DIR:-$(dirname "${BASH_SOURCE[0]}")/../../core}/core/build.func"
source "$_cs_boot" 2>/dev/null || source <(curl -fsSL "${COMMUNITY_SCRIPTS_CORE_URL:-https://raw.githubusercontent.com/community-scripts/core/main}/core/build.func")
# Copyright (c) 2021-2026 tteck | community-scripts ORG
# Author: MickLesk (Canbiz) & vhsdream
# License: MIT | https://github.com/community-scripts/ProxmoxVE/raw/main/LICENSE
# Source: https://karakeep.app/ | Github: https://github.com/karakeep-app/karakeep

APP="karakeep"
var_tags="${var_tags:-bookmark}"
var_cpu="${var_cpu:-2}"
var_ram="${var_ram:-2048}"
var_disk="${var_disk:-10}"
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
  if [[ ! -d /opt/karakeep ]]; then
    msg_error "No ${APP} Installation Found!"
    exit
  fi

  if check_for_gh_release "karakeep" "karakeep-app/karakeep"; then
    # arm64 installs got the x86 binary before
    if ! yt-dlp --version &>/dev/null; then
      rm -f ~/.yt-dlp
      fetch_and_deploy_gh_release "yt-dlp" "yt-dlp/yt-dlp-nightly-builds" "singlefile" "latest" "/usr/bin" "$(arch_resolve "yt-dlp_linux" "yt-dlp_linux_aarch64")"
    fi
    msg_info "Updating yt-dlp"
    $STD yt-dlp --update-to nightly
    msg_ok "Updated yt-dlp"

    msg_info "Prepare update"
    ensure_dependencies fonts-urw-base35 poppler-data poppler-utils
    if [[ -f /opt/karakeep/.env ]] && [[ ! -f /etc/karakeep/karakeep.env ]]; then
      mkdir -p /etc/karakeep
      mv /opt/karakeep/.env /etc/karakeep/karakeep.env
    fi
    msg_ok "Update prepared"

    if [ ! -f ~/.config/pip/pip.conf ]; then
      mkdir -p ~/.config/pip
      cat <<EOF >~/.config/pip/pip.conf
[global]
break-system-packages = true
EOF
    fi

    if [ ! -f /usr/bin/karakeep ]; then
      cat <<'EOF' >/usr/bin/karakeep
#!/usr/bin/env node
import('/opt/karakeep/apps/cli/dist/index.mjs')
EOF
      chmod +x /usr/bin/karakeep
    fi

    if ! command -v pip >/dev/null 2>&1 || ! pip show yt-dlp-ejs >/dev/null 2>&1; then
      msg_info "Installing external JavaScript Extension for yt-dlp"
      ensure_dependencies python3-pip
      $STD pip install -U yt-dlp-ejs
      msg_ok "Installed external JavaScript Extension for yt-dlp"
    fi

    if ! command -v deno &>/dev/null; then
      fetch_and_deploy_gh_release "deno" "denoland/deno" "prebuild" "latest" "/usr/local/bin" "deno-$(uname -m)-unknown-linux-gnu.zip"
    fi

    NODE_VERSION="26" setup_nodejs

    msg_info "Downloading Karakeep"
    RELEASE="${CHECK_UPDATE_RELEASE#v}"
    rm -rf /opt/karakeep.new
    $STD npm install --prefix /opt/karakeep.new --ignore-scripts --no-audit --no-fund \
      "@karakeep/web@${RELEASE}" "@karakeep/workers@${RELEASE}" @karakeep/cli
    ln -s node_modules/@karakeep /opt/karakeep.new/apps
    msg_ok "Downloaded Karakeep"

    msg_info "Stopping Services"
    systemctl stop karakeep-web karakeep-workers karakeep-browser
    msg_ok "Stopped Services"

    setup_meilisearch

    msg_info "Updating Karakeep"
    rm -rf /opt/karakeep
    mv /opt/karakeep.new /opt/karakeep
    sed -i "s/^SERVER_VERSION=.*$/SERVER_VERSION=${RELEASE}/" /etc/karakeep/karakeep.env
    sed -i 's|^ExecStart=.*|ExecStart=/usr/bin/node server.js|' /etc/systemd/system/karakeep-web.service
    sed -i 's|^ExecStart=.*|ExecStart=/usr/bin/node dist/index.js|' /etc/systemd/system/karakeep-workers.service
    systemctl daemon-reload
    DATA_DIR="$(sed -n '/^DATA_DIR/p' /etc/karakeep/karakeep.env | awk -F= '{print $2}' | tr -d '="=')"
    export DATA_DIR="${DATA_DIR:-/opt/karakeep_data}"
    cd /opt/karakeep/apps/web
    $STD node migrate.cjs
    echo "$RELEASE" >~/.karakeep
    msg_ok "Updated Karakeep"

    msg_info "Starting Services"
    systemctl start karakeep-browser karakeep-workers karakeep-web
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
echo -e "${GATEWAY}${BGN}http://${IP}:3000${CL}"
