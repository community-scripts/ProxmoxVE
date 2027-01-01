#!/usr/bin/env bash

# Copyright (c) 2021-2026 community-scripts ORG
# Author: MickLesk (CanbiZ)
# License: MIT | https://github.com/community-scripts/ProxmoxVE/raw/main/LICENSE
# Source: https://github.com/freqtrade/freqtrade

source /dev/stdin <<<"$FUNCTIONS_FILE_PATH"
color
verb_ip6
catch_errors
setting_up_container
network_check
update_os

PYTHON_VERSION="3.13" setup_uv
check_for_gh_release "freqtrade" "freqtrade/freqtrade" "${var_appversion:-}"

msg_info "Installing Freqtrade ${CHECK_UPDATE_RELEASE}"
$STD uv venv --python 3.13 /opt/freqtrade/.venv
$STD uv pip install --python /opt/freqtrade/.venv/bin/python --only-binary ta-lib "freqtrade==${CHECK_UPDATE_RELEASE}"
ln -sf /opt/freqtrade/.venv/bin/freqtrade /usr/local/bin/freqtrade
cat <<EOF >~/.freqtrade
${CHECK_UPDATE_RELEASE}
EOF
msg_ok "Installed Freqtrade ${CHECK_UPDATE_RELEASE}"

msg_info "Installing FreqUI"
$STD freqtrade install-ui
msg_ok "Installed FreqUI"

msg_info "Configuring Freqtrade"
$STD freqtrade create-userdir --userdir /opt/freqtrade_data
cat <<EOF >/opt/freqtrade_data/config.json
{
  "bot_name": "freqtrade",
  "user_data_dir": "/opt/freqtrade_data",
  "db_url": "sqlite:////opt/freqtrade_data/tradesv3.dryrun.sqlite",
  "dry_run": true,
  "dry_run_wallet": 1000,
  "initial_state": "running",
  "max_open_trades": 3,
  "stake_currency": "USDT",
  "stake_amount": "unlimited",
  "tradable_balance_ratio": 0.99,
  "fiat_display_currency": "USD",
  "cancel_open_orders_on_exit": false,
  "trading_mode": "spot",
  "margin_mode": "",
  "unfilledtimeout": {
    "entry": 10,
    "exit": 10,
    "exit_timeout_count": 0,
    "unit": "minutes"
  },
  "entry_pricing": {
    "price_side": "same",
    "use_order_book": true,
    "order_book_top": 1,
    "price_last_balance": 0.0,
    "check_depth_of_market": {
      "enabled": false,
      "bids_to_ask_delta": 1
    }
  },
  "exit_pricing": {
    "price_side": "same",
    "use_order_book": true,
    "order_book_top": 1
  },
  "exchange": {
    "name": "binance",
    "key": "",
    "secret": "",
    "ccxt_config": {},
    "ccxt_async_config": {},
    "pair_whitelist": [
      "BTC/USDT",
      "ETH/USDT",
      "SOL/USDT",
      "XRP/USDT",
      "ADA/USDT"
    ],
    "pair_blacklist": []
  },
  "pairlists": [
    {
      "method": "StaticPairList"
    }
  ],
  "telegram": {
    "enabled": false,
    "token": "",
    "chat_id": ""
  },
  "api_server": {
    "enabled": true,
    "listen_ip_address": "0.0.0.0",
    "listen_port": 8080,
    "verbosity": "error",
    "enable_openapi": false,
    "jwt_secret_key": "$(random_password 48)",
    "ws_token": "$(random_password 32)",
    "CORS_origins": [],
    "username": "freqtrader",
    "password": "$(random_password)"
  },
  "force_entry_enable": false,
  "internals": {
    "process_throttle_secs": 5
  }
}
EOF
chmod 600 /opt/freqtrade_data/config.json
msg_ok "Configured Freqtrade"

msg_info "Creating Service"
cat <<EOF >/etc/systemd/system/freqtrade.service
[Unit]
Description=Freqtrade Trading Bot
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
WorkingDirectory=/opt/freqtrade_data
ExecStart=/opt/freqtrade/.venv/bin/freqtrade trade --config /opt/freqtrade_data/config.json --strategy SampleStrategy
Restart=on-failure
RestartSec=10

[Install]
WantedBy=multi-user.target
EOF
systemctl enable -q --now freqtrade
msg_ok "Created Service"

motd_ssh
customize
cleanup_lxc
