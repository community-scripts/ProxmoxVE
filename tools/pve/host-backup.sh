#!/usr/bin/env bash

# Copyright (c) 2021-2026 tteck | community-scripts ORG
# Author: tteck (tteckster)
# License: MIT | https://github.com/community-scripts/ProxmoxVE/raw/main/LICENSE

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

# Telemetry
source <(curl -fsSL "${COMMUNITY_SCRIPTS_CORE_URL:-https://raw.githubusercontent.com/community-scripts/core/main}/api/api.func") 2>/dev/null || true
declare -f init_tool_telemetry &>/dev/null && init_tool_telemetry "host-backup" "pve"

# Function to perform backup
function perform_backup {
  local BACKUP_PATH
  local DIR
  local BACKUP_FILE tmp_file
  local selected_directories=()

  # Get backup path from user
  BACKUP_PATH=$(whiptail --backtitle "Proxmox VE Helper Scripts" --inputbox "\nDefaults to /root/\ne.g. /mnt/backups/" 11 68 --title "Directory to backup to:" 3>&1 1>&2 2>&3) || return

  # Default to /root/ if no input
  BACKUP_PATH="${BACKUP_PATH:-/root/}"
  BACKUP_PATH="${BACKUP_PATH%/}/"
  if [[ ! -d "$BACKUP_PATH" ]]; then
    whiptail --msgbox "Backup directory not found: $BACKUP_PATH" 10 68
    return 1
  fi

  # Get directory to work in from user
  DIR=$(whiptail --backtitle "Proxmox VE Helper Scripts" --inputbox "\nDefaults to /etc/\ne.g. /root/, /var/lib/pve-cluster/ etc." 11 68 --title "Directory to work in:" 3>&1 1>&2 2>&3) || return

  # Default to /etc/ if no input
  DIR="${DIR:-/etc/}"
  DIR="${DIR%/}/"
  if [[ ! -d "$DIR" ]]; then
    whiptail --msgbox "Source directory not found: $DIR" 10 68
    return 1
  fi

  # Use indices so filenames never have to be parsed from whiptail's output.
  local entries=() menu=("ALL" "Backup all folders" "OFF")
  local entry selection="" index
  for entry in "$DIR"*; do
    [[ -e "$entry" || -L "$entry" ]] || continue
    menu+=("${#entries[@]}" "$entry" "OFF")
    entries+=("$entry")
  done

  while [[ -z "$selection" ]]; do
    selection=$(whiptail --backtitle "Proxmox VE Host Backup" --title "Working in the ${DIR} directory " --notags --separate-output --checklist \
      "\nSelect what files/directories to backup:\n" 16 90 6 "${menu[@]}" 3>&1 1>&2 2>&3) || return
  done

  while IFS= read -r index; do
    if [[ "$index" == "ALL" ]]; then
      for entry in "${entries[@]}"; do
        [[ -d "$entry" ]] && selected_directories+=("$entry/")
      done
      break
    fi
    selected_directories+=("${entries[index]}")
  done <<<"$selection"
  if ((${#selected_directories[@]} == 0)); then
    whiptail --msgbox "No folders to back up in $DIR" 10 68
    return 1
  fi

  # Perform the backup
  header_info
  printf 'This will create a backup in\e[1;33m %s \e[0mfor these files and directories:\n' "$BACKUP_PATH"
  printf '  %s\n' "${selected_directories[@]}"
  read -rp "Press ENTER to continue..." || return
  header_info
  echo "Working..."
  BACKUP_FILE="${BACKUP_PATH}$(hostname)${DIR//\//-}backup-$(date +%Y_%m_%dT%H_%M).tar.gz"
  if ! tmp_file=$(mktemp -- "${BACKUP_PATH}.host-backup.XXXXXXXX"); then
    whiptail --msgbox "Could not create a backup in $BACKUP_PATH" 10 68
    return 1
  fi
  if ! tar -czf "$tmp_file" --absolute-names -- "${selected_directories[@]}" || ! mv -T -- "$tmp_file" "$BACKUP_FILE"; then
    rm -f -- "$tmp_file"
    whiptail --msgbox "Backup failed. Could not save $BACKUP_FILE" 10 68
    return 1
  fi
  header_info
  printf '\nFinished. Backup saved to %s\n' "$BACKUP_FILE"
  echo -e "\e[1;33m \nA backup is rendered ineffective when it remains stored on the host.\n \e[0m"
  sleep 2
}

# Main script execution loop
while true; do
  if (whiptail --backtitle "Proxmox VE Helper Scripts" --title "Proxmox VE Host Backup" --yesno "This will create backups for particular files and directories located within a designated directory. Proceed?" 10 88); then
    perform_backup
  else
    break
  fi
done
