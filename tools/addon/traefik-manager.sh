#!/usr/bin/env bash

# community-scripts ORG | Traefik Manager Addon Installer
# Copyright (c) 2021-2026 community-scripts ORG
# Author: MickLesk (CanbiZ)
# License: MIT | https://github.com/community-scripts/ProxmoxVE/raw/main/LICENSE
# Source: https://github.com/chr0nzz/traefik-manager

if command -v curl >/dev/null 2>&1; then
  source <(curl -fsSL "${COMMUNITY_SCRIPTS_CORE_URL:-https://raw.githubusercontent.com/community-scripts/core/main}/core/core.func")
  load_functions
elif command -v wget >/dev/null 2>&1; then
  source <(wget -qO- "${COMMUNITY_SCRIPTS_CORE_URL:-https://raw.githubusercontent.com/community-scripts/core/main}/core/core.func")
  load_functions
fi
source <(curl -fsSL "${COMMUNITY_SCRIPTS_CORE_URL:-https://raw.githubusercontent.com/community-scripts/core/main}/lib/tools.func")
source <(curl -fsSL "${COMMUNITY_SCRIPTS_CORE_URL:-https://raw.githubusercontent.com/community-scripts/core/main}/core/error_handler.func")

color
catch_errors

APP="Traefik-Manager"
APP_TYPE="addon"
INSTALL_DIR="/opt/traefik-manager"
DATA_DIR="/opt/traefik-manager_data"
REPO="chr0nzz/traefik-manager"

header_info "$APP"
require_debian_like
confirm_not_pve_host
get_lxc_ip

function build_traefik_manager() {
  msg_info "Building Traefik Manager"
  $STD uv venv --clear --python 3.13 "${INSTALL_DIR}/venv"
  $STD uv pip install --python "${INSTALL_DIR}/venv/bin/python" -r "${INSTALL_DIR}/requirements.txt" gunicorn
  $STD sh "${INSTALL_DIR}/scripts/setup-assets.sh"
  rm -f /usr/local/bin/tailwindcss
  msg_ok "Built Traefik Manager"
}

# Prints the paths Traefik Manager needs, read from Traefik's own static config (YAML or TOML)
function read_traefik_config() {
  "${INSTALL_DIR}/venv/bin/python" - "$1" <<'EOF'
import sys
path = sys.argv[1]
try:
    if path.endswith('.toml'):
        import tomllib
        c = tomllib.load(open(path, 'rb'))
    else:
        from ruamel.yaml import YAML
        c = YAML(typ='safe').load(open(path)) or {}
except Exception:
    c = {}
f = (c.get('providers') or {}).get('file') or {}
r = c.get('certificatesResolvers') or {}
api = c.get('api') or {}
port = str(((c.get('entryPoints') or {}).get('traefik') or {}).get('address') or ':8080').rsplit(':', 1)[-1]
print('dir=' + str(f.get('directory') or ''))
print('file=' + str(f.get('filename') or ''))
print('log=' + str((c.get('accessLog') or {}).get('filePath') or ''))
print('resolver=' + next(iter(r), ''))
print('acme=' + ','.join(str(v['acme']['storage']) for v in r.values() if (v.get('acme') or {}).get('storage')))
print('api=' + (f'http://127.0.0.1:{port}' if api.get('insecure') else ''))
EOF
}

function install_traefik_manager() {
  local static_config dyn_dir="" dyn_file="" access_log="" resolver="" acme="" api_url="" key value temp_pass
  if ! systemctl cat traefik.service &>/dev/null; then
    msg_error "Traefik is not installed. Run this addon inside the Traefik LXC."
    exit 1
  fi
  static_config=$(systemctl cat traefik.service | grep -oP -- '--configFile[= ]\K\S+' | head -n1 || true)
  if [[ -z "$static_config" ]]; then
    for static_config in /etc/traefik/traefik.yaml /etc/traefik/traefik.yml /etc/traefik/traefik.toml; do
      [[ -f "$static_config" ]] && break
    done
  fi
  if [[ ! -f "$static_config" ]]; then
    msg_error "No Traefik static config found under /etc/traefik."
    exit 1
  fi
  if ss -tlnH "sport = :5000" | grep -q .; then
    msg_error "Port 5000 is already in use."
    exit 1
  fi

  msg_info "Installing Dependencies"
  $STD apt install -y git
  msg_ok "Installed Dependencies"

  PYTHON_VERSION="3.13" setup_uv
  fetch_and_deploy_gh_release "traefik-manager" "$REPO" "tarball" "latest" "$INSTALL_DIR"
  build_traefik_manager

  msg_info "Configuring Traefik Manager"
  while IFS='=' read -r key value; do
    case "$key" in
    dir) dyn_dir="$value" ;;
    file) dyn_file="$value" ;;
    log) access_log="$value" ;;
    resolver) resolver="$value" ;;
    acme) acme="$value" ;;
    api) api_url="$value" ;;
    esac
  done < <(read_traefik_config "$static_config")
  if [[ -z "$dyn_dir" && -z "$dyn_file" ]]; then
    msg_error "Traefik has no file provider in ${static_config}, add providers.file.directory first."
    exit 1
  fi
  mkdir -p "${DATA_DIR}/backups" "${DATA_DIR}/signals"
  {
    if [[ -n "$dyn_dir" ]]; then
      mkdir -p "$dyn_dir"
      echo "CONFIG_DIR=${dyn_dir}"
    else
      echo "CONFIG_PATH=${dyn_file}"
    fi
    echo "SETTINGS_PATH=${DATA_DIR}/manager.yml"
    echo "BACKUP_DIR=${DATA_DIR}/backups"
    echo "COOKIE_SECURE=false"
    echo "TRAEFIK_API_URL=${api_url:-http://127.0.0.1:8080}"
    echo "CERT_RESOLVER=${resolver:-none}"
    echo "STATIC_CONFIG_PATH=${static_config}"
    echo "RESTART_METHOD=poison-pill"
    echo "SIGNAL_FILE_PATH=${DATA_DIR}/signals/restart.sig"
    if [[ -n "$access_log" ]]; then
      echo "ACCESS_LOG_PATH=${access_log}"
    fi
    if [[ -n "$acme" ]]; then
      echo "ACME_JSON_PATH=${acme}"
    fi
  } >"${DATA_DIR}/.env"
  chmod 600 "${DATA_DIR}/.env"
  msg_ok "Configured Traefik Manager"

  msg_info "Creating Services"
  cat <<EOF >/etc/systemd/system/traefik-manager.service
