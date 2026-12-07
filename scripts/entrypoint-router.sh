#!/bin/sh
# Aspia Router 容器啟動腳本：負責首次初始化、公開金鑰複製與環境變數同步。
set -eu

# shellcheck source=/usr/local/lib/aspia/lib-ini.sh
. /usr/local/lib/aspia/lib-ini.sh

drop_privs_and_reexec "$@"

ASPIA_ROUTER_CONFIG_FILE="${ASPIA_ROUTER_CONFIG_FILE:-/etc/aspia/router.conf}"
export ASPIA_ROUTER_CONFIG_FILE

ASPIA_LOG_LEVEL="${ASPIA_LOG_LEVEL:-1}"
ASPIA_LOG_TO_STDOUT="${ASPIA_LOG_TO_STDOUT:-1}"
ASPIA_LOG_TO_FILE="${ASPIA_LOG_TO_FILE:-0}"
export ASPIA_LOG_LEVEL ASPIA_LOG_TO_STDOUT ASPIA_LOG_TO_FILE

CONFIG_DIR="$(dirname "$ASPIA_ROUTER_CONFIG_FILE")"
PUBLIC_KEYS_DIR="${ASPIA_PUBLIC_KEYS_DIR:-/run/aspia-keys}"
MANAGE_CONFIG="${ASPIA_MANAGE_CONFIG:-true}"

validate_int_range ASPIA_LOG_LEVEL "$ASPIA_LOG_LEVEL" 0 4
validate_bool_01 ASPIA_LOG_TO_STDOUT "$ASPIA_LOG_TO_STDOUT"
validate_bool_01 ASPIA_LOG_TO_FILE "$ASPIA_LOG_TO_FILE"
validate_true_false ASPIA_MANAGE_CONFIG "$MANAGE_CONFIG"

if [ "$MANAGE_CONFIG" = "true" ]; then
  if [ -n "${ASPIA_ROUTER_ACCESS_LOG_DAYS:-}" ]; then
    validate_int_range ASPIA_ROUTER_ACCESS_LOG_DAYS "$ASPIA_ROUTER_ACCESS_LOG_DAYS" 1 365
  fi
  validate_port ASPIA_ROUTER_HOST_PORT "${ASPIA_ROUTER_HOST_PORT:-8061}"
  validate_port ASPIA_ROUTER_CLIENT_PORT "${ASPIA_ROUTER_CLIENT_PORT:-8062}"
  validate_port ASPIA_ROUTER_RELAY_PORT "${ASPIA_ROUTER_RELAY_PORT:-8063}"
  validate_bool_01 ASPIA_ROUTER_STUN_ENABLED "${ASPIA_ROUTER_STUN_ENABLED:-1}"
  validate_port ASPIA_ROUTER_STUN_PORT "${ASPIA_ROUTER_STUN_PORT:-8065}"
  if [ "${ASPIA_ROUTER_HOST_WHITELIST+set}" = "set" ]; then
    validate_whitelist ASPIA_ROUTER_HOST_WHITELIST "$ASPIA_ROUTER_HOST_WHITELIST"
  fi
  if [ "${ASPIA_ROUTER_CLIENT_WHITELIST+set}" = "set" ]; then
    validate_whitelist ASPIA_ROUTER_CLIENT_WHITELIST "$ASPIA_ROUTER_CLIENT_WHITELIST"
  fi
  if [ "${ASPIA_ROUTER_RELAY_WHITELIST+set}" = "set" ]; then
    validate_whitelist ASPIA_ROUTER_RELAY_WHITELIST "$ASPIA_ROUTER_RELAY_WHITELIST"
  fi
fi

mkdir -p "$CONFIG_DIR" /var/lib/aspia

check_legacy_v2_data "$CONFIG_DIR" "router.json" "$ASPIA_ROUTER_CONFIG_FILE"

