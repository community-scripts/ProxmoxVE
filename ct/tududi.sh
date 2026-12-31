#!/usr/bin/env bash
_cs_boot="${COMMUNITY_SCRIPTS_CORE_DIR:-$(dirname "${BASH_SOURCE[0]}")/../../core}/core/build.func"
source "$_cs_boot" 2>/dev/null || source <(curl -fsSL "${COMMUNITY_SCRIPTS_CORE_URL:-https://raw.githubusercontent.com/community-scripts/core/main}/core/build.func")
# Copyright (c) 2021-2026 community-scripts ORG
# Author: vhsdream
# License: MIT | https://github.com/community-scripts/ProxmoxVE/raw/main/LICENSE
# Source: https://tududi.com/ | Github: https://github.com/chrisvel/tududi

APP="Tududi"
var_tags="${var_tags:-todo-app}"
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
  if [[ ! -d /opt/tududi ]]; then
    msg_error "No ${APP} Installation Found!"
    exit
  fi

  NODE_VERSION="22" setup_nodejs

  RELEASE=""
  if ! grep -qs '^DATABASE_URL=' /opt/tududi/backend/.env; then
    RELEASE="v1.15.1"
  fi

  if check_for_gh_release "tududi" "chrisvel/tududi" "${RELEASE}" "last release with SQLite, 2.x needs PostgreSQL"; then
    msg_info "Stopping Service"
    systemctl stop tududi
    msg_ok "Stopped Service"

    msg_info "Backing up env file"
    if [[ -f /opt/tududi/backend/.env ]]; then
      cp /opt/tududi/backend/.env /opt/tududi.env
    else
      cp /opt/tududi/.env /opt/tududi.env
    fi
    if ! grep -q '^TUDUDI_UPLOAD_PATH=' /opt/tududi.env; then
      mkdir -p /opt/tududi-uploads
      [[ -d /opt/tududi/backend/uploads ]] && cp -a /opt/tududi/backend/uploads/. /opt/tududi-uploads/
      echo "TUDUDI_UPLOAD_PATH=/opt/tududi-uploads" >>/opt/tududi.env
    fi
    msg_ok "Backed up env file"

    CLEAN_INSTALL=1 fetch_and_deploy_gh_release "tududi" "chrisvel/tududi" "tarball" "${CHECK_UPDATE_RELEASE}" "/opt/tududi"

    msg_info "Updating Tududi"
    cd /opt/tududi
    $STD npm install
    export NODE_ENV=production
    $STD npm run frontend:build
    mv ./dist ./backend
    mv /opt/tududi.env /opt/tududi/backend/.env
    DB="$(sed -n '/^DB_FILE/s/[^=]*=//p' /opt/tududi/backend/.env)"
    export DB_FILE="$DB"
    sed -i -e 's|/tududi$|/tududi/backend|' \
      -e 's|npm run start|bash /opt/tududi/backend/cmd/start.sh|' \
      /etc/systemd/system/tududi.service
    systemctl daemon-reload
    msg_ok "Updated Tududi"

    msg_info "Starting Service"
    systemctl start tududi
    msg_ok "Started Service"
    msg_ok "Updated successfully!"
  fi

  if ! grep -qs '^DATABASE_URL=' /opt/tududi/backend/.env; then
    msg_warn "Tududi 2.x needs PostgreSQL. This update can move your SQLite data into it."
    msg_warn "To set up again afterwards: API tokens, two-factor, SSO links, CalDAV and push notifications"
    if ! prompt_confirm "${TAB3}Move this install to Tududi 2.x now?" "n"; then
      msg_ok "Staying on Tududi 1.15.1, run update again to move later"
      exit
    fi
    rm -rf /opt/tududi-new ~/.tududi-new
    if (($(df -Pm /opt | awk 'NR==2 {print $4}') < 2500)); then
      msg_error "The move needs 2.5 GB of free disk space. Grow the container disk by 2 GB and run update again"
      exit 214
    fi

    PG_VERSION="17" setup_postgresql
    # Leftovers of an earlier attempt that did not finish
    $STD sudo -u postgres psql -c "DROP DATABASE IF EXISTS tududi;" -c "DROP ROLE IF EXISTS tududi;"
    PG_DB_NAME="tududi" PG_DB_USER="tududi" setup_postgresql_db
    CLEAN_INSTALL=1 fetch_and_deploy_gh_release "tududi-new" "chrisvel/tududi" "tarball" "latest" "/opt/tududi-new"

    msg_info "Building Tududi 2.x"
    cd /opt/tududi-new
    $STD npm install
    NODE_ENV=production $STD npm run frontend:build
    mv ./dist ./backend
    sed '/^DB_FILE=/d; /^DB_DIALECT=/d' /opt/tududi/backend/.env >/opt/tududi-new/backend/.env
    [[ -z "$(tail -c1 /opt/tududi-new/backend/.env)" ]] || echo >>/opt/tududi-new/backend/.env
    echo "DATABASE_URL=postgres://tududi:${PG_DB_PASS}@localhost:5432/tududi" >>/opt/tududi-new/backend/.env
    msg_ok "Built Tududi 2.x"

    msg_info "Exporting SQLite Data"
    systemctl stop tududi
    mkdir -p /opt/tududi-migration
    chmod 700 /opt/tududi-migration
    cat <<'EOF' >/opt/tududi-migration/export.js
