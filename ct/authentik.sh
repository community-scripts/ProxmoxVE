#!/usr/bin/env bash
_cs_boot="${COMMUNITY_SCRIPTS_CORE_DIR:-$(dirname "${BASH_SOURCE[0]}")/../../core}/core/build.func"
source "$_cs_boot" 2>/dev/null || source <(curl -fsSL "${COMMUNITY_SCRIPTS_CORE_URL:-https://raw.githubusercontent.com/community-scripts/core/main}/core/build.func")
# Copyright (c) 2021-2026 community-scripts ORG
# Author: Thieneret
# License: MIT | https://github.com/community-scripts/ProxmoxVE/raw/main/LICENSE
# Source: https://goauthentik.io/ | Github: https://github.com/goauthentik/authentik

APP="authentik"
var_tags="${var_tags:-auth}"
var_cpu="${var_cpu:-4}"
var_ram="${var_ram:-8192}"
var_disk="${var_disk:-16}"
var_os="${var_os:-debian}"
var_version="${var_version:-13}"
var_arm64="${var_arm64:-no}"
var_unprivileged="${var_unprivileged:-1}"

header_info "$APP"
variables
color
catch_errors

function update_script() {
  header_info
  check_container_storage
  check_container_resources

  if [[ ! -d /opt/authentik ]]; then
    msg_error "No authentik Installation Found!"
    exit
  fi

  # An update that did not finish leaves the version it started from in the .pending marker
  VERSION_FILE="$HOME/.authentik"
  if [[ -s $VERSION_FILE.pending ]]; then
    VERSION_FILE="$VERSION_FILE.pending"
  fi
  read -r MAJOR MINOR PATCH <<<"$(sed 's/^version\///; s/\./ /g' "$VERSION_FILE")"

  if [[ $MAJOR == 2026 && $MINOR -lt 5 ]]; then
	msg_error "Updating from version ${MAJOR}.${MINOR}.${PATCH} is not supported. A minimum version of 2026.5.x is required to update. See: https://docs.goauthentik.io/releases/2026.8/"
	exit
  fi

  if [[ $MAJOR == 2026 && $MINOR -lt 11 ]]; then
    BASE_URL="$(yq '.web.base_url // ""' /etc/authentik/config.yml 2>/dev/null)$(grep -s '^AUTHENTIK_WEB__BASE_URL=.' /etc/default/authentik-server || true)"
    BASE_URL+="$(runuser -u postgres -- psql -d authentik -tA -c "SELECT _config->>'authentik_host' FROM authentik_outposts_outpost WHERE managed = 'goauthentik.io/outposts/embedded'" -c "SELECT base_url FROM authentik_tenants_tenant" -c "SELECT base_url FROM authentik_admin_systemsettings" 2>/dev/null | tr -d '[:space:]' || true)"
    if [[ -z $BASE_URL ]]; then
      msg_error "authentik 2026.11 does not start without a base URL. Add AUTHENTIK_WEB__BASE_URL=https://<your authentik address> to /etc/default/authentik-server and /etc/default/authentik-worker, then run the update again."
      exit
    fi
  fi

  msg_info "Update dependencies"
  ensure_dependencies crossbuild-essential-$(arch_resolve) gcc-$(arch_resolve "x86-64" "aarch64")-linux-gnu cmake clang libunwind-18-dev
  msg_ok "Update dependencies"

  NODE_VERSION="26" NODE_MODULE=pnpm@12 setup_nodejs
  $STD uv cache clean
  RUST_PROFILE="minimal" RUST_TOOLCHAIN="stable" setup_rust
  setup_yq

  AUTHENTIK_VERSIONS=("version/2026.11.1")
  # authentik only updates from the previous major release
  if [[ $MAJOR == 2026 && $MINOR -lt 8 ]]; then
    AUTHENTIK_VERSIONS=("version/2026.8.7" "version/2026.11.1")
  fi
  # Source: https://github.com/goauthentik/base-images/blob/main/Makefile#L26
  XMLSEC_VERSION="1.3.13"

  if check_for_gh_release "geoipupdate" "maxmind/geoipupdate"; then
    fetch_and_deploy_gh_release "geoipupdate" "maxmind/geoipupdate" "binary"
  fi

  if check_for_gh_release "xmlsec" "lsh123/xmlsec" "${XMLSEC_VERSION}"; then
    CLEAN_INSTALL=1 fetch_and_deploy_gh_release "xmlsec" "lsh123/xmlsec" "tarball" "${XMLSEC_VERSION}" "/opt/xmlsec"

    msg_info "Updating xmlsec"
    cd /opt/xmlsec
    $STD ./autogen.sh
    $STD make -j $(nproc)
    $STD make check
    $STD make install
    $STD ldconfig
    msg_ok "Updated xmlsec"
  fi

  for AUTHENTIK_VERSION in "${AUTHENTIK_VERSIONS[@]}"; do
    if check_for_gh_release "authentik" "goauthentik/authentik" "${AUTHENTIK_VERSION}"; then
      msg_info "Stopping Services"
      systemctl stop authentik-server authentik-worker
      if [[ $(systemctl is-active authentik-ldap) == active ]]; then
        systemctl stop authentik-ldap
      fi
      if [[ $(systemctl is-active authentik-rac) == active ]]; then
        systemctl stop authentik-rac
      fi
      if [[ $(systemctl is-active authentik-radius) == active ]]; then
        systemctl stop authentik-radius
      fi
      msg_ok "Stopped Services"

      if [[ ! -d /opt/authentik-data/blueprints ]]; then
        msg_info "Moving blueprints to presistent directory"
        cp -r /opt/authentik/blueprints /opt/authentik-data/
        rm -r /opt/authentik/blueprints
        $STD find /opt/authentik-data -path '*/lost+found' -prune -o -exec chown authentik:authentik {} +
        yq -i ".blueprints_dir = \"/opt/authentik-data/blueprints\"" /etc/authentik/config.yml
        msg_ok "blueprints moved to presistent directory"
        msg_warn "The blueprints provided by authentik are always overwritten when updated! Only manually created custom blueprints remain unchanged between updates."
      fi

      CLEAN_INSTALL=1 fetch_and_deploy_gh_release "authentik" "goauthentik/authentik" "tarball" "${AUTHENTIK_VERSION}" "/opt/authentik"
      UV_PYTHON_INSTALL_DIR="/usr/local/bin" PYTHON_VERSION="3.14.10" UV_PROJECT_DIR="/opt/authentik" setup_uv
      GO_VERSION="$(grep -m1 '^go ' /opt/authentik/go.mod | awk '{print $2}')" setup_go

      msg_info "Configuring rust"
      cd /opt/authentik
      $STD rustup install
      $STD rustup default "$(sed -n 's/channel = "\(.*\)"/\1/p' rust-toolchain.toml)"
      msg_ok "Configured rust"

      msg_info "Updating web"
      export NODE_ENV="production"
      cd /opt/authentik
      $STD node ./scripts/node/lint-runtime.ts ./web
      cd /opt/authentik/web
      $STD pnpm install --frozen-lockfile
      $STD pnpm run build
      $STD pnpm run build:sfe
      msg_ok "Updated web"

      msg_info "Updating outposts"
      cd /opt/authentik
      mkdir -p /opt/authentik/bin
      export CGO_ENABLED="1"
      export CC="$(arch_resolve "x86_64" "aarch64")-linux-gnu-gcc"
      $STD go mod download
      $STD go build -o /opt/authentik/bin/ldap ./cmd/ldap
      $STD go build -o /opt/authentik/bin/rac ./cmd/rac
      $STD go build -o /opt/authentik/bin/radius ./cmd/radius
      msg_ok "Updated outposts"

      msg_info "Building binary. It may take more than 10 minutes, please be patient."
      export AWS_LC_FIPS_SYS_CC="clang"
      cd /opt/authentik
      $STD cargo build --package authentik --no-default-features --features core --locked --release
      cp ./target/release/authentik /opt/authentik/bin/
      rm -r ./target
      msg_ok "Built worker"

      msg_info "Updating python server"
      export UV_NO_BINARY_PACKAGE="cryptography lxml python-kadmin-rs xmlsec"
      export UV_COMPILE_BYTECODE="1"
      export UV_LINK_MODE="copy"
      export UV_NATIVE_TLS="1"
      export RUSTUP_PERMIT_COPY_RENAME="true"
      export UV_PYTHON_INSTALL_DIR="/usr/local/bin"
      cd /opt/authentik
      for attempt in 1 2 3; do
        if [[ $attempt -eq 3 ]]; then
          $STD uv sync --locked --no-install-project --no-dev
          break
        fi
        $STD uv sync --locked --no-install-project --no-dev && break
        msg_warn "uv sync attempt $attempt failed, retrying..."
        sleep $((attempt * 15))
      done
      chown -R authentik:authentik /opt/authentik
      msg_ok "Updated python server"

      if [[ $AUTHENTIK_VERSION == "${AUTHENTIK_VERSIONS[-1]}" ]]; then
        # Installs that never set up MaxMind only have its test databases: give them the DB-IP Lite ones authentik's own image ships
        if grep -qs '^AccountID ChangeME' /usr/local/etc/GeoIP.conf && [[ $(yq '.events.context_processors.geoip' /etc/authentik/config.yml) == /opt/authentik-data/geoip/GeoLite2-City.mmdb ]]; then
          yq -i '.events.context_processors.geoip = "/opt/authentik-data/geoip/dbip-city-lite.mmdb"' /etc/authentik/config.yml
          yq -i '.events.context_processors.asn = "/opt/authentik-data/geoip/dbip-asn-lite.mmdb"' /etc/authentik/config.yml
        fi
        if [[ $(yq '.events.context_processors.geoip' /etc/authentik/config.yml) == /opt/authentik-data/geoip/dbip-city-lite.mmdb ]]; then
          msg_info "Updating GeoIP databases"
          mkdir -p /opt/authentik-data/geoip
          for EDITION in city asn; do
            for MONTH in "$(date -u +%Y-%m)" "$(date -u -d "$(date -u +%Y-%m-15) -1 month" +%Y-%m)"; do
              if curl -fsL "https://download.db-ip.com/free/dbip-${EDITION}-lite-${MONTH}.mmdb.gz" | gunzip >"/opt/authentik-data/geoip/dbip-${EDITION}-lite.mmdb.tmp" 2>/dev/null; then
                mv "/opt/authentik-data/geoip/dbip-${EDITION}-lite.mmdb.tmp" "/opt/authentik-data/geoip/dbip-${EDITION}-lite.mmdb"
                break
              fi
            done
          done
          rm -f /opt/authentik-data/geoip/*.tmp
          if [[ -s /opt/authentik-data/geoip/dbip-city-lite.mmdb ]]; then
            msg_ok "Updated GeoIP databases"
          else
            msg_warn "The GeoIP databases could not be downloaded from download.db-ip.com. authentik works without them; the next update tries again."
          fi
        fi
      fi

      cp -r /opt/authentik/blueprints /opt/authentik-data/
      rm -r /opt/authentik/blueprints
      $STD find /opt/authentik-data -path '*/lost+found' -prune -o -exec chown authentik:authentik {} +

      # Also catch installs whose version marker already reads 2026.8.x but whose units were never migrated
      if [[ $MAJOR == 2026 && $MINOR -lt 8 ]] || grep -q "ExecStart=/opt/authentik/authentik-server" /etc/systemd/system/authentik-server.service; then
        msg_info "Updating Worker and Server config (from $MAJOR.$MINOR)"
        cat <<EOF >>/etc/default/authentik-server
RUST_BACKTRACE=full
EOF
        cat <<EOF >>/etc/default/authentik-worker
RUST_BACKTRACE=full
EOF
        msg_ok "Updated Worker and Server config (from $MAJOR.$MINOR)"

        msg_info "Updating services (from $MAJOR.$MINOR)"
        sed -i "s|ExecStart=/opt/authentik/authentik-server|ExecStart=/opt/authentik/bin/authentik server|g" /etc/systemd/system/authentik-server.service
        sed -i "s|ExecStart=/opt/authentik/authentik-worker worker|ExecStart=/opt/authentik/bin/authentik worker|g" /etc/systemd/system/authentik-worker.service
        sed -i "s|ExecStart=/opt/authentik/ldap|ExecStart=/opt/authentik/bin/ldap|g" /etc/systemd/system/authentik-ldap.service
        sed -i "s|ExecStart=/opt/authentik/radius|ExecStart=/opt/authentik/bin/radius|g" /etc/systemd/system/authentik-radius.service
        sed -i "s|ExecStart=/opt/authentik/rac|ExecStart=/opt/authentik/bin/rac|g" /etc/systemd/system/authentik-rac.service
        systemctl daemon-reload
        msg_ok "Updated services (from $MAJOR.$MINOR)"
      fi

      msg_info "Updating Worker and Server config"
      sed -i "s|/dev/shm\/\?$|/dev/shm/authentik-server|g" /etc/default/authentik-server
      sed -i "s|/dev/shm\/\?$|/dev/shm/authentik-worker|g" /etc/default/authentik-worker
      msg_ok "Updated Worker and Server config"

      msg_info "Updating services"
      sed -i 's/authentik Go Server (API Gateway)/authentik Server/g' /etc/systemd/system/authentik-server.service
      if ! grep -qF -- 'ExecStartPre=/usr/bin/mkdir -p "${TMPDIR}"' /etc/systemd/system/authentik-server.service; then
        sed -i '/ExecStart=/i ExecStartPre=/usr/bin/mkdir -p "${TMPDIR}"' /etc/systemd/system/authentik-server.service
      fi
      if ! grep -qF -- 'ExecStartPre=/usr/bin/mkdir -p "${TMPDIR}"' /etc/systemd/system/authentik-worker.service; then
        sed -i '/ExecStart=/i ExecStartPre=/usr/bin/mkdir -p "${TMPDIR}"' /etc/systemd/system/authentik-worker.service
      fi
      systemctl daemon-reload
      msg_ok "Updated services"

      msg_info "Migrating database"
      $STD runuser -u authentik -- bash -c 'set -a; . /etc/default/authentik-server; set +a; mkdir -p "$TMPDIR" "$PROMETHEUS_MULTIPROC_DIR"; cd /opt/authentik && python -m lifecycle.migrate'
      msg_ok "Migrated database"
      # This stage is done: the next one, or the next run, starts from here
      rm -f "$HOME/.authentik.pending"
      read -r MAJOR MINOR PATCH <<<"$(sed 's/^version\///; s/\./ /g' <<<"$AUTHENTIK_VERSION")"

      msg_info "Starting Services"
      systemctl start authentik-server authentik-worker
      if [[ $(systemctl is-enabled authentik-ldap) == enabled ]]; then
        systemctl start authentik-ldap
      fi
      if [[ $(systemctl is-enabled authentik-rac) == enabled ]]; then
        systemctl start authentik-rac
      fi
      if [[ $(systemctl is-enabled authentik-radius) == enabled ]]; then
        systemctl start authentik-radius
      fi
      msg_ok "Started Services"

      msg_info "Waiting for authentik to become ready (up to 300s)"
      CODE=000
      for _ in {1..60}; do
        CODE=$(curl -ksI -m 3 https://127.0.0.1:9443/ | sed -n 's,^HTTP/[0-9.]* \([0-9]\{3\}\).*,\1,p' || true)
        [[ "$CODE" == "200" || "$CODE" == "302" ]] && break
        sleep 5
      done
      if [[ "$CODE" == "200" || "$CODE" == "302" ]]; then
        msg_ok "authentik is responding (HTTP ${CODE})"
      else
        msg_warn "authentik did not start responding (HTTP ${CODE}) within 300s. It may still be booting (migrations after an upgrade can take longer); check: journalctl -eu authentik-server"
      fi
    fi
  done
  msg_ok "Updated successfully!"
  exit
}

start
build_container

msg_info "Attaching data storage volume"
ct_attach_volume 1 /opt/authentik-data
$STD ct_exec bash -c "mkdir -p /opt/authentik-data/{certs,media,geoip,templates}"
# The DB-IP Lite databases authentik's own image ships; DB-IP publishes one edition a month
for EDITION in city asn; do
  for MONTH in "$(date -u +%Y-%m)" "$(date -u -d "$(date -u +%Y-%m-15) -1 month" +%Y-%m)"; do
    if ct_exec bash -c "curl -fsL https://download.db-ip.com/free/dbip-${EDITION}-lite-${MONTH}.mmdb.gz | gunzip >/opt/authentik-data/geoip/dbip-${EDITION}-lite.mmdb.tmp && mv /opt/authentik-data/geoip/dbip-${EDITION}-lite.mmdb.tmp /opt/authentik-data/geoip/dbip-${EDITION}-lite.mmdb" 2>/dev/null; then
      break
    fi
  done
done
$STD ct_exec bash -c "rm -f /opt/authentik-data/geoip/*.tmp; \
  cp -r /opt/authentik/blueprints /opt/authentik-data/; \
  rm -r /opt/authentik/blueprints; \
  find /opt/authentik-data -path '*/lost+found' -prune -o -exec chown authentik:authentik {} +"
msg_ok "Attached data storage volume"
if ! ct_exec test -s /opt/authentik-data/geoip/dbip-city-lite.mmdb; then
  msg_warn "The GeoIP databases could not be downloaded from download.db-ip.com. authentik works without them; the next update tries again."
fi

msg_info "Starting Services"
ct_exec systemctl enable -q --now authentik-server authentik-worker
msg_ok "Started Services"

msg_info "Waiting for authentik to become ready (up to 300s)"
CODE=000
for _ in {1..60}; do
  CODE=$(ct_exec curl -ksI -m 3 https://127.0.0.1:9443/ | sed -n 's,^HTTP/[0-9.]* \([0-9]\{3\}\).*,\1,p' || true)
  [[ "$CODE" == "200" || "$CODE" == "302" ]] && break
  sleep 5
done
if [[ "$CODE" == "200" || "$CODE" == "302" ]]; then
  msg_ok "authentik is responding (HTTP ${CODE})"
else
  msg_warn "authentik did not start responding (HTTP ${CODE}) within 300s. It may still be booting (first boot runs migrations); check inside the container with journalctl -eu authentik-server"
fi

description

msg_ok "Completed successfully!\n"
echo -e "${CREATING}${GN}${APP} setup has been successfully initialized!${CL}"
echo -e "${INFO}${YW}Access it using the following URL:${CL}"
echo -e "${GATEWAY}${BGN}https://${IP}:9443${CL}"
