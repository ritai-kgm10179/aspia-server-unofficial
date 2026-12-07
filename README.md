# Aspia Server Container (Router + Relay) — Docker / Arcane / Podman Quadlet

[![Build, Test, Scan & Publish](https://github.com/ritai-kgm10179/aspia-server-unofficial/actions/workflows/build-and-publish.yml/badge.svg)](https://github.com/ritai-kgm10179/aspia-server-unofficial/actions/workflows/build-and-publish.yml)
[![Auto-Update](https://github.com/ritai-kgm10179/aspia-server-unofficial/actions/workflows/auto-update.yml/badge.svg)](https://github.com/ritai-kgm10179/aspia-server-unofficial/actions/workflows/auto-update.yml)
[![Latest Release](https://img.shields.io/github/v/release/ritai-kgm10179/aspia-server-unofficial)](https://github.com/ritai-kgm10179/aspia-server-unofficial/releases/latest)
[![License](https://img.shields.io/github/license/ritai-kgm10179/aspia-server-unofficial)](LICENSE)

專為 **GHCR**、**[Arcane](https://getarcane.app/)** 與 **Podman Quadlet** 管理的非官方 **Aspia** 容器映像檔、Compose 堆疊與單元範本，採用最新最小化穩定版 `debian:stable-slim` 建置，並內建**每日自動檢查版本與安全更新並重新發布映像檔**的 GitHub Actions 工作流程。

> [!WARNING]
> **免責聲明**：本專案由 AI 服務產製，非 Aspia 官方維護專案；部署於正式環境前請自行審閱所有腳本與設定，使用請自負風險。

---

## ✨ 設計特色

- **最新最小化基底系統 `debian:stable-slim`**：隨 Debian 官方穩定版自動追蹤大版本與安全更新，直接安裝官方釋出的 Aspia `.deb` 原生套件並驗證官方 SHA-256 校驗碼，兼具最小攻擊面與完整相容性。
- **單一容器單一服務架構**：將 `aspia_router`（內含 STUN）與 `aspia_relay` 拆分為獨立的 `router` 與 `relay` 映像檔，符合 OCI 容器最佳實踐，也能各自擴展或單獨部署外部 Relay。
- **預設安全強化**：
  - 非特權使用者 `aspia` (`UID/GID 1000`) 執行，支援 `PUID`/`PGID` 透過 `setpriv` 降權。
  - `read_only: true` 唯讀根檔案系統、`cap_drop: [ALL]`、`no-new-privileges:true`。
  - **最小權限金鑰共享**：Router 僅將公開金鑰（`host_mlkem.pub`、`relay_mlkem.pub`）複製到 `/run/aspia-keys`，Relay 以 `:ro` 唯讀掛載自動讀取，完全無法存取 `router.conf` 或 `router.db3`。
- **Arcane 原生整合**：
  - 內建 `x-arcane` 與 `com.getarcaneapp.arcane.*` 標籤（圖示、文件連結、Auto-Updater 延遲設定）。
  - 所有日誌透過 `ASPIA_LOG_TO_STDOUT=1` 直接輸出至標準輸出，可在 Arcane Logs 即時檢視。
  - 使用具名磁碟區，方便透過 Arcane Volume Backups 備份設定與資料庫。
  - 無額外相依套件、零日誌干擾的被動式 `HEALTHCHECK`（檢查 PID 1 與 `/proc/net/tcp` 監聽狀態）。
- **Podman 與 Quadlet 原生支援**：
  - 內建 [`quadlet/`](quadlet/) 目錄（`.network`、`.volume`、`.container` 與環境變數範本），同時支援 **Rootful 與 Rootless** 模式，並完整配置 SELinux 標籤（`:Z`／`:z`）、`aardvark-dns` 內部解析、`Notify=healthy` 相依等待與 `AutoUpdate=registry` 自動更新及失敗回滾。
- **全自動版本追蹤與映像檔更新**：
  - [`.github/workflows/auto-update.yml`](.github/workflows/auto-update.yml) 每日定時查詢官網 `aspia.org/updates/stable.json` 最新穩定版通道（自動追蹤跨大版本正式版，並以 GitHub Releases API 作為備援）與 `debian:stable-slim` 基底映像檔 Digest，有更新即自動建立或更新 `chore/auto-update` Pull Request（相容 `main` 分支 Ruleset 保護規則）；待必要檢查全數通過並合併至 `main` 後，隨即自動建置新版映像檔推送至 GHCR 並建立 GitHub Release。

---

## 🚀 快速開始（GitHub 設定）

1. 若為自行 Fork 本專案，請先確認 GitHub Actions 與 PR 權限已開啟：
   - 前往 **Settings → Actions → General → Workflow permissions**，選擇 **Read and write permissions**，並勾選 **Allow GitHub Actions to create and approve pull requests**。
   - （選用）前往 **Settings → General → Pull Requests**，勾選 **Allow auto-merge**，即可讓自動更新 PR 於檢查通過後自動合併。
   - （選用）若啟用了要求 PR 必要檢查的 Branch Ruleset，可於 **Settings → Secrets and variables → Actions** 新增具備本儲存庫 `Contents: Read and write` 與 `Pull requests: Read and write` 權限的 Fine-grained PAT `AUTO_UPDATE_TOKEN`，讓機器人建立的 PR 能全自動觸發檢查與 Auto-merge。
2. 執行一次 **Actions → Auto-Update Aspia & Base Image → Run workflow**（可勾選 `force_rebuild`）即可自動建置並推送：
   - `ghcr.io/ritai-kgm10179/aspia-server-unofficial/router:latest`
   - `ghcr.io/ritai-kgm10179/aspia-server-unofficial/relay:latest`
3. （建議）前往 GitHub Package 設定頁面確認 `router` 與 `relay` 套件的可見性為 **Public**（若設為 Private，請先在 Arcane 中設定 GHCR Registry 登入憑證）。

---

## 📖 完整使用範例

### 範例 1：在 Arcane 建立專案（建議做法）

1. 擇一方式匯入專案：
   - **方法 A（GitOps 同步）**：在 Arcane 左側選單進入 **Projects → Create**（或 **GitOps Sync**）直接同步 `https://github.com/ritai-kgm10179/aspia-server-unofficial` 的 [`compose.yaml`](compose.yaml)。
   - **方法 B（自訂範本庫一鍵建立）**：在 Arcane **Settings → Templates** 新增本專案的範本庫網址，即可從範本選單直接展開專案：
     ```text
     https://raw.githubusercontent.com/ritai-kgm10179/aspia-server-unofficial/main/arcane/registry.json
     ```
2. 把以下內容貼入 Arcane 的 **.env Editor**（必填項目只有 `ASPIA_RELAY_PUBLIC_ADDRESS`）：
   ```dotenv
   # 必填：填入這台主機對外公開的 IP 或網域名稱
   ASPIA_RELAY_PUBLIC_ADDRESS=aspia.example.com

   # 選填：預設已指向 ghcr.io/ritai-kgm10179/aspia-server-unofficial（若自行 Fork 可修改）
   IMAGE_PREFIX=ghcr.io/ritai-kgm10179/aspia-server-unofficial
   ASPIA_ICON_URL=https://raw.githubusercontent.com/ritai-kgm10179/aspia-server-unofficial/main/assets/aspia-icon.svg

   # 選填：追蹤最新穩定版（含未來大版本）；若想鎖定特定大版本可改為如 3
   ASPIA_IMAGE_TAG=latest
   TZ=Asia/Taipei
   ARCANE_UPDATER_ENABLED=true
   ARCANE_UPDATER_DELAY=24
   ```
3. 點擊 **Deploy** 啟動堆疊。
4. 首次啟動時，系統會將一次性 `admin` 預設密碼寫入 `/etc/aspia/initial-admin-password`（權限 `0600`）而不直接印在容器日誌中，避免密碼殘留於集中式日誌系統。請透過終端機或 Arcane Web Terminal 讀取密碼與 `host_mlkem.pub`（`host_mlkem.pub` 亦可在 `aspia-router` 的 **Logs** 頁面檢視）：
   ```bash
   docker exec aspia-router cat /etc/aspia/initial-admin-password
   docker exec aspia-router cat /etc/aspia/host_mlkem.pub
   ```
   登入 Aspia Client 並修改 `admin` 密碼後，建議立即刪除該暫存密碼檔：
   ```bash
   docker exec aspia-router rm -f /etc/aspia/initial-admin-password
   ```
5. 開啟 Aspia Client / Host 設定連線資訊：
   - **Router 位址**：`aspia.example.com`（Host 連接埠 `8061`、Client 連接埠 `8062`）
   - **Router 公鑰**：填入剛剛取得的 `host_mlkem.pub` 內容
   - Relay 的 `relay_mlkem.pub` 已由容器透過共用磁碟區自動完成交握，無須手動設定。

---

### 範例 2：從 Windows Aspia 伺服器移轉既有設定與資料庫

如果你原本在 Windows 上已執行 Aspia Router／Relay，想把帳號、電腦 ID 清單與金鑰直接搬移到這個容器專案：

1. **先停止 Windows 上的服務**（避免 SQLite 資料庫處於寫入或鎖定狀態，並讓 `*-wal`／`*-shm` 暫存檔寫回主資料庫）：
   ```powershell
   # 在 Windows 系統管理員 PowerShell 執行
   Stop-Service aspia-router, aspia-relay
   ```
2. **取得 Windows 原有檔案**（預設位於 `C:\ProgramData\aspia\`）：
   - Router 資料庫：`router.db3`、`access_log.db3`、`email_queue.db3`，以及（`3.5.2+` 新增的）`sync/` 資料夾（Client 雲端同步資料庫）
   - Router 設定與金鑰：`router.conf`、`host_mlkem.pub`、`relay_mlkem.pub`（或舊版 `host.pub`、`relay.pub`，若檔案存在）
   - Relay 設定與金鑰：`relay.conf`、`relay_mlkem.pub`（若檔案存在）
   > ⚠️ **注意事項**：
   > - 若原本為舊版 Aspia v2（`router.json` / `relay.json`），無法直接相容，請先升級至較新版本（v3 以上）。
   > - 請**不要**複製舊版 `2.x` 遺留的 `router.pub`、`host.ini`、`host_storage.ini`、`secure/`、`*.bak` 或 `logs/`。
3. **修改 `compose.yaml` 為本地目錄掛載或複製進具名磁碟區**：
   以下示範在 `compose.yaml` 旁邊建立 `./data/` 資料夾掛載：
   ```bash
   # 在 Linux 主機建立目錄並放入從 Windows 複製過來的檔案
   mkdir -p ./data/router-config ./data/router-data/sync ./data/relay-config

   # 放入資料庫檔案與 sync 資料夾
   cp router.db3 access_log.db3 email_queue.db3 ./data/router-data/
   cp -r sync/* ./data/router-data/sync/ 2>/dev/null || true

   # 放入設定檔與公開金鑰（勿放入舊版 router.pub）
   cp router.conf ./data/router-config/
   cp host_mlkem.pub relay_mlkem.pub host.pub relay.pub ./data/router-config/ 2>/dev/null || true
   cp relay.conf ./data/relay-config/

   # 移除 Windows CRLF 換行並清空 listen_interface（避免綁定 Windows 舊 IP 導致啟動失敗）
   sed -i 's/\r$//' ./data/router-config/router.conf ./data/relay-config/relay.conf
   sed -i 's/\r$//' ./data/router-config/*.pub 2>/dev/null || true
   sed -i 's/^listen_interface=.*/listen_interface=/' ./data/router-config/router.conf ./data/relay-config/relay.conf

   # 設定容器非特權使用者 (UID/GID 1000) 權限
   chown -R 1000:1000 ./data
   chmod 700 ./data/router-config ./data/router-data ./data/relay-config
   chmod 600 ./data/router-config/router.conf ./data/relay-config/relay.conf
   ```
4. 在 `compose.yaml` 將對應磁碟區改為 Bind Mount（`./data/...`）後啟動：
   - 因 `ASPIA_MANAGE_CONFIG=true`（預設），啟動腳本會自動將 `relay.conf` 內的 `[router] address` 從 `127.0.0.1` 更新為 `aspia-router`，並保留 `[smtp]` 與所有原有帳號與金鑰。

---

### 範例 3：手動調整 `router.conf` / `relay.conf` 設定檔

本專案支援兩種調整方式：

#### 方式 A：保留大部分自動同步，僅補充進階區段（例如 `[smtp]` 郵件通知）
保持預設 `ASPIA_MANAGE_CONFIG=true`，直接編輯 `router.conf` 加上 `[smtp]` 區段即可。啟動腳本**只會更新環境變數有指定的欄位**，不會覆蓋其他區段。

#### 方式 B：完全由手動管理 `.conf` 檔（停用環境變數覆蓋）
1. 在 Arcane 的 `.env` 編輯器設定：
   ```dotenv
   ASPIA_MANAGE_CONFIG=false
   ```
2. 若想直接從主機文字編輯器修改設定檔，可將 [`compose.yaml`](compose.yaml) 的 `volumes:` 改為本地目錄掛載：
   ```yaml
   services:
     aspia-router:
       volumes:
         - ./config/router:/etc/aspia
         - ./data/router:/var/lib/aspia
         - aspia-public-keys:/run/aspia-keys
     aspia-relay:
       volumes:
         - ./config/relay:/etc/aspia
         - aspia-public-keys:/run/aspia-keys:ro
   ```
3. 修改完設定檔後重新啟動容器即可生效；健康檢查腳本會自動讀取 `.conf` 內的實際連接埠進行檢測（若變更連接埠，記得同步更新 `compose.yaml` 的 `ports:` 對應）。

---

### 範例 4：跨主機額外部署獨立 Relay 節點

若要在另一台 VPS 部署額外的 Relay 來分擔流量：
1. 在主機（Router 端）的 [`compose.yaml`](compose.yaml) 取消 `8063:8063/tcp` 連接埠註解並重新部署。
2. 取得 Router 的 Relay 公鑰：
   ```bash
   docker exec aspia-router cat /etc/aspia/relay_mlkem.pub
   ```
3. 在另一台 VPS 建立只包含 `aspia-relay` 的 `compose.yaml`：
   ```yaml
   services:
     aspia-relay:
       image: ghcr.io/ritai-kgm10179/aspia-server-unofficial/relay:latest
       container_name: aspia-relay-edge
       restart: unless-stopped
       read_only: true
       cap_drop:
         - ALL
       security_opt:
         - no-new-privileges:true
       tmpfs:
         - /tmp
         - /var/log/aspia
       environment:
         TZ: Asia/Taipei
         ASPIA_ROUTER_ADDRESS: router.example.com
         ASPIA_ROUTER_PORT: 8063
         # 跨主機部署時請手動填入剛剛取得的 relay_mlkem.pub 內容
         ASPIA_ROUTER_PUBLIC_KEY: <填入剛剛取得的 relay_mlkem.pub 內容>
         ASPIA_RELAY_PUBLIC_ADDRESS: relay2.example.com
         ASPIA_RELAY_PORT: 8070
       ports:
         - "8070:8070/tcp"
       volumes:
         - aspia-relay-config:/etc/aspia

   volumes:
     aspia-relay-config:
   ```

---

### 範例 5：純 Docker CLI 本機建置與執行

若不想依賴 GHCR，想直接於主機本機建置並啟動：

```bash
# 1. 下載專案並準備環境變數檔
git clone https://github.com/ritai-kgm10179/aspia-server-unofficial.git
cd aspia-server-unofficial
cp .env.example .env

# 2. 編輯 .env，至少填入 ASPIA_RELAY_PUBLIC_ADDRESS 與 IMAGE_PREFIX=aspia-local
sed -i 's|^ASPIA_RELAY_PUBLIC_ADDRESS=.*|ASPIA_RELAY_PUBLIC_ADDRESS=你的公開IP或網域|' .env
sed -i 's|^IMAGE_PREFIX=.*|IMAGE_PREFIX=aspia-local|' .env
sed -i 's|^ASPIA_IMAGE_TAG=.*|ASPIA_IMAGE_TAG=3.6.1|' .env

# 3. 使用 Docker Buildx 分別建置 router 與 relay 映像檔
docker build --target router -t aspia-local/router:3.6.1 .
docker build --target relay  -t aspia-local/relay:3.6.1 .

# 4. 啟動服務並讀取首次產生的 admin 密碼（修改密碼後請刪除該檔案）
docker compose up -d
docker compose exec aspia-router cat /etc/aspia/initial-admin-password
docker compose logs -f aspia-router
```

---

### 範例 6：使用 Podman 與 Podman Quadlet 部署（AlmaLinux / RHEL / Fedora 適用）

本專案內建符合 `podman-systemd.unit(5)` 最佳實踐的 [`quadlet/`](quadlet/) 單元設定，可由 `systemd` 原生管理服務生命週期與自動更新（支援 Rootful 與 Rootless，且完整處理 SELinux 標籤）。

#### 步驟 1：複製 Quadlet 檔案並建立環境設定

- **Rootful 模式（建議伺服器正式部署，使用 `/etc/containers/systemd/`）**：
  ```bash
  sudo mkdir -p /etc/containers/systemd
  sudo cp quadlet/*.network quadlet/*.volume quadlet/*.container /etc/containers/systemd/
  sudo cp quadlet/aspia.env.example /etc/containers/systemd/aspia.env
  sudo chmod 600 /etc/containers/systemd/aspia.env
  ```
- **Rootless 模式（單一使用者隔離環境，使用 `~/.config/containers/systemd/`）**：
  ```bash
  mkdir -p ~/.config/containers/systemd
  cp quadlet/*.network quadlet/*.volume quadlet/*.container ~/.config/containers/systemd/
  cp quadlet/aspia.env.example ~/.config/containers/systemd/aspia.env
  chmod 600 ~/.config/containers/systemd/aspia.env
  # 允許使用者登出後仍常駐背景執行
  loginctl enable-linger "$USER"
  ```

編輯 `aspia.env`，至少填入公開連線位址：
```dotenv
ASPIA_RELAY_PUBLIC_ADDRESS=aspia.example.com
```

#### 步驟 2：Dry-Run 語法驗證並啟動服務

先使用 Podman Generator 驗證語法無誤後再重新載入 `systemd`：

```bash
# Rootful 驗證與啟動（若為 Rootless，請改用 /usr/lib/systemd/user-generators/podman-user-generator --user --dryrun 與 systemctl --user）
sudo /usr/lib/systemd/system-generators/podman-system-generator --dryrun >/dev/null
sudo systemctl daemon-reload
sudo systemctl enable --now aspia-router.service aspia-relay.service
```

> [!TIP]
> 兩個 `.container` 單元皆啟用了 `Notify=healthy` 與 `Requires=aspia-router.service`，因此 `systemd` 會自動等 `aspia-router` 通過健康檢查後才啟動 `aspia-relay`。
> 若使用 **Podman 5.0 以上版本**，也可依檔內註解開啟 `HealthStartupCmd=` 以加速啟動期偵測。

#### 步驟 3：檢視日誌、健康狀態與啟用自動更新

```bash
# 讀取首次產生的 admin 密碼，並檢視日誌中的 host_mlkem.pub（Rootless 請去掉 sudo 並加上 --user）
sudo podman exec aspia-router cat /etc/aspia/initial-admin-password
sudo journalctl -u aspia-router -u aspia-relay -n 50 --no-pager

# 檢查容器健康狀態
sudo podman ps

# 啟用 Podman 自動檢查 GHCR 新版映像檔（含健康檢查失敗自動回滾）
sudo systemctl enable --now podman-auto-update.timer
```

#### AlmaLinux / RHEL 補充注意項目

- **SELinux 掛載標籤**：預設具名磁碟區已分別設定獨佔 `:Z`（`router-config`、`router-data`、`relay-config`）與共享 `:z` / `:ro,z`（`aspia-public-keys`）。若於 **Rootless 模式改用主機 Bind Mount**，請參考 `.container` 檔內註解取消 `# UserNS=keep-id:uid=1000,gid=1000` 或於 `Volume=` 加上 `:Z,U` 旗標。
- **Firewalld 開放連接埠**：
  ```bash
  sudo firewall-cmd --zone=public --permanent --add-port=8061/tcp
  sudo firewall-cmd --zone=public --permanent --add-port=8062/tcp
  sudo firewall-cmd --zone=public --permanent --add-port=8065/udp
  sudo firewall-cmd --zone=public --permanent --add-port=8070/tcp
  sudo firewall-cmd --reload
  ```
- **Podman Compose 相容性**：若不需 Quadlet，亦可直接使用 `podman compose up -d` 執行根目錄的 [`compose.yaml`](compose.yaml)（SELinux Enforcing 主機若改為 Bind Mount 需自行於路徑後方加上 `:Z`）。

---

## 🔌 連接埠與防火牆一覽

| 服務 | 連接埠 | 協定 | 用途 | 備註 |
| --- | --- | --- | --- | --- |
| `aspia-router` | `8061` | TCP | Aspia Host 連線 | 對外開放 |
| `aspia-router` | `8062` | TCP | Aspia Client 連線 | 對外開放 |
| `aspia-router` | `8063` | TCP | Aspia Relay 連線 | 預設僅於 Docker `aspia-net` 內部網路通訊；若需連接外部獨立 Relay 才需對外開放 |
| `aspia-router` | `8065` | UDP | 內建 STUN 伺服器 | 對外開放（協助 NAT 穿透直連） |
| `aspia-relay` | `8070` | TCP | Peer 資料中繼 | 對外開放 |

---

## ⚙️ 環境變數說明

### 通用與 Arcane 設定

| 變數名稱 | 預設值 | 說明 |
| --- | --- | --- |
| `IMAGE_PREFIX` | `ghcr.io/ritai-kgm10179/aspia-server-unofficial` | GHCR 映像檔路徑前綴 |
| `ASPIA_IMAGE_TAG` | `latest` | 追蹤的映像檔標籤（`latest` 會自動接收最新穩定版與大版本更新；若想鎖定特定大版本可改為如 `3`） |
| `ARCANE_UPDATER_ENABLED` | `true` | 是否允許 Arcane Auto-Updater 自動更新 |
| `ARCANE_UPDATER_DELAY` | `24` | Arcane 偵測到新版映像檔後的延遲更新時數（小時） |
| `TZ` | `UTC`（`.env.example` 為 `Asia/Taipei`） | 容器時區 |
| `ASPIA_LOG_LEVEL` | `1` | 日誌等級：`0`=追蹤、`1`=資訊、`2`=警告、`3`=錯誤、`4`=嚴重 |
| `ASPIA_LOG_TO_STDOUT` | `1` | 輸出日誌至標準輸出（供 Arcane Logs 即時檢視） |
| `ASPIA_LOG_TO_FILE` | `0` | 關閉容器內部寫入檔案日誌 |
| `ASPIA_MANAGE_CONFIG` | `true` | 是否於每次啟動時將環境變數同步寫入 `.conf`；設為 `false` 可完全保留手動修改 |

### Aspia Router (`aspia-router`)

| 變數名稱 | 預設值 | 說明 |
| --- | --- | --- |
| `ASPIA_ROUTER_HOST_PORT` | `8061` | Host 連線 TCP 連接埠 |
| `ASPIA_ROUTER_CLIENT_PORT` | `8062` | Client 連線 TCP 連接埠 |
| `ASPIA_ROUTER_CLIENT_BIND_IP` | *(空)* | 限制 Client 連接埠僅綁定於指定主機 IP（例如 `127.0.0.1` 供 SSH 通道首次登入） |
| `ASPIA_ROUTER_RELAY_PORT` | `8063` | Relay 連線 TCP 連接埠 |
| `ASPIA_ROUTER_STUN_ENABLED` | `1` | 啟用（`1`）或停用（`0`）內建 STUN |
| `ASPIA_ROUTER_STUN_PORT` | `8065` | STUN 監聽 UDP 連接埠 |
| `ASPIA_ROUTER_ACCESS_LOG_DAYS` | `45` | 存取紀錄保留天數（1–365 天） |
| `ASPIA_ROUTER_HOST_WHITELIST` | *(空)* | 允許連線的 Host IP/CIDR 白名單（半形逗號分隔） |
| `ASPIA_ROUTER_CLIENT_WHITELIST` | *(空)* | 允許連線的 Client IP/CIDR 白名單 |
| `ASPIA_ROUTER_RELAY_WHITELIST` | *(空)* | 允許連線的 Relay IP/CIDR 白名單 |

### Aspia Relay (`aspia-relay`)

| 變數名稱 | 預設值 | 說明 |
| --- | --- | --- |
| `ASPIA_RELAY_PUBLIC_ADDRESS` | *(必填)* | 對外公開的 IP 或網域名稱；填入 `auto` 可於啟動時透過 HTTPS 自動偵測公開 IP（自動排除內網與保留位址） |
| `ASPIA_ROUTER_ADDRESS` | `aspia-router` | Router 主機位址 |
| `ASPIA_ROUTER_PORT` | `8063` | Router 的 Relay 連接埠 |
| `ASPIA_ROUTER_PUBLIC_KEY` | *(空)* | 選填；同一台主機的堆疊會自動從 `/run/aspia-keys/relay_mlkem.pub` 讀取，跨主機部署獨立 Relay 時才需手動填入 |
| `ASPIA_RELAY_PORT` | `8070` | Peer 資料中繼 TCP 連接埠 |
| `ASPIA_RELAY_MAX_PEERS` | `100` | 最大同時中繼連線數（1–1000） |
| `ASPIA_RELAY_IDLE_TIMEOUT` | `5` | 連線閒置斷線逾時時間（1–60 分鐘） |

---

## 🔄 自動化更新機制說明

- **排程檢查**：[`.github/workflows/auto-update.yml`](.github/workflows/auto-update.yml) 每天 UTC 03:00（台北時間 11:00）自動執行。
- **雙重觸發條件**：
  1. 官網穩定版通道 `https://aspia.org/updates/stable.json`（含對應版本 Manifest 的官方 `.deb` 下載路徑與 `sha256` 校驗碼，並以 `dchapyshev/aspia` GitHub Releases API 作為備援）發布新的正式穩定版（排除舊版 `2.x`、`draft` 與 `prerelease`）。
  2. `debian:stable-slim` (`linux/amd64`) 基底映像檔有大版本或安全更新（Manifest Digest 變動）。
- **自動化流程**：偵測到更新時，先建立或更新 `chore/auto-update` 分支（同步修改 `VERSION` / `Dockerfile` / `.base-digest` / [`arcane/registry.json`](arcane/registry.json)）並自動開立 Pull Request（支援嘗試啟用 squash Auto-merge）→ 通過 `main` 分支 Ruleset 的 3 項必要檢查（Hadolint / ShellCheck / `actionlint` / 腳本單元測試 / Quadlet Dry-Run、Release 資產解析、Compose 全新啟動、原地升級相容性與 Podman 實跑煙霧測試、Trivy 掃描）並合併至 `main` 後 → [`build-and-publish.yml`](.github/workflows/build-and-publish.yml) 自動建置並推送含 SBOM、SLSA Provenance 與 Cosign 無金鑰簽章的新映像檔至 GHCR（同時發布不可變日期標籤如 `3.6.1-YYYYMMDD`），且建立對應的 GitHub Release；若手動觸發 `force_rebuild` 且無檔案異動，則直接重新建置與發布。
- **映像檔簽章驗證**：所有推送至 GHCR 的映像檔皆透過 Sigstore Cosign 無金鑰簽章，可使用以下指令驗證來源：
  ```bash
  cosign verify \
    --certificate-identity-regexp='^https://github\.com/ritai-kgm10179/aspia-server-unofficial/' \
    --certificate-oidc-issuer='https://token.actions.githubusercontent.com' \
    ghcr.io/ritai-kgm10179/aspia-server-unofficial/router:latest
  ```
- **Dependabot 自動合併**：每週檢查 GitHub Actions SHA 更新所建立的群組 PR，會由 [`.github/workflows/dependabot-auto-merge.yml`](.github/workflows/dependabot-auto-merge.yml) 自動啟用 squash Auto-merge（仍須通過上述 3 項必要檢查才會合併）。
- **全自動 PR 檢查權杖（選用）**：因 GitHub 預設會阻擋 `GITHUB_TOKEN` 開立的 PR 自動觸發 `pull_request` 工作流程，若希望每日自動 PR 不需手動「關閉後重開」即可自動執行檢查並啟用 Auto-merge，可於 **Settings → Secrets and variables → Actions** 建立 Fine-grained PAT Secret `AUTO_UPDATE_TOKEN`（僅需本儲存庫 `Contents: Read and write` 與 `Pull requests: Read and write` 權限）。
- **搭配 Arcane / Podman 自動更新**：
  - **Arcane**：預設 Compose 追蹤 `:latest` 標籤並保留 `com.getarcaneapp.arcane.updater=true`，Arcane 就會在冷卻期後自動下載並重建容器（若不希望自動跨大版本，可將 `.env` 的 `ASPIA_IMAGE_TAG` 改為指定大版本如 `3`）。
  - **Podman Quadlet**：單元檔已預設 `AutoUpdate=registry` 與 `Notify=healthy`，啟用 `podman-auto-update.timer` 後會自動偵測新版並於健康檢查失敗時自動回滾。

---

## ⚠️ 架構限制說明

上游 `dchapyshev/aspia` 目前僅官方提供 Linux `x86_64` `.deb` 預先編譯伺服器套件，因此本映像檔預設建置目標為 `linux/amd64`。

---

## 📄 授權條款

- **本儲存庫原創檔案**：包含 [Dockerfile](Dockerfile)、[compose.yaml](compose.yaml)、[`quadlet/*`](quadlet/)、`scripts/*.sh`、`tests/*.sh`、GitHub Actions 工作流程、說明文件與圖示資源，皆以 **[CC0 1.0 Universal](LICENSE)** 釋出至公眾領域。
- **建置後之容器映像檔**：映像檔內所包含的上游 [Aspia](https://github.com/dchapyshev/aspia) 執行檔依循 **GPL-3.0-or-later** 授權條款，[Dockerfile](Dockerfile) 中的 `org.opencontainers.image.licenses` 標籤亦維持 `GPL-3.0-or-later`；基底作業系統 Debian 套件則依循各自之原授權條款。
