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

# 5. 測試健康檢查腳本會拒絕未知參數
if sh scripts/healthcheck.sh unknown_mode >/dev/null 2>&1; then
  printf 'FAIL: healthcheck.sh should reject invalid mode\n' >&2
  exit 1
fi

printf 'All shell unit tests passed.\n'
