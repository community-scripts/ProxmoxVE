#!/usr/bin/env bash

# Copyright (c) 2021-2026 tteck | community-scripts ORG
# Author: tteck (tteckster) | MickLesk (CanbiZ)
# License: MIT | https://github.com/community-scripts/ProxmoxVE/raw/main/LICENSE

set -uo pipefail

function header_info {
  clear
  cat <<"EOF"
   __ __         __    ___           __
  / // /__  ___ / /_  / _ )___ _____/ /____ _____
 / _  / _ \(_-</ __/ / _  / _ `/ __/  '_/ // / _ \
/_//_/\___/___/\__/ /____/\_,_/\__/_/\_\\_,_/ .__/
                                           /_/
EOF
}

if [[ "$(id -u)" -ne 0 ]] || ! command -v pveversion >/dev/null; then
  echo "Run this as root on a Proxmox VE host."
  exit 1
fi

source <(curl -fsSL "${COMMUNITY_SCRIPTS_CORE_URL:-https://raw.githubusercontent.com/community-scripts/core/main}/api/api.func") 2>/dev/null || true
declare -f init_tool_telemetry &>/dev/null && init_tool_telemetry "host-backup" "pve"

STATE_DIR="/usr/local/community-scripts/host-backup"
CONF="${STATE_DIR}/settings"
RUNNER="${STATE_DIR}/run"
CRON_FILE="/etc/cron.d/community-scripts-host-backup"
NODE="$(hostname -s)"
BASE="" STORAGE="" MOUNT="" KEEP=7
SOURCES=()

function ask {
  local kind="$1" title="$2" text="$3" height="$4"
  shift 4
  whiptail --backtitle "Proxmox VE Helper Scripts" --title "$title" "${OPTS[@]}" "--$kind" "$text" "$height" 78 "$@" 3>&1 1>&2 2>&3
}
OPTS=()

function note {
  ask msgbox "$1" "\n$2" "$(($(echo -e "$2" | fold -s -w 72 | wc -l) + 8))"
}

function load_settings {
  local key value
  SOURCES=()
  [[ -r "$CONF" ]] || return 1
  while IFS="=" read -r key value; do
    case "$key" in
    base) BASE="$value" ;;
    storage) STORAGE="$value" ;;
    mount) MOUNT="$value" ;;
    keep) KEEP="$value" ;;
    source) SOURCES+=("$value") ;;
    esac
  done <"$CONF"
  [[ -n "$BASE" && ${#SOURCES[@]} -gt 0 ]]
}

function save_settings {
  mkdir -p "$STATE_DIR"
  {
    printf 'base=%s\nstorage=%s\nmount=%s\nkeep=%s\n' "$BASE" "$STORAGE" "$MOUNT" "$KEEP"
    printf 'source=%s\n' "${SOURCES[@]}"
  } >"$CONF"
}

function mount_of { findmnt -nro TARGET -T "$1" 2>/dev/null | tail -n1; }

# An unmounted share leaves an empty folder behind; writing there would fill the root disk.
function check_destination {
  if [[ -n "$STORAGE" ]] && ! pvesm status --storage "$STORAGE" 2>/dev/null | awk '$3 == "active" {found=1} END {exit !found}'; then
    echo "Storage '$STORAGE' is not available."
    return 1
  fi
  if [[ ! -d "$BASE" || "$(mount_of "$BASE")" != "$MOUNT" ]]; then
    echo "$BASE is not mounted."
    return 1
  fi
}

function write_host_info {
  local cmd
  apt-mark showmanual >"$1/packages.txt" 2>/dev/null
  for cmd in "pveversion -v" "lsblk -o NAME,SIZE,TYPE,FSTYPE,UUID,MOUNTPOINT,MODEL" "df -hTl" "ip -br addr" "pvs" "vgs" "lvs" "zpool status" "zfs list" "qm list" "pct list"; do
    command -v "${cmd%% *}" >/dev/null || continue
    printf '### %s\n' "$cmd"
    timeout 30 $cmd 2>&1
    echo
  done >"$1/host.txt"
}

# Runs in a subshell so its cleanup trap stays its own. Prints the file name, problems go to stderr.
function create_backup() (
  umask 077
  work="" tmp="" folder="$BASE/host-backup"
  trap 'rm -rf -- "$work" "$tmp"' EXIT
  trap 'exit 130' INT TERM HUP

  check_destination >&2 || exit 1
  if ! mkdir -p "$folder" || ! tmp="$(mktemp "$folder/.host-backup.XXXXXXXX")"; then
    echo "Cannot write to $folder." >&2
    exit 1
  fi
  work="$(mktemp -d)" && mkdir "$work/host-info" || exit 1

  sources=()
  for path in "${SOURCES[@]}"; do
    if [[ -e "$path" ]]; then
      sources+=("${path#/}")
    else
      echo "Skipped, does not exist: $path" >&2
    fi
  done
  if ((${#sources[@]} == 0)); then
    echo "Nothing to back up." >&2
    exit 1
  fi

  need="$(cd / && du -scxk --exclude=root/.cache --exclude="root/host-restore-*" "${sources[@]}" 2>/dev/null | awk 'END {print $1}')"
  free="$(df -Pk "$folder" | awk 'NR == 2 {print $4}')"
  if ((need > free)); then
    echo "Not enough space in $folder: up to $((need / 1024)) MB needed, $((free / 1024)) MB free." >&2
    exit 1
  fi

  write_host_info "$work/host-info"
  if [[ " ${sources[*]} " == *" etc/pve "* ]] && ! sqlite3 /var/lib/pve-cluster/config.db ".backup '$work/host-info/config.db'" 2>/dev/null; then
    echo "The Proxmox database could not be copied; the files in /etc/pve are included." >&2
  fi

  LC_ALL=C tar -czf "$tmp" --one-file-system --anchored --exclude=root/.cache --exclude="root/host-restore-*" \
    --exclude="${folder#/}/host-backup_*" --exclude="${folder#/}/.host-backup.*" \
    -C / "${sources[@]}" -C "$work" host-info 2>"$work/tar.log"
  rc=$?
  grep -vE 'etc/pve/?: file is on a different filesystem|socket ignored' "$work/tar.log" >&2
  if ((rc > 1)) || ! tar -tzf "$tmp" >/dev/null; then
    echo "The backup could not be written." >&2
    exit 1
  fi
  file="$folder/host-backup_${NODE}_$(date +%Y-%m-%d_%H%M%S)${1:-}.tar.gz"
  mv -T -- "$tmp" "$file" || exit 1
  echo "$file"
)

function run_scheduled {
  local log old
  if ! load_settings || ! log="$(create_backup _auto 2>&1)"; then
    printf 'The scheduled host backup of %s failed.\n%s\n' "$NODE" "${log:-No settings found in $CONF.}"
    exit 1
  fi
  old=("$BASE/host-backup/host-backup_${NODE}_"*_auto.tar.gz)
  if ((${#old[@]} > KEEP)); then
    rm -f -- "${old[@]:0:${#old[@]}-KEEP}"
  fi
}

function on_network {
  [[ "$(findmnt -nro FSTYPE -T "$1" 2>/dev/null | tail -n1)" =~ ^(nfs|cifs|smb|ceph|fuse\.(ceph|sshfs|glusterfs|rclone)) ]]
}

function storage_path {
  awk -v id="$1" '/^[a-z]+: / {hit = ($2 == id)} hit && $1 == "path" {sub(/^[ \t]*path[ \t]+/, ""); print; exit}' /etc/pve/storage.cfg
}

function choose_destination {
  local id status free path place choice menu=() local_menu=()
  while read -r id _ status _ _ free _; do
    [[ "$status" == "active" ]] || continue
    path="$(storage_path "$id")"
    [[ -d "${path:=/mnt/pve/$id}" ]] || continue
    if on_network "$path"; then
      menu+=("$id" "$(numfmt --from-unit=1024 --to=iec "$free") free, on the network")
    else
      local_menu+=("$id" "$(numfmt --from-unit=1024 --to=iec "$free") free, on this host")
    fi
  done < <(pvesm status --content backup 2>/dev/null | tail -n +2)
  menu+=("${local_menu[@]}" "other" "Another folder, e.g. a USB disk")

  [[ -n "$STORAGE" ]] && OPTS=(--default-item "$STORAGE")
  choice="$(ask menu "Destination" "\nWhere should the backup go? Best is a place that survives this host." 18 8 "${menu[@]}")"
  place=$?
  OPTS=()
  ((place == 0)) || return 1

  if [[ "$choice" == "other" ]]; then
    path="$(ask inputbox "Destination" "\nFull path of the folder. A subfolder 'host-backup' is used in it." 11 "${BASE:-/mnt/}")" || return 1
    if [[ "$path" != /* || ! -d "$path" ]]; then
      note "Destination" "This folder does not exist: $path"
      return 1
    fi
    STORAGE=""
    BASE="$(realpath -- "$path")"
  else
    STORAGE="$choice"
    BASE="$(storage_path "$choice")"
    BASE="${BASE:-/mnt/pve/$choice}"
  fi
  MOUNT="$(mount_of "$BASE")"
}

function choose_sources {
  local -A label=(
    [/etc/pve]="Proxmox: guest settings, storages, users"
    [/etc]="System: network, disks, SSH, accounts"
    [/root]="Home of root: scripts, SSH keys"
    [/usr/local]="Self-installed programs and scripts"
    [/var/spool/cron]="Cron jobs"
    [/opt]="Extra software"
  )
  local all=(/etc/pve /etc /root /usr/local /var/spool/cron /opt) selected=("${SOURCES[@]}")
  local path state choice menu
  ((${#selected[@]})) || selected=(/etc/pve /etc /root /usr/local /var/spool/cron)
  for path in "${selected[@]}"; do
    [[ -n "${label[$path]:-}" ]] || all+=("$path")
  done

  while true; do
    menu=()
    for path in "${all[@]}"; do
      [[ -e "$path" ]] || continue
      state=OFF
      [[ $'\n'"$(printf '%s\n' "${selected[@]}")"$'\n' == *$'\n'"$path"$'\n'* ]] && state=ON
      menu+=("$path" "$(printf '%5s  %s' "$(cd / && du -sxh --exclude=root/.cache --exclude="root/host-restore-*" "${path#/}" 2>/dev/null | cut -f1)" "${label[$path]:-Added by you}")" "$state")
    done
    menu+=("add" "       Add another file or folder" OFF)
    OPTS=(--separate-output)
    choice="$(ask checklist "Contents" "\nWhat should be saved? Space selects, Enter continues.\nGuest disks are not part of this, use Datacenter > Backup for them." 20 9 "${menu[@]}")"
    state=$?
    OPTS=()
    ((state == 0)) || return 1
    mapfile -t selected < <(grep -vx "add" <<<"$choice" | grep .)

    if grep -qx "add" <<<"$choice"; then
      path="$(ask inputbox "Contents" "\nFull path of the file or folder:" 10 "/")" || continue
      if [[ "$path" != /* || ! -e "$path" || "$(realpath -- "$path")" == "/" ]]; then
        note "Contents" "This cannot be added: $path"
        continue
      fi
      path="$(realpath -- "$path")"
      [[ $'\n'"$(printf '%s\n' "${all[@]}")"$'\n' == *$'\n'"$path"$'\n'* ]] || all+=("$path")
      selected+=("$path")
    elif ((${#selected[@]} == 0)); then
      note "Contents" "Select at least one entry."
    else
      SOURCES=("${selected[@]}")
      return 0
    fi
  done
}

function setup { choose_destination && choose_sources && save_settings; }

function backup_now {
  local file text log
  load_settings || setup || return
  header_info
  echo -e "\nSaving ${SOURCES[*]}\nto $BASE/host-backup ...\n"
  log="$(mktemp)"
  if file="$(create_backup 2>"$log")"; then
    text="Saved, $(du -h "$file" | cut -f1):\n$file\n\nIt contains keys and password hashes, so keep it private."
    on_network "$BASE" || text+="\n\nThe backup is on this host. Copy it to another machine too."
    [[ -s "$log" ]] && text+="\n\nNotes:\n$(head -n 8 "$log")"
    note "Backup finished" "$text"
  else
    note "Backup failed" "$(tail -n 8 "$log")"
  fi
  rm -f "$log"
}

function unpack {
  local files file choice target need free problem menu
  if ! load_settings; then
    choose_destination || return
  fi
  while true; do
    if ! problem="$(check_destination)"; then
      note "Unpack a backup" "$problem"
    fi
    shopt -s nullglob
    files=("$BASE/host-backup/host-backup_"*.tar.gz "$BASE/host-backup_"*.tar.gz)
    shopt -u nullglob
    menu=()
    for ((choice = ${#files[@]} - 1; choice >= 0; choice--)); do
      file="$(basename "${files[choice]}" .tar.gz)"
      menu+=("$choice" "$(printf '%-52s %5s' "${file#host-backup_}" "$(du -h "${files[choice]}" | cut -f1)")")
    done
    menu+=("other" "Look somewhere else")
    OPTS=(--notags)
    choice="$(ask menu "Unpack a backup" "\nBackups in $BASE: ${#files[@]}" 20 10 "${menu[@]}")"
    need=$?
    OPTS=()
    ((need == 0)) || return
    [[ "$choice" == "other" ]] || break
    choose_destination || return
  done

  file="${files[choice]}"
  target="/root/host-restore-$(date +%Y-%m-%d_%H%M%S)"
  header_info
  echo -e "\nUnpacking $(basename "$file") ..."
  need="$(tar -tzvf "$file" | awk '{sum += $3} END {printf "%d", sum / 1024}')" || need=""
  free="$(df -Pk /root | awk 'NR == 2 {print $4}')"
  if [[ -z "$need" ]]; then
    note "Unpack a backup" "The file is damaged:\n$file"
  elif ((need > free)); then
    note "Unpack a backup" "Not enough space in /root: $((need / 1024)) MB needed, $((free / 1024)) MB free."
  elif ! mkdir -m 700 "$target" || ! tar -xzf "$file" -C "$target"; then
    note "Unpack a backup" "Not everything could be unpacked to\n$target"
  else
    note "Unpacked" "Nothing on this host was changed. The files are in\n$target\n
etc/pve/nodes/*/qemu-server   VM settings
etc/pve/nodes/*/lxc           container settings
etc/pve/storage.cfg           storages
etc/network/interfaces        network
host-info                     packages, disks, guest list\n
Copy back single files, never the whole etc/pve folder."
  fi
}

function schedule_text {
  case "$(awk '$6 == "root" {print $5}' "$CRON_FILE" 2>/dev/null)" in
  "*") echo "every day at 03:00" ;;
  0) echo "every Sunday at 03:00" ;;
  *) echo "off" ;;
  esac
}

function schedule {
  local choice day="*" keep
  choice="$(ask menu "Automatic backup" "\nNow: $(schedule_text)\nIf a backup fails, Proxmox sends root a mail." 14 3 \
    "daily" "Every day at 03:00" "weekly" "Every Sunday at 03:00" "off" "No automatic backup")" || return
  if [[ "$choice" == "off" ]]; then
    rm -f "$CRON_FILE" "$RUNNER"
    return
  fi
  load_settings || setup || return
  keep="$(ask inputbox "Automatic backup" "\nHow many automatic backups should be kept? Older ones are deleted.\nBackups you start yourself always stay." 12 "$KEEP")" || return
  if [[ ! "$keep" =~ ^[1-9][0-9]{0,2}$ ]]; then
    note "Automatic backup" "Enter a number from 1 to 999. Nothing was changed."
    return
  fi
  KEEP="$keep"
  save_settings
  [[ "$choice" == "weekly" ]] && day=0
  {
    printf '#!/usr/bin/env bash\nset -uo pipefail\n'
    printf 'CONF="%s"\nNODE="$(hostname -s)"\nBASE="" STORAGE="" MOUNT="" KEEP=7\n' "$CONF"
    declare -f load_settings mount_of check_destination write_host_info create_backup run_scheduled
    echo run_scheduled
  } >"$RUNNER"
  chmod 700 "$RUNNER"
  printf 'PATH=/usr/sbin:/usr/bin:/sbin:/bin\n0 3 * * %s root %s\n' "$day" "$RUNNER" >"$CRON_FILE"
  note "Automatic backup" "The host is now saved $(schedule_text) to\n$BASE/host-backup\nThe last $KEEP automatic backups are kept."
}

while true; do
  if load_settings; then
    summary="Destination: $BASE/host-backup\nContents:    ${SOURCES[*]}"
  else
    summary="Saves the settings of this Proxmox host, so you can set it up again\nafter a failure. VMs and containers themselves are not included."
  fi
  OPTS=(--cancel-button "Exit")
  choice="$(ask menu "Host Backup: $NODE" "\n$summary" 18 4 \
    "1" "Back up now" \
    "2" "Change destination and contents" \
    "3" "Unpack a backup" \
    "4" "Automatic backup: $(schedule_text)")" || break
  OPTS=()
  case "$choice" in
  1) backup_now ;;
  2) setup ;;
  3) unpack ;;
  4) schedule ;;
  esac
done
clear
