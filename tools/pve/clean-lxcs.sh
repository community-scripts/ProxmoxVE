#!/usr/bin/env bash

# Copyright (c) 2021-2026 tteck | community-scripts ORG
# Author: tteck (tteckster)
# License: MIT | https://github.com/community-scripts/ProxmoxVE/raw/main/LICENSE

function header_info() {
  clear 2>/dev/null || printf '\033[H\033[2J\033[3J'
  cat <<"EOF"
   ________                    __   _  ________
  / ____/ /__  ____ _____     / /  | |/ / ____/
 / /   / / _ \/ __ `/ __ \   / /   |   / /
/ /___/ /  __/ /_/ / / / /  / /___/   / /___
\____/_/\___/\__,_/_/ /_/  /_____/_/|_\____/

EOF
}

set -eEuo pipefail
BL="\033[36m"
RD="\033[01;31m"
CM='\xE2\x9C\x94\033'
GN="\033[1;92m"
CL="\033[m"

# Telemetry
source <(curl -fsSL "${COMMUNITY_SCRIPTS_CORE_URL:-https://raw.githubusercontent.com/community-scripts/core/main}/api/api.func") 2>/dev/null || true
declare -f init_tool_telemetry &>/dev/null && init_tool_telemetry "clean-lxcs" "pve"

header_info
echo "Loading..."

whiptail --backtitle "Proxmox VE Helper Scripts" --title "Proxmox VE LXC Updater" --yesno "This will clean logs, cache and update package lists on selected LXC Containers. Proceed?" 10 58 || exit 0

NODE=$(hostname)
EXCLUDE_MENU=()
MSG_MAX_LENGTH=0

while read -r TAG ITEM; do
  OFFSET=2
  ((${#ITEM} + OFFSET > MSG_MAX_LENGTH)) && MSG_MAX_LENGTH=${#ITEM}+OFFSET
  EXCLUDE_MENU+=("$TAG" "$ITEM " "OFF")
done < <(pct list | awk 'NR>1')

# Capture the selection; abort cleanly if the user cancels the dialog
# (set -e would otherwise terminate on the failing command substitution).
if ! excluded_containers=$(whiptail --backtitle "Proxmox VE Helper Scripts" --title "Containers on $NODE" --checklist "\nSelect containers to skip from cleaning:\n" \
  16 $((MSG_MAX_LENGTH + 23)) 6 "${EXCLUDE_MENU[@]}" 3>&1 1>&2 2>&3 | tr -d '"'); then
  exit 0
fi

# The failing containers' output, for the user and for the telemetry trace.
RUN_LOG="/tmp/clean-lxcs-$(date +%Y%m%d_%H%M%S).log"
SILENT_LOGFILE="$RUN_LOG"
CLEAN_OUTPUT=$(mktemp)

function run_lxc_clean() {
  local container=$1
  header_info
  name=$(pct exec "$container" -- hostname)

  pct exec "$container" -- sh -c '
    BL="\033[36m"; GN="\033[1;92m"; CL="\033[m"
    name=$(hostname)
    if [ -e /etc/alpine-release ]; then
      printf "%b\n\n" "${BL}[Info]${GN} Cleaning $name (Alpine)${CL}"
      command -v apk >/dev/null && apk cache clean
      find /var/log -type f -delete 2>/dev/null
      find /tmp -mindepth 1 -delete 2>/dev/null
      if command -v apk >/dev/null; then apk update; fi
    elif [ -e /etc/redhat-release ]; then
      printf "%b\n\n" "${BL}[Info]${GN} Cleaning $name (CentOS)${CL}"
      yum clean all
      find /var/log -type f -delete 2>/dev/null
      find /tmp -mindepth 1 -delete 2>/dev/null
      yum update
      yum upgrade -y
    else
      printf "%b\n\n" "${BL}[Info]${GN} Cleaning $name (Debian/Ubuntu)${CL}"
      find /var/cache -type f -delete 2>/dev/null
      find /var/log -type f -delete 2>/dev/null
      find /tmp -mindepth 1 -delete 2>/dev/null
      apt -o DPkg::Lock::Timeout=300 -y --purge autoremove
      apt -o DPkg::Lock::Timeout=300 -y autoclean
      tries=0
      until apt update 2>/tmp/apt-update.err; do
        tries=$((tries + 1))
        if ! grep -q "Could not get lock" /tmp/apt-update.err || [ "$tries" -ge 30 ]; then
          cat /tmp/apt-update.err >&2
          exit 100
        fi
        sleep 10
      done
      cat /tmp/apt-update.err >&2
      rm -f /tmp/apt-update.err
    fi
  ' 2>&1 | tee "$CLEAN_OUTPUT"
}

# record_failure <ctid> <what> [output file] - adds the output's last error line
function record_failure() {
  local name reason=""
  name=$(pct config "$1" 2>/dev/null | awk '/^hostname:/ {print $2}' || true)
  if [[ -s "${3:-}" ]]; then
    reason=$(sed 's/\x1b\[[0-9;]*[a-zA-Z]//g; s/\r//g' "$3" | grep -E '^(E:|ERROR|Error|error)' | tail -n1 || true)
    [[ -n "$reason" ]] || reason=$(sed 's/\x1b\[[0-9;]*[a-zA-Z]//g; s/\r//g' "$3" | grep -v '^[[:space:]]*$' | tail -n1 || true)
    { echo "CT $1${name:+ ($name)}: $2"; tail -n 20 "$3"; echo; } >>"$RUN_LOG"
  fi
  failed_containers+=("$1${name:+ ($name)}: $2${reason:+ - $reason}")
}

failed_containers=()
for container in $(pct list | awk '{if(NR>1) print $1}'); do
  excluded=0
  for ex in $excluded_containers; do
    if [[ "$ex" == "$container" ]]; then
      excluded=1
      break
    fi
  done
  if [[ "$excluded" -eq 1 ]]; then
    header_info
    echo -e "${BL}[Info]${GN} Skipping ${BL}$container${CL}"
    sleep 1
    continue
  fi

  os=$(pct config "$container" | awk '/^ostype/ {print $2}')
  # Supported: debian, ubuntu, alpine, centos
  if [ "$os" != "debian" ] && [ "$os" != "ubuntu" ] && [ "$os" != "alpine" ] && [ "$os" != "centos" ]; then
    header_info
    echo -e "${BL}[Info]${GN} Skipping ${RD}$container is not Debian, Ubuntu, Alpine or Red Hat Compatible${CL} \n"
    sleep 1
    continue
  fi

  if ! status=$(pct status "$container" 2>&1); then
    record_failure "$container" "pct status failed: $status"
    continue
  fi
  template=$(pct config "$container" | grep -q "template:" && echo "true" || echo "false")

  if [ "$template" == "false" ] && [ "$status" == "status: stopped" ]; then
    echo -e "${BL}[Info]${GN} Starting${BL} $container ${CL} \n"
    if ! pct start "$container" >"$CLEAN_OUTPUT" 2>&1; then
      cat "$CLEAN_OUTPUT"
      record_failure "$container" "did not start" "$CLEAN_OUTPUT"
      continue
    fi
    echo -e "${BL}[Info]${GN} Waiting For${BL} $container${CL}${GN} To Start ${CL} \n"
    sleep 5
    rc=0
    run_lxc_clean "$container" || rc=$?
    [ "$rc" -eq 0 ] || record_failure "$container" "cleaning exited with $rc" "$CLEAN_OUTPUT"
    echo -e "${BL}[Info]${GN} Shutting down${BL} $container ${CL} \n"
    pct shutdown "$container" &
  elif [ "$status" == "status: running" ]; then
    rc=0
    run_lxc_clean "$container" || rc=$?
    [ "$rc" -eq 0 ] || record_failure "$container" "cleaning exited with $rc" "$CLEAN_OUTPUT"
  fi
done

wait
rm -f "$CLEAN_OUTPUT"
header_info
if [ "${#failed_containers[@]}" -gt 0 ]; then
  echo -e "${RD}Cleaning failed in these containers:${CL}"
  printf '%s\n' "${failed_containers[@]}"
  echo ""
  [ -s "$RUN_LOG" ] && echo -e "Their output: $RUN_LOG\n"
  printf -v CS_ERROR_MSG '%s; ' "${failed_containers[@]}"
  CS_ERROR_MSG="Cleaning failed in ${#failed_containers[@]} container(s): ${CS_ERROR_MSG%; }"
  # One code shared by every failed container is the real one (100 is apt), not "1".
  codes=$(printf '%s\n' "${failed_containers[@]}" | sed -n 's/^[^:]*: cleaning exited with \([0-9]*\).*/\1/p')
  if [[ -n "$codes" && $(wc -l <<<"$codes") -eq ${#failed_containers[@]} && $(sort -u <<<"$codes" | wc -l) -eq 1 ]]; then
    exit "$(head -n1 <<<"$codes")"
  fi
  exit 1
fi
echo -e "${GN} Finished, Selected Containers Cleaned. ${CL} \n"
