#!/bin/sh
# 本專案原創腳本單元測試：驗證所有 POSIX sh 腳本語法與 INI 讀寫函式庫行為。
set -eu

repo_root="$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)"
cd "$repo_root"

# 1. 檢查所有管理與測試腳本的 POSIX sh 基本語法
for script_path in scripts/*.sh tests/*.sh; do
  sh -n "$script_path"
done

# shellcheck source=scripts/lib-ini.sh
. "${repo_root}/scripts/lib-ini.sh"

tmp_dir="$(mktemp -d)"
trap 'rm -rf "$tmp_dir"' EXIT

assert_eq() {
  actual="$1"
  expected="$2"
  label="$3"
  if [ "$actual" != "$expected" ]; then
    printf 'FAIL [%s]: expected "%s", got "%s"\n' "$label" "$expected" "$actual" >&2
    exit 1
  fi
}

# 2. 測試 CRLF 檔案讀取、空白修剪與跨區段解析
crlf_ini="${tmp_dir}/crlf.conf"
printf '[router]\r\nseed_key = abc=123==\r\naccess_log_days=45\r\n[smtp]\r\n# keep comment\r\nserver = mail.example.com\r\nport = 587\r\n' > "$crlf_ini"

assert_eq "$(ini_get "$crlf_ini" router seed_key)" "abc=123==" "ini_get value with equals sign"
assert_eq "$(ini_get "$crlf_ini" router access_log_days)" "45" "ini_get integer"
assert_eq "$(ini_get "$crlf_ini" smtp server)" "mail.example.com" "ini_get crlf trimmed"
assert_eq "$(ini_get "$crlf_ini" nonexistent key)" "" "ini_get missing section"

# 3. 測試更新既有鍵值、新增區段與保留手動區段及註解
ini_set "$crlf_ini" router access_log_days 90
ini_set "$crlf_ini" host white_list "192.168.1.0/24,10.0.0.1"
ini_set "$crlf_ini" host port 8061

assert_eq "$(ini_get "$crlf_ini" router access_log_days)" "90" "ini_set updates existing key"
assert_eq "$(ini_get "$crlf_ini" smtp server)" "mail.example.com" "ini_set preserves untouched section"
assert_eq "$(ini_get "$crlf_ini" smtp port)" "587" "ini_set preserves smtp port"
assert_eq "$(ini_get "$crlf_ini" host white_list)" "192.168.1.0/24,10.0.0.1" "ini_set creates missing section and comma value"
assert_eq "$(ini_get "$crlf_ini" host port)" "8061" "ini_set appends key to existing section"

grep -qx '# keep comment' "$crlf_ini"

# 4. 測試清空既有鍵值（例如停用白名單或清空 listen_interface）
ini_set "$crlf_ini" host white_list ""
assert_eq "$(ini_get "$crlf_ini" host white_list)" "" "ini_set clears key to empty value"

# 5. 測試環境變數與格式驗證函式
assert_ok() {
  label="$1"
  shift
  if ! "$@" >/dev/null 2>&1; then
    printf 'FAIL [%s]: expected success\n' "$label" >&2
    exit 1
  fi
}

assert_fail() {
  label="$1"
  shift
  if "$@" >/dev/null 2>&1; then
    printf 'FAIL [%s]: expected failure\n' "$label" >&2
    exit 1
  fi
}

assert_ok "valid port 8062" validate_port ASPIA_ROUTER_CLIENT_PORT 8062
assert_fail "port 0 invalid" validate_port ASPIA_ROUTER_CLIENT_PORT 0
assert_fail "port 65536 invalid" validate_port ASPIA_ROUTER_CLIENT_PORT 65536
assert_fail "port alpha invalid" validate_port ASPIA_ROUTER_CLIENT_PORT abc

assert_ok "bool 0" validate_bool_01 ASPIA_LOG_TO_STDOUT 0
assert_ok "bool 1" validate_bool_01 ASPIA_LOG_TO_STDOUT 1
assert_fail "bool 2 invalid" validate_bool_01 ASPIA_LOG_TO_STDOUT 2

assert_ok "manage true" validate_true_false ASPIA_MANAGE_CONFIG true
assert_ok "manage false" validate_true_false ASPIA_MANAGE_CONFIG false
assert_fail "manage yes invalid" validate_true_false ASPIA_MANAGE_CONFIG yes

assert_ok "whitelist valid" validate_whitelist ASPIA_ROUTER_CLIENT_WHITELIST "192.168.1.0/24,2001:db8::/32,10.0.0.1"
assert_ok "whitelist empty" validate_whitelist ASPIA_ROUTER_CLIENT_WHITELIST ""
assert_fail "whitelist bad ip" validate_whitelist ASPIA_ROUTER_CLIENT_WHITELIST "999.1.1.1"
assert_fail "whitelist spaces" validate_whitelist ASPIA_ROUTER_CLIENT_WHITELIST "10.0.0.1, 10.0.0.2"

assert_ok "public addr auto" validate_public_address_syntax ASPIA_RELAY_PUBLIC_ADDRESS "auto"
assert_ok "public addr fqdn" validate_public_address_syntax ASPIA_RELAY_PUBLIC_ADDRESS "relay.example.com"
assert_fail "public addr space" validate_public_address_syntax ASPIA_RELAY_PUBLIC_ADDRESS "relay example"

# 6. 測試公開 IP 過濾邏輯（拒絕內網、本機、CGNAT、鏈路本地與保留位址）
assert_ok "public ipv4" is_public_ip "8.8.8.8"
assert_ok "public ipv4 2" is_public_ip "1.1.1.1"
assert_ok "public ipv6" is_public_ip "2606:4700:4700::1111"
assert_fail "private 10/8" is_public_ip "10.0.0.1"
assert_fail "private 172.16/12" is_public_ip "172.16.5.4"
assert_fail "private 192.168/16" is_public_ip "192.168.1.10"
assert_fail "loopback 127/8" is_public_ip "127.0.0.1"
assert_fail "cgnat 100.64/10" is_public_ip "100.64.0.1"
assert_fail "link-local 169.254/16" is_public_ip "169.254.169.254"
assert_fail "doc 203.0.113/24" is_public_ip "203.0.113.10"
assert_fail "ipv6 loopback" is_public_ip "::1"
assert_fail "ipv6 link-local" is_public_ip "fe80::1"
assert_fail "ipv6 ula" is_public_ip "fd00::1"
assert_fail "ipv6 v4mapped" is_public_ip "::ffff:192.168.1.1"

# 7. 測試 Aspia 2.x 舊資料偵測與首次管理員密碼擷取遮罩
legacy_dir="${tmp_dir}/legacy"
mkdir -p "$legacy_dir"
printf '{}\n' > "${legacy_dir}/router.json"
assert_fail "legacy v2 without conf rejected" check_legacy_v2_data "$legacy_dir" "router.json" "${legacy_dir}/router.conf"
printf '[router]\n' > "${legacy_dir}/router.conf"
assert_fail "leftover v2 json rejected" check_legacy_v2_data "$legacy_dir" "router.json" "${legacy_dir}/router.conf"
rm -f "${legacy_dir}/router.json"
assert_ok "clean v3 conf passes" check_legacy_v2_data "$legacy_dir" "router.json" "${legacy_dir}/router.conf"

raw_create_log="${tmp_dir}/create.log"
pw_out="${tmp_dir}/initial-admin-password"
printf 'User: admin\nPassword: SecretPass!123\n' > "$raw_create_log"
sanitized="$(process_create_config_log "$raw_create_log" "$pw_out")"
assert_eq "$(cat "$pw_out")" "SecretPass!123" "extracted initial admin password"
case "$sanitized" in
  *SecretPass!123*)
    printf 'FAIL: sanitized log leaked password\n' >&2
    exit 1
    ;;
esac

# 8. 測試健康檢查腳本會拒絕未知參數
if sh scripts/healthcheck.sh unknown_mode >/dev/null 2>&1; then
  printf 'FAIL: healthcheck.sh should reject invalid mode\n' >&2
  exit 1
fi

printf 'All shell unit tests passed.\n'
