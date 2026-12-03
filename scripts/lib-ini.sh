#!/bin/sh
# Aspia 容器共用的日誌輸出、權限降級與 POSIX INI 設定檔讀寫函式庫。

log_info() {
  printf '%s [INFO] %s\n' "$(date -u '+%Y-%m-%dT%H:%M:%SZ')" "$*"
}

log_warn() {
  printf '%s [WARN] %s\n' "$(date -u '+%Y-%m-%dT%H:%M:%SZ')" "$*" >&2
}

log_error() {
  printf '%s [ERROR] %s\n' "$(date -u '+%Y-%m-%dT%H:%M:%SZ')" "$*" >&2
}

# 當容器被明確指定以 root 身分啟動時（例如搭配 PUID/PGID），調整目錄權限後降級為非特權使用者執行。
drop_privs_and_reexec() {
  if [ "$(id -u)" = "0" ]; then
    puid="${PUID:-1000}"
    pgid="${PGID:-1000}"
    for dir in /etc/aspia /var/lib/aspia /var/log/aspia /run/aspia-keys; do
      if [ -d "$dir" ] && [ -w "$dir" ]; then
        chown -R "${puid}:${pgid}" "$dir" 2>/dev/null || true
      fi
    done
    exec setpriv --reuid="$puid" --regid="$pgid" --clear-groups -- "$0" "$@"
  fi
}

# 從 INI 設定檔讀取指定區段與鍵值：ini_get <檔案路徑> <區段> <鍵名稱>
ini_get() {
  _file="$1"
  _sec="$2"
  _key="$3"

  if [ ! -f "$_file" ]; then
    return 0
  fi

  INI_SEC="$_sec" INI_KEY="$_key" awk '
    BEGIN {
      sec = ENVIRON["INI_SEC"]
      key = ENVIRON["INI_KEY"]
      in_sec = 0
    }
    {
      line = $0
      sub(/\r$/, "", line)
      if (line ~ /^[[:space:]]*[;#]/) next
      if (line ~ /^[[:space:]]*\[[^]]+\][[:space:]]*$/) {
        s = line
        sub(/^[[:space:]]*\[/, "", s)
        sub(/\][[:space:]]*$/, "", s)
        in_sec = (s == sec) ? 1 : 0
        next
      }
      if (in_sec) {
        eq = index(line, "=")
        if (eq > 0) {
          k = substr(line, 1, eq - 1)
          sub(/^[[:space:]]+/, "", k)
          sub(/[[:space:]]+$/, "", k)
          if (k == key) {
            v = substr(line, eq + 1)
            sub(/^[[:space:]]+/, "", v)
            sub(/[[:space:]]+$/, "", v)
            print v
            exit 0
          }
        }
      }
    }
  ' "$_file"
}

# 更新或新增 INI 區段內的鍵值對（保留原有註解與其他區段）：ini_set <檔案路徑> <區段> <鍵名稱> <值>
ini_set() {
  _file="$1"
  _sec="$2"
  _key="$3"
  _val="$4"

  if [ ! -f "$_file" ]; then
    : > "$_file"
  fi

  _tmp="$(mktemp /tmp/aspia-ini.XXXXXX)"
  if INI_SEC="$_sec" INI_KEY="$_key" INI_VAL="$_val" awk '
    BEGIN {
      sec = ENVIRON["INI_SEC"]
      key = ENVIRON["INI_KEY"]
      val = ENVIRON["INI_VAL"]
      in_sec = 0
      found_sec = 0
      updated = 0
    }
    {
      line = $0
      sub(/\r$/, "", line)
      if (line ~ /^[[:space:]]*\[[^]]+\][[:space:]]*$/) {
        if (in_sec && !updated) {
          print key "=" val
          updated = 1
        }
        s = line
        sub(/^[[:space:]]*\[/, "", s)
        sub(/\][[:space:]]*$/, "", s)
        if (s == sec) {
          in_sec = 1
          found_sec = 1
        } else {
          in_sec = 0
        }
        print line
        next
      }
      if (in_sec && !updated && line !~ /^[[:space:]]*[;#]/) {
        eq = index(line, "=")
        if (eq > 0) {
          k = substr(line, 1, eq - 1)
          sub(/^[[:space:]]+/, "", k)
          sub(/[[:space:]]+$/, "", k)
          if (k == key) {
            print key "=" val
            updated = 1
            next
          }
        }
      }
      print line
    }
    END {
      if (!found_sec) {
        if (NR > 0) print ""
        print "[" sec "]"
        print key "=" val
      } else if (in_sec && !updated) {
        print key "=" val
      }
    }
  ' "$_file" > "$_tmp"; then
    cat "$_tmp" > "$_file"
    rm -f "$_tmp"
  else
    rm -f "$_tmp"
    return 1
  fi
}

# 驗證整數範圍：validate_int_range <變數名稱> <值> <最小值> <最大值>
validate_int_range() {
  _var="$1"
  _val="$2"
  _min="$3"
  _max="$4"

  case "$_val" in
    ''|*[!0-9]*)
      log_error "Invalid ${_var}: '${_val}' (must be an integer between ${_min} and ${_max})."
      return 1
      ;;
  esac

  if [ "$_val" -lt "$_min" ] || [ "$_val" -gt "$_max" ]; then
    log_error "Invalid ${_var}: '${_val}' (must be between ${_min} and ${_max})."
    return 1
  fi
  return 0
}

