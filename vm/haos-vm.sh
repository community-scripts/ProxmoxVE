#!/usr/bin/env bash
# Copyright (c) 2021-2026 tteck
# Author: tteck (tteckster) | MickLesk (CanbiZ)
# License: MIT | https://github.com/community-scripts/ProxmoxVE/raw/main/LICENSE

COMMUNITY_SCRIPTS_URL="${COMMUNITY_SCRIPTS_URL:-https://raw.githubusercontent.com/community-scripts/ProxmoxVE/main}"
source <(curl -fsSL "${COMMUNITY_SCRIPTS_CORE_URL:-https://raw.githubusercontent.com/community-scripts/core/main}/pve/vm-core.func")
load_functions

GEN_MAC=02:$(openssl rand -hex 5 | awk '{print toupper($0)}' | sed 's/\(..\)/\1:/g; s/.$//')
RANDOM_UUID="$(cat /proc/sys/kernel/random/uuid)"
METHOD=""
APP="Home Assistant OS"
APP_TYPE="vm"
NSAPP="haos-vm"
var_os="homeassistant"
DISK_SIZE="32G"

for channel in stable beta dev; do
  channel_version=$(curl -fsSL "https://raw.githubusercontent.com/home-assistant/version/master/${channel}.json" | grep '"ova"' | cut -d '"' -f 4) || channel_version=""
  [ -n "$channel_version" ] || channel_version=$(curl -fsSL "https://version.home-assistant.io/${channel}.json" | grep '"ova"' | cut -d '"' -f 4) || channel_version=""
  printf -v "$channel" '%s' "$channel_version"
done
if [ -z "$stable" ]; then
  echo -e "Could not determine the current Home Assistant OS release."
  exit 1
fi
beta="${beta:-$stable}"
dev="${dev:-$stable}"
HA=$(echo "\033[1;34m")

THIN="discard=on,ssd=1,"

header_info
echo -e "\n Loading..."
set -e
trap 'error_handler $LINENO "$BASH_COMMAND"' ERR
trap cleanup EXIT
trap 'post_update_to_api "failed" "130"' SIGINT
trap 'post_update_to_api "failed" "143"' SIGTERM
trap 'post_update_to_api "failed" "129"; exit 129' SIGHUP

TEMP_DIR=$(mktemp -d)
pushd $TEMP_DIR >/dev/null

# Whether the host CPU has every flag a QEMU CPU model needs. host and the
# kvm64 default (empty) run anywhere.
function host_supports_cpu_model() {
  local flags f need=()
  flags=" $(grep -m1 '^flags' /proc/cpuinfo | cut -d: -f2) "
  local v2=(cx16 lahf_lm popcnt sse4_1 sse4_2 ssse3)
  local v3=(avx avx2 bmi1 bmi2 f16c fma abm movbe xsave)
  local v4=(avx512f avx512bw avx512cd avx512dq avx512vl)
  case "$1" in
  "" | host | kvm64) return 0 ;;
  x86-64-v2) need=("${v2[@]}") ;;
  x86-64-v2-AES) need=("${v2[@]}" aes) ;;
  x86-64-v3) need=("${v2[@]}" "${v3[@]}") ;;
  x86-64-v4) need=("${v2[@]}" "${v3[@]}" "${v4[@]}") ;;
  *) return 0 ;;
  esac
  for f in "${need[@]}"; do
    [[ "$flags" == *" $f "* ]] || return 1
  done
}

# Pick the highest portable CPU model the host supports instead of host: a
# named model keeps live migration safe and avoids passing through flags of
# unusual CPUs. x86-64-v3 exposes AVX2, which some add-ons need. x86-64-v4
# (AVX-512) is left out: nothing in Home Assistant needs it and it narrows the
# nodes a VM can migrate to. Falls back to kvm64 (empty) on pre-v2 CPUs.
function detect_cpu_model() {
  local model
  for model in x86-64-v3 x86-64-v2-AES x86-64-v2; do
    if host_supports_cpu_model "$model"; then
      echo "$model"
      return 0
    fi
  done
}

# A lower model than detected is fine (it only hides features); one the host
# cannot provide would leave a VM that does not start.
function check_cpu_model() {
  [[ "$(vm_arch)" == "amd64" ]] || return 0
  local model="${CPU_TYPE# -cpu }" best
  if ! host_supports_cpu_model "$model"; then
    best="$(detect_cpu_model)"
    msg_error "The host CPU ($(grep -m1 'model name' /proc/cpuinfo | cut -d: -f2 | xargs)) does not support the ${model} CPU model. Choose host, ${best:-kvm64} or a lower model."
    exit 106
  fi
}

