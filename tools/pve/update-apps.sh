#!/usr/bin/env bash

# Copyright (c) 2021-2026 community-scripts ORG
# Author: BvdBerg01 | Co-Author: remz1337
# License: MIT | https://github.com/community-scripts/ProxmoxVE/raw/main/LICENSE

_CS_CORE_URL="${COMMUNITY_SCRIPTS_CORE_URL:-https://raw.githubusercontent.com/community-scripts/core/main}"
source <(curl -fsSL "${_CS_CORE_URL}/core/core.func")
source <(curl -fsSL "${_CS_CORE_URL}/api/api.func") 2>/dev/null || true
declare -f init_tool_telemetry &>/dev/null && init_tool_telemetry "update-apps" "pve"

# =============================================================================
# CONFIGURATION VARIABLES
# Set these variables to skip interactive prompts (Whiptail dialogs)
# =============================================================================
# var_backup: Enable/disable backup before update
#   Options: "yes" | "no" | "" (empty = interactive prompt)
var_backup="${var_backup:-}"

# var_backup_storage: Storage location for backups (only used if var_backup=yes)
#   Options: Storage name from /etc/pve/storage.cfg (e.g., "local", "nas-backup")
#   Leave empty for interactive selection
var_backup_storage="${var_backup_storage:-}"

# var_container: Which containers to update
#   Options:
#     - "all"         : All containers with community-scripts tags
#     - "all_running" : Only running containers with community-scripts tags
#     - "all_stopped" : Only stopped containers with community-scripts tags
#     - "101,102,109" : Comma-separated list of specific container IDs
#     - ""            : Interactive selection via Whiptail
var_container="${var_container:-}"

# var_unattended: Run updates without user interaction inside containers
#   Options: "yes" | "no" | "" (empty = interactive prompt)
var_unattended="${var_unattended:-}"

# var_skip_confirm: Skip initial confirmation dialog
#   Options: "yes" | "no" (default: no)
var_skip_confirm="${var_skip_confirm:-no}"

# var_auto_reboot: Automatically reboot containers that require it after update
#   Options: "yes" | "no" | "" (empty = interactive prompt)
var_auto_reboot="${var_auto_reboot:-}"

# var_continue_on_error: Continue updating remaining containers if one update fails
#   Options: "yes" | "no" (default: no = stop on first error)
#   Note: containers with backups always attempt restore on failure regardless of this setting
var_continue_on_error="${var_continue_on_error:-no}"

# var_update_timeout: Stop an unattended update that runs longer than this many minutes
#   Options: whole minutes, e.g. "30" | "" (default: no limit)
#   Note: a stopped update counts as failed (restore with var_backup=yes).
#         Needs var_unattended=yes; not applied to Alpine containers and to
#         updates that use systemd-run or setsid (a warning says so).
var_update_timeout="${var_update_timeout:-}"

# var_dry_run: Check for available updates without applying them
#   Options: "yes" | "no" (default: no)
#   Output: lists each container with current vs. latest version
#   Note: requires the container to be running; does not modify any container
var_dry_run="${var_dry_run:-no}"

# var_tags: Optionally override the tags used for auto-detection
#   Options: "community-script|proxmox-helper-scripts" (default)
var_tags="${var_tags:-community-script|proxmox-helper-scripts}"
# =============================================================================
# JSON CONFIG EXPORT
# Run with --export-config to output current configuration as JSON
# =============================================================================

function export_config_json() {
  cat <<EOF
{
  "var_backup": "${var_backup}",
  "var_backup_storage": "${var_backup_storage}",
  "var_container": "${var_container}",
  "var_unattended": "${var_unattended}",
  "var_skip_confirm": "${var_skip_confirm}",
  "var_auto_reboot": "${var_auto_reboot}",
  "var_continue_on_error": "${var_continue_on_error}",
  "var_update_timeout": "${var_update_timeout}",
  "var_dry_run": "${var_dry_run}",
  "var_tags": "${var_tags}"
}
EOF
}

function print_usage() {
  cat <<EOF
Usage: $(basename "$0") [OPTIONS]

Update LXC containers created with community-scripts.

Options:
  --help              Show this help message
  --export-config     Export current configuration as JSON

Environment Variables:
  var_backup          Enable backup before update (yes/no)
  var_backup_storage  Storage location for backups
  var_container       Container selection (all/all_running/all_stopped/101,102,...)
  var_unattended         Run updates unattended (yes/no)
  var_skip_confirm       Skip initial confirmation (yes/no)
  var_auto_reboot        Auto-reboot containers if required (yes/no)
  var_continue_on_error  Continue to next container on update failure (yes/no)
  var_update_timeout     Stop an unattended update after this many minutes (default: no limit)
  var_dry_run            Check for updates without applying them (yes/no)
  var_tags               Optionally override auto-detection tags ("prod|smb|community-script")

Examples:
  # Run interactively
  $(basename "$0")

  # Update all running containers unattended with backup
  var_backup=yes var_backup_storage=local var_container=all_running var_unattended=yes var_skip_confirm=yes $(basename "$0")

  # Update specific containers without backup
  var_backup=no var_container=101,102,105 var_unattended=yes var_skip_confirm=yes $(basename "$0")

  # Unattended cron-style: skip confirm, continue on error, no backup
  var_backup=no var_container=all_running var_unattended=yes var_skip_confirm=yes var_continue_on_error=yes $(basename "$0")

  # Dry-run: show available updates for all running containers without applying
  var_container=all_running var_skip_confirm=yes var_dry_run=yes $(basename "$0")

  # Export current configuration
  $(basename "$0") --export-config
EOF
}

# Handle command line arguments
case "${1:-}" in
--help | -h)
  print_usage
  exit 0
  ;;
--export-config)
  export_config_json
  exit 0
  ;;