# 驗證 TCP/UDP 連接埠範圍：validate_port <變數名稱> <值>
validate_port() {
  validate_int_range "$1" "$2" 1 65535
}

# 驗證 0 或 1 布林開關：validate_bool_01 <變數名稱> <值>
validate_bool_01() {
  case "$2" in
    0|1) return 0 ;;
    *)
      log_error "Invalid $1: '$2' (must be 0 or 1)."
      return 1
      ;;
  esac
}

# 驗證 true 或 false 布林設定：validate_true_false <變數名稱> <值>
validate_true_false() {
  case "$2" in
    true|false) return 0 ;;
    *)
      log_error "Invalid $1: '$2' (must be true or false)."
      return 1
      ;;
  esac
}

# 檢查單一 IPv4 / IPv6 或 CIDR 格式是否合法（相容 mawk）
is_valid_ip_or_cidr() {
  ADDR_INPUT="$1" awk '
    function is_ipv4(s,    n, a, i) {
      n = split(s, a, ".")
      if (n != 4) return 0
      for (i = 1; i <= 4; i++) {
        if (a[i] !~ /^[0-9]+$/) return 0
        if (length(a[i]) > 1 && substr(a[i], 1, 1) == "0") return 0
        if (a[i] + 0 < 0 || a[i] + 0 > 255) return 0
      }
      return 1
    }
    function is_ipv6(s,    halves, nh, left_n, right_n, total, arr, i) {
      if (index(s, "::") > 0) {
        if (index(substr(s, index(s, "::") + 2), "::") > 0) return 0
        nh = split(s, halves, "::")
        if (nh != 2) return 0
        left_n = (halves[1] == "") ? 0 : split(halves[1], arr, ":")
        for (i = 1; i <= left_n; i++) {
          if (arr[i] !~ /^[0-9A-Fa-f]{1,4}$/) return 0
        }
        right_n = (halves[2] == "") ? 0 : split(halves[2], arr, ":")
        for (i = 1; i <= right_n; i++) {
          if (arr[i] !~ /^[0-9A-Fa-f]{1,4}$/) return 0
        }
        total = left_n + right_n
        return (total < 8)
      } else {
        total = split(s, arr, ":")
        if (total != 8) return 0
        for (i = 1; i <= 8; i++) {
          if (arr[i] !~ /^[0-9A-Fa-f]{1,4}$/) return 0
        }
        return 1
      }
    }
    BEGIN {
      s = ENVIRON["ADDR_INPUT"]
      if (s == "") exit 1
      slash = index(s, "/")
      if (slash > 0) {
        ip = substr(s, 1, slash - 1)
        prefix = substr(s, slash + 1)
        if (prefix !~ /^[0-9]+$/) exit 1
        p = prefix + 0
        if (is_ipv4(ip) && p >= 0 && p <= 32) exit 0
        if (is_ipv6(ip) && p >= 0 && p <= 128) exit 0
        exit 1
      }
      if (is_ipv4(s) || is_ipv6(s)) exit 0
      exit 1
    }
  '
}

