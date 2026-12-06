#!/usr/bin/env bash
_cs_boot="${COMMUNITY_SCRIPTS_CORE_DIR:-$(dirname "${BASH_SOURCE[0]}")/../../core}/core/build.func"
source "$_cs_boot" 2>/dev/null || source <(curl -fsSL "${COMMUNITY_SCRIPTS_CORE_URL:-https://raw.githubusercontent.com/community-scripts/core/main}/core/build.func")
# Copyright (c) 2021-2026 community-scripts ORG
# Author: MickLesk (CanbiZ)
# License: MIT | https://github.com/community-scripts/ProxmoxVE/raw/main/LICENSE
# Source: https://gitlab.com/g33kphr33k/musicgrabber

APP="MusicGrabber"
var_tags="${var_tags:-music;downloader;media}"
var_cpu="${var_cpu:-2}"
var_ram="${var_ram:-2048}"
var_disk="${var_disk:-8}"
var_os="${var_os:-debian}"
var_version="${var_version:-13}"
#var_arm64="${var_arm64:-no}" # unset = ask the user; arm64 uses Debian Chromium instead of Google Chrome, not run yet
var_unprivileged="${var_unprivileged:-1}"

header_info "$APP"
variables
color
catch_errors

function update_script() {
  header_info
  check_container_storage
  check_container_resources

  if [[ ! -d /opt/musicgrabber ]]; then
    msg_error "No ${APP} Installation Found!"
    exit
  fi

  RELEASE=$(get_latest_gl_tag "g33kphr33k/musicgrabber" "v*")
  if [[ "$RELEASE" == "$(cat ~/.musicgrabber 2>/dev/null)" ]] && systemctl is-active -q musicgrabber; then
    msg_ok "No update required. ${APP} is already at ${RELEASE}"
    exit
  fi

  DOCKERFILE="$(curl -fsSL "https://gitlab.com/g33kphr33k/musicgrabber/-/raw/${RELEASE}/Dockerfile")"
  PYTHON_VERSION="$(grep -oP '^FROM python:\K[0-9]+\.[0-9]+' <<<"$DOCKERFILE" | tail -n1 || true)"
  mapfile -t PIP_DEPS < <(awk '{ if (sub(/\\$/, "")) printf "%s ", $0; else print }' <<<"$DOCKERFILE" | sed 's/&&/\n/g' | sed -n -E 's/^(RUN)?[[:space:]]*pip install //p' | tr -d "\"'" | tr -s ' ' '\n' | grep -E '^[A-Za-z0-9][A-Za-z0-9._-]*(\[[A-Za-z0-9,_-]+\])?([~=!<>]=?[^[:space:]]+)?$')
  if [[ -z "$PYTHON_VERSION" || ${#PIP_DEPS[@]} -eq 0 ]]; then
    msg_error "MusicGrabber ${RELEASE} does not name its Python version and packages in the Dockerfile. Nothing was changed."
    exit 250
  fi

  msg_info "Stopping MusicGrabber"
  systemctl stop musicgrabber
  msg_ok "Stopped MusicGrabber"

  setup_uv
  fetch_and_deploy_gh_release "yt-dlp" "yt-dlp/yt-dlp" "singlefile" "latest" "/usr/local/bin" "yt-dlp_$(arch_resolve "linux" "linux_aarch64")"
  fetch_and_deploy_gh_release "deno" "denoland/deno" "prebuild" "latest" "/usr/local/bin" "deno-$(arch_resolve "x86_64" "aarch64")-unknown-linux-gnu.zip"
  CLEAN_INSTALL=1 fetch_and_deploy_gl_tag "musicgrabber" "g33kphr33k/musicgrabber" "$RELEASE"

  msg_info "Updating MusicGrabber"
  cd /opt/musicgrabber
  $STD uv venv --clear --python "$PYTHON_VERSION" .venv
  $STD uv pip install --python .venv/bin/python "${PIP_DEPS[@]}"
  PLAYWRIGHT_BROWSERS_PATH=/opt/ms-playwright $STD .venv/bin/playwright install chromium
  if [[ "$(arch_resolve)" == "amd64" ]]; then
    $STD .venv/bin/sbase get uc_driver stable
  else
    install -m 755 /usr/bin/chromedriver ".venv/lib/python${PYTHON_VERSION}/site-packages/seleniumbase/drivers/uc_driver"
  fi
  $STD .venv/bin/python -c "from pathlib import Path; import seleniumbase; from seleniumbase.undetected.patcher import Patcher; driver = Path(seleniumbase.__file__).parent / 'drivers' / 'uc_driver'; Patcher(executable_path=str(driver)).auto(); driver.chmod(0o755)"
  msg_ok "Updated MusicGrabber"

  FLAC_VERIFIER_VERSION="$(grep -m1 -oP 'flac-verifier/releases/download/v\K[0-9.]+' /opt/musicgrabber/Dockerfile || true)"
  if [[ -n "$FLAC_VERIFIER_VERSION" ]]; then
    CLEAN_INSTALL=1 fetch_and_deploy_from_url "https://github.com/FraysKosher/flac-verifier/releases/download/v${FLAC_VERIFIER_VERSION}/flac-verifier-cli-${FLAC_VERIFIER_VERSION}-$(arch_resolve "x86_64" "aarch64")-unknown-linux-musl.tar.gz" "/opt/flac-verifier"
  else
    msg_warn "MusicGrabber names no FLAC Verifier release, the lossless check stays unavailable"
  fi

  msg_info "Starting MusicGrabber"
  systemctl start musicgrabber
  msg_ok "Started MusicGrabber"
  msg_ok "Updated successfully!"
  exit
}

start
build_container
description

msg_ok "Completed Successfully!\n"
echo -e "${CREATING}${GN}${APP} setup has been successfully initialized!${CL}"
echo -e "${INFO}${YW}Access it using the following URL:${CL}"
echo -e "${GATEWAY}${BGN}http://${IP}:8080${CL}"