esac

# =============================================================================

function header_info {
  clear
  cat <<"EOF"
    __   _  ________   __  __          __      __
   / /  | |/ / ____/  / / / /___  ____/ /___ _/ /____
  / /   |   / /      / / / / __ \/ __  / __ `/ __/ _ \
 / /___/   / /___   / /_/ / /_/ / /_/ / /_/ / /_/  __/
/_____/_/|_\____/   \____/ .___/\__,_/\__,_/\__/\___/
                        /_/
EOF
}

function sanitize_service_name() {
  local name="${1//$'\r'/}"
  name="${name//$'\n'/}"
  [[ -z "$name" ]] && return 1
  [[ "$name" == *'#!'* ]] && return 1
  [[ ! "$name" =~ ^[a-zA-Z0-9._-]+$ ]] && return 1
  return 0
}

function script_exists() {
  local name="$1"
  sanitize_service_name "$name" || return 1
  curl -fsSL --max-time 10 -o /dev/null \
    "https://raw.githubusercontent.com/community-scripts/ProxmoxVE/main/ct/${name}.sh" 2>/dev/null
}

# A container keeps the slug it was built with, so a renamed ct/ script leaves it
# pointing at a name that no longer exists. Try the successors, but only accept one
# that is really there -- guessing wrong would run a foreign app's updater.
function resolve_service_script() {
  local n="$1" c
  script_exists "$n" && { printf '%s' "$n"; return 0; }
  for c in "${n#alpine-}" "$(printf '%s' "$n" | sed -E 's/-v[0-9]+$//')"; do
    [[ -n "$c" && "$c" != "$n" ]] || continue
    script_exists "$c" && { printf '%s' "$c"; return 0; }
  done
  case "$n" in
  pbs) script_exists proxmox-backup-server && { printf '%s' proxmox-backup-server; return 0; } ;;
  esac
  return 1
}

# The retired Gitea mirror. The old entrypoint pulls ct/<app>.sh straight from
# it and never reaches the update helper that would repair itself, so rewrite it
# here. Only host and /raw/<kind>/ change; owner, repo and ref are kept.
function repair_update_url() {
  local container="$1"
  pct exec "$container" -- sh -c '
    [ -f /usr/bin/update ] || exit 1
    grep -q git.community-scripts.org /usr/bin/update || exit 1
    sed -i \
      -e "s|https://git[.]community-scripts[.]org/|https://raw.githubusercontent.com/|g" \
      -e "s|/raw/branch/|/|g" -e "s|/raw/tag/|/|g" -e "s|/raw/commit/|/|g" \
      /usr/bin/update
  ' >/dev/null 2>&1 || return 1

  echo -e "${BL}[INFO]${CL} Repaired update URL (Gitea -> GitHub) in container $container"
  log_write "Container $container: rewrote the retired Gitea base in /usr/bin/update"
}

# Shut down a container this run started (uses the loop's $template and $status).
function shutdown_if_started() {
  local container="$1"
  if [ "$template" == "false" ] && [ "$status" == "status: stopped" ]; then
    echo -e "${BL}[Info]${GN} Shutting down${BL} $container ${CL} \n"
    pct shutdown "$container" &>/dev/null &
  fi
}

# Set while a container runs with its build resources, so that an interrupted run
# (Ctrl+C, SIGTERM) puts the run resources back too.
bumped_container=""
function reset_run_resources() {
  [[ -n "$bumped_container" ]] || return 0
  pct set "$bumped_container" "${reset_args[@]}"
  bumped_container=""
}
trap 'reset_run_resources; stop_spinner' EXIT

function detect_service() {
  local container="$1"
  local tmpdir update_file
  service=""
  tmpdir=$(mktemp -d)
  update_file="$tmpdir/update"
  pct pull "$container" /usr/bin/update "$update_file" 2>/dev/null || true
  if [[ ! -s "$update_file" ]]; then
    rm -rf "$tmpdir"
    return 1
  fi

  service=$(sed -n -E 's/^[[:space:]]*export[[:space:]]+UPDATE_SCRIPT_NAME=["'"'"']?([a-zA-Z0-9._-]+).*/\1/p' "$update_file" | head -n1)
  [[ -z "$service" ]] && service=$(sed -n -E 's/^[[:space:]]*export[[:space:]]+SCRIPT_SLUG=["'"'"']?([a-zA-Z0-9._-]+).*/\1/p' "$update_file" | head -n1)
  [[ -z "$service" ]] && service=$(grep -oE '/ct/[a-zA-Z0-9._-]+\.sh' "$update_file" 2>/dev/null | head -n1 | sed 's|.*/ct/||; s|\.sh$||')

  rm -rf "$tmpdir"
}

function dry_run_container() {
  local container="$1"
  local service="$2"

  # Extract app name and source repo directly from check_for_gh_release call in the ct script
  # Pattern: check_for_gh_release "appname" "owner/repo"
  local check_line app_name app_lc source_repo pinned tag_prefix
  check_line=$(grep -oE 'check_for_gh_release "[^"]+" "[^"]+"( "[^"]*")*' <<<"$script" |
    awk -F'"' -v slug="${service//-/}" '{n = tolower($2); gsub(/[ -]/, "", n); if (NR == 1) first = $0; if (n == slug) {print; hit = 1; exit}} END {if (!hit) print first}')

  if [[ -z "$check_line" ]]; then
    echo -e "${YW}[DRY-RUN]${CL} Container $container ($service): the script has no GitHub version check"
    DRY_RUN_RESULT="cannot tell, the script has no GitHub version check"
    return
  fi

  app_name=$(cut -d'"' -f2 <<<"$check_line")
  source_repo=$(cut -d'"' -f4 <<<"$check_line")
  pinned=$(cut -d'"' -f6 <<<"$check_line")
  tag_prefix=$(cut -d'"' -f10 <<<"$check_line")
  app_lc=$(echo "${app_name,,}" | tr -d ' ')
  # A pin is a literal or a variable the script sets itself.
  if [[ "$pinned" =~ ^\$\{?([A-Za-z_]+) ]]; then
    pinned=$(sed -nE "s/^[[:space:]]*${BASH_REMATCH[1]}=\"([^\"\$]+)\".*/\1/p" <<<"$script" | head -n1)
  fi

  # Read installed version from container (stored by check_for_gh_release as ~/.<appname>)
  local current_version
  current_version=$(pct exec "$container" -- bash -c "cat \$HOME/.${app_lc} 2>/dev/null" 2>/dev/null || true)
  current_version="${current_version#v}"

  local latest_version="${pinned:-}"
  if [[ -z "$latest_version" ]]; then
    latest_version=$(curl -sS --max-time 10 -o /dev/null -w '%{redirect_url}' "https://github.com/${source_repo}/releases/latest" 2>/dev/null)
    [[ "$latest_version" == */releases/tag/* ]] && latest_version="${latest_version##*/tag/}" || latest_version=""
  fi
  # Some repos publish other things as "latest"; those cannot be compared.
  [[ "$latest_version" == "$tag_prefix"* ]] || latest_version=""
  [[ "$latest_version" =~ ^v[0-9] ]] && latest_version="${latest_version#v}"

  if [[ -z "$latest_version" ]]; then
    echo -e "${YW}[DRY-RUN]${CL} Container $container ($service): cannot determine the latest version from $source_repo"
    DRY_RUN_RESULT="cannot determine the latest version from $source_repo"
    return
  fi

  if [[ -z "$current_version" ]]; then
    echo -e "${BL}[DRY-RUN]${CL} Container $container ($service): installed version unknown, latest: ${latest_version} (${source_repo})"
    DRY_RUN_RESULT="version unknown — latest: ${latest_version}"
  elif [[ "$current_version" == "$latest_version" ]]; then
    echo -e "${GN}[DRY-RUN]${CL} Container $container ($service): up to date (${current_version})"
    DRY_RUN_RESULT="up to date (${current_version})"
  else
    echo -e "${YW}[DRY-RUN]${CL} Container $container ($service): update available ${current_version} → ${latest_version}"
    DRY_RUN_RESULT="update available ${current_version} → ${latest_version}"
  fi
}

# The line of vzdump or pct restore output that says why it failed.
function failure_reason() {
  local reason tool q="'"
  reason=$(grep -m1 '^ERROR:' <<<"$1" | sed 's/^ERROR: //')
  # A rejected option ends in the usage line, the option's error is above it.
  [[ -n "$reason" ]] || reason=$(grep -v -e '^[[:space:]]*$' -e '\[OPTIONS\]$' <<<"$1" | tail -n1)
  # vzdump quotes its whole tar pipeline there; what tar or zstd said is above it.
  if [[ "$reason" == *" failed - command '"* ]]; then
    tool=$(sed '/^ERROR:/q' <<<"$1" | grep -E '^INFO: (tar|zstd|gzip|lzop|rsync|proxmox-backup-client|lxc-usernsexec|Error)[: ]' | tail -n1 | sed 's/^INFO: //; s/[[:space:]]*$//')
    reason="${reason%% - command ${q}*} (${reason##*failed: })${tool:+: $tool}"
  fi
  printf '%s' "$reason"
}

function backup_container() {
  # vzdump waits up to three hours for another backup job, without a visible word.
  flock -n /var/run/vzdump.lock true 2>/dev/null || msg_warn "Another backup is running on this host. Waiting until it is done"
  msg_info "Creating backup for container $1"
  local output
  if output=$(_cs_shield_hangup vzdump $1 --compress zstd --storage $STORAGE_CHOICE -notes-template "{{guestname}} - community-scripts backup updater" 2>&1); then
    msg_ok "Backup created"
  else
    log_write "Container $1: vzdump failed:"$'\n'"$output"
    # Ctrl+C, or the task was stopped: the backup did not fail, it was cancelled.
    if grep -q "interrupted by signal" <<<"$output"; then
      msg_error "Backup of container $1 was interrupted (Ctrl+C or the task was stopped)"
      exit 130
    fi
    local reason
    reason=$(failure_reason "$output")
    # zstd writes the archive itself, so its "No space left" is the backup storage.
    if [[ "$reason" == *"zstd:"*"No space left on device"* ]]; then
      reason+=" - storage '$STORAGE_CHOICE' has $(pvesm status --storage "$STORAGE_CHOICE" 2>/dev/null | awk 'NR==2 {printf "%.1f", $6 / 1048576}') GiB free"
    fi
    msg_error "Backup failed for container $1: $reason"
    BACKUP_ERROR="$reason"
    return 1
  fi
}

function get_backup_storages() {
  STORAGES=$(awk '
/^[a-z]+:/ {
    if (name != "") {
        if (has_backup || (!has_content && type == "dir")) print name
    }
    split($0, a, ":")
    type = a[1]
    name = a[2]
    gsub(/^[ \t]+|[ \t]+$/, "", name)
    has_content = 0
    has_backup = 0
}
/^[ \t]*content/ {
    has_content = 1
    if ($0 ~ /backup/) has_backup = 1
}
END {
    if (name != "") {
        if (has_backup || (!has_content && type == "dir")) print name
    }
}
' /etc/pve/storage.cfg)
}

# The ct/ script's default for this container's OS. Scripts for both list Alpine first.
function script_default() {
  local values
  values=$(sed -nE "s/^[[:space:]]*$1=\"\\$\{$1:-([0-9]+)\}\".*/\1/p" <<<"$script")
  if [[ "$os" == "alpine" ]]; then head -n1 <<<"$values"; else tail -n1 <<<"$values"; fi
}

function wait_for_network() {
  local i
  for ((i = 0; i < 30; i++)); do
    pct exec "$1" -- getent hosts raw.githubusercontent.com &>/dev/null && return 0
    sleep 1
  done
  return 1
}

# Structured result tracking for the final summary report
# Each entry: "CTID|service|STATUS|details"
declare -a UPDATE_RESULTS=()
function log_result() {
  # log_result <ctid> <service> <STATUS> <details>
  UPDATE_RESULTS+=("${1}|${2}|${3}|${4}")
}

function count_results() { printf '%s\n' "${UPDATE_RESULTS[@]}" | cut -d'|' -f3 | grep -cxE "$1"; }

header_info

# =============================================================================
# LOGGING SETUP
# Key events are written directly to a timestamped log file under
# /usr/local/community-scripts/update_apps/ — this avoids any stdout
# redirection that would break interactive spinners or whiptail dialogs.
# The full summary table is appended at the end of the run.
# =============================================================================
LOG_DIR="/usr/local/community-scripts/update_apps"
mkdir -p "$LOG_DIR"
LOG_FILE="${LOG_DIR}/$(date '+%Y%m%d_%H%M%S').log"
echo "Update started: $(date '+%Y-%m-%d %H:%M:%S')" >"$LOG_FILE"

function log_write() {
  echo "[$(date '+%H:%M:%S')] $*" >>"$LOG_FILE"
}

# Skip confirmation if var_skip_confirm is set to yes
if [[ "$var_skip_confirm" != "yes" ]]; then
  START_ITEMS=("update" "Update apps" "check" "Only show which updates are available")
  [[ "$var_dry_run" == "yes" ]] && START_ITEMS=("check" "Only show which updates are available")
  START_CHOICE=$(whiptail --backtitle "Proxmox VE Helper Scripts" --title "LXC App Update" --menu \
    "\nUpdates the apps in containers created with community-scripts." 12 70 2 "${START_ITEMS[@]}" 3>&1 1>&2 2>&3) || exit 0
  [[ "$START_CHOICE" == "check" ]] && var_dry_run="yes"
fi

tags_formatted="${var_tags//|/, }"
msg_info "Loading all possible LXC containers from Proxmox VE with tags: ${tags_formatted}. This may take a few seconds..."
NODE=$(hostname)
containers=$(pct list | awk 'NR > 1 {print $1, $2, $NF}')

if [ -z "$containers" ]; then
  whiptail --title "LXC Container Update" --msgbox "No LXC containers available!" 10 60
  exit 234
fi

menu_items=()
TAGS="${var_tags:-community-script|proxmox-helper-scripts}"

while read -r container_id container_status container_name; do
  container_config=$(pct config "$container_id")
  grep -q '^template: 1' <<<"$container_config" && continue
  if awk '/^tags:/ {print $2}' <<<"$container_config" | tr ';' '\n' | grep -qxE "${TAGS}"; then
    menu_items+=("$container_id" "$(printf '%-40s %s' "${container_name:0:40}" "$container_status")" "OFF")
  fi
done <<<"$containers"
msg_ok "Loaded $((${#menu_items[@]} / 3)) containers"

# Determine container selection based on var_container
if [[ -n "$var_container" ]]; then
  case "$var_container" in
  all)
    # Select all containers with matching tags
    CHOICE=""
    for ((i = 0; i < ${#menu_items[@]}; i += 3)); do
      CHOICE="$CHOICE ${menu_items[$i]}"
    done
    CHOICE=$(echo "$CHOICE" | xargs)
    ;;
  all_running)
    # Select only running containers with matching tags
    CHOICE=""
    for ((i = 0; i < ${#menu_items[@]}; i += 3)); do
      cid="${menu_items[$i]}"
      if pct status "$cid" 2>/dev/null | grep -q "running"; then
        CHOICE="$CHOICE $cid"
      fi
    done
    CHOICE=$(echo "$CHOICE" | xargs)
    ;;
  all_stopped)
    # Select only stopped containers with matching tags
    CHOICE=""
    for ((i = 0; i < ${#menu_items[@]}; i += 3)); do
      cid="${menu_items[$i]}"
      if pct status "$cid" 2>/dev/null | grep -q "stopped"; then
        CHOICE="$CHOICE $cid"
      fi
    done
    CHOICE=$(echo "$CHOICE" | xargs)
    ;;
  *)
    # Assume comma-separated list of container IDs
    CHOICE=$(echo "$var_container" | tr ',' ' ')
    ;;
  esac

  if [[ -z "$CHOICE" ]]; then
    msg_error "No containers matched the selection criteria: $var_container ${var_tags:-community-script|proxmox-helper-scripts}"
    exit 234
  fi
  msg_ok "Selected containers: $CHOICE"
else
  if ((${#menu_items[@]} == 0)); then
    msg_error "No containers with the tags ${tags_formatted} found"
    exit 234
  fi
  CHOICE=$(whiptail --backtitle "Proxmox VE Helper Scripts" --title "LXC App Update" --separate-output \
    --checklist "\nWhich containers? Space selects, Enter continues.\nStopped containers are started and shut down again." 24 76 14 \
    "${menu_items[@]}" 3>&1 1>&2 2>&3) || exit 0
  CHOICE=$(echo $CHOICE)

  if [ -z "$CHOICE" ]; then
    whiptail --title "LXC Container Update" \
      --msgbox "No containers selected!" 10 60
    exit 0
  fi
fi

header_info

# What the caller did not set is asked in one dialog.
OPTION_ITEMS=()
if [[ "$var_dry_run" != "yes" ]]; then
  [[ -n "$var_backup" ]] || OPTION_ITEMS+=("backup" "Back up first, restore if an update fails" "ON")
  [[ -n "$var_unattended" ]] || OPTION_ITEMS+=("unattended" "Do not ask questions during the updates" "ON")
  if ((${#OPTION_ITEMS[@]} > 0)); then
    [[ "$var_continue_on_error" == "yes" || "$CHOICE" != *" "* ]] || OPTION_ITEMS+=("continue" "If one fails, go on with the next container" "ON")
    [[ -n "$var_auto_reboot" ]] || OPTION_ITEMS+=("reboot" "Reboot containers that need it" "OFF")
    OPTIONS=$(whiptail --backtitle "Proxmox VE Helper Scripts" --title "LXC App Update" --notags --separate-output \
      --checklist "\nOptions. Space selects, Enter starts the updates." 14 70 4 "${OPTION_ITEMS[@]}" 3>&1 1>&2 2>&3) || exit 0
    option_on() { grep -qx "$1" <<<"$OPTIONS" && echo yes || echo no; }
    [[ -n "$var_backup" ]] || var_backup=$(option_on backup)
    [[ -n "$var_unattended" ]] || var_unattended=$(option_on unattended)
    [[ "$var_continue_on_error" == "yes" ]] || var_continue_on_error=$(option_on continue)
    [[ -n "$var_auto_reboot" ]] || var_auto_reboot=$(option_on reboot)
  fi
fi

# Determine backup choice based on var_backup
# Dry-run never needs a backup — skip the prompt entirely
if [[ "$var_dry_run" == "yes" ]]; then
  BACKUP_CHOICE="no"
else
  BACKUP_CHOICE="$var_backup"
fi

# Determine unattended update based on var_unattended
# Dry-run never executes updates — skip the prompt entirely
if [[ "$var_dry_run" == "yes" ]]; then
  UNATTENDED_UPDATE="no"
else
  UNATTENDED_UPDATE="$var_unattended"
fi

if [[ -n "$var_update_timeout" && ! "$var_update_timeout" =~ ^[1-9][0-9]*$ ]]; then
  msg_error "var_update_timeout must be a whole number of minutes, got '$var_update_timeout'"
  exit 64
fi

if [ "$BACKUP_CHOICE" == "yes" ]; then
  get_backup_storages

  if [ -z "$STORAGES" ]; then
    msg_error "No storage with 'backup' support found!"
    exit 119
  fi

  # Determine storage based on var_backup_storage
  if [[ -n "$var_backup_storage" ]]; then
    # Validate that the specified storage exists and supports backups
    if grep -qxF -- "$var_backup_storage" <<<"$STORAGES"; then
      STORAGE_CHOICE="$var_backup_storage"
      msg_ok "Using backup storage: $STORAGE_CHOICE"
    else
      msg_error "Specified backup storage '$var_backup_storage' not found or doesn't support backups! Available: $(echo $STORAGES)"
      exit 119
    fi
  else
    MENU_ITEMS=()
    for STORAGE in $STORAGES; do
      MENU_ITEMS+=("$STORAGE" "")
    done

    STORAGE_CHOICE=$(whiptail --title "Select storage device" --menu "Select a storage device (Only storage devices with 'backup' support are listed):" 15 50 5 "${MENU_ITEMS[@]}" 3>&1 1>&2 2>&3)

    if [ -z "$STORAGE_CHOICE" ]; then
      msg_error "No storage selected!"
      exit 0
    fi
  fi
fi

UPDATE_CMD="update;"
if [ "$UNATTENDED_UPDATE" == "yes" ]; then
  UPDATE_CMD="export PHS_SILENT=1;update;"
fi

containers_needing_reboot=()
FINAL_EXIT=0
for container in $CHOICE; do
  if ((FINAL_EXIT != 0)); then
    log_result "$container" "-" "NOT RUN" "Stopped after the failure above"
    continue
  fi
  echo -e "${BL}[INFO]${CL} Updating container $container"
  log_write "Container $container: starting"

  if [ "$BACKUP_CHOICE" == "yes" ]; then
    if ! backup_container $container; then
      log_result "$container" "-" "FAILED" "No backup, so not updated: ${BACKUP_ERROR:0:200}"
      log_write "Container $container: FAILED, no backup, so not updated"
      [[ "$var_continue_on_error" == "yes" ]] || FINAL_EXIT=235
      continue
    fi
  fi

  os=$(pct config "$container" | awk '/^ostype/ {print $2}')
  status=$(pct status $container)
  template=$(pct config $container | grep -q "template:" && echo "true" || echo "false")
  if [ "$template" == "false" ] && [ "$status" == "status: stopped" ]; then
    echo -e "${BL}[Info]${GN} Starting${BL} $container ${CL} \n"
    if ! start_error=$(pct start $container 2>&1); then
      msg_error "Container $container did not start: $(tail -n1 <<<"$start_error")"
      log_result "$container" "-" "FAILED" "Did not start"
      log_write "Container $container: FAILED, did not start:"$'\n'"$start_error"
      [[ "$var_continue_on_error" == "yes" ]] || FINAL_EXIT=235
      continue
    fi
    echo -e "${BL}[Info]${GN} Waiting For${BL} $container${CL}${GN} To Start ${CL} \n"
    wait_for_network "$container" || msg_warn "Container $container cannot resolve raw.githubusercontent.com yet"
  fi

  #0.5) Rewrite a retired Gitea base before anything reads it.
  # Dry-run leaves the container untouched; detect_service still finds /ct/<name>.sh in a Gitea URL.
  if [[ "$var_dry_run" != "yes" ]]; then
    repair_update_url "$container"
  fi

  #1) Detect service using the service name in the update command
  detect_service $container

  #1.1) If update script not detected or service name is invalid, skip
  if [ -z "${service}" ] || ! sanitize_service_name "${service}"; then
    echo -e "${RD}[ERROR]${CL} Could not detect a valid service name for container $container"
    log_result "$container" "(unknown)" "ERROR" "Invalid or missing service name in /usr/bin/update"
    log_write "Container $container: ERROR — invalid or missing service name"
    shutdown_if_started "$container"
    continue
  fi

  resolved_service="$(resolve_service_script "${service}")"
  if [ -z "${resolved_service}" ]; then
    echo -e "${RD}[ERROR]${CL} Service '${service}' does not resolve to ct/${service}.sh"
    log_result "$container" "${service}" "ERROR" "No matching ct/${service}.sh script found"
    log_write "Container $container: ERROR — ct/${service}.sh not found"
    shutdown_if_started "$container"
    continue
  fi
  if [ "${resolved_service}" != "${service}" ]; then
    echo -e "${BL}[INFO]${CL} Script was renamed: ${service} -> ${GN}${resolved_service}${CL}"
    log_write "Container $container: slug ${service} resolved to ${resolved_service}"
    service="${resolved_service}"
  fi

  echo -e "${BL}[INFO]${CL} Detected service: ${GN}${service}${CL}"
  log_write "Container $container: detected service '${service}'"

  #2) Extract service build/update resource requirements from config/installation file
  script=$(curl -fsSL "https://raw.githubusercontent.com/community-scripts/ProxmoxVE/main/ct/${service}.sh")

  #2.1) Check if the script downloaded successfully
  if [ $? -ne 0 ] || [ -z "${script}" ]; then
    echo -e "${RD}[ERROR]${CL} Failed to download ct/${service}.sh"
    log_result "$container" "${service}" "ERROR" "Failed to download ct/${service}.sh"
    log_write "Container $container (${service}): ERROR — failed to download install script"
    shutdown_if_started "$container"
    continue
  fi

  config=$(pct config "$container")
  build_cpu=$(script_default var_cpu)
  build_ram=$(script_default var_ram)
  current_cpu=$(awk '/^cores:/ {print $2}' <<<"$config")
  current_ram=$(awk '/^memory:/ {print $2}' <<<"$config")

  # Only raise, never lower. Without a cores line the container may use all of them.
  raise_args=() reset_args=()
  if [[ -n "$build_cpu" && -n "$current_cpu" ]] && ((build_cpu > current_cpu)); then
    raise_args+=(--cores "$build_cpu") reset_args+=(--cores "$current_cpu")
  fi
  if [[ -n "$build_ram" ]] && ((build_ram > ${current_ram:-512})); then
    raise_args+=(--memory "$build_ram") reset_args+=(--memory "${current_ram:-512}")
  fi

  case "$os" in
  alpine) update_shell=ash ;;
  archlinux | fedora | rocky | centos | alma | ubuntu | debian | devuan | opensuse) update_shell=bash ;;
  *) update_shell="" ;;
  esac
  if [[ -z "$update_shell" ]] && [[ "$var_dry_run" != "yes" ]]; then
    echo -e "${YW}[WARN]${CL} Container $container skipped (unsupported ostype '${os:-unknown}')"
    log_result "$container" "$service" "SKIPPED" "Unsupported ostype '${os:-unknown}'"
    log_write "Container $container ($service): SKIPPED — unsupported ostype '${os:-unknown}'"
    shutdown_if_started "$container"
    continue
  fi

  #3) if build resources are different than run resources, then:
  if ((${#raise_args[@]} > 0)) && [[ "$var_dry_run" != "yes" ]]; then
    bumped_container="$container"
    pct set "$container" "${raise_args[@]}"
  fi

  #3.5) Dry-run: report update availability without applying
  if [[ "$var_dry_run" == "yes" ]]; then
    DRY_RUN_RESULT=""
    dry_run_container "$container" "$service"
    log_result "$container" "$service" "DRY-RUN" "${DRY_RUN_RESULT:-version check only}"
    log_write "Container $container ($service): DRY-RUN — ${DRY_RUN_RESULT:-version check only}"
    shutdown_if_started "$container"
    continue
  fi

  #4) Update service, using the update command
  pct exec "$container" -- touch /tmp/.cs-update-start 2>/dev/null || true
  # Prepend a no-op 'clear' wrapper to PATH so update scripts calling clear
  # don't fail without a TTY — works for all shells incl. ash (no export -f)
  SETUP_CMD="mkdir -p /tmp/.nc; printf '#!/bin/sh\n:\n' > /tmp/.nc/clear; chmod +x /tmp/.nc/clear; export PATH=/tmp/.nc:\$PATH; export TERM=dumb; "
  # timeout runs inside the container: killing pct exec on the host would leave the
  # update running. It does not reach child processes on Alpine (Busybox) or work that
  # the ct script hands to systemd-run or setsid, so there is no limit in these cases.
  update_limit=()
  if [[ -n "$var_update_timeout" && "$UNATTENDED_UPDATE" == "yes" ]]; then
    if [[ "$os" == "alpine" ]]; then
      echo -e "${YW}[WARN]${CL} Container $container: var_update_timeout is not applied to Alpine containers"
    elif grep -qE '^[^#]*\b(systemd-run|setsid)\b' <<<"$script"; then
      echo -e "${YW}[WARN]${CL} Container $container: var_update_timeout is not applied, ct/${service}.sh uses systemd-run or setsid"
    else
      update_limit=(timeout -k 60 "${var_update_timeout}m")
    fi
  fi
  update_out=$(mktemp)
  exit_code=0
  update_start=$SECONDS
  # Unattended: no terminal, so a question fails at once and cannot wait for an answer.
  if [ "$UNATTENDED_UPDATE" == "yes" ]; then
    pct exec "$container" -- "${update_limit[@]}" "$update_shell" -c "${SETUP_CMD}${UPDATE_CMD}" </dev/null 2>&1 | tee "$update_out"
    exit_code=${PIPESTATUS[0]}
  else
    pct exec "$container" -- "$update_shell" -c "${SETUP_CMD}${UPDATE_CMD}" 2>&1 | tee "$update_out"
    exit_code=${PIPESTATUS[0]}
  fi
  # The engine in the container leaves what failed in an .errinfo file; without it
  # the report says only "exit code: 1".
  update_detail=""
  # 124 = stopped by timeout, 137 = killed 60 s later.
  if [[ ${#update_limit[@]} -gt 0 && "$exit_code" =~ ^(124|137)$ ]] && ((SECONDS - update_start >= var_update_timeout * 60)); then
    update_detail="timed out after ${var_update_timeout} min"
  elif [ $exit_code -ne 0 ]; then
    update_detail=$(pct exec "$container" -- sh -c 'f=$(find /root /tmp -maxdepth 1 -name "*.errinfo" -newer /tmp/.cs-update-start 2>/dev/null | head -n1); [ -n "$f" ] || exit 0; m=$(sed -n "s/^MESSAGE=//p" "$f" | head -n1); [ -n "$m" ] || m=$(sed -n "s/^COMMAND=//p" "$f" | head -n1); printf "%s" "$m" | head -c 200' 2>/dev/null || true)
    # Failures before the engine's error handler (the helper, a script fetch, an
    # explicit exit) leave no .errinfo; the last error line printed says what broke.
    if [[ -z "$update_detail" ]]; then
      update_detail=$(sed -e 's/\x1b\[[0-9;?]*[a-zA-Z]//g' "$update_out" | tr '\r' '\n' | grep -E '✖|✘|\[ERROR\]|^E: |[Ee]rror' | tail -n1 | sed 's/^[[:space:]]*//' | head -c 200)
    fi
  fi
  if [[ ! "$exit_code" =~ ^(0|75|113|114)$ ]]; then
    sed -e 's/\x1b\[[0-9;?]*[a-zA-Z]//g' -e 's/\r/\n/g' "$update_out" >"${LOG_FILE%.log}_${container}.log"
    log_write "Container $container: output of the update in ${LOG_FILE%.log}_${container}.log"
  fi
  rm -f "$update_out"

  #5) if build resources are different than run resources, then:
  reset_run_resources

  if pct exec "$container" -- [ -e "/var/run/reboot-required" ]; then
    # Get the container's hostname and add it to the list
    container_hostname=$(pct exec "$container" hostname)
    containers_needing_reboot+=("$container ($container_hostname)")
  fi

  shutdown_if_started "$container"

  if [ $exit_code -eq 0 ]; then
    msg_ok "Updated container $container"
    log_result "$container" "$service" "OK" "Updated successfully"
    log_write "Container $container ($service): OK"
  elif [ $exit_code -eq 75 ]; then
    echo -e "${YW}[WARN]${CL} Container $container skipped (requires interactive mode)"
    log_result "$container" "$service" "SKIPPED" "Requires interactive mode (exit 75)"
    log_write "Container $container ($service): SKIPPED — requires interactive mode"
  elif [ $exit_code -eq 113 ]; then
    echo -e "${YW}[WARN]${CL} Container $container skipped (under-provisioned: increase CPU/RAM to match template)"
    log_result "$container" "$service" "SKIPPED" "Under-provisioned — increase CPU/RAM to match template"
    log_write "Container $container ($service): SKIPPED — under-provisioned"
  elif [ $exit_code -eq 114 ]; then
    echo -e "${YW}[WARN]${CL} Container $container skipped (storage critically low on /boot)"
    log_result "$container" "$service" "SKIPPED" "Storage critically low on /boot (>80%)"
    log_write "Container $container ($service): SKIPPED — storage critically low on /boot"
  elif [ "$BACKUP_CHOICE" == "yes" ]; then
    # vzdump skips volume mount points without backup=1, and pct restore --force deletes them.
    unbacked_mps=$(pct config "$container" | awk -F': ' '/^mp[0-9]+: / && $2 !~ /^\// && $2 !~ /(^|,)backup=1(,|$)/ {printf "%s ", $1}')
    if [[ -n "$unbacked_mps" ]]; then
      msg_error "Update failed for container $container ($service, exit code: $exit_code)${update_detail:+: $update_detail} — not restored automatically: mount points ${unbacked_mps% } are not in the backup and pct restore --force would delete them. Restore the backup from $STORAGE_CHOICE by hand"
      log_result "$container" "$service" "FAILED" "Update failed (exit $exit_code) — not restored, mount points ${unbacked_mps% } not in backup"
      log_write "Container $container ($service): FAILED — not restored, mount points ${unbacked_mps% } not in backup"
      [[ "$var_continue_on_error" == "yes" ]] || FINAL_EXIT=235
      continue
    fi
    msg_error "Update failed for container $container ($service, exit code: $exit_code)${update_detail:+: $update_detail} — attempting restore"
    log_write "Container $container ($service): FAILED (exit $exit_code) — attempting restore"
    msg_info "Restoring LXC $container from backup ($STORAGE_CHOICE)"
    wait
    pct stop $container &>/dev/null || true
    for _ in {1..30}; do
      [[ "$(pct status $container 2>/dev/null)" == "status: stopped" ]] && break
      sleep 1
    done
    if [[ "$(pct status $container 2>/dev/null)" != "status: stopped" ]]; then
      msg_error "Container $container did not stop, so it cannot be restored"
      log_result "$container" "$service" "FAILED" "Update failed (exit $exit_code) — container did not stop for the restore"
      log_write "Container $container ($service): FAILED — container did not stop for the restore"
      [[ "$var_continue_on_error" == "yes" ]] || FINAL_EXIT=235
      continue
    fi
    LXC_STORAGE=$(pct config $container | awk -F '[:,]' '/rootfs/ {print $2}')
    BACKUP_ENTRY=$(pvesm list "$STORAGE_CHOICE" 2>/dev/null | awk -v ctid="$container" '$1 ~ "vzdump-lxc-"ctid"-" || $1 ~ "/ct/"ctid"/" {print $1}' | sort -r | head -n1)
    if [ -z "$BACKUP_ENTRY" ]; then
      msg_error "No backup found in storage $STORAGE_CHOICE for container $container"
      log_result "$container" "$service" "FAILED" "Update failed (exit $exit_code) — no backup found for restore"
      log_write "Container $container ($service): FAILED — no backup found for restore"
      [[ "$var_continue_on_error" == "yes" ]] || FINAL_EXIT=235
      continue
    fi
    # pct restore refuses a protected container; the backup brings the setting back
    protected=$(pct config "$container" | awk '/^protection: / {print $2}')
    [[ "$protected" == "1" ]] && pct set "$container" --protection 0
    restore_output=$(pct restore $container "$BACKUP_ENTRY" --storage $LXC_STORAGE --force 2>&1)
    restorestatus=$?
    if [ $restorestatus -eq 0 ]; then
      pct start $container
      msg_ok "Container $container restored from ${BACKUP_ENTRY}"
      log_result "$container" "$service" "RESTORED" "Update failed (exit $exit_code) — restored from backup"
      log_write "Container $container ($service): RESTORED from $BACKUP_ENTRY"
    else
      [[ "$protected" == "1" ]] && pct set "$container" --protection 1 &>/dev/null
      log_write "Container $container: pct restore failed:"$'\n'"$restore_output"
      msg_error "Restore failed for container $container: $(failure_reason "$restore_output")"
      log_result "$container" "$service" "FAILED" "Update failed (exit $exit_code) — restore also failed"
      log_write "Container $container ($service): FAILED — restore also failed"
      [[ "$var_continue_on_error" == "yes" ]] || FINAL_EXIT=235
      continue
    fi
  else
    msg_error "Update failed for container $container ($service, exit code: $exit_code)${update_detail:+: $update_detail}"
    log_result "$container" "$service" "FAILED" "Exit code $exit_code${update_detail:+: $update_detail}"
    log_write "Container $container ($service): FAILED (exit $exit_code)"
    if [[ "$var_continue_on_error" == "yes" ]]; then
      echo -e "${YW}[WARN]${CL} Continuing to next container (var_continue_on_error=yes)"
    else
      FINAL_EXIT=$exit_code
    fi
  fi
done

wait
echo
if [[ "$var_dry_run" == "yes" ]]; then
  echo -e "${GN}Dry-run complete. No containers were modified.${CL}\n"
else
  echo -e "$(count_results OK) updated, $(count_results 'FAILED|RESTORED|ERROR') failed, $(count_results 'SKIPPED|NOT RUN') not run.\n"
fi

# =============================================================================
# SUMMARY REPORT
# =============================================================================
if [ "${#UPDATE_RESULTS[@]}" -gt 0 ]; then
  SEPARATOR="━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
  HEADER=$(printf "  %-8s  %-22s  %-10s  %s" "CTID" "Service" "Status" "Details")

  # terminal output (with colours)
  echo ""
  echo "$SEPARATOR"
  echo "$HEADER"
  echo "$SEPARATOR"
  for entry in "${UPDATE_RESULTS[@]}"; do
    IFS='|' read -r _ctid _svc _status _details <<<"$entry"
    case "$_status" in
    OK) _color="${GN}" ;;
    FAILED) _color="${RD}" ;;
    RESTORED) _color="${YW}" ;;
    *) _color="${YW}" ;;
    esac
    printf "  %-8s  %-22s  ${_color}%-10s${CL}  %s\n" "$_ctid" "$_svc" "$_status" "$_details"
  done
  echo "$SEPARATOR"
  echo ""
  echo "Full log: $LOG_FILE"
  echo ""

  # append plain-text summary to log file
  {
    echo ""
    echo "Update finished: $(date '+%Y-%m-%d %H:%M:%S')"
    echo "$SEPARATOR"
    echo "$HEADER"
    echo "$SEPARATOR"
    for entry in "${UPDATE_RESULTS[@]}"; do
      IFS='|' read -r _ctid _svc _status _details <<<"$entry"
      printf "  %-8s  %-22s  %-10s  %s\n" "$_ctid" "$_svc" "$_status" "$_details"
    done
    echo "$SEPARATOR"
  } >>"$LOG_FILE"
fi
if [ "${#containers_needing_reboot[@]}" -gt 0 ]; then
  echo -e "${RD}The following containers require a reboot:${CL}"
  for container_name in "${containers_needing_reboot[@]}"; do
    echo "$container_name"
  done

  # Determine reboot choice based on var_auto_reboot
  REBOOT_CHOICE="no"
  if [[ -n "$var_auto_reboot" ]]; then
    REBOOT_CHOICE="$var_auto_reboot"
  else
    echo -ne "${INFO} Do you wish to reboot these containers? <yes/No>  "
    read -r prompt
    if [[ ${prompt,,} =~ ^(yes)$ ]]; then
      REBOOT_CHOICE="yes"
    fi
  fi

  if [[ "$REBOOT_CHOICE" == "yes" ]]; then
    echo -e "${CROSS}${HOLD} ${YWB}Rebooting containers.${CL}"
    for container_name in "${containers_needing_reboot[@]}"; do
      container=$(echo $container_name | cut -d " " -f 1)
      pct reboot ${container}
    done
  fi
fi

exit "$FINAL_EXIT"