[Unit]
Description=Traefik Manager
After=network.target traefik.service

[Service]
Type=simple
User=root
WorkingDirectory=${INSTALL_DIR}
Environment=HOME=${INSTALL_DIR}
EnvironmentFile=${DATA_DIR}/.env
ExecStart=${INSTALL_DIR}/venv/bin/gunicorn --config ${INSTALL_DIR}/gunicorn.conf.py --bind 0.0.0.0:5000 app:app
Restart=on-failure
RestartSec=5

[Install]
WantedBy=multi-user.target
EOF
  cat <<EOF >/etc/systemd/system/traefik-manager-restart.path
[Unit]
Description=Restart Traefik when Traefik Manager asks for it

[Path]
PathExists=${DATA_DIR}/signals/restart.sig

[Install]
WantedBy=multi-user.target
EOF
  cat <<EOF >/etc/systemd/system/traefik-manager-restart.service
[Unit]
Description=Restart Traefik for Traefik Manager

[Service]
Type=oneshot
ExecStartPre=/bin/rm -f ${DATA_DIR}/signals/restart.sig
ExecStart=/bin/systemctl restart traefik.service
EOF
  systemctl daemon-reload
  systemctl enable -q --now traefik-manager-restart.path traefik-manager
  msg_ok "Created Services"

  if ! curl -fs -o /dev/null --retry 15 --retry-delay 2 --retry-all-errors "http://127.0.0.1:5000/"; then
    msg_error "Traefik Manager does not answer on port 5000, see journalctl -u traefik-manager"
    exit 1
  fi
  temp_pass=$(journalctl -u traefik-manager --no-pager -o cat | grep -oP 'Password: \K\S+' | tail -n1 || true)
  if [[ -z "$api_url" ]]; then
    echo -e "${INFO}${YW}The Traefik API is not enabled in insecure mode, enter its URL in the setup wizard.${CL}"
  fi
  echo ""
  msg_ok "Traefik Manager is reachable at: ${BL}http://${LOCAL_IP}:5000${CL}"
  echo -e "${INFO}${YW}Temporary password:${CL} ${temp_pass:-run journalctl -u traefik-manager | grep Password}"
  echo -e "${INFO}${YW}Log in with it, the setup wizard then asks for a permanent password.${CL}"
}

function update_traefik_manager() {
  if check_for_gh_release "traefik-manager" "$REPO"; then
    msg_info "Stopping Traefik Manager"
    systemctl stop traefik-manager
    msg_ok "Stopped Traefik Manager"

    PYTHON_VERSION="3.13" setup_uv
    CLEAN_INSTALL=1 fetch_and_deploy_gh_release "traefik-manager" "$REPO" "tarball" "latest" "$INSTALL_DIR"
    build_traefik_manager

    msg_info "Starting Traefik Manager"
    systemctl start traefik-manager
    msg_ok "Started Traefik Manager"
    msg_ok "Updated Traefik Manager"
  fi
}

function uninstall_traefik_manager() {
  msg_info "Uninstalling Traefik Manager"
  systemctl disable -q --now traefik-manager traefik-manager-restart.path &>/dev/null || true
  rm -f /etc/systemd/system/traefik-manager.service /etc/systemd/system/traefik-manager-restart.{path,service}
  systemctl daemon-reload
  rm -rf "$INSTALL_DIR" "$DATA_DIR" ~/.traefik-manager
  msg_ok "Uninstalled Traefik Manager, the routes stay in Traefik's dynamic config"
}

if [[ -f /etc/systemd/system/traefik-manager.service ]]; then
  if [[ "${type:-}" == "update" ]]; then
    update_traefik_manager
    exit 0
  fi
  read -r -p "${TAB}Update (1), Uninstall (2), Cancel (3)? [1/2/3]: " action || action=""
  action="${action//[[:space:]]/}"
  case "$action" in
  1) update_traefik_manager ;;
  2) uninstall_traefik_manager ;;
  3) msg_warn "No changes made to Traefik Manager" ;;
  *) msg_error "Invalid input - no changes made to Traefik Manager" ;;
  esac
else
  read -r -p "${TAB}Install Traefik Manager? (y/n): " answer || answer=""
  answer="${answer//[[:space:]]/}"
  if [[ "${answer,,}" =~ ^(y|yes)$ ]]; then
    install_traefik_manager
  else
    msg_warn "Traefik Manager installation skipped"
  fi
fi