# 首次啟動且尚無 router.conf 時，執行初始化產生設定檔、金鑰與一次性管理員密碼
if [ ! -f "$ASPIA_ROUTER_CONFIG_FILE" ]; then
  if [ -f /var/lib/aspia/router.db3 ]; then
    log_error "router.conf is missing at ${ASPIA_ROUTER_CONFIG_FILE}, but /var/lib/aspia/router.db3 already exists."
    log_error "Aspia refuses --create-config when a database already exists. Restore router.conf or remove old db files to re-initialize."
    exit 1
  fi

  log_info "========================================================================="
  log_info "FIRST BOOT: Generating Aspia Router configuration and admin credentials."
  log_info "========================================================================="

  init_log="$(mktemp /tmp/aspia-init.XXXXXX)"
  if ! aspia_router --create-config > "$init_log" 2>&1; then
    cat "$init_log" >&2 || true
    rm -f "$init_log"
    exit 1
  fi

  pw_file="${CONFIG_DIR}/initial-admin-password"
  if process_create_config_log "$init_log" "$pw_file"; then
    log_info "Initial 'admin' password saved to ${pw_file} (mode 0600, not printed to logs)."
    log_info "Read it with: docker compose exec aspia-router cat ${pw_file}"
    log_info "Change the 'admin' password after first login and delete ${pw_file}."
  else
    log_warn "Could not extract initial 'admin' password automatically; check output above."
  fi
  rm -f "$init_log"

  log_info "========================================================================="
  log_info "Router initialization complete."
  log_info "========================================================================="

  chmod 600 "$ASPIA_ROUTER_CONFIG_FILE" 2>/dev/null || true
fi

# 從 3.6.x 以下版本升級時，aspia_router 會在啟動階段執行 ML-KEM 金鑰遷移；
# 先行短暫觸發遷移以產生 *_mlkem.pub，確保後續複製至 /run/aspia-keys 與環境變數同步無競爭條件。
if [ -f "$ASPIA_ROUTER_CONFIG_FILE" ] && { [ ! -s "${CONFIG_DIR}/host_mlkem.pub" ] || [ ! -s "${CONFIG_DIR}/relay_mlkem.pub" ]; }; then
  log_info "Detected configuration without ML-KEM public keys; running one-time migration..."
  aspia_router "$@" >/dev/null 2>&1 &
  mig_pid="$!"
  mig_waited=0
  while [ "$mig_waited" -lt 30 ]; do
    if [ -s "${CONFIG_DIR}/host_mlkem.pub" ] && [ -s "${CONFIG_DIR}/relay_mlkem.pub" ] && grep -Eq '^[[:space:]]*mlkem_seed[[:space:]]*=' "$ASPIA_ROUTER_CONFIG_FILE" 2>/dev/null; then
      break
    fi
    if ! kill -0 "$mig_pid" 2>/dev/null; then
      break
    fi
    sleep 1
    mig_waited=$((mig_waited + 1))
  done
  kill -TERM "$mig_pid" 2>/dev/null || true
  term_waited=0
  while kill -0 "$mig_pid" 2>/dev/null && [ "$term_waited" -lt 5 ]; do
    sleep 1
    term_waited=$((term_waited + 1))
  done
  if kill -0 "$mig_pid" 2>/dev/null; then
    kill -KILL "$mig_pid" 2>/dev/null || true
  fi
  wait "$mig_pid" 2>/dev/null || true
  if [ ! -s "${CONFIG_DIR}/host_mlkem.pub" ] || [ ! -s "${CONFIG_DIR}/relay_mlkem.pub" ]; then
    log_error "Failed to generate ML-KEM public keys during migration."
    exit 1
  fi
  log_info "ML-KEM migration completed."
fi

# 僅複製公開金鑰（*.pub）至共享目錄，不曝露 router.conf 或資料庫
if [ -d "$PUBLIC_KEYS_DIR" ] && [ -w "$PUBLIC_KEYS_DIR" ]; then
  copied_any="0"
  for pub_name in host_mlkem.pub relay_mlkem.pub host.pub relay.pub router.pub; do
    src_pub="${CONFIG_DIR}/${pub_name}"
    if [ -f "$src_pub" ]; then
      cp "$src_pub" "${PUBLIC_KEYS_DIR}/${pub_name}"
      chmod 644 "${PUBLIC_KEYS_DIR}/${pub_name}" 2>/dev/null || true
      copied_any="1"
    fi
  done
  if [ "$copied_any" = "1" ]; then
    log_info "Published public keys to ${PUBLIC_KEYS_DIR} for Relay auto-configuration."
  fi
