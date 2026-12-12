#!/usr/bin/env bash

# Copyright (c) 2021-2026 community-scripts ORG
# Author: MickLesk (CanbiZ)
# License: MIT | https://github.com/community-scripts/ProxmoxVE/raw/main/LICENSE
# Source: https://komo.do/ | Github: https://github.com/moghtech/komodo
if ! command -v curl &>/dev/null; then
  printf "\r\e[2K%b" '\033[93m Setup Source \033[m' >&2
  if [[ -f /etc/alpine-release ]]; then
    apk update >/dev/null 2>&1
    apk add --no-cache curl >/dev/null 2>&1
  else
    apt-get update >/dev/null 2>&1
    apt-get install -y curl >/dev/null 2>&1
  fi
fi
source <(curl -fsSL "${COMMUNITY_SCRIPTS_CORE_URL:-https://raw.githubusercontent.com/community-scripts/core/main}/core/core.func")
source <(curl -fsSL "${COMMUNITY_SCRIPTS_CORE_URL:-https://raw.githubusercontent.com/community-scripts/core/main}/lib/tools.func")
source <(curl -fsSL "${COMMUNITY_SCRIPTS_CORE_URL:-https://raw.githubusercontent.com/community-scripts/core/main}/core/error_handler.func")
source <(curl -fsSL "${COMMUNITY_SCRIPTS_CORE_URL:-https://raw.githubusercontent.com/community-scripts/core/main}/api/api.func") 2>/dev/null || true
declare -f init_tool_telemetry &>/dev/null && init_tool_telemetry "komodo" "addon"

# Enable error handling
set -Eeuo pipefail
trap 'error_handler' ERR

# ==============================================================================
# CONFIGURATION
# ==============================================================================
APP="Komodo"
APP_TYPE="addon"
INSTALL_PATH="/opt/komodo"
LEGACY_ENV="${INSTALL_PATH}/compose.env"
CORE_ENV="${INSTALL_PATH}/core.env"
PERIPHERY_ENV="${INSTALL_PATH}/periphery.env"
COMPOSE_URL="https://raw.githubusercontent.com/moghtech/komodo/main/compose"
DEFAULT_PORT=9120

# Initialize all core functions (colors, formatting, icons, STD mode)
load_functions

# ==============================================================================
# HELPERS
# ==============================================================================
function find_compose_file() {
  COMPOSE_FILE=$(find "$INSTALL_PATH" -maxdepth 1 -type f -name '*.compose.yaml' ! -name 'compose.env' | head -n1)
  if [[ -z "${COMPOSE_FILE:-}" ]]; then
    msg_error "No valid compose file found in ${INSTALL_PATH}!"
    exit 233
  fi
  COMPOSE_BASENAME=$(basename "$COMPOSE_FILE")
}

function check_legacy_db() {
  if [[ "$COMPOSE_BASENAME" == "sqlite.compose.yaml" || "$COMPOSE_BASENAME" == "postgres.compose.yaml" ]]; then
    msg_error "Detected outdated Komodo setup using SQLite or PostgreSQL (FerretDB v1)."
    echo -e "${YW}This configuration is no longer supported since Komodo v1.18.0.${CL}"
    echo -e "${YW}Please follow the migration guide:${CL}"
    echo -e "${BGN}https://github.com/community-scripts/ProxmoxVE/discussions/5689${CL}\n"
    exit 238
  fi
}

# ==============================================================================
# UNINSTALL
# ==============================================================================
function uninstall() {
  msg_info "Uninstalling ${APP}"

  find_compose_file
  msg_info "Stopping and removing Docker containers"
  cd "$INSTALL_PATH"
  if [[ -f "$CORE_ENV" ]]; then
    $STD komodo_compose down --volumes --remove-orphans
  else
    $STD docker compose -p komodo -f "$COMPOSE_FILE" --env-file "$LEGACY_ENV" down --volumes --remove-orphans
  fi
  msg_ok "Stopped and removed Docker containers"

  rm -rf "$INSTALL_PATH"
  msg_ok "${APP} has been uninstalled"
}

function komodo_compose() {
  docker compose -p komodo -f "$COMPOSE_FILE" --env-file "$CORE_ENV" --env-file "$PERIPHERY_ENV" "$@"
}

