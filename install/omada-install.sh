#!/usr/bin/env bash

# Copyright (c) 2021-2026 tteck
# Author: tteck (tteckster)
# License: MIT | https://github.com/community-scripts/ProxmoxVE/raw/main/LICENSE
# Source: https://www.tp-link.com/us/support/download/omada-software-controller/

source /dev/stdin <<<"$FUNCTIONS_FILE_PATH"
color
verb_ip6
catch_errors
setting_up_container
network_check
update_os

msg_info "Installing Dependencies"
$STD apt install -y jsvc
msg_ok "Installed Dependencies"

JAVA_VERSION="21" setup_java

if [[ "$(arch_resolve)" == "arm64" ]] || lscpu | grep -q 'avx'; then
  MONGO_VERSION="8.0" setup_mongodb
else
  msg_error "No AVX detected (CPU-Flag)! We have discontinued support for this. You are welcome to try it manually with a Debian LXC, but due to the many issues with Omada, we currently only support AVX CPUs."
  exit 10
fi

if ! dpkg -l | grep -q 'libssl1.1'; then
  msg_info "Installing libssl (if needed)"
  # libssl1.1 is bullseye's last build, and the pinned filename rotted twice over:
  # the point release moves on its own schedule, and bullseye left
  # security.debian.org when its LTS ended. Take the newest build from whichever
  # pool still carries one instead of hardcoding a name.
  LIBSSL_ARCH=$(arch_resolve)
  LIBSSL_URL=""
  LIBSSL_DEB=""
  for POOL in \
    "https://security.debian.org/debian-security/pool/updates/main/o/openssl" \
    "https://archive.debian.org/debian-security/pool/updates/main/o/openssl" \
    "https://archive.debian.org/debian/pool/main/o/openssl"; do
    FOUND=$(curl -fsSL "$POOL/" | grep -oE "libssl1\.1_[^\"<>]+_${LIBSSL_ARCH}\.deb" | sort -V | tail -n1 || true)
    [[ -z "$FOUND" ]] && continue
    # Newest across every pool, not the first hit: the security archive still
    # only carries buster, whose 1.1.1n is older than bullseye's 1.1.1w.
    if [[ -z "$LIBSSL_DEB" || "$(printf '%s\n%s\n' "$LIBSSL_DEB" "$FOUND" | sort -V | tail -n1)" == "$FOUND" ]]; then
      LIBSSL_DEB="$FOUND"
      LIBSSL_URL="$POOL/$FOUND"
    fi
  done
  if [[ -z "$LIBSSL_URL" ]]; then
    msg_error "No libssl1.1 package for ${LIBSSL_ARCH} found in any Debian pool"
    exit 1
  fi
  curl_download "/tmp/libssl.deb" "$LIBSSL_URL"
  $STD dpkg -i /tmp/libssl.deb
  rm -f /tmp/libssl.deb
  msg_ok "Installed libssl1.1"
fi

msg_info "Installing Omada Controller"
omada_release=$(
  user_agent="Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.5 Safari/605.1.15"
  for url in \
    "https://support.omadanetworks.com/en/product/omada-software-controller/?resourceType=download" \
    "https://support.omadanetworks.com/en/download/software/omada-controller/"; do
    page=$(curl -fsSL --max-time 30 -A "$user_agent" "$url") || continue
    printf '%s\n' "$page"
  done | tr "\"'" '\n' |
    sed -nE 's|^https://static\.tp-link\.com/upload/software/[[:alnum:]_/-]+_v([0-9]+(\.[0-9]+)+)_linux_x64(_[0-9]+)?\.deb$|\1 &|p' |
    sort -V | tail -n1
)
if [[ -z "$omada_release" ]]; then
  msg_error "Could not find an Omada Controller Debian package on either download page"
  exit 1
fi
read -r omada_version omada_url <<<"$omada_release"
(
  omada_pkg=$(mktemp ./omada-XXXXXXXX.deb)
  trap 'rm -f -- "$omada_pkg"' EXIT
  curl_download "$omada_pkg" "$omada_url"
  $STD dpkg -i "$omada_pkg"
)
echo "$omada_version" >"$HOME/.omada"
msg_ok "Installed Omada Controller"

motd_ssh
customize
cleanup_lxc
