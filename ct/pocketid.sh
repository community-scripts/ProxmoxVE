#!/usr/bin/env bash
_cs_boot="${COMMUNITY_SCRIPTS_CORE_DIR:-$(dirname "${BASH_SOURCE[0]}")/../../core}/core/build.func"
source "$_cs_boot" 2>/dev/null || source <(curl -fsSL "${COMMUNITY_SCRIPTS_CORE_URL:-https://raw.githubusercontent.com/community-scripts/core/main}/core/build.func")
# Copyright (c) 2021-2026 community-scripts ORG
# Author: Snarkenfaugister
# License: MIT | https://github.com/community-scripts/ProxmoxVE/raw/main/LICENSE
# Source: https://pocket-id.org/ | Github: https://github.com/pocket-id/pocket-id

APP="PocketID"
var_tags="${var_tags:-identity-provider}"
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

  if [[ ! -d /opt/pocket-id ]]; then
    msg_error "No ${APP} Installation Found!"
    exit
  fi

  # Mandatory as of v2.x.x
  ENCRYPTION_KEY=$(openssl rand -base64 32)
  if ! grep -q '^ENCRYPTION_KEY=' /opt/pocket-id/.env; then
    echo "ENCRYPTION_KEY=$ENCRYPTION_KEY" >> /opt/pocket-id/.env
  fi

  if check_for_gh_release "pocket-id" "pocket-id/pocket-id"; then
    if [ "$(printf '%s\n%s' "$(cat ~/.pocket-id 2>/dev/null || echo 0.0.0)" "1.0.0" | sort -V | head -n1)" = "$(cat ~/.pocket-id 2>/dev/null || echo 0.0.0)" ] &&
      [ "$(cat ~/.pocket-id 2>/dev/null || echo 0.0.0)" != "1.0.0" ]; then
      msg_info "Migrating ${APP}"
      systemctl -q disable --now pocketid-backend pocketid-frontend caddy
      mv /etc/caddy/Caddyfile ~/Caddyfile.bak
      $STD apt remove --purge caddy nodejs -y
      $STD apt autoremove -y
      rm /etc/apt/{keyrings/nodesource.gpg,sources.list.d/nodesource.list}
      rm -r /usr/local/go
      cp -r /opt/pocket-id/backend/data /opt/data
      cp /opt/pocket-id/backend/.env /opt/env
      sed -i -e 's/PUBLIC_//g' \
        -e '/^SQLITE_DB_PATH/d' \
        -e '/^POSTGRES/s/^/# /' \
        -e '/^UPLOAD_PATH/d' \
        -e 's/8080/1411/' /opt/env
      rm -r /opt/pocket-id
      rm /etc/systemd/system/pocketid-frontend.service
      BACKEND="/etc/systemd/system/pocketid-backend.service"
      sed -i -e 's/Backend/Service/' \
        -e 's/\/backend\|-backend//g' "$BACKEND"
      mv "$BACKEND" ${BACKEND//-backend/}
      systemctl daemon-reload
      systemctl -q enable pocketid
      mkdir /opt/pocket-id
      mv /opt/data /opt/pocket-id
      msg_ok "Migration complete. The reverse proxy port has been changed to 1411."
    else
      msg_info "Stopping Service"
      systemctl stop pocketid
      msg_ok "Stopped Service"
      cp /opt/pocket-id/.env /opt/env
    fi

    V3_UPGRADE=""
    if [[ "$(cut -d. -f1 ~/.pocket-id 2>/dev/null)" -lt 3 ]]; then
      msg_info "Preparing v3 Upgrade"
      if [[ ! -d /opt/pocket-id-v2-backup ]]; then
        mkdir -p /opt/pocket-id-v2-backup
        cp -a /opt/pocket-id/data /opt/pocket-id-v2-backup/
        cp /opt/env /opt/pocket-id-v2-backup/.env
      fi
      sed -i -E \
        -e 's/^AUTO_CREATE_OIDC_CLIENT_SECRET=/AUTO_CREATE_CLIENT_SECRET=/' \
        -e 's/^EMAIL_VERIFICATION_ENABLED=true$/EMAIL_VERIFICATION=optional/' \
        -e 's/^EMAIL_ONE_TIME_ACCESS_AS_UNAUTHENTICATED_ENABLED=true$/EMAIL_LOGIN_CODES=enabled/' \
        -e '/^(EMAIL_VERIFICATION_ENABLED|EMAIL_ONE_TIME_ACCESS_AS_UNAUTHENTICATED_ENABLED|EMAIL_ONE_TIME_ACCESS_AS_ADMIN_ENABLED|ACCENT_COLOR)=/d' \
        -e 's#^(DB_CONNECTION_STRING=.*)/pocket-id[.]db([?].*)?$#\1\2#' /opt/env
      if grep -q '^UI_CONFIG_DISABLED=true' /opt/env && grep -q '^SMTP_HOST=.' /opt/env && ! grep -q '^SMTP_ENABLED=' /opt/env; then
        echo "SMTP_ENABLED=true" >>/opt/env
      fi
      V3_UPGRADE="$(date '+%Y-%m-%d %H:%M:%S')"
      msg_ok "Prepared v3 Upgrade (backup in /opt/pocket-id-v2-backup)"
    fi

    fetch_and_deploy_gh_release "pocket-id" "pocket-id/pocket-id" "singlefile" "latest" "/opt/pocket-id/" "pocket-id_linux_$(arch_resolve)"
    mv /opt/env /opt/pocket-id/.env

    msg_info "Starting Service"
    systemctl start pocketid
    msg_ok "Started Service"

    if [[ -n "$V3_UPGRADE" ]]; then
      msg_info "Upgrading Database to v3"
      for _ in {1..60}; do
        if grep -q "The database is up to date" <(journalctl -u pocketid --since "$V3_UPGRADE"); then
          break
        fi
        sleep 5
      done
      if ! grep -q "The database is up to date" <(journalctl -u pocketid --since "$V3_UPGRADE"); then
        msg_error "The v3 upgrade did not finish, check 'journalctl -u pocketid'. The v2 data is in /opt/pocket-id-v2-backup"
        exit 1
      fi
      msg_ok "Upgraded Database to v3"
      if grep -q "Some accounts share an email address" <(journalctl -u pocketid --since "$V3_UPGRADE"); then
        msg_warn "Some accounts shared an email address and lost it, see 'journalctl -u pocketid'"
      fi
      msg_warn "v3 cannot go back to v2 in place. Remove /opt/pocket-id-v2-backup once everything works"
    fi
    msg_ok "Updated successfully!"
  fi
  exit
}

start
build_container
description

msg_ok "Completed successfully!\n"
echo -e "${CREATING}${GN}${APP} setup has been successfully initialized!${CL}"
echo -e "${INFO}${YW} Configure your reverse proxy to point to:${BGN} ${IP}:1411${CL}"
echo -e "${INFO}${YW}Access it using the following URL:${CL}"
echo -e "${GATEWAY}${BGN}https://{PUBLIC_URL}/setup${CL}"