function split_legacy_env() {
  msg_info "Splitting compose.env into core.env and periphery.env"
  curl -fsSL "${COMPOSE_URL}/core.env" -o "$CORE_ENV"
  curl -fsSL "${COMPOSE_URL}/periphery.env" -o "$PERIPHERY_ENV"
  sed -i 's/^KOMODO_PERIPHERY_PUBLIC_KEY=/KOMODO_PERIPHERY_PUBLIC_KEYS=/' "$LEGACY_ENV"
  local server_name line key target
  local -a targets
  server_name="$(sed -n 's/^KOMODO_FIRST_SERVER_NAME=//p' "$LEGACY_ENV" | tail -n1)"
  sed -i "s|^PERIPHERY_CONNECT_AS=\${KOMODO_FIRST_SERVER_NAME}\$|PERIPHERY_CONNECT_AS=${server_name}|" "$LEGACY_ENV"
  while IFS= read -r line; do
    key="${line%%=*}"
    case "$key" in
    TZ) targets=("$CORE_ENV" "$PERIPHERY_ENV") ;;
    PERIPHERY_* | COMPOSE_PERIPHERY_*) targets=("$PERIPHERY_ENV") ;;
    *) targets=("$CORE_ENV") ;;
    esac
    for target in "${targets[@]}"; do
      if grep -q "^${key}=" "$target"; then
        LINE="$line" KEY="$key" awk 'index($0, ENVIRON["KEY"] "=") == 1 && !done { print ENVIRON["LINE"]; done = 1; next } { print }' "$target" >"${target}.tmp"
        mv "${target}.tmp" "$target"
      else
        echo "$line" >>"$target"
      fi
    done
  done < <(grep -E '^[A-Za-z0-9_]+=' "$LEGACY_ENV")
  chmod 600 "$CORE_ENV" "$PERIPHERY_ENV"
  mv "$LEGACY_ENV" "${LEGACY_ENV}.migrated"
  msg_ok "Split compose.env (kept as compose.env.migrated)"
}

# ==============================================================================
# UPDATE
# ==============================================================================
function update() {
  find_compose_file
  check_legacy_db

  msg_info "Updating ${APP}"
  BACKUP_FILE="${INSTALL_PATH}/${COMPOSE_BASENAME}.bak_$(date +%Y%m%d_%H%M%S)"
  cp "$COMPOSE_FILE" "$BACKUP_FILE" || {
    msg_error "Failed to create backup of ${COMPOSE_BASENAME}!"
    exit 235
  }
  for env_file in "$LEGACY_ENV" "$CORE_ENV" "$PERIPHERY_ENV"; do
    if [[ -f "$env_file" ]]; then
      cp "$env_file" "${env_file}.bak_$(date +%Y%m%d_%H%M%S)"
    fi
  done

  if ! curl -fsSL "${COMPOSE_URL}/${COMPOSE_BASENAME}" -o "$COMPOSE_FILE"; then
    msg_error "Failed to download ${COMPOSE_BASENAME} from GitHub!"
    mv "$BACKUP_FILE" "$COMPOSE_FILE"
    exit 115
  fi

  if [[ -f "$LEGACY_ENV" ]]; then
    # === v2 migration: image tag (latest is deprecated) ===
    sed -i 's/^COMPOSE_KOMODO_IMAGE_TAG=latest/COMPOSE_KOMODO_IMAGE_TAG=2/' "$LEGACY_ENV"
    # === v2 migration: DB credential variable names ===
    sed -i 's/^KOMODO_DB_USERNAME=/KOMODO_DATABASE_USERNAME=/;s/^KOMODO_DB_PASSWORD=/KOMODO_DATABASE_PASSWORD=/' "$LEGACY_ENV"
    # === v2 migration: remove deprecated passkey (replaced by PKI) ===
    sed -i '/^KOMODO_PASSKEY=/d' "$LEGACY_ENV"
    # === v2.4 migration: one env file per service ===
    if [[ ! -f "$CORE_ENV" ]]; then
      split_legacy_env
    fi
  fi

  $STD komodo_compose pull
  $STD komodo_compose up -d
  msg_ok "Updated ${APP}"

  msg_ok "Updated successfully"
  exit
}

# ==============================================================================
# DEPENDENCIES
# ==============================================================================
function ensure_openssl() {
  if command -v openssl &>/dev/null; then
    return
  fi
  msg_info "Installing openssl"
  if [[ -f /etc/alpine-release ]]; then
    $STD apk add openssl
  elif command -v apt-get &>/dev/null; then
    $STD apt-get update
    $STD apt-get install -y openssl
  else
    msg_error "openssl is required but could not be installed automatically."
    exit 237
  fi
  msg_ok "Installed openssl"
}