const fs = require('fs');
const { User, Role } = require('/opt/tududi/backend/models');
const { exportUserData } = require('/opt/tududi/backend/services/backupService');
(async () => {
    const role = await Role.findOne({ where: { is_admin: true }, order: [['user_id', 'ASC']] });
    if (!role) throw new Error('No admin account found');
    const admin = await User.findByPk(role.user_id, { raw: true });
    const { uid, email, name, surname, password_digest, email_verified } = admin;
    const backup = await exportUserData(admin.id);
    fs.writeFileSync('/opt/tududi-migration/export.json', JSON.stringify({
        admin: { uid, email, name, surname, password_digest, email_verified },
        backup,
    }), { mode: 0o600 });
    process.exit(0);
})().catch((e) => { console.error(e); process.exit(1); });
EOF
    cat <<'EOF' >/opt/tududi-migration/import.js
const { User, Role } = require('/opt/tududi-new/backend/models');
const { importUserData } = require('/opt/tududi-new/backend/services/backupService');
const { admin, backup } = require('/opt/tududi-migration/export.json');
(async () => {
    const user = await User.create(admin);
    const [role] = await Role.findOrCreate({ where: { user_id: user.id }, defaults: { user_id: user.id, is_admin: true } });
    await role.update({ is_admin: true, role: 'admin' });
    console.log(JSON.stringify(await importUserData(user.id, backup, { merge: true })));
    process.exit(0);
})().catch((e) => { console.error(e); process.exit(1); });
EOF
    cd /opt/tududi/backend
    if ! (set -a && source /opt/tududi/backend/.env && set +a && $STD node /opt/tududi-migration/export.js); then
      systemctl start tududi
      msg_error "Export failed, Tududi 1.15.1 is running again with your data unchanged"
      exit 1
    fi
    msg_ok "Exported SQLite Data"

    msg_info "Importing into PostgreSQL"
    cd /opt/tududi-new/backend
    if ! (set -a && source /opt/tududi-new/backend/.env && export TUDUDI_ALLOW_DIALECT_SWITCH=true && set +a &&
      $STD node scripts/db-prepare.js &&
      $STD npx sequelize-cli db:migrate --config config/database.js &&
      $STD node /opt/tududi-migration/import.js); then
      systemctl start tududi
      msg_error "Import failed, Tududi 1.15.1 is running again with your data unchanged"
      exit 1
    fi
    msg_ok "Imported into PostgreSQL"

    msg_info "Switching to Tududi 2.x"
    mv /opt/tududi /opt/tududi-1.x
    mv /opt/tududi-new /opt/tududi
    mv ~/.tududi-new ~/.tududi
    rm -rf /opt/tududi-migration
    sed -i 's/^After=network.target$/& postgresql.service/' /etc/systemd/system/tududi.service
    systemctl daemon-reload
    systemctl start tududi
    msg_ok "Switched to Tududi 2.x"
    msg_warn "The old version stays in /opt/tududi-1.x and /opt/tududi-db, delete both once everything is there"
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
echo -e "${GATEWAY}${BGN}http://${IP}:3002${CL}"