# 驗證逗號分隔的 IP / CIDR 白名單：validate_whitelist <變數名稱> <值>
validate_whitelist() {
  _var="$1"
  _list="$2"

  if [ -z "$_list" ]; then
    return 0
  fi

  _rest="$_list"
  _last="0"
  while :; do
    case "$_rest" in
      *,*)
        _item="${_rest%%,*}"
        _rest="${_rest#*,}"
        ;;
      *)
        _item="$_rest"
        _rest=""
        _last="1"
        ;;
    esac

    if ! is_valid_ip_or_cidr "$_item"; then
      log_error "Invalid ${_var} entry: '${_item}' (expected comma-separated IPv4/IPv6 or CIDR without spaces)."
      return 1
    fi

    if [ "${_last:-0}" = "1" ]; then
      break
    fi
  done
  unset _last
  return 0
}

# 驗證對外公開位址格式（允許 IP、主機名稱或 auto）
validate_public_address_syntax() {
  _var="$1"
  _val="$2"

  if [ -z "$_val" ]; then
    return 0
  fi

  case "$_val" in
    *[!A-Za-z0-9.:_-]*)
      log_error "Invalid ${_var}: '${_val}' (contains unsupported characters or whitespace)."
      return 1
      ;;
    .*|-*|*.|*-)
      log_error "Invalid ${_var}: '${_val}' (cannot start or end with '.' or '-')."
      return 1
      ;;
  esac

  if [ "${#_val}" -gt 253 ]; then
    log_error "Invalid ${_var}: value exceeds 253 characters."
    return 1
  fi
  return 0
}

# 判斷是否為可路由的公開 IP 位址（用於 ASPIA_RELAY_PUBLIC_ADDRESS=auto）
is_public_ip() {
  IP_CANDIDATE="$1" awk '
    function check_ipv4(s,    n, a, i, o1, o2, o3) {
      n = split(s, a, ".")
      if (n != 4) return 0
      for (i = 1; i <= 4; i++) {
        if (a[i] !~ /^[0-9]+$/) return 0
        if (length(a[i]) > 1 && substr(a[i], 1, 1) == "0") return 0
        if (a[i] + 0 < 0 || a[i] + 0 > 255) return 0
      }
      o1 = a[1] + 0; o2 = a[2] + 0; o3 = a[3] + 0
      if (o1 == 0 || o1 == 10 || o1 == 127) return 0
      if (o1 == 100 && o2 >= 64 && o2 <= 127) return 0
      if (o1 == 169 && o2 == 254) return 0
      if (o1 == 172 && o2 >= 16 && o2 <= 31) return 0
      if (o1 == 192 && o2 == 0 && (o3 == 0 || o3 == 2)) return 0
      if (o1 == 192 && o2 == 168) return 0
      if (o1 == 198 && (o2 == 18 || o2 == 19)) return 0
      if (o1 == 198 && o2 == 51 && o3 == 100) return 0
      if (o1 == 203 && o2 == 0 && o3 == 113) return 0
      if (o1 >= 224) return 0
      return 1
    }
    function check_ipv6(s,    low, halves, nh, left_n, right_n, total, arr, i, first_grp, second_grp) {
      low = tolower(s)
      if (index(low, "::") > 0) {
        if (index(substr(low, index(low, "::") + 2), "::") > 0) return 0
        nh = split(low, halves, "::")
        if (nh != 2) return 0
        left_n = (halves[1] == "") ? 0 : split(halves[1], arr, ":")
        for (i = 1; i <= left_n; i++) if (arr[i] !~ /^[0-9a-f]{1,4}$/) return 0
        right_n = (halves[2] == "") ? 0 : split(halves[2], arr, ":")
        for (i = 1; i <= right_n; i++) if (arr[i] !~ /^[0-9a-f]{1,4}$/) return 0
        if (left_n + right_n >= 8) return 0
      } else {
        total = split(low, arr, ":")
        if (total != 8) return 0
        for (i = 1; i <= 8; i++) if (arr[i] !~ /^[0-9a-f]{1,4}$/) return 0
      }
      if (low ~ /^::$/ || low ~ /^::1$/) return 0
      if (low ~ /^(fe[89ab]|fc|fd|ff)/) return 0
      if (low ~ /^64:ff9b:/) return 0
      if (low ~ /^2001:db8:/) return 0
      if (low ~ /^::ffff:/) return 0
      split(low, arr, ":")
      first_grp = arr[1]
      second_grp = arr[2]
      if (first_grp == "" || first_grp ~ /^0+$/) return 0
      if (first_grp == "100" && second_grp ~ /^0*$/) return 0
      return 1
    }
    BEGIN {
      ip = ENVIRON["IP_CANDIDATE"]
      if (check_ipv4(ip) || check_ipv6(ip)) exit 0
      exit 1
    }
  '
}