fi

# 在日誌中印出 host_mlkem.pub 內容，方便於 Arcane 日誌頁面直接複製使用
if [ -f "${CONFIG_DIR}/host_mlkem.pub" ]; then
  host_pub="$(tr -d '\r\n' < "${CONFIG_DIR}/host_mlkem.pub")"
  if [ -n "$host_pub" ]; then
    log_info "Router ML-KEM public key for Hosts/Clients (host_mlkem.pub): ${host_pub}"
  fi
elif [ -f "${CONFIG_DIR}/host.pub" ]; then
  host_pub="$(tr -d '\r\n' < "${CONFIG_DIR}/host.pub")"
  if [ -n "$host_pub" ]; then
    log_info "Router public key for Hosts/Clients (host.pub): ${host_pub}"
  fi
fi

# 若啟用環境變數管理模式，僅更新對應欄位並保留其餘手動設定（例如 [smtp]）
if [ "$MANAGE_CONFIG" = "true" ]; then
  log_info "Syncing environment configuration to ${ASPIA_ROUTER_CONFIG_FILE}"

  if [ -n "${ASPIA_ROUTER_ACCESS_LOG_DAYS:-}" ]; then
    ini_set "$ASPIA_ROUTER_CONFIG_FILE" router access_log_days "$ASPIA_ROUTER_ACCESS_LOG_DAYS"
  fi

  ini_set "$ASPIA_ROUTER_CONFIG_FILE" host port "${ASPIA_ROUTER_HOST_PORT:-8061}"
  if [ "${ASPIA_ROUTER_HOST_INTERFACE+set}" = "set" ]; then
    ini_set "$ASPIA_ROUTER_CONFIG_FILE" host listen_interface "$ASPIA_ROUTER_HOST_INTERFACE"
  fi
  if [ "${ASPIA_ROUTER_HOST_WHITELIST+set}" = "set" ]; then
    ini_set "$ASPIA_ROUTER_CONFIG_FILE" host white_list "$ASPIA_ROUTER_HOST_WHITELIST"
  fi

  ini_set "$ASPIA_ROUTER_CONFIG_FILE" client port "${ASPIA_ROUTER_CLIENT_PORT:-8062}"
  if [ "${ASPIA_ROUTER_CLIENT_INTERFACE+set}" = "set" ]; then
    ini_set "$ASPIA_ROUTER_CONFIG_FILE" client listen_interface "$ASPIA_ROUTER_CLIENT_INTERFACE"
  fi
  if [ "${ASPIA_ROUTER_CLIENT_WHITELIST+set}" = "set" ]; then
    ini_set "$ASPIA_ROUTER_CONFIG_FILE" client white_list "$ASPIA_ROUTER_CLIENT_WHITELIST"
  fi

  ini_set "$ASPIA_ROUTER_CONFIG_FILE" relay port "${ASPIA_ROUTER_RELAY_PORT:-8063}"
  if [ "${ASPIA_ROUTER_RELAY_INTERFACE+set}" = "set" ]; then
    ini_set "$ASPIA_ROUTER_CONFIG_FILE" relay listen_interface "$ASPIA_ROUTER_RELAY_INTERFACE"
  fi
  if [ "${ASPIA_ROUTER_RELAY_WHITELIST+set}" = "set" ]; then
    ini_set "$ASPIA_ROUTER_CONFIG_FILE" relay white_list "$ASPIA_ROUTER_RELAY_WHITELIST"
  fi

  ini_set "$ASPIA_ROUTER_CONFIG_FILE" stun enabled "${ASPIA_ROUTER_STUN_ENABLED:-1}"
  ini_set "$ASPIA_ROUTER_CONFIG_FILE" stun port "${ASPIA_ROUTER_STUN_PORT:-8065}"
  if [ "${ASPIA_ROUTER_STUN_INTERFACE+set}" = "set" ]; then
    ini_set "$ASPIA_ROUTER_CONFIG_FILE" stun listen_interface "$ASPIA_ROUTER_STUN_INTERFACE"
  fi
else
  log_info "ASPIA_MANAGE_CONFIG=${MANAGE_CONFIG}; skipping INI overrides."
fi

log_info "Starting aspia_router..."
exec aspia_router "$@"