function default_settings() {
  BRANCH="$stable"
  var_version="${BRANCH}"
  VMID=$(get_valid_nextid)
  vm_apply_machine_type "q35"
  DISK_SIZE="32G"
  DISK_CACHE=""
  HN="homeassistant"
  CPU_MODEL="$(detect_cpu_model)"
  CPU_TYPE="${CPU_MODEL:+ -cpu $CPU_MODEL}"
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
  if vm_dialog radiolist "Homeassistant OS Version" --cancel-button Exit-Script "Choose Version" 10 58 3 \
    "$stable" "Stable  " ON \
    "$beta" "Beta  " OFF \
    "$dev" "Dev  " OFF; then
    BRANCH="$VM_DIALOG_RESULT"
    var_version="${BRANCH}"
    echo -e "${DGN}Using HAOS Version: ${BGN}$BRANCH${CL}"
  else
    exit_script
  fi

  vm_prompt_vmid "${VMID:-$(get_valid_nextid)}"
  vm_prompt_machine_type "q35"
  vm_prompt_disk_size "$DISK_SIZE" "Set Disk Size in GiB (e.g., 10, 20)"
  vm_prompt_disk_cache "writethrough"
  vm_prompt_hostname "homeassistant"
  vm_prompt_cpu_model "$(detect_cpu_model)"
  vm_prompt_cpu_cores "2"
  vm_prompt_ram "4096"
  vm_prompt_bridge "vmbr0"
  vm_prompt_mac "$GEN_MAC"
  vm_prompt_vlan
  vm_prompt_mtu
  vm_prompt_verbose "no"
  vm_prompt_start_vm "yes"

  if vm_confirm_advanced_settings "Ready to create Homeassistant OS ${BRANCH} VM?"; then
    echo -e "${CREATING}${BOLD}${DGN}Creating a Homeassistant OS VM using the above advanced settings${CL}"
  else
    header_info
    echo -e "${ADVANCED}${BOLD}${RD}Using Advanced Settings${CL}"
    advanced_settings
  fi
}

# HAOS runs without AVX2, but some add-ons (Music Assistant, for example)
# require it. A guest only sees AVX2 when the host CPU has it and the VM CPU
# model passes it through (host, x86-64-v3 or x86-64-v4; kvm64 and the
# x86-64-v2 models hide it).
function check_avx2() {
  [[ "$(vm_arch)" == "amd64" ]] || return 0
  local reason
  if ! grep -qw avx2 /proc/cpuinfo; then
    reason="The host CPU ($(grep -m1 'model name' /proc/cpuinfo | cut -d: -f2 | xargs)) does not support AVX2."
  else
    case "${CPU_TYPE# -cpu }" in
    host | x86-64-v3 | x86-64-v4) return 0 ;;
    *) reason="The CPU model $(vm_cpu_model_label) hides AVX2 from the VM. Select host (or x86-64-v3 if the host supports it) to pass it through." ;;
    esac
  fi
  msg_warn "${reason} Home Assistant OS works without AVX2, but some add-ons (e.g. Music Assistant) require it and will not run."
  [[ "${VM_UNATTENDED:-0}" == "1" ]] && return 0
  if ! vm_dialog yesno "NO AVX2" "${reason}

Home Assistant OS works without AVX2, but some add-ons (e.g. Music Assistant) require it and will not run.

Continue anyway?" 15 68; then
    exit_script "Aborted: no AVX2 available to the VM"
  fi
}

vm_preflight
vm_start_script "Use Default Settings?" 10 58
check_cpu_model
check_avx2
post_to_api_vm

vm_select_storage "$HN"

var_version="${BRANCH}"
msg_info "Retrieving the URL for Home Assistant ${BRANCH} Disk Image"
if [ "$BRANCH" == "$dev" ]; then
  URL="https://os-artifacts.home-assistant.io/${BRANCH}/haos_ova-${BRANCH}.qcow2.xz"
else
  URL="https://github.com/home-assistant/operating-system/releases/download/${BRANCH}/haos_ova-${BRANCH}.qcow2.xz"
fi

CACHE_FILE="$(vm_image_cache_path "$URL")"
msg_ok "${CL}${BL}${URL}${CL}"

ALT_URL="https://os-artifacts.home-assistant.io/${BRANCH}/haos_ova-${BRANCH}.qcow2.xz"
if ! vm_fetch_image "$URL" "$CACHE_FILE" --cache --verify-xz; then
  [ "$URL" != "$ALT_URL" ] && vm_fetch_image "$ALT_URL" "$CACHE_FILE" --cache --verify-xz || exit 115
fi

msg_info "Creating Home Assistant OS VM shell"
qm create $VMID${MACHINE} -bios ovmf -agent 1 -tablet 0 -localtime 1 ${CPU_TYPE} \
  -cores "$CORE_COUNT" -memory "$RAM_SIZE" -name "$HN" -tags community-script \
  -net0 "virtio,bridge=$BRG,macaddr=$MAC$VLAN$MTU" -onboot 1 -ostype l26 -scsihw virtio-scsi-pci >/dev/null
msg_ok "Created VM shell"

vm_extract_image "$CACHE_FILE" || exit 115
FILE_IMG="$VM_IMAGE_FILE"

vm_import_disk "$VMID" "$FILE_IMG" "$STORAGE" raw || exit 226

rm -f "$FILE_IMG"

msg_info "Attaching EFI and root disk"
qm set $VMID \
  --efidisk0 ${STORAGE}:0,efitype=4m \
  --scsi0 ${VM_IMPORTED_DISK},${DISK_CACHE}ssd=1,discard=on \
  --boot order=scsi0 \
  --serial0 socket >/dev/null
qm set $VMID --agent enabled=1 >/dev/null
msg_ok "Attached EFI and root disk"

vm_resize_disk

set_description
msg_ok "Created Homeassistant OS VM ${CL}${BL}(${HN})"

# vm_fetch_image --cache keeps it, as it does for every other VM script.
if [[ "${VM_KEEP_IMAGE:-yes}" != "yes" ]]; then
  rm -f "$CACHE_FILE"
  msg_ok "Deleted cached image"
fi

if [ "$START_VM" == "yes" ]; then
  msg_info "Starting Home Assistant OS VM"
  $STD qm start $VMID
  msg_ok "Started Home Assistant OS VM"
fi
post_update_to_api "done" "none"
msg_ok "Completed successfully!\n"