# 透過多個 HTTPS 端點自動偵測目前主機的公開 IP 位址
resolve_public_ip() {
  for _svc_url in \
    "https://api.ipify.org" \
    "https://ifconfig.me/ip" \
    "https://icanhazip.com"
  do
    _cand="$(curl -fsS --max-time 5 --connect-timeout 3 "$_svc_url" 2>/dev/null | tr -d ' \t\r\n' || true)"
    if [ -n "$_cand" ] && is_public_ip "$_cand"; then
      printf '%s\n' "$_cand"
      return 0
    fi
  done
  return 1
}

# 偵測 Aspia 2.x 舊版設定檔，避免直接啟動造成資料庫或設定毀損
check_legacy_v2_data() {
  _cfg_dir="$1"
  _json_name="$2"
  _conf_path="$3"
  _legacy_json="${_cfg_dir}/${_json_name}"

  if [ -f "$_legacy_json" ]; then
    if [ ! -s "$_conf_path" ]; then
      log_error "Detected Aspia 2.x configuration file at ${_legacy_json}, and ${_conf_path} does not exist."
      log_error "Aspia 3.1+ dropped automatic 2.x migration. Back up your volumes and migrate via Aspia 3.0.37 first (see https://aspia.org/docs/migration)."
    else
      log_error "Found leftover Aspia 2.x file ${_legacy_json} alongside ${_conf_path}."
      log_error "Remove or move ${_legacy_json} out of ${_cfg_dir} before starting."
    fi
    return 1
  fi
  return 0
}

# 擷取首次初始化產生的管理員密碼至獨立權限檔案，並遮罩日誌輸出
process_create_config_log() {
  _raw_log="$1"
  _pw_file="$2"
  _pw=""

  _pw="$(sed -n -E 's/^.*Password:[[:space:]]*([^[:space:]]+).*$/\1/p' "$_raw_log" | head -n 1 || true)"
  if [ -n "$_pw" ]; then
    (
      umask 077
      printf '%s\n' "$_pw" > "$_pw_file"
    )
    chmod 600 "$_pw_file" 2>/dev/null || true
    sed -E "s|(Password:[[:space:]]*).*|\\1[REDACTED - saved to ${_pw_file}]|g" "$_raw_log"
    return 0
  fi

  cat "$_raw_log"
  return 1
}
