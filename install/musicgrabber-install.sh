#!/usr/bin/env bash

# Copyright (c) 2021-2026 community-scripts ORG
# Author: MickLesk (CanbiZ)
# License: MIT | https://github.com/community-scripts/ProxmoxVE/raw/main/LICENSE
# Source: https://gitlab.com/g33kphr33k/musicgrabber

source /dev/stdin <<<"$FUNCTIONS_FILE_PATH"
color
verb_ip6
catch_errors
setting_up_container
network_check
update_os

msg_info "Installing Dependencies"
$STD apt install -y \
  libchromaprint-tools \
  xauth \
  xvfb
msg_ok "Installed Dependencies"

setup_ffmpeg
fetch_and_deploy_gh_release "yt-dlp" "yt-dlp/yt-dlp" "singlefile" "latest" "/usr/local/bin" "yt-dlp_$(arch_resolve "linux" "linux_aarch64")"
fetch_and_deploy_gh_release "deno" "denoland/deno" "prebuild" "latest" "/usr/local/bin" "deno-$(arch_resolve "x86_64" "aarch64")-unknown-linux-gnu.zip"
fetch_and_deploy_gl_tag "musicgrabber" "g33kphr33k/musicgrabber" "v*"

DOCKERFILE="$(</opt/musicgrabber/Dockerfile)"
PYTHON_VERSION="$(grep -oP '^FROM python:\K[0-9]+\.[0-9]+' <<<"$DOCKERFILE" | tail -n1 || true)"
mapfile -t PIP_DEPS < <(awk '{ if (sub(/\\$/, "")) printf "%s ", $0; else print }' <<<"$DOCKERFILE" | sed 's/&&/\n/g' | sed -n -E 's/^(RUN)?[[:space:]]*pip install //p' | tr -d "\"'" | tr -s ' ' '\n' | grep -E '^[A-Za-z0-9][A-Za-z0-9._-]*(\[[A-Za-z0-9,_-]+\])?([~=!<>]=?[^[:space:]]+)?$')
if [[ -z "$PYTHON_VERSION" || ${#PIP_DEPS[@]} -eq 0 ]]; then
  msg_error "MusicGrabber's Dockerfile does not name its Python version and packages"
  exit 250
fi
setup_uv

msg_info "Setting up MusicGrabber"
cd /opt/musicgrabber
$STD uv venv --python "$PYTHON_VERSION" .venv
$STD uv pip install --python .venv/bin/python "${PIP_DEPS[@]}"
PLAYWRIGHT_BROWSERS_PATH=/opt/ms-playwright $STD .venv/bin/playwright install --with-deps chromium
msg_ok "Set up MusicGrabber"

msg_info "Installing Browser for SeleniumBase"
if [[ "$(arch_resolve)" == "amd64" ]]; then
  setup_deb822_repo \
    "google-chrome" \
    "https://dl.google.com/linux/linux_signing_key.pub" \
    "https://dl.google.com/linux/chrome/deb/" \
    "stable"
  $STD apt install -y google-chrome-stable
  rm -f /etc/apt/sources.list.d/google-chrome.list
  $STD .venv/bin/sbase get uc_driver stable
else
  $STD apt install -y chromium chromium-driver
  install -m 755 /usr/bin/chromedriver ".venv/lib/python${PYTHON_VERSION}/site-packages/seleniumbase/drivers/uc_driver"
fi
$STD .venv/bin/python -c "from pathlib import Path; import seleniumbase; from seleniumbase.undetected.patcher import Patcher; driver = Path(seleniumbase.__file__).parent / 'drivers' / 'uc_driver'; Patcher(executable_path=str(driver)).auto(); driver.chmod(0o755)"
msg_ok "Installed Browser for SeleniumBase"

FLAC_VERIFIER_VERSION="$(grep -m1 -oP 'flac-verifier/releases/download/v\K[0-9.]+' /opt/musicgrabber/Dockerfile || true)"
if [[ -n "$FLAC_VERIFIER_VERSION" ]]; then
  fetch_and_deploy_from_url "https://github.com/FraysKosher/flac-verifier/releases/download/v${FLAC_VERIFIER_VERSION}/flac-verifier-cli-${FLAC_VERIFIER_VERSION}-$(arch_resolve "x86_64" "aarch64")-unknown-linux-musl.tar.gz" "/opt/flac-verifier"
else
  msg_warn "MusicGrabber names no FLAC Verifier release, the lossless check stays unavailable"
fi

msg_info "Configuring MusicGrabber"
mkdir -p /opt/musicgrabber_data/music
cat <<EOF >/opt/musicgrabber_data/.env
MUSIC_DIR=/opt/musicgrabber_data/music
DB_PATH=/opt/musicgrabber_data/music_grabber.db
LISTEN_ADDR=0.0.0.0
LISTEN_PORT=8080
PLAYWRIGHT_BROWSERS_PATH=/opt/ms-playwright
PYTHONUNBUFFERED=1
EOF
msg_ok "Configured MusicGrabber"

msg_info "Creating Service"
cat <<EOF >/etc/systemd/system/musicgrabber.service
[Unit]
Description=MusicGrabber
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
WorkingDirectory=/opt/musicgrabber
EnvironmentFile=/opt/musicgrabber_data/.env
Environment=PATH=/opt/musicgrabber/.venv/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
ExecStartPre=-/usr/bin/timeout 45 /usr/local/bin/yt-dlp -U
ExecStart=/opt/musicgrabber/.venv/bin/uvicorn app:app --host \${LISTEN_ADDR} --port \${LISTEN_PORT}
Restart=on-failure
RestartSec=5

[Install]
WantedBy=multi-user.target
EOF
systemctl enable -q --now musicgrabber
msg_ok "Created Service"

motd_ssh
customize
cleanup_lxc
