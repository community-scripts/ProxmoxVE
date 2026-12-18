#!/usr/bin/env bash

# Copyright (c) 2021-2026 community-scripts ORG
# Author: michelroegl-brunner
# License: MIT | https://github.com/community-scripts/ProxmoxVE/raw/main/LICENSE
# Source: https://www.kali.org/

COMMUNITY_SCRIPTS_URL="${COMMUNITY_SCRIPTS_URL:-https://raw.githubusercontent.com/community-scripts/ProxmoxVE/main}"
source <(curl -fsSL "${COMMUNITY_SCRIPTS_CORE_URL:-https://raw.githubusercontent.com/community-scripts/core/main}/pve/vm-core.func")
load_functions

GEN_MAC=02:$(openssl rand -hex 5 | awk '{print toupper($0)}' | sed 's/\(..\)/\1:/g; s/.$//')
RANDOM_UUID="$(cat /proc/sys/kernel/random/uuid)"
METHOD=""
APP="Kali Linux"
APP_TYPE="vm"
NSAPP="kalilinux-vm"
var_os="kali"
var_version=" "
THIN="discard=on,ssd=1,"

header_info
echo -e "\n Loading..."
set -Eeo pipefail
shopt -s inherit_errexit
trap 'error_handler $LINENO "$BASH_COMMAND"' ERR
trap cleanup EXIT
trap 'post_update_to_api "failed" "130"' SIGINT
trap 'post_update_to_api "failed" "143"' SIGTERM
trap 'post_update_to_api "failed" "129"; exit 129' SIGHUP

vm_require_arch amd64

TEMP_DIR=$(mktemp -d)
pushd "$TEMP_DIR" >/dev/null

function default_settings() {
  VMID=$(get_valid_nextid)
  vm_apply_machine_type "q35"
  DISK_SIZE="86G"
  DISK_CACHE=""
  HN="kali"
  CPU_TYPE=" -cpu host"
  CORE_COUNT="2"
  RAM_SIZE="4096"
  BRG="vmbr0"
  MAC="$GEN_MAC"
  VLAN=""
  MTU=""
  START_VM="yes"
  METHOD="default"
  vm_echo_default_settings
}

function advanced_settings() {
  METHOD="advanced"
  vm_prompt_vmid "${VMID:-$(get_valid_nextid)}"
  vm_prompt_machine_type "q35"
  vm_prompt_disk_size "86G" "Set Disk Size in GiB (the Kali image is 86 GB; smaller values are ignored)"
  vm_prompt_disk_cache "none"
  vm_prompt_hostname "kali"
  vm_prompt_cpu_model "host"
  vm_prompt_cpu_cores "2"
  vm_prompt_ram "4096"
  vm_prompt_bridge "vmbr0"
  vm_prompt_mac "$GEN_MAC"
  vm_prompt_vlan
  vm_prompt_mtu
  vm_prompt_keyboard
  vm_prompt_verbose "no"
  vm_prompt_start_vm "yes"

  if vm_confirm_advanced_settings "Ready to create a Kali Linux VM?"; then
    echo -e "${CREATING}${BOLD}${DGN}Creating a Kali Linux VM using the above advanced settings${CL}"
  else
    header_info
    echo -e "${ADVANCED}${BOLD}${RD}Using Advanced Settings${CL}"
    advanced_settings
  fi
}

vm_preflight
vm_start_script "Use Default Settings?\n\nDefaults:\n• 2 CPU Cores (Host model)\n• 4 GB RAM\n• 86 GB Disk\n• Xfce desktop" 14 58
post_to_api_vm

vm_select_storage "$HN"
vm_require_tools 7z || exit 1

msg_info "Retrieving the URL for the Kali Linux QEMU image"
if ! vm_latest_from_index "https://cdimage.kali.org/current/SHA256SUMS" 'kali-linux-\K[0-9]+\.[0-9]+[a-z]?(?=-qemu-amd64\.7z$)'; then
  exit 115
fi
KALI_VERSION="$VM_INDEX_LATEST"
var_version="$KALI_VERSION"
URL="https://cdimage.kali.org/current/kali-linux-${KALI_VERSION}-qemu-amd64.7z"
CACHE_FILE="$(vm_image_cache_path "$URL")"
msg_ok "${CL}${BL}${URL}${CL}"

[[ -s "$CACHE_FILE" ]] || msg_warn "Downloading the Kali Linux QEMU image (approximately 3.6 GB, this may take a while)"
vm_fetch_image "$URL" "$CACHE_FILE" --cache --checksum-url "https://cdimage.kali.org/current/SHA256SUMS" \
  --min-bytes $((1024 * 1024 * 1024)) || exit 115

IMAGE_DIR="${VM_IMAGE_TMP_DIR:-/var/lib/vz/template/tmp}"
FILE_IMG="${IMAGE_DIR}/kali-linux-${KALI_VERSION}-qemu-amd64.qcow2"
mkdir -p "$IMAGE_DIR"
msg_info "Extracting the Kali Linux QEMU image"
$STD 7z e -y -o"$IMAGE_DIR" "$CACHE_FILE" "*.qcow2"
if [[ ! -s "$FILE_IMG" ]]; then
  msg_error "$(basename "$CACHE_FILE") holds no $(basename "$FILE_IMG")"
  exit 115
fi
msg_ok "Extracted ${CL}${BL}$(basename "$FILE_IMG")${CL}"

vm_claim_vmid
msg_info "Creating a Kali Linux VM"
# The QEMU image boots through GRUB on an MBR disk, so it stays on SeaBIOS.
qm create "$VMID"${MACHINE} -agent enabled=1 -tablet 1 -localtime 1 ${CPU_TYPE} \
  -cores "$CORE_COUNT" -memory "$RAM_SIZE" -name "$HN" -tags community-script \
  -net0 "virtio,bridge=$BRG,macaddr=$MAC$VLAN$MTU" -onboot 1 -ostype l26 -scsihw virtio-scsi-single \
  -vga qxl >/dev/null
vm_mark_created
msg_ok "Created a Kali Linux VM"

vm_import_disk "$VMID" "$FILE_IMG" "$STORAGE" || exit 226
rm -f "$FILE_IMG"

msg_info "Attaching the Kali Linux disk"
qm set "$VMID" --scsi0 "${VM_IMPORTED_DISK},${DISK_CACHE:-}${THIN%,}" --boot order=scsi0 >/dev/null
msg_ok "Attached the Kali Linux disk"

vm_resize_disk scsi0 "$DISK_SIZE"

set_description
msg_ok "Created a Kali Linux VM ${CL}${BL}(${HN})"

if [[ "${VM_KEEP_IMAGE:-yes}" != "yes" ]]; then
  rm -f "$CACHE_FILE"
  msg_ok "Deleted the cached Kali Linux image"
fi

vm_start_vm "Kali Linux VM"
vm_print_summary "Version=${KALI_VERSION}" "Desktop=Xfce" "Login=kali / kali"
vm_next_steps \
  "Open the VM Console in Proxmox (noVNC or SPICE) and log in to the Xfce desktop as kali / kali." \
  "Change the password right away with: passwd" \
  "Update the system with: sudo apt update && sudo apt full-upgrade -y" \
  "If you gave the disk more than 86 GB, grow the root filesystem: sudo apt install -y cloud-guest-utils && sudo growpart /dev/sda 1 && sudo resize2fs /dev/sda1"
vm_finish "Kali Linux VM created; log in from the Proxmox console."
