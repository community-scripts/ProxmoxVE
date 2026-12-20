#!/usr/bin/env bash

# Copyright (c) 2021-2026 community-scripts ORG
# Author: Arubinu
# License: MIT | https://github.com/community-scripts/ProxmoxVE/raw/main/LICENSE
# Source: https://docs.pangolin.net/ | Github: https://github.com/fosrl/newt

source /dev/stdin <<<"$FUNCTIONS_FILE_PATH"
color
verb_ip6
catch_errors
setting_up_container
network_check
update_os

NEWT_AGENT="${var_newt_agent:-}"
if [[ -z "$NEWT_AGENT" ]]; then
  read -rp "Connector: newt or cli (Pangolin CLI) [newt]: " NEWT_AGENT || true
fi
NEWT_AGENT="${NEWT_AGENT:-newt}"
if [[ "$NEWT_AGENT" != "newt" && "$NEWT_AGENT" != "cli" ]]; then
  msg_error "Unknown connector '${NEWT_AGENT}', use newt or cli. Aborting."
  exit 64
fi

NEWT_ID="${NEWT_ID:-${var_newt_id:-}}"
[[ -n "$NEWT_ID" ]] || read -rp "Site ID (from your Pangolin dashboard): " NEWT_ID || true
NEWT_SECRET="${NEWT_SECRET:-${var_newt_secret:-}}"
if [[ -z "$NEWT_SECRET" ]]; then
  read -rsp "Site Secret: " NEWT_SECRET || true
  echo
fi
PANGOLIN_ENDPOINT="${PANGOLIN_ENDPOINT:-${var_newt_endpoint:-}}"
[[ -n "$PANGOLIN_ENDPOINT" ]] || read -rp "Pangolin endpoint (e.g. https://pangolin.example.com): " PANGOLIN_ENDPOINT || true

if [[ -z "$NEWT_ID" || -z "$NEWT_SECRET" || -z "$PANGOLIN_ENDPOINT" ]]; then
  msg_error "Site ID, Secret and Endpoint are all required. Aborting."
  exit 64
fi

if [[ "$NEWT_AGENT" == "cli" ]]; then
  fetch_and_deploy_gh_release "pangolin-cli" "fosrl/cli" "singlefile" "latest" "/opt/pangolin-cli" "pangolin-cli_linux_$(arch_resolve)"
  ln -sf /opt/pangolin-cli/pangolin-cli /usr/local/bin/pangolin

  msg_info "Configuring Pangolin CLI"
  mkdir -p /etc/pangolin
  cat <<EOF >/etc/pangolin/pangolin-site.env
SITE_ID=${NEWT_ID}
SITE_SECRET=${NEWT_SECRET}
PANGOLIN_ENDPOINT=${PANGOLIN_ENDPOINT}
EOF
  chmod 600 /etc/pangolin/pangolin-site.env
  msg_ok "Configured Pangolin CLI"

  msg_info "Creating Service"
  cat <<EOF >/etc/systemd/system/pangolin-site.service
[Unit]
Description=Pangolin Site (Pangolin CLI)
Wants=network-online.target
After=network-online.target

[Service]
Type=simple
EnvironmentFile=/etc/pangolin/pangolin-site.env
ExecStart=/usr/local/bin/pangolin up site
Restart=always
RestartSec=2
UMask=0077
PrivateTmp=true

[Install]
WantedBy=multi-user.target
EOF
  systemctl enable -q --now pangolin-site
  msg_ok "Created Service"
else
  fetch_and_deploy_gh_release "newt" "fosrl/newt" "singlefile" "latest" "/opt/newt" "newt_linux_$(arch_resolve)"
  ln -sf /opt/newt/newt /usr/local/bin/newt

  msg_info "Configuring Newt"
  mkdir -p /etc/newt
  cat <<EOF >/etc/newt/newt.env
NEWT_ID=${NEWT_ID}
NEWT_SECRET=${NEWT_SECRET}
PANGOLIN_ENDPOINT=${PANGOLIN_ENDPOINT}
EOF
  chmod 600 /etc/newt/newt.env
  msg_ok "Configured Newt"

  msg_info "Creating Service"
  cat <<EOF >/etc/systemd/system/newt.service
[Unit]
Description=Newt (Pangolin tunnel client)
Wants=network-online.target
After=network-online.target

[Service]
Type=simple
EnvironmentFile=/etc/newt/newt.env
ExecStart=/usr/local/bin/newt
Restart=always
RestartSec=2
UMask=0077
PrivateTmp=true

[Install]
WantedBy=multi-user.target
EOF
  systemctl enable -q --now newt
  msg_ok "Created Service"
fi

motd_ssh
customize
cleanup_lxc