# ==============================================================================
# INSTALL
# ==============================================================================
function install() {
  ensure_docker
  ensure_openssl

  echo -e "${TAB}Choose the database for Komodo:"
  echo -e "${TAB}  1) MongoDB (recommended)"
  echo -e "${TAB}  2) FerretDB"
  echo -n "${TAB}Enter your choice (default: 1): "
  read -r DB_CHOICE
  DB_CHOICE=${DB_CHOICE:-1}

  case $DB_CHOICE in
  1) DB_COMPOSE_FILE="mongo.compose.yaml" ;;
  2) DB_COMPOSE_FILE="ferretdb.compose.yaml" ;;
  *)
    msg_warn "Invalid choice. Defaulting to MongoDB."
    DB_COMPOSE_FILE="mongo.compose.yaml"
    ;;
  esac

  msg_info "Creating install directory"
  mkdir -p "$INSTALL_PATH"
  msg_ok "Created ${INSTALL_PATH}"

  msg_info "Downloading Docker Compose file"
  curl -fsSL "${COMPOSE_URL}/${DB_COMPOSE_FILE}" -o "${INSTALL_PATH}/${DB_COMPOSE_FILE}"
  msg_ok "Downloaded ${DB_COMPOSE_FILE}"

  msg_info "Configuring environment"
  curl -fsSL "${COMPOSE_URL}/core.env" -o "$CORE_ENV"
  curl -fsSL "${COMPOSE_URL}/periphery.env" -o "$PERIPHERY_ENV"
  chmod 600 "$CORE_ENV" "$PERIPHERY_ENV"

  DB_PASSWORD=$(random_password 21)
  ADMIN_PASSWORD=$(random_password 16)
  WEBHOOK_SECRET=$(random_password 32)
  JWT_SECRET=$(random_password 32)

  sed -i "s/^KOMODO_DATABASE_USERNAME=.*/KOMODO_DATABASE_USERNAME=komodo_admin/" "$CORE_ENV"
  sed -i "s/^KOMODO_DATABASE_PASSWORD=.*/KOMODO_DATABASE_PASSWORD=${DB_PASSWORD}/" "$CORE_ENV"
  sed -i "s/^KOMODO_INIT_ADMIN_PASSWORD=changeme/KOMODO_INIT_ADMIN_PASSWORD=${ADMIN_PASSWORD}/" "$CORE_ENV"
  sed -i "s/^KOMODO_WEBHOOK_SECRET=.*/KOMODO_WEBHOOK_SECRET=${WEBHOOK_SECRET}/" "$CORE_ENV"
  sed -i "s/^KOMODO_JWT_SECRET=.*/KOMODO_JWT_SECRET=${JWT_SECRET}/" "$CORE_ENV"
  sed -i "s|^KOMODO_HOST=.*|KOMODO_HOST=http://${LOCAL_IP}:${DEFAULT_PORT}|" "$CORE_ENV"
  msg_ok "Configured environment"

  msg_info "Starting ${APP}"
  cd "$INSTALL_PATH"
  COMPOSE_FILE="${INSTALL_PATH}/${DB_COMPOSE_FILE}"
  $STD komodo_compose up -d
  msg_ok "Started ${APP}"

  cat <<EOF >>~/komodo.creds
Komodo Credentials

Admin User    : admin
Admin Password: ${ADMIN_PASSWORD}
EOF

  echo ""
  msg_info "Waiting for ${APP} to answer"
  for _ in $(seq 1 60); do
    curl -fsS --max-time 3 "http://127.0.0.1:${DEFAULT_PORT}" >/dev/null 2>&1 && break
    sleep 3
  done
  if curl -fsS --max-time 3 "http://127.0.0.1:${DEFAULT_PORT}" >/dev/null 2>&1; then
    msg_ok "${APP} is reachable at: ${BL}http://${LOCAL_IP}:${DEFAULT_PORT}${CL}"
  else
    msg_error "${APP} did not come up - check: docker logs komodo-core-1"
  fi
  echo ""
  echo -e "  Komodo Credentials"
  echo -e "  =================="
  echo -e "  User    : admin"
  echo -e "  Password: ${ADMIN_PASSWORD}"
  echo ""
  msg_ok "Credentials saved to ~/komodo.creds"
}

# ==============================================================================
# MAIN
# ==============================================================================

# Handle type=update (called from update script)
if [[ "${type:-}" == "update" ]]; then
  header_info
  COMPOSE_FILE=""
  COMPOSE_BASENAME=""
  if [[ -d "$INSTALL_PATH" ]]; then
    update
  else
    msg_error "${APP} is not installed. Nothing to update."
    exit 233
  fi
  exit 0
fi

header_info
confirm_not_pve_host
get_lxc_ip

# Declare variables used by find_compose_file
COMPOSE_FILE=""
COMPOSE_BASENAME=""

# Check if already installed
if [[ -d "$INSTALL_PATH" ]]; then
  msg_warn "${APP} is already installed."
  echo ""

  echo -n "${TAB}Uninstall ${APP}? (y/N): "
  read -r uninstall_prompt
  if [[ "${uninstall_prompt,,}" =~ ^(y|yes)$ ]]; then
    uninstall
    exit 0
  fi

  echo -n "${TAB}Update ${APP}? (y/N): "
  read -r update_prompt
  if [[ "${update_prompt,,}" =~ ^(y|yes)$ ]]; then
    update
    exit 0
  fi

  msg_warn "No action selected. Exiting."
  exit 0
fi

# Fresh installation
msg_warn "${APP} is not installed."
echo ""
echo -e "${TAB}${INFO} This will install:"
echo -e "${TAB}  - Komodo (via Docker Compose)"
echo -e "${TAB}  - MongoDB or FerretDB (your choice)"
echo ""

echo -n "${TAB}Install ${APP}? (y/N): "
read -r install_prompt
if [[ "${install_prompt,,}" =~ ^(y|yes)$ ]]; then
  install
else
  msg_warn "Installation cancelled. Exiting."
  exit 0
fi
