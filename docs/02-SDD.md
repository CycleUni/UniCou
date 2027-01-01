# UniCou 軟體設計文件（SDD）

> 版本：v0.3（草案）｜日期：2026-11-23
> v0.3 變更：M0～M5 實作完成；新增 §22「實作對照」，記錄實作時與本文件不同的設計、新增的端點與事件，以及尚待處理的事項。內文其他章節以 v0.2 為準，兩者不一致時以 §22 與程式碼為準。
> v0.2 變更：套用已確認決策（A-02、A-03、A-05、A-06、A-07、A-08、D-02、D-03、D-05、D-09、D-10、D-12、D-14、D-16）；API 與 App 拆成兩個 Worker、API 一律在 `/api`；作答與簽到開放期間只存 DO、結束後轉存 D1；統計改用 CDN Cache API；寄信改外部交易信 API。
> 依據：`docs/01-feature-list.md`（功能 ID 與待決策 D-01～D-22）、`docs/research/zuvio-features-raw.md`、`docs/research/unibooks-backend-inheritance.md`、UniBooks `server/` 原始碼（唯讀）。
> **功能 ID 與 D-xx 編號以 `01-feature-list.md` 為準**；本文件只引用，不重新定義功能。本文件新增的架構待決策以 `A-xx` 編號。
> 標記「技術需求」者為非產品功能的工程需要（例如 Idempotency），不列入功能清單。

---

## 1. 目的與範圍

### 1.1 目的

定義 UniCou 的系統架構、資料模型、API、即時互動、安全、前端架構、測試與部署方式，作為後端 `api/`（Hono on Cloudflare Workers）與前端 `app/`（Flutter）的共同實作依據。

### 1.2 範圍

- **納入**：`01-feature-list.md` 中 AUTH、CRS、ROS、ATT、QST、LIVE、INT、PEER、EXAM、GRD、FBK、HW、SYS 十三個模組。設計細節以 MVP 與 v1.1 為主；v2 只保留資料模型與 API 的擴充空間，不展開。
- **排除**：`01-feature-list.md` 第 16 章（社群、交友、點數、PPT 套件、行政後台、是非／填空等題型…）。admin 角色只負責平台維運（帳號停權、教師開通、稽核查詢），不是學校行政後台。

### 1.3 版本對應

| 版本 | 內容 | 里程碑 |
|---|---|---|
| MVP | 一堂課的「簽到 → 出題 → 作答 → 看結果 → 匯出成績」 | M0～M4 |
| v1.1 | 助教、計分考卷、互評、公告推播、作業、xlsx… | M4（作業與上傳）、M5 |
| v2 | 搶答、作答監控、討論區、課堂回饋… | M6（只列 backlog） |

### 1.4 設計原則

1. **一個 Worker、API 永遠在 `/api`**：同一個 Worker 以 Static Assets 提供 Flutter Web（`/`）與管理後台（`/admin/`），只有 `/api/*`（REST 與 WebSocket，一律在 `/api/v1/...`）執行 Worker 程式（A-05，做法同 UniBooks）。上線前在 `*.workers.dev`、上線後以 Custom Domain 掛正式網域（A-08），兩個階段都同源。跨 origin 的設計（6.8）只保留給本機熱重載開發與 W→D 過渡期。
2. **伺服器時間為準**（C-SYS-03）：所有時窗、倒數、遲到判定只用伺服器時鐘。
3. **單一寫入者**：開放中的題目／點名只存在該課程 Durable Object 的 SQLite storage，由 DO 獨占寫入；結束後由 DO 轉存 D1 並驗證筆數，D1 狀態轉為 `closed` 之後才由 D1 直接寫（A-03，見 10.3）。
4. **安全預設**：fail closed、最小權限、每請求重讀角色、錯誤只回 i18n key。
5. **政策值集中**：所有時限、上限、限流額度只出現在第 12.5 節「政策值表」與後端 `src/lib/policy.ts`。

---

## 2. 名詞

| 名詞 | 定義 |
|---|---|
| 課程（course） | 教師開設的一門課，擁有名單、題庫、點名單。 |
| 課程內角色（course role） | 使用者在單一課程內的身分：`owner`（開課教師）、`ta`（助教）、`student`。與全域角色分開。 |
| 全域角色（global role） | 帳號層級：`admin`、`teacher`、`ta`、`student`。決定能否開課、能否使用學生端。 |
| staff | 課程內角色為 `owner` 或 `ta` 的人。 |
| 活動（activity） | 可「播放（開放作答）」的單位。一道單題、一份題組問答、一份計分考卷、一場同儕互評、一次快問快答，都是一個 activity。 |
| 小題（item） | activity 內的一道題（單選、多選、問答、圖片作答）。單題 activity 只有一個 item。 |
| 作答（response） | 一位學生（或一組）對一個 item 的答案。 |
| 交卷（submission） | 學生對一個 activity 的整體送出紀錄（計分考卷、題組用）。 |
| 點名單（attendance session） | 一次點名；含模式（人工／快速／GPS）、時窗與每位學生的紀錄。 |
| 課堂（class session） | 一次上課的時間區段，用來把同一天的活動與點名歸組（統計「課堂數」用）。 |
| CourseLive DO | 每門課一個的 Durable Object，處理即時推送、收答案、收簽到、倒數、抽點，並負責結束判定與轉存 D1。 |
| live 單位 | DO 內持有資料的開放中物件：一個 activity（含 run_no）或一張點名單。 |
| 結算（settle） | live 單位從結束觸發到資料完整轉存 D1 的過程：`closing → flushing → closed`（見 10.3、11.1）。 |
| 轉存（flush） | 結算中由 DO 把 SQLite storage 內的作答／簽到分批 upsert 到 D1。開放期間不轉存。 |
| Worker | `unicou`：Hono 後端（`/api/*`）＋整站 Static Assets。 |
| Static Assets | 同一個 Worker `unicou` 直接提供的靜態檔：Flutter Web（`/`）與管理後台（`/admin/`），不經 Worker 程式（4.2）。 |
| W 階段／D 階段 | W：上線前，整站在 `<name>.<acct>.workers.dev`；D：上線後，以 Custom Domain 掛在正式網域（A-08）。 |
| live ticket | 換取 WebSocket 連線用的短效 JWT（`token_type=ws`）。 |
| 動態點名碼 | 以時間窗 HMAC 產生、投影顯示的 6 位數字碼（A-04，技術需求）。 |
| 疑似場外 | GPS 簽到距離超過半徑時的標記（D-03），由教師人工確認。 |
| 政策值 | 可調的數值設定（時限、上限、限流），集中於政策值表。 |
| i18n key | 錯誤與訊息代碼，格式 `<domain>.err<Name>`，前端負責翻譯。 |

---

## 3. 系統架構圖

```mermaid
flowchart LR
  subgraph Clients
    W[Flutter Web<br/>瀏覽器]
    N[Flutter 原生 App<br/>iOS / Android / 平板]
  end

  subgraph CF[Cloudflare]
    direction TB
    EDGE[Edge：WAF 規則 / Custom Domain]
    subgraph AppW[Static Assets（同一個 Worker，不跑程式）]
      SA[Flutter Web /、管理後台 /admin/<br/>_headers CSP、SPA fallback]
    end
    subgraph Worker[Worker unicou：Hono（run_worker_first /api/*）]
      API[REST /api/v1/*]
      WSG[WS 閘道 /api/v1/courses/*/live/ws]
      QC[Queue consumers]
      CRON[Cron handlers<br/>含 live sweeper]
    end
    DO1[(CourseLive DO<br/>每課程一個，SQLite storage<br/>開放期間作答與簽到唯一存放處)]
    DO2[(RateLimiter DO)]
    DO3[(JobLock DO)]
    D1[(D1：unicou)]
    KV[(KV：FCM token)]
    CA[(Cache API caches.default<br/>統計，版本鍵、per-colo)]
    R2F[(R2：unicou-files 私有)]
    R2E[(R2：unicou-exports 私有)]
    Q[[Queues：email / push / export]]
    AE[(Analytics Engine)]
    RL{{Rate Limiting bindings}}
  end

  FCM[Firebase Cloud Messaging]
  SEN[Sentry]

  W -- HTTPS：同源 Cookie --> EDGE
  N -- HTTPS Bearer --> EDGE
  W -- WSS /api --> EDGE
  N -- WSS /api --> EDGE
  EDGE -- "其餘路徑（/、/admin/）" --> AppW
  EDGE -- "/api/*" --> Worker
  API --> D1 & KV & CA & R2F & R2E & Q & AE & RL & DO2
  API -- RPC（寫入、開放中讀取） --> DO1
  WSG -- upgrade 轉交 --> DO1
  DO1 -- 結束後分批轉存＋狀態寫回 --> D1
  CRON --> DO3
  CRON -- sweeper：RPC settle() --> DO1
  CRON --> D1
  QC --> MAIL
  QC --> FCM
  QC --> R2E
  Q --> QC
  API --> SEN
```

**資料流摘要**

- 一般 CRUD：Client → API Worker（中介層鏈）→ service → D1／KV。
- 即時作答與簽到：Client 以 REST 送出（帶 `Idempotency-Key`）→ API Worker 驗證身分、課程角色、zod → RPC 到 CourseLive DO → DO 寫入自身 SQLite（回應前已耐久提交）並回應 → DO 經 WebSocket 推送統計。**開放期間不寫 D1。**
- 結束：結束觸發（教師停止、倒數到期、閒置上限、課堂／課程結束）→ DO 進入 `closing`（寬限後封存）→ `flushing`（分批冪等轉存 D1）→ 驗證筆數後 `closed` → D1 成為唯一資料來源（見 10.3）。
- 讀取：API Worker 依 D1 `status` 路由；`open／closing／flushing／flush_failed` 問 DO，`closed` 讀 D1（統計經 Cache API）。
- 推送：只走 WebSocket（下行為主）；上行只有 `hello`、`ping` 與 v2 的監控事件。
- 非同步工作：寄信、推播、匯出走 Queues。

---

## 4. 部署拓撲與 Cloudflare 資源清單

### 4.1 環境與部署階段（A-05、A-08）

一個 Worker `unicou`（設定在 `api/wrangler.jsonc`）服務整個站：`/api/*` 由 Hono 處理（`run_worker_first`），其餘路徑是 Static Assets——Flutter App 在根目錄（A-21）、管理後台在 `/admin/`（docs/04-admin.md）。Static Assets 由 `scripts/build-site.sh` 建置到 `build/site`，不經 Worker、不計 Worker 請求費。

| 環境 | W 階段（上線前，`*.workers.dev`） | D 階段（上線後，正式網域，A-08） | D1／R2／KV |
|---|---|---|---|
| local | `npm start`：整站 `http://localhost:8787`（`/`、`/admin/`、`/api/*`）。熱重載開發另有 App `http://localhost:8080`、Admin `http://localhost:4321`（跨 origin，以本機 `APP_ORIGINS` 開 CORS） | — | Miniflare 本機模擬 |
| production | `https://unicou.<acct>.workers.dev`（整站） | `https://<domain>`（Custom Domain，整站） | 正式 |

- **W 階段**：整站在 workers.dev 主機，同源；`APP_ORIGINS` 為空，CORS 完全關閉。
- **D 階段**：Worker 以 Custom Domain（`api/wrangler.jsonc` 的 `routes`：`{ "pattern": "<domain>", "custom_domain": true }`）掛整個主機，Cloudflare 自動建立 DNS 與憑證。`routes` 目前是 `unicou.app`，已是 D 階段。同源，`APP_ORIGINS` 為空。若日後要讓其他 Worker 接手某個子路徑（如 UniBooks 的 `/about`），在同一主機加 Workers Route 即可：Custom Domain 上的 Worker 被視為 origin，route 上的 Worker 會先執行。

- **切換（W → D）**：API Worker 在過渡期同時保留 `workers_dev: true`，讓已發佈的原生 App（API base URL 指向 workers.dev）在 `min_app_version` 強制更新前仍可用；過渡期 `APP_ORIGINS` 保留舊 App origin。Cookie 為 host-only，Web 使用者在新網域需重新登入一次（R-21）。過渡期長度見 A-22。

### 4.2 Binding 清單

**Worker `unicou`**（`api/wrangler.jsonc`，只有一份設定，同 UniBooks）。Binding 一律 `UNICOU_*`、資源一律 `unicou-*`（Analytics Engine 資料集 `unicou_*`），與同帳號的 UniBooks 區隔；KV 不寫 ID，首次部署依名稱自動建立（Hyperdrive 先手動建立，見 `docs/database.md`）。

| 類別 | Binding 名稱 | 資源名稱（production） | 用途 |
|---|---|---|---|
| Hyperdrive | `UNICOU_DB` | `unicou` | Neon Postgres（`docs/database.md`），migrations 於 `src/db/migrations` |
| KV | `UNICOU_KV` | 自動建立 | FCM OAuth token 快取（課程讀穿快取見 12.1：資料庫版本號＋Cache API） |
| R2 | `UNICOU_R2_FILES` | `unicou-files` | 題目附圖、作答圖片、公告附件、作業檔（全部私有，不開公開網域） |
| R2 | `UNICOU_R2_EXPORTS` | `unicou-exports` | 匯出檔，lifecycle 規則到期刪除 |
| Durable Objects | `UNICOU_COURSE_LIVE` | class `CourseLive` | 每課程即時互動、結束判定與轉存 |
| Durable Objects | `UNICOU_RATE_LIMITER` | class `RateLimiter` | 固定窗計數（小時／日級、登入類） |
| Durable Objects | `UNICOU_JOB_LOCK` | class `JobLock` | cron 互斥（`runAlone`，每次 cron 執行只取一把 `cron:<排程>` 鎖，同一排程重疊時第二次整批不跑；每個工作只掛在一個排程）、匯入名單 mutex |
| Durable Objects | `UNICOU_JOB_ALARM` | class `JobAlarm` | 時間驅動工作的計時器：DO alarm 設在下次到期時間，沒事就不設，取代每分鐘 cron（10.3.6） |
| Durable Objects | `UNICOU_MCP_OAUTH` | class `OAuthStore` | MCP 的 OAuth 狀態（`docs/11-mcp-server.md`） |
| Service Binding | `UNICOU_AUTH` | `uniauth`（`UniCouClient`） | CycleUni 帳號（22.39） |
| Queues（consumer） | — | `uniauth-events-unicou`（DLQ `uniauth-events-unicou-dlq`） | UniAuth 帳號事件 |
| Queues（producer） | `UNICOU_PUSH_QUEUE` | `unicou-push`（DLQ `unicou-push-dlq`） | FCM 推播（v1.1） |
| Queues（producer） | `UNICOU_EXPORT_QUEUE` | `unicou-export`（DLQ `unicou-export-dlq`） | CSV／xlsx 產生、作業打包（v2） |
| Rate Limiting | `UNICOU_API_READ_LIMIT` | namespace 2001 | 全域讀取，未登入（或 token 無法歸屬）per IP |
| Rate Limiting | `UNICOU_API_WRITE_LIMIT` | namespace 2002 | 全域寫入，未登入（或 token 無法歸屬）per IP |
| Rate Limiting | `UNICOU_API_USER_READ_LIMIT` | namespace 2008 | 全域讀取，已登入 per user |
| Rate Limiting | `UNICOU_API_USER_WRITE_LIMIT` | namespace 2009 | 全域寫入，已登入 per user |
| Rate Limiting | `UNICOU_CACHE_BYPASS_LIMIT` | namespace 2003 | `?v=` 繞快取 |
| Rate Limiting | `UNICOU_LIMIT_10_PER_MIN` | namespace 2004 | 路由層共用 |
| Rate Limiting | `UNICOU_LIMIT_30_PER_MIN` | namespace 2005 | 路由層共用 |
| Rate Limiting | `UNICOU_LIMIT_60_PER_MIN` | namespace 2006 | 路由層共用 |
| Rate Limiting | `UNICOU_LIMIT_120_PER_MIN` | namespace 2007 | 路由層共用 |
| Rate Limiting | `UNICOU_LIMIT_300_PER_MIN`／`UNICOU_LIMIT_6000_PER_MIN` | namespace 2011／2010 | 公開加入／未登入的登入與換發上限（per IP） |
| Rate Limiting | `UNICOU_MCP_AUTHORIZE_LIMIT`／`UNICOU_MCP_TOKEN_LIMIT`／`UNICOU_MCP_USER_LIMIT` | namespace 2012／2013／2014 | MCP server |
| Analytics Engine | `UNICOU_ACTIVITY_EVENTS` | dataset `unicou_activity` | 活躍使用者（後台統計） |
| Analytics Engine | `UNICOU_API_METRICS` | dataset `unicou_api` | 每請求延遲、狀態碼、路由 |
| Analytics Engine | `UNICOU_LIVE_METRICS` | dataset `unicou_live` | 連線數、作答吞吐、結算與轉存延遲 |
| Static Assets | `UNICOU_ASSETS` | `../build/site` | Flutter Web（`/`）與管理後台（`/admin/`），`run_worker_first: ["/api/*"]` |
| Version metadata | `UNICOU_VERSION_METADATA` | — | `/health` 與 Sentry release 的版本 |
| Cache API | —（`caches.default`，非 binding） | — | 統計回應的版本鍵快取（12.2）、不可變檔案物件 |
| DO alarm | `UNICOU_JOB_ALARM` | 到期時才觸發，無固定週期 | 排程點名開放（T-ATT-09）、排程播放（T-LIVE-14，v2）、**live sweeper**（10.3.6）；`17 * * * *` 每小時對帳一次 |
| Cron | — | `17 * * * *` | 只留必須每小時跑的：學生自選時段的讀書提醒、分頁的學校名單同步、JobAlarm 對帳（資料庫已被叫醒，順便做）。沒有事要做的那一小時不碰資料庫（22.77）；其他工作都是每日 |
| Cron | — | `0 19 * * *`（台北 03:00） | 清理（`cleanupUntilDone`：有積壓就再跑一輪，最多 24 輪或 10 分鐘）：過期 refresh／一次性 token、過期名單預覽（過期後 1 天）、超過保存期的稽核（365 天）、匯出檔紀錄、上傳檔、GPS 座標、`queue_dedupe`、匯入題目的 Idempotency-Key（24 小時，`question_import_keys`）、整門課複製紀錄（24 小時，`course_copies`）、加入滿 7 天仍未認領的公開訪客（連同作答）、已刪除活動留下的紀錄、已刪除課程的全部資料列與檔案（12.5「資料保存」「課程刪除＝整門清除」）、超過保存期限的作業繳交檔（12.6） |
| Cron | — | `0 19 * * *`（同上） | 每日一致性檢查（`closed` 活動的 D1 筆數抽查、D1 孤兒檔案）；共用學校名冊補同步（`school.changed` 事件已即時處理） |
| Cron | — | `0 23 * * *`（台北 07:00） | 學習預警（22.23）：逐課評估規則、寫入 `learning_alerts`、推播新預警數給教師與助教；學生一年沒用的個人題目集：通知與清除（22.97）；自行啟用教師身分、一直沒有開課的帳號：通知與改回學生（22.108） |
| Observability | — | `observability`：Workers Logs，取樣 10%，`invocation_logs: false`（22.76） | Workers Logs |
| Routes | — | `workers_dev: false`；Custom Domain `unicou.app` | 見 4.4 |

> namespace_id 是本帳號內自選的標籤，不得與 UniBooks（1001～1009）重複，因此改用 2001 起。
> 目前不寄任何 Email（14.1）：沒有寄信的 Queue、binding 或 secret。

**Static Assets**（同一個 Worker）

| 類別 | 設定 | 用途 |
|---|---|---|
| Static Assets | `assets.directory: "../build/site"`、`binding: "UNICOU_ASSETS"`、`not_found_handling: "single-page-application"`、`html_handling: "auto-trailing-slash"`、`run_worker_first`: `/api/*` 與 MCP server 的路徑（22.80） | `/` 為 Flutter Web、`/admin/` 為管理後台；`_headers` 由 `scripts/build-site.sh` 合併（App 的 `/*` 規則；`/admin/*` 先移除再設定 Admin 自己的 CSP） |
| Routes | `workers_dev: false`；Custom Domain `unicou.app` | 見 4.1 |

### 4.3 Vars 與 Secrets

`wrangler.jsonc` 只有一份設定，vars 是 production 值；本機 `wrangler dev` 以 `.dev.vars` 覆寫（`.dev.vars.example`，不進版控）。**沒有任何網址設定**：App、管理後台與 API 同一個 origin，Worker 從請求本身取得 origin（Origin 檢查、WS upgrade、信件連結）；網域只出現在 Custom Domain 的 route。

| 名稱 | 類型 | 說明 |
|---|---|---|
| `ENVIRONMENT` | var | `development` / `test` / `staging` / `production` |
| `APP_ORIGINS` | var | 逗號分隔的**跨 origin** 白名單（只允許完整 `https://host[:port]`，不接受萬用字元與 `*`）。部署的 env 一律為空＝CORS 完全關閉；只在本機熱重載開發（`.dev.vars`：`http://localhost:8080`、`:4321`）與 W→D 過渡期使用（6.8） |
| `SMOKE_ENABLED` | var | `1` 時啟用 `/api/v1/_smoke/*` 測試端點（只在本機 `.dev.vars`；production 強制關閉，啟動時檢查） |
| `FCM_PROJECT_ID` | var | FCM HTTP v1 專案 |
| `MIN_APP_VERSION` | var | App 低於此版本時，啟動先提示更新（`/api/v1/config`，22.79） |
| `APP_STORE_URL` | var（只有 Flutter 建置讀取） | iOS 更新按鈕開啟的 App Store 頁，結尾的編號也用來查詢商店版本；空字串＝沒有按鈕，也不查詢（22.79） |
| `SECRET_KEY` | secret | 主金鑰，≥ 32 字元，所有 HKDF 推導的來源；不足即 fail closed |
| `FCM_SERVICE_ACCOUNT` | secret | Service account JSON（簽 OAuth JWT 用） |
| `SENTRY_DSN` | secret | 錯誤回報 |

- 啟動檢查（fail closed）：`APP_ORIGINS` 任一項不是 `https://` 完整 origin（development／test 允許 `http://localhost:<port>`）或含 `*` → 拒絕啟動（所有請求回 503 並寫 Sentry）；`ENVIRONMENT=production` 且 `SMOKE_ENABLED=1` → 同樣拒絕。
- Worker 自身 origin＝請求 URL 的 origin（Cloudflare 只把綁定此 Worker 的主機名送進來：workers.dev 與 Custom Domain）。非 https 的請求在 development／test 以外一律不視為合法 origin，寫入類請求回 403。本機 `wrangler dev` 以 `dev.host` 保留 `localhost:8787`，否則它會把請求改寫成第一個 route 的主機。

**Flutter App 建置參數**（`app/tool/defines.dart` 從 `api/wrangler.jsonc` 的 vars 產生 `build/dart-defines.json`，本機疊上 `api/.dev.vars`；同 UniBooks 的 `set-env.js`）

| 名稱 | 說明 |
|---|---|
| `API_BASE` | API 的 origin，**不含** `/api`。Web 建置一律為空字串＝同源（同一個 Worker 同時在 workers.dev 與正式網域服務）；原生 App 用 `wrangler.jsonc` 的 `SITE_ORIGIN`（空著時原生建置拒絕執行）。用戶端一律在後面加 `/api/v1` |
| `BASE_HREF` | `/`（根模式；route 模式的 `/<prefix>/` 保留但未使用） |

### 4.4 部署拓撲

```mermaid
flowchart TB
  subgraph DEV[本機：npm run deploy]
    BS[scripts/build-site.sh：Flutter Web + Astro → build/site] --> DEP[wrangler]
  end
  DEP -- 1. wrangler d1 migrations apply --remote --> D1[(D1)]
  DEP -- 2. wrangler deploy --> WK[Worker unicou<br/>/api/* 程式 + Static Assets]
  APP[app/] -- fastlane / 手動 --> STORE[App Store / Play 內測]
```

**wrangler 設定與環境**

| 設定 | Worker `name` | 網址 |
|---|---|---|
| 最上層（production） | `unicou` | `unicou.<acct>.workers.dev`；上線後加 Custom Domain `<domain>` |

- W→D 不再換 env：`workers_dev` 與 Custom Domain 可同時開，同一個 Worker、同一份 Durable Object 資料；上線只是在 `routes` 加上 Custom Domain（目前為空）。
- Web 與 API 同一個 Worker、一起部署與回滾；不保留舊版原生 App 的相容路徑：破壞性變更直接改，部署時調高 `MIN_APP_VERSION` 請使用者更新（R-12）。
- 原生 App 透過 `GET /api/v1/config` 取得 `min_app_version`，低於即提示更新。

---

## 5. 後端分層與目錄結構

### 5.1 分層規則

```
routes（薄 controller：zod 驗證、角色守衛、呼叫 service、組回應）
  └─ services（商業邏輯、交易、稽核；不認識 Hono Context）
       ├─ db（drizzle schema 與 `createDb()`；所有 D1 查詢都走 drizzle 查詢建構器）
       ├─ live client（封裝對 CourseLive DO 的 RPC）
       └─ lib（無狀態工具）
durable-objects（CourseLive 等；內部邏輯拆到 policies/ 純函式）
queues / jobs（非同步消費者與 cron，呼叫 services）
```

- routes 不直接寫 SQL（eslint 禁止 routes import `db`）；services 不讀 `c.req`。
- D1 存取一律透過 drizzle-orm（承襲 UniBooks）：函式內 `const db = createDb(env.DB)`，不放進 Hono context、不快取；寫法準則見 12.3。
- DO 內的判定（遲到分類、計分、統計、限流）寫成純函式放 `durable-objects/live/policies/`，可在 Node 環境單測。
- 所有 zod schema 放 `src/schemas/`，前端的錯誤碼清單由 `scripts/export-error-codes.ts` 匯出。

### 5.2 目錄結構（UniCou repo）

```
UniCou/
├─ wrangler.jsonc
├─ package.json            # scripts: dev, lint, typecheck, format:check, test, check, deploy
├─ tsconfig.json           # strict, noUnusedLocals, moduleResolution: bundler
├─ eslint.config.js        # typescript-eslint strict + import 規則（新增）
├─ .prettierrc             # singleQuote, printWidth 140, trailingComma all（承襲）
├─ vitest.config.ts        # @cloudflare/vitest-pool-workers
├─ src/
│  ├─ index.ts             # export default { fetch, queue, scheduled } + DO class exports
│  ├─ app.ts               # Hono app、全域中介層、路由掛載
│  ├─ env.ts               # Env / AppEnv 型別
│  ├─ middleware/
│  │  ├─ secureHeaders.ts  # 新增
│  │  ├─ cors.ts           # APP_ORIGINS 白名單 CORS；空白名單＝完全關閉（新增，6.8）
│  │  ├─ origin.ts         # sameOriginGuard（改寫：接受白名單 origin）
│  │  ├─ rateLimit.ts      # apiThrottle / platformRateLimit / rateLimit / outcomeLimit
│  │  ├─ auth.ts           # 解析 Cookie 或 Bearer、每請求重讀使用者
│  │  ├─ courseRole.ts     # requireCourseRole（新增）
│  │  ├─ idempotency.ts    # 解析與驗證 Idempotency-Key（新增）
│  │  ├─ cache.ts          # viewerEdgeCache（Cache API，12.2）
│  │  └─ error.ts
│  ├─ routes/              # auth, me, courses, members, groups, folders, activities,
│  │                       # responses, live, attendance, announcements, assignments,
│  │                       # uploads, files, stats, exports, admin, config, health, smoke（僅本機）
│  ├─ schemas/             # zod：每個 domain 一檔；common.ts 放 uuid、cursor、分頁
│  ├─ services/
│  │  ├─ accounts/         # passwords, tokens, oneTimeTokens, activation
│  │  ├─ courses/ roster/ groups/ activities/ grading/ attendance/
│  │  ├─ live/             # liveClient.ts：DO RPC 封裝
│  │  ├─ files/ exports/ stats/
│  │  ├─ notify/           # push.ts、fcm.ts、deviceTokens.ts（Email 已移除，14.1）
│  │  └─ admin/audit.ts
│  ├─ lib/
│  │  ├─ jwt.ts            # HKDF 分型（info 前綴 unicou/v1/）
│  │  ├─ crypto.ts session.ts http.ts body.ts limits.ts policy.ts
│  │  ├─ cache.ts edgeCache.ts upload.ts media.ts
│  │  ├─ sql.ts            # drizzle 片段：inList / notInList（json_each）、outer()（承襲）
│  │  ├─ cursor.ts         # 新增：cursor 編解碼
│  │  ├─ attend-code.ts    # 改寫自 member-token.ts
│  │  ├─ geo.ts            # Haversine 距離
│  │  ├─ csv.ts xlsx.ts    # 匯出，含公式注入防護
│  │  └─ time.ts ids.ts sentry.ts errors.ts
│  ├─ db/ index.ts schema.ts migrations/   # index.ts：createDb()（drizzle-orm/d1）並 re-export schema
│  ├─ durable-objects/
│  │  ├─ live/ CourseLive.ts protocol.ts store.ts alarms.ts policies/
│  │  │        settle.ts     # 結束判定與狀態機（10.3）
│  │  │        flush.ts      # 分批冪等轉存、cursor、驗證、purge
│  │  │        outbox.ts     # D1 狀態寫回（status outbox）與重試
│  │  ├─ RateLimiter.ts
│  │  └─ JobLock.ts
│  ├─ queues/ email.ts push.ts export.ts
│  └─ jobs/ index.ts scheduledOpen.ts liveSweeper.ts cleanup.ts consistency.ts
├─ test/                   # 對應 src 結構；helpers/ 放登入、建課、假時鐘
├─ scripts/ export-error-codes.ts
├─ loadtest/               # k6 腳本（M3）
└─ docs/
```

### 5.3 全域中介層順序

```
observe → secureHeaders → cors → apiThrottle → sameOriginGuard → (route) auth → courseRole → platformRateLimit → idempotency → handler
onError(errorHandler)   // 錯誤回應同樣經 cors 加上 Access-Control-* 標頭，前端才讀得到 error code
```

- 不產生、不儲存每請求編號（`X-Request-Id`／`request_id`）：錯誤監測交給外部服務（Sentry），暫不做使用者自行回報的機制。`observe` 最前，確保限流與錯誤回應也被記錄與量測。
- `cors` 在 `apiThrottle` 之前：預檢 `OPTIONS` 不帶 cookie、不碰 D1，直接由 cors 回應（白名單外或白名單為空 → 404，不帶任何 `Access-Control-*`）。
- `apiThrottle` 在 `sameOriginGuard` 之前（承襲 UniBooks 順序），被擋的請求不碰 D1。
- `apiThrottle` 的計數對象（7 #11）：請求帶的 access token（同 auth 的取法：有 `Authorization: Bearer` 用它，否則 `__Host-uc_at`）只驗 HMAC 簽章與 `token_type`（不查 D1、不看停權與 `token_version`），通過就以 `u:<sub>` 計；過期但簽章正確、且過期未滿 `REFRESH_TTL` 者也算（08:10 多數用戶端是帶著過期 token 開 App 的）。無 token、格式錯、簽章不符、型別不符一律退回 `ip:<CF-Connecting-IP>`，因此偽造 token 無法換到別的桶。驗出的 user id **不**寫入 context，授權只信 `auth`。
- 路由只掛在 `/api/*`；其他路徑一律 404（W 階段的 workers.dev 主機也只服務 `/api/*`）。

---

## 6. 認證授權

### 6.1 認證路徑選擇（A-01，已定）與理由

| 用戶端 | 傳遞方式 | 存放 | 理由 |
|---|---|---|---|
| Flutter Web | HttpOnly Cookie。D 階段同源；W 階段 same-site、cross-origin，經 `APP_ORIGINS` 白名單 CORS（credentials）（6.8） | 瀏覽器 cookie jar；JS 讀不到 | Flutter Web 若把 token 放 `localStorage`／記憶體，任何 XSS（含第三方套件）可直接讀走；HttpOnly 讓 token 不進 JS。cookie 設在 API 主機（`__Host-` host-only）並用 SameSite。CSRF 由 SameSite＋sameOriginGuard（Origin 白名單）雙重防護。 |
| 原生 App | `Authorization: Bearer <access>` | access 只在記憶體；refresh 存 `flutter_secure_storage`（iOS Keychain、Android Keystore 加密） | 原生 HTTP client 沒有可靠的 cookie 語意，也沒有 CSRF 問題（不是瀏覽器，不會被第三方網站代發請求）。Keychain／Keystore 是平台提供的最佳秘密存放處。 |

### 6.2 兩條路徑如何共存

1. **登入時決定通道**：`POST /api/v1/auth/login` 的 body 帶 `client: "web" | "native"`（zod enum）。
   - `web`：以 `Set-Cookie` 下發 `__Host-uc_at`（access）、`__Secure-uc_rt`（refresh，Path `/api/v1/auth/`、SameSite=Strict）、`uc_session`（非機密提示）；body **不含** token，只含 `access_expires_at`（讓跨 origin 的 App 不必讀 cookie 就能主動 refresh）。
   - `native`：body 回 `{access_token, refresh_token, expires_in}`；**不設** cookie。
   - `client=web` 但請求缺 `Origin`，或 Origin 不是「允許的 Web origin」（Worker 自身 origin（取自請求）或 `APP_ORIGINS` 內的一項，下稱**允許 origin**）→ 400 `auth.errClientMismatch`，避免非瀏覽器取得 cookie session 後偽裝。
2. **refresh family 綁通道**：`refresh_tokens.client_kind` 記錄 `web` / `native`。web family 的 refresh 只接受來自 cookie；native family 只接受 body。拿 native refresh 放進 cookie（或反之）→ 401 並作廢 family。
3. **請求解析順序**（`middleware/auth.ts`）：
   - 有 `Authorization: Bearer` → 只用 Bearer，**完全忽略 cookie**（避免混用時被 cookie 誤授權）。
   - 否則讀 `__Host-uc_at` cookie。
   - 兩者都沒有 → 匿名。
4. **CSRF（sameOriginGuard，改寫）**：對非安全方法（以及 WS upgrade）依序判斷：
   - 有 `Origin`：必須是允許 origin，否則 403 `common.errForbiddenOrigin`。
   - `Sec-Fetch-Site`：`same-origin`、`none` 放行；`same-site` **只有在 Origin ∈ `APP_ORIGINS` 時**放行（同 site 的其他 `*.<acct>.workers.dev` Worker 不會在白名單內）；`cross-site` 只有公開作答（`/api/v1/public/*`，不讀 cookie）且 Origin ∈ `APP_ORIGINS` 時放行，其餘 403。
   - 兩個 header 都沒有則放行（承襲：非瀏覽器、不帶 cookie）。Bearer 請求即使來自瀏覽器也安全，因為第三方頁面拿不到 token。
5. **WebSocket**：兩端都先呼叫 `POST /api/v1/courses/{cid}/live/ticket` 取得 20 秒 live ticket（Cookie 或 Bearer 皆可），再以 `Sec-WebSocket-Protocol: unicou.v1, ticket.<jwt>` 連線 `wss://<API 主機>/api/v1/courses/{cid}/live/ws`（承襲：token 絕不放 query string）。如此 Web 與原生走同一條 WS 驗證路徑。瀏覽器的 upgrade 一律帶 `Origin`：必須是允許 origin（與 CORS 同一份白名單），否則 403；原生 App 不帶 `Origin` 時放行（靠 ticket）。
6. **登出**：web 清 cookie 並撤銷 family；native 呼叫 `POST /auth/logout` 帶 refresh（body），並刪除 secure storage。
   - **web 登出時連不上伺服器**：HttpOnly cookie 只有伺服器能清除，所以 App 在瀏覽器留下「尚欠一次登出」的記號（`sign_out_owed`，整個瀏覽器共用，不含個人資料），送達後才移除。記號還在時，啟動一律先送登出、不呼叫 `/me`，送不出去也維持登出；恢復連線或回到頁面時再送，其他分頁也在這時登出。access cookie 已過期時先 refresh 再送，refresh 也被拒絕（401）才算工作階段已不存在。
   - **登出後的下一次登入要重新驗證**：登出 UniCou 不會登出 CycleUni（帳號頁與其他產品照常），所以共用電腦上的下一個人按登入，CycleUni 原本會直接替前一個人作答。`POST /auth/logout`（工作階段已不存在時也算）、`/auth/logout-all`，以及 refresh 因工作階段被撤銷或帳號停用而失敗時，伺服器留下 `uc_signed_out` 記號（`api/src/lib/signedOut.ts`），整個瀏覽器共用，新分頁與重新載入都有效。記號還在時：
     - App、管理後台、MCP 與網頁的學校登入前往 CycleUni 時帶 `prompt=login&fresh=1`，CycleUni 先結束這個瀏覽器在那邊的登入再請人登入；登入頁也不顯示瀏覽器的帳號選擇視窗（FedCM）。
     - `redeemUniauthCode` 拒絕在記號之前登入 CycleUni 所得的代碼（`ctx.authTime`；400 `auth.errSignInCodeInvalid`），不論從哪個入口來。
     - 沒有登出（第一次來、工作階段自然過期）不留記號，照舊直接登入。原生 App 讀不到記號，登入（不含「確認身分」）一律帶 `fresh=1`。
     - 不寫資料庫，也不用 Durable Object。測試：`api/test/routes/signOutMark.test.ts`、`app/test/features/auth/account_center_prompt_test.dart`、`admin/test/accountCenter.test.ts`、`mcp-server/test/oauth.test.ts`。
   - 有新的登入時，先送出欠的登出再登入，新的工作階段建立後移除記號；同一分頁的登入與登出依序進行，遲到的登出不會結束新的工作階段。學校登入（整頁轉址，由伺服器設定 cookie）必須等欠的登出送達才離開頁面。瀏覽器不能儲存資料時沒有記號，只在本機登出。
   - **管理後台共用同一個記號**：後台與 App 同源、共用 cookie，所以讀寫同一個記號（localStorage `flutter.uc.v1.g.sign_out_owed`，值為 JSON `true`；`admin/src/lib/signOut.ts`）。後台登出先寫記號再送，伺服器確認（成功，或 refresh 也被拒絕後的 401）才移除；沒送達時登入頁會說明，並在載入、恢復連線或回到頁面時再送。後台各分頁的登入與登出以 Web Locks（`navigator.locks`，名稱 `uc.session`）依序進行，遲到的登出回應不會清掉另一個分頁剛登入的 cookie；登出在等待鎖之前就先寫記號，輪到時記號已不在（別的分頁已送達，或已重新登入）就不再送。瀏覽器不支援或拒絕 Web Locks 時，只保證同一分頁內的順序。App 目前不使用這個鎖。記號還在時，後台每頁先送登出，不讀 `/me` 也不用它的快取：送達後回登入頁，送不出去顯示離線畫面。已開著的後台頁面在其他分頁或 App 寫下記號時（`storage` 事件），或回到頁面時（`visibilitychange`、從上一頁快取恢復的 `pageshow`）發現記號，會立即清除畫面上的資料與快取，再照同樣方式處理；正在登出的分頁不受影響。在後台登入（CycleUni 或密碼）必須等欠的登出送達，否則以「服務暫時無法使用」拒絕；從 CycleUni 帶回的授權碼這時不兌換也不清除，重新整理即可再試。例外是前一個帳號已停用（登出回 403 `auth.errAccountDisabled`）：它的工作階段本來就不能用，登入照常進行。登入成功後移除記號。瀏覽器不能儲存資料且伺服器也連不上時，後台帳號頁顯示登出失敗。
7. **CORS（新增）**：只對 `APP_ORIGINS` 白名單開放，細節見 6.8.2；`APP_ORIGINS` 為空（D 階段、同源）時 CORS 完全關閉，任何 `OPTIONS` 預檢一律 404（不回 `Access-Control-*`）。原生 App 不受 CORS 限制。

### 6.3 Token 類型（HKDF 分型）

| token_type | HKDF info | 壽命 | 用途 |
|---|---|---|---|
| `access` | `unicou/v1/jwt/access` | 15 分 | API 存取 |
| `refresh` | `unicou/v1/jwt/refresh` | 14 天（旋轉） | 換新 access |
| `ws` | `unicou/v1/jwt/ws` | 60 秒（只用於握手） | WebSocket 連線 |
| `upload` | `unicou/v1/jwt/upload` | 15 分 | 兩段式上傳第二段 |
| `download` | `unicou/v1/jwt/download` | 5 分 | 私有檔案短效下載連結 |
| `mcp` | `unicou/v1/jwt/mcp` | 30 天；含管理權限 8 小時 | MCP 連線的 ticket（22.80） |
| `mcp_identity` | `unicou/v1/jwt/mcp_identity` | 15 分鐘 | 連接 MCP 時已登入、尚未同意（22.80） |
| （非 JWT）點名碼 | `unicou/v1/attend-code` | 10 秒時間窗（換碼後 5 秒寬限、提前 1 秒） | 動態點名碼（A-04） |
| （非 JWT）啟用／重設連結 | 存 SHA-256 | —（已停用：不寄信，14.1） | 原 D-13 啟用連結、C-AUTH-04 |

- 所有 info 字串帶 `unicou/v1/` 前綴，與 UniBooks 的 `unibooks/jwt/*`、`unibooks/member-token` 不同，即使誤用同一把 `SECRET_KEY` 也不能互通。
- payload 必含 `sub`、`token_type`、`jti`、`iat`、`exp`；access 另含 `auth_time`（給 `requireRecentSignIn`）與 `fam`（refresh family，登出全部時用）。驗證時強制比對 `token_type`。

### 6.4 Cookie 命名

所有 cookie 都由 API Worker 設定、**不設 `Domain`**（host-only，只回送給 API 主機），兩個階段屬性相同：

| Cookie | 屬性 | 說明 |
|---|---|---|
| `__Host-uc_at` | HttpOnly, Secure, SameSite=Lax, Path=/ | access。`__Host-` 保證 host-only、Path=/、Secure，同 site 的其他子網域無法覆寫 |
| `__Secure-uc_rt` | HttpOnly, Secure, SameSite=Strict, Path=/api/v1/auth/ | refresh。Path 限縮在 `/api/v1/auth/`（兩個階段 API 都在 `/api`，路徑不變）。同一請求帶到 2 個以上 `uc_rt`（疑似同 site 子網域以 `Domain=` 植入）→ 400 並清除，不旋轉（R-20） |
| `uc_session` | Secure, SameSite=Lax（非 HttpOnly，值為 `1`） | 同源（D 階段）時讓 Web 啟動判斷是否呼叫 `/me`；W 階段 App 讀不到 API 主機的 cookie，改直接呼叫 `/me` |
| `uc_access` | Secure, SameSite=Lax，比 access 早 30 秒過期 | 同源時讓 Web 主動 refresh；跨 origin 時改用 login／refresh 回應的 `access_expires_at` |
| `uc_signed_out` | Secure, SameSite=Lax, Path=/，30 天（非 HttpOnly） | 這個瀏覽器登出 UniCou 的時間（epoch ms），不是秘密也不含身分。下一次登入成功時刪除（6.2 第 6 點） |

> SameSite 以 site（eTLD+1）判斷、不看 origin：W 階段 App 與 API 同 site，Lax／Strict cookie 在帶 credentials 的 `fetch` 中都會送出。

### 6.5 Refresh 旋轉與重放偵測（承襲）

- D1 `refresh_tokens` 白名單，每個 jti 一列，以 `family_id` 串鏈。
- 旋轉：`db.batch([insert 新列, UPDATE ... SET rotated_at=? WHERE jti=? AND rotated_at IS NULL AND revoked_at IS NULL])`，以 `meta.changes` 判斷是否搶到。
- 60 秒寬限內重放（多分頁、原生 App 前後景切換重試）→ 回同一對新 token。
- 超過寬限的重放 → 作廢整個 family、寫 audit `auth.refresh_replay`、401 `auth.errSessionRevoked`。
- token 儲存層（D1）故障 → 503 `common.errUnavailable`，不回 401（避免我方故障登出使用者）。

### 6.6 角色模型

**全域角色**（`users.role`）

| 角色 | 取得方式 | 能力 |
|---|---|---|
| `student` | Google／Apple 登入建立，或教師匯入／加入後以 Google／Apple 認領邀請（T-ROS-02，6.7） | 學生端功能 |
| `ta` | 教師以 email 邀請不存在的帳號時建立（T-AUTH-02，D-11：email 登入，不造 `ta_` 帳號） | 不可開課、不可使用學生端；只能在被指派的課程擔任 `ta` |
| `teacher` | 學生提出教師申請（首次登入的歡迎頁選「我是教師」或在設定中申請）並經該校 school admin／平台 admin 核准；或可信來源直接成為教師：學校帳號登入帶教師身分、校方選課名單列為授課教師、admin 改角色（T-AUTH-01，A-07，22.33） | 可開課；可在他人課程擔任 `ta`；可用加課碼以學生身分加入他人課程 |
| `admin` | 只能由 seed／既有 admin 授予 | 平台維運：審核教師申請、停權、查稽核；**不自動擁有課程權限**；可用加課碼以學生身分加入課程，在該課只有學生權限 |

**課程內角色**（`course_members.course_role`）：`owner`、`ta`、`student`。

**守衛**

- `requireAuth`：每請求從 D1 重讀 `role, is_active, is_banned, token_version`（承襲），並在同一個查詢以 `EXISTS` 確認該 access 的 refresh family 未被撤銷（單一裝置登出），停權、降級、登出立即生效；每個已登入請求只有這一次 D1 往返。
- `requireGlobalRole('teacher')`：開課等。
- `requireCourseRole(['owner','ta'])`：每請求查 `course_members`（主鍵查詢，單列），課程被刪除或成員被移除立即失效（新增）。結果放 `c.var.courseRole`。
- `requireRecentSignIn`：`auth_time` 在 15 分鐘內（刪課、作廢全部 session、改密碼）。

**權限矩陣（摘要）**

| 動作 | owner | ta | student | admin |
|---|---|---|---|---|
| 建立課程 T-CRS-01 | 全域 teacher 才可 | ✗ | ✗ | ✗ |
| 編輯課程、加課碼 T-CRS-02/03 | ✓ | ✓ | ✗ | ✗ |
| 刪除課程 T-CRS-05 | ✓（需近期登入） | ✗ | ✗ | ✗ |
| 管理助教 T-AUTH-02 | ✓ | ✗ | ✗ | ✗ |
| 名單、分組、點名、出題、播放、批改、匯出 | ✓ | ✓ | ✗ | ✗ |
| 作答、簽到、交作業、互評 | ✗ | ✗ | ✓ | ✗ |
| 看匿名題作答者 | ✗（D-05） | ✗ | ✗ | ✗（無 API） |
| 停權使用者、開通教師、查稽核 | ✗ | ✗ | ✗ | ✓ |

> 權限矩陣在測試中以表格驅動（每條路由 × 每個角色）驗證，見第 17 章。

### 6.7 帳號啟用（D-13）：邀請，不寄信

> 2026-12 更新：**目前完全不寄 Email**（14.1）。原本的啟用連結、自行註冊與驗證信、忘記／重設密碼端點都已移除。

- 教師匯入、單筆加入學生或邀請 TA 時，若 email 不存在：仍預先建立 `users`（`password_hash = NULL`、`activated_at = NULL`）與選課／TA 資料列，但**不寄信**。這個待啟用帳號就是一份「邀請」：`users.invite_expires_at`（migration 0001）＝現在＋`POLICY.INVITE_TTL`（**90 天**，寒假匯入的名單開學時仍可認領）；再次邀請、教職員手動續期、課程有在上課都會延長期限，且只延後不提前（22.36）。
- 受邀者以 **Google 或 Apple 登入**，且供應商回報的 Email 已驗證（Google `email_verified=true`）並與待啟用帳號相同 → 認領該帳號：連結登入方式、設定 `activated_at`、清除 `invite_expires_at`，登入的就是這個帳號（不會另建一個）。已過期的邀請不認領：先比照清理工作刪除，再當作新 Email 處理。
- 過期邀請由每日的清理工作（cron `0 19 * * *`，`jobs/cleanup.ts` → `services/accounts/invitations.ts`）刪除：仍未啟用且 `invite_expires_at < now` 的帳號，連同其選課、分組、點名紀錄等以該使用者為鍵的資料一併刪除（同一批次、每句都再檢查仍為過期待啟用，已啟用帳號永不刪除），寫 `audit_events`（`account.invite_expired`）。有其他帳號併入的待啟用帳號不再到期（合併時清掉 `invite_expires_at`），因為裡面已有真人的紀錄；本人仍可登入認領。
- 待啟用帳號沒有密碼也無法取得密碼，只能用 Google／Apple 登入；`POST /auth/login` 對它回與「密碼錯誤」相同的 `auth.errInvalidCredentials`（防帳號列舉）。

### 6.8 兩個部署階段的認證與 CORS（A-08、A-20）

#### 6.8.1 認證矩陣

| 階段／用戶端 | App 與 API 關係 | 認證 | CORS | sameOriginGuard 接受 | WS Origin |
|---|---|---|---|---|---|
| Web（W、D 兩階段，同源） | 同源（workers.dev 或 `https://<domain>`） | HttpOnly Cookie（6.4） | 關閉（`APP_ORIGINS=""`，預檢 404） | `Sec-Fetch-Site ∈ {same-origin, none}`，Origin＝請求自身 origin | 必須＝請求自身 origin |
| W 階段 Web | cross-origin、same-site（`<acct>.workers.dev`，待 M0 驗證） | HttpOnly Cookie（屬性不變，設在 API 主機） | 開：只對 `APP_ORIGINS`，`Allow-Credentials: true` | `same-site` 且 Origin ∈ `APP_ORIGINS` | 必須 ∈ `APP_ORIGINS` |
| local | `localhost:8080` → `localhost:8787`，same-site | 同 W 階段 cookie 模式（Chrome／Firefox 允許 localhost 的 Secure cookie） | 開：`APP_ORIGINS=http://localhost:8080` | 同 W 階段 | 同 W 階段 |
| 原生 App（任何階段） | 不適用 | Bearer＋secure storage（不變） | 不需要 | 不帶 Origin／Sec-Fetch-* → 放行 | 不帶 Origin → 放行 |

#### 6.8.2 CORS 規則（`middleware/cors.ts`）

- `APP_ORIGINS` 為空 → middleware 完全不輸出任何 `Access-Control-*`，`OPTIONS` 一律 404。
- 請求 `Origin` 與白名單逐字比對（scheme＋host＋port，大小寫正規化後比對；不做後綴或萬用字元比對）。不在白名單 → 不加 CORS 標頭（瀏覽器自然擋下讀取），預檢回 404。
- 命中時：`Access-Control-Allow-Origin: <該 origin>`（絕不回 `*`）、`Vary: Origin`、`Access-Control-Allow-Credentials: true`。
- 預檢：`Access-Control-Allow-Methods: GET, POST, PUT, PATCH, DELETE`；`Allow-Headers` 為 `CORS_ALLOW_HEADERS`（`middleware/cors.ts`）：`Content-Type, Idempotency-Key, Authorization`，加上 `X-Guest-Token`、`X-UniCou-App`、SEB 的五個標頭與 `X-UniCou-Tat`（也需要 `Authorization`：上傳 PUT 以 `Authorization: Upload <token>` 帶上傳 token，見 13.1；允許此標頭本身不授予任何權限）；`Max-Age: CORS_MAX_AGE`（600 秒）。
- `Access-Control-Expose-Headers: Retry-After, Idempotent-Replayed`（前端需讀 429 等待時間）。
- 錯誤回應（含 401、429、5xx）同樣加 CORS 標頭，否則前端只看到 network error。
- CORS 只決定「瀏覽器能否讀回應」，不是 CSRF 防線；寫入仍由 sameOriginGuard 檢查 Origin（6.2 第 4 點）。

#### 6.8.3 同 site 假設與驗證（M0 必做）

- 假設：`workers.dev` 在 Public Suffix List（以 `workers.dev` 一層列入），故 `<acct>.workers.dev` 是 registrable domain，App 與 API 主機同 site。若 PSL 實際列的是 `*.workers.dev`（或日後改變），每個 Worker 主機各自成為一個 site，App → API 變成 cross-site，SameSite cookie 不會在 `fetch` 中送出，且會受第三方 cookie 封鎖影響。
- 驗證（M0-B12，A-05 改為單一 Worker 後只用於本機熱重載與 W→D 過渡期，不再是部署前提）：`smoke/cross-origin.spec.ts` 以 Playwright（Chromium、WebKit、Firefox）開啟 App Worker 主機上的頁面，在頁面內以 `fetch(API_URL + '/api/v1/_smoke/cookie', {method:'POST', credentials:'include'})` 取得與正式相同屬性的 `__Host-` 與 `__Secure-`（Path=/api/v1/auth/）測試 cookie，再呼叫 `/api/v1/auth/_smoke/echo` 與 `/api/v1/_smoke/echo`，斷言兩個 cookie 都被送出、`Sec-Fetch-Site=same-site`、CORS 標頭正確，且從不在白名單內的 origin 呼叫會被擋。`/_smoke/*` 只在 `SMOKE_ENABLED=1`（staging）存在。M1 完成 refresh 後，`smoke/auth-refresh.spec.ts` 以真實帳號重跑「登入 → 等 access 過期 → refresh → `/me`」。
- 任一瀏覽器失敗即判定假設不成立：改用同一個 origin 開發（`npm run start` 由 Worker 提供網頁）。

---

## 7. 安全設計（對照 UniBooks）

標記：**承襲**＝照搬設計；**改寫**＝沿用概念但改參數或流程；**新增**＝UniBooks 沒有。

| # | 項目 | UniBooks 現況 | UniCou 設計 | 標記 |
|---|---|---|---|---|
| 1 | HKDF 分型 JWT | jose HS256；HKDF info `unibooks/jwt/<type>`；4 型 | info 改為 `unicou/v1/jwt/<type>`；新增 `ws`、`download` 型；`SECRET_KEY` < 32 字元 fail closed | 改寫 |
| 2 | Refresh 旋轉與重放偵測 | D1 白名單、family、60 秒寬限、503 不登出 | 同；family 增加 `client_kind`，web／native 通道不可互換 | 改寫 |
| 3 | Cookie | `__Host-ub_at`、`__Secure-ub_rt`、`ub_session`、`ub_access` | 改名 `__Host-uc_at`、`__Secure-uc_rt`、`uc_session`、`uc_access` | 改寫 |
| 4 | Bearer | 支援但非主要 | 原生 App 主要路徑；有 Bearer 時忽略 cookie | 改寫 |
| 5 | 每請求重讀角色 | 讀 role、isActive、isBanned | 同，另加 `token_version`（改密碼後舊 access 立即失效）與課程內角色重讀 | 承襲＋新增 |
| 6 | requireRecentSignIn | 15 分鐘 | 同；用於刪課、改密碼、登出全部裝置 | 承襲 |
| 7 | 密碼雜湊 | PBKDF2-SHA256 100k、timingSafeEqual、needsRehash | 同 | 承襲 |
| 8 | 防帳號列舉 | 帳號不存在也做 dummy hash | 同；未啟用帳號與錯誤密碼同回應；註冊、重寄啟用信不揭露存在與否 | 承襲 |
| 9 | 單次連結 token | 只存 SHA-256、條件式 UPDATE 消耗 | 用於啟用連結（D-13）、重設密碼（C-AUTH-04）、email 驗證 | 承襲 |
| 10 | 時間窗 HMAC | member-token，30 秒、HKDF `unibooks/member-token` | 改為動態點名碼：HKDF `unicou/v1/attend-code`，訊息 `<attendanceId>:<step>`，截斷成 6 位數字，接受目前與前一個時間窗 | 改寫 |
| 11 | apiThrottle（第 1 層） | 讀 1500／寫 300 每 60 秒 per IP | 校園出口 IP 只有少數幾個（致理約 4 個），per IP 會讓全校擠同一桶。改為：帶有效簽章 access token 的請求 per user（讀 1200／寫 300 每 60 秒）；未登入或 token 無法歸屬者 per IP（讀 15000／寫 15000 每 60 秒，依 12.5 的估算）。只驗 JWT 簽章、不查 D1（5.3）；第 2、3 層 per-user／per-route 不變 | 改寫 |
| 12 | platformRateLimit（第 2 層） | `scope:userId`（無則 IP），綁定 LIMIT_N_PER_MIN | 同；作答、簽到、上傳、加課碼各自 scope | 承襲 |
| 13 | rateLimit DO / outcomeLimit（第 3 層） | 固定窗；只計失敗 | 同；登入失敗、加課碼錯誤、動態點名碼錯誤用 outcomeLimit | 承襲 |
| 14 | sameOriginGuard | Sec-Fetch-Site + Origin；WS upgrade 再檢 | Origin 比對「允許 origin」＝Worker 自身 origin（取自請求，非 https 一律拒絕）∪ `APP_ORIGINS`；`same-site` 只在 Origin ∈ `APP_ORIGINS` 時放行；`cross-site` 只有公開作答放行；WS upgrade 用同一份白名單（6.2、6.8） | 改寫 |
| 15 | Turnstile | 登入、註冊、忘記密碼；fail closed；5 秒 timeout | 已移除（§22.86）：UniCou 沒有密碼登入，人機驗證在 CycleUni 的登入頁 | 不承襲 |
| 16 | readCapped + 驗證 | 串流讀 body，64KB 上限；部分路由手寫驗證 | 同；**全部路由**用 zod（body、query、path、header），issue message 即 i18n key；交卷 body 上限另設 256KB | 改寫 |
| 17 | 錯誤格式 | `{error:{code}}`；dev 才附 stack | 同（不附 request_id；錯誤追蹤交給 Sentry） | 承襲 |
| 18 | SQL injection | drizzle 參數化、frag、`json_each` 繞 100 參數 | 同：所有 D1 查詢走 drizzle 建構器，複雜語句用 `sql` 模板（值一律參數化、表欄位以 schema 物件插值），清單用 `inList` | 承襲 |
| 19 | 兩段式 R2 上傳 + sniff | token 綁 user/content_type/max_bytes；魔術位元組；`If-None-Match: *` | 同；sniff 擴充 webp、heic（D-15）、pdf、mp3/wav（v2 音檔）；作業檔（任意格式）不 sniff 型別但強制 `Content-Disposition: attachment` | 改寫 |
| 20 | 私有檔案讀取 | private bucket、`no-store`、`nosniff`、CSP sandbox | 全部檔案私有；下載前檢查課程成員資格；回應加 `nosniff`、`CSP: sandbox`；圖片以短效 `download` token 讓 `<img>` 可直接載入 | 改寫 |
| 21 | 稽核 | `audit_events`，可進 `db.batch` | 同；記錄課程刪除、名單匯入、成績修改、點名覆寫、匯出、角色變更、停權 | 承襲 |
| 22 | 版本化快取 | `cached()`、30 秒版本記憶、失敗退回計算 | 版本號改放 D1 `cache_versions`、項目改放 Cache API（KV 寫入額度太低）；只用於課程詳情與我的課程（`course:<id>`、`user-courses:<uid>`）；成績統計改由 #23 處理 | 修改 |
| 23 | Edge 快取 | 只快取與觀看者無關的回應 | 觀看者無關：`/config`、錯誤碼清單、已授權後的不可變檔案物件。新增統計（D-16）：`caches.default` 以 D1 `courses.stats_rev` 版本鍵；key 含角色、學生視角含 user id；授權檢查一律先於快取查詢；對瀏覽器 `Cache-Control: private, no-store`（12.2） | 改寫 |
| 24 | 條件式 UPDATE / partial unique index | `meta.changes`、`isUniqueViolation` | 同；作答唯一性、加課碼唯一、點名唯一、狀態轉移皆用條件式 UPDATE | 承襲 |
| 25 | Queue 去重 | 至少一次投遞 → dedupe 表 | 同（`queue_dedupe`）；寄信成功後才記錄（承襲 UniBooks `email_sent` 的順序） | 承襲 |
| 26 | cron 互斥 | `runAlone`（OrderLock DO） | 改用 `JobLock` DO，同語意 | 承襲 |
| 27 | DO WebSocket 安全 | 每連線 20 則／10 秒；4001 過期、4003 停用；Worker 只轉可信值 | 同；改用 DO RPC 傳遞已驗證的身分（不靠 header）；upgrade 的 Origin 以 CORS 同一份白名單檢查；新增 4009 被取代、4010 課程結束 | 承襲＋改寫 |
| 28 | Sentry | `@sentry/cloudflare` | 同；不送 PII（只送 user id 與 route） | 承襲 |
| 29 | 整合測試 | vitest-pool-workers、applyD1Migrations | 同 | 承襲 |
| 30 | CI 閘門 | typecheck、format:check、test、deploy --dry-run | 同，加 `lint` 與錯誤碼同步檢查 | 承襲＋新增 |
| 31 | secureHeaders | 無（Worker 層） | Hono `secureHeaders`：HSTS、`X-Content-Type-Options`、`Referrer-Policy: strict-origin-when-cross-origin`、`Permissions-Policy`（只開 `geolocation=(self)`、`camera=(self)`）、`X-Frame-Options: DENY`（API Worker 回應）；`Cross-Origin-Resource-Policy` 設 `same-site`（Hono 預設 `same-origin` 會讓 W 階段 App 以 `<img>` 載入 API 主機的 `/api/v1/files/*` 失敗）；Web 文件的 CSP 與 Permissions-Policy 由 App Worker 的 `_headers` 提供（7.1） | 新增 |
| 32 | Request ID | 無 | 取消：不產生、不儲存每請求編號（避免每筆都存 ID 佔空間）；錯誤監測交給外部服務（Sentry），暫不做使用者自行回報機制 | 取消 |
| 33 | Idempotency-Key | 無 | 送出答案、交卷、簽到、互評必填；DO 內以 `(user_id, key)` 存 24 小時；同 key 不同 body → 422 `common.errIdempotencyMismatch` | 新增（技術需求） |
| 34 | Cursor 分頁 | `page/page_size` | 高頻清單（名單、作答、點名紀錄、稽核）一律 cursor | 新增 |
| 35 | ESLint | 無 | typescript-eslint strict；禁止 `any`、禁止 routes import db | 新增 |
| 36 | 全面 zod | 部分 | 100% 路由；`test/zod-coverage.test.ts` 掃描路由表確保每條都有 schema | 新增 |
| 37 | 匿名保護 | 無此需求 | D-05：匿名 item 的作答 API 回應在序列化層移除 `user_id`、姓名；匯出同樣處理；匿名不可逆（開放後不可改回記名） | 新增 |
| 38 | CSV／xlsx 公式注入 | 無此需求 | 以 `= + - @ \t \r` 開頭的儲存格前置 `'` | 新增 |
| 39 | GPS 座標隱私 | 無此需求 | 座標只保留到該次點名結束後 30 天（政策值，§22.46），只有 staff 可讀，日誌不記座標 | 新增 |
| 40 | CORS | 無（同源） | W 階段以 `APP_ORIGINS` 精確白名單開 CORS（不接受 `*`、`Vary: Origin`、cookie 模式帶 `Allow-Credentials`）；白名單為空即完全關閉；錯誤回應也帶 CORS 標頭（6.8.2） | 新增 |
| 41 | 寄信 | Mailjet v3.1 經 `EMAIL_QUEUE`；10 秒 timeout；永久性 4xx 直接 ack；401/403/408/429 與 5xx 重試；不記錄收件者與連結 | 同；供應商以轉接器抽象（預設 Mailjet），secret 名稱通用化 `EMAIL_API_KEY`／`EMAIL_API_SECRET`（14.1） | 承襲＋改寫 |
| 42 | DO 結算與轉存 | 無此需求 | 開放期間只存 DO；結束後分批冪等轉存 D1、驗證筆數與 rev 總和才標記 `closed`；cron sweeper 以 `runAlone` 補推（10.3） | 新增 |

### 7.1 Flutter Web 的 CSP

Flutter Web 以 `flutter build web --wasm --no-web-resources-cdn` 建置，CanvasKit／skwasm 與字型全部自帶，不連 gstatic（中文字型 NotoSansTC 只隨 Web 版打包，原生 App 用系統字型，見 22.64）。CSP 與文件層安全標頭由 Static Assets 的 `_headers` 提供（靜態檔不經 Worker）；App 的規則由 `tool/gen_headers.dart` 產生，與環境無關：

```
Content-Security-Policy: default-src 'self'; script-src 'self' 'wasm-unsafe-eval' https://challenges.cloudflare.com;
  frame-src https://challenges.cloudflare.com; img-src 'self' blob: data:; connect-src 'self';
  style-src 'self' 'unsafe-inline'; font-src 'self'; object-src 'none'; base-uri 'self'; frame-ancestors 'none'
```

- App 與 API 同源，所以全部來源都是 `'self'`；CSP Level 3 的 `'self'` 也涵蓋同主機的 `ws:`／`wss:`（即時連線）。私有檔案 `GET /api/v1/files/{fid}?t=`（13.3）同樣是 `'self'`。
- `/admin/*` 由 `scripts/build-site.sh` 先移除 App 的標頭，再套管理後台自己的 CSP（docs/04-admin.md）。
- `base-uri 'self'`：App 依賴 `<base href>`（`'none'` 會讓 base 標籤失效）。
- 同一份 `_headers` 另設 `X-Frame-Options: DENY`、`X-Content-Type-Options: nosniff`、`Referrer-Policy: strict-origin-when-cross-origin`、`Permissions-Policy: geolocation=(self), camera=(self)`（定位與相機由 App 文件使用，標頭必須在 App 主機）。API Worker 的 JSON 回應另加 `Content-Security-Policy: default-src 'none'; frame-ancestors 'none'`。

> `style-src 'unsafe-inline'` 為 Flutter 引擎注入樣式所需。

---

## 8. 資料模型

### 8.1 通則

- D1（SQLite）。主鍵 `id TEXT` 為 **UUIDv7**（時間可排序，cursor 分頁直接用 `id`）。
- 時間一律 `INTEGER`，UTC epoch 毫秒（欄位名 `*_at`）；App 以裝置的時區顯示與選取，課程時區不同時在旁邊加註（§22.103）。
- 布林為 `INTEGER` 0/1 並加 `CHECK (x IN (0,1))`；列舉以 `TEXT` + `CHECK (x IN (...))`。
- JSON 欄位（`*_json`）存結構化設定，寫入前一律經 zod 驗證；不在 JSON 內放需要索引的欄位。
- 軟刪除欄位 `deleted_at`；唯一性用 **partial unique index**（`WHERE deleted_at IS NULL`）。
- 外鍵：D1 預設啟用 `PRAGMA foreign_keys`；刪除策略以應用層軟刪除為主，`ON DELETE CASCADE` 只用在純附屬表。
- 樂觀並發：會被多人同時改的列有 `rev INTEGER`，更新時 `WHERE rev = ?`。
- migration 必須讓上一版 Worker 照常運作（先 migrate 再 deploy，承襲；只指部署空檔與回滾，不是舊版 App）：新增欄位要有預設值；刪欄位分兩次部署。
- 欄位標「v1.1」「v2」者可於該版本 migration 才加入，此處先定義避免日後破壞相容。

### 8.2 ERD

```mermaid
erDiagram
  users ||--o{ refresh_tokens : has
  users ||--o{ one_time_tokens : has
  users ||--o{ course_members : joins
  courses ||--o{ course_members : has
  courses ||--o{ groups : has
  groups ||--o{ group_members : has
  users ||--o{ group_members : in
  courses ||--o{ folders : has
  courses ||--o{ class_sessions : has
  courses ||--o{ activities : has
  folders ||--o{ activities : contains
  class_sessions ||--o{ activities : "played in"
  activities ||--o{ activity_items : has
  activity_items ||--o{ item_options : has
  activities ||--o{ activity_group_snapshots : freezes
  activities ||--o{ submissions : receives
  activity_items ||--o{ responses : receives
  submissions ||--o{ responses : groups
  courses ||--o{ attendance_sessions : has
  class_sessions ||--o{ attendance_sessions : "held in"
  attendance_schedules ||--o{ attendance_sessions : generates
  attendance_sessions ||--o{ attendance_records : has
  users ||--o{ attendance_records : "checks in"
  courses ||--o{ announcements : has
  courses ||--o{ assignments : has
  assignments ||--o{ assignment_submissions : receives
  files ||--o{ attachments : "linked by"
  activities ||--o{ peer_criteria : has
  activities ||--o{ peer_targets : opens
  peer_criteria ||--o{ peer_reviews : scored
  courses ||--o{ export_jobs : has
  users ||--o{ device_tokens : registers
  users ||--o| calendar_feeds : subscribes
  users ||--o{ teacher_applications : applies
  schools ||--o{ teacher_applications : reviews
  users ||--o| self_teachers : "not proven yet"
  users ||--o{ audit_events : acts
  courses ||--o{ roster_imports : stages
  courses ||--o| course_rosters : keeps

  users {
    text id PK
    text email UK
    text role
    int is_active
    int is_banned
    int token_version
  }
  courses {
    text id PK
    text owner_id FK
    text title
    text join_code UK
    int visible_to_students
  }
  course_members {
    text course_id PK
    text user_id PK
    text course_role
    int seat_no
    text student_no
  }
  activities {
    text id PK
    text course_id FK
    text kind
    text status
    text answer_mode
    int anonymous
  }
  activity_items {
    text id PK
    text activity_id FK
    text type
    real points
  }
  responses {
    text id PK
    text item_id FK
    text user_id FK
    text group_id
    text answer_json
    int rev
  }
  attendance_sessions {
    text id PK
    text course_id FK
    text mode
    text status
    int opened_at
  }
  attendance_records {
    text attendance_id PK
    text user_id PK
    text status
    int gps_flag
  }
  files {
    text id PK
    text r2_key UK
    text purpose
    text status
  }
```

### 8.3 資料表定義

#### 帳號

**users**

| 欄位 | 型別 | 約束／說明 |
|---|---|---|
| id | TEXT | PK |
| email | TEXT | NOT NULL；小寫正規化；唯一（partial：`deleted_at IS NULL`）。登入帳號（D-12） |
| password_hash | TEXT | NULL＝尚未啟用（D-13） |
| password_params | TEXT | PBKDF2 參數（needsRehash 用） |
| display_name | TEXT | NOT NULL，≤ 50 |
| default_student_no | TEXT | NULL；個人預設學號（加入課程時帶入 `course_members.student_no`） |
| role | TEXT | `CHECK (role IN ('student','ta','teacher','admin'))`，預設 `student` |
| is_active | INTEGER | 預設 1 |
| is_banned | INTEGER | 預設 0 |
| token_version | INTEGER | 預設 0；改密碼、登出全部時 +1 |
| email_verified_at | INTEGER | NULL |
| activated_at | INTEGER | NULL |
| locale | TEXT | `zh-TW` / `en`（C-AUTH-05） |
| notify_prefs_json | TEXT | 推播偏好（S-AUTH-02，v1.1） |
| periods_json | TEXT | NULL；個人節次表（JSON `[{label, start_time, end_time}]`，migration 0001，22.10）。只用於使用者自己的課表顯示與複製到課程的範本，不改變任何課程的時間 |
| created_at, updated_at, deleted_at | INTEGER | |

索引：`ux_users_email (email) WHERE deleted_at IS NULL`；`ix_users_role (role, created_at)`（admin 列表）。

**refresh_tokens**：`jti PK`、`user_id FK`、`family_id`、`client_kind CHECK IN ('web','native','web_bearer')`（`web_bearer` 已不再寫入）、`device_label`（≤ 60，native 帶裝置名）、`issued_at`、`expires_at`、`rotated_at NULL`、`replaced_by NULL`、`revoked_at NULL`。
索引：`ix_rt_family (family_id)`、`ix_rt_user (user_id, revoked_at)`、`ix_rt_expiry (expires_at)`（cron 清理）。

**one_time_tokens**：`id PK`、`user_id FK`、`purpose CHECK IN ('activate','verify_email','reset_password')`、`token_hash UNIQUE`、`expires_at`、`consumed_at NULL`、`created_at`。
索引：`ix_ott_user_purpose (user_id, purpose, consumed_at)`。消耗：`UPDATE ... SET consumed_at=? WHERE token_hash=? AND consumed_at IS NULL AND expires_at>?`。

#### 課程與名單

**courses**

| 欄位 | 型別 | 約束／說明 |
|---|---|---|
| id | TEXT | PK |
| owner_id | TEXT | FK users |
| title | TEXT | NOT NULL ≤ 100（T-CRS-01） |
| semester | TEXT | ≤ 20，例 `114-1` |
| description | TEXT | ≤ 2000 |
| join_code | TEXT | 6 碼大寫英數，排除 0/O/1/I（D-10）；NULL＝停用 |
| join_code_enabled | INTEGER | 預設 1 |
| visible_to_students | INTEGER | 預設 1（T-CRS-06） |
| student_history_enabled | INTEGER | 預設 1（T-CRS-08，D-19） |
| settings_json | TEXT | 其他非索引設定（例如投影預設不顯示姓名 D-21） |
| periods_json | TEXT | NULL＝沿用學校預設→內建；課程自己的節次表（JSON `[{label, start_time, end_time}]`，migration 0001，22.10） |
| archived_at | INTEGER | NULL＝使用中；非 NULL＝封存時間（migration 0001，22.11）。封存課程不出現在預設的「我的課程」、首頁與課表，且為唯讀 |
| stats_rev | INTEGER | 預設 0；統計快取版本（D-16，12.2）。影響成績統計的寫入（活動 `closed`、已結束考卷的公布與收回、批改、點名結算與覆寫、名單異動、活動刪除／重設）以 `UPDATE courses SET stats_rev = stats_rev + 1` 遞增，與該寫入放在同一個 `db.batch` |
| rev | INTEGER | 樂觀並發（與 `stats_rev` 無關，`stats_rev` 遞增不檢查 `rev`） |
| created_at, updated_at, deleted_at | INTEGER | 刪除＝軟刪除（T-CRS-05） |

索引：`ux_courses_join_code (join_code) WHERE join_code IS NOT NULL AND deleted_at IS NULL`；`ix_courses_owner (owner_id, created_at DESC)`。

**course_members**

| 欄位 | 型別 | 約束／說明 |
|---|---|---|
| course_id, user_id | TEXT | 複合 PK |
| course_role | TEXT | `CHECK IN ('owner','ta','student')` |
| seat_no | INTEGER | 學生編號（T-ROS-07）；staff 為 NULL |
| student_no | TEXT | 學號（D-12），≤ 20 |
| student_no_state | TEXT | `claimed`（學生加課時自填）/ `confirmed`（名單或教師確認）/ `conflict`（自填與名單相同，待教師決定）；無學號為 NULL（22.69） |
| student_no_from_roster | INTEGER | 學號的來源（migration 0039）：1＝名單檔案、學校同步或教職員給的，0＝學生自填；NULL＝沒有學號，或來源不明（舊資料）。只供伺服器判斷，不出現在 API 回應（22.69） |
| student_no_taken | TEXT | 加課時想用、但當時已有人持有的學號（migration 0040），≤ 20，照輸入的寫法；只在 `student_no` 為 NULL 時有意義，只給教職員看（22.69） |
| joined_via | TEXT | `import` / `manual` / `join_code` / `owner` / `invite` |
| status | TEXT | `active` / `removed`（T-ROS-04 退選保留歷史） |
| created_at, removed_at | INTEGER | |

索引：`ix_cm_user (user_id, status)`（我的課程）；`ix_cm_course_seat (course_id, status, seat_no)`（名單依編號）；`ux_cm_course_seat (course_id, seat_no) WHERE status='active' AND seat_no IS NOT NULL`；`ux_cm_course_student_no (course_id, UPPER(student_no)) WHERE status='active' AND student_no IS NOT NULL AND student_no_state IS DISTINCT FROM 'conflict'`（不分大小寫，migration 0038；衝突中的兩列可暫時同號，22.69）；`ix_cm_removed_no (removed_at) WHERE status='removed' AND student_no IS NOT NULL` 與 `ix_cm_removed_no_taken (removed_at) WHERE status='removed' AND student_no_taken IS NOT NULL`（migration 0040；兩者都供學號保留期限的清理使用）。
約束：主授教師是 `courses.owner_id`；共同教師的 `course_role` 也是 `owner`，沒有唯一索引（22.14）。

**course_meetings**（課表，v0.3 之後新增，見 22.10）：`id PK`、`course_id`（FK courses，`ON DELETE CASCADE`）、`weekday INTEGER CHECK (weekday BETWEEN 0 AND 6)`（0＝週日）、`period_from`、`period_to`（`INTEGER CHECK BETWEEN 0 AND 19`，`CHECK (period_to >= period_from)`；課程「有效節次表」的 0 起算索引，含頭含尾）、`location ≤ 50 NULL`、`sort`、`created_at`。索引：`ix_cmt_course (course_id, weekday, period_from)`。每課程最多 `COURSE_MEETINGS_MAX`（14）筆；同一天節次範圍不可重疊（相鄰可以），由 zod 檢查；索引不可超出課程有效節次表，由 service 檢查。**不存時間**：`start_time`／`end_time` 一律由節次表推導（migration 0001 移除舊欄位，舊資料換算見 22.10）。

**platform_settings**（migration 0001）：`key TEXT PK`、`value_json TEXT NOT NULL`、`updated_at`、`updated_by`（users.id，NULL 可）。目前只有 `school.periods`＝平台預設節次表（平台管理員設定，22.10）；各校自己的表在 `schools.periods_json`（migration 0001，docs/04-admin.md §4.3）。

**roster_imports**（T-ROS-02/05 預覽暫存）：`id PK`、`course_id`、`created_by`、`rows_json`（解析後列，≤ 政策值上限）、`summary_json`（新建／既有／錯誤筆數）、`status CHECK IN ('preview','committed','expired')`、`expires_at`、`created_at`。

**course_rosters**（22.89，migration 0020）：`course_id PK`（FK courses）、`rows JSONB`（`[{student_no, name, group}]`，≤ `ROSTER_MAX`）、`saved_at TIMESTAMPTZ`。

**groups**（v1.1 T-ROS-08～10）：`id PK`、`course_id`、`name ≤ 30`、`sort INTEGER`、`created_at`、`deleted_at`。索引：`ux_groups_name (course_id, name) WHERE deleted_at IS NULL`。

**group_members**：`group_id`、`user_id`、`course_id`（冗餘，供唯一性）；PK `(group_id, user_id)`；`ux_gm_course_user (course_id, user_id)`（一人在課程預設分組中只屬一組）。

#### 題目與作答

**folders**（T-CRS-04）：`id PK`、`course_id`、`name ≤ 50`、`sort`、`auto_date TEXT NULL`（未建章節時以日期自動建立，`YYYY-MM-DD`）、`created_at`、`deleted_at`。索引：`ix_folders_course (course_id, sort)`、`ux_folders_auto_date (course_id, auto_date) WHERE auto_date IS NOT NULL AND deleted_at IS NULL`。

**class_sessions**：`id PK`、`course_id`、`date TEXT`（台北時區日期）、`started_at`、`ended_at NULL`。索引：`ux_cs_course_open (course_id) WHERE ended_at IS NULL`（一門課同時只有一個進行中課堂）、`ix_cs_course_date (course_id, date)`。課堂數＝出席率分母（GRD）。

**activities**

| 欄位 | 型別 | 約束／說明 |
|---|---|---|
| id | TEXT | PK |
| course_id | TEXT | FK |
| folder_id | TEXT | NULL＝依日期自動資料夾 |
| kind | TEXT | `question`（單題，T-QST-02～04、08）/ `quick`（T-QST-07）/ `set`（題組問答，T-QST-11、D-20）/ `exam`（T-EXAM-01）/ `peer`（T-PEER-01） |
| title | TEXT | ≤ 200 |
| status | TEXT | `draft` / `ready` / `scheduled` / `open` / `closing` / `flushing` / `flush_failed` / `closed`（見 11.1）。`open` 以後的值**只由 CourseLive DO 寫入**（10.3） |
| answer_mode | TEXT | `individual` / `group`（T-QST-09） |
| anonymous | INTEGER | `kind='exam'` 時 `CHECK (anonymous = 0)`（計分考卷不可匿名） |
| allow_revise | INTEGER | T-LIVE-08 |
| revealed | INTEGER | 已公布正解（T-LIVE-07） |
| show_names | INTEGER | 投影顯示姓名（D-21，預設 0） |
| duration_sec | INTEGER | NULL＝不限時（T-LIVE-03） |
| scheduled_open_at, scheduled_close_at | INTEGER | v2 T-LIVE-14 |
| opened_at, ends_at, closed_at | INTEGER | 伺服器時間（C-SYS-03）。`closed_at`＝停止收件的有效時間（`min(ends_at, 結束觸發時間)`） |
| hard_close_at | INTEGER | 閒置期限：開放時寫入 `opened_at + LIVE_IDLE_CLOSE`；之後每次作答或教師操作，DO 把它延到 `now + LIVE_IDLE_CLOSE`，D1 的值由 sweeper 補寫（可能落後）；不限時活動也一定有值（10.3.2） |
| close_reason | TEXT NULL | `manual` / `timer` / `hard_cap` / `session_end` / `course_deleted` |
| status_changed_at | INTEGER | 每次狀態轉移更新；sweeper 判斷卡住用 |
| flushed_at | INTEGER NULL | 轉存驗證完成時間（`closed` 時必有值） |
| response_count, submission_count | INTEGER NULL | 轉存驗證通過時 DO 端的筆數（`closed` 的最終旗標，10.3.5） |
| class_session_id | TEXT | 播放時歸入的課堂 |
| run_no | INTEGER | 清除紀錄重新作答時 +1（T-LIVE-13） |
| settings_json | TEXT | 隨機題序／選項（T-EXAM-02）、多選計分（T-EXAM-04，D-06）、強制上傳圖片等 |
| rev | INTEGER | |
| created_by, created_at, updated_at, deleted_at | | |

索引：`ix_act_course_folder (course_id, folder_id, created_at DESC) WHERE deleted_at IS NULL`；`ix_act_live (course_id, status) WHERE status IN ('open','closing','flushing','flush_failed')`（課程內進行中／結算中）；`ix_act_unsettled (status_changed_at) WHERE status IN ('closing','flushing','flush_failed')`（sweeper）；`ix_act_hard_cap (hard_close_at) WHERE status='open'`（sweeper）；`ix_act_scheduled (scheduled_open_at) WHERE status IN ('scheduled','ready') AND scheduled_open_at IS NOT NULL`（cron、找下一個排程開放時間；migration 0027 起含 `ready`）。
約束：`CHECK (status <> 'closed' OR flushed_at IS NOT NULL)`。

**公開作答**（0002）：`activities.public_enabled`（預設 0）、`activities.public_code`（6 碼，字母表去掉易混淆的 0/O/1/I/L；`ux_act_public_code` 唯一）。**guests**：`id PK`（同時是一筆 `users`，email 為 `guest-<id>@guest.invalid`、無密碼、不能登入）、`activity_id`、`token_hash`（`sha256(guest_token)`，唯一）、`created_at`。訪客只屬於一個活動，不是課程成員，7 天內沒有被認領就連同作答刪除（22.115）：答案計入該活動的即時結果、作答名單、投影與匯出，不計入課程統計、出席與成績（認領後也一樣，22.115）；管理後台的使用者列表與統計排除訪客。跨站部署時 `/api/v1/public/*` 不帶 cookie，`sameOriginGuard` 對 App 網域放行；CORS 允許 `X-Guest-Token`。

**activity_items**：`id PK`、`activity_id`、`sort`、`type CHECK IN ('single','multi','text','image')`、`prompt ≤ 5000`、`media_file_id NULL`（v1.1 T-QST-10）、`points REAL NULL`（可小數，exam 用）、`correct_text NULL`（T-EXAM-07：考卷文字問答題的可接受答案，一行一個，見 22.31）、`require_image INTEGER`（T-QST-08）、`max_chars`（預設 D-02 政策值）、`explanation_file_id NULL`（S-EXAM-02 詳解）、`section NULL`（1～100 字，所屬部分的標題，migration 0026，22.96）。索引：`ix_items_activity (activity_id, sort)`；`ix_items_media_file (media_file_id)`、`ix_items_explanation_file (explanation_file_id)`，都只含非 NULL（migration 0027：每次取檔案連結都要找用到該檔的題目）。

**item_options**：`id PK`、`item_id`、`sort`、`label ≤ 500`、`media_file_id NULL`、`is_correct INTEGER`。索引：`ix_opts_item (item_id, sort)`；`ix_opts_media_file (media_file_id) WHERE media_file_id IS NOT NULL`（migration 0027）。快問快答直接產生 A～D 四個選項列（T-QST-07）。

**activity_group_snapshots**（D-14）：`activity_id`、`run_no`、`group_id`、`group_name`、`user_id`；PK `(activity_id, run_no, user_id)`。播放時由 `group_members` 複製，之後分組異動不影響。

**submissions**

| 欄位 | 約束／說明 |
|---|---|
| id PK | |
| activity_id, run_no | |
| respondent_key TEXT | `u:<user_id>`（個人）或 `g:<group_id>`（分組），唯一性鍵 |
| user_id | 最後送出的人（分組題可能是任一組員） |
| group_id NULL | |
| status | `in_progress` / `submitted` / `graded` |
| started_at, submitted_at | |
| auto_score REAL, manual_score REAL, total_score REAL | exam 用 |
| order_seed INTEGER | 隨機題序的種子（T-EXAM-02），保證同一人重整後順序不變 |
| rev INTEGER | 每次覆蓋 +1 |

索引：`ux_sub (activity_id, run_no, respondent_key)`；`ix_sub_user (user_id, submitted_at)`（學生歷史 S-GRD-01）。

**responses**

| 欄位 | 約束／說明 |
|---|---|
| id PK | |
| submission_id FK | |
| activity_id, item_id, run_no | 冗餘，供統計查詢 |
| respondent_key TEXT | 同 submissions |
| user_id | 匿名題仍存（D-05），但 API 不回 |
| group_id NULL | |
| answer_json TEXT | `{"options":[id...]}` / `{"text":"..."}` / `{"file_id":"...","note":"..."}` |
| is_correct INTEGER NULL | NULL＝無正解（不計入答對率分母） |
| score REAL NULL | |
| graded_by, graded_at | 人工批改（T-EXAM-05） |
| submitted_at | 伺服器時間 |
| rev INTEGER | DO 每次接受覆蓋 +1；轉存時只寫入較大 rev（10.3.4） |

索引：`ux_resp (item_id, run_no, respondent_key)`；`ix_resp_activity (activity_id, run_no, item_id)`；`ix_resp_user (user_id, submitted_at)`。

#### 點名

**attendance_sessions**

| 欄位 | 約束／說明 |
|---|---|
| id PK、course_id、class_session_id | |
| title | 預設為建立時間（T-ATT-01） |
| mode | `manual` / `quick` / `gps`（T-ATT-02～04） |
| status | `scheduled` / `open` / `closing` / `flushing` / `flush_failed` / `closed` / `cancelled`（見 11.2）；`open` 以後的值只由 DO 寫入 |
| on_time_min, late_min | 預設 D-09（3／5） |
| record_late INTEGER | 0＝只分「到／未到」 |
| code_required INTEGER | 動態點名碼（A-04），預設 0 |
| center_lat, center_lng, center_accuracy_m | D-03：開放時記錄教師裝置座標 |
| radius_m | INTEGER；預設 `ATT_GPS_RADIUS_M`（100），教師可在建立或開放時逐張設定，範圍 `ATT_GPS_RADIUS_MIN_M`～`ATT_GPS_RADIUS_MAX_M`（50～500，建議值；以 zod 驗證，DB 只放寬鬆的 `CHECK (radius_m BETWEEN 10 AND 5000)` 防呆）。開放後不可修改（D-03） |
| scheduled_open_at | 排程（T-ATT-09） |
| opened_at, closes_at, closed_at | 伺服器時間；`closes_at = opened_at + (on_time+late) 分`（上限 `ATT_WINDOW_MAX_MIN`，同時是點名單的硬上限） |
| close_reason, status_changed_at, flushed_at, record_count | 同 activities（10.3）；`record_count`＝DO 端 rev ≥ 1 的紀錄筆數 |
| schedule_id NULL | |
| show_on_home INTEGER | 預設 1；0＝開放中不列入學生的 `GET /me/home`（學生要點開課程才看得到），staff 首頁不受影響；任何狀態皆可切換；由排程展開的點名單繼承排程的值（migration 0001，22.10） |
| created_by, created_at, deleted_at | |

索引：`ix_att_course (course_id, created_at DESC)`；`ix_att_due (scheduled_open_at) WHERE status='scheduled'`；`ux_att_open (course_id) WHERE status IN ('open','closing','flushing','flush_failed')`（同時只開一張，結算完成前不能開下一張，A-10）；`ix_att_unsettled (status_changed_at) WHERE status IN ('closing','flushing','flush_failed')`（sweeper）。

**attendance_records**

| 欄位 | 約束／說明 |
|---|---|
| attendance_id, user_id | 複合 PK |
| status | `on_time` / `late` / `absent` / `leave`；建立點名單時全班先插入 `absent` |
| leave_type NULL | 假別（公假、病假…，T-ATT-05） |
| checked_in_at NULL | 伺服器時間 |
| source | `self` / `staff` / `system` |
| lat, lng, accuracy_m, distance_m | GPS 模式才有（座標保留期見政策值） |
| gps_flag | `none` / `out_of_range`（疑似場外，D-03）/ `low_accuracy` / `confirmed`（教師人工確認） |
| device_id NULL | 用戶端產生的安裝 ID（僅記錄，不綁定） |
| updated_by, updated_at, rev | 建立時 `rev=0`（全班 absent）；DO 每次簽到或覆寫 +1，轉存時只寫入較大 rev |

索引：`ix_ar_user (user_id, attendance_id)`（S-ATT-03）。（`ix_ar_flag` 沒有任何查詢使用，已由 migration `0019` 移除。）

**attendance_schedules**（T-ATT-09）：`id PK`、`course_id`、`mode`、`start_date`、`end_date`、`weekdays INTEGER`（bitmask）、`time_of_day TEXT HH:MM`、`timezone`（預設 `Asia/Taipei`）、`on_time_min`、`late_min`、`record_late`、`code_required`（預設 0，migration 0001_init.sql；展開的點名單繼承，開放時要有人投影點名碼）、`radius_m`、`show_on_home`（預設 1，展開的點名單繼承）、`auto_open`（預設 0，見 22.17）、`created_by`、`created_at`、`deleted_at`。建立時一次展開成多筆 `scheduled` 的 attendance_sessions（上限見政策值）；刪除排程只取消 `status='scheduled'` 的列。

#### 檔案、公告、作業

**files**：`id PK`、`owner_id`、`course_id NULL`、`purpose CHECK IN ('item_media','option_media','answer_image','announcement','assignment_submission','assignment_brief','explanation','set_media')`（`set_media` 為個人題目集的圖片，`course_id` 一律為空，migration 0024，22.95）、`r2_key UNIQUE`（伺服器決定）、`content_type`、`size_bytes`、`original_name ≤ 200`、`status CHECK IN ('pending','committed','orphaned')`、`created_at`、`committed_at`。索引：`ix_files_pending (status, created_at) WHERE status='pending'`（清理）、`ix_files_set_media_committed (committed_at) WHERE purpose='set_media' AND status='committed'`（清理題目集圖片，0024）。

**attachments**：`owner_type CHECK IN ('announcement','assignment')`、`owner_id`、`file_id`、`sort`；PK `(owner_type, owner_id, file_id)`。

**announcements**（v1.1 T-FBK-01）：`id PK`、`course_id`、`title ≤ 100`、`body ≤ 10000`、`author_id`、`published_at`、`updated_at`、`deleted_at`。索引：`ix_ann_course (course_id, published_at DESC) WHERE deleted_at IS NULL`。

**assignments**（v1.1 T-HW-01）：`id PK`、`course_id`、`title`、`body`、`due_at NULL`（NULL＝無期限）、`status CHECK IN ('draft','published','closed')`、`created_by`、`created_at`、`updated_at`、`deleted_at`；`max_score REAL NULL`（滿分，NULL＝不評分）、`scores_released`（0／1，22.26）。索引：`ix_hw_course (course_id, due_at)`。

**assignment_submissions**（S-HW-01）：`assignment_id`、`user_id`（PK 複合）、`file_id`、`submitted_at`、`version INTEGER`（重傳 +1，只保留最後一筆；舊檔標 `orphaned` 由 cron 刪除）；一個檔案只能屬於一份作業，別份作業的繳交或回饋先行回應用過的檔案回 400 `hw.errFileInvalid`；`score REAL NULL`、`feedback`（最多 2000 字）、`graded_by`、`graded_at`（22.26，重傳時保留）。索引（migration 0028，刪除檔案與帳號時的外鍵檢查）：`ix_as_user (user_id)`、`ix_as_file (file_id)`、`ix_as_graded_by (graded_by) WHERE graded_by IS NOT NULL`。

#### 同儕互評（v1.1）

**peer_criteria**：`id PK`、`activity_id`、`sort`、`name ≤ 50`、`max_score INTEGER CHECK (max_score BETWEEN 1 AND 30)`（D-01，預設 10）、`descriptions_json`、`rating_enabled`、`comment_enabled`。
**peer_targets**：`activity_id`、`group_id`、`opened_at`、`closed_at NULL`；PK `(activity_id, group_id, opened_at)`；`ux_pt_open (activity_id, group_id) WHERE closed_at IS NULL`（T-PEER-03）。
**peer_reviews**：`id PK`、`activity_id`、`reviewer_id`、`target_group_id NULL`、`target_user_id NULL`、`criterion_id`、`score INTEGER NULL`、`comment ≤ 1000 NULL`、`submitted_at`、`rev`；`ux_pr (activity_id, reviewer_id, COALESCE(target_group_id, target_user_id), criterion_id)`；`CHECK ((target_group_id IS NULL) <> (target_user_id IS NULL))`。

#### 匯出、通知、稽核

**export_jobs**：`id PK`、`course_id`、`requested_by`、`kind`（`grade_summary`/`attendance`/`activity_result`/`exam_scores`/`weighted_grades`/`peer_result`/`roster_groups`/`homework_zip`；`weighted_grades` 由 migration 0001 重建表加入）、`format CHECK IN ('csv','xlsx','zip')`、`params_json`、`status CHECK IN ('queued','running','done','failed','expired')`、`r2_key NULL`、`row_count`、`error_code NULL`、`created_at`、`finished_at`、`expires_at`。索引：`ix_exp_course (course_id, created_at DESC)`。

**grade_schemes**（0013，T-GRD-08）：`course_id PK`、`config_json`（權重與出席計分規則，API 驗證）、`visible_to_students CHECK IN (0,1) DEFAULT 0`、`rev`、`updated_by`、`updated_at`。課程沒有這列時使用預設方案。

**device_tokens**（v1.1 C-FBK-01）：`token PK`、`user_id`、`platform CHECK IN ('ios','android')`、`app_version`、`updated_at`。索引：`ix_dt_user (user_id)`。FCM 回 `UNREGISTERED` 時刪除。

**teacher_applications**（migration 0001_init.sql，T-AUTH-01／S-AUTH-04／C-AUTH-10，A-07，22.33）：`id PK`、`user_id → users ON DELETE CASCADE`、`school_id NULL → schools`（審核單位；NULL＝平台 admin 審核，含學校被刪除後）、`status CHECK IN ('pending','approved','rejected','withdrawn') DEFAULT 'pending'`、`reject_reason NULL`（`1–500`；`CHECK (status='rejected') = (reject_reason IS NOT NULL)`）、`reviewed_by NULL → users`（核准／退回的 admin；自動關閉時為觸發者或 NULL）、`reviewed_at NULL`（結案時間）、`closed_via NULL CHECK IN ('self','admin','sso','roster','merge','ban','delete')`（`CHECK (status='pending') = (closed_via IS NULL)`）、`created_at`、`updated_at`。索引：`ux_teacher_apps_pending (user_id) WHERE status='pending'` UNIQUE（每人同時最多一筆待審）、`ix_teacher_apps_user (user_id, created_at)`、`ix_teacher_apps_status (status, school_id, created_at)`。不改 `users` 任何欄位，既有教師不受影響。原有的 `unit_title`（單位／職稱）與 `note`（備註）兩欄已由 migration 0001_init.sql 移除（連同既有內容），申請不再收集申請人自填的個人資料（22.33）。帳號刪除時關閉待審；帳號合併時移到併入後的帳號。已結案的申請在結案滿 `TEACHER_APPLICATION_RETENTION`（183 天）後由每日清理刪除（22.33「資料保存」）。

**self_teachers**（migration 0037_self_teachers.sql，22.108）：自行啟用教師身分、尚未證實的帳號，一人最多一列。`user_id PK → users ON DELETE CASCADE`、`since BIGINT`（成為教師的時間，毫秒）、`notified_at BIGINT NULL`（通知即將改回學生的時間）。有課程、由學校或管理員確認、不再是教師、刪除帳號時刪列；帳號合併見 22.108。

**calendar_feeds**（migration 0006，C-FBK-03，22.29）：`user_id PK`（每人最多一個訂閱；有這列＝訂閱開啟）、`token_hash`（43 字 base64url、32 bytes 隨機 token 的 SHA-256，`CHECK length = 64`；token 本身不存，migration 0008）、`include_assignments CHECK IN (0,1) DEFAULT 0`、`created_at`、`updated_at`、`last_fetched_at NULL`（行事曆最近讀取，最多每 10 分鐘寫一次）。索引：`ux_calendar_feeds_token_hash (token_hash)` UNIQUE。停用＝刪列；刪除帳號、帳號合併（被併入的帳號）與清除未啟用的邀請帳號時一併刪除。

**question_import_keys**（migration 0001_init.sql，T-QST-14，22.27）：匯入題目的 Idempotency-Key。`actor_id`、`idem_key`（PK 為兩者）、`course_id`、`body_hash`（課程、狀態與檔案位元組的 SHA-256）、`result_json`（當次回應 `{created, folders_created, status}`）、`created_at`。索引：`ix_question_import_keys_created (created_at)`。與題目在同一個 D1 batch 寫入（有這列＝已匯入）；保留 `IDEMPOTENCY_TTL`（24 小時）後由每日清理刪除。沒有外鍵：只以鍵讀取、存活時間短，刪除帳號或課程不需處理。

**question_sets**（migration 0014_question_sets.sql，22.72）：個人題目集，一列一份。`id`、`owner_id`（FK users，CASCADE）、`title`、`items_json JSONB`（整份題目，含正解）、`item_count`、`bytes`（題目 JSON 的 UTF-8 大小）、`rev`、`progress_json JSONB NULL`（題目 id → `{last_correct, wrong_count, at}`）、`created_at`／`updated_at TIMESTAMPTZ`。索引 `ix_question_sets_owner (owner_id, updated_at DESC)`。migration 0024 加 `last_viewed_at NOT NULL DEFAULT now()`（最後使用時間）與 `clear_notified_at NULL`（已通知即將清除的時間），用途見 22.97。migration 0033 加 `history_json JSONB NULL`（練習歷史，見 22.99）。刪除帳號時刪除；合併帳號時改歸保留的帳號；列入下載我的資料。

**course_copies**（migration 0001_init.sql，22.34）：整門課複製的進度與結果。`actor_id`、`idem_key`（PK 為兩者）、`source_course_id`、`body_hash`、`new_course_id`、`files_json`（來源檔 id → 副本 id）、`result_json`（NULL＝仍在複製檔案）、`created_at`。索引 `ix_course_copies_created (created_at)`。保留 `IDEMPOTENCY_TTL` 後由每日清理刪除。沒有外鍵。

**audit_events**：`id PK`、`actor_id`、`course_id NULL`、`action`、`target_type`、`target_id`、`details_json`（不放密碼、token、座標）、`ip`、`ua ≤ 200`、`created_at`。`school_id NULL`（migration 0041：管理者對某校、其課程與人員的操作；校方稽核頁只看這些）。索引：`ix_audit_course (course_id, created_at DESC)`、`ix_audit_actor (actor_id, created_at DESC)`、`ix_audit_school (school_id, created_at DESC, id DESC)`（只收有 `school_id` 的列）。

**queue_dedupe**：`key PK`、`created_at`；cron 清除超過 7 天的列。

#### v2 預留（只定義名稱，不在 v1.1 建表）

`feedback_posts`、`feedback_replies`（T-FBK-02/03）、`discussion_topics`、`discussion_posts`（T-FBK-04）、`buzz_rounds`（T-INT-04，D-04）。（原預留的 `monitor_events` 已實作為 `exam_monitor_events`，見下方與 22.28。）

**exam_monitor_events**（migration 0005，T-EXAM-09、S-EXAM-03，22.28）：`id PK`、`activity_id`、`run_no`、`user_id`、`kind CHECK IN ('device','leave','multi_device')`、`client_id`（用戶端事件 id，`1～80` 字）、`device_id NULL`、`client NULL`（`web`/`ios`/`android`/`other`）、`left_at`／`returned_at`（學生裝置時鐘，僅供參考）、`duration_ms`、`device_count`、`suspicious CHECK IN (0,1)`、`received_at`（伺服器時間，排序依據）。索引：`ux_eme_client (activity_id, run_no, user_id, client_id)` UNIQUE（去重）、`ix_eme_activity (activity_id, run_no, received_at)`。考卷結束後保留，直到考卷或課程被刪除（12.5「資料保存」）；帳號合併時改掛到保留的帳號。migration 0001_init.sql（T-EXAM-11／12，22.30）加 `os NULL CHECK IN ('windows','macos','linux','chromeos','ios','android','other')`、`browser NULL CHECK IN ('chrome','edge','firefox','safari','opera','samsung','other')`（裝置類型，只存種類、不存 User-Agent），把既有 `multi_device` 列設為 `suspicious = 1`，並把已有監控紀錄的考卷 `settings_json.monitor` 設為 true。migration 0023 加 `after_submit NULL CHECK = 1`（交卷後的離開，22.28）。`leave` 列的 `client_id` 為 `leave:<裝置與離開時間的雜湊>`，因此同一裝置同一時間的離開只有一列；`duration_ms` 為空＝已離開、還沒收到回來的紀錄。migration 0023 另加 `ended_by NULL CHECK IN ('open','device')`：不是由該次離開自己的回報結束的（同一裝置重新開啟考卷，或另一台裝置），之後的回報可據此更正長度。


**exam_monitor_signals**（migration 0001_init.sql，22.68）：離開以外的監控訊號。`id INTEGER PK`（rowid，不另建索引）、`activity_id`、`run_no`、`user_id`、`kind CHECK IN ('clipboard','fullscreen_exit','blur','multi_window','screenshot','recording')`、`action NULL CHECK IN ('paste','copy','cut')`（只有 `clipboard` 有）、`client_id`（用戶端事件 id）、`device_id NULL`、`client NULL`、`at`（第一次發生的裝置時間，僅供參考）、`count CHECK 1～1000`（App 合併的次數）、`suspicious CHECK IN (0,1)`、`received_at`。唯一索引 `ux_ems_client (activity_id, run_no, user_id, client_id)`（去重，也是依輪次讀取的前綴）。每則寫入兩列（表＋索引）。保存、刪除、匯出與帳號合併同 `exam_monitor_events`。0154 另給 `exam_monitor_events` 加 `picker NULL CHECK = 1`（在 UniCou 自己的選取視窗開始、且超過 2 分鐘的離開），並刪除 `seb_settings.browser_json`（SEB 頁舊的瀏覽器行為記錄設定，22.68）。migration 0023 給本表加 `duration_ms NULL`（失焦、不在全螢幕、使用選取視窗的總長）、`internal NULL CHECK = 1`（貼上的是本卷內複製的內容）、`after_submit NULL CHECK = 1`，`kind` 加 `no_fullscreen` 與 `picker`，`action` 加 `unsupported`。

**exam_monitor_beats**（migration 0023，22.28「監控資料是否完整」）：每位學生每輪一列。PK `(activity_id, run_no, user_id)`、`first_seen_at`／`last_seen_at NULL`（第一次與最近一次收到回報）、`gap_ms`（已確定的缺漏總長）、`beats CHECK IN (0,1)`（這個 App 是否送過心跳）、`handed_in_at NULL`（第一次交卷），全為伺服器時間。索引：`ix_emb_user (user_id)`（migration 0029，刪除帳號時的外鍵檢查）。兩個外鍵為 `ON DELETE CASCADE`：前一版的課程清除不認得這張表，退版後仍要能刪除考卷與課程；本版仍自行刪除。保存、刪除、匯出與帳號合併同 `exam_monitor_events`。

**exam_windows**（migration 0001_init.sql，T-EXAM-14，22.32.3）：`id PK`、`activity_id`、`run_no`、`user_id`、`extra_sec NULL CHECK 1～10800`、`multiplier_pct NULL CHECK 110～300 且為 5 的倍數`（兩者至多擇一）、`makeup_starts_at`／`makeup_ends_at`（同時為空或同時有值，迄 > 起）、`reason CHECK IN ('accommodation','leave','other')`、`note NULL`（只給教職員）、`created_by`、`created_at`、`updated_at`、`rev`；`CHECK` 延長或補考至少一項。索引：`ux_exam_windows_user (activity_id, run_no, user_id)` UNIQUE、`ix_exam_windows_ends (makeup_ends_at)`、`ix_exam_windows_user (user_id)`。重設（新一輪）不沿用；帳號合併時改掛到保留的帳號。

**exam_item_assignments**（migration 0001_init.sql，T-EXAM-13，22.32.2）：`activity_id`、`run_no`、`user_id`、`item_id`、`draw_group`；PK `(activity_id, run_no, user_id, item_id)`，索引 `ix_eia_item (activity_id, run_no, item_id)`。只存抽題組的題目，由結算的 verify 批次從 `submissions.assigned_json` 展開寫入，可隨時重建。

**migration 0001_init.sql 的其他欄位**（22.32）：`activities.general_ended_at`（班級時段結束時間）、`activities.first_revealed_at`（本輪第一次公布）、`activities.makeup_base_json`（限定重新開放期間 DO 持有的學生 `{user_ids}`，其餘時間為 NULL）；`activity_items.draw_group`（抽題組代號，NULL＝固定題；組設定在 `settings_json.draw_groups`）；`submissions.assigned_json`（抽到的題目 id，第一次寫入後不覆蓋）。

### 8.4 CourseLive DO 內部儲存（SQLite storage API）

開放期間的作答與簽到**只存在這裡**；每次接受都在 `ctx.storage.transactionSync` 內完成後才回應，因此回應前已耐久（DO 被驅逐或重啟不遺失）。

| 表 | 用途 |
|---|---|
| `meta` | course_id、目前 class_session_id、roster 版本、事件 seq |
| `live_units` | 每個 live 單位（`kind`＝`activity`／`attendance`、`unit_id`、`run_no`）：`phase`（`open`／`closing`／`flushing`／`flush_failed`／`closed`）、`ends_at`、`hard_close_at`、`effective_end_at`、`close_reason`、`sealed_at`、`sealed_count`、`sealed_rev_sum`、`flush_step`（`submissions`／`responses`／`records`／`verify`）、`flush_cursor`（已確認寫入 D1 的最大 `lseq`）、`flush_attempts`、`next_retry_at`、`purge_after`、正解與設定快取 |
| `live_submissions` | 交卷列（題組／考卷，單題活動也有一列）：`lseq`（DO 內單調遞增）、submission id（DO 產生的 UUIDv7，轉存沿用）、respondent_key、rev、status、時間 |
| `live_answers` | 每筆接受的作答：`lseq`、response id、submission id、respondent_key、item_id、answer_json、is_correct、rev |
| `live_checkins` | 簽到與開放期間覆寫：`lseq`、user_id、status、checked_in_at、GPS、gps_flag、rev |
| `status_outbox` | 待寫回 D1 的狀態轉移（unit、目標狀態、允許的前一狀態、附帶欄位）；寫成功才刪除，alarm 重試（10.3.6） |
| `idem` | `(user_id, key)` → request_hash、response_json、expires_at：交卷、題組、互評，以及修改答案。簽到與一題的第一次作答不寫這張表，存在該列自己的 `request_json`（22.105） |
| `live_monitor_away` | 考卷作答監控（22.30）：`(activity_id, user_id)` → run_no、at；目前離開作答畫面的學生。`away` 寫入、回到作答畫面／交卷刪除，單位清除時一併刪；只在考卷 `open` 且未交卷時寫入與讀出 |
| `live_exam_windows` | 考卷個別時段（22.32）：`(activity_id, user_id)` → run_no、`extra_sec`、`multiplier_pct`、`makeup_starts_at`、`makeup_ends_at`；開放時從 D1 載入，時段異動時由 Worker 以 RPC 同步。`live_submissions` 另有 `assigned_json`（抽到的題目） |
| `roster` | user_id、seat_no、display_name、group_id（開課時從 D1 載入，名單異動時由 Worker 通知更新） |
| `events` | 最近 N 則推送事件（ring buffer，重連補送用） |

- `lseq` 只在 `open`／`closing` 期間寫入時遞增；`flushing` 開始後資料集已封存不再變動，`flush_cursor` 因此可以安全地「續傳」。
- DO 重啟後從 `live_units` 的 `phase` 與 `flush_cursor` 繼續，不依賴記憶體；點名單位過了 `purge_after` 即逐列刪除（含簽到座標）。其他單位等到全部單位都到期時一起以 DROP TABLE 清除（幾乎不算寫入列數），最多再等 `LIVE_PURGE_WAIT_MAX`（6 小時），逾時改逐列刪除。

---

## 9. API 規格

### 9.1 慣例

- **所有端點一律在 `/api/v1`**（local、W 階段、D 階段皆同；WebSocket 也是 `/api/v1/...`）。下表路徑省略 `/api/v1` 前綴。API Worker 不服務 `/api/*` 以外的路徑。
- 欄位 snake_case；路徑參數一律 UUID（zod 驗證，不符回 404 `common.errNotFound`）。
- 單筆回傳物件本身；清單回 `{ "results": [...], "next_cursor": "<opaque>|null" }`（cursor 分頁，新增）。少量固定清單（選項、資料夾）不分頁，回 `{ "results": [...] }`。
- cursor 為 base64url(JSON `{k: 排序鍵, id}`)，zod 驗證格式；`limit` 預設 20、上限 100。
- 錯誤：`{ "error": { "code": "<domain>.err<Name>", ...extra } }`；驗證錯誤 `common.errValidation` + `fields: {name: i18nKey}`；429 另附 `wait` 與 `Retry-After`。
- `Idempotency-Key`：UUID。標「必填」的端點缺少時回 400 `common.errIdempotencyRequired`。重送同 key 回第一次的回應（含狀態碼），並加 `Idempotent-Replayed: true`。

**角色記號**：`pub` 未登入可用；`auth` 任何登入者；`T` 全域 teacher；`O` 課程 owner；`S` 課程 staff（owner＋ta）；`M` 課程學生；`A` admin。
**限流記號**：除特別註明，所有 `/api` 先經全域第 1 層（讀 R／寫 W）。表中列的是第 2 層（`n/min`，key=user 或 IP）或第 3 層（`DO:n/期間`，`fail:` 表示只計失敗）。數值見政策值表。
**功能 ID**：引用 `01-feature-list.md`；「技術需求」表示非產品功能。

### 9.2 REST 端點

#### 系統

| 方法 | 路徑 | 角色 | 限流 | 冪等 | 功能 ID |
|---|---|---|---|---|---|
| GET | `/health` | pub | R | — | 技術需求 |
| GET | `/config` | pub | R（Edge 快取） | — | 技術需求（min_app_version、政策值子集） |
| GET | `/error-codes` | pub | R（Edge 快取） | — | 技術需求（前端翻譯對照檢查） |
| GET | `/periods` | pub | R（Edge 快取，鍵含 `school-periods` 版本；`public, max-age=60`） | — | 平台預設節次表，未設定時為內建表（22.10）；各校的表由使用者／課程 JSON 帶出 |
| POST／GET | `/_smoke/cookie`、`/_smoke/echo`、`/auth/_smoke/echo` | pub（只在 `SMOKE_ENABLED=1`，否則 404） | 10/min | — | 技術需求（6.8.3 same-site 驗證；設定與正式相同屬性的測試 cookie 並回報收到哪些 cookie 與 `Sec-Fetch-Site`） |

#### 帳號（AUTH）

| 方法 | 路徑 | 角色 | 限流 | 冪等 | 功能 ID |
|---|---|---|---|---|---|
| POST | `/auth/login` | pub；只有本機開發與測試（`AUTH_BACKEND` 不是 `uniauth` 且 `ENVIRONMENT` 不是 `production`），其他一律 404（§22.86） | binding:6000/min per IP（`LOGIN_IP_LIMIT`，校園 NAT 上限；`/auth/google`、`/auth/apple`、學校 SSO、SEB 登入共用）；binding:10/min per（email, IP），之後才查 DO fail:5/15分 per（email, IP） | — | C-AUTH-01 |
| POST | `/auth/refresh` | refresh token | 簽章正確（含已過期）的 token：30/min per refresh family（binding，查 D1 前判斷）；無法歸屬的 token（偽造、格式錯、舊 `SECRET_KEY`）：binding:6000/min per IP（`AUTH_IP_LIMIT`） | 60 秒寬限 | C-AUTH-01 |
| POST | `/auth/logout` | auth | 30/min | — | C-AUTH-01 |
| POST | `/auth/logout-all` | auth＋近期登入 | 10/min | — | C-AUTH-01 |
| POST | `/auth/reauth` | auth | 10/min per user；DO fail:5/15分 | — | 重新驗證身分（Google／Apple／校園 SSO 密碼／通行密鑰 `{provider: "passkey", challenge_id, response}`；共用帳號為 `account_center`＋一次性代碼，見 §22.39，App 見 §22.91），換發 auth_time 為現在的新工作階段 |
| POST | `/auth/reauth/passkey/options` | auth | 10/min per user（passkey） | — | 給通行密鑰簽的 challenge：`{challenge_id, options}`（§22.39）。`local` 模式只列本人的通行密鑰，沒有時 403 `auth.errSecondFactorEnrolRequired` |
| POST | `/auth/rebind` | pub | login-ip；DO fail:5/15分（per 帳號） | — | Google／Apple 登入衝突後更換綁定：`{rebind_token, proof, client}`，`proof` 同 `/auth/reauth`（帳號現有的登入方式），成功即換綁並登入 |
| GET | `/me` | auth | R | — | C-AUTH-03 |
| PATCH | `/me` | auth | 30/min | — | S-AUTH-02、C-AUTH-05 |
| GET | `/me/teacher-application` | auth | R | — | 自己的教師申請狀態 `{status, application}`（S-AUTH-04，22.33） |
| POST | `/me/teacher-application` | auth（僅 student；body `{school_id}`） | 30/min；DO:10/日 per user（`TEACHER_APPLY_LIMIT`） | 每人最多一筆待審（409） | 提出教師申請（S-AUTH-04，22.33） |
| DELETE | `/me/teacher-application` | auth | 30/min | — | 撤回待審申請（S-AUTH-04，22.33） |
| POST | `/me/teacher-invite/open` | auth（body `{token}`） | 30/min | 無效／結束／過期一律 404 | 教師邀請連結的學校（22.114） |
| GET | `/me/home` | auth | R；120/min | — | 首頁摘要（22.10） |
| PUT | `/me/periods` | auth（body `{periods}`） | 30/min | 天然冪等（PUT 覆蓋） | 個人節次表（22.10） |
| DELETE | `/me/periods` | auth | 30/min | 天然冪等 | 清除個人節次表，回落學校預設→內建（22.10） |
| GET | `/me/friends` | auth | R | — | 好友、收到／送出的邀請與 `incoming_count`（22.13） |
| GET | `/me/friends/pass` | auth | 30/min | — | 好友通行碼 QR（22.13） |
| POST | `/me/friends/requests` | auth（body `{username}` 或 `{pass}`） | 10/min | 天然冪等（重送不變） | 送出好友邀請（22.13） |
| POST | `/me/friends/{uid}/accept` | auth | 30/min | — | 接受邀請（22.13） |
| DELETE | `/me/friends/{uid}` | auth | 30/min | 天然冪等 | 刪除好友、拒絕或取消邀請（22.13） |
| GET | `/me/friends/{uid}/timetable` | auth（已接受的好友，且對方非 private） | R | — | 好友課表（22.13） |
| GET | `/users/@{username}` | pub（選擇性登入） | 60/min | — | 公開個人頁與可見的課表（22.13） |
| PUT | `/me/push-tokens/{token}` | auth | 10/min | 天然冪等（PUT） | C-FBK-01 |
| DELETE | `/me/push-tokens/{token}` | auth | 10/min | 天然冪等 | C-FBK-01 |
| GET | `/me/mcp-connections` | auth | 30/min | — | 本人的 AI 工具連線；docs/11 §2.4 |
| DELETE | `/me/mcp-connections/{id}` | auth | 30/min | 不是自己的或不存在回 404 | 中斷一個連線；docs/11 §2.4 |
| GET | `/notifications?course_id=&read=&cursor=` | auth | R | — | 通知中心（自己的列；`read`＝all／unread／read） |
| GET | `/notifications/preferences` | auth | R | — | 通知偏好 |
| PUT | `/notifications/preferences` | auth（body `{push_enabled}`） | 30/min | 天然冪等 | |
| POST | `/notifications/read-all`、`/notifications/{id}/read` | auth | 60/min | 天然冪等 | |
| PUT | `/activities/{aid}/live-activity/{device_token}` | auth（課程學生，自己的裝置 token；body `{run_no, apns_token?}`） | 30/min | 天然冪等（PUT） | 鎖定畫面「題目開放中」試做（22.8） |
| DELETE | `/activities/{aid}/live-activity/{device_token}` | auth（課程學生） | 30/min | 天然冪等 | 同上 |
| GET | `/me/calendar-feed` | auth | R | — | 行事曆訂閱狀態 `{enabled, url, include_assignments, created_at, last_fetched_at}`（`url` 只在開啟或重設的回應有值，其餘為 null）（C-FBK-03，22.29） |
| POST | `/me/calendar-feed` | auth（body `{include_assignments?}`） | 10/min | 每次都換新 token | 開啟訂閱或重設網址（舊網址立即失效）（22.29） |
| PATCH | `/me/calendar-feed` | auth（body `{include_assignments}`） | 10/min | 天然冪等 | 是否包含作業截止日；未開啟 404 `calendar.errFeedNotFound`（22.29） |
| DELETE | `/me/calendar-feed` | auth | 10/min | 天然冪等 | 停用訂閱（22.29） |
| GET | `/calendar/{token}.ics` | pub（token 即授權） | 每個 token 10/min；每 IP 只計查不到（404）120/min，用完只拒絕查不到的 | — | `text/calendar` 課表與作業截止日；未知、已重設或停用 404 `calendar.errFeedNotFound`（22.29） |

#### 課程（CRS）

| 方法 | 路徑 | 角色 | 限流 | 冪等 | 功能 ID |
|---|---|---|---|---|---|
| GET | `/courses?archived=` | auth | R | — | S-CRS-02（每列含 `periods`、`meetings`，22.10；`owner_name`，22.12；`archived_at`，預設只列使用中課程，`archived=true` 只列封存課程，22.11） |
| POST | `/courses` | T | 30/min | — | T-CRS-01 |
| GET | `/courses/{cid}` | S / M（不可見課程對 M 回 404） | R | — | T-CRS-02、S-CRS-02（含 `periods`、`meetings`，22.10；`owner_name`，22.12）。`?open=true`（App 開啟課程頁時）另回 `badges`（同 `/courses/{cid}/badges`）與 `live_ticket`（同 `POST /courses/{cid}/live/ticket`），進課程一個請求即可，`Cache-Control: private, no-store`。再加 `&exams_since=<ms>`：學生另回 `exams_today`（同 `GET /courses/{cid}/activities?kind=exam&opened_since=` 的 `results`，最多 20 筆）；教職員與考試專用工作階段不回 |
| PUT | `/courses/{cid}/meetings` | S（body: `meetings[]`，節次範圍，整批取代） | 60/min | 天然冪等（PUT 覆蓋） | 課表（22.10） |
| PUT | `/courses/{cid}/periods` | S（body `{periods, meetings?}`） | 60/min | 天然冪等（PUT 覆蓋） | 課程節次表（22.10） |
| DELETE | `/courses/{cid}/periods` | S | 60/min | 天然冪等 | 清除課程節次表，回落學校預設→內建（22.10） |
| PATCH | `/courses/{cid}` | S（需 `rev`） | 60/min | 樂觀鎖 | T-CRS-02、T-CRS-06、T-CRS-08 |
| DELETE | `/courses/{cid}` | O＋近期登入 | 10/min | — | T-CRS-05（封存中的課程也可刪除） |
| GET | `/courses/{cid}/deleted?cursor=` | S；封存回 409 `courses.errArchived` | 60/min | — | 30 天內刪除的項目；22.113 |
| POST | `/courses/{cid}/archive` | O | 60/min | 天然冪等（已封存回 200、內容不變） | 封存課程（22.11），回課程物件 |
| POST | `/courses/{cid}/unarchive` | O | 60/min | 天然冪等 | 取消封存（22.11），回課程物件 |
| POST | `/courses/{cid}/join-code` | S | 10/min | — | T-CRS-03（重設） |
| DELETE | `/courses/{cid}/join-code` | S | 10/min | — | T-CRS-03（停用） |
| POST | `/courses/join` | auth（全域 `ta` 除外） | 10/min；DO fail:10/時 | 已加入則回 200 | S-CRS-01 |
| POST | `/courses/join:preview` | auth（全域 `ta` 除外） | 與 `/courses/join` 共用：10/min；DO fail:10/時 | — | 加入前預覽，body 只有 `code`：回 `{title, owner_name}`（課程名稱與主授教師），不寫入；`/courses/join` 會拒絕的代碼以同樣的錯誤拒絕，對學生隱藏的課程兩者皆為 null；docs/11 §4.2 |
| GET | `/courses/{cid}/folders` | S / M | R | — | T-CRS-04 |
| POST | `/courses/{cid}/folders` | S | 60/min | — | T-CRS-04 |
| PATCH / DELETE | `/folders/{fid}` | S | 60/min | — | T-CRS-04 |
| POST | `/folders/{fid}/restore` | S（刪除後 30 天內（`DELETED_RESTORE_WINDOW`）可還原，逾期或沒被刪除為 404；裡面的活動不會自動移回；已有同一天的日期資料夾時，還原成一般資料夾） | 60/min | — | T-CRS-04 |
| GET | `/folders/{fid}/deleted` | S（同還原） | 60/min | — | 已刪除、還能還原的資料夾名稱 `{name}`；沒被刪除或逾期為 404；docs/11 §4.3.1 |
| POST | `/courses/{cid}/copy` | 主授教師 | 60/min | 必填 | 整門課複製到新學期（22.34） |
| POST | `/courses/{cid}/copy-activities` | S（兩邊課程皆為 S、同一學校；目標未封存） | 10/min | — | T-CRS-07、T-ROS-12（附圖複製見 22.31） |
| GET | `/courses/{cid}/question-sources` | S | R | — | T-EXAM-08（22.31） |
| POST | `/courses/{cid}/question-picks` | S（兩邊課程皆為 S、同一學校；目標未封存，來源可封存） | 10/min | — | T-EXAM-08（22.31） |

#### 名單、分組、助教（ROS、T-AUTH-02）

| 方法 | 路徑 | 角色 | 限流 | 冪等 | 功能 ID |
|---|---|---|---|---|---|
| GET | `/courses/{cid}/members?role=&cursor=&student_no_state=` | S | R | — | T-ROS-03；學號欄位與 `student_no_conflicts` 見 22.69 |
| POST | `/courses/{cid}/members` | S | 60/min | 已存在回 200 | T-ROS-01 |
| POST | `/courses/{cid}/roster-imports` | S | 10/min；body 上限 1MB；CSV 或 JSON `{rows\|csv\|paste\|saved, match?}`（§22.87～§22.89） | — | T-ROS-02、T-ROS-05、T-ROS-06、T-ROS-10（回預覽） |
| GET | `/courses/{cid}/roster-list` | S | R | — | 保留的名單：只回人數、保留時間、可確認人數（§22.89） |
| PUT、DELETE | `/courses/{cid}/roster-list` | S（封存課程不可 PUT） | 10/min；PUT body 上限 1MB | 天然冪等 | 保留、刪除名單（§22.89） |
| POST | `/roster-imports/{iid}/commit` | S | 10/min | 條件式 UPDATE（只成功一次） | T-ROS-02 |
| POST | `/roster-imports/{iid}/confirm-numbers` | S | 10/min | 條件式 UPDATE（只成功一次） | 學號比對的確認（§22.88） |
| DELETE | `/courses/{cid}/members/{uid}` | S | 60/min | 天然冪等 | T-ROS-04 |
| GET | `/courses/{cid}/members/{uid}` | S（只有在課的成員，否則 404；不含 email） | R | — | docs/11 §8 |
| GET | `/courses/{cid}/members/order` | S（全班座位順序） | R | — | docs/11 §8 |
| POST | `/courses/{cid}/members/{uid}/restore` | S（助教與共同教師只有 O 能復原；body：`group_id`，選填） | 60/min | 已在課回 200 | 移除後 30 天內加回，角色、學號、旁聽與座位（沒被用掉的話）照舊；名單凍結、人數上限與帳號資格照樣檢查（docs/11 §8） |
| POST | `/courses/{cid}/leave` | 學生本人 | 60/min | 已退出後回 404 | 學生自行退出課程（22.12） |
| POST | `/courses/{cid}/members/reorder` | S | 30/min | — | T-ROS-07 |
| GET | `/courses/{cid}/groups` | S / M（M 只見自己組） | R | — | T-ROS-08、S-ROS-01 |
| POST | `/courses/{cid}/groups` | S | 60/min | — | T-ROS-08 |
| PATCH / DELETE | `/groups/{gid}` | S | 60/min | — | T-ROS-08 |
| PUT | `/groups/{gid}/members` | S（整組覆寫） | 60/min | 天然冪等 | T-ROS-08 |
| POST | `/courses/{cid}/groups/auto` | S | 10/min | — | T-ROS-09 |
| DELETE | `/courses/{cid}/groups` | S（解散全部） | 10/min | — | T-ROS-08 |
| GET / PUT | `/courses/{cid}/groups/layout` | S（全部分組與組員；PUT 整份覆寫，30 天內刪除的組可以復原，沒列出的組刪除） | GET：R；PUT：10/min | 天然冪等 | docs/11 §8 |
| GET | `/courses/{cid}/tas` | O | R | — | T-AUTH-02 |
| POST | `/courses/{cid}/tas` | O | 10/min | 已是 TA 回 200 | T-AUTH-02 |
| DELETE | `/courses/{cid}/tas/{uid}` | O | 10/min | — | T-AUTH-02 |

#### 題目與活動（QST、LIVE、EXAM、PEER）

| 方法 | 路徑 | 角色 | 限流 | 冪等 | 功能 ID |
|---|---|---|---|---|---|
| GET | `/courses/{cid}/activities?folder=&status=&kind=&opened_since=&cursor=` | S / M（M 只見已開放或已關閉且歷史開啟） | R | — | T-QST-01（`kind`、`opened_since`：即時頁的當天考試與學生的測驗列表） |
| POST | `/courses/{cid}/activities` | S | 60/min | — | T-QST-01～05、08～11、T-EXAM-01、T-PEER-01 |
| GET | `/activities/{aid}` | S（含正解）/ M（開放中、去除正解） | R | — | T-QST-06、S-LIVE-01 |
| PUT | `/activities/{aid}` | S（需 `rev`；open 時只能改不影響作答的欄位） | 60/min | 樂觀鎖 | T-QST-06 |
| DELETE | `/activities/{aid}` | S（`open`～`flush_failed` 期間回 409 `live.errStillOpen`，需先停止並結算） | 60/min | — | T-QST-06 |
| POST | `/activities/{aid}/restore` | S（刪除後 30 天內（`DELETED_RESTORE_WINDOW`）可還原，逾期或沒被刪除為 404；原本排定開放的還原成 `ready`，不會自動開放） | 60/min | — | T-QST-06 |
| GET | `/activities/{aid}/deleted` | S（同還原） | 60/min | — | 已刪除、還能還原的活動標題 `{title}`；沒被刪除或逾期為 404；docs/11 §4.3.1 |
| POST | `/activities/{aid}/duplicate` | S | 30/min | — | T-QST-06、T-ROS-12 |
| POST | `/activities/{aid}/open` | S（body: duration_sec, allow_revise）；`ready`／`scheduled` 首次開放，`closed` 再次開放（10.3.7）；`closing`／`flushing`／`flush_failed` 回 409 `live.errSettling` | 60/min | 已 open 回 200 | T-LIVE-01、T-LIVE-03 |
| PUT | `/activities/{aid}/schedule` | S | 60/min | 天然冪等 | 排程播放（T-LIVE-14）；封存課程 409 |
| DELETE | `/activities/{aid}/schedule` | S | 60/min | 天然冪等 | 取消排程 |
| POST | `/activities/{aid}/close` | S；body 可選 `{force}`；回 `{status, closed_at}`（通常為 `closing`，結算在背景完成；考卷有延時學生時只結束班級時段，回 `open` 與 `general_ended_at`，22.32.12） | 60/min | 已在 `closing` 以後回 200 與目前狀態 | T-LIVE-02 |
| PATCH | `/activities/{aid}/live` | S（body: revealed, show_names, allow_revise, extend_sec, correct?（僅快問快答單／多選：A～D，`[]` 清除正解；開放中或已結束皆可，結算中 409 `live.errSettling`；所有作答依新正解重新判定對錯，已結束時遞增 `stats_rev`）） | 120/min | — | T-LIVE-07、T-LIVE-08、T-LIVE-09、T-QST-07 |
| PATCH | `/activities/{aid}/public` | S（body: enabled；僅 `question`／`quick`、個人作答、題目與選項都沒有圖片的單選／多選／文字題；開啟時產生 6 碼公開代碼，關閉時清除；回 `{public_enabled, public_code}`） | 120/min | 已開啟回同一代碼 | 公開作答 |
| POST | `/public/join` | 免登入（body: code, nickname?（≤ 30，不可含控制、格式、代理與換行類字元，emoji 的 ZWJ 除外）, guest_token?；同一活動的 guest_token 可直接重新加入；回 `{activity_id, guest_token, display_name}`；代碼錯誤或未公開 404 `public.errCodeInvalid`） | 每 IP 300／分（binding）；錯誤代碼 per IP；每場每分鐘與總人數上限（`PUBLIC_*`） | — | 公開作答 |
| GET | `/public/activities/{aid}` | 訪客（`X-Guest-Token`）；回 `{activity, mine, stats, display_name}`，正解與統計僅在公布後；活動已關閉公開 404 `public.errCodeInvalid`、權杖不符 401 `public.errGuestInvalid` | 每訪客 120/min（先驗證訪客再限流；同一 NAT 的整班不共用額度） | — | 公開作答 |
| POST | `/public/activities/{aid}/ticket` | 訪客（`X-Guest-Token`）；回 `{ticket, expires_in, protocols}`，票證只綁這個活動（`aid`），課程票證不能用、訪客票證也不能連課程頻道 | 每訪客 30/min | — | 公開作答 |
| GET | `/public/activities/{aid}/ws` | 訪客 WebSocket（票證放在 `Sec-WebSocket-Protocol`）：接到課程的 CourseLive，但只收到這個活動的事件（開放、更新、公布、結束、結算、重設、統計、自己的作答），且資料一律只剩 `{activity_id}`，snapshot 也只有 `{activity_id}`；收到就重讀 `GET /public/activities/{aid}`，不輪詢。不列入線上名單；關閉公開作答時以 4003 關閉 | — | — | 公開作答 |
| POST | `/public/activities/{aid}/responses` | 訪客（`X-Guest-Token`；body 同作答，但僅選項或文字） | 每訪客 30/min | **必填** `Idempotency-Key` | 公開作答 |
| GET | `/public/next` | 訪客（`X-Guest-Token`，加入未滿 7 天）；回 `{next: {activity_id, code} \| null}`：同一課程目前開放中、且開放訪客的另一題 | 每訪客 60/min | — | 公開作答 |
| GET | `/activities/{aid}/public` | S；回 `{public_enabled, public_code, guests}`（`guests` 為這題的訪客數） | 120/min | — | 公開作答 |
| POST | `/me/guest-claims` | 登入（body: guest_tokens，1–50 個）；回 `{results}`，順序同請求：`claimed`／`pending`（題目還在進行）／`staff`（該課教職員，不搬）／`gone` | 10/min | 重送已認領的回 `gone` | 公開作答 |
| POST | `/activities/{aid}/reset` | S（清除紀錄，run_no+1；只能在 `closed`，否則 409 `live.errSettling`／`live.errStillOpen`；考卷有待結時段需 body `{confirm_windows: true}`，補考中 409 `exam.errMakeupOpen`，22.32.12） | 10/min | — | T-LIVE-13 |
| POST | `/courses/{cid}/quick` | S（建立並立即開放） | 30/min | `Idempotency-Key` 選填 | T-QST-07 |
| POST | `/activities/{aid}/responses` | M | 30/min per user | **必填** | S-LIVE-02～08、S-LIVE-10 |
| POST | `/activities/{aid}/submission` | M（題組、考卷整份交卷，body ≤ 256KB） | 10/min per user | **必填** | S-EXAM-01、T-QST-11 |
| GET | `/activities/{aid}/my-response` | M（依 10.6 路由：結算完成前問 DO） | R | — | S-LIVE-04、S-LIVE-05、S-LIVE-09、S-EXAM-02 |
| GET | `/activities/{aid}/slide` | S（選修學生） | — | — | §22.51.3：出題那一頁的簽名網址 `{url}`，沒有就是 `{url:null}`；`SLIDES_ENABLED` 關閉時 404 |
| GET | `/activities/{aid}/exam-entry` | 課程學生（看不到的考卷 404，同 `GET /activities/{aid}`；不經 SEB 門檻，不含題目） | R；不快取 | — | S-EXAM-01 考前確認頁（22.92） |
| GET | `/activities/{aid}/stats` | S（M 只在 revealed 後取得分布）；結算完成前問 DO，`closed` 後讀 D1＋Edge 快取 | R | — | T-LIVE-04、T-LIVE-05 |
| GET | `/activities/{aid}/responses?item=&cursor=` | S（匿名題去識別）；路由同上 | R | — | T-LIVE-06、T-LIVE-10、T-LIVE-11 |
| GET | `/responses/{rid}/grade` | S（誰的作答與分數，不含作答內容） | R | — | docs/11 §8 |
| PATCH | `/responses/{rid}/grade` | S（score ≤ points；需 `rev`；只在 `closed`，否則 409 `live.errSettling`） | 120/min | 樂觀鎖 | T-EXAM-05 |
| POST | `/activities/{aid}/grades:bulk` | S（一題全班；只在 `closed`） | 30/min | — | T-EXAM-05 |
| GET | `/activities/{aid}/exam-stats` | S | R | — | T-EXAM-06 |
| GET | `/activities/{aid}/item-analysis` | S | R | — | 題目健檢（22.35） |
| PUT | `/activities/{aid}/items/{iid}/correct-text` | S（考卷文字問答題；`draft`／`ready`／`scheduled`／`closed`，開放中 409 `exam.errKeyWhileOpen`、結算中 409 `live.errSettling`；封存課程仍可） | 120/min | 樂觀鎖（`rev`） | T-EXAM-07（22.31） |
| GET | `/activities/{aid}/corrections` | 課程成員（學生只拿到自己的分數、逐題依據與申訴） | R | — | P1-24（22.58） |
| POST | `/activities/{aid}/items/{iid}/appeals` | 學生本人（目標未封存） | 10/min | `Idempotency-Key`（可省） | P1-24（22.58.7） |
| GET／PATCH | `/activities/{aid}/appeals`（PATCH `/{id}`） | S（回覆需課程未封存） | 120/min | — | P1-24（22.58.7） |
| PUT | `/activities/{aid}/appeal-settings` | S（目標未封存） | 120/min | — | P1-24（22.58.7） |
| PUT | `/activities/{aid}/draft` | 課程學生（考卷 `open` 且在自己的作答時間內；已交卷 409 `live.errAlreadyAnswered`、不在 `open` 409 `live.errClosed`；經 SEB 門檻；本文上限 128 KB） | 30/min | `seq` 單調遞增，較舊的請求不覆蓋較新的；帶 `base` 時不覆蓋另一台裝置的草稿（`stale: true`），`run_no` 不符 409 `exam.errStaleRun`；可附帶監控心跳 `beat`（22.28） | 考卷草稿（22.70） |
| GET | `/activities/{aid}/draft` | 課程學生（只讀自己的；`open` 以外回 `{draft: null}`） | 10/min | — | 換裝置還原草稿（22.70） |
| POST | `/activities/{aid}/monitor-events` | 課程學生（考卷開啟作答監控且 `open` 時；未開啟 409 `exam.errMonitorOff`、不在 `open` 409 `exam.errMonitorClosed`；交卷 60 秒後且不在修改中 409 `exam.errMonitorSubmitted`，22.32.5；`run_no` 不是目前這一輪 409 `exam.errStaleRun`；本輪沒有作答紀錄回 200 `stored: 0`、不儲存） | 60/min | — （以事件 id 去重） | S-EXAM-03（22.28、22.30） |
| GET | `/activities/{aid}/monitor` | S（任何狀態，結束後仍可讀；回 `enabled`） | R；不快取 | — | T-EXAM-09、T-EXAM-12（22.28、22.30） |
| GET | `/activities/{aid}/windows` | S | R；不快取 | — | T-EXAM-14 個別時段列表（22.32.12） |
| PUT | `/activities/{aid}/windows/{user_id}` | S（封存課程不可寫） | 60/min | `rev` 樂觀鎖 | T-EXAM-14 建立或修改時段（22.32.12） |
| DELETE | `/activities/{aid}/windows/{user_id}` | S（封存課程不可寫） | 60/min | 天然冪等（第二次 404） | T-EXAM-14（22.32.12） |
| POST | `/activities/{aid}/windows:bulk` | S（封存課程不可寫） | 60/min | 天然冪等（覆蓋） | T-EXAM-14 一次設定多人，最多 200 人（22.32.12） |
| PUT | `/activities/{aid}/peer/targets` | S（body: group_ids） | 60/min | 天然冪等 | T-PEER-03 |
| POST | `/activities/{aid}/peer-reviews` | M | 30/min | **必填** | S-PEER-01、S-PEER-02 |
| GET | `/activities/{aid}/peer/results` | S | R | — | T-PEER-04 |
| POST | `/courses/{cid}/draws` | S（body: scope=all/group/answered/option, activity_id?, option_id? 或 other_item_id?, count） | 30/min | — | T-INT-01、T-INT-02、T-INT-03（`option`：選了該選項的人；`other_item_id`：該單選題答「其他」的人，22.27） |

#### 即時連線（SYS）

| 方法 | 路徑 | 角色 | 限流 | 冪等 | 功能 ID |
|---|---|---|---|---|---|
| GET | `/courses/{cid}/badges` | S / M | R | — | 課程分頁數字：`{announcements, assignments, discussions}`；`assignments` 為學生已發布、未截止、未繳交的作業數（教職員為 null）；`discussions` 為他人自上次開啟「討論」（或加入課程）後的新主題與回覆數；上限 100（App 超過 9 顯示「9+」）。「測驗」數字由 App 依即時頻道中開放的考試計算 |
| PUT | `/courses/{cid}/discussions/seen` | S / M | 60/min | — | 開啟「討論」時記下時間（`course_seen`，migration 0001_init.sql），清除討論數字 |
| GET | `/courses/{cid}/live` | S / M | R | — | C-SYS-01（目前開放中的活動與點名摘要，手動重新整理；WS 斷線時只輪詢有限次數，見 10.8） |
| POST | `/courses/{cid}/live/ticket` | S / M | 30/min | — | C-SYS-01 |
| GET | `/courses/{cid}/live/ws` | ticket（`Sec-WebSocket-Protocol`）＋sameOriginGuard | DO 內每連線 20 則/10 秒 | — | C-SYS-01 |
| POST | `/courses/{cid}/class-sessions/current/end` | S（同時結束本課堂的 `question`／`quick` 活動，10.3.2） | 30/min | 已結束回 200 | 技術需求（課堂歸組） |

#### 點名（ATT）

| 方法 | 路徑 | 角色 | 限流 | 冪等 | 功能 ID |
|---|---|---|---|---|---|
| GET | `/courses/{cid}/attendance?view=&cursor=` | S（`view=recent`：依開放時間新到舊，排程單只列一天內要開的；`view=upcoming`：所有尚未開放的排程單，最近的在前；不帶＝`recent`） | R | — | T-ATT-06、T-ATT-09 |
| POST | `/courses/{cid}/attendance` | S（mode, on_time_min?, late_min?, record_late?, code_required?（沒帶＝老師上次的選擇，11.2）, radius_m?（GPS，50～500，預設 100）, center?, show_on_home?（預設 true）） | 30/min | `Idempotency-Key` 選填 | T-ATT-01～04 |
| GET | `/attendance/{atid}` | S；單張點名單（含 `show_on_home`、`rev`） | R | — | T-ATT-03（點名中面板讀取首頁開關） |
| PATCH | `/attendance/{atid}` | S（title, on_time_min, late_min, record_late, code_required, radius_m；只在 `scheduled` 或尚未開放時；需 `rev`）；`show_on_home` 任何狀態皆可改（含開放中），只帶 `show_on_home` 時 `rev` 可省略 | 30/min | 樂觀鎖 | T-ATT-01、T-ATT-04、22.10 |
| POST | `/attendance/{atid}/open` | S（GPS 模式需帶教師座標；可帶 radius_m 覆寫本張的半徑） | 30/min | 已 open 回 200 | T-ATT-03、T-ATT-04 |
| POST | `/attendance/{atid}/close` | S；回 `{status, closed_at}` | 30/min | 已在 `closing` 以後回 200 與目前狀態 | T-ATT-03 |
| DELETE | `/attendance/{atid}` | S | 30/min | — | T-ATT-09（單筆刪除） |
| POST | `/attendance/{atid}/restore` | S；還原 30 天內刪除的點名單（含紀錄）。原本尚未開放者只在預定開放時間未到時可還原（否則 409 `attendance.errNotOpenable`） | 30/min | 未刪除回 404 | 11 §8 |
| GET | `/attendance/{atid}/records?cursor=` | S | R | — | T-ATT-02、T-ATT-06、T-ATT-08 |
| PATCH | `/attendance/{atid}/records/{uid}` | S（status, leave_type, gps_flag=confirmed；需 `rev`）；`open` 期間經 DO，`closed` 後寫 D1，結算中 409 `attendance.errSettling` | 120/min | 樂觀鎖 | T-ATT-02、T-ATT-05、T-ATT-08 |
| GET | `/attendance/{atid}/records/{uid}` | S；單一學生的紀錄（不含座標），開放中讀 DO | R | — | 11 §4.3.2 |
| POST | `/attendance/{atid}/check-in` | M（body: lat?, lng?, accuracy_m?, code?, device_id） | 10/min per user；動態碼 DO fail:10/10分 | **必填** | S-ATT-01、S-ATT-02 |
| GET | `/attendance/{atid}/code` | S | 30/min | — | 技術需求（A-04，動態點名碼投影） |
| GET | `/courses/{cid}/attendance-schedules` | S | R | — | T-ATT-09 |
| POST | `/courses/{cid}/attendance-schedules` | S（…, on_time_min?、late_min?、record_late?、code_required?（沒帶＝老師上次的選擇，11.2）, show_on_home?（預設 true，展開的點名單繼承）） | 10/min | — | T-ATT-09 |
| PATCH | `/attendance-schedules/{sid}` | S（auto_open） | 10/min | — | T-ATT-09、22.17 |
| DELETE | `/attendance-schedules/{sid}` | S | 10/min | — | T-ATT-09 |
| GET | `/attendance-schedules/{sid}` | S；單一排程 | R | — | 11 §4.3.2 |
| POST | `/attendance-schedules/{sid}/restore` | S；還原 30 天內刪除的排程，以及當時一併取消、開放時間仍未到的點名單 | 10/min | 未刪除回 404 | 11 §8 |
| GET | `/courses/{cid}/attendance/summary` | S | R | — | T-ATT-06、T-GRD-03 |
| GET | `/courses/{cid}/attendance/export` | S | 10/min | — | 出缺席 CSV（含學號、姓名、email）；先寫稽核 `attendance.export` 才送出檔案，寫不進去就不給檔案 |
| GET | `/courses/{cid}/me/attendance` | M（需 student_history_enabled） | R | — | S-ATT-03 |

#### 成績統計與匯出（GRD）

| 方法 | 路徑 | 角色 | 限流 | 冪等 | 功能 ID |
|---|---|---|---|---|---|
| GET | `/courses/{cid}/stats/students?folder=&cursor=` | S | R；Edge 快取（staff 鍵，12.2） | — | T-GRD-01 |
| GET | `/courses/{cid}/stats/folders` | S | R；Edge 快取（staff 鍵） | — | T-GRD-02 |
| GET | `/courses/{cid}/stats/summary?cursor=` | S | R；Edge 快取（staff 鍵） | — | T-GRD-04 |
| GET | `/courses/{cid}/me/stats` | M（需 student_history_enabled） | R；Edge 快取（student＋user id 鍵） | — | S-GRD-01 |
| GET | `/courses/{cid}/grade-scheme` | S | R | — | T-GRD-08（22.17） |
| PUT | `/courses/{cid}/grade-scheme` | S（`rev` 樂觀鎖；封存課程 409） | 60/min | — | T-GRD-08 |
| GET | `/courses/{cid}/grades?cursor=` | S | R；不快取 | — | T-GRD-08 |
| GET | `/courses/{cid}/me/grade` | M（學生；需 `grade_schemes.visible_to_students`） | R；不快取 | — | S-GRD-02 |
| POST | `/courses/{cid}/exports` | S（kind, format, params） | DO:20/時 per user | `Idempotency-Key` 選填 | T-ATT-07、T-GRD-05、T-GRD-06、T-LIVE-12、T-PEER-05、T-ROS-11、T-HW-02 |
| GET | `/courses/{cid}/exports?cursor=` | S | R | — | T-GRD-07（下載紀錄） |
| GET | `/exports/{eid}/download` | S（requested_by 或同課程 staff） | 30/min | — | T-GRD-05 |

#### 檔案（C-SYS-04）、公告（FBK）、作業（HW）

| 方法 | 路徑 | 角色 | 限流 | 冪等 | 功能 ID |
|---|---|---|---|---|---|
| POST | `/uploads` | auth（body: purpose, course_id, content_type, size, name；`set_media` 不帶 `course_id`，22.95） | 30/min | — | C-SYS-04（簽發 upload token） |
| PUT | `/uploads/{fid}` | upload token（`Authorization: Upload <jwt>`） | 30/min | R2 `If-None-Match: *`，重放 409 | C-SYS-04 |
| POST | `/uploads/{fid}/download-url` | 檔案所屬課程成員；`set_media` 只有本人 | 120/min | — | C-SYS-04（簽發 `download` token） |
| GET | `/files/{fid}?t=<download token>` | download token | R | — | C-SYS-04、S-FBK-01 |
| GET | `/courses/{cid}/announcements?cursor=` | S / M | R | — | T-FBK-01、S-FBK-01 |
| POST | `/courses/{cid}/announcements` | S | 30/min | — | T-FBK-01、C-FBK-01 |
| PATCH / DELETE | `/announcements/{nid}` | S | 30/min | — | T-FBK-01 |
| POST | `/announcements/{nid}/restore` | S | 30/min | — | 刪除後 30 天內還原標題與內文（附件與已讀紀錄不回來，不再通知）；docs/11 §8 |
| GET | `/announcements/{nid}/deleted` | S（同還原） | 30/min | — | 已刪除、還能還原的公告標題 `{title}`；沒被刪除或逾期為 404；docs/11 §4.3.5 |
| GET | `/discussions/{did}/deleted` | S（同還原） | R | — | 已刪除、還能還原的主題標題 `{title}`；沒被刪除或逾期為 404；docs/11 §4.3.5 |
| GET | `/discussions/{did}/replies/{replyId}/deleted` | S / 作者本人且是自己刪的（同還原） | R | — | 已刪除、還能還原的留言 `{body, author_name}`；其他人、沒被刪除或逾期一律 404；docs/11 §4.3.5 |
| GET | `/courses/{cid}/assignments` | S / M | R | — | T-HW-01 |
| POST | `/courses/{cid}/assignments` | S | 30/min | — | T-HW-01 |
| PATCH / DELETE | `/assignments/{hid}` | S | 30/min | — | T-HW-01 |
| POST | `/assignments/{hid}/restore` | S（刪除後 30 天內（`DELETED_RESTORE_WINDOW`）可還原，逾期或沒被刪除為 404；不重發通知） | 30/min | — | T-HW-01 |
| GET | `/assignments/{hid}/deleted` | S（同還原） | 30/min | — | 已刪除、還能還原的作業標題 `{title}`；沒被刪除或逾期為 404；docs/11 §4.3.1 |
| PUT | `/assignments/{hid}/my-submission` | M（body: file_ids、links，舊版 file_id，見 §22.101；逾期 403 `hw.errPastDue`） | 10/min | 天然冪等（PUT 覆蓋） | S-HW-01 |
| GET | `/assignments/{hid}/submissions?cursor=` | S | R | — | T-HW-01 |
| GET | `/assignments/{hid}/submissions/{uid}/grade` | S（一位學生的分數與評語，不含檔案） | R | — | docs/11 §8 |
| PUT | `/assignments/{hid}/submissions/{uid}/grade` | S（body: score、feedback、version（選填）；22.26） | 120/min | 天然冪等（PUT 覆蓋） | T-HW-03 |

#### 平台管理（admin）

| 方法 | 路徑 | 角色 | 限流 | 冪等 | 功能 ID |
|---|---|---|---|---|---|
| GET | `/admin/users?q=&role=&cursor=` | A | R | — | C-AUTH-03 |
| GET | `/admin/users/{uid}` | A（school admin 只看自己學校，否則 404；不含 email） | R | — | MCP 預覽與紀錄（docs/11 §4.5） |
| PATCH | `/admin/users/{uid}` | A＋近期登入（role、admin_scope、school_id、is_banned、is_active） | 30/min | 樂觀鎖 | T-AUTH-01、C-AUTH-03 |
| GET | `/admin/teacher-applications?status=&school_id=&no_school=&q=&cursor=&limit=` | A（school admin 只看申請自己學校者） | R | — | C-AUTH-10（22.33） |
| GET／POST | `/admin/schools/{schoolId}/teacher-invites` | A、校方（`unicou.school.teaching`，僅本校）；POST 近期登入 | POST 30/min | 每校有效連結上限 `TEACHER_INVITE_MAX` | 教師邀請連結（22.114） |
| DELETE | `/admin/schools/{schoolId}/teacher-invites/{inviteId}` | 同上，近期登入 | 30/min | 已結束 404 | 結束邀請連結（22.114） |
| GET | `/admin/teacher-applications/{appId}` | A（school admin 只看申請自己學校者，否則 404） | R | — | MCP 預覽與紀錄（docs/11 §4.5） |
| POST | `/admin/teacher-applications/{appId}/approve` | A＋近期登入 | 30/min（與 `/admin/users` 共用） | 已結案 409 | C-AUTH-10、T-AUTH-01（22.33） |
| POST | `/admin/teacher-applications/{appId}/reject` | A＋近期登入（body `{reason}`） | 30/min（同上） | 已結案 409 | C-AUTH-10（22.33） |
| GET | `/admin/reports?status=&kind=&cursor=&limit=` | A（僅平台） | R | — | 檢舉（22.63） |
| GET | `/admin/reports/{rid}` | A（僅平台；寫稽核 `admin.report_view`） | R | — | 檢舉（22.63、22.82） |
| POST | `/admin/reports/{rid}/resolve` | A（僅平台） | 30/min（與 `/admin/users` 共用） | 天然冪等 | 檢舉（22.63） |
| DELETE | `/admin/reports/{rid}/share` | A（僅平台）＋近期登入 | 30/min（同上） | 天然冪等 | 關閉被檢舉題目集的分享（22.63、22.82） |
| GET | `/admin/audit?actor=&course=&school_id=&cursor=` | A、校方（`unicou.school.audit`，僅本校、不含 IP／裝置；docs/04-admin.md §2） | R | — | 技術需求 |
| GET | `/admin/settings/periods` | A（超級管理員） | R | — | 學校預設節次表（22.10） |
| PUT | `/admin/settings/periods` | A（超級管理員）＋近期登入（body `{periods}`；稽核 `settings.periods`） | 30/min | 天然冪等（PUT 覆蓋） | 學校預設節次表（22.10） |
| DELETE | `/admin/settings/periods` | A（超級管理員）＋近期登入（稽核 `settings.periods`） | 30/min | 天然冪等 | 回落內建節次表（22.10） |

> v2 端點（回饋、討論區、作答監控、搶答）不在此列，屆時以同一慣例新增。

### 9.3 重要請求與回應示意

```jsonc
// POST /api/v1/activities/{aid}/responses
// Headers: Idempotency-Key: 0193a4f2-...（UUID）
{ "item_id": "0193...", "answer": { "options": ["0193...opt"] }, "expected_rev": 0 }

// 200
{ "response_id": "0193...", "rev": 1, "accepted_at": 1763540000123, "ends_at": 1763540060000, "revise_allowed": true }

// 409 已作答且未開放修改
{ "error": { "code": "live.errAlreadyAnswered" } }
// 409 已關閉
{ "error": { "code": "live.errClosed" } }
```

```jsonc
// POST /api/v1/courses/{cid}/attendance（GPS，半徑逐張設定，D-03）
{ "mode": "gps", "on_time_min": 3, "late_min": 5, "record_late": 1, "code_required": 0, "radius_m": 150 }
// 422 半徑超出 50～500
{ "error": { "code": "common.errValidation", "fields": { "radius_m": "attendance.errRadiusRange" } } }

// POST /api/v1/activities/{aid}/close
// 200（停止收件；結算在背景完成，完成時推送 activity.settled）
{ "status": "closing", "closed_at": 1763540060000 }
```

```jsonc
// POST /api/v1/attendance/{atid}/check-in
{ "lat": 25.0130, "lng": 121.5410, "accuracy_m": 18, "code": "482913", "device_id": "c0f1..." }
// 200
{ "status": "on_time", "checked_in_at": 1763540012000, "gps_flag": "none" }
// 200（GPS 超出半徑，仍成功，D-03）
{ "status": "late", "checked_in_at": 1763540250000, "gps_flag": "out_of_range" }
```

### 9.4 WebSocket 訊息協定

**連線**

```
GET /api/v1/courses/{cid}/live/ws
Upgrade: websocket
Sec-WebSocket-Protocol: unicou.v1, ticket.<ws-jwt>
```

所有階段都在 API 主機的 `/api/v1` 下（W 階段 `wss://unicou.<acct>.workers.dev/api/v1/...`；D 階段 `wss://<domain>/api/v1/...`）。Worker 驗證 ticket（`token_type=ws`、`cid` 相符、未過期）與 Origin（瀏覽器必須是允許 origin，與 CORS 同一份白名單；6.2 第 5 點）後，以 DO RPC 傳入已驗證的 `{user_id, course_role, display_name}` 並轉交 upgrade。伺服器回應選定子協定 `unicou.v1`。

**封包格式**

```jsonc
{ "v": 1, "type": "activity.opened", "seq": 1042, "ts": 1763540000000, "data": { ... } }
```

- `seq`：該課程 DO 單調遞增的事件序號；用戶端記錄最後收到的 seq。
- `ts`：伺服器時間；用戶端以此估算時鐘偏移（C-SYS-03）。
- `replay`：只在重連補送的已儲存事件出現，值為 `true`；這時 `ts` 是事件當初發生的時間，用戶端不可用來估算時鐘偏移。

**用戶端 → 伺服器**

| type | data | 說明 |
|---|---|---|
| `hello` | `{last_seq, client: "web"\|"ios"\|"android", app_version, device_id, home}` | 連線後第一則；DO 依 last_seq 補送或回 snapshot。`home`：首頁的變動可走這條連線（22.105） |
| `home` | `{alone}` | 首頁是否只有這個執行中的 App 開著，改變時送出（22.105） |
| `ping` | — | 由 `setWebSocketAutoResponse` 自動回 `pong`，不喚醒 DO |
| `view` | `{mode: "console"\|"projector"\|"student"}` | staff 切換投影模式（決定推送內容粒度） |

> 作答與簽到**不走** WebSocket 上行，一律用 REST（帶 Idempotency-Key、走完整中介層與限流）。WebSocket 只負責推送，減少 DO 內需重做的驗證邏輯。

**伺服器 → 用戶端**

| type | 對象 | data | 對應功能 |
|---|---|---|---|
| `snapshot` | 連線者 | 目前課堂、開放中活動（學生版去正解）、我的作答／簽到狀態、計數、server_now | C-SYS-01 |
| `activity.opened` | 全體 | activity 摘要、items（去正解）、ends_at | T-LIVE-01、S-LIVE-01 |
| `activity.updated` | 全體 | ends_at（延長）、allow_revise、revealed、show_names | T-LIVE-03、T-LIVE-07、T-LIVE-08 |
| `activity.closed` | 全體 | activity_id、closed_at、reason（進入 `closing`：停止收件） | T-LIVE-02、S-LIVE-04 |
| `activity.settled` | 全體 | activity_id、run_no、response_count（轉存驗證完成，`closed`；前端可改讀 D1 路徑的結果） | T-LIVE-11 |
| `activity.settle_delayed` | staff | activity_id、attempts（進入 `flush_failed`；結果仍可由 DO 讀取） | 技術需求 |
| `activity.reset` | 全體 | activity_id、run_no | T-LIVE-13 |
| `stats.update` | staff；revealed 後含學生 | answered_count、roster_count、option_counts、answered_user_ids（記名題、staff 限定） | T-LIVE-04、T-LIVE-05 |
| `answer.accepted` | 作答者本人的其他裝置（不寫入 `events`，`seq` 0；重連時依目前作答補送：關閉的題目在 `activity.closed` 之前，第一輪投票在開始討論的 `activity.updated`（`discussion_started: true`）之前，其餘在重播之後） | item_id、rev | S-LIVE-05（多裝置同步） |
| `attendance.opened` | 全體 | attendance_id、mode、closes_at、on_time_until、code_required | T-ATT-03、S-ATT-01 |
| `attendance.updated` | staff（不寫入 `events`，`seq` 0；最多每 `LIVE_STATS_THROTTLE_MS` 一批，重連時依目前紀錄補送） | 計數（準時／遲到／未到／疑似場外）、最近變動的 user_id 與狀態 | T-ATT-03、T-ATT-08 |
| `home.changed` | `hello.home` 為真的連線（不寫入 `events`，`seq` 0） | 與首頁頻道的 `home.changed` 相同（22.10、22.105） | 22.10 |
| `attendance.closed` | 全體 | attendance_id（停止簽到） | T-ATT-03 |
| `attendance.settled` | staff | attendance_id、record_count（轉存驗證完成，可在 D1 覆寫與請假） | T-ATT-05 |
| `monitor.event` | staff | activity_id、run_no、event（一筆已結束的離開或多裝置事件，格式同 `GET …/monitor` 的 `events`） | T-EXAM-09（22.28） |
| `monitor.away` | staff | activity_id、user_id、display_name、away（學生剛離開作答畫面／已回來） | T-EXAM-09（22.28） |
| `exam.window` | staff、當事學生 | activity_id、run_no、user_id、state、my_ends_at（個別時段異動或補考開始） | T-EXAM-14（22.32.12） |
| `draw.result` | 全體（被抽中者有 `you: true`） | 抽中的 user/group 名單 | T-INT-01、T-INT-02、S-INT-01 |
| `peer.targets` | 全體 | 目前可評組別 | T-PEER-03 |
| `session.ended` | 全體 | class_session_id | 技術需求 |
| `resync` | 連線者 | — | 落後太多或 DO 重啟，要求用戶端重取 snapshot |
| `error` | 連線者 | code（i18n key） | — |

**關閉碼**

| code | 意義 | 用戶端處理 |
|---|---|---|
| 1000 | 正常關閉 | 不重連 |
| 1001 / 1006 | 伺服器重啟、網路中斷 | 退避重連 |
| 1011 | `hello` 答覆失敗（例如資料庫暫時讀不到） | 退避重連 |
| 4001 | ticket／連線壽命到期 | 重新取 ticket 後重連 |
| 4003 | 無權限（被移出課程、停權） | 不重連，導回課程列表 |
| 4008 | 訊息頻率超限 | 退避重連（最少 10 秒） |
| 4009 | 同一個執行中的 App（同一分頁）的新連線取代舊連線，或同一人超過連線數上限時關閉最舊的 | 不自動重連；使用者回到該頁時再連 |
| 4010 | 課程已刪除 | 不重連 |

---

### 9.4.1 內容事件（公告、討論、私訊；`announcement.*`／`discussion.*`／`message.*`）

課程裡的公告、討論與老師↔學生私訊也走同一條課程 WebSocket（`CourseLive`），不另開連線。App 只要在課程頁面內（`CourseShell` 一直監看 `liveProvider`）就連著，離開課程後沿用既有的 2 分鐘 linger。這些事件和上課事件的差別：**帶內容、不進重播緩衝、`seq` 恆為 0、沒有 alarm、沒有儲存寫入**。

| type | data |
|---|---|
| `announcement.changed` | `{course_id, id, op: create\|update\|delete, rev, updated_at, title?, by?, author_id?, item?}` |
| `discussion.changed` | `{course_id, id（主題）, op: topic_create\|topic_update\|topic_delete\|reply_add\|reply_delete, updated_at, reply_id?, title?, by?, author_id?, item?（主題）, replies?（reply_add，舊→新）}` |
| `message.changed` | `{course_id, id, student_id, op: send, updated_at, author_id?, item?, student?（只給老師端）}` |
| `message.open` | `{course_id, open, updated_at}`（老師開關私訊，學生的輸入框跟著變） |

- **內容來源**：Worker 在 DB 寫入 commit 後，用和 REST 相同的 DTO 組出 `item`／`replies`，扣掉觀看者自己的欄位（`is_read`、`mine`），附件只有 `file_id/name/content_type/size_bytes`（沒有網址）；接著呼叫 **一次** `CourseLive.contentEvent`，DO 對各受眾各做一輪廣播，沒有額外 DB 讀取。通知失敗只記 warn，不影響寫入。
- **大小上限**：序列化後超過 `POLICY.LIVE_CONTENT_MAX_BYTES`（8 KB）就只送提示形式（拿掉 `item`／`replies`，留 id、`rev`、標題），App 在該項目顯示在畫面上時才讀一次（隨機錯開 0–3 秒，`spreadFetch`）。
- **受眾**：公告與討論 → `role:staff` ＋ `role:student`；私訊 → `role:staff` ＋ `user:<student_id>`，其他學生的 socket 永遠不會被點名；公開作答的 guest socket 一律收不到。老師端另含 `student`（學號、座號），學生端的 reply 沒有 `student_no`。公告目前沒有草稿狀態（建立即發布），所以沒有「草稿不給學生」的情況。
- **版本**：公告帶 `rev`（刪除為 `rev+1`）。App 忽略 `rev` 不比手上新的事件；跳號（`rev` 大於手上的 +1）或沒帶內容時改讀該項目一次。學生的列表資料沒有 `rev`，以 `updated_at` 判斷。
- **封鎖**：伺服器讀取時會替學生濾掉被其封鎖者的回覆，推送的回覆則由 App 依 `GET /me/blocks`（首次需要時讀一次）在本機濾掉；事件帶 `author_id` 供此用，也讓 App 略過自己剛寫的內容。
- **回覆合併**：同一主題的回覆 1.5 秒（`LIVE_HINT_COALESCE_MS`）內合併成一個尾端事件（`replies` 串在一起，超過 `LIVE_CONTENT_BATCH_MAX`＝50 則就改成提示形式），第一則立即送出；刪除回覆會先送出待送的回覆以維持順序。這是唯一的計時器，只在回覆爆量的那一兩秒存在；尾端事件若在這一兩秒內 DO 被回收則遺失，App 之後開啟時仍會讀到。
- **App**：新公告／新主題在列表上顯示「有 N 則新公告，點此顯示」（live region），不會在手指下重排；編輯與刪除就地套用；開著的主題與私訊頁直接追加（無障礙朗讀「有新的留言／私訊」）；分頁徽章（公告未讀、討論未讀）直接加一，不讀 API。**重新連線不重播，App 只把畫面上開著的列表讀一次**（錯開 0–3 秒）。
- **相容**：舊版 App 不認得這些 type，既有 reducer 全部略過；伺服器不要求任何新的客戶端訊息。
- **推播**：公告維持原本的單則推播（每課程已限流）。討論與私訊目前**沒有**推播（D-18：只推新公告、題目開放等），所以沒有可合併的推播；若日後要加，需先改 D-18、新增偏好項目與 App 設定，並合併（例如每課程每人 60 秒一則「討論區有 N 則新內容」，且跳過目前有課程 socket 的成員）——本次未實作。

**成本估算（1,000 人課程，一天 5 則公告、200 則討論回覆、100 則私訊）**

- Durable Object 請求：每次寫入 1 次 RPC（`contentEvent`）＝約 305 次／天；DO 對外傳送的 WebSocket 訊息不另計請求；客戶端沒有新增任何上行訊息（沿用自動 ping/pong）。回覆爆量時以合併壓成每主題約 2 次廣播。約 305 次請求相對 DO 免費額度（10 萬／天）可忽略。
- 儲存與 alarm：0 次寫入、0 個新 alarm、沒有 `setInterval`；沒有連線時 DO 可以休眠，休眠不受影響（socket 到期的 alarm 是既有行為，課程 socket 本來就隨課程頁開啟）。
- 以前（事件只是提示、各端重讀）的對照：305 事件 × 1,000 台在線裝置 ≈ 30 萬次 Worker＋Postgres 讀取／天；現在事件帶內容，**在線用戶 0 次**，只有「超過 8 KB 的項目」與「重新連線後畫面上開著的列表」會讀。
- 推播：公告 5 則／天，每則 1 個 fanout ＋ 約 50 個 deliver 訊息（1,000 人÷20），與以前相同；討論 0、私訊 0，與以前相同。

### 9.4.2 首頁提示（`home.hint`：給「不在課程裡」的成員）

9.4.1 的內容事件只送到**正開著該課程 socket** 的人。沒進課程的成員（App 在首頁、課程列表或別的課程）只有一條連線：首頁的 `UserLive`（22.10）。本節把「與我有關的新東西」用同一條路送到那裡：不新增連線、不輪詢、不新增 DO 種類，也沒有第二套機制（仍是 `CourseLive` → `UserLive.notify`，與點名／活動的 `home.changed` 同一個呼叫，同一批 50 的送法）。

**哪些事件會產生提示**（量刻意壓低）

| kind | 觸發 | 收件人 | 提示內容 |
|---|---|---|---|
| `announcement` | 新公告（建立時；編輯、刪除不送，開課程時讀到） | 課程所有成員，除作者 | `id`、`title`（≤ `LIVE_HINT_TITLE_MAX`）、`by`、`published_at` |
| `message` | 老師↔學生私訊 | 老師寄的 → 只有該串的學生；學生寄的 → 課程 staff；**永不**送給其他學生 | `id`、`student_id`、`by`（寄件者，本來就在串裡看得到）；**不含內文** |
| `assignment` | 作業發布（草稿→已發布，或直接發布）；`op: due`＝已發布作業改了期限 | 課程學生 | `id`、`title`、`due_at` |
| `discussion` | 討論主題下有新回覆 | **只有**該主題作者與回覆過的人（最近 `LIVE_HOME_TOPIC_PEOPLE_MAX`＝50 人），除回覆者；封鎖回覆者的人不送 | `id`（主題）、`title`、`by`、`author_id`；不含內文 |

新主題**不**送（量太大）；點名／活動開關維持原本的 `home.changed`。提示不含任何內文或附件，只有 `GET /me/home` 本來就會列給該成員看的欄位（標題、作者名）。

**線上格式**：一個新的 type `home.hint`（不擴充 `home.changed`：舊版 App 對沒見過的 `op` 會當成「重讀 `GET /me/home`」，每則提示就變成一次 Worker＋Postgres 讀取；對沒見過的 **type**，既有 reducer 的 switch 直接略過，零成本）：

```
home.hint  data: { hints: [{ course_id, course_title, kind, op: create|due, n, id,
                              title?, by?, author_id?, student_id?, published_at?, due_at? }, …] }
```

`n` ＝ 窗口內合併了幾件事。一個 `UserLive` 呼叫帶一個人的全部提示，socket 上只有一個 frame。

**誰會被呼叫**（成本守門）

1. Worker 的寫入（發公告、回覆、私訊、發布作業）本來就呼叫一次 `CourseLive.contentEvent`；提示以 `home` 欄位**附在同一次呼叫上**（作業沒有課程內事件，新增 `assignment.changed` 給課程內的學生，同一次呼叫），所以 Worker 端**沒有多一次 DO 請求**。
2. `CourseLive` 把提示收進記憶體佇列，`LIVE_HOME_HINT_WINDOW_MS`（3 秒，尾端窗口）後一次處理：`setTimeout` ＋ `waitUntil`（與 9.4.1 的回覆窗口同型），**沒有 alarm、沒有儲存寫入**，窗口過後 DO 可休眠。同窗口內同一種提示（同 kind、op、對象、同主題／同串）合併成一個帶 `n` 的項目。
3. 一個窗口一條收件人查詢：`course_members ⨝ users ⨝ courses`，條件為在籍、`users.home_live_until > now`（首頁在線標記，與點名／活動相同）、課程未刪除未封存、學生只看可見課程（與 `GET /me/home` 的課程範圍相同）；**扣掉此刻連著該課程 socket 的人**（他們已在課程內收到 9.4.1 事件，用 `CourseLive` 自己的 socket 清單，不查 DB）與作者；私訊／討論再限縮到具名的人。討論另有一條查詢（主題的最近回覆者，`GROUP BY` ＋ `LIMIT`），封鎖關係一條。收件人不逐人查。
4. 扣除後超過 `LIVE_HOME_FANOUT_MAX`（400）人：**整個提示丟棄**（不截斷：截斷會任意挑人），不重試；用戶端在開啟課程或重新連線時由伺服器的計數對帳。具名對象（討論、私訊）不受此限，各有人數上限。
5. 首頁 socket 沒有任何新增的週期性流量；`UserLive` 仍可休眠；`LIVE_CONN_PER_USER` 照舊。

**用戶端**：`home.hint` → ① 課程列表每門課的徽章加 `n`（無障礙語意為「3 則新公告、1 則新私訊、1 項待交作業」，徽章本身是數字，不只靠顏色）；② 首頁就地更新：公告列加到最前面並 `unread_count += n`，作業在待辦加一列、改期限只改已有的那一列（伺服器不知道這位學生交了沒，所以不為「改期限」新增列）。**不呼叫任何 REST**。徽章由既有已讀流程清掉：公告 ← 課程的公告未讀數（讀取／全部已讀）、討論 ← 課程的 `/badges`（開過討論分頁），私訊沒有伺服器端已讀，開啟課程就清。對帳只有一次：`GET /me/home`（載入、下拉、socket 重新連線後那一次既有的去抖動讀取）帶 `course_unread`，**取代**用戶端用提示累加的公告數；`GET /me/home` 的 `todo` 本來就是每課待交作業數。未知的 type 或 kind 舊版與新版都直接忽略。

**成本估算**（Durable Object 請求；DO 對外傳送的 WebSocket 訊息不另計；收件人查詢是 Postgres 讀取，另計）

- 1,000 人課程、一天 3 則公告、約 35% 的學生開著首頁且不在該課程裡（≈ 350 人）：3 × 350 ≈ **1,050 次 `UserLive` 請求／天**，加 3 次 `contentEvent`（與 9.4.1 相同）；3 次收件人查詢。350 < 400，不會被丟棄。同一人 3 秒內連發多則會合併為 1 次。
- 200 則回覆／天的討論、約 20 人參與（主題作者＋19 位回覆者）：每則回覆對「其他參與者中首頁開著且不在課程裡」的人各 1 次；若約 35% 開著首頁 ≈ 7 人 → 200 × 7 ≈ **1,400 次／天**；最壞（19 人全部開著首頁、都不在課程）200 × 19 ≈ **3,800 次／天**。3 秒窗口：回覆密集時（例如 10 則／分鐘）每人每窗口 1 次，上限約為 20 人 × 20 窗口／分鐘；實際低於上述最壞值。另有每個窗口 2–3 條 Postgres 查詢（收件人、最近回覆者、封鎖）。
- 以上相對 Durable Object 的免費額度（10 萬請求／天）約 1–4%。沒有新增 alarm、儲存寫入、輪詢；沒有首頁連線的人 0 次。

### 9.4.3 課程提示（`course.changed`）與作業事件（`assignment.changed`、`submission.changed`）

要讓「需要手動重新整理」的畫面即時更新，不為每個畫面各做一套：伺服器對課程 socket 送一個**通用提示** `course.changed`，畫面收到後（只有正開著該畫面時）自己重讀一次。內容小而且對所有人相同的項目（作業一列、一個學生的繳交列）改用 9.4.1 的內容事件，直接帶資料、不重讀。三者走同一個 `CourseLive.contentEvent` RPC（一次寫入一次呼叫，沒有 alarm、沒有儲存寫入、`seq` 恆為 0、不重播）。

| type | data | 受眾 |
|---|---|---|
| `course.changed` | `{course_id, scope, id?, rev?}`：`scope` 範圍內有東西變了；`id` 是被改的那一列（可省）；沒有內容 | 呼叫端指定：`staff`、`students`、兩者，或 `user:<id>` |
| `assignment.changed` | `{course_id, id, op: create\|due\|update\|delete, rev, updated_at, title, due_at, author_id?, item?}` | 老師：全部（草稿也有）；學生：只有看得到的（草稿不送；發布＝`create`、改回草稿＝`delete`） |
| `submission.changed` | `{course_id, id（作業）, op: submit\|grade, updated_at, author_id?, rows}`：每個學生一列，`submit`＝`{user_id, submitted, submitted_at, version}`，`grade`＝`{user_id, submitted, score, feedback, graded_at}`；**沒有檔名或內容** | 只有老師 |

**`course.changed` 的範圍**（伺服端 `COURSE_CHANGED_SCOPES`，`api/src/durable-objects/live/protocol.ts`；App 端 `courseChangedScopes`，`app/lib/core/realtime/live/changed.dart`；有測試確認兩邊相同）：`assignments`、`submissions`、`feedback_first`、`roster`、`groups`、`grades`、`exams`、`exam_grading`、`attendance`、`activities`、`exports`、`settings`。目前接上的是 `assignments`（作業列表、編輯頁、回饋先行頁）、`submissions`（繳交列表）、`feedback_first`（學生開啟／回應，給老師的回饋先行頁）；其餘先登記，之後各批接上。App 不認得的範圍一律忽略（不報錯、狀態不變），所以伺服器可以先新增。

**伺服端怎麼呼叫**：寫入 commit 之後，一行：`notifyCourseChanged(env, courseId, { scope, audience: 'staff' | 'students' | 'both' | 'user:<id>', id?, rev? })`（`api/src/services/live/liveClient.ts`）。盡力而為，失敗只記 warn，不影響寫入。一次寫入要對不同受眾送不同東西時（例如老師拿列內容、學生只拿提示），用 `changedTargets(...)` 取得 targets，與其他 targets 放進同一個 `notifyContent` 呼叫（`ContentTarget.type` 可逐受眾覆寫 type），仍然只有一次 RPC。**提示不帶資料**：誰看得到什麼由重讀的 REST 決定；伺服器不推學生不該看到的內容（成績在公布前、回饋先行揭露前不推，只在「伺服器此刻會讓他看到」時才提示他重讀）。

**合併（沿用 9.4.1 的回覆窗口）**：同一課程、同一範圍、同一受眾的提示，第一個立即送出，之後 `LIVE_CHANGED_COALESCE_MS`（1.5 秒）內的合併成**一個**尾端提示（`rev` 取最大；`id` 只在都指同一列時保留，否則拿掉＝整個範圍）；`user:<id>` 的提示不等待。同一份作業的繳交列（`submission.changed submit`）同樣合併成 `rows` 串起來的尾端事件（至多 `LIVE_CONTENT_BATCH_MAX`＝50 列且不超過 `LIVE_CONTENT_MAX_BYTES`，超過就拿掉 `rows` 變成提示）；打分（`grade`）先送出待送的繳交列以維持順序。窗口是 `setTimeout` ＋ `waitUntil`，沒有 alarm、沒有儲存寫入，窗口過後 DO 可休眠；窗口內 DO 被回收則尾端事件遺失，App 之後開啟或重新連線時會重讀。

**作業的規則**
- 列內容（`item`）與 REST 列表同一份 DTO，扣掉每位觀看者自己的欄位（`my_submission`、`feedback_first`、`files_expire_*`）：App 保留自己手上的。學生的列也帶 `rev`（不帶 `stored_status`），App 只套用比手上新的；`rev` 較舊或相同的忽略，沒帶 `item`（超過 `LIVE_CONTENT_MAX_BYTES`）就讀一次。
- 滿分或「公布成績」改變，會讓學生自己那一列的內容變（成績可見與否），推不了內容，所以學生另收一個 `course.changed assignments` 提示，重讀列表一次（隨機錯開 0–2 秒，一個畫面一次）。回饋先行開關、保留檔案也送 `assignments` 提示。
- 繳交：學生繳交時，老師收到該列的 `submit`（誰、何時、第幾版）；`PUT` 內容與上次相同（沒有變化）不送。檔名不在事件裡，老師端該列標為「檔案已更新」，並出現重新載入按鈕（讀一次列表），不顯示舊檔。學生的繳交不會送給任何學生。
- 打分：其他老師立即看到分數與評語；學生**只在**成績已公布（或回饋先行已揭露給他）時才收到 `user:<他>` 的 `course.changed assignments` 提示，由重讀的 REST 套用公布規則；未公布前不送任何東西（測試：成績未公布時學生的 socket 收不到分數、評語或提示）。
- 列表：新作業在列表上以「有 N 份新作業，點此顯示」晶片提供（live region），不在手指下重排；編輯與刪除就地套用；課程分頁徽章（待繳作業數）對新作業直接加一，刪除、改期限、關閉時讀一次 `/badges`（錯開 0–2 秒、合併）。作業編輯頁開著時，列表被別人更新，頁面顯示提醒並仍以開啟時的 `rev` 儲存（伺服器回 409，不會無聲覆蓋）。只有在這個 409 之後、頁面說明「再儲存一次會覆蓋對方的修改」時，下一次儲存才改用回應的 `current_rev`（之後又有人修改會再回 409）；網路中斷等其他錯誤一律維持開啟時的 `rev`。
- 公告詳情頁（窄螢幕的獨立頁）與討論主題頁也跟著 9.4.1 的事件更新（編輯就地套用、刪除回報找不到、重新連線讀一次；回覆開關 `replies_open` 隨 `topic_update` 改變）。

**App 端**：`LiveState.changedRevision[scope]`（每收到一個提示加一）、`changedId[scope]`、`changedRev[scope]`（`reduceCourseChanged`，與 `rosterRevision` 同型）。畫面一行接上：`listenCourseChanged(ref, courseId, 'groups', reload)`（在 `build()`；notifier 內用 `listenCourseChangedRef`）。它在一次提示後隨機等 0–2 秒（`liveChangedSpread`）才呼叫 `reload`，同一畫面同一範圍等待中的第二個提示不再排程。畫面沒開就沒有 listener，也就沒有讀取。

**新增一個範圍**：1. 在 `COURSE_CHANGED_SCOPES` 與 `courseChangedScopes` 各加一個字串；2. 寫入處 commit 後呼叫 `notifyCourseChanged`；3. 畫面呼叫 `listenCourseChanged`；4. 若該列內容小且對所有人相同，可另外送內容事件（先看 `assignment.changed` 怎麼做），否則只送提示就好。

**成本（1,000 人課程）**：每次寫入 1 次 `contentEvent` RPC（作業建立／編輯／刪除、繳交、打分、公布成績各 1 次，繳交與打分在 `submit`／`grade` 之間不額外呼叫）。1,000 人在截止前繳交：RPC 仍是 1,000 次（每次寫入一次，與以前沒有廣播時的 `PUT` 成本無關），但老師端看到的訊息被合併成每 1.5 秒約 1 則（一個窗口最多 50 列）；學生端 0 則。公布成績：1 次 RPC，約 1,000 位學生的列表各重讀 1 次（錯開 0–2 秒，約 500 次／秒的尖峰，只有正開著作業列表的學生才讀）。打分：1 次 RPC，只有已公布成績時該學生才有 1 次重讀。沒有新增儲存、alarm、輪詢。

### 9.4.4 名單與分組（batch B：`course.changed` 的 `roster`、`groups`）

名單、加退選、教師與助教、分組這幾個畫面原本要手動重新整理。它們不用新的事件型別：寫入 commit 之後只送 9.4.3 的 `course.changed` 提示，畫面自己重讀。**不就地修補單一成員**：名單列帶學號與 Email（只能給老師），而且每位觀看者看到的欄位不同，提示加重讀比另開一個老師專用的列事件簡單，也不會有兩條路徑對不上；一次重讀的成本由下面的節流壓住。

| 範圍 | 受眾 | 何時送 |
|---|---|---|
| `roster` | 老師與助教（`staff`） | 名單的任何寫入：自行加入（`joinByCode`）、加入／退選／自行退出、匯入、學校同步、換座位、改學號（含老師確認／清除）、試聽生標記、凍結／解凍、續期邀請、新增／移除助教與教師（含管理員指派） |
| `roster` | `user:<id>`（被影響的那個成員自己） | 該成員被退選、自行退出、被移出教職員、試聽生標記或學號被改，或學號的狀態因別人的異動或匯入而改變（22.69）。學生收到後重讀 `GET /courses/{cid}`；已被移出就得到 403／404，課程頁顯示與第一次載入被拒絕時相同的錯誤頁（有返回鍵），不另做跳轉 |
| `groups` | `both`（老師與學生） | 建立／改名／排序／成員變動／刪除／全部解散／自動分組；匯入與退選也會動到分組，所以同一次寫入再送一個 `groups` |

- **一次寫入一次 DO 呼叫**：`notifyRosterChanged(env, cid, { groups?, users?, kick? })`（`liveClient.ts`）一次 `rosterChanged` RPC 帶齊所有提示（每個範圍一批，窗口是每範圍一個，所以不同範圍不放進同一次 `contentEvent`）與要關閉的連線。匯入 N 人是一次，不是 N 次。
- **被移出的成員**：先收到自己的 `roster` 提示，再以 4003 關閉其連線。以前退選不關連線，被退選的學生在 ticket 有效期間仍會收到學生廣播；現在 `markRemoved`、學校同步的移除、`removeTa`、`removeTeacher` 都在同一次呼叫裡關閉。一次移除超過 `LIVE_ROSTER_USER_HINT_MAX`（50）人時只關連線、不逐人送提示。
- **App 端**：名單頁（`roster_page.dart`）用 `listenCourseChanged('roster')`，再經 `LiveThrottle`（`live_throttle.dart`）：第一個提示立刻讀，之後每 `rosterLiveMinGap`（2 秒；伺服端同名參考 `LIVE_ROSTER_MIN_GAP_MS`）至多再讀一次，所以 200 人一分鐘內加入，每個老師的畫面約 30 次讀取以內、而且 DO 只送頭尾兩個框架。讀取用 `PagedController.refresh`：讀到目前已載入的列數再一次換上，不出現骨架、捲動位置不變，回傳新增與減少的人數，以 live region 念出「N 位新成員」／「N 位成員已離開」。
- **不在手指下動列**：下列情況不讀，改在列表上方出現「名單有更新，點此重新載入」晶片（`NewContentChip`，live region），點了才讀：座位調整模式、有對話框或另一頁開著（加入、退選確認、學號處理、重複帳號、匯入、加退選、管理助教）、列表已捲離頂端。對話框關閉後補讀一次。
- **其他畫面**：加退選頁（讀凍結狀態、差異、學生、退選者；對話框開著與自己的動作進行中不讀）、教師與助教頁、分組頁（`groups` 與 `roster` 都重讀：學生退選會一併退出分組）、學生的「我的組別」對話框（`groups`）、作業的繳交列表（`roster`：新加入的學生出現；以 `refresh` 讀，不閃空白）、課程框架（學生收到自己的 `roster` 就重讀課程；老師只在課程還沒有學生時重讀，為了「邀請學生」橫幅）。
- **成本（200 人一分鐘內加入）**：200 次 `rosterChanged` RPC（每次寫入一次，與以前相同）；DO 對老師的 socket 只送 2 個 `course.changed roster`（頭一個與一個尾端）；每個開著名單頁的老師約 30 次重讀（每 2 秒一次，外加 0–2 秒隨機）。學生的 socket 沒有任何框架。沒有新增儲存、alarm、輪詢。
- **沒有接上**：帳號層級的寫入（帳號刪除、帳號合併／連結、過期邀請的清除、保留期限到期後清除學號的排程）改了名單但沒有課程 ID 可通知，畫面在下次讀取或重連時才會更新。例外：帳號刪除、合併與過期邀請清除若結束了別人的學號衝突（22.69），會通知那門課的教職員與那一位成員。



### 9.4.5 Exams and grades (batch C)

考試批改、統計、更正、考試列表與成績表是「需要手動重新整理」的畫面。這一節把它們接上 9.4.3 的 `course.changed`，另加**一個**小型內容事件給共同批改的老師。沒有新連線、新 Durable Object、alarm 或儲存寫入。

**Durable Object 的兩條限制（寫入端必須遵守）**
1. `sendContent` 對同一個 socket 在**一次呼叫**裡，同一種 type 只送一次：同一受眾若在一個 `notifyContent` 裡放兩個 `course.changed`（例如 `exam_grading` 與 `grades`），第二個會被靜默丟掉。所以**一次寫入對一個受眾至多一個 `course.changed`**；不同受眾（老師 `staff`、學生 `students`、`user:<id>`）各自一個沒有問題；內容事件加提示也沒有問題（type 不同）。有測試鎖住（`api/test/do/examChanged.test.ts`）。
2. 合併窗口只看呼叫的 type 與第一個 target 的 scope，窗口內以受眾為鍵：同一窗口裡不要把兩個意思不同的提示塞給同一受眾。

| 事件 | 受眾 | 內容 |
|---|---|---|
| `grade.changed`（內容事件） | 只有老師 | `{course_id, id（考卷）, op: grade, updated_at, author_id, rows: [{response_id, item_id, user_id, score, graded_by, graded_at, grade_rev, total_score}]}`：與 `GET /activities/{aid}/responses` 的批改欄位相同，**沒有作答內容**。每次 `PATCH /responses/{rid}/grade` 成功後送一個。 |
| `course.changed exam_grading` `id=考卷` | 老師 | 整批批改（`grades:bulk`，只在至少一列套用時）、改文字題答案、成績更正之後。一次呼叫、不論幾列，一個提示。 |
| `course.changed grades` `id=考卷` | 學生 `user:<id>` | **只有考卷已公布成績時**，且只給分數被動到的學生；超過 `LIVE_USER_HINT_MAX`（40）人就改成一個給全部學生的提示（合併）。不帶分數；學生重讀時由伺服端套用公布規則。公布／收回成績時，老師與學生都收 `grades`（同一個合併窗口裡，同一受眾不能混不同範圍）。學生的考卷頁只在考卷已結束時才因此重讀，作答中不讀。 |
| `course.changed exams` `id=考卷` | 老師；學生（考卷是開放中、結算中或已結束時） | 建立、編輯、排程、取消排程、刪除、複製考卷。草稿與「待命」只給老師；刪除、取消公開會送給刪除前看得到它的學生。學生自己的延長／補考視窗沿用既有的 `exam.window`（不另送提示）。 |
| `course.changed grades` | 老師與學生 | 儲存成績設定（權重、「學生看得到成績」）。 |

不另送給老師的成績總表提示：作業評分、考卷批改、更正都已經以上列事件（`submission.changed grade`、`assignment.changed`、`grade.changed`、`exam_grading`）到達老師的 App，成績表直接聽這些。**點名修改成績（attendance patch）屬於批次 D，由 D 送 `attendance` 範圍的提示**，成績表已經聽 `attendance`；若 D 沒送，這一項要等手動重新整理。

**App**
- **共用節流 `ChangedReader`**（`app/lib/core/realtime/changed_reader.dart`）：一個畫面一個，任何訊號呼叫 `hint()`；靜默一段時間後的第一個提示照常（0..2 秒錯開）讀取，之後 `changedReadGap`（10 秒，伺服端對應 `LIVE_CHANGED_READ_GAP_MS`）內不論來多少提示，只在窗口結束時補**一次**讀取。長時間批改時每個開著的畫面約每分鐘至多 6 次讀取，不是每筆一次。
- **批改頁**：`grade.changed` 的列用 `mergeGrades`（純函式）就地套用：只有 `grade_rev` 較新**且該列不是正在編輯**（輸入的分數與已儲存的不同，群組批改的草稿也算）才套用；舊的或相同 rev（自己的回音）不動；不換位置、不動作答內容。正在編輯的列**保留輸入與舊 `grade_rev`**（儲存時仍會遇到伺服器 409，走既有的衝突重載），並在該列顯示「有人剛把這題改為 N，你的修改尚未儲存」與「改用對方的分數」。`exam_grading` 提示則讀一次目前的列（不呼叫 `_loadRows`，它會清掉正在輸入的內容）並以同一個合併套用。每批一次朗讀與一行 live region，不重排。自己儲存進行中的回音略過。
- **統計、更正、考試列表、成績表、學生的成績卡與考卷**：各自把提示／事件接到 `ChangedReader` 或 `listenCourseChanged`；成績表用 `StatsController.refreshQuietly`（讀完才換，不閃空白）。學生的考卷頁與「我的更正」只聽 `grades`（`id` 為空或本考卷），不聽別人的分數。
- 提示合併時 `id` 會被拿掉：畫面把空 `id` 當成「任何一筆」。

**成本（1,000 人課程、300 份文字題答案）**
- 逐筆批改（PATCH）：每筆 1 次 `contentEvent`；老師端每筆 1 個小事件（逐筆受 `grade` 120 次／分限流）；公布後每位被批改的學生 1 則提示。老師 App 的重讀被 `ChangedReader` 限制在每 10 秒 1 次。
- 整批批改（`grades:bulk`，每批 ≤ `gradesBulkMax` 列）：每批 1 次呼叫、老師端 1 則提示（連續多批由 DO 合併為首尾 2 則）；公布後至多 40 個學生 target，超過就是 1 個 `students` 提示。
- 更正：1 次呼叫；考卷已公布時，被更正的學生各 1 則提示。改文字題答案：1 次呼叫；考卷已公布且有重新計分時，全部學生 1 則提示。
- 沒有新增儲存、alarm 或輪詢。

**限制**：成績表開著但在背景分頁時仍會讀（每 10 秒至多一次）；統計頁被批改頁蓋住時也會讀；更正頁只重讀紀錄，不動表單與預覽（過期的預覽由伺服器 409 擋）；`grade.changed` 不帶批改者姓名（只有 id）。

<!-- batch D begin -->
### 9.4.6 點名、活動、匯出、課程設定與其餘畫面（batch D）

同一個通用提示 `course.changed`（9.4.3），再接上其餘「需要手動重新整理」的畫面。**全部只送提示，不帶內容**；畫面開著才重讀，沒開就沒有 listener、也沒有讀取。新增三個範圍：`slides`、`alerts`、`stats`（伺服器 `COURSE_CHANGED_SCOPES` 與 App `courseChangedScopes` 同步，有測試）。

| 範圍 | 誰寫入（commit 之後一次 `notifyCourseChanged`） | 受眾 | 重讀的畫面 |
|---|---|---|---|
| `attendance` | 新增、修改、刪除點名單；新增、修改、刪除排程 | 老師＋學生（修改排程的 `auto_open` 只送老師） | 點名主控台的歷史列表、排程頁、（學生）我的出缺席 |
| `attendance` | 老師改一筆紀錄（`patchRecord`，進行中或已結束） | 老師，加上那位學生自己（`user:<id>`），**同一次呼叫** | 紀錄頁、出缺席總表、我的出缺席 |
| `activities` | 建立、修改、刪除活動（考卷 `exam` 不送，屬考卷畫面）；題庫匯入；新增、改名、刪除資料夾 | 老師 | 題庫（活動列表）與資料夾 |
| `exports` | 匯出工作完成或失敗（`processExport`，佇列消費者） | **只有申請人**（`user:<id>`） | 匯出頁與活動結果匯出對話框 |
| `settings` | 課程名稱／說明／可見性、上課時間、節次表 | 老師＋學生 | 課程設定頁 |
| `settings` | 加入碼重設、停用 | 老師 | 課程設定頁 |
| `slides` | 簡報所有頁面上傳完成（可用）、刪除 | 老師 | 簡報頁 |
| `alerts` | 處理或關懷預警、早期預警的確認／忽略、夜間檢查新增或清除預警 | 老師 | 預警列表、早期預警頁 |
| `stats` | 已結束的點名單被刪除、補登已結束點名單的紀錄、手動點名單建立、刪除已結束的活動 | 老師 | 統計分頁（摘要、學生、章節） |

**不是每個寫入都送**（誠實列出）：學生簽到不送（主控台已由 DO 的即時計數更新，1,000 人簽到不該再加 1,000 個提示）；DO 自己結束點名／活動時的 `stats_rev` 變動、名冊與成績造成的 `stats_rev` 變動（B、C 批各自的範圍）不送 `stats`，統計分頁在下次開啟或重新整理時讀到。

**不覆蓋正在編輯的表單**：上課時間卡片有未儲存的修改時，別人的更新不套用；卡片顯示「上課時間已被他人更新。直接儲存會蓋掉對方的修改」（live region），並提供「載入最新並放棄我的修改」。沒有修改時直接換成新的內容、不顯示提醒。

**客戶端最短間隔**（`listenCourseChanged(..., minInterval:)`）：同一個畫面同一範圍的兩次重讀至少相隔這麼久；間隔內的提示只保留一個，時間到時補讀一次（最後的提示不會丟）。出缺席總表 10 秒（`attendanceSummaryMinInterval`）、統計分頁 30 秒（`statsMinInterval`）。計時器是 App 端的 `Timer`，不在 DO。

**匯出不再輪詢**：`exportPollInterval`（3 秒）移除；匯出頁與活動結果匯出對話框在有工作進行中時只留一個 60 秒的保險重讀（`exportSafetyPoll`，提示遺失時用），收到 `exports` 提示立刻讀（0–2 秒隨機錯開）。工作結束後沒有任何計時器。

**無障礙**：被別人改動的清單（點名單、排程、題庫）重讀後以 `SemanticsService.sendAnnouncement` 讀出「清單已更新」（`liveListUpdated`），不在手指下重排；有狀態文字的畫面（匯出、課程設定）直接換內容。

**首頁（`UserLive`）**：新增 `friendsChanged()`，在好友邀請送出（對方）、被接受（對方）、被撤回或拒絕（對方）時由好友服務對**另一位**使用者的 `UserLive` 呼叫一次，該使用者有開首頁時收到沒有內容的 `friends.changed` 框，App 讓好友名單（`friendsProvider`）重讀一次（隨機錯開 0–3 秒；沒人看這份名單就只是丟掉快取）。沒開首頁就什麼都不做。限制：首頁的連線只在首頁畫面存在時才有，所以好友頁開著但首頁不在時收不到；要涵蓋它需要把首頁連線提到整個 App 層級，這是另一個決定。

**沒有做的**：首頁「待批改」（`todo` 的批改數）不即時更新。每份繳交都要重算一次老師的待批改數，等於每次寫入多一個收件人查詢，超過 9.4.2 的成本守則；它仍在下次讀 `GET /me/home` 時更新。課程列表（`coursesProvider`）的成員／封存變更沿用既有的 `course.archived`，名冊相關屬 B 批。

**成本**：全部沿用 9.4.3：每次寫入 1 次 `contentEvent` RPC（一筆紀錄修改對老師與學生是同一次呼叫、兩個 targets），1.5 秒合併。匯出完成 = 1 次 RPC 給 1 個人。好友 = 1 次 `UserLive` 請求給對方。沒有新增儲存、alarm、輪詢；匯出輪詢移除後，一個等待中的匯出每分鐘最多 1 次讀取（原本每 3 秒 1 次，約 20 倍）。
<!-- batch D end -->

## 10. 即時互動設計（CourseLive DO）

### 10.1 DO 切分（A-02，已決定）

- **每門課一個 DO**：`env.COURSE_LIVE.idFromName("course:" + courseId)`。
- 「一堂課」以 `class_sessions` 表示，是 DO 內的資料，不是另一個 DO。理由：
  1. 排程點名（T-ATT-09）、題組／考卷可能跨越下課時間仍開放，需要穩定的歸屬。
  2. 學生只需知道課程 ID 就能連線，不必先查「今天是哪個 session」。
  3. 一門課同時在線人數 ≤ 修課人數（政策值上限 500），單一 DO 足以負荷（見 10.9）。
  4. hibernation 下閒置 DO 不計費，課程數多不增加成本。
- 課程同時只能有一個 `open` 的點名單（A-10），可以有多個 `open` 的活動（例如考卷與一題快問快答並存）。

### 10.2 Worker ↔ DO 介面（RPC）

```ts
// 示意：services/live/liveClient.ts 只做封裝，不含邏輯
interface CourseLiveRpc {
  openActivity(input: OpenActivityInput): Promise<LiveActivityState>;          // 首次開放或 closed 後再次開放（10.3.7）
  closeActivity(activityId: string, actor: Actor, reason: CloseReason): Promise<SettleState>; // 冪等
  updateActivity(activityId: string, patch: LivePatch, actor: Actor): Promise<LiveActivityState>;
  submitAnswer(input: { actor: Actor; activityId: string; itemId: string; answer: Answer; idemKey: string; bodyHash: string }): Promise<SubmitResult>;
  readActivity(input: { activityId: string; runNo: number; view: 'stats' | 'responses' | 'mine'; actor: Actor; cursor?: string }): Promise<LiveRead>;
  openAttendance(input: OpenAttendanceInput): Promise<void>;
  closeAttendance(attendanceId: string, actor: Actor, reason: CloseReason): Promise<SettleState>;  // 冪等
  checkIn(input: { actor: Actor; attendanceId: string; geo?: Geo; code?: string; deviceId: string; idemKey: string; bodyHash: string }): Promise<CheckInResult>;
  overrideAttendance(input: OverrideInput): Promise<void>;
  readAttendance(input: { attendanceId: string; actor: Actor; cursor?: string }): Promise<LiveRead>;
  endClassSession(classSessionId: string, actor: Actor): Promise<void>;       // 觸發 session_end（10.3.2）
  teardown(reason: 'course_deleted'): Promise<void>;                           // 關閉全部 live 單位並 kick 4010
  settle(unitId?: string): Promise<SettleReport>;                              // sweeper 補推：重新評估狀態機，不改變判定規則
  draw(input: DrawInput): Promise<DrawResult>;
  rosterChanged(version: number): Promise<void>;   // 名單異動通知
  kick(userId: string, code: 4003 | 4010): Promise<void>;
  acceptWebSocket(req: Request, actor: Actor): Promise<Response>;
}
```

- Worker 已完成：身分驗證、課程角色、zod、限流、body 大小。DO 只檢查「狀態相關」的條件（是否開放、是否逾時、是否已作答、是否允許修改）。
- `Actor` 由 Worker 組出（`user_id`、`course_role`、`group_id`），DO 不信任任何用戶端傳入的身分欄位。
- 寫入路徑（`submitAnswer`、`checkIn`）**不讀 D1 狀態**，一律交給 DO 判定；D1 `status` 只用於讀取路由（10.6）。
- `LiveRead` 帶 `source: "live"` 與 DO 端的 `phase`；若 DO 已清除該單位（`closed` 且超過 `purge_after`）回 `{gone: true}`，API 改讀 D1。

### 10.3 寫入策略：開放期間只存 DO、結束後轉存 D1（A-03，已決定）

#### 10.3.1 決策與理由

**決定**：活動開放期間，作答（及交卷列）**只**寫入 CourseLive DO 的 SQLite storage；每筆在 `transactionSync` 內提交後才回應用戶端，因此回應前已耐久。開放期間**不做任何週期性或批次的 D1 寫入**。活動結束後，DO 依 10.3.2～10.3.6 的嚴格流程把全部資料轉存 D1，驗證筆數後才把 D1 狀態標為 `closed`，之後 D1 是唯一資料來源。點名單採同一模型（10.3.8）。

| 考量 | 同步寫 D1 | 開放期間只存 DO、結束轉存（採用） |
|---|---|---|
| 300 人在倒數最後 5 秒送出 | 每筆一次 D1 寫入（跨網路，數十 ms），單一主庫寫入序列化，尾端延遲高 | 每筆只寫 DO 本機 SQLite，毫秒級；D1 在尖峰期間零寫入 |
| 唯一性與覆蓋判定 | 需條件式 upsert，競態靠 D1 | DO 單執行緒，天然序列化，無競態 |
| 即時統計 | 需再查 D1 或另行維護計數 | DO 內計數直接推送 |
| 耐久性 | D1 寫入即耐久 | DO storage 寫入即耐久（回應前已提交），不因驅逐或重啟遺失 |
| 一致性 | 立即可查 | 結算完成前 D1 沒有本次資料；所有讀取改由 DO 回答（10.6），D1 狀態 `closed` 時保證完整 |
| D1 負載 | 開放期間持續寫入 | 只在結束時一次分批寫入（可加抖動錯開，10.9） |

#### 10.3.2 結束觸發

| 觸發 | 偵測者 | `effective_end_at` | 適用 |
|---|---|---|---|
| 教師停止（`POST /activities/{aid}/close`、`/attendance/{atid}/close`） | API → DO `closeActivity`／`closeAttendance` | 收到請求的 DO 時間 | 全部 |
| 倒數到期（`ends_at`） | DO alarm | `ends_at` | 有設 `duration_sec` 的活動（個人計時的考卷沒有全班倒數，`ends_at` 是班級結束，22.94）；點名單的 `closes_at` |
| 閒置上限（`hard_close_at`：最後一次作答或教師操作後 `LIVE_IDLE_CLOSE`，12 小時；`close_reason = hard_cap`） | DO alarm（sweeper 備援） | `hard_close_at` | **全部活動，含不限時**。算作「動作」的：學生送出／修改答案、題組與測驗作答（含開始作答）、互評評分與設定評分對象、教師的即時控制（公布、延長、開放修改、顯示姓名、設定正解）。只開著畫面不算。延長本身也是動作，延長後的 `ends_at` 不得超過 `now + LIVE_IDLE_CLOSE`（否則 422 `live.errExtendBeyondCap`）。用意是忘了關的活動會自動結束，不是限制使用時間。點名單的上限仍為 `ATT_WINDOW_MAX` |
| 課堂結束（`POST /class-sessions/current/end`，或課堂開始滿 12 小時由 sweeper 結束） | DO `endClassSession` | 呼叫時間 | 該課堂中 `question`、`quick` 類活動（含不限時）；`set`／`exam`／`peer` 可跨課堂，只受教師停止、倒數與閒置上限約束 |
| 課程刪除（T-CRS-05） | DO `teardown` | 呼叫時間 | 全部 live 單位；結算照常完成（軟刪除保留資料），之後 kick 4010 |
| 活動刪除、清除紀錄（T-LIVE-13） | — | — | 不是觸發：`open` 時 409，需先停止；`closing`～`flush_failed` 時先記下要求，結算驗證完成（`closed`）後立即執行，失敗則退避重試。還沒執行完之前不能再次開放：開放（含補考）時先完成它並回 409 `live.errSettling`，所以絕不會套用到下一輪 |

**不限時活動的規則**：一定會在「教師停止、課堂結束（僅 question／quick）、閒置上限」三者最早者結束；閒置上限保證忘了關的活動在最後一次作答或教師操作 12 小時後結束。WebSocket 全部斷線、教師離線都不是結束條件，也不算動作。

#### 10.3.3 狀態機摘要（完整圖見 11.1）

```
open ──觸發──▶ closing ──(effective_end_at + LIVE_SUBMIT_GRACE_MS)──▶ flushing ──驗證通過──▶ closed
                                                                        │   ▲
                                              連續失敗 LIVE_FLUSH_FAILED_AFTER │   │ 之後任一次重試成功
                                                                        ▼   │
                                                                     flush_failed（持續退避重試）
```

- **closing**：DO 記錄 `effective_end_at`、`close_reason`，推送 `activity.closed`，排 alarm 於 `effective_end_at + LIVE_SUBMIT_GRACE_MS`。此期間只接受「DO 收到時間 ≤ `effective_end_at + LIVE_SUBMIT_GRACE_MS`」的送出（吸收網路延遲的在途請求）；超過即 `live.errTimeUp`（倒數到期）或 `live.errClosed`（其他觸發）。
- **flushing**：寬限結束時**封存**：計算並保存 `sealed_count`（作答數、交卷數）與 `sealed_rev_sum`；之後任何送出都回 `live.errClosed`，資料集不再變動。等待 `0～LIVE_FLUSH_JITTER_MS` 隨機抖動後開始轉存（10.3.4）。
- **flush_failed**：轉存自封存起超過 `LIVE_FLUSH_FAILED_AFTER` 仍未完成；只是告警狀態，重試不停止，資料仍由 DO 提供讀取。
- **closed**：D1 驗證通過（10.3.5）；DO 推送 `activity.settled`，本地副本保留到 `purge_after` 後清除。
- 每次轉移都由 DO 寫回 D1 `status`（經 status outbox，10.3.6）；`closed` 的寫回就是驗證語句本身。

#### 10.3.4 轉存（flush）演算法

每次 alarm 處理一個「回合」，避免單次呼叫過長：

1. 取 `phase ∈ {flushing, flush_failed}` 且 `next_retry_at ≤ now` 的單位。
2. 依 `flush_step` 順序處理：活動為 `submissions` → `responses`（外鍵順序）；點名單為 `records`。
3. 讀 `lseq > flush_cursor ORDER BY lseq`，切成 chunk：每 chunk ≤ `LIVE_FLUSH_CHUNK_ROWS`（200 列）且序列化後 ≤ `LIVE_FLUSH_CHUNK_BYTES`（256 KB）。
4. 每個 chunk **一個語句、固定 3 個綁定參數**（`json_each` inList 技巧，承襲；不受 D1 每語句 100 個綁定參數限制，SQL 文字也遠小於 100 KB 上限），以 upsert 冪等寫入（實作為 drizzle `db.insert(t).select(sql\`…json_each…\`).onConflictDoUpdate({ setWhere })`，產生的語句等同下例）：
   ```sql
   INSERT INTO responses (id, submission_id, activity_id, item_id, run_no, respondent_key, user_id, group_id,
                          answer_json, is_correct, submitted_at, rev)
   SELECT j.value->>'id', j.value->>'sid', ?1, j.value->>'item', ?2, j.value->>'rk', j.value->>'uid', j.value->>'gid',
          j.value->>'ans', j.value->>'ok', j.value->>'at', j.value->>'rev'
   FROM json_each(?3) AS j WHERE true          -- WHERE true：SQLite 對 INSERT…SELECT…ON CONFLICT 的語法要求
   ON CONFLICT (item_id, run_no, respondent_key) DO UPDATE SET
     answer_json = excluded.answer_json, is_correct = excluded.is_correct,
     submitted_at = excluded.submitted_at, rev = excluded.rev,
     score = NULL, graded_by = NULL, graded_at = NULL   -- 答案變了，舊的人工批改作廢（只發生在再次開放後修改）
   WHERE excluded.rev > responses.rev;
   ```
   `submissions` 以 `ux_sub (activity_id, run_no, respondent_key)`、`attendance_records` 以主鍵 `(attendance_id, user_id)` 為衝突鍵，同樣 `WHERE excluded.rev > <table>.rev`。id 由 DO 產生並保存，重跑時不變。
5. 一回合最多 `LIVE_FLUSH_CHUNKS_PER_TURN`（4）個 chunk 放進一個 `db.batch`（D1 batch 為交易，整批成功或失敗）。成功後在 DO storage 寫入 `flush_cursor = 該批最大 lseq`；還有剩餘 → `setAlarm(now)` 讓出執行緒後繼續；該步驟完成 → 進入下一個 `flush_step`，最後進入 `verify`。
6. **冪等性**：DO 在 D1 成功後、更新 cursor 前被驅逐 → 重跑同一 chunk，`rev` 不大於既有值所以是 no-op；部分 chunk 不可能（batch 是交易）。任何時候從頭重跑整個轉存也安全。
7. 單次 alarm 呼叫只有 1 個 batch（≤ 4 個語句）加至多 1 個驗證 batch，遠低於每次呼叫的 D1 查詢數上限。

#### 10.3.5 驗證、`closed` 旗標與清除

驗證與狀態轉移是**同一個條件式語句**，因此 D1 出現 `closed` 時資料必然完整：

```sql
-- db.batch 第 1 句：只有在 D1 筆數與 rev 總和都等於 DO 封存值時才會 changes = 1
UPDATE activities SET status = 'closed', closed_at = ?eff, flushed_at = ?now, status_changed_at = ?now,
       response_count = ?n_resp, submission_count = ?n_sub
WHERE id = ?aid AND run_no = ?run AND status IN ('flushing', 'flush_failed')
  AND (SELECT COUNT(*)              FROM responses   WHERE activity_id = ?aid AND run_no = ?run) = ?n_resp
  AND (SELECT COALESCE(SUM(rev), 0) FROM responses   WHERE activity_id = ?aid AND run_no = ?run) = ?rev_sum
  AND (SELECT COUNT(*)              FROM submissions WHERE activity_id = ?aid AND run_no = ?run) = ?n_sub;
-- 第 2 句：同一 batch，只在第 1 句生效時遞增統計版本（12.2）
UPDATE courses SET stats_rev = stats_rev + 1
WHERE id = ?cid AND EXISTS (SELECT 1 FROM activities WHERE id = ?aid AND status = 'closed' AND flushed_at = ?now);
```

**與公布、收回同時發生**：驗證語句也寫入 `revealed`、`show_names`、`allow_revise`，值是送出當下 DO 的設定。因此驗證已送出、結果未知時，`PATCH /activities/{aid}/live` 在 DO 內等它結束：寫入成功 → 活動已 `closed`，API 改走已結束的路徑直接改資料庫；寫入失敗 → DO 收下變更，由下一次驗證帶入。DO 收下變更後 API 才寫資料庫鏡像，可能晚到，所以鏡像只寫這次要求的欄位、只寫同一個 `run_no`；考卷已 `closed` 時晚到的公布不再改 `revealed`，晚到的收回照寫（兩者衝突時以不公布為準）。

- `changes = 1` → DO 標 `phase=closed`、`purge_after = now + LIVE_PURGE_AFTER`（24 小時），推送 `activity.settled`。
- `changes = 0` → 讀回 D1 列：已是 `closed` 且 `flushed_at` 有值（前一次驗證成功但 DO 未記錄就重啟）→ 視為成功；否則為不一致 → 寫 Sentry `live.flushMismatch`、`flush_cursor` 歸零從頭重跑（冪等），計入失敗次數。
- **清除（purge）**：只有 `phase=closed` 且過了 `purge_after`，DO 才刪除該單位的 `live_answers`、`live_submissions`／`live_checkins` 與相關 `idem` 列；點名以外的單位最多再等 `LIVE_PURGE_WAIT_MAX`，與同課其他單位一起清除（見 8.4）。保留 24 小時是為了涵蓋讀取路由的競態窗口（10.6）與排查；`closed` 之後 DO 副本不再被修改，也不作為再次開放的資料來源。

#### 10.3.6 重試、status outbox 與 sweeper

- **退避**：轉存或驗證失敗 → `next_retry_at = now + min(LIVE_FLUSH_BACKOFF.maxMs, 1 秒 × 2^attempts) ± 20%`（1、2、4…上限 5 分鐘），掛在 alarm 多工表（10.5）。自封存起超過 `LIVE_FLUSH_FAILED_AFTER`（5 分鐘）→ `flush_failed`、Sentry、`LIVE_METRICS` 告警、推送 `activity.settle_delayed` 給 staff；重試永不停止。
- **status outbox**：每次轉移在同一個 DO 交易內寫入 `status_outbox`（目標狀態與允許的前一狀態），再嘗試 `UPDATE … SET status=? , status_changed_at=? WHERE id=? AND status IN (<前一狀態>)`；成功、或 D1 已在目標或更後的狀態 → 刪除該筆；失敗 → 下次 alarm 重試。D1 狀態因此可能短暫落後 DO，但不會超前（`closed` 例外：它只能由驗證語句寫入）。
- **開放是同步的**：`openActivity` 先在 DO 寫入 `open`，再以條件式 UPDATE 寫 D1（`ready/scheduled/closed → open`，同時寫 `opened_at`、`ends_at`、`hard_close_at`）；D1 失敗 → DO 撤回本地 `open` 並回 503，教師可重試；成功才推送 `activity.opened`。DO 在兩步之間重啟 → 本地已是 `open`，由 outbox 補寫 D1。
- **時間驅動工作的計時器**（`durable-objects/JobAlarm.ts`）：sweeper、排程點名、排程活動不再掛每分鐘 cron，改由單例 DO 的 alarm 執行。alarm 設在下次可能有事的時間（`jobs/nextDue.ts` 一次查詢），沒有到期工作就不設 alarm（閒置時 0 請求、0 寫入、0 查詢）。alarm 觸發時先查下次到期；還沒到就只重設 alarm，到了才跑三個工作，跑完再查一次並重設。工作留下待辦（積壓、失敗、等待中的點名單）→ 一分鐘後再跑。平台對同一個 DO 一次只跑一個 alarm，因此三個工作不需 JobLock。會產生到期工作的寫入要喚醒它（只在把 alarm 提前時寫入）：CourseLive 的開放、關閉、改期限類 RPC 由 `services/live/liveClient.ts` 統一喚醒；排程、補考時段、課程刪除與封存由 `middleware/jobsWake.ts` 在路由後喚醒。執行中收到的喚醒先記在記憶體，重設時套用。`17 * * * *` cron 執行時重算一次當保險（遺失的喚醒、平台放棄重試的 alarm）；沒有事的時段最多 6 小時執行一次，喚醒失敗會記在 KV，下一個整點就補跑（22.77）。
- **Sweeper**（`jobs/liveSweeper.ts`，由 JobAlarm 在到期時執行，每次最多 `CRON_BATCH_LIMIT`）：
  1. `ix_act_unsettled`／`ix_att_unsettled`：`closing`／`flushing`／`flush_failed` 且 `status_changed_at < now − LIVE_SWEEP_STUCK_AFTER`（2 分鐘）。
  2. `ix_act_hard_cap`：`open` 且 `hard_close_at < now`（D1 的閒置期限可能落後：DO 若仍未到期，settle 回傳目前期限，sweeper 寫回 D1，之後不再重複喚醒）；以及 `open` 且 `ends_at + LIVE_SUBMIT_GRACE_MS + LIVE_SWEEP_STUCK_AFTER < now`；點名單 `open` 且 `closes_at` 同理。
  3. `class_sessions` 進行中且 `started_at` 已滿 12 小時。
  對每筆呼叫該課程 DO 的 `settle(unitId)`。**sweeper 從不自己寫活動或點名單的狀態**；DO 是唯一擁有者，`settle()` 只是讓 DO 重新評估：補觸發已到期的結束條件、重送 outbox、繼續轉存。DO 若沒有該單位的本地資料（只可能是 D1 已 `open` 但 DO 儲存遺失的異常）→ 以「再次開放」相同的 hydrate 流程（10.3.7）從 D1 收養，再照常結束與驗證，並寫 Sentry `live.orphanUnit`。

#### 10.3.7 失敗模式

| 情境 | 處理 |
|---|---|
| DO 在轉存途中被驅逐或重啟 | 狀態、`flush_cursor`、alarm 都在 DO storage；喚醒後從 cursor 續傳，chunk 重跑為 no-op |
| D1 batch 成功但 cursor 未寫入就重啟 | 重跑該 chunk，`WHERE excluded.rev > rev` 使其無效果 |
| D1 無法使用 | 開放中的送出不受影響（不碰 D1）；轉存退避重試、進入 `flush_failed` 並告警；資料留在 DO，`closed` 前絕不清除；需要讀 D1 狀態的 API 回 503 `common.errUnavailable` |
| 重複的停止請求、停止與倒數同時到期 | `closeActivity` 冪等：已在 `closing` 以後回目前狀態；DO 單執行緒，先到者決定 `effective_end_at`（取較早者）；API 若在 D1 讀到 `closed` 直接回 200 不呼叫 DO |
| 寬限後才到的送出 | `live.errTimeUp`／`live.errClosed`；前端顯示「未於時限內送出」 |
| 教師在結算中要求再次開放 | 409 `live.errSettling`（通常數秒內完成；`flush_failed` 期間也不允許，避免兩份資料來源） |
| 教師在 `closed` 後再次開放（允許） | DO 丟棄任何未清除的本地副本，從 D1 以 cursor 分頁 **hydrate** 該 `(activity, run_no)` 的 submissions／responses（沿用原 id 與 rev）→ 本地 `open`（新的 `ends_at`、`hard_close_at = now + LIVE_IDLE_CLOSE`）→ D1 條件式 `closed → open`（清 `flushed_at`）並同 batch 遞增 `stats_rev`。之後再結束時照常轉存：未修改的答案 rev 不變（不寫、保留人工批改），被修改的答案 rev 增加並清除舊批改。hydrate 與狀態翻轉之間若有批改寫入 D1，因 DO 不攜帶分數欄位而不會被覆蓋 |
| 課程刪除時仍有 live 單位 | `teardown` 以 `course_deleted` 觸發結束，結算照常完成後 kick 4010 |
| DO 儲存本身遺失（平台級故障，預期不會發生） | 未轉存的作答無法復原；sweeper 以收養流程讓 D1 狀態收斂；列為殘餘風險（R-17） |

#### 10.3.8 點名單：同一模型

點名單沿用 DO 優先、結束轉存的模型，沒有理由例外：簽到尖峰（300 人 30 秒）同樣受益於不寫 D1，且開放期間的教師覆寫本來就必須經 DO（單一寫入者）。差異：

- 建立點名單時在 D1 為全班插入 `absent`（`rev=0`）；DO 只保存有簽到或覆寫的人（`rev ≥ 1`），轉存只有 `records` 一步，`rev ≥ 1` 的列一定蓋過預設列。
- 驗證語句比對 `COUNT(*) … WHERE attendance_id=? AND rev >= 1` 與 `SUM(rev)`，並寫入 `record_count`、`flushed_at`。
- 結束觸發：教師停止、`closes_at` 到期（`closes_at ≤ opened_at + ATT_WINDOW_MAX_MIN`，即硬上限）、課程刪除；不受課堂結束影響。
- `closing`～`flush_failed` 期間覆寫回 409 `attendance.errSettling`；`closed` 後覆寫、請假、GPS 確認直接寫 D1 並遞增 `stats_rev`。點名單不支援再次開放（11.2）。
- 人工點名（T-ATT-02）建立即為 `closed`（`flushed_at = created_at`，不經 DO）。

### 10.4 作答接受規則（DO 內，純函式 `policies/acceptAnswer.ts`）

```
1. 活動不存在，或 phase ∉ {open, closing}  → live.errClosed
2. server_now > ends_at + LIVE_SUBMIT_GRACE_MS（1500 ms，吸收網路延遲） → live.errTimeUp
   phase = closing 且 server_now > effective_end_at + LIVE_SUBMIT_GRACE_MS → live.errClosed（倒數觸發時為 errTimeUp）
3. 同一把 key 已被接受過（這一題的第一次作答在 live_answers.request_json，其餘在 idem）：
     body_hash 相同 → 回存下的結果（Idempotent-Replayed）
     body_hash 不同 → common.errIdempotencyMismatch
4. 分組題：actor 在 activity_group_snapshots 中的組（D-14），respondent_key = g:<group>；不在快照中 → live.errNoGroup
5. 已有作答且 allow_revise=0（考卷一律視為 0，22.94） → live.errAlreadyAnswered
6. 驗證答案形狀（選項屬於該 item、多選數量、字數 ≤ max_chars D-02、require_image 時需 file_id 且檔案已 committed 並屬於本人）
7. 計算 is_correct（有正解才算）；在同一個 transactionSync 內寫 live_submissions、live_answers（含 request_json；修改答案另寫 idem）（提交後才回應）；更新計數；排 stats 推送。不排任何 D1 寫入
```

- 計時以 DO 的 `Date.now()` 為準（C-SYS-03）。用戶端倒數只是顯示。
- 寬限 1.5 秒只用於「伺服器收到時間」，不延長顯示倒數。考卷由教師手動結束（或課堂結束）時沒有倒數可預告，寬限改為 `EXAM_STOP_GRACE_MS`（5 秒）；只結束班級時段而仍有人延長作答時，班級學生也適用。

### 10.5 倒數與排程（alarm 多工）

DO 只有一個 alarm。`alarms.ts` 維護一張「下一批到期事件」表（活動 `ends_at`、`hard_close_at`、closing 寬限結束、轉存回合與退避重試、status outbox 重送、`purge_after`、點名 `closes_at`、事件 ring buffer 清理、連線壽命檢查），每次設定 alarm 為最早者；alarm 觸發後處理所有已到期項目再重設。到期表本身存在 DO storage，重啟後由 `live_units` 重建。

- 倒數結束：自動以 `timer` 觸發結束（T-LIVE-03，10.3.2）；閒置上限以 `hard_cap` 觸發。
- 點名時窗：`on_time_until = opened_at + on_time_min`；`closes_at = on_time_until + late_min`（D-09）；`record_late=0` 時沒有遲到，`on_time_until` 回 `closes_at`；到 `closes_at` 自動關閉（T-ATT-03）。
- 排程點名（T-ATT-09）：DO 可能尚未存在，所以由 **cron 每分鐘**掃描 `ix_att_due`，以 JobLock 互斥，只處理 `auto_open=1` 排程的到期點名單（選用，見 22.17），經 DO `openAttendance` 做條件式 UPDATE（`scheduled → open`）。同課程有進行中點名單、或有更早到期的點名單者在 SQL 就排除，不佔批次名額；每次最多 `ATT_SCHEDULE_BATCH_LIMIT` 張、`ATT_SCHEDULE_OPEN_CONCURRENCY` 張並行開啟。時窗自 `min(實際開放, scheduled_open_at + ATT_SCHEDULE_LAG_GRACE)` 起算：一般 cron 延遲不縮短時窗，等待後遲開則保留教師設定的截止時間（最多順延寬限）。

### 10.6 讀取路由

API 層每次讀取都已為授權載入 `activities`（或 `attendance_sessions`）列，以其 `status` 與 `run_no` 決定來源：

| D1 `status` | 統計（T-LIVE-04/05） | 作答清單（T-LIVE-06/10）、教師逐生檢視 | 我的作答（S-LIVE-05） | 點名紀錄（T-ATT-02） |
|---|---|---|---|---|
| `open`、`closing`、`flushing`、`flush_failed` | DO RPC `readActivity(view='stats')`（WS 亦推送） | DO RPC `readActivity(view='responses')` | DO RPC `readActivity(view='mine')` | DO RPC `readAttendance`（DO 紀錄合併 D1 名單與預設 absent） |
| `closed` | D1 聚合（Edge 快取，12.2） | D1 | D1 | D1 |
| `draft`、`ready`、`scheduled` | 空結果 | 空結果 | 空結果 | — |

**競態窗口**

- D1 `status` 由 DO 在轉移時寫回（10.3.6），可能短暫落後 DO，但 `closed` 只在 D1 資料驗證完整後才會出現（10.3.5）。
- API 讀到 `flushing`、DO 隨即完成 `closed`：DO 在 `purge_after`（24 小時，點名以外最多 30 小時）前仍保有完整副本並照常回答。
- API 讀到 `closed`：D1 已完整，直接讀 D1。
- API 讀到 `open`／`closing` 但 DO 已清除該單位（只可能在 D1 寫回嚴重落後 24 小時以上）：DO 回 `{gone: true}`，API 改讀 D1，並寫 Sentry `live.statusLag`。
- API 讀到 `ready` 但 DO 正在開放（開放是先 DO 後 D1，10.3.6）：回空結果，數百毫秒內 D1 即為 `open`；前端以 WS `activity.opened` 為準重新查詢。
- 讀取路由只影響讀；送出永遠由 DO 判定，不依賴 D1 狀態。
- 課程層統計（T-GRD-01～04、S-GRD-01）**只納入 `closed` 的活動與點名單**；進行中或結算中的單位顯示為「進行中，結束後計入」。因此統計只讀 D1，快取版本只需在 `closed` 與 D1 修改時遞增。

DO 回答時附 `source: "live"` 與 `phase`，方便除錯。

### 10.7 統計推送節流

- 每筆作答只更新 DO 記憶體計數並標記 dirty；`LIVE_STATS_THROTTLE_MS`（500 ms）內最多推一次 `stats.update`。
- 作答期間的 `stats.update` 由記憶體計時器推送，不寫入 `events`（`seq` 為 0）；公布答案與結束時的統計由 alarm 推送並寫入。以重播方式重連時補送目前的統計。
- 推送對象：staff（console／projector）。學生只在 `revealed=1` 後收到分布。
- 記名題才帶 `answered_user_ids`；匿名題只帶計數（D-05）。投影模式在 `show_names=0` 時不帶姓名（D-21）。
- hibernation 喚醒後記憶體計數會遺失：喚醒時以 `SELECT item_id, answer_json FROM live_answers WHERE activity_id=?` 重建（300 列，< 5 ms）。

### 10.8 斷線重連與狀態恢復

**伺服器端**

- 使用 `ctx.acceptWebSocket(ws, tags)`（hibernation API）；tags 為 `role:staff` / `role:student`、`user:<id>`，推送時以 `getWebSockets(tag)` 篩選。
- 連線身分存於 `ws.serializeAttachment({user_id, course_role, device_id, connected_at, expires_at})`，喚醒後以 `deserializeAttachment` 取回。
- `setWebSocketAutoResponse("ping" → "pong")`：心跳不喚醒 DO。
- 連線壽命 `LIVE_CONN_MAX_AGE`（2 小時）到期以 4001 關閉，強迫重新取 ticket（因此停權、退選最晚 2 小時生效；`kick()` 可立即生效）。
- 每人在同一門課（CourseLive）與自己的首頁頻道（UserLive）最多 `LIVE_CONN_PER_USER`（5）條連線；第 6 條連上時，最舊的一條以 4009 關閉（App 不會自動重連，使用者回到該頁時才連），所以斷網重連不會被擋，單一帳號也堆不了連線。
- 同一 `user_id + device_id` 的新連線以 4009 關閉舊連線。`hello.device_id` 是每次開啟 App（每個瀏覽器分頁）各自的代號，不是裝置代號：同一瀏覽器的主控台與投影、或開了兩次的考卷都要能同時連線。
- `events` ring buffer 保留最近 `LIVE_EVENT_BUFFER`（200）則；分廣播與個人兩個 ring，滿了就覆寫最舊的一列。
- 連線接受後、`hello` 答覆完成前，不送任何有 `seq` 的事件（`attachment.waiting`）：否則用戶端會把它當成最新進度，漏掉的事件不再補送。這段期間的事件由 `hello` 的補送或 snapshot 帶到；`seq` 為 0 的訊框照送。`hello` 答覆失敗時以 1011 關閉，由用戶端重連。
- 用戶端訊息超過 2048（字元或位元組）不解析，回 `error` `live.errBadMessage`（首頁頻道同樣的上限，直接忽略）。

**用戶端（Flutter `LiveSocket`）**

```
connect → 送 hello{last_seq}
  ├─ DO：last_seq 在 buffer 範圍內 → 依序補送遺漏事件（帶 `replay: true`，不用來校正時鐘）
  └─ DO：超出範圍或 DO 重啟（buffer 起點 > last_seq） → 送 snapshot
斷線 → 退避：App 為 2s、4s、8s… 上限 30s，全範圍隨機、最短 1s，連續 8 次後等回到前景或手動重連（§22.78）
只在介面活躍時重撥：畫面可見（App 前景／分頁可見）、有網路、10 分鐘內有操作；否則這次重連「欠著」，等使用者回來（可見、恢復網路、視窗取得焦點、閒置後第一次操作）才在 0～3s 內隨機重撥
連線需穩定 30s 才把失敗次數歸零（開了馬上斷的連線不會每秒重試）
心跳：每 25s 送 `ping`（DO 以 setWebSocketAutoResponse 回 `pong`），8s 內沒有任何訊框視為斷線；使用者回來時以 5s 期限立即探測一次
4001 → 在 0～3s 內隨機時間重新 POST ticket 再連（伺服器端連線壽命另扣 0～10 分鐘隨機值，同時連上的整班不會同時到期）；4003/4010 → 停止並導頁
連續 3 次失敗 → UI 顯示「即時連線中斷，正在重新連線…」橫幅（無按鈕，不寫更新間隔）
有限次數的 REST 後援：連續 3 次失敗後讀一次 GET /courses/{cid}/live，之後間隔 5s、15s、30s、60s 各一次，共 5 次就停（只在介面活躍時；不固定間隔一直輪詢）
次數用完（WS 連續 8 次失敗而停止、輪詢也用完）→ 橫幅改為「即時連線中斷」並顯示「重試」按鈕：WS 與輪詢都重新給一輪次數
重連後以 hello{last_seq} 補送或 snapshot 補齊，輪詢次數歸零
```

- 收到 seq 不連續（例如 1040 後直接 1043）→ 送 `hello{last_seq:1040}` 要求補送。
- 作答送出與 WS 無關：即使 WS 斷線，REST 送出仍有效；送出逾時則以**同一個 Idempotency-Key**重試，保證不重複。

**DO 重啟／搬遷**：所有狀態都在 DO storage，重啟後從 `live_units`、`live_answers`、`events` 恢復（轉存進度見 10.3.7）；用戶端 WS 斷線後重連即收到 snapshot。

### 10.9 規模估算（300 人同時作答）

假設：一門課 300 名學生全部在線，教師開放單選題，限時 60 秒，大部分學生在最後 10 秒送出。數字為設計估算，M3 以壓測（17.4）確認。

**開放期間**

| 項目 | 估算 | 是否可負荷 |
|---|---|---|
| WebSocket 連線 | 300 學生 + 2 staff（console、projector）≈ 302 | 單一 DO 可承受數千條 hibernation 連線 |
| 尖峰送出 | 300 筆 / 10 秒 ≈ 30 rps，最壞 300 筆 / 2 秒 ≈ 150 rps | DO 單執行緒處理一筆約 1～3 ms（一個 `transactionSync`：submission、answer 2 列＋計數），上限約 300～1000 rps |
| DO storage 寫入 | 每筆 3 列 ≈ 900 列 | 遠低於限制；寫入在 DO 本機 SQLite |
| D1 寫入 | **0**（開放期間不寫 D1） | 尖峰與 D1 完全脫鉤 |
| 推送 | stats 每 500 ms 一次，只推 staff：每秒 4 則 | 極低 |
| 公布正解後推送 | 一次 302 則 | 可忽略 |
| 活動開放推送 | `activity.opened` 302 則（約 1～2 KB/則） | < 1 MB，數百 ms 內送完 |
| 全域限流 | 300 人同一 NAT IP，30～150 rps 寫入 | 作答、簽到都帶 access token，第 1 層以 per user 計（寫 300/60s per user），不受共用 IP 影響；第 2 層 `ANSWER_SUBMIT_LIMIT`／`CHECKIN_LIMIT` 亦為 per user。注意：Cloudflare WAF 的路徑豁免只作用在 Edge 的 WAF 速率規則，**對 Worker 內的 `apiThrottle` 無效**，所以 per IP 問題必須在 Worker 內解決（見風險 R-01） |

**結束時的轉存尖峰**

| 情境 | 列數 | D1 語句數（chunk 200 列） | 估算時間 |
|---|---|---|---|
| 單題 300 人 | 300 submissions＋300 responses | 4 個 upsert（1 個 batch）＋1 個驗證 batch | 一個 alarm 回合，約 100～300 ms |
| 計分考卷 300 人 × 50 題 | 300＋15,000 | 2＋75 個 upsert，每回合 4 個 → 約 20 回合＋驗證 | 約 2～6 秒（每回合約 50～200 ms，回合間讓出） |
| 點名 300 人 | ≤ 300 records | 2 個 upsert＋驗證 | < 300 ms |
| 下課整點 20 門課同時結束單題 | 20 × 600 = 12,000 | 80 個 upsert，分散在 20 個 DO | 各 DO 以 `0～LIVE_FLUSH_JITTER_MS`（3 秒）抖動錯開；D1 寫入是單一主庫序列化，最壞約數秒內完成，期間其他課程的 D1 查詢延遲可能上升數十至數百 ms |

- 轉存期間讀取改由 DO 回答（10.6），所以抖動與退避不會讓使用者看到不完整的結果，只延後「改讀 D1」的時間。
- 驗證語句的子查詢走 `ix_resp_activity (activity_id, run_no, item_id)` 與 `ux_sub` 索引，15,000 列的 COUNT／SUM 為毫秒級。
- 列數上限：`ITEMS_PER_ACTIVITY_MAX`（100）× `ROSTER_MAX`（500）＝ 50,000 列，約 250 個 chunk、63 回合；仍在單一 DO 與 D1 可承受範圍，若壓測顯示 D1 尾延遲過高，調小 `LIVE_FLUSH_CHUNKS_PER_TURN` 或加大抖動（R-04）。

**驗收標準**（loadtest，見 17.4）：300 個虛擬學生、10 秒內全部送出；送出 p95 < 400 ms、p99 < 1 s；零遺失（結算後 D1 `response_count` = 300 且 `status='closed'`）；staff 收到最終計數延遲 < 1.5 s；倒數結束到 `activity.settled` < 5 秒（單題）。

### 10.10 抽點（T-INT-01、T-INT-02）

- DO 以 `crypto.getRandomValues` 從名單（全班／預設分組／已作答者）不重複抽 N 位，推送 `draw.result`。動畫在前端進行，結果在 DO 產生（教師端與學生端看到同一結果）。
- 抽點紀錄不寫 D1（原始資料無查詢需求）；只寫 audit。

### 10.11 動態點名碼（A-04，技術需求，預設關閉）

> `01-feature-list.md` 記載原系統「無驗證碼、無 QR」（T-ATT 規則；D-03、D-05 相關）。此機制是依技術決策提供的防代簽選項，點名單 `code_required` 預設 0（老師的選擇會被記住，見 11.2）。

```
STEP   = ATT_CODE_STEP（10 秒）
step   = floor(server_now_ms / STEP)
key    = HKDF(SECRET_KEY, info="unicou/v1/attend-code")         // 與 JWT 金鑰分離
mac    = HMAC-SHA256(key, "<attendance_id>:<step>")
code   = (uint32(mac[0..4]) mod 1_000_000) 補零成 6 位
驗證   = 常數時間比對 step-1、step、step+1 三組，但只收：
         step；step-1 只在換碼後 ATT_CODE_GRACE_MS（5 秒）內；step+1 只在換碼前 ATT_CODE_LEAD_MS（1 秒）內
         → 一組碼最多約 16 秒有效（10 秒顯示 + 5 秒寬限 + 1 秒提前）
```

- **不儲存、不經 DO**：碼是無狀態 HMAC。CourseLive DO 不推送點名碼、不為換碼排鬧鐘，也不寫任何列。
- **投影端一次拿一批**：`GET /attendance/{id}/code`（staff，30/min，`Cache-Control: private, no-store`）回 `{server_now, step_ms, grace_ms, codes: [{code, starts_at, ends_at}]}`。`codes` 是目前這組加接下來共 `ATT_CODE_BATCH`（6）組（點名截止 `closes_at` 之後開始的時段不給）。投影頁以 `server_now` 與往返時間中點估算時鐘差，到 `starts_at` 自己換碼，剩不到 15 秒（或最後一組）才再拿下一批。網路延遲因此不會讓畫面慢一拍。
- **成本**：換碼 0 次 DO 請求、0 列寫入；一張開 10 分鐘的點名單，投影端約 10～12 次 Worker 請求、各 1～2 列 D1 讀取。學生簽到成本不變。
- 錯誤嘗試以 outcomeLimit 計（每人 10 次／10 分鐘），防暴力猜碼（同時最多 2 組有效 × 10 次 ÷ 10⁶ ≈ 2×10⁻⁵）。
- **能擋的**：截圖或數字轉傳要在約 10 秒內被用掉；批次裡後面的碼在時段開始前（扣 1 秒提前）無效，所以批次外洩也無法預先發出；每位學生只能簽一次。**擋不住的**：視訊或螢幕分享即時轉播，要靠 GPS 模式或之後的上課中抽點。

### 10.12 GPS 判定（D-03）

- 開放 GPS 點名時，教師端上傳自身座標與精度作為圓心（`center_*`）；半徑 `radius_m` 預設 100 公尺（`ATT_GPS_RADIUS_M`，D-03 已決定），教師可在建立或開放每一張點名單時調整，範圍 `ATT_GPS_RADIUS_MIN_M`～`ATT_GPS_RADIUS_MAX_M`（50～500 公尺，建議值），超出回 422 `attendance.errRadiusRange`；開放後半徑固定，避免同一張點名單前後判定標準不一。
- 學生簽到上傳 `lat, lng, accuracy_m`；未授權定位 → 前端阻擋，後端缺座標回 400 `attendance.errLocationRequired`（S-ATT-02）。
- 排程點名（T-ATT-09）的每張點名單繼承 `attendance_schedules.radius_m`。
- 伺服器以 Haversine 計算 `distance_m`：
  - `distance_m ≤ radius_m` → `gps_flag = none`
  - `distance_m > radius_m` → 仍簽到成功，`gps_flag = out_of_range`（疑似場外）
  - `accuracy_m > ATT_GPS_MAX_ACCURACY_M`（200 m，建議值）→ `gps_flag = low_accuracy`
- 一律**不自動拒絕**；教師在地圖（T-ATT-08）或清單上人工確認（`gps_flag=confirmed`）或改為未到。
- 座標由用戶端提供，可被偽造；此機制只提高代簽成本，不作為唯一依據（風險 R-05）。

---

## 11. 狀態機

### 11.1 活動（題目／題組／考卷／互評）

```mermaid
stateDiagram-v2
  [*] --> draft: 建立（存草稿）
  draft --> ready: 儲存（驗證通過）
  ready --> draft: 編輯為草稿
  ready --> open: 播放 T-LIVE-01
  ready --> scheduled: 設定排程 T-LIVE-14（v2）
  scheduled --> ready: 取消排程
  scheduled --> open: 到時（cron）
  open --> open: 延長時間（≤ hard_close_at）／公布正解／開放修改
  open --> closing: 停止 T-LIVE-02／倒數到期／閒置上限／課堂結束／課程刪除
  closing --> flushing: effective_end_at + 寬限，封存
  flushing --> flushing: 分批轉存（cursor 續傳）
  flushing --> flush_failed: 超過 LIVE_FLUSH_FAILED_AFTER
  flush_failed --> flush_failed: 退避重試
  flushing --> closed: 驗證筆數與 rev 總和通過
  flush_failed --> closed: 重試成功並驗證通過
  closed --> open: 再次開放（同 run_no，從 D1 hydrate）
  closed --> ready: 清除紀錄 T-LIVE-13（run_no+1）
  draft --> [*]: 刪除
  ready --> [*]: 刪除
  closed --> [*]: 刪除（軟刪除）
```

規則：
- `quick`（快問快答）建立即 `open`，跳過 draft／ready（T-QST-07）。
- `open` 時不可改題幹、選項、正解、配分、匿名；可改 `duration`（延長）、`revealed`、`show_names`、`allow_revise`。
- 匿名一經 `open` 不可改回記名（D-05）。
- `open` 進入時：決定 `class_session_id`（無進行中課堂則建立）、快照分組（D-14）、若無 folder 則歸入當日自動資料夾。
- 狀態轉移一律條件式 UPDATE：`UPDATE activities SET status='open', ... WHERE id=? AND status IN ('ready','closed','scheduled')`。
- `open` 之後的所有轉移（含 `closed → open`）只由 CourseLive DO 寫 D1（10.3.6）；API 與 cron 不直接改這些狀態。`closed` 只能由驗證語句寫入（10.3.5）。
- `closing`／`flushing`／`flush_failed` 期間：拒絕編輯、再次開放、批改（409 `live.errSettling`）；刪除與清除紀錄先記下，結算完成後執行（10.3.2）；讀取由 DO 回答（10.6）。
- 結算時間的目標：單題 < 5 秒、300 人 × 50 題考卷 < 30 秒（10.9）。

**交卷（submission）子狀態**（exam／set）

```mermaid
stateDiagram-v2
  [*] --> in_progress: 第一次開啟題目（記錄 started_at、order_seed）
  in_progress --> submitted: 交卷 S-EXAM-01
  submitted --> submitted: 修改（allow_revise，rev+1）
  submitted --> graded: 全部問答題批改完成 T-EXAM-05
  graded --> graded: 改分（audit）
```

### 11.2 點名單

```mermaid
stateDiagram-v2
  [*] --> scheduled: 排程展開 T-ATT-09
  [*] --> open: 建立快速／GPS 點名並立即開放
  [*] --> closed: 建立人工點名 T-ATT-02（不開放學生）
  scheduled --> open: 到時（cron + 條件式 UPDATE，再呼叫 DO）
  scheduled --> cancelled: 刪除排程／單筆刪除
  open --> closing: 教師關閉／closes_at 到期／課程刪除
  closing --> flushing: 寬限結束，封存
  flushing --> flush_failed: 超過 LIVE_FLUSH_FAILED_AFTER
  flush_failed --> flush_failed: 退避重試
  flushing --> closed: 驗證通過
  flush_failed --> closed: 重試成功並驗證通過
  closed --> closed: 教師覆寫狀態、請假、確認 GPS（直接寫 D1）
```

- 學生紀錄狀態：建立時全為 `absent`；簽到時依 `checked_in_at ≤ on_time_until` → `on_time`，否則 `late`（`record_late=0` 時一律 `on_time`）；`leave` 只能由 staff 設定（T-ATT-05）。
- 已有紀錄的點名單不受「刪除排程」影響（T-ATT-09 規則）。
- `open`～`flush_failed` 由 DO 擁有，結束判定與轉存同 10.3（10.3.8）；`closed` 之後不可再次開放。
- 人工點名直接建立為 `closed`（不經 DO）。
- **記住老師的設定**（migration 0001_init.sql，`users.attendance_defaults_json`）：建立點名單或排程時沒帶的 `on_time_min`、`late_min`、`record_late`、`code_required`，取老師上次明確選過的值，沒選過才用 D-09 預設（3／5／true／false）；有帶的就成為新的選擇，所有課程共用，與 `show_on_home` 同一列、同一次讀取，只有值改變時才寫一列。人工點名用請求帶的值但不記住（沒有計時）。合併後的時窗超出範圍回 400 `common.errValidation`，`fields.late_min = attendance.validation.windowRange`。`GET /me` 的 `attendance_defaults` 回目前會帶入的四個值，App 的建立點名與排程對話框以此預填。修改既有點名單（PATCH）不改記住的值，只有 `show_on_home` 例外（22.10）。

### 11.3 作業（v1.1）

```mermaid
stateDiagram-v2
  [*] --> draft: 建立 T-HW-01
  draft --> published: 發布
  published --> closed: due_at 到期（due_at 為 NULL 則不會自動關閉）
  published --> closed: 教師手動關閉
  closed --> published: 教師延長截止日
  published --> [*]: 刪除（軟刪除）
```

學生端：`未繳 → 已繳 → 已重繳（覆蓋，只留最後一筆）`；`closed` 後上傳回 403 `hw.errPastDue`（D-15：逾期禁止上傳）。原始資料沒有作業評分；v1.1 新增的評分（T-HW-03，22.26）是繳交上的欄位與作業上的「公布成績」開關，不是另一個作業狀態。

---

## 12. 快取與效能

### 12.1 版本化讀穿快取（D1 版本號＋Cache API，不含統計）

| namespace | 內容 | 失效時機 |
|---|---|---|
| `course:<cid>` | 課程詳情中所有人都看得到的欄位（含節次表、上課時段與老師姓名）；不含加入碼、學生人數等只給教師看的欄位，那些每次直接讀資料庫 | 上述欄位變更時：課程設定、上課時段或節次表、封存／取消封存、刪除、擁有者或其姓名變更。學生加入、旁聽標記、加入碼重設或停用都不影響內容，不需要失效 |
| `user-courses:<uid>` | 我的課程清單（含節次表與上課時段） | 加入／退選／課程可見性變更／上課時段或課程節次表變更（22.10） |
| `announcements:<cid>`（鍵是修訂號，沒有版本號） | 已發布公告的內文與附件清單，1 小時 | 不需要：鍵含每則公告的 id 與 `rev`，改了就是另一個鍵（22.77） |
| `school-periods` | 只有版本號，沒有項目；`GET /periods` 與 `GET /schools` 的 Edge 快取鍵含此版本 | 學校層節次表變更，以及學校新增、改名、刪除、與共用名冊同步或改連結、成員換校 |

- **版本號在 D1 `cache_versions`**（`ns` → 整數，沒有列＝0）。`bumpVersions(env, [...])` 不論幾個 namespace 都是一句 upsert（每 500 個一句），所以名單匯入 1000 位學生、或課程異動要讓所有成員的「我的課程」失效，都只寫一次；不再每人一次 KV 寫入（KV 免費額度一天 1000 次寫入，一次匯入就用完）。
- **項目在 Cache API**（`caches.default`，每個資料中心各一份，沒有寫入額度），鍵 `<internal origin>/rt/<ns>/<版本>/<key>`，`max-age` 即 TTL。版本一變，所有資料中心的鍵都換掉，舊項目等 TTL 過期。結果為 null（找不到）不快取。
- 版本號在 isolate 內記憶 30 秒；本 isolate 的 bump 立刻清掉記憶。D1 或 Cache API 失敗都退回直接計算。
- FCM OAuth access token 仍快取於 KV（約 1 小時寫一次，見 §16）。
- **學校節次表版本當鍵的一部分**：課程詳情與我的課程清單的項目帶「由節次表推導的時間」，而學校預設表影響所有沿用它的課程。不逐一刪除，改把 `school-periods` 的版本號放進項目鍵（`detail5:<rev>`、`list6:<rev>`）；學校表一變，所有課程快取自動換鍵，舊項目等 TTL 過期。`GET /periods` 的 Edge 快取鍵同樣含此版本。
- **不快取**：任何含作答內容、正解（學生視角）的回應，以及教職員查看的逐人點名紀錄；學生自己的 `/me/attendance` 見 12.2。權限判斷永遠先於快取查詢。
- 成績統計（D-16）不在本表，見 12.2（Cache API＋D1 `courses.stats_rev` 版本鍵）。

### 12.2 Edge 快取（Cache API）

**觀看者無關的回應**

- `/api/v1/config`、`/api/v1/error-codes`：`public, max-age=300, stale-while-revalidate=3600`。
- `/api/v1/schools`：`public, max-age=60`，鍵含 `school-periods` 版本。
- 檔案物件：授權檢查（download token）通過後，以 `file_id` 為 cache key 讀 Cache API；R2 物件 immutable（key 含 UUID），快取一年。
- Flutter Web 與管理後台由 Worker 的 Static Assets 直接提供，不經任何 Worker 程式（只有 `/api/*` 執行 Worker）；`main.dart.js`／wasm 檔名帶 hash。

**成績統計（D-16，`middleware/cache.ts` 的 `viewerEdgeCache`）**

適用：`/courses/{cid}/stats/students`、`/stats/folders`、`/stats/summary`、`/attendance/summary`（staff）、`/class-sessions`、`/class-sessions/{sid}/report`、`/learning-gain`、`/calibration`（staff）、`/me/stats`、`/me/attendance`（student）；`closed` 活動的 `/activities/{aid}/stats`（只限 staff：學生看到的內容取決於公布狀態，而公布不一定改變 `stats_rev`，所以每次計算）、`/exam-stats`、`/item-analysis`。

不適用：成績總表 `/grades`（作業評分不改變 `stats_rev`）、`/answer-patterns`（可疑作答）、進行中的活動。

1. **先授權、後查快取**：`requireAuth` → `requireCourseRole` → 讀 `courses.stats_rev`（與角色查詢同一個 `db.batch`，不額外增加 D1 往返）→ 才查 `caches.default`。未通過授權的請求永遠碰不到快取。
2. **快取鍵**（內部合成的 URL，不對外暴露、不經過瀏覽器）：
   ```
   https://cache.unicou.internal/v1/<route-id>/c/<cid>/r/<stats_rev>/role/<staff|student>[/u/<user_id>]?<正規化排序後的查詢參數>
   ```
   - staff 視角（owner 與 ta 看到的內容相同）：鍵含 `role/staff`，同課程的 staff 共用一份。
   - student 視角：鍵**必含** `u/<user_id>`，每位學生一份，絕不共用。
   - 只有回應內容真的與觀看者無關時才可省略 user id；新增端點預設必須帶 user id，例外要在程式碼註解與測試中列出。
   - 匿名題（D-05）的去識別在產生回應時完成，快取的是已去識別內容。
3. **版本化**：Cache API 是 **per-colo**、`cache.delete` 只清本地 colo，沒有全域清除；因此不靠刪除失效，而是把 `stats_rev` 放進鍵。任何影響成績的寫入在同一 `db.batch` 內 `stats_rev = stats_rev + 1`：活動或點名單 `closed`（驗證語句同 batch，10.3.5）、再次開放、已結束考卷的公布與收回（22.94）、批改、`closed` 後的點名覆寫與請假、名單加入／退選、活動刪除與清除紀錄；以及會顯示在統計裡的編輯：資料夾改名、排序、刪除、還原，`closed` 活動改標題、資料夾或標籤，下課（`class-sessions/current/end`）。學生改名不在內，統計最多 10 分鐘後才顯示新名字。版本變了，舊鍵自然不再被讀到，各 colo 的舊項目由 TTL 淘汰。
4. **TTL**：寫入 Cache API 的回應帶 `Cache-Control: public, max-age=STATS_CACHE_TTL_SECONDS`（600 秒；只對 Cache API 生效，因為版本鍵已保證新鮮度，TTL 只負責回收空間）。
5. **對瀏覽器**：實際回應一律 `Cache-Control: private, no-store` 與 `Vary: Cookie, Authorization`（W 階段另有 `Vary: Origin`），瀏覽器與任何中間層都不得保存。
6. **大型課程**：`STATS_SYNC_MAX_ROWS` 以上改 Queue 背景計算（A-12），計算結果以相同鍵 `put` 進 Cache API；前端收到 202 後輪詢。因 per-colo，背景結果只預熱 consumer 所在 colo，其他 colo 第一次讀取仍會同步計算（有上限保護：同一鍵正在計算時回 202）。
7. 快取失敗（`caches.default` 例外）→ 直接計算回傳，不影響正確性。

### 12.3 D1 查詢準則

- **一律用 drizzle-orm**（承襲 UniBooks server）：`createDb(env.DB)` 取得實例，以 `select/insert/update/delete` 建構器查詢；`src/` 內沒有 `env.DB.prepare`。CourseLive DO 對 D1 的存取同樣走 drizzle（先經 `dbOf()` 讓測試能注入 D1 故障）；DO 內部 SQLite（`ctx.storage.sql`）不經 drizzle。
- `sql` 模板只當片段放在建構器內（聚合、`COALESCE`、`excluded.*`、`EXISTS`、相關子查詢）；相關子查詢引用外層欄位用 `outer()`。整句 `sql` 只用在建構器寫不出的語句（沒有 FROM 的 SELECT，如 `/health` 探測、`readSchoolTable`、`hasLiveUnits`），且不能放進 `db.batch`。
- 原子性：多句寫入用 `db.batch([...])`（D1 batch，全有全無）；條件式 UPDATE（狀態守衛、`rev` 樂觀鎖）保留原 WHERE，以 `.returning()` 或 `.run()` 的 `meta.changes` 判斷是否命中。
- `INSERT … SELECT FROM json_each(?)` 以 `db.insert(t).select(sql\`…\`)` 表達（可放進 batch），SELECT 必須依表的欄位順序列出全部欄位，原本靠 DEFAULT 的欄位要明寫；表加欄位時這些語句要一起改。
- 同一個 select 內兩個欄位的 SQL 文字相同時要 `.as()` 命名（D1 `raw()` 會合併同名欄位，drizzle 依位置對應）。
- 單句查詢的錯誤會被 drizzle 包成 `DrizzleQueryError`；唯一鍵衝突以 `isUniqueViolation()`（沿 cause 鏈比對）判斷。
- 使用者大小的清單用 `inList`／`notInList`（單一 JSON 參數），不用 `inArray()`。
- 複合索引：篩選欄位在前、排序欄位在後（第 8 章已列）。
- 每請求 D1 往返目標 ≤ 3 次；以 `db.batch` 合併讀取。
- 批次寫入超過 100 個綁定參數時用 `json_each`（承襲；DO 轉存的每個 chunk 也用此法，10.3.4）。
- 名單匯入 500 列：一次 batch（每列 2～3 個語句），在 JobLock 下執行避免同課程並行匯入。
- 統計（D-16 即時計算）：以單一聚合 SQL 產生每生作答數、答對數、無正解數，只納入 `closed` 的活動與點名單（10.6）；結果進 Cache API（12.2）；課程超過 `STATS_SYNC_MAX_ROWS` 時改由 Queue 背景計算並回 202（A-12）。

### 12.4 其他

- `afterResponse`（`waitUntil`）：audit 以外的 Analytics Engine 寫入、Cache API `put`。
- cron 每次處理上限 `CRON_BATCH_LIMIT`（200），多撈一筆判斷是否還有積壓（承襲）。

### 12.5 政策值表

> 所有政策值集中於此，後端 `src/lib/policy.ts` 為唯一來源，前端透過 `/config` 取得需要顯示的值。
> 出處：**研究**＝`zuvio-features-raw.md`；**功能清單**＝`01-feature-list.md` 的 D-xx 建議預設；**UniBooks**＝承襲；**建議**＝本 SDD 提出，待確認。

| 代號 | 值 | 出處 |
|---|---|---|
| **認證** | | |
| `ACCESS_TTL` | 15 分 | UniBooks |
| `ACCESS_TTL_NATIVE` | 60 分（App 的存取權杖存在裝置安全儲存區，冷啟動一小時內免換發；每次請求仍即時確認帳號與該裝置的 refresh family，UniAuth 端改密碼／鎖帳號最晚在下次換發生效） | 建議 |
| `REFRESH_TTL` | 14 天（每次旋轉重新起算） | UniBooks |
| `REFRESH_REPLAY_GRACE` | 60 秒 | UniBooks |
| `RECENT_SIGNIN_WINDOW` | 15 分 | UniBooks |
| `WS_TICKET_TTL` | 20 秒 | 建議 |
| `UPLOAD_TOKEN_TTL` | 15 分 | UniBooks |
| `DOWNLOAD_TOKEN_TTL` | 5 分 | 建議 |
| `INVITE_TTL` | 90 天 | 邀請（待啟用帳號）效期，再次邀請即延長（6.7、22.36） |
| `PBKDF2_ITERATIONS` | 100,000 | UniBooks（Workers 上限） |
| `SECRET_KEY_MIN_LEN` | 32 字元 | UniBooks |
| **部署與跨 origin（6.8）** | | |
| `APP_ORIGINS` | 部署的 env 一律為空＝CORS 關閉（整站同源）；只有本機（熱重載開發的 8080、4321）與 W→D 過渡期使用（精確比對，不接受 `*`） | 建議（環境變數，非常數） |
| `APP_BASE_PATH` | `/`（根模式，A-21）；route 模式才會是前綴 | 建議 |
| `CORS_MAX_AGE_SECONDS` | 7,200 秒（預檢快取） | 建議 |
| **限流** | | |
| `API_USER_READ_LIMIT` | 1,200 / 60 秒 per user（已登入） | 建議（單一用戶端最壞一分鐘：首頁約 20 個 GET＋輪詢 12 次＋教師儀表板） |
| `API_USER_WRITE_LIMIT` | 300 / 60 秒 per user（已登入） | 建議（各寫入路由另有第 2、3 層 per-user 限制） |
| `API_READ_LIMIT` | 15,000 / 60 秒 per IP（未登入或 token 無法歸屬） | 建議：假設全校約 13,000 人於 08:10 同時上線、出口 IP 約 4 個 → 每 IP 約 3,250 人，NAT 分配不均 ×1.5 ≈ 5,000 人；每人尖峰一分鐘約 2 讀＋2 寫匿名請求（`/config`、refresh、登入、一次重試）→ 10,000，再留 50% 餘裕 |
| `API_WRITE_LIMIT` | 15,000 / 60 秒 per IP（同上） | 建議（同上） |
| `CACHE_BYPASS_LIMIT` | 20 / 60 秒 per user（已登入）或 per IP | UniBooks |
| `LOGIN_IP_LIMIT` | 6,000 / 分 per IP（`/auth/login`、`/auth/google`、`/auth/apple`） | 建議：開學第一天早上全校首次登入，每 IP 約 5,000 人（同上）；真正的 per-identity 防線是 UniAuth 自己的限制與 Google／Apple 簽章 |
| `AUTH_IP_LIMIT` | 6,000 / 分 per IP，只計無法歸屬的 refresh token | 建議：簽章正確者改以 refresh family 計（30/min）；此值與 `LOGIN_IP_LIMIT` 同級，避免輪替 `SECRET_KEY` 時全校變成 429 而不是 401 |
| `LOGIN_FAIL_LIMIT` | 失敗 5 次 / 15 分 per email | 建議 |
| `JOIN_CODE_FAIL_LIMIT` | 失敗 10 次 / 小時 per user | 建議 |
| `ANSWER_SUBMIT_LIMIT` | 30 / 分 per user | 建議 |
| `EXAM_SUBMIT_LIMIT` | 10 / 分 per user | 建議 |
| `CHECKIN_LIMIT` | 10 / 分 per user | 建議 |
| `ATTEND_CODE_FAIL_LIMIT` | 失敗 10 次 / 10 分 per user | 建議 |
| `EXPORT_LIMIT` | 20 / 小時 per user | 建議 |
| `WS_MSG_LIMIT` | 20 則 / 10 秒 per 連線 | UniBooks |
| **請求與欄位** | | |
| `JSON_BODY_MAX` | 64 KB | UniBooks |
| `SUBMISSION_BODY_MAX` | 256 KB（整份交卷） | 建議 |
| `ROSTER_IMPORT_BODY_MAX` | 1 MB | 建議 |
| `ROSTER_MAX` | 1,000 名學生 / 課程（22.62） | 已決定 |
| `COURSE_STAFF_MAX` | 20 名教師＋助教 / 課程，含未接受的邀請（22.73，`/config` 公開） | 已決定 |
| `COURSE_MEETINGS_MAX` | 14 個上課時段 / 課程（22.10） | 建議 |
| `PERIODS_MAX` / `PERIOD_LABEL_MAX` | 每張節次表 1～20 節；節次名稱 ≤ 8 字（22.10，`/config` 公開） | 建議 |
| `BUILTIN_PERIODS` | 內建 14 節（台灣大學常見節次，`Asia/Taipei`）：1 08:10–09:00、2 09:10–10:00、3 10:20–11:10、4 11:20–12:10、5 12:20–13:10、6 13:20–14:10、7 14:20–15:10、8 15:30–16:20、9 16:30–17:20、10 17:30–18:20、11 18:25–19:15、12 19:20–20:10、13 20:15–21:05、14 21:10–22:00（`policy.ts` 的獨立常數；migration 0001 的換算表與它相同） | 建議 |
| `HOME_LIST_MAX` / `HOME_LIVE_MAX` | 首頁待辦、公告各 10 筆；進行中 20 筆（22.10） | 建議 |
| `HOME_LIVE_COURSES_MAX` | 首頁 `done` 最多詢問 10 門課的 CourseLive DO（22.10） | 建議 |
| `HOME_REVIEW_WINDOW` | 首頁 staff 待辦納入截止 7 天內的作業（22.10） | 建議 |
| `TEXT_ANSWER_MAX_CHARS` | 1,000 字 | 功能清單 D-02（已決定；研究：實測約 1,452 字） |
| `PROMPT_MAX_CHARS` | 5,000 字 | 建議 |
| `OPTIONS_MAX` | 20 個 / 題 | 建議 |
| `QUICK_OPTIONS` | 固定 A～D 4 個 | 研究（T-QST-07） |
| `ITEMS_PER_ACTIVITY_MAX` | 100 | 建議 |
| `ANNOUNCEMENT_BODY_MAX` | 10,000 字 | 建議 |
| `GROUPS_MAX` | 100 組 / 課程 | 建議 |
| `GROUP_DEFAULT_NAME` | 「第 01 組」 | 研究 |
| `PAGE_LIMIT_DEFAULT` / `MAX` | 20 / 100 | 建議 |
| **課程與點名** | | |
| `JOIN_CODE_LENGTH` / `JOIN_CODE_ALPHABET` | 6 碼大寫英數，排除 0、O、1、I；無效期 | 功能清單 D-10（已決定） |
| `ATT_ON_TIME_MIN_DEFAULT` | 3 分 | 功能清單 D-09（已決定；研究範例為 1 分） |
| `ATT_LATE_MIN_DEFAULT` | 5 分 | 功能清單 D-09（已決定；研究範例為 2～3 分） |
| `ATT_WINDOW_MAX_MIN` | 180 分（準時＋遲到；也是點名單的硬上限，10.3.8） | 建議 |
| `ATT_GPS_RADIUS_M` | 預設 100 公尺，教師可逐張調整；超出標「疑似場外」，人工確認 | 功能清單 D-03（已決定） |
| `ATT_GPS_RADIUS_MIN_M` / `MAX_M` | 50 / 500 公尺 | 建議值 |
| `ATT_GPS_MAX_ACCURACY_M` | 200 公尺（超過標 low_accuracy） | 建議（待確認） |
| `ATT_GPS_RETENTION_DAYS` | 每次點名結束滿 30 天清除該次的座標（§22.46） | 建議 |
| `ATT_CODE_STEP` / `ATT_CODE_GRACE_MS` / `ATT_CODE_LEAD_MS` / `ATT_CODE_BATCH` | 10 秒一組；換碼後 5 秒內仍收前一組，提前 1 秒收下一組；投影一次拿 6 組（§10.11） | 2026-12-15 使用者確認 10 秒 |
| `ATT_CODE_DIGITS` | 6 | 建議 |
| `ATT_SCHEDULE_MAX_SESSIONS` | 一次排程最多展開 120 張 | 建議 |
| `ATT_SCHEDULE_BATCH_LIMIT` | 排程點名每次執行最多開 500 張 | 建議 |
| `ATT_SCHEDULE_OPEN_CONCURRENCY` | 排程點名同時開啟 25 張 | 建議 |
| `ATT_SCHEDULE_LAG_GRACE` | 排程點名遲開寬限 2 分鐘 | 建議 |
| **即時互動（DO）** | | |
| `LIVE_SUBMIT_GRACE_MS` | 1,500（倒數到期與 closing 封存前的收件寬限） | 建議 |
| `LIVE_IDLE_CLOSE` | 12 小時（活動在最後一次作答或教師操作後多久自動結束，含不限時；10.3.2） | 建議 |
| `LIVE_FLUSH_JITTER_MS` | 0～3,000 隨機（封存後開始轉存前） | 建議 |
| `LIVE_FLUSH_CHUNK_ROWS` | 200 列 / chunk（一個語句） | 建議 |
| `LIVE_FLUSH_CHUNK_BYTES` | 256 KB / chunk（JSON 綁定參數大小） | 建議（M2 實測確認） |
| `LIVE_FLUSH_CHUNKS_PER_TURN` | 4 個 chunk / alarm 回合（一個 `db.batch`） | 建議 |
| `LIVE_FLUSH_BACKOFF` | 1 秒起倍增、上限 5 分鐘、±20% 抖動 | 建議 |
| `LIVE_FLUSH_FAILED_AFTER` | 封存後 5 分鐘未完成 → `flush_failed` 並告警（持續重試） | 建議 |
| `LIVE_SWEEP_STUCK_AFTER` | 2 分鐘（sweeper 判定卡住） | 建議 |
| `LIVE_PURGE_AFTER` | `closed` 後 24 小時清除 DO 本地副本 | 建議 |
| `LIVE_PURGE_WAIT_MAX` | 點名以外的副本最多再等 6 小時，與同課其他單位一起清除 | 建議 |
| `LIVE_STATS_THROTTLE_MS` | 500 | 建議 |
| `LIVE_EVENT_BUFFER` | 200 則 | 建議 |
| `LIVE_CONN_MAX_AGE` | 2 小時 | 建議 |
| `LIVE_CONN_PER_USER` | 5 條（每人每門課、每人首頁） | 建議：手機、筆電加幾個分頁；超過換掉最舊的 |
| `LIVE_DURATION_MAX` | 3 小時（倒數設定上限）；未設＝不限時，仍受 `LIVE_IDLE_CLOSE` 約束 | 研究（不限時）＋建議（上限） |
| `IDEMPOTENCY_TTL` | 24 小時 | 建議 |
| `WS_RECONNECT_BACKOFF` | 0.5 秒起倍增、上限 30 秒、完整抖動（0～上限隨機）；連線中斷後的第一次重連隨機延遲 0～5 秒 | 建議 |
| `LIVE_POLL_FALLBACK` | 5 秒 | 建議 |
| **題目與計分** | | |
| `MULTI_SCORING_DEFAULT` | 全對才給分；v1.1 可選各選項獨立計分，不倒扣 | 功能清單 D-06 |
| `SCORE_DECIMALS` | 配分最多 2 位小數 | 研究（可小數）＋建議（位數） |
| `PEER_MAX_SCORE` | 1～30，預設 10 | 功能清單 D-01 |
| `DRAW_COUNT_MAX` | 10 人 / 次 | 建議（研究：建議 2～3 位） |
| `STATS_SYNC_MAX_ROWS` | 50,000 筆作答以上改背景計算 | 建議 |
| `STATS_CACHE_TTL_SECONDS` | 600 秒（只用於 Cache API 項目回收；新鮮度由 `stats_rev` 版本鍵保證） | 建議 |
| **檔案** | | |
| `IMAGE_TYPES` | jpg、png、webp、heic | 功能清單 D-15（研究：jpg、bmp、tif、png） |
| `IMAGE_MAX_BYTES` | 10 MB | 功能清單 D-15 |
| `AUDIO_TYPES` / `MAX` | mp3、wav / 20 MB（v2） | 研究（格式）＋建議（大小） |
| `DOC_TYPES` / `MAX` | pdf（詳解、公告附件）/ 20 MB | 研究（pdf）＋建議（大小） |
| `HOMEWORK_MAX_BYTES` | 95 MiB / 檔（低於 Cloudflare 的請求內容上限 100 MB），格式不限 | 研究 |
| `HOMEWORK_LATE` | 逾期禁止上傳 | 功能清單 D-15 |
| `ANNOUNCEMENT_ATTACH_MAX` | 5 個 / 公告 | 建議 |
| `PENDING_UPLOAD_TTL` | 24 小時未 commit 刪除 | 建議 |
| **匯出、通知、保存** | | |
| `EXPORT_RETENTION_DAYS` | 7 天 | 建議 |
| `HOMEWORK_ZIP_MAX` | 2 GB / 包，超過分卷（v2） | 建議 |
| `CSV_ENCODING` | UTF-8 含 BOM | 功能清單（GRD 規則） |
| `PUSH_TRIGGERS` | 新公告、題目開放（v1.1）、自己的教師申請審核結果（22.33）；點名不推播 | 功能清單 D-18 |
| `AUDIT_RETENTION_DAYS` | 365 天 | 建議 |
| `TEACHER_APPLICATION_RETENTION` | 183 天（約半年）：已結案的教師申請（approved／rejected／withdrawn，含自動結案）自結案時間起滿期刪除；pending 不刪（22.33） | 使用者決定（2026-12-09） |
| `SELF_TEACHER_UNUSED_AFTER`／`SELF_TEACHER_NOTICE` | 30 天／7 天：自行啟用教師身分的帳號一直沒有開課就改回學生，至少 7 天前通知（22.108） | 使用者決定（2026-12-29） |
| `QUEUE_DEDUPE_TTL` | 7 天 | 建議 |
| `CRON_BATCH_LIMIT` | 200 筆 / 次 | 建議（UniBooks 有上限概念） |
| `QUEUE_MAX_RETRIES` | 5，之後進 DLQ | 建議 |

**資料保存：跟著課程與活動**（使用者決定，2026-12-10）。下列紀錄不依時間到期；課程或活動還在就保留（封存、清除紀錄重新作答都不算刪除），教師刪除後由下一次每日清理移除（刪除是軟刪除；活動在 30 天內可還原，但下列紀錄沒有緩衝期，清掉後還原也不會回來；`jobs/deletedData.ts`，每步每次最多 `CRON_BATCH_LIMIT` 筆，可重跑）：

| 刪除 | 清除 |
|---|---|
| 活動 | 該活動的 `exam_monitor_events`、`exam_monitor_signals`、`exam_monitor_beats` 與 `seb_events`、公開作答訪客（`users`、`guests`，含其 `responses`、`submissions`；在其他現存活動有作答的訪客整個保留） |
| 課程 | 底下所有活動的上列資料，加上 `learning_alerts`、`early_warning_reviews` 與 `course_messages`（只掛在課程，沒有附件） |

**課程刪除＝整門清除**（使用者決定，2026-12-18；取代上表「課程」列與下一段對註冊帳號紀錄的保留）。刪除課程後仍是先軟刪除（沒有復原功能，所以沒有緩衝期），下一次每日清理（`jobs/purgeCourses.ts`，接在 `cleanup()` 裡，有未完成就回報 `backlog` 讓同次執行續跑）把這門課**所有**上傳或產生的資料實際刪除，最後刪課程列本身：

- **檔案**：`files` 表裡 `course_id` 等於該課的每一列，不論用途（`item_media`／`option_media`／`answer_image`／`announcement`／`assignment_submission`／`assignment_brief`／`explanation`）與狀態（`pending`／`committed`／`orphaned`）。**先刪 R2 物件再刪列**，R2 失敗時列留著，下次重試。作業一份繳交有多個檔案時（`assignment_submissions.file_ids_json`，migration 0004）也一併涵蓋：每個檔案本來就有自己的 `files` 列與 `course_id`，清理依 `course_id` 而不是解析 JSON。接著清掉兩個 bucket 裡該課前綴下沒有列的物件：檔案 bucket 的 `c/{cid}/`、`slides/{cid}/`（簡報頁面圖），匯出 bucket 的 `exports/{cid}/`。
- **資料列**：所有活動與其題目／選項／作答／交卷／同儕互評／補考視窗／SEB 設定與事件／考試監控／成績更正／學習與決策卡；點名單與點名紀錄、點名排程、課堂；作業、繳交、揭露、附件；公告、已讀；討論與回覆；私訊、學習警示、早期預警；成績設定、匯出版面與匯出紀錄、題庫匯入金鑰；簡報；名單匯入與差異、分組、章節、上課時間、成員（連座號與學號）、已讀標記；該課的檢舉；課程複製紀錄；快取版本。公開作答訪客連同其合成的 `users` 列一併刪除。
- **帳號不動**：註冊帳號本身（`users`）、其他課程的任何紀錄不受影響。`audit_events` 沒有內容、依 `AUDIT_RETENTION_DAYS` 另行到期，不在此清。
- **何時才清**：該課還有開放／結算中的活動或點名單時等待（結算照常完成，不丟已收下的作答）；還有課程複製工作讀取它的檔案（`course_copies.result_json IS NULL`）時等待。每次執行最多處理 3 門課，大表（作答、交卷、點名紀錄、監控事件）每 5000 列一批，整次執行有語句預算，沒做完的下次續跑；每一步都可重跑。
- **不涵蓋**：只刪除活動、作業或公告（課程還在）時的檔案處理不變——公告換掉的附件與作業重繳的舊檔標 `orphaned` 由每日清理刪除；已刪除作業的繳交檔照原期限到期（§12.6）；刪除活動本身仍只清上表「活動」列，題目圖片留到課程刪除時一起清，作答圖片依 §12.7 到期。每門課的 Durable Object 本地副本沿用 `LIVE_PURGE_AFTER`（24 小時，點名以外最多 30 小時）清除。
- **防漏**：`test/jobs/purgeCourses.test.ts` 以 `information_schema` 檢查每個有 `course_id`／`activity_id` 等欄位的資料表都在清除清單內（`PURGED_TABLES`），新增資料表若沒有加進清單，測試會失敗。

以下沿用 2026-12-10 的決定，**只適用於刪除單一活動**：註冊帳號的作答、成績、點名、作業一律不動。活動仍在開放或結算中時先跳過（轉存的作答會參照訪客的 `users` 列），結算完成後再清。每日一致性檢查略過已刪除的活動與課程。另外，未認領的訪客在加入 7 天後由清理工作刪除，連同作答（`GUEST_RETENTION`，22.115）。

---

### 12.6 作業繳交檔的保存期限

使用者決定（2026-12-18）：學生繳交的作業檔**保存一年**，到期後只刪檔案，成績、評語與繳交紀錄保留。

- **起算**：作業截止日起 `HW_FILE_RETENTION_DAYS`（365 天）；沒有截止日的作業從建立日起算（不從上傳日，否則老師延長截止會讓檔案提早到期）。
- **到期**：每日清理（`services/assignments/fileRetention.ts` 的 `expireSubmissionFiles`，接在 `cleanup()` 裡，每次最多 50 份作業，超過回報 `backlog`）刪除該作業每份繳交的**所有**檔案（`file_id` 與 `file_ids_json`），以及回饋先行回應記下的所有原繳交檔與修訂檔（22.61）的 R2 物件，並把 `files` 列標為 `expired`。列不刪：`assignment_submissions.file_id` 是外鍵，且檔名留作紀錄。R2 每次最多刪 1000 個物件，超過的分批刪；任何一批失敗時整份作業留待下次重試，不會先標記，其他作業照常處理，最後才回報失敗。已刪除（軟刪除）的作業照同一個日期到期。`expired` 的檔案不再可下載（`upload.errNotAvailable`），列表中不再出現。
- **通知**：到期前 `HW_FILE_NOTICE_DAYS`（30 天），課程的老師與助教（有裝置者）收到一次推播（`hwfiles`，只含作業標題；不需開關）。每份作業只通知一次，延長後重新計算；已刪除的作業不通知。
- **延長**：老師或助教可在作業頁「延長保存一年」（`POST /assignments/:hid/keep-files`），**最多到截止日後 `HW_FILE_MAX_KEEP_DAYS`（730 天）**；超過回 409 `hw.errKeepMax`，已刪除回 409 `hw.errFilesExpired`。每次都寫稽核 `assignment.keep_files`。
- **狀態**：`assignment_file_retention`（`keep_until`、`notified_at`、`expired_at`），有事發生才有列；課程刪除時隨課程一併清除（見 12.5）。作業列表 JSON 帶 `files_expire_at`、`files_expired`，App 在作業頁顯示保存期限。
- **資料匯出**：「我的資料」的每筆繳交列出所有檔名（`file_names`）與 `files_expired`。
- **不含**：老師的作業題目附件（`assignment_brief`）不在此範圍，隨作業或課程刪除。
- **對外說明**：隱私權政策（`unicou.app/about/privacy`，由另一個 Worker 提供，不在本倉庫）要寫明「繳交的作業檔於截止後一年刪除，老師可延長至兩年」，Play 資料安全表單的保存期限也要一致。

### 12.7 拍照作答圖片的保存期限（migration 0017_activity_image_retention.sql）

使用者決定（2026-12-23）：學生拍照作答的圖片（`answer_image`）比照作業檔**保存一年、可延長**，期限常數與 12.6 共用。

- **起算**：題目結束（`closed_at`）起一年；重新播放或補考後，從最後一次結束起算。進行中的題目不清。
- **到期**：每日清理（`services/activities/imageRetention.ts` 的 `expireAnswerImages`，每次最多 500 張，超過回報 `backlog`）**逐張判斷**：上傳滿一年，而且沒有任何現存題目「目前這一輪」的作答還在期限內使用它，就刪 R2 物件並把 `files` 標為 `expired`。因此沒送出的圖片、清除紀錄前的舊圖、已刪除題目的圖片，也在上傳滿一年後清掉（取代 12.5「作答圖片留到課程刪除時一起清」）。作答、文字說明與成績保留。
- **顯示**：到期後作答 JSON 給 `file_expired: true`、不再給 `file_url`，App 顯示「圖片已超過保存期限而刪除」。教師的題目 JSON（已結束且有拍照題）帶 `images_expire_at`、`images_expired`。
- **通知**：到期前 30 天推播給老師與助教（`answerimages`，只含題目標題），每次結束或延長只通知一次。
- **延長**：題目頁「⋯」→「圖片延長保存一年」（`POST /activities/:aid/keep-images`），最多到結束後兩年；超過回 409 `live.errImagesKeepMax`，已到期回 409 `live.errImagesExpired`；寫稽核 `activity.keep_images`。
- **狀態**：`activity_image_retention`（`keep_until`、`notified_at`），有事發生才有列，隨課程清除。
- **不含**：老師放在題目、選項、解說裡的圖片，隨課程刪除。

## 13. 檔案上傳（C-SYS-04，v1.1；M4 起實作）

### 13.1 流程（承襲兩段式）

```mermaid
sequenceDiagram
  participant C as Client
  participant W as Worker
  participant R2 as R2_FILES
  participant D1
  C->>W: POST /uploads {purpose, course_id, content_type, size, name}
  W->>W: 檢查課程角色與 purpose 權限、size ≤ 上限、content_type 在白名單
  W->>D1: INSERT files(status=pending, r2_key=伺服器產生)
  W-->>C: {file_id, upload_url, upload_token(綁 user/file/content_type/max_bytes)}
  C->>W: PUT /uploads/{fid}  Authorization: Upload <token>  (body 串流)
  W->>W: readCapped(max_bytes)；sniff 魔術位元組（圖片/pdf/音檔）
  W->>R2: put(key, stream, {onlyIf: If-None-Match *})
  W->>D1: UPDATE files SET status=committed WHERE id=? AND status='pending'
  W-->>C: 201 {file_id}
  C->>W: 之後在作答/公告/作業 API 引用 file_id
```

- 作答圖片（S-LIVE-07）：只能引用 `owner_id = 自己`、`purpose='answer_image'`、`committed` 的檔案；DO 在接受答案時檢查。
- 100 MB 作業檔：Workers 單一請求 body 上限依方案為 100 MB 以上（付費方案 100 MB／500 MB），`HOMEWORK_MAX_BYTES` 因此是 95 MiB；若需更大或要支援斷點續傳，改用 R2 multipart（A-13）。
- `pending` 超過 24 小時由 cron 刪除；被覆蓋的作業舊檔標 `orphaned` 後刪除（每次最多 `CRON_BATCH_LIMIT` 筆，超過的由下一輪清理續刪）。作業與公告檔案標了 `orphaned` 但仍有附件、繳交或回饋先行回應指著的，刪除前改回 `committed`。
- **作業繳交檔**：截止後一年刪除檔案（列標 `expired`），見 12.6。
- **課程刪除時**：該課所有 `files` 列與 R2 物件（含沒有列的殘留物件、簡報頁面、匯出檔）一併刪除，見 12.5「課程刪除＝整門清除」。

### 13.2 sniff 規則

| purpose | 允許型別 | 檢查 |
|---|---|---|
| item_media、option_media、answer_image | jpg、png、webp、heic | 魔術位元組必須與宣告 content_type 一致 |
| explanation、announcement | pdf＋上述圖片 | 同上 |
| assignment_submission、assignment_brief | 任意 | 不判型別；下載一律 `Content-Disposition: attachment` |

- HEIC 在瀏覽器不能直接顯示：Flutter 端上傳前在原生平台轉成 JPEG（`image_picker` 的 `imageQuality` 參數即會轉檔）；Web 端只會產生 jpg/png。後端仍接受 HEIC 原檔以免轉檔失敗時無法交卷，教師端顯示時提供下載（A-14）。

### 13.3 下載

- `POST /uploads/{fid}/download-url` 驗證：檔案所屬課程的成員；`answer_image` 只有本人與 staff；匿名題的答案圖片不帶擁有者資訊。
- 回 `GET /files/{fid}?t=<download token>`（5 分鐘），讓 `Image.network` 可直接載入。
- 回應標頭：`Cache-Control: private, max-age=300`、`X-Content-Type-Options: nosniff`、`Content-Security-Policy: sandbox`。

---

## 14. 通知：Queues、FCM、Email

### 14.1 Email（已移除）

> 2026-12：**目前不寄任何 Email**。`UNICOU_EMAIL_QUEUE`、寄信 consumer、Mailjet 轉接器、信件範本與 `EMAIL_*` 設定都已移除；自行註冊、驗證信、啟用連結、忘記／重設密碼端點一併移除。roster／TA 邀請改為有到期日的待啟用帳號（現為 90 天，22.36），由 Google／Apple 登入認領（6.7）。以下為原設計，僅供日後恢復寄信時參考。（2026-12 核對：`api/src`、`wrangler.jsonc`、`api/test/queues` 已無寄信程式、設定或測試，本節以下全部是歷史紀錄；14.2 起仍有效。）

| 觸發 | 範本 | 功能 |
|---|---|---|
| 自行註冊 | 驗證信 | S-AUTH-01、T-AUTH-01 |
| 匯入／單筆加入不存在的 email | 啟用連結 | D-13、T-ROS-01/02 |
| 邀請 TA（不存在的 email） | 啟用連結 | T-AUTH-02 |
| 忘記密碼 | 重設連結（UniCou 不寄；`uniauth` 模式由 UniAuth 寄，22.38） | C-AUTH-04 |
| 教師開通完成 | 通知信 | T-AUTH-01 |

**供應商**：承襲 UniBooks 的模式，由 Queue consumer 以 `fetch` 呼叫外部交易信 HTTP API。供應商不綁定，`services/notify/emailProvider.ts` 定義轉接器介面 `send(rendered): Promise<void>`，預設實作 `mailjet.ts`（`POST https://api.mailjet.com/v3.1/send`，Basic auth＝`EMAIL_API_KEY:EMAIL_API_SECRET`；`EMAIL_SANDBOX=1` 時帶 `SandboxMode: true`）。換供應商只換轉接器與 `EMAIL_PROVIDER`，secret 名稱不變。

- 訊息格式：`{dedupe_key, template, to_user_id, locale, params}`。訊息本身**不帶 email 與連結 token**（避免 PII 與 bearer 連結停留在佇列）；consumer 查 user email，並在寄送前才產生／取出一次性連結（`one_time_tokens` 只存 SHA-256，原始 token 由 consumer 產生後放入信件並寫入雜湊）。
- **去重**：至少一次投遞 → consumer 先查 `queue_dedupe`（key＝`dedupe_key`，無則 message id）；已存在 → ack 不寄。寄送**成功後**才 `INSERT OR IGNORE` 記錄（承襲 UniBooks `email_sent` 順序：寧可極少數重複，也不在寄送失敗時把訊息標成已寄）。dedupe 讀寫失敗只記警告，不阻擋寄送。
- **重試分類**（承襲）：逾時（`EMAIL_SEND_TIMEOUT` 10 秒）、5xx、`401/403`（金鑰設定錯誤，修好後可成功）、`408`、`429` → `message.retry()`（退避，`max_retries` 5 後進 DLQ）；其他 4xx（例如無效地址）為**永久失敗** → 直接 ack，寫 `audit_events`（`mail.rejected`，只記 user id 與狀態碼）並在教師端「啟用信狀態」顯示失敗。
- 收件者不存在、已停權或已啟用（啟用信）→ ack 不寄。
- **日誌**：只記 template、user id與 HTTP 狀態碼；**絕不記錄** email 地址、信件內容、連結或 token；供應商的錯誤 body 可能回顯地址，一律不記。金鑰未設定（local）→ 只記「未設定，未寄出」。
- 匯入 500 人時，producer 以 `sendBatch`（每批 ≤ 100 則）入列；consumer `max_batch_size` 25，逐則呼叫 API（Mailjet 單次可帶多則，但逐則才能精確分類重試與去重）。

### 14.2 推播（`PUSH_QUEUE` → FCM HTTP v1，v1.1 C-FBK-01）

- 觸發（D-18，已決定）：新公告（T-FBK-01）、題目開放（T-LIVE-01）、自己的教師申請被核准或退回（S-AUTH-04，22.33；直接投遞，受 `notify_prefs.teacher_application` 控制）。**點名不推播**（手動開放、建立即開放、排程自動開放皆不推）；學生在首頁（點名單 `show_on_home`）或課程內看到點名。題目開放時，**已在線（WS 連線中）的使用者不推**，由 DO 提供在線名單排除。
- consumer 以 Service Account 簽 JWT 換取 OAuth token（快取於 KV 50 分鐘），每則 FCM 請求一個 device token；`UNREGISTERED` / `INVALID_ARGUMENT` 時刪除該 token。
- 推播內容不含答案、成績；只含課程名稱與標題，App 開啟後再以 API 取資料。
- 直接投遞（不經 fanout）的事件（22.23）：`alert`（每日學習預警，給課程教師與助教，只帶新預警人數，深連結 `/courses/{cid}/stats/alerts`）與 `care`（教師的關懷訊息，給單一學生，內容是教師自己寫的文字，不提「預警」）。由 producer 直接送 `deliver` 訊息（`enqueueDeliveries`），不受 `notify_prefs_json` 開關影響。考卷補考開始的 `makeup`（22.32，只給當事學生）也是直接投遞，但**受** `exam_makeup` 開關控制：關閉的學生不送。
- 使用者可於 `notify_prefs_json` 關閉各類推播（S-AUTH-02）。
- Web 推播（A-15，FCM web）：瀏覽器或已安裝的 PWA 在 設定 › 通知 按「開啟通知」（瀏覽器只在使用者點擊時才會問權限，所以不像手機 App 登入後自動問）後登記 FCM token（`PUT /me/push-tokens/{token}`，`platform: web`，`device_tokens.platform` 為 `ios`／`android`／`web`，migration 0003）。送出時 `fcmMessage` 多帶 `webpush`（`TTL`、`Urgency`、`Topic`），其餘與手機相同。Firebase JS SDK 自行託管在 `web/firebase/`（CSP 不連 gstatic，只多允許 `fcmregistrations`／`firebaseinstallations.googleapis.com`），只在開啟通知或已允許時才載入；顯示通知與點擊開頁由 App 自己的 service worker（`web/sw.js`）處理，頁面開著時改成 App 內的提示。鎖定畫面「題目開放中」不適用 Web（登記會被拒絕）。設定值（`FCM_WEB_*`）見 `docs/runbook-push.md` §8；沒填 VAPID 金鑰就沒有網頁推播。

### 14.3 去重與重試

- 所有 consumer：`max_batch_size` 25、`max_retries` 5、DLQ；處理前查 `queue_dedupe`，處理成功後記錄。
- dedupe key 範例：`push:announce:<nid>:<uid>`、`push:alert:<cid>:<台北日期>:<uid>`、`push:care:<alert_id>:<episode>:<uid>`、`mail:activate:<uid>:<token_id>`。

---

## 15. 匯出（CSV / Excel）

| 匯出類型（kind） | 內容 | 格式 | 功能 |
|---|---|---|---|
| `attendance` | 每生一列，歷次點名狀態與準時／遲到／未到／請假次數 | CSV（MVP）、xlsx（v1.1） | T-ATT-07 |
| `grade_summary` | 每生一列：出席率、作答率、答對率（D-08：不算加權總成績） | CSV、xlsx | T-GRD-04、T-GRD-05、T-GRD-06 |
| `weighted_grades` | 每生一列：各計分項目得分率（%）與平時成績；沒有資料的項目在欄名註明「未納入」（22.17） | CSV、xlsx | T-GRD-08 |
| `activity_result` | 單題所有學生回答（匿名題不含身分） | CSV、xlsx | T-LIVE-12 |
| `exam_scores` | 每生總分與各題得分，最後附作答監控十一欄（離開次數、可疑離開次數、累計離開秒數、作答裝置數、裝置類型、其他紀錄、監控資料，以及交卷後的離開次數、離開秒數、其他紀錄數、不在全螢幕秒數，22.28） | CSV、xlsx | T-EXAM-06、T-EXAM-09 |
| `peer_result` | 互評平均、排名、評論（可隱藏評分者） | xlsx | T-PEER-05（v2） |
| `roster_groups` | 分組名單 | CSV | T-ROS-11（v2） |
| `homework_zip` | 全班作業打包 | zip | T-HW-02（v2） |

**流程**：`POST /courses/{cid}/exports` → 寫 `export_jobs(queued)` → `EXPORT_QUEUE` → consumer：以 cursor 分批讀 D1（每批 500 列）→ 串流寫入 R2 multipart → `done`。匯出只讀 D1，**只納入 `closed` 的活動與點名單**；單一活動匯出（T-LIVE-12）在結算完成前回 409 `live.errSettling`，課程層匯出在檔頭註明「進行中的活動未納入」。匯出不需要觸發任何轉存。前端在「下載紀錄」（T-GRD-07）輪詢狀態。小型匯出（< 2,000 列 CSV）可同步產生直接回傳（A-12）。

**格式規則**
- 依學生編號（`seat_no`）排序（GRD 規則）。
- CSV：UTF-8 含 BOM、CRLF、RFC 4180 引號。
- xlsx：以 `fflate` 串流壓縮自行產生 SpreadsheetML（inline string，不用 sharedStrings），避免載入大型函式庫超出 Worker 體積與記憶體（A-16）。
- 公式注入防護：開頭為 `= + - @ \t \r` 的字串前置 `'`。
- 檔名：`<課程名>_<類型>_<YYYYMMDD-HHmm>.csv`，以 RFC 5987 `filename*` 編碼中文。
- 匯出寫 audit（誰、哪門課、哪種資料）。

---

## 16. Flutter 前端架構（app/）

### 16.1 平台、建置與 Web 部署（A-05）

- 單一程式碼：iOS、Android（手機、平板）、Web（桌面瀏覽器與平板瀏覽器），以及 macOS、Windows 桌面 App（§22.83）。Linux 桌面不在範圍。
- Web 建置成整站 Worker 的 Static Assets（4.2）：`scripts/build-site.sh <env>` 呼叫 `tool/build_web.sh --mode root --env <env>`，再與管理後台合併到 `build/site`。
- 環境以 `--dart-define-from-file=build/dart-defines.json`（`tool/defines.dart` 由 `api/wrangler.jsonc` 產生）注入 `API_BASE`（API origin，不含路徑；空字串＝同源）等公開值；**用戶端一律在 `API_BASE` 後面接 `/api/v1`**，WebSocket 由 `API_BASE` 換成 `wss://`（同源時用 `Uri.base` 的 host）再接 `/api/v1/courses/{cid}/live/ws`。原生 App 的 `API_BASE` 必為完整 origin。

**兩種掛載模式**（`tool/build_web.sh --mode root|route --prefix /app --env <env>`）

| | 根模式 | route 模式（前綴預設 `/app`，可設定） |
|---|---|---|
| 使用時機 | 所有環境（整站 Worker 的根目錄，A-21） | 目前未使用（App 掛在子路徑時才需要） |
| `flutter build web` | `--base-href /` | `--base-href /app/`（前綴＋結尾斜線） |
| 資產目錄 `build/site/` | `index.html`、`main.dart.js`…直接在根 | 全部放在 `build/site/app/`；另把同一份 `index.html` 複製到 `build/site/index.html` |
| SPA fallback | `not_found_handling: single-page-application` 對未命中的導覽請求回 `/index.html` | 同一設定回 `/index.html`（即複製的那份，內含 `<base href="/app/">`，因此後續資產請求都走 `/app/...` 並命中） |
| `/app` 與網域根 | — | `/app` 由 `html_handling: auto-trailing-slash` 轉到 `/app/`（因 `app/index.html` 存在）；網域根 `/` 由 zone Redirect Rule 302 到 `/app/` |
| `_headers` | `/*` 套用 7.1 的 CSP（W 階段 API origin） | `/*` 套用 7.1 的 CSP（D 階段） |

**為何選「資產放在前綴路徑下」而不是「Worker 剝掉前綴」**：Workers Route 不改寫路徑，`<domain>/app/main.dart.js` 進到 App Worker 時路徑仍是 `/app/main.dart.js`。把資產實際放在 `build/site/app/` 讓 Static Assets 直接命中，**不需要任何 Worker 程式**（不設 `run_worker_first`，靜態檔請求不計 Worker 呼叫、沒有自寫路徑處理的錯誤面），`_headers` 也照常生效。剝前綴需要 `run_worker_first: true` 與自寫 `fetch` 轉送 `env.ASSETS.fetch`，每個靜態檔都要跑 Worker，換來的只是少一份 `index.html` 複本，不划算。
- 驗證：M0-F07 的完成條件檢查深層連結 `/app/courses/x` 回傳的 HTML 含 `<base href="/app/">`、`/app/main.dart.js` 回 200。
- 建置命令：`flutter build web --wasm --no-web-resources-cdn --base-href <base> --dart-define-from-file=build/dart-defines.json`；`tool/build_web.sh` 依模式搬移產物、產生 `_headers`。
- Web 與 API 同一個 Worker，一起部署與回滾（18）。

### 16.2 狀態管理：Riverpod（A-17，已定）

| 選項 | 評估 |
|---|---|
| **Riverpod（採用，搭配 riverpod_generator）** | `AsyncValue` 天然對應 loading／error／data 三態，符合本專案每個畫面都要四種 UI 狀態的要求；provider 可在測試中 override（API、時鐘、LiveSocket），widget test 不需 mock 整棵樹；`family` 以 courseId／activityId 參數化，切換課程自動釋放；不依賴 BuildContext，WebSocket 事件可直接更新 provider。 |
| Bloc | 事件／狀態分離清楚，但每個功能需 event、state、bloc 三組類別，CRUD 畫面多時樣板碼過量。 |
| Provider + ChangeNotifier | 簡單，但缺乏非同步狀態與參數化 provider，即時資料容易產生不一致。 |

**慣例**
- Repository（`data/`）回傳 `Future<T>` 或 `Stream<T>`，錯誤一律轉成 `AppError`。
- 畫面狀態用 `@riverpod class XxxController extends _$XxxController`（`AsyncNotifier`）。
- 即時資料：`liveCourseProvider(courseId)` 訂閱 `LiveSocket`，把 WS 事件 reduce 成 `LiveState`（不可變，freezed）。
- 模型：`freezed` + `json_serializable`，欄位 snake_case 對應。

### 16.3 目錄結構

```
app/
├─ lib/
│  ├─ main.dart  app.dart
│  ├─ core/
│  │  ├─ config/          # env、/config 取得的政策值
│  │  ├─ network/         # api_client.dart（dio）、interceptors/、token_store*.dart
│  │  ├─ realtime/        # live_socket.dart、live_protocol.dart（訊息型別）
│  │  ├─ errors/          # app_error.dart、error_code_mapper.dart
│  │  ├─ layout/          # breakpoints.dart、adaptive_scaffold.dart、list_detail.dart
│  │  ├─ routing/         # router.dart、guards.dart、routes.dart
│  │  └─ platform/        # geolocation、image picker、secure storage 的平台抽象
│  ├─ features/
│  │  ├─ auth/ courses/ roster/ attendance/ activities/ live/
│  │  ├─ exam/ peer/ grading/ stats/ exports/ announcements/ assignments/ settings/ admin/
│  │  └─ <feature>/{data, domain, application, presentation}
│  ├─ shared/widgets/     # AsyncView、EmptyView、ErrorView、ConfirmDialog、ProjectorText…
│  └─ l10n/               # app_zh_TW.arb（主）、app_en.arb（C-AUTH-05，v1.1）
├─ test/                  # unit、widget、golden（三種斷點）
├─ integration_test/
├─ web/                   # index.html 模板（base href 由 --base-href 注入）
└─ tool/check_error_codes.dart  build_web.sh（根／route 模式、_headers）
```

主要套件：`flutter_riverpod`、`riverpod_annotation`、`go_router`、`dio`、`freezed`、`json_serializable`、`flutter_secure_storage`、`web_socket_channel`、`geolocator`、`image_picker`、`file_picker`、`fl_chart`、`intl`、`flutter_localizations`、`connectivity_plus`、`uuid`、`firebase_messaging`（v1.1，僅原生）。

### 16.4 路由（go_router）

```
/login  /register  /activate  /reset-password  /verify-email
/courses                                   課程列表（S-CRS-02）
/courses/join                              輸入加課碼（S-CRS-01）
/courses/:cid                              課程首頁（依課程角色切換 staff / student 殼）
  ├─ /live                                 學生即時作答頁（S-LIVE-*）／教師課堂互動（T-LIVE-*）
  ├─ /live/projector                       投影模式（T-LIVE-09，全螢幕）
  ├─ /activities  /activities/new  /activities/:aid  /activities/:aid/edit  /activities/:aid/review
  ├─ /attendance  /attendance/:atid  /attendance/:atid/projector
  ├─ /roster  /roster/import  /groups  /tas
  ├─ /stats  /exports
  ├─ /announcements  /assignments  /assignments/:hid
  └─ /settings
/me  /me/password  /me/notifications
/admin/users  /admin/audit
```

- `redirect` 守衛：系統交來的完整網址先去掉主機名稱，再套用以下規則（§22.98）；未登入 → `/login?from=`；課程角色不符 → `/courses`；全域 `ta` 帳號進學生頁 → 導回（C-AUTH-03）。
- 教師與助教的課程導覽是五組，學生維持原本的分頁；分支與網址兩者相同（22.112）。
- 課程角色由 `courseRoleProvider(cid)`（`GET /courses/{cid}` 回傳的 `my_role`）提供；後端仍會檢查，前端守衛只為體驗。
- 使用 `StatefulShellRoute` 讓課程內分頁保留各自的捲動與狀態。
- Web 使用 path URL strategy（`usePathUrlStrategy()`），路由相對於 `<base href>`（route 模式下 `/app/courses/x` 對應 go_router 的 `/courses/x`）；Static Assets 的 SPA fallback 處理深層連結（16.1）。

### 16.5 Adaptive layout 斷點（C-SYS-02）

依 Material 3 window size class：

| 類別 | 寬度 | 典型裝置 | 導覽 | 版面 |
|---|---|---|---|---|
| compact | < 600 dp | 手機 | 底部導覽列（浮在頁面上的膠囊，離左右邊 16 dp，iOS 上往下沉進底部安全區、避開橫條；內容從它後面捲過，捲到底時最後一項停在它上方；Android 的系統導覽列透明，按鈕深淺跟著 App 的主題；課程內分頁為標題下的分頁列，高 48 dp，選中分頁自動捲入畫面；教師的分頁列是五組，組內頁面在其下一列，22.112） | 單欄；清單 → 推入詳情頁 |
| medium | 600～839 dp | 直向平板、小視窗 | NavigationRail | 單欄加寬；表單兩欄；680 dp 起 list-detail 雙欄（清單佔 40%，至少 280 dp、至多一半） |
| expanded | 840～1199 dp | 橫向平板、展開的摺疊機、筆電 | NavigationRail（960 dp 起展開標籤；網頁版 840 dp 起） | list-detail 雙欄（例：點名清單 ＋ 學生詳情；題庫 ＋ 編輯器） |
| large | ≥ 1200 dp | 桌面瀏覽器、教室電腦 | 常駐 NavigationDrawer | 三欄：導覽 ＋ 清單 ＋ 詳情；即時控制台可並排「圖表＋名單＋控制」；頁面用滿導覽右邊的全部寬度（22.110） |

- list-detail（`core/layout/list_detail.dart`）從 680 dp 起雙欄（更窄時兩欄都太擠，照 compact 用一欄；半開的摺疊機與轉軸從 medium 起就分欄）；頁面以 `ListDetail.isSideBySide` 判斷點選時要推入詳情頁還是顯示在右欄。摺疊機半開（`DisplayFeature` fold、`postureHalfOpened`）或雙螢幕的轉軸（hinge）由上到下穿過畫面時，分欄線對齊摺痕，轉軸遮住的區域不放內容；平放的摺疊機、橫向摺痕、或任一欄會小於 200 dp 時照一般寬度。
- 最上層目的地：首頁、課程、題目、課表（各一個 `StatefulShellRoute` 分支）。帳號不在其中，由每個最上層頁面右上角的頭像開啟（22.74）。
- 斷點只在 `core/layout/breakpoints.dart` 定義；畫面以 `AdaptiveScaffold` 與 `LayoutBuilder` 取得類別，不在個別畫面寫死數字。
- **投影模式**（T-LIVE-09、SYS 規則）：不論斷點，使用放大字級（`textScaler` × 1.6）、高對比主題、無 hover 依賴、按鈕最小 56 dp。
- 學生作答主要在 compact；送出按鈕固定在底部安全區，避免鍵盤遮擋。
- 支援系統字級放大到 200% 不破版（golden test 檢查）。

### 16.6 API client 與 token 處理

```
dio
 ├─ IdempotencyInterceptor   對標記 idempotent 的請求附 Idempotency-Key（由呼叫端產生並在重試時沿用）
 ├─ RefreshInterceptor       native：送出前若 access 已過期，先等同一個單飛 refresh（每個 token 最多試一次）；
 │                           401 auth.errTokenExpired → 單飛（single-flight）refresh → 重送原請求一次
 ├─ AuthInterceptor          native：附 Bearer；web：不附，Web adapter 設 withCredentials=true（跨 origin 時 cookie 才會送出）
 └─ ErrorInterceptor         DioException → AppError(code, retryAfter)
```

- `TokenStore` 介面兩種實作，以條件 import 切換：
  - `WebTokenStore`（cookie 模式）：不存任何 token。同源（D 階段）時以 `uc_session`／`uc_access` 提示 cookie 判斷登入與是否先 refresh；跨 origin（W 階段）讀不到 API 主機的 cookie，改為啟動時直接 `GET /api/v1/me`，並以 login／refresh 回應的 `access_expires_at` 排程主動 refresh。兩種情況都以 401 單飛 refresh 作為最後防線。
  - `MemoryTokenStore`（示範模式與測試）：access 與 refresh 只在記憶體，頁面重新整理即清空並導向登入。
  - `NativeTokenStore`：access（連同到期時間，`ACCESS_TTL_NATIVE`）與 refresh 都存 `flutter_secure_storage`（iOS `first_unlock_this_device`、Android `encryptedSharedPreferences`）；啟動時載入仍有效（離到期超過 1 分鐘）的 access，過期的刪除；另存 `device_id`。
- 登入 body 帶 `client: kIsWeb ? "web" : "native"`。
- `API_BASE` 與目前頁面不同 origin 時，dio 走 CORS；所有自訂標頭（`Idempotency-Key`）都已在後端預檢允許清單內（6.8.2）。
- refresh 單飛：同時多個 401 只發一次 refresh，其餘等待結果；refresh 失敗（`auth.errSessionRevoked`）→ 清除 token、導回登入並顯示「已在其他裝置登出或工作階段失效」。
- 原生 App 啟動：有仍有效的 access → `GET /me`；否則有 refresh → refresh，回應的 `user`（與 `GET /me` 相同）直接當登入狀態，不再打 `/me`；Web 啟動：同源且無 `uc_session` → 直接顯示登入；其餘情況 `GET /me`（401 → 登入）。
- 原生 App 不設 cookie jar，避免與 Bearer 混用（後端也會在有 Bearer 時忽略 cookie）。

### 16.7 WebSocket 重連

- `LiveSocket(courseId)`：狀態 `idle → connecting → open → reconnecting → closed`，以 `StreamController<LiveEvent>` 對外。
- 連線：先 `POST /api/v1/courses/{cid}/live/ticket`，再以 `WebSocketChannel.connect(uri, protocols: ['unicou.v1', 'ticket.$jwt'])`（Web 與原生同一 API）；`uri` 由 `API_BASE` 推導（16.1），永遠在 `/api/v1` 下。
- 重連策略、seq 補送、輪詢後援見 10.8；`AppLifecycleState.resumed` 與 `connectivity_plus` 連線恢復時立即重連並送 `hello{last_seq}`。
- 時鐘偏移：每則訊息 `ts` 與本機時間差取中位數（補送的事件 `replay: true` 與重複而丟棄的事件不算），倒數顯示用 `server_now = local_now + offset`（C-SYS-03）。
- 原生 App 進入背景超過 30 秒主動斷線（省電，iOS 也會中斷），回前景時重連並取 snapshot。

### 16.8 離線與錯誤處理

- **不支援離線作答／簽到**：作答與簽到依賴伺服器時間（C-SYS-03），離線時按鈕停用並顯示「目前離線」。按下之後才斷線的送出意圖會保存並補送（22.47）。
- **送出重試**：作答、交卷、簽到在呼叫端先產生 Idempotency-Key 並保存於 provider 狀態；網路錯誤或 5xx 時自動重試 3 次（1、2、4 秒），使用者手動重試也沿用同一 key；仍連不上時改由背景補送（22.47），是否逾時由伺服器收到時判定。
- 作答草稿（S-EXAM-01；即時題目同樣適用，22.47）：以 userId + activityId 為 key（同一台裝置換帳號不互相覆蓋）、輸入停頓 400 ms 後才寫入（離開頁面、App 進背景與交卷前立即寫入）；寫入失敗要顯示警告而非吞掉；作答列顯示「已儲存 hh:mm」。考卷另以每 60 秒、換題（距上次 60 秒以上）、App 進背景及離開頁面時把草稿送到伺服器（22.70，盡力而為、不阻擋作答）。原規則：每題作答變更時存本機（原生 secure storage 之外的一般儲存，Web `localStorage`，以 activityId 為 key，不含其他使用者資料），重整或閃退後恢復；交卷成功即清除。
- 唯讀資料（課程列表、題庫）只做記憶體快取（Riverpod `keepAlive` + 5 分鐘），不做持久化離線快取（A-18 之外不擴充）。
- 429：讀 `retryAfter` 顯示倒數並暫停該操作。
- 503 `common.errUnavailable`：不登出，顯示「服務暫時無法使用」並允許重試。

### 16.9 i18n 與錯誤碼翻譯

- `flutter gen-l10n`，主語系 `zh_TW`，v1.1 加 `en`（C-AUTH-05）。
- 後端錯誤碼 `attendance.errClosed` → ARB key `err_attendance_errClosed`（`.` 轉 `_`，前綴 `err_`），由 `ErrorCodeMapper` 查表；未知碼顯示通用訊息。
- 後端 `scripts/export-error-codes.ts` 產生 `error-codes.json`（隨 `/error-codes` 提供，也作為 CI artifact）；前端 CI 的 `tool/check_error_codes.dart` 比對 ARB，缺任何一個翻譯即失敗。
- zod issue message 也是 i18n key，`fields` 內的值同樣映射到表單欄位錯誤。
- **用詞**（一個概念一個詞，中英文都一樣）：
  - 「測驗」是課程裡的區塊（分頁、清單、作答頁標題、統計）；「考卷」是老師出的一份、學生開啟與交出的那一份（題數、配分、成績來源）；「考試」只指應考這件事本身（考試時段、考試防護與 SEB／Take a Test 的提示），以及學習計畫裡學生自己記的考試日期。英文一律 exam。
  - 同一個目的地同一個名稱：課程的「題目」（教師為「題庫」）、「學生名單」（不叫成員）、「帳號」（右上角頭像與頁面標題一致）。
  - 「發布」是讓作業、公告出現（英文 publish／post）；「公布」是讓正解、結果、成績給學生看（英文 reveal／release）。
  - passkey 一律「通行密鑰」（與管理後台一致）。
  - 電子郵件地址目前仍寫「Email」，與「學校信箱」並存；統一為「信箱」待既有測試更新後再改。

### 16.10 主要畫面 UI 狀態

| 畫面（功能 ID） | loading | empty | error | success |
|---|---|---|---|---|
| 登入（C-AUTH-01） | 按鈕轉圈、表單停用 | — | 欄位錯誤；`auth.errInvalidCredentials`；429 倒數 | 依角色導向課程列表 |
| 啟用帳號（D-13） | 驗證連結中骨架 | — | 連結過期 → 「重寄啟用信」按鈕 | 設定密碼後自動登入 |
| 課程列表（S-CRS-02） | 卡片骨架 3 張 | 學生：「輸入加課碼加入課程」；教師：「建立第一門課」 | 重試按鈕 | 卡片／expanded 以上為表格 |
| 加入課程（S-CRS-01） | 送出中 | — | 碼錯誤、已停用、失敗過多（429） | 進入課程首頁 |
| 名單（T-ROS-03） | 表格骨架 | 「匯入名單」「單筆加入」兩個入口 | 重試 | 依編號排序、可搜尋、cursor 無限捲動 |
| 名單匯入（T-ROS-02） | 解析中進度 | 檔案無資料列 | 逐列錯誤標示（格式、重複學號） | 預覽摘要（新建／既有／錯誤）→ 確認 → 完成數 |
| 點名控制台（T-ATT-02～08） | 名單骨架 | 未建點名單：「開始點名」 | 開放失敗、GPS 定位失敗（教師端）、WS 中斷橫幅 | 倒數、準時／遲到／未到計數即時更新；疑似場外標橘色；expanded 以上顯示地圖 |
| 學生簽到（S-ATT-01/02） | 取得定位中、送出中 | 目前無開放點名 | 未授權定位（引導至設定）、已關閉、碼錯誤、離線 | 顯示「準時／遲到」與伺服器時間；疑似場外提示「已送出，教師將確認」 |
| 題庫（T-QST-01） | 清單骨架 | 「新增題目」「快問快答」 | 重試 | 依章節分組，顯示狀態徽章 |
| 出題編輯器（T-QST-02～11） | 載入題目 | — | 欄位驗證、`rev` 衝突（「題目已被其他人修改，重新載入」） | 儲存成功提示；可直接播放 |
| 即時控制台（T-LIVE-01～10） | 連線中 | 無開放中題目：課堂頁（22.111） | WS 中斷橫幅（重連中；暫停自動重試時才有「立即重連」）、開放失敗 | 倒數、作答人數／名單、圖表、公布正解、抽點 |
| 投影模式（T-LIVE-09） | 大字「連線中」 | 「等待題目」 | 小型角落提示，不遮擋 | 大字圖表；姓名預設隱藏（D-21） |
| 學生作答（S-LIVE-01～08） | 題目載入、送出中（按鈕鎖定防連點） | 「目前沒有進行中的題目」 | 已關閉、時間到、已作答不可修改、上傳失敗重試 | 題目頂端對齊；作答後頂部顯示 success 色回條「已作答 時間」，文字答案改為唯讀引文；開放修改時可再編輯；公布後顯示正解（S-LIVE-09） |
| 檢討頁（T-LIVE-11） | 圖表骨架 | 無人作答 | 重試 | 分布圖、作答名單（匿名去識別）、開放式回答牆 |
| 計分考卷作答（S-EXAM-01） | 題目載入 | — | 時間到自動交卷失敗 → 保留草稿並重試 | 作答中：剩餘時間與「作答進度 x / y 題」固定在頁首（最後 5 分鐘倒數轉磚紅），考卷頂端對齊；交卷確認頁；交卷後頂部顯示 success 色回條「已於 時間 交卷」，答案改為唯讀；得分（公布後，S-EXAM-02） |
| 批改（T-EXAM-05） | 逐題載入 | 無問答題需批改 | 分數超過配分、`rev` 衝突 | 進度條（已批／總數） |
| 統計（T-GRD-01～04） | 表格骨架 | 尚無活動或點名 | 重試；大型課程 202「計算中」 | 表格＋排序；可匯出 |
| 匯出與下載紀錄（T-GRD-05～07） | 建立中 | 尚無匯出紀錄 | 失敗原因（error_code） | 狀態輪詢 queued → done，下載按鈕 |
| 公告（T-FBK-01、S-FBK-01） | 清單骨架 | 「尚無公告」 | 附件下載失敗重試 | 依時間排序、附件下載 |
| 作業（T-HW-01、S-HW-01） | 清單骨架 | 「尚無作業」 | 檔案過大、逾期、上傳中斷 | 學生：已繳時間與檔名、可重傳；教師：繳交清單 |
| 設定（C-AUTH-02、S-AUTH-02） | — | — | 舊密碼錯誤、近期登入要求 → 重新登入 | 儲存提示 |

共用元件：`AsyncView<T>(value, data:, empty:, error:)` 統一四態；`ErrorView` 顯示翻譯後訊息、重試按鈕。

---

## 17. 測試策略

### 17.1 後端

| 層級 | 工具 | 範圍 |
|---|---|---|
| 單元 | vitest（Node 環境） | `lib/`、DO `policies/` 純函式：遲到分類、計分（全對／獨立計分、小數）、GPS 距離、動態碼、cursor、CSV 公式注入、作答接受規則 |
| 整合 | `@cloudflare/vitest-pool-workers` | `app.request(path, init, env)` 打真實路由；`applyD1Migrations` 於 setup；D1、KV、R2、DO、Queue 皆為 Miniflare 實體 |
| DO | `runInDurableObject`、`runDurableObjectAlarm` | 結束觸發（手動、倒數、閒置上限、課堂結束、課程刪除）、closing 寬限邊界、封存、分批轉存與 cursor 續傳、驗證與 mismatch 重跑、status outbox、purge、alarm 多工、hibernation 後計數重建、重啟恢復、idempotency |
| 部署後 smoke | 手動（`docs/runbook-launch.md` §5） | 真實登入 refresh、深層連結 |
| 權限矩陣 | 表格驅動 | 每條路由 × {匿名、student、課程 student、ta、owner、他課 owner、admin}，期望狀態碼表與路由表同步（缺列即失敗） |
| 合約 | zod schema 快照 | 回應形狀變更需同步更新前端 |
| 壓力 | k6（`loadtest/`） | 見 17.4 |

**必測情境（節錄）**
- Refresh：正常旋轉、60 秒內重放回同一對、超過寬限重放作廢 family、web／native 通道互換被拒、D1 故障回 503。
- Cookie 與 Bearer 共存：同時帶兩者以 Bearer 為準；cookie 請求缺 Origin 被 sameOriginGuard 擋；`client=web` 無 Origin 被拒。
- CORS／Origin：`APP_ORIGINS` 為空時 `OPTIONS` 404 且無任何 `Access-Control-*`；白名單 origin 得到精確的 `Allow-Origin`、`Vary: Origin`、credentials；非白名單（含同 site 的其他 `*.workers.dev` 主機、`null`、尾端多斜線、大小寫變體、`http://`）不得到 CORS 標頭且寫入被 403；`Sec-Fetch-Site: same-site` 但 Origin 不在白名單被擋；錯誤回應也帶 CORS 標頭；WS upgrade 的 Origin 用同一份白名單；啟動檢查拒絕含 `*` 的 `APP_ORIGINS`；兩個 `uc_rt` cookie 被拒。
- Idempotency：同 key 同 body 回相同結果且只寫一次；同 key 不同 body 422；不同 key 依 allow_revise 判定。
- 並發：300 個並行 `submitAnswer` 後 DO 計數 = 300、開放期間 D1 `responses` 筆數 = 0；結算後 D1 筆數 = 300、`status='closed'`、`response_count=300`。
- 結算：每個 chunk 後注入 DO 重啟仍收斂；D1 故障時退避、進入 `flush_failed`、恢復後 `closed`；人為讓 D1 筆數不符時驗證語句不生效並從頭重跑；重複 `close` 與倒數同時到期只結算一次；再次開放後未修改的答案保留批改、修改的答案清除批改；sweeper 對卡住的單位呼叫 `settle()` 且從不直接寫狀態；讀取路由在 `flushing → closed` 切換瞬間兩邊都回完整資料。
- 時間：假時鐘驗證準時／遲到邊界（`=` 邊界屬準時）、倒數到期自動關閉、寬限 1.5 秒。
- 匿名：匿名題的 `/responses`、匯出、WS 推送皆不含 user_id／姓名。
- 統計快取：學生 A 的 `/me/stats` 不會被學生 B 讀到（鍵含 user id）；未授權請求不觸及 `caches.default`；`stats_rev` 遞增後讀到新值；回應對瀏覽器為 `private, no-store`。
- 上傳：sniff 不符拒絕、超過大小 413、token 重放 409、他人檔案不可引用。
- 測試設定承襲：`ENVIRONMENT=test`、測試專用 `SECRET_KEY`、限流略過（另有專門測限流的測試開啟）、`testTimeout` 30 秒、queue `maxBatchTimeout: 1`。

### 17.2 前端

| 層級 | 範圍 |
|---|---|
| 單元 | `ErrorCodeMapper`、`LiveState` reducer（事件序列 → 狀態）、退避計算、時鐘偏移、refresh 單飛 |
| Widget | 每個主要畫面的四態（以 provider override 注入 loading／empty／error／data） |
| Golden | 三個斷點（390、800、1280 寬）× 主要畫面；字級 200% |
| 整合（integration_test） | 以本機 `wrangler dev` 跑：登入 → 加課 → 簽到 → 作答 → 教師看到計數 |
| i18n 檢查 | `dart run tool/check_error_codes.dart` |

### 17.3 端到端（跨 repo）

- 部署前在本機以 Flutter Web build 跑 integration_test（Chrome headless）一條「一堂課」主流程（MVP 定義）。

### 17.4 壓力測試（M3 驗收）

- k6：300 VU 各自登入（預先建立測試帳號）、建立 WS、等待 `activity.opened`、在 10 秒視窗內隨機送出。
- 指標：送出 p95 < 400 ms、p99 < 1 s；錯誤率 0（429 也算失敗）；結算後 D1 `response_count` = 300；倒數結束到 `activity.settled` < 5 s；staff 收到 300 計數延遲 < 1.5 s；DO CPU 時間。
- 另跑「20 個課程同時結束」與「300 人 × 50 題考卷結束」，記錄轉存期間其他課程 D1 查詢的 p95（10.9）。
- 同樣跑點名：300 人 30 秒內簽到。

---

## 18. CI/CD

做法與 UniBooks 相同：一個 Worker、一份設定；CI 只做檢查，部署在本機以 `npm run deploy` 執行。

### 18.1 檢查（`.github/workflows/ci.yml`，每次 push `main` 與 PR）

```
api：    npm ci && npm run check:static（lint、typecheck、format、migration 檢查）；npm run error-codes:check；actionlint
api-tests：npm test -- --shard=N/4（4 台平行，各有自己的 Postgres；本機 npm run check ＝ check:static ＋ 全部測試）
app：    flutter pub get && build_runner && dart format --set-exit-if-changed && flutter analyze
         dart run tool/check_error_codes.dart --codes ../api/error-codes.json
app-tests：flutter test --exclude-tags golden（依檔案清單分 3 台平行）
goldens：macOS，flutter test --tags golden
admin：  npm ci && npm run check（astro check + build）
site：   npm ci && npm run check（astro check + build + 測試）
bundle： npm run build:site（Flutter Web + Astro）→ wrangler deploy --dry-run（整站可部署）
ci：     彙總：以上工作全部通過才通過（integration 尚非必要，不計入）
```

### 18.2 部署（本機，`api/`）

```
npm run deploy:first   # 第一次：build:site → wrangler deploy（依名稱建立 D1／KV／R2／Queue）→ migrate:remote
npm run deploy         # 之後：build:site → migrate:remote（先 migrate，migration 必須向後相容）→ wrangler deploy

build:site     = scripts/build-site.sh production（Flutter Web 讀 wrangler.jsonc vars，API_BASE 為空；Astro 以 /api/v1）
migrate:remote = wrangler d1 migrations apply UNICOU_DB --remote
原生 App：tool/build_native.sh android|ios（defines.dart --production → 混淆、分離除錯符號的 appbundle / ipa）→ 內測軌道（A-19）；API_BASE＝SITE_ORIGIN
```

- Worker secrets（`SECRET_KEY`、`EMAIL_API_KEY`、`EMAIL_API_SECRET`、`FCM_SERVICE_ACCOUNT`、`SENTRY_DSN`）以 `wrangler secret put` 預先設定。
- vars 寫在 `api/wrangler.jsonc`：`SMOKE_ENABLED=0`、`APP_ORIGINS=""`（本機以 `.dev.vars` 覆寫）；production 若 `SMOKE_ENABLED=1`，啟動檢查讓所有請求回 503。
- 錯誤碼合約：`app` 檢查直接讀 `api/error-codes.json`，後端改錯誤碼的同一個 PR 就會檢查前端翻譯。
- 版本相容：Web 與 API 同版出貨；後端 `/config` 的 `min_app_version` 管原生 App；不保留舊版 App 的相容路徑，破壞性變更時一併調高 `MIN_APP_VERSION`。
- 回滾：`wrangler rollback` 回上一版 Worker（API 與兩個前端一起）；D1 migration 不回滾（因向後相容）。

---

## 19. 可觀測性

| 面向 | 做法 |
|---|---|
| Request ID | 不做：不產生、不儲存每請求編號；錯誤監測交給外部服務（Sentry） |
| 結構化日誌 | 單行 JSON：`{ts, level, route, method, status, ms, user_id?, course_id?, code?}`；不記 body、token、座標、email |
| Workers Logs / Traces | `observability.enabled`；head sampling：production 10%；錯誤 100% |
| Analytics Engine `API_METRICS` | 每請求一點：blobs=[route, method, status_class, error_code]、doubles=[ms, d1_queries]、index=route |
| Analytics Engine `LIVE_METRICS` | 每個轉存回合：rows、ms、attempts；每次結算：觸發種類、封存到 `closed` 的時間、是否進入 `flush_failed`；每分鐘：連線數（staff／student）、送出數、拒絕數（依 code） |
| Sentry | 未處理例外、`flush_failed`、`live.flushMismatch`、`live.orphanUnit`、`live.statusLag`、Queue DLQ；`environment`、`release`（git sha） |
| 健康檢查 | `/api/v1/health`：D1 `SELECT 1`、KV 讀、版本 |
| 告警（建議） | 5xx 比例 > 1%（5 分鐘）；任何單位進入 `flush_failed`（`LIVE_FLUSH_FAILED_AFTER`）；sweeper 連續 3 次看到同一單位卡住；DLQ 有訊息；送出 p95 > 800 ms；登入失敗率突增；CORS 拒絕數突增 |
| 前端 | 錯誤畫面只顯示翻譯後的訊息（暫不做使用者自行回報機制）；原生 App 以 Sentry Flutter SDK 回報崩潰（不含 PII） |
| 每日一致性檢查（cron） | 抽查 `closed` 活動的 D1 實際筆數＝`response_count`；閒置期限已過仍未結算的單位（sweeper 應已處理，出現即告警）；`pending` 孤兒檔案；結果寫 Sentry breadcrumb 與 AE |

---

## 20. 待決策

> D-xx 為 `01-feature-list.md` 的產品待決策，本 SDD 一律依其建議預設設計，下表只補「技術優先級」與「設計上的落點」。A-xx 為本 SDD 新增的架構待決策。
> 優先級：**P0** 開工前（M0／M1）必須確認，影響資料模型或安全；**P1** 對應里程碑開工前確認；**P2** 可延後，預設值可直接上線。**已決定**＝使用者已確認（2026-11-19），不再變動。

### 20.1 產品待決策（D-xx）

| 編號 | 項目 | 優先級 | 採用的預設值 | 設計落點 |
|---|---|---|---|---|
| D-13 | 預設密碼 | **P0（已採用）** | 不沿用預設密碼；~~寄一次性啟用連結~~ 2026-12 起不寄信：匯入／新增帳號為 90 天到期、可續期的邀請（22.36），以 Google／Apple 登入認領 | 6.7、`users.invite_expires_at` |
| D-03 | GPS 判定 | **已決定** | 教師座標為圓心；半徑預設 100 m，教師可逐張調整（50～500 m，建議值）；超出仍可簽到但標「疑似場外」，人工確認 | 10.12、`attendance_sessions.radius_m`、`ATT_GPS_RADIUS_*`、9.2 點名端點 |
| D-12 | 學號與帳號 | **已決定** | email 為登入帳號；學號存於每門課的 `course_members.student_no`，加入課程時綁定 | 8.3 course_members |
| D-05 | 匿名對教師可見 | **已決定** | 匿名作答者對任何人都不顯示：後端保留 user_id，但沒有任何 API、匯出或 WS 推送揭露；序列化層去識別 | 7 #37、10.7、12.2、15 |
| D-14 | 分組快照 | **已決定** | 播放（開放）時快照分組，之後異動不影響 | `activity_group_snapshots` |
| D-09 | 點名時窗預設 | **已決定** | 準時 3 分、遲到 5 分（教師可調） | 政策值表 |
| D-10 | 加課碼格式 | **已決定** | 6 碼大寫英數排除 0/O/1/I，無效期，可重設／停用 | `courses.join_code` |
| D-16 | 統計更新時機 | **已決定** | 即時計算（只納入已結算的活動與點名）＋CDN Cache API 版本鍵快取（`courses.stats_rev`），不做夜間批次 | 10.6、12.2、12.3 |
| D-02 | 問答字數上限 | **已決定** | 1,000 字，前後端一致驗證 | `TEXT_ANSWER_MAX_CHARS` |
| D-21 | 投影是否顯示姓名 | P1 | 預設不顯示，教師手動切換 | `activities.show_names` |
| D-11 | 助教帳號格式 | P1 | v1.1；email 登入，不造 `ta_` 帳號 | 6.6、T-AUTH-02 端點 |
| D-15 | 檔案格式與大小 | P1 | 圖片 jpg/png/webp/heic 10 MB；作業 100 MB；逾期禁止上傳 | 13.2、政策值表 |
| D-18 | 推播觸發範圍 | **P1（已決定）** | 新公告、題目開放、自己的教師申請審核結果（2026-12-09 加入，22.33）；點名不推播（題目開放時在線者不推） | 14.2 |
| D-19 | 學生歷史紀錄／免登入 | P1 | 歷史紀錄預設開；免登入作答不做 | `courses.student_history_enabled` |
| D-20 | 快問快答與題型邊界 | P1 | 快問快答 v1.1；不計分問卷＝題組問答 | `activities.kind` |
| D-06 | 多選計分 | P1 | 全對才給分；v1.1 可選獨立計分，不倒扣 | `settings_json.multi_scoring` |
| D-01 | 互評分數上限 | P1 | 1～30，預設 10 | `peer_criteria` CHECK |
| D-08 | 學期總成績加權 | P2 | 已決定（2026-12-03）：成績總表不變，另提供平時成績（22.17） | 15、22.17 |
| D-04 | 搶答 | P2 | 不納入，v2 候選 | 8.3 v2 預留 |
| D-07 | 作答監控閾值 | P2 | 已決定（2026-12-04）：離開 > 5 秒記可疑，只記錄不自動處置，作答頁明確告知 | 22.28 |
| D-17 | 回饋貼圖 | P2 | **已決定**：聽懂了／聽不懂／太快／太慢，v1.1 | 22.17 |

### 20.2 架構待決策（A-xx）

| 編號 | 項目 | 優先級 | 預設值（本 SDD 採用） | 備註 |
|---|---|---|---|---|
| A-01 | 認證通道 | 已定 | Web HttpOnly Cookie＋sameOriginGuard（W 階段加 CORS 白名單）；原生 Bearer＋secure storage | 6.1、6.2、6.8 |
| A-02 | DO 切分粒度 | **已決定** | 每門課一個 CourseLive DO，「一堂課」為 DO 內的 class_session | 10.1 |
| A-03 | DO 寫入策略 | **已決定** | 開放期間作答與簽到只存 DO SQLite（回應前已耐久，無週期性批次）；結束後 `closing → flushing → closed`，分批冪等轉存 D1、驗證筆數與 rev 總和才標 `closed`；`flush_failed` 退避重試；cron sweeper 補推 | 10.3、11.1、11.2 |
| A-05 | Web 部署 | **已決定** | 一個 Worker 服務整個站（同 UniBooks）：Flutter Web 與管理後台是 Static Assets，只有 `/api/*` 執行 Worker（`run_worker_first`）；兩個階段都同源 | 4.1、4.2、16.1、18 |
| A-06 | 寄信服務 | **已決定** | **2026-12 暫停**：目前不寄任何 Email，寄信程式與設定已移除（原設計：外部交易信 API 經 `EMAIL_QUEUE`，預設 Mailjet） | 14.1 |
| A-07 | 教師帳號開通 | **已決定（2026-12-09 恢復審核）** | 只有「自行申請」要審核：首次登入的歡迎頁選「我是教師」或學生在設定中申請 → `teacher_applications` 待審，帳號仍是完整的學生；所選學校的 school admin（未選學校者由平台 admin）核准後 `role=teacher`，退回附理由、可修改後再申請、可撤回。可信來源直接成為教師並關閉待審申請：學校帳號登入帶教師身分、校方選課名單、admin 改角色。教師也能用加課碼以學生身分加入他人課程（global ta／admin 仍不可）。（2026-11-26 曾改為免審核，見 22.33） | T-AUTH-01、S-AUTH-04、C-AUTH-10 |
| A-08 | 正式網域 | **已決定（網域名稱待定）** | 上線前以 `*.workers.dev` 開發與測試（W 階段）；上線時改用正式網域（D 階段），API `/api/*`、Admin `/admin/*`、App 其餘 `/*`；兩個階段的設定並存（4.1、4.4） | 網域名稱需在 D 階段切換（M4-B09）前決定 |
| A-20 | W 階段 Web 認證模式 | 已決定 | 一律 cookie；`WEB_AUTH_MODE=bearer` 後備模式已移除（App 與 API 同源，沒有 cross-site 的部署） | 6.8.3、R-18 |
| A-21 | App 掛載位置 | **已決定** | 根模式：App 在網域根 `/`，管理後台 `/admin/`，API `/api/*`（同一個 Worker） | 16.1；route 模式保留於 `tool/build_web.sh` |
| A-22 | W → D 過渡期 | P1 | 30 天：API 保留 `workers_dev: true`，`APP_ORIGINS` 暫留舊 App origin；期滿移除並提高 `min_app_version` | 4.1、R-21 |
| A-23 | 不限時活動的閒置上限與課堂結束規則 | P1 | `LIVE_IDLE_CLOSE`：最後一次作答或教師操作後 12 小時自動結束；課堂結束只關閉 `question`／`quick`；課堂開始滿 12 小時自動結束 | 10.3.2 |
| A-24 | 交易信供應商 | P0（M1 前） | Mailjet（與 UniBooks 相同，轉接器可替換） | 需確認寄件網域 SPF／DKIM／DMARC 與校園信箱送達率（R-09） |
| A-04 | 動態點名碼 | P1 | 後端實作，點名單選項 `code_required` 預設關；UI 是否露出由產品確認 | 原系統無此功能（ATT 規則），屬技術需求 |
| A-09 | 原生 App 的 Turnstile | P1 | 已不適用：App 以系統瀏覽器開 CycleUni 的登入頁（§22.86） | — |
| A-10 | 同課程同時開放的點名單 | P1 | 最多 1 張（partial unique index，含結算中） | 研究：同日多堂各自建立，但未說同時開放 |
| A-19 | App 發佈管道 | P1 | TestFlight／Play 內測軌道，正式上架時程另定 | |
| A-11 | 啟用連結 token 位置 | P2 | 放 URL fragment（`#token=`），不進伺服器日誌 | |
| A-12 | 統計與匯出同步／非同步門檻 | P2 | 作答 < 50,000 筆同步；匯出 < 2,000 列 CSV 同步，其餘 Queue | |
| A-13 | 作業大檔上傳 | P2 | 單請求 100 MB；有需要再改 R2 multipart | |
| A-14 | HEIC 處理 | P2 | 原生端轉 JPEG；後端仍接受 HEIC 原檔 | |
| A-15 | Web 推播 | P2 | 做（FCM web，使用者在設定按鈕開啟） | 見 14.2；設定值缺少時自動關閉 |
| A-16 | xlsx 產生方式 | P2 | 自寫串流 SpreadsheetML＋fflate | 體積與記憶體考量 |
| A-17 | 前端狀態管理 | 已定 | Riverpod | 16.2 |
| A-18 | 前端離線快取 | P2 | 只做記憶體快取與交卷草稿 | 16.8 |

---

## 21. 風險

| 編號 | 風險 | 可能性／影響 | 緩解 |
|---|---|---|---|
| R-01 | 校園 NAT：全校共用少數出口 IP（致理約 4 個），per-IP 限流與 WAF 規則誤擋 | 高／高 | 第 1 層已登入請求以 JWT 簽章驗出的 user id 計（5.3、7 #11），refresh 以 refresh family 計；剩下的未登入 per-IP 額度依全校同時上線估算（12.5）。WAF 路徑豁免只作用在 Edge 的 WAF 速率規則，對 Worker 內限流無效，仍需保留給 Edge 規則；壓測時模擬單一 IP |
| R-02 | DO 單執行緒成為熱點（大班、同時考卷＋快問） | 中／高 | 規模估算留 3 倍以上餘裕；`ROSTER_MAX=500`；壓測驗證；必要時把考卷移到獨立 DO（`exam:<aid>`） |
| R-03 | 活動結束後 D1 長時間無法完成轉存（D1 故障或配額），結果停在結算中 | 低／中 | 結算完成前讀取由 DO 回答；退避重試永不停止；`flush_failed` 告警；`closed` 只由驗證語句寫入；DO 副本在 `closed` 前絕不清除；sweeper 每分鐘補推；批改與匯出在結算完成前回 409 並在 UI 顯示「結算中」 |
| R-04 | D1 單庫容量（10 GB）與寫入吞吐；下課整點多門課同時結算造成寫入尖峰 | 中／中 | 作答 JSON 精簡；轉存分 chunk、每回合讓出、封存後隨機抖動（10.9）；DO 端資料 `closed` 後 24 小時清除；audit 保留 365 天；壓測量測其他課程查詢 p95；必要時依學期拆庫；容量監看與轉移到 Hyperdrive + Postgres 的準備見 `docs/database.md` |
| R-05 | GPS 偽造、代簽 | 高／中 | 只標記不拒絕、人工確認（D-03）；可選動態點名碼（A-04）；記錄 device_id 供事後查核；文件明示 GPS 非唯一依據 |
| R-06 | 用戶端時鐘偏差、網路延遲造成「明明在時間內卻被拒」 | 中／中 | 伺服器時間為準；1.5 秒寬限；前端以 ts 校正顯示倒數；建議倒數最後 1 分鐘提醒送出（LIVE 規則） |
| R-07 | 行動裝置背景時 WebSocket 被系統中斷，錯過題目 | 高／中 | 回前景即重連取 snapshot；v1.1 推播題目開放（D-18） |
| R-08 | Flutter Web 首次載入體積大（wasm＋引擎約數 MB），教室 Wi-Fi 擁塞 | 中／中 | 資產帶 hash 長期快取；字型子集化；延遲載入（deferred import）教師端大型畫面；學生端建議使用原生 App |
| R-09 | 寄信送達率（外部交易信供應商額度、學校信箱過濾）與供應商故障 | 中／高 | A-24 選定供應商並完成 SPF／DKIM／DMARC；轉接器可換供應商；Queue 重試＋DLQ；永久失敗寫 audit；教師端可看「啟用信狀態」並重寄 |
| R-10 | FCM 是唯一非 Cloudflare 依賴，憑證或配額出問題 | 低／中 | 推播只是輔助，即時資訊以 WS 為主；DLQ 與告警 |
| R-11 | Turnstile 在原生 App 內嵌 WebView 的相容性與審查 | 已解除 | App 不再內嵌（§22.86） |
| R-12 | 原生 App 與 API 版本不同步（Web 與 API 已同一個 Worker 同版出貨） | 中／低 | 不保留舊版 App 的相容路徑：破壞性變更時一併調高 `MIN_APP_VERSION`，`/config` 的 `min_app_version` 請原生 App 更新；Web 讀 `/config` 的 API 版本，不符時提示重新整理 |
| R-13 | 匯出／打包超出 Worker CPU 與記憶體 | 中／中 | Queue consumer、分批讀取、串流寫 R2 multipart；`HOMEWORK_ZIP_MAX` 分卷 |
| R-14 | 個人資料保護（學號、姓名、座標、作答） | 中／高 | 最小化日誌；座標保留期限；匿名去識別；R2 全私有；audit 匯出行為；保存期限政策需與學校確認 |
| R-15 | 匿名承諾被誤解（後端仍保留 user_id） | 中／中 | D-05 預設寫入使用者說明；admin 也無查詢介面；資料庫直接存取權限限縮 |
| R-16 | UniBooks 設計搬移時沿用了舊 HKDF info 或 cookie 名稱，造成跨專案 token 互通 | 低／高 | info 與 cookie 名稱寫入測試斷言（`unicou/v1/`、`uc_`）；兩專案禁止共用 `SECRET_KEY` |
| R-17 | 結算流程的邊界錯誤：DO 在轉存中重啟、cursor 與 D1 不一致、重複關閉、結算中再次開放、DO 儲存遺失 | 中／高 | 轉存冪等（rev 條件 upsert、batch 交易、cursor 只在成功後前進）；驗證語句同時比對筆數與 rev 總和；`closeActivity` 冪等；結算中拒絕再次開放，刪除與清除紀錄則記下、驗證完成後才執行；`closed` 後再次開放一律從 D1 hydrate；sweeper 收養孤兒單位；以 `runDurableObjectAlarm` 注入每一步重啟的測試（17.1）；DO 儲存遺失屬平台級殘餘風險 |
| R-18 | W 階段 same-site 假設不成立（`workers.dev` 的 PSL 列法與預期不同，或瀏覽器政策改變），cookie 在跨 origin `fetch` 中不送出 | 中／中 | M0-B12 在三種瀏覽器引擎執行 smoke；失敗時改用同一個 origin 開發；D 階段同源不受影響 |
| R-19 | Cache API 為 per-colo 且無全域清除，舊統計在其他 colo 殘留 | 中／低 | 不依賴清除：版本鍵含 D1 `stats_rev`，版本一變舊鍵即不可達；TTL 只回收空間；讀取前一律先讀 `stats_rev` 與授權 |
| R-20 | W 階段同帳號下的其他 `*.<acct>.workers.dev` Worker（例如 UniBooks）與 UniCou 同 site：可發 same-site 請求或以 `Domain=<acct>.workers.dev` 植入 cookie | 低／中 | sameOriginGuard 對 `same-site` 只接受 `APP_ORIGINS`；CORS 精確白名單；access cookie 用 `__Host-`（不能被覆寫）；收到多個 `uc_rt` 即拒絕；同帳號 workers.dev 不部署不受信任的程式；D 階段改為同源後消失 |
| R-21 | W → D 切換時 cookie 為 host-only，Web 使用者需重新登入；已發佈的原生 App 仍指向 workers.dev | 高／低 | 過渡期保留 API `workers_dev` 與舊 App origin（A-22）；以 `min_app_version` 推動更新；切換排在學期間空檔並事先公告 |

---

## 22. 實作對照（v0.3，M0～M5）

本章記錄實作與前面各章不同的地方。每項都已有測試覆蓋；原章節保留 v0.2 的設計，方便對照取捨。

### 22.1 完成狀態

| 里程碑 | 後端（api/） | 前端（app/） |
|---|---|---|
| M0～M2 | 完成（M0-B12、M1-B03 的 staging smoke 待部署後執行） | 完成 |
| M3 | 完成（M3-B07 k6 腳本已在 `loadtest/`，待對 staging 執行） | 完成 |
| M4 | 完成（M4-B09 D 階段切換需 A-08 網域） | 完成 |
| M5 | B01～B10 完成 | F01～F08 完成（F08 未涵蓋組內互評：本機無法啟用第二位學生帳號） |

前端整合測試一律以 `-d flutter-tester` 在 Dart VM 上對本機 API 執行：Flutter 不支援以 Web 裝置跑 integration test，且測試頁面的 origin 不在 `APP_ORIGINS` 內。

### 22.2 安全與基礎設施

- **CORS 一律允許 `Authorization`**（修訂 6.8.2）：cookie 模式的 Web 在上傳 PUT 仍要帶 `Authorization: Upload <token>`（13.1）。允許此標頭不授予任何權限，憑證是 token 本身。
- **`/config` 的公開 policy** 增加 `DOC_MAX_BYTES`，App 不再寫死文件大小上限。
- **近期登入失敗回 401** `auth.errRecentSignInRequired`（不是 403）。

### 22.3 統計與匯出

- **大型課程一律 202**（與 12.2 第 6 點不同）：超過 `STATS_SYNC_MAX_ROWS` 時任何 colo 都回 202 並排入背景計算，不在其他 colo 首次讀取時同步計算。代價是請求落在未預熱的 colo 時會多輪詢幾次；App 持續輪詢並提供「立即重新整理」。是否改回 12.2 的做法列為待處理（22.9）。
- 背景計算依請求的 `cursor` 計算該頁（修正：先前一律計算第一頁，造成分頁循環）。
- 分組作答的學生統計（`/stats/students`、`/stats/summary`、`/me/stats`）把組的答案計入每位快照成員；`/stats/folders` 仍以一筆答案計算，分母為學生數（22.9）。
- 單題匯出另有捷徑 `POST /activities/{aid}/export {format?}`（等同 `POST /courses/{cid}/exports` 的 `activity_result`）；考卷成績用 `kind: exam_scores`、`params.activity_id`。

### 22.4 帳號、課程、名單（M5-B01～B03、B09）

- ~~**重設密碼**成功回 204、不發 session，並登出所有裝置（`token_version` +1、撤銷 refresh）。忘記密碼一律回 202，未啟用帳號改寄啟用信。~~ **已移除（2026-12）**：忘記／重設密碼端點與寄信一併拿掉（見 14.1、6.7；已核對 `api/src/routes/auth.ts` 無相關路由，`api/src` 無 `EMAIL_*`）。原文保留供追溯。
- **`PATCH /me`**：`display_name`、`default_student_no`、`locale`、`notify_prefs {announcement, activity_open, exam_makeup, teacher_application}`（未設定為 true；`exam_makeup` 為考卷補考開始提醒，22.32；`teacher_application` 見 22.33）；`username`、`timetable_visibility`、`friend_requests_open`（22.13）。`attendance_open` 已移除（D-18：點名不推播）：`GET /me` 不再回傳；舊版 App 在 `PATCH /me` 帶入時當作未知欄位忽略，不回錯誤。
- **助教**（D-11）：只接受全域 `ta` 或 `teacher` 帳號；學生、admin、曾在本課當學生者不可。移除後 WS 以 4003 關閉。
- **刪除課程**不等結算完成就回 204：DO `teardown` 開始關閉所有單位並以 4010 踢除連線，結算在背景完成；DO 呼叫失敗時每分鐘的 sweeper 重試。刪除後 DO 拒絕再開放任何單位。
- **複製題目**（T-CRS-07）上限 100 題（`POLICY.COPY_ACTIVITIES_MAX`），只限同一學校的課程；附圖與詳解檔複製為目標課程的新檔案（檔案權限以課程為單位，22.31）。
- **學生歷史**：`GET /courses/{cid}/me/attendance`、`GET /courses/{cid}/me/stats`；課程關閉歷史時回 403 `courses.errHistoryDisabled`。
- **分組**：一位學生在一門課只屬一組；分組異動不遞增 `stats_rev`，只有重排座號會。自動分組會取代所有現有組別。
- **排程點名**：GPS 排程建立時必須帶 `center`（cron 開放時沒有教師裝置可取座標）；展開時不建立紀錄，`absent` 預設列在開放當下依當時名單補上；整個時窗（加 `ATT_SCHEDULE_LAG_GRACE`）都錯過時改為 `cancelled`（`auto_open` 關閉的排程也適用）；同課程有其他點名單進行中時延到下一分鐘。
- **GPS 核對**另開 `GET /attendance/{atid}/locations`（一次回傳全部座標，不分頁）；座標在該次點名結束 30 天後清除（§22.46）。

### 22.5 作答擴充（M5-B04、B05、B08）

- **快問快答** `POST /courses/{cid}/quick`：`Idempotency-Key` 選填，冪等鍵存在 `settings_json`（部分唯一索引 `ux_act_quick_idem`）。
- **題組**：`POST /activities/{aid}/submission` 允許部分作答，未附上的題目保留先前答案（題組沒有分數）。新增 WS `submission.accepted`，避免逐題 `answer.accepted` 塞滿事件緩衝。
- **檢討頁**另開 `GET /activities/{aid}/review?run_no=`；逐題作答仍由 `/responses?item=` 分頁取得。
- **清除紀錄**由 DO 寫入 D1（開放後 DO 是唯一寫入者）；清除後題目內容不可再改（舊輪作答以外鍵參照），且視為已播放（D-05）。
- **分組作答**：圖片檔的可用性由 Worker 先查 D1 再交給 DO 判斷（DO 接受作答時不等 D1）。組員看彼此的圖片答案透過 my-response 附的 `file_url`（5 分鐘簽章網址），`answer_image` 的 download-url 仍只給本人與 staff（13.3 不變）。結算時 `responses.user_id` 更新為最後送出的組員。
- **抽點**：`answered` 範圍拒絕匿名題（`draw.errAnonymous`，否則會洩漏作答者）；`activity_id` 只能搭配 `answered`；候選為空回 409 `draw.errEmptyPool`。`draw.result` 存一份，`you` 在送出時逐人加上，補送也正確。

### 22.6 計分考卷（M5-B06）

- **批改用 `responses.grade_rev`**（不是 `responses.rev`）：轉存驗證比對 `rev` 總和，批改若改 `rev` 會讓再次開放後的驗證永遠失敗。
- **`order_seed`** 由活動、輪次、學生固定導出，重整與 DO 重啟後順序不變，仍寫入 `submissions.order_seed`。
- 只有問答與圖片題可人工批改；選擇題一律自動計分（`exam.errAutoScored`）。多選計分依 D-06：`all_or_nothing`（預設）或 `per_option`（不倒扣，四捨五入兩位）。
- 考卷草稿：前端本機一份（16.8），另有伺服器端草稿 API 作備份（22.70）；時間到自動交卷，可交白卷。
- 新增 WS `exam.submitted`（staff）。`exam-stats` 與成績匯出只讀結算後的 D1。

### 22.7 同儕互評（M5-B07）

- `peer_targets`、`peer_reviews` 加上 `run_no`，清除紀錄後新舊兩輪不混。組間／組內模式存在 `settings_json.peer_mode`。
- 評分者一律以個人為單位（`answer_mode=group` 會被拒絕）；組內模式開放時預設所有組可評。
- 切換報告組別只寫 DO，結算時才寫入 `peer_targets`（與作答相同的寫入策略）；DO 儲存遺失後收養的互評，可評組別會清空。
- 互評不遞增 `stats_rev`（課程統計不含互評）；課堂結束不關閉互評。新增 WS `peer.reviewed`（評分者本人其他裝置）與 `peer.progress`（staff；`{activity_id, run_no, reviewer_count, review_count}`，只有人數、不含分數，與 `stats.update` 共用節流；教師控制台與投影收到才重讀結果，不輪詢）。

### 22.8 公告與推播（M5-B10）

- 公告表加 `rev`（樂觀鎖）；為未讀標記新增 `announcement_reads` 與 `GET /announcements/{nid}`、`PUT /announcements/{nid}/read`、`PUT /courses/{cid}/announcements/read`。
- 裝置 token：`PUT|DELETE /me/push-tokens/{token}`；每人最多 10 個；同一 token 換帳號註冊時轉給新帳號。
- 推播偏好讀 `users.notify_prefs_json`（22.4 的兩個開關，另有 22.32 的 `exam_makeup`）。公告推播不做在線排除；題目開放排除目前連在 CourseLive DO 的使用者。
- 點名不推播（D-18 已決定）：開放點名（手動、建立即開放、排程）不入列 `PUSH_QUEUE`；推播事件只剩 `announcement`、`activity`，`data.type` 不會再出現 `attendance`。
- 推播 `data.route` 只會是 `/courses/{cid}/announcements` 或 `/courses/{cid}/live`；App 只接受 `/courses/` 開頭、不含 `//`、`..` 或 scheme 的路由。未設定 `FCM_SERVICE_ACCOUNT` 時不推播；App 沒有 Firebase 設定檔時停用推播、其他功能照常。
- 鎖定畫面「題目開放中」試做（migration 0001_init.sql `live_activity_devices`，App 旗標 `LOCK_SCREEN_QUESTION`，預設關）：學生在 App 看到開放中、還沒作答的題目（不含考試、互評、保留中的題目）時，App 在裝置上開 iOS Live Activity／Android 倒數通知（Android 16 以上請求升級為 Live Update），並以 `PUT /activities/{aid}/live-activity/{device_token}` 記下這台裝置（iOS 附 ActivityKit 推播 token；同一輪重送沒帶 token 時保留原 token）。只在 `status = open`、`run_no` 相符且不是考試或互評時接受，否則 409 `live.errClosed`；不是自己的裝置 token 回 404。作答後 App 結束它並 DELETE。題目關閉（手動、計時、下課、刪課都經過 CourseLive `beginClose`）時入列一則 `live_end`（延後 10 秒，涵蓋 D1 狀態還沒更新前註冊的裝置），consumer 以 FCM 結束：iOS 用 `apns.live_activity_token` 與 `event: end`，Android 送只有資料的 `{type: activity_end, activity_id}`，由 App 的 c2dm receiver 取消通知；送出後刪列。iOS 回報 token 無效時只刪列（那是 Live Activity 自己的 token，不刪裝置推播 token）。老師延長或停止計時時 App 更新倒數；App 啟動後第一次同步與登出時清掉殘留的項目；Android 沒有計時的項目 3 小時後自動消失。列只存 id 與 token，不存作答；刪除裝置 token 時連帶刪除，超過 12 小時的列在下次註冊時清掉。iOS 需要另外在 Xcode 加 Widget Extension（`app/ios/QuestionLiveActivity/README.md`）。

### 22.9 待處理

> 2026-12 重新核對：下表各列對照程式碼後**仍成立**（例如 `exports.ts` 只有 `/:eid/download`、`assignments.ts` 沒有單筆查詢、`/grades` 仍同步計算），沒有可改為「已完成」的項目；「測試雜訊」一列未再重現驗證。之後完成的項目請保留該列並在說明前標「已完成（日期）」，不要直接刪除。

| 項目 | 說明 |
|---|---|
| 大型課程統計跨 colo | 決定是否改回 12.2 第 6 點（其他 colo 首次讀取同步計算） |
| `/stats/folders` 分組作答 | 作答率分母仍為學生數，一份組答案只算一筆 |
| 分組資訊推送 | `activity.opened` 不含學生的組別，App 另外讀 my-response／活動 |
| 匯出單筆查詢 | 沒有 `GET /exports/{eid}`，App 輪詢清單 |
| 單一作業查詢 | 沒有 `GET /assignments/{hid}`，App 從清單取 |
| 平時成績大型課程 | `/grades` 一律同步計算，未走 22.3 的 202 背景計算（成績會因批改、作業、互評改變而不遞增 `stats_rev`，無法共用統計快取鍵） |
| 測試雜訊 | 後端測試輸出有一則來自既有測試的 `CourseLive course mismatch` 未捕捉例外，不影響結果 |
| 推播實機驗證 | 需 Firebase 專案、`google-services.json`、`GoogleService-Info.plist`、APNs 金鑰與後端 `FCM_SERVICE_ACCOUNT` |
| staging 項目 | M0-B12、M1-B03 smoke、M3-B07 k6、M4-B09 D 階段切換 |

### 22.10 首頁與課表（v0.3 之後新增）

**課表：以節次表示**

- 上課時段以**節次**輸入：`weekday`（0＝週日～6＝週六）＋`period_from`／`period_to`（0 起算、含頭含尾的節次索引，`from ≤ to`）＋`location`（選填，≤ 50 字，空字串存為 NULL）。時間不儲存，一律由課程的「有效節次表」推導，所以改節次表會讓所有用到它的時段一起移動。
- **節次表**＝有序的 `[{label, start_time, end_time, code?}]`：`label` 自由文字 ≤ `PERIOD_LABEL_MAX`（8）字且表內不重複（如 `1`…`10`、`A`…`D`、`午休`）；1～`PERIODS_MAX`（20）節；每節 `end_time > start_time`；嚴格遞增且不重疊（相接可以）；`Asia/Taipei` 牆上時間 `HH:MM`。`code`（選填）1～16 字、表內不重複，名稱或時間改了仍代表同一節；沒給時以 `label` 當代碼。儲存時沒帶代碼而名稱不變的節次沿用原本存的代碼。
- **改表時時段跟著節次走**（學校表、平台預設、課程表）：新舊表依序比對——代碼相同；其餘起訖時間相同；其餘在兩表節數相同時位置相同。完全對不到視為整張換掉，位置不變、須仍在表內。時段與節次表在同一個敘述內移動；第一節或最後一節消失則拒絕（`courses.validation.periodsMeetingOutOfRange`，學校層附 `course_count`）。
- **三個層級與解析順序**
  - 課程：`courses.periods_json`（owner＋TA 設定）→ 學校預設 → 內建。
  - 學校層：所屬學校的 `schools.periods_json`（課程看開課教師所屬學校；個人看自己所屬學校）→ 平台預設 `platform_settings` 的 `school.periods`（平台管理員設定，每個部署一份）→ 內建 `BUILTIN_PERIODS`（12.5）。詳見 docs/04-admin.md §4.3。
  - 個人：`users.periods_json`（給學校尚未合作的使用者）→ 學校預設 → 內建。只用於 App 上使用者自己的課表列，以及教師複製到課程的範本；**不會改變任何課程對其他人的時間**（課程時間永遠依課程的有效表）。
- 所有節次 JSON 一律為 `{"periods": [{"label", "start_time", "end_time", "code"?}], "source": "course" | "user" | "school" | "default"}`（`source` 為實際採用的層級）。
- **讀取**
  - `GET /courses` 每列與 `GET /courses/{cid}`（以及 `POST`／`PATCH /courses` 回應）帶 `periods`（課程有效表）與 `meetings: [{id, weekday, period_from, period_to, start_time, end_time, from_label, to_label, location}]`（時間與名稱由有效表推導），依 `(weekday, period_from)` 排序，所有成員角色都看得到。
  - `GET /me`（以及 `PATCH /me` 與登入／refresh 回應的 `user`）帶 `periods`（使用者有效表）。
  - **學校表給 App 的位置：`GET /api/v1/periods`**（pub，不需登入）回 `{periods, source: "school" | "default"}`。不放進 `/config`，因為 `/config` 的 Edge 快取以部署版本為鍵，而學校表會在部署之間改變；`/periods` 的 Edge 快取鍵含 `school-periods` 版本，`Cache-Control: public, max-age=60, stale-while-revalidate=300`。`PERIODS_MAX`、`PERIOD_LABEL_MAX` 在 `/config` 的公開 policy。
- **寫入**（皆回傳新的有效結果，`Cache-Control: private, no-store`；驗證錯誤一律 400 `common.errValidation`，沒有新增錯誤碼）
  - `PUT /courses/{cid}/meetings`（S）body `{meetings: [{weekday, period_from, period_to, location?}]}`，整批取代，回 `{periods, meetings}`；空陣列＝清除。舊的 `start_time`／`end_time` 輸入格式已移除。稽核 `course.meetings`（`details.count`）。
  - `PUT /courses/{cid}/periods`（S）body `{periods, meetings?}`、`DELETE /courses/{cid}/periods`（S，回落學校→內建），皆回 `{periods, meetings}`。`DELETE` 與 `PUT` 會依上面的規則移動既有時段，有時段會失去節次就拒絕；`PUT` 也可在同一請求帶 `meetings` 一併取代（依新表驗證、照送的內容儲存，與節次表寫在同一個敘述）。檢查寫在 `UPDATE` 內；讀取之後表（課程表或它沿用的表）已被別人改過回 409 `common.errConflict`，不寫入任何東西，`PUT /courses/{cid}/meetings` 亦同。兩者都先鎖課程列，同一門課的儲存依序進行。稽核 `course.periods`（`details.count` 或 `cleared`，帶 `meetings` 時另有 `details.meetings`）。
  - `PUT /me/periods` body `{periods}`、`DELETE /me/periods`（auth），回使用者有效表 `{periods, source}`。
  - `GET`／`PUT`／`DELETE /admin/settings/periods`（A；PUT body `{periods}`），回 `{periods, source: "school" | "default", updated_at, updated_by}`（未設定時兩者為 null）。學校表或平台預設變更時，沿用它的課程（`periods_json IS NULL`）的時段依上面的規則移動或拒絕；讀取之後表已被改過回 409 `common.errConflict`。沿用學校表的人的自訂課表（`personal_timetable_entries`）一併移動；失去節次的留在原位置，超出新表則改到最後一節，不因此拒絕。稽核 `settings.periods`（`details.count` 或 `cleared`）。
- **驗證鍵**
  - 節次表（欄位 `periods`、`periods.<i>`、`periods.<i>.<field>`）：`periods.validation.required`（缺少或空陣列）、`tooMany`、`labelRequired`、`labelTooLong`、`labelDuplicate`、`codeFormat`、`codeDuplicate`（欄位 `code`）、`timeFormat`、`endBeforeStart`（欄位 `end_time`）、`overlap`（欄位 `periods.<i>`，與前一節重疊或順序倒置）。
  - 時段：`courses.validation.meetingPeriodRange`（索引不是 0～19 的整數，或超出課程有效表；欄位 `meetings.<i>.period_from|period_to`）、`meetingPeriodOrder`（`period_to < period_from`）、`meetingsOverlap`（同一天節次範圍重疊，欄位 `meetings.<i>`）、`meetingsTooMany`、`meetingWeekday`、`meetingLocationTooLong`、`periodsMeetingOutOfRange`（見上）。舊的 `meetingTimeFormat`、`meetingEndBeforeStart` 後端已不再使用（App 翻譯可保留）。
- **失效**：時段或課程表變更 bump `course:<cid>` 與所有在籍成員的 `user-courses:<uid>`；學校表變更只 bump `school-periods` 版本，課程快取鍵含此版本（`detail3:<rev>`、`list3:<rev>`），所有沿用學校表的課程自動讀到新時間（12.1）；個人表不進任何快取。
- **資料**：新增 `platform_settings`、`courses.periods_json`、`users.periods_json`；以重建表的方式把 `course_meetings` 換成節次欄位。舊資料依內建表換算：`period_from`＝第一個「結束時間晚於 `start_time`」的節次（即包含開始時間的那一節，落在下課時間則取下一節；晚於全部節次取最後一節）；`period_to`＝最後一個「結束時間不晚於 `end_time`」的節次，且不小於 `period_from`。例：10:00–12:00 → 第 3 節（3–3）；13:00–15:00 → 第 5–6 節；09:05–09:30 → 第 2 節。換算後同一天可能出現重疊範圍（例如兩段短時段落在同一節），只在下次寫入時由驗證擋下。
- **不另開 `GET /me/timetable`**：`GET /courses` 已含每門課的節次表與時段，App 直接組出週課表。

**首頁即時通知（UserLive）**：首頁跨越使用者的所有課程，因此每位使用者有一個 `UserLive` Durable Object（`UNICOU_USER_LIVE`，名稱 `user:{uid}`）。首頁開啟時以 `POST /me/live/ticket`（ticket 帶 `scope: home`、不帶課程，與課程 ticket 不可互用）連上 `GET /me/live/ws`。`CourseLive` 推送 `attendance.opened/closed`、`activity.opened/closed/reset` 時，合併 250 ms 內的事件，再對課程每位 active 成員的 `UserLive` 呼叫一次 `notify`（每批 50）；有開首頁的連線收到 `home.changed`：開啟時（`op: upsert`）直接帶上該成員在 `GET /me/home` 會看到的那一列 `item`（CourseLive 合併後讀一次 D1：課程、開啟中的點名單／活動，再依每位成員的角色與 `doneUnits` 組出；學生看不到的課程或 `show_on_home=0` 的點名單不送），關閉時（`op: remove`）只帶 `id`，App 直接改首頁不再重讀；學生的考卷（個人作答期間 T-EXAM-14 只有 `GET /me/home` 算得出）、重設與下課時是不帶列的 `{course_id, kind}`，App 去抖動並隨機錯開 0–3 秒後重讀 `GET /me/home`。重新連線時也重讀一次。沒開首頁的使用者，`notify` 不做任何事。已在這門課裡、而且首頁只開在這個 App 的人，改從課程自己的連線收到同一則 `home.changed`，不呼叫 `notify`（22.105）。與課程內容有關的提示（新公告、私訊、作業、討論回覆）走新的 `home.hint`，見 9.4.2。第一次連線用 `GET /me/home` 回應中的 `live_ticket`（與 `POST /me/live/ticket` 同格式），不另外要票。

**首頁 `GET /me/home`**（auth；R＋120/min；`Cache-Control: private, no-store`）
- `GET /me` 與 `/auth/refresh` 回應的 `user` 帶 `site_notice`（與 `GET /status` 的 `notice` 相同，沒有公告為 null），與帳號同一句查詢讀出。`GET /me/home?courses=1` 另帶 `courses`，內容即 `GET /courses` 的回應。

```jsonc
{
  "server_now": 0,
  "live": [{ "course_id", "course_title", "kind": "attendance|activity", "id", "title",
             "activity_kind": "question|quick|set|exam|peer|null", "phase": "open",
             "opened_at", "ends_at",   // 點名單為 closes_at；活動為 ends_at（無倒數為 null）
             "role": "owner|ta|student", "done": false }],          // ≤ 20，新開的在前
  "today": [{ "course_id", "course_title", "meeting_id", "period_from", "period_to", "from_label", "to_label",
              "start_time", "end_time", "location" }],          // 時間與名稱由課程有效節次表推導，依 start_time 排序
  "todo": [{ "kind": "submit", "course_id", "course_title", "assignment_id", "title", "due_at" },
           { "kind": "review", "course_id", "course_title", "assignment_id", "title", "due_at",
             "submitted_count", "roster_count" }],                   // ≤ 10，截止早的在前、無期限最後
  "announcements": [{ "course_id", "course_title", "id", "title", "published_at", "is_read" }],  // ≤ 10，未讀在前再依新到舊
  "unread_count": 0,                                                 // 所有課程未讀公告總數
  "course_unread": { "<course_id>": 2 },                             // 每門課的未讀公告數（只列有未讀的課程）：課程列表徽章的對帳來源（9.4.2）
  "friend_requests": 0,                                              // 待回覆的好友邀請數（課表分頁的紅點，開 App 不必另讀 /me/friends）
  "live_ticket": { "ticket", "expires_in", "protocols" }             // 首頁即時連線票（同 POST /me/live/ticket）
}
```

- 課程範圍就是 `listMyCourses`（在籍、未刪除、未封存 22.11、學生只看可見課程 T-CRS-06），與 `GET /courses` 同一份規則與讀穿快取（12.1）；各清單的查詢放在各自的 service（`openSheets`、`openActivities`、`studentTodo`、`staffTodo`、`latestAcross`、`unreadAcross`，皆為 drizzle 查詢），一次 `db.batch` 取回（快取命中時整個請求只有 1 次 D1 往返）。
- `live` 只列 D1 `status='open'` 的點名單與活動（結算中的不列）。學生課程的點名單若 `show_on_home=0`（教師取消勾選「顯示在學生首頁」）則不列入，學生要點開課程（點名分頁、課程即時 snapshot 照常）才看得到；staff 課程一律列出（教師自己的提醒）。開關見 migration 0001：`attendance_sessions.show_on_home`、`attendance_schedules.show_on_home`（預設 1；排程展開的點名單繼承），`POST /courses/{cid}/attendance`、`POST /courses/{cid}/attendance-schedules` 可帶 `show_on_home`（預設 true），`PATCH /attendance/{atid} {show_on_home}` 任何狀態可切換（只帶此欄位時免 `rev`），點名單與排程 JSON 皆含 `show_on_home`；新增 `GET /attendance/{atid}`（S）供點名中面板讀取目前值。`done` 只對學生有意義（staff 一律 false）：只詢問有開放項目的學生課程的 CourseLive DO（新增唯讀 RPC `doneUnits`，不綁定課程、不寫入），最多 `HOME_LIVE_COURSES_MAX` 門；簽到（含被設為請假）、作答（分組為組的答案）、考卷已交卷、互評至少評過一個對象即為 done。DO 失敗時該課程的 `done` 為 false，不讓首頁失敗。
- `today` 由「我的課程」裡的時段篩出今天（`Asia/Taipei`，固定 UTC+8）的星期，依開始時間排序，不另查 D1。裝置或課程不在台灣時間時，App 改用課程清單自己算（§22.103）。
- `todo`：一門課身為學生時是 `submit`（已發布、仍可繳交 ＝ 無期限或尚未截止、本人未繳），身為 staff 時是 `review`（非草稿、至少一份繳交、無期限或截止在 `HOME_REVIEW_WINDOW` 內；人數只計在籍學生）。作業沒有批改狀態，所以 `review` 以「有繳交」為準，不代表尚未看過。

### 22.11 課程封存（v0.3 之後新增）

教師可把已結束的課程（例如上學期）封存：課程移出一般清單、改列在「已封存」清單，並成為唯讀。

- **資料**：migration 0001 新增 `courses.archived_at INTEGER`（NULL＝使用中）。課程 JSON（`GET /courses` 每列、`GET /courses/{cid}`、`POST`／`PATCH /courses` 與封存端點的回應）一律帶 `archived_at`（number | null），所有成員角色都看得到。
- **端點**（owner 限定，與刪除課程同一權限；TA、學生回 403 `common.errForbidden`，非成員 404）
  - `POST /courses/{cid}/archive`：設 `archived_at = now`、`rev + 1`、更新 `updated_at`，稽核 `course.archive`；同一 batch 把 `scheduled` 的點名單改為 `cancelled`（與刪除課程相同；尚未開放的單不影響統計，所以不遞增 `stats_rev`，進行中單元結算時照常遞增）。之後以 `teardownCourseLive(env, cid, 'archive')` 關閉所有進行中的點名與活動並以 4010 斷開 WebSocket（推送 `course.archived`）；與刪除不同的是 close reason 記為 `manual`（`close_reason` 的 CHECK 不變），且 DO 不寫 `torn_down_at`，取消封存後可再開放。teardown 失敗只記 log，live sweeper 會對「已刪除或已封存且仍有 open 單元」的課程重試。不停用加入碼、不刪任何資料。
  - `POST /courses/{cid}/unarchive`：`archived_at = NULL`、`rev + 1`，稽核 `course.unarchive`；**不恢復**已取消的排程點名單。
  - 兩者皆冪等：狀態已符合時回 200 與目前課程，不寫稽核、不遞增 `rev`。回應形狀同 `GET /courses/{cid}`。
  - 失效：bump `course:<cid>` 與所有在籍成員的 `user-courses:<uid>`。
- **清單**：`GET /courses` 新增 query `archived`＝`false`（預設）| `true`；預設只列使用中課程，`true` 只列封存課程（依 `archived_at` 新到舊）。其他值回 400（`courses.validation.archivedFlag`）。此端點沒有分頁，兩種清單皆一次回傳。快取鍵改為 `list4:<a|n>:<school rev>`。`GET /me/home`（今日課程、live、todo、公告、未讀數）與週課表（App 由 `GET /courses` 組出）都只用使用中課程，所以封存課程自動排除。
- **唯讀**：新增錯誤碼 `courses.errArchived`（409）。集中在 middleware `requireActiveCourse()`（掛在 `requireCourseRole` 之後，`loadCourseAccess` 一併讀 `archived_at`），套用於：建立點名（`POST /courses/{cid}/attendance`）、開始點名（`POST /attendance/{atid}/open`）、建立點名排程、建立活動／快速提問、複製活動、開放活動（含題組、考卷、互評）、重設活動、建立作業、建立公告、抽籤，以及課程設定的寫入（`PATCH /courses/{cid}`、時段、節次表、重設加入碼、建立資料夾、`copy-activities` 與 `question-picks` 的目標課程；來源課程可為封存，22.31）。以加入碼加入（`POST /courses/join`）時，若課程已封存回 409 `courses.errArchived`（已是成員者仍回 200 `already_member`）。排程開放的 cron 遇到封存課程會把到期的點名單改為 `cancelled`（missed）而不開放。
- **仍允許**：所有讀取（歷史、統計、紀錄、匯出、名單）、批改與覆寫紀錄、刪除活動／點名單／課程、停用加入碼、封存與取消封存。推播：公告與活動推播只在建立／開放時發送，封存課程無法建立或開放，因此不會再發推播。

### 22.12 學生退出課程（v0.3 之後新增）

- **分工**：封存只由課程擁有者（教師）操作（22.11）；學生不能封存，但可以自行**退出**課程。
- **端點**：`POST /courses/{cid}/leave`，只有該課的學生可用（TA／擁有者 403，非成員 404），無 body，成功回 204。
- **行為**：與教師退選（T-ROS-04）相同的軟移除：`course_members.status = 'removed'`、`removed_at = now`，離開所有分組，`stats_rev + 1`，清除課程與該學生的課程清單快取；稽核動作為 `roster.leave`（actor 為學生本人）。作答、點名、作業等歷史紀錄保留。
- **之後**：課程從學生的使用中與封存清單消失，課程內頁回 404；再次呼叫也回 404。日後以加入碼加入會重新啟用（座號排到最後，沿用 T-ROS-04 的規則）。
- **封存課程**：封存課程也可以退出（不經 `requireActiveCourse`），讓學生整理自己的封存清單。

---

> 功能 ID 與 D-xx 編號以 `docs/01-feature-list.md` 為準。若該文件更新編號或優先級，本 SDD 的 API 表與待決策表需同步修訂。

### 22.12 課程回應的老師名稱 `owner_name`

- 課程 JSON（`GET /courses` 每列、`GET /courses/{cid}`、`POST`／`PATCH /courses` 與封存端點的回應）新增唯讀欄位 `owner_name`（string | null）：課程擁有者（`courses.owner_id`）的 `users.display_name`；擁有者不存在或已刪除時為 `null`。所有成員角色（owner／ta／student）都看得到，沿用既有授權（只有能讀到該課程的人才讀得到），不新增端點，不回傳 email 等其他個資。display_name 在成員之間本來就可見（點名名單、live roster）。
- 查詢：以 `LEFT JOIN users u ON u.id = c.owner_id AND u.deleted_at IS NULL` 在原查詢內取得（列表仍是單一查詢，無 N+1；`users.id` 為主鍵，不需新索引）。
- 快取：快取鍵改為 `list5:<a|n>:<school rev>`、`detail4:<school rev>`；擁有者修改 `display_name`（`PATCH /me`）時，best effort 遞增其擁有課程的 `course:{cid}` 與成員 `user-courses:{uid}` 版本，使名稱立即更新（失敗則最久等 TTL 300 秒）。

### 22.13 自訂課表與好友課表

- **自訂課表**（migration 0001，`personal_timetable_entries`）：使用者自行新增已加入課程以外的課，直到未來有校園 SSO 或學校課程匯入。格式與課程上課時間相同（星期＋節次範圍），依使用者自己的節次表（個人 → 學校 → 內建）推得時間。只有本人可讀寫，最多 `PERSONAL_ENTRIES_MAX`＝40 筆，同一天不可重疊、不可超出節次表。
  - `GET /me/timetable`；`POST /me/timetable/entries`、`PUT`／`DELETE /me/timetable/entries/{id}` 一次只動一筆，數量與重疊在取得每人一把的 advisory lock 之後由寫入的那一句判斷，同時新增也不會重疊。
  - **還原**（migration 0021，`personal_timetable_history`）：修改或刪除時，舊的內容在同一句寫進歷史，保留 `TIMETABLE_HISTORY_RETENTION`＝30 天、每人最多 200 筆。`GET /me/timetable/history`、`POST /me/timetable/history/{id}/restore`：放回原本的 id；那堂課還在時，現在的內容換到歷史裡，所以還原也能再還原。時段被別的課占用就拒絕。
  - `GET /me/timetable`（只有本人讀取）另回 `has_history`：保留期內是否有可還原的版本。App 只在它為 true 時顯示「已刪除與已修改的課程」入口；伺服器未回此欄位時視為 true，首次讀取中或讀取失敗時不顯示。
- **使用者名稱**（migration 0001，`users.username`）：社群式帳號，以連結 `https://<site>/@username` 分享。規則：3–20 字元，只能用 a–z、0–9、`_`、`.`；不可以 `.` 開頭或結尾、不可連續 `..`；輸入時去除前後空白與一個開頭 `@` 並轉小寫後儲存（`ux_users_username` 部分唯一索引，實際上不分大小寫）。保留字（`src/lib/username.ts` 的 `RESERVED_USERNAMES`：admin、api、login、me、home、courses、timetable、settings、help、about、unicou、support、root、system 等 App 路由、職員與品牌名稱）不可使用。未設定前為 `null`，不回填。以 `PATCH /me {username}` 設定或更換（`null` 清除）：格式錯誤 400（`fields.username = users.validation.usernameFormat`）、已被使用 409 `users.errUsernameTaken`、保留字 409 `users.errUsernameReserved`（保留自己目前的名稱不算變更）。刪除帳號或被合併的帳號會釋出名稱。
- **隱私設定**（migration 0001）：`timetable_visibility`＝`private`（只有自己，新帳號預設，§22.46）｜`friends`（自己與已接受的好友）｜`public`（任何拿到連結的人，含未登入）；`friend_requests_open`（預設 true）：是否接受以使用者名稱送出的邀請（好友通行碼不受此限）。`GET /me`／`PATCH /me` 回傳 `username`、`timetable_visibility`、`friend_requests_open`，以 `PATCH /me` 修改。
- **好友**（`friendships`；沒有好友碼，由使用者名稱與好友通行碼取代）：只能透過對方主動分享的東西找到人——使用者名稱連結或當面出示的好友通行碼；不提供以姓名或 Email 搜尋。每個邀請都是待確認，須由對方接受；對方已邀請自己時，送出邀請即直接成為好友。一對使用者只存一列（`user_lo < user_hi`，`requested_by` 記錄發起者），好友與邀請合計上限 `FRIENDS_MAX`＝200。
  - `GET /me/friends`：`{friends[], incoming[], outgoing[], incoming_count}`，每人 `{user_id, username, display_name, avatar_url, since}`（頭像見 22.39），`friends` 另含 `timetable_visible`（對方設為 private 時為 false）；不再回傳 `code`。`incoming_count` 供徽章使用。
  - `POST /me/friends/requests {username}` 或 `{pass}`（恰好一個，每人 10/min），回 `{status: 'pending'|'accepted', user}`。以使用者名稱：查無（含已刪除、停權、停用、未認領的邀請帳號）404 `friends.errUserNotFound`；對方 `friend_requests_open` 為 false 時 403 `friends.errRequestsClosed`（但對方已邀請自己時仍會直接接受）。以通行碼：不受 `friend_requests_open` 限制，同樣只建立待確認邀請；格式錯誤、簽章不符或持有人已不可用 400 `friends.errPassInvalid`；持有人 `friend_requests_open` 為 true 時，簽章正確即接受（即使時間步已過）；為 false 時時間步須為目前 ±1，否則 410 `friends.errPassExpired`。自己 409 `friends.errSelf`；已是好友 409 `friends.errAlreadyFriends`；已邀請過則不變（回 `pending`）。舊的 `POST /me/friends/code/reset` 與 `{code}` 已移除。
  - `GET /me/friends/pass`（30/min）：`{token, step_seconds, expires_in_ms, username}`。好友通行碼（QR，移植自 UniBooks 會員通行碼，`src/lib/friendPass.ts`）：`<user id>.<時間步>.<HMAC-SHA256("<user id>:<時間步>") 前 16 bytes 的 hex>`，時間步 30 秒，金鑰為 HKDF(SECRET_KEY, info `unicou/friend-pass`)，與 JWT 及點名碼金鑰分開，常數時間比對，不儲存任何東西。驗證回傳原因（`malformed`／`bad_signature`／`expired` 附持有人），由呼叫端依持有人的設定判斷。
  - `POST /me/friends/{uid}/accept`、`DELETE /me/friends/{uid}`（刪除好友、拒絕或取消邀請）。
  - `GET /me/friends/{uid}/timetable`：只限已接受的好友（否則 403 `friends.errNotFriends`），且對方未設為 private（否則 403 `friends.errTimetableHidden`）。內容為對方可見的使用中課程（課名、老師、上課時間與教室）與自訂課表，不含加課碼或任何其他資料。
- **公開個人頁** `GET /users/@{username}`（選擇性登入；Hono 無法在路徑段內放字面前綴，以 `/:handle{(?:@|%40)[^/]+}` 比對，`@` 也可編碼為 `%40`；名稱不分大小寫；每位使用者或每個 IP 60/min；`Cache-Control: private, no-store`）：`{user_id, username, display_name, avatar_url, friend_requests_open, relationship, timetable}`。`avatar_url` 依對方在帳號中心的選擇（見 22.39）：所有人 → 任何人；好友 → 好友與本人；本人 → 只有本人；看不到或檢視者已封鎖對方時為 `null`。`relationship` 對登入者為 `self`｜`friends`｜`outgoing`｜`incoming`｜`none`，未登入為 `null`。`timetable` 與好友課表同格式，可見時才帶：public → 任何人；friends → 好友與本人；private → 只有本人；否則為 `null`。已刪除、停權、停用或未認領的邀請帳號，以及格式不符的名稱，一律 404。
- App：課表頁上方的頭像列（我、好友、＋），點好友切換成對方的唯讀週課表；看好友課表時，標題列的「自行新增課程」換成「⋯」選單（查看個人頁面、新增好友、檢舉、移除好友、封鎖）；＋ 開啟好友面板（我的使用者名稱連結與好友通行碼 QR、輸入使用者名稱或掃描通行碼、收到的邀請、好友清單）；設定頁可設定使用者名稱與兩項隱私設定。

### 22.14 共同教師與權限等級

一門課可以有多位教師（`course_role = 'owner'`，沒有「每門課一位 owner」的唯一索引）；`courses.owner_id` 是**主授教師**。權限由高到低：

| 等級 | 可以做的事 |
| --- | --- |
| 主授教師 | 全部；只有主授教師能刪除課程、移除其他教師 |
| 教師（共同教師） | 主授教師以外的一切：內容、名單、助教、設定、封存／還原、新增教師；可以自己離開課程 |
| 助教 | 原有的助教權限（不能管理助教與教師、不能封存或刪除課程） |

- `GET /courses/{cid}/staff`（教師與助教皆可讀）：`{results: [{user_id, display_name, email, level: primary|teacher|ta, added_at}]}`，主授在前。
- `POST /courses/{cid}/teachers {email}`（教師）：只接受已存在的教師帳號，不代建帳號（`teachers.errNoAccount` 404、`teachers.errNotTeacher` 409）；本課程的助教直接升為教師（並以 4001 讓其即時連線以新角色重連）；學生席位不可轉為教職員（`tas.errNotEligible`）。
- `DELETE /courses/{cid}/teachers/{uid}`（教師）：主授教師移除共同教師，或共同教師自己離開；主授教師不可被移除（`teachers.errPrimary`），其他情況 403 `courses.errPrimaryOnly`。`DELETE /courses/{cid}` 也只限主授教師。
- `GET /courses/{cid}` 對教職員多回 `is_primary`。

### 22.15 社群登入、登入方式與帳號合併

- **註冊**：沒有 Email／密碼自行註冊（目前不寄信，`POST /auth/register` 已移除）。帳號由 Google／Apple 登入（之後校園 SSO）建立，或由教師邀請後以 Google／Apple 認領（6.7）。`GET /config` 另回 `apple_enabled`。以上是 `local` 模式（`signup_enabled: false`；App 缺此欄位時預設為 true，故保留）。`AUTH_BACKEND=uniauth` 時**開放註冊**：任何人可在 UniAuth 建立 CycleUni 帳號後使用 UniCou（見 22.38）。
- **帳密登入＝校園 SSO 的暫代**：App 把 Email／密碼登入標示為「使用校園 SSO 登入」（有 Google 時收合在按鈕後），後端行為不變；測試帳號、管理後台照常使用。
- **登入方式**（migration 0001，`user_identities`，PK `(provider, subject)`、`UNIQUE(user_id, provider)`）：一個帳號最多一個 Google、一個 Apple、一個校園 SSO。
- **Apple 登入**：`POST /auth/apple {credential, nonce, name?, client, …}`，以 Apple 公鑰驗證 RS256 identity token（`iss=https://appleid.apple.com`、`aud ∈ APPLE_CLIENT_IDS ∪ APPLE_SERVICES_ID`）；規則與 Google 相同（已連結者登入；否則以已驗證 Email 對應帳號並連結；否則建立學生帳號）。App 端：iOS 用系統的 Sign in with Apple；Web 用 Apple JS（popup，Services ID 由 `/config` 的 `apple_services_id` 提供）；Android 不提供（需要伺服器轉址端點，Apple 帳號的使用者可改用 Web 版）。
- **Nonce**：App 每次登入產生隨機 nonce（32 bytes，base64url），把 SHA-256（hex）交給 Apple／Google，原值隨 token 送到 API（`nonce` 欄位，`/auth/google`、`/auth/apple`、`/auth/reauth` 皆同）。API 比對 token 的 `nonce` claim 與原值的 SHA-256：Apple 一律必填；Google 只要 token 帶 nonce 就必須相符，沒帶 nonce 的 token（舊版 App）仍接受。google_sign_in 與 GIS 只在初始化時收 nonce，因此 Google 的 nonce 是每次啟動（Web：每次載入頁面）一個。
- **登入時的綁定衝突**：Google／Apple 登入以帳號 ID（`sub`）比對；未綁定時才用已驗證的 Email 找帳號並自動綁上。若該 Email 的帳號已綁定同一家的另一個帳號，回 409 `auth.errGoogleAccountMismatch`／`auth.errAppleAccountMismatch`，附 `rebind_token`（10 分鐘，記下新舊 `sub`）、帳號 Email 與現有登入方式 `methods`。App 詢問是否更換綁定，使用者同意後須以帳號現有的登入方式（舊的 Google／Apple 或校園 SSO 密碼）驗證，`POST /auth/rebind` 才把舊的身分換成新的並登入；只憑 Email 不換綁，以防回收信箱接管帳號。權杖過期、或帳號的綁定已變動時回 `auth.errRebindTokenInvalid`。
- **登入方式查詢與帳號合併**：`GET /me/identities` 回目前帳號的登入方式（重新驗證身分時供 App 選擇證明方式；`uniauth` 模式回 UniAuth 的）。UniCou 不提供連結／解除連結登入方式的 API：身分管理在 UniAuth，`local` 模式的登入方式在登入時自動連結（見上）。帳號合併只由 UniAuth 的 `account.merged` 事件觸發：`mergeData` 把被併入帳號 B 的課程成員與擁有者、點名、作答（含 `respondent_key`）、作業、分組、公告已讀、互評、檔案、建立者欄位、自訂課表、好友（去重）、封鎖（去重）與登入方式移到保留帳號 A，B 的 token 全數失效並以 `merged+<id>@invalid.unicou` 停用。兩帳號同在一門課時逐筆合併（22.40）。拒絕條件：被併入帳號已停權或停用（`auth.errMergeSuspended`）、同一門課裡一個是教職員、一個是學生（`auth.errMergeRoleConflict`）、有進行中的點名或作答或未結束的考試時段（`auth.errMergeBusy`）。

- **刪除帳號**（App Store 5.1.1(v)）：`DELETE /me`（需最近登入）。仍是課程主授教師時回 409 `auth.errDeleteOwnsCourses`（附 `course_count`），須先刪除課程或交給其他教師。刪除會清除 Email、姓名、密碼、登入方式、好友、自訂課表、推播裝置、連結與所有工作階段，早期預警裡關於本人的決定與老師說明（22.60），以及名單差異報告與校務同步錯誤紀錄裡的本人資料；課程成員改為 removed，作答與出缺席紀錄保留給教師，顯示為「已刪除的使用者」。
- **服務條款與隱私權政策同意**（migration 0001，`user_consents`，PK `(user_id, version)`）：文件另行發布，網址為 vars `PRIVACY_URL`／`TERMS_URL`，由 `GET /config` 的 `privacy_url`／`terms_url` 提供（空字串＝改用說明中心的 `/terms`、`/privacy`），目前版本 `POLICY.TERMS_VERSION` 見 `terms_version`。`GET /me` 回 `terms: {version, accepted_at}`（`accepted_at` 為同意目前版本的時間，未同意為 null）。未同意目前版本時，除 `GET /me`、`POST /me/terms`、`DELETE /me`、`DELETE /me/push-tokens/{token}`、`POST /auth/logout|logout-all|reauth` 外一律 403 `auth.errTermsRequired`；`POST /me/terms {version}` 記錄版本與時間（重複同意保留第一次；版本不是目前版本回 409 `auth.errTermsOutdated`），寫入稽核 `account.terms_accept`。文件有實質變更時調高 `TERMS_VERSION`，所有人下次使用時重新同意。App 在首次登入或版本更新後顯示 `/consent`，登入頁與帳號頁連到兩份文件；登入頁按鈕下方寫「點擊登入即表示你同意我們的服務條款與隱私權政策。」。刪除帳號後同意紀錄保留（使用者列匿名化，非刪除）。
- **密碼規則**（承襲 UniBooks）：常見密碼、全數字、與 Email／姓名過於相似皆拒絕（`auth.validation.passwordTooCommon|passwordNumeric|passwordTooSimilar`）。啟用與重設連結先讀取、通過檢查後才在同一個 batch 中作廢，密碼被拒或寫入失敗時連結仍可使用。

### 22.16 管理員兩步驟驗證（Passkey、Google、Apple、學校；migration 0016_second_factor_method.sql）

**規則**（2026-12-23 使用者決定）：`ADMIN_PASSKEY_REQUIRED="1"` 時，管理後台需要兩步驟驗證，只用密碼不算；用通行密鑰、Google、Apple 或學校帳號登入都算，不再另外詢問。變數沿用舊名，兩種帳號模式意思相同。本節是 `local` 模式，`uniauth` 模式見 22.39。

通行密鑰承襲 UniBooks（`@simplewebauthn/server` 與 `/browser`）。結果綁定在「這次登入的工作階段」（refresh family）上，不改 token 格式。

- 表（migration 0001）：`user_passkeys`（credential id、公鑰、counter、transports、名稱）；`webauthn_challenges`（單次使用，5 分鐘，讀取即刪除）；`session_second_factors`（family 通過的時間；`method`（migration 0016）：`passkey`＝通過本地通行密鑰，`sign_in`＝登入本身不是用密碼）。
- `GET /me/passkeys`、`POST /me/passkeys/register/options|verify`（需最近登入，最多 10 把）、`DELETE /me/passkeys/{id}`（`ADMIN_PASSKEY_REQUIRED=1` 時，管理員要先連結 Google 或 Apple（且本站有開放該登入方式）才能刪最後一把，否則 409 `auth.errPasskeyLast`；只連結學校帳號不算，學校隨時可能停用）。
- `POST /me/second-factor/options|verify`：以自己的 passkey 回答挑戰，該工作階段 `SECOND_FACTOR_TTL`（12 小時）內視為通過。
- Google、Apple、學校登入成功時記為 `sign_in`，同樣 12 小時；token 輪替不影響。換綁登入方式時，以 Google／Apple 證明才記，以密碼證明不記。`POST /auth/reauth` 以 Google／Apple 確認會重新記時間；以密碼確認則沿用原本的 `sign_in` 紀錄與時間，本地通行密鑰的紀錄不沿用（要再驗證一次）；以本地通行密鑰確認（§22.39）則新的工作階段記為 `passkey`。
- `/admin/*` 掛 `requireSecondFactor()`：

  | 登入方式 | `"0"` | `"1"` |
  | --- | --- | --- |
  | 密碼，沒有通行密鑰 | 直接進入 | 403 `auth.errSecondFactorEnrolRequired`（後台導向帳號頁：新增通行密鑰，或改用其他方式登入） |
  | 密碼，有通行密鑰 | 403 `auth.errSecondFactorRequired`（後台跳出通行密鑰驗證並自動重試） | 同左 |
  | Google／Apple／學校，沒有通行密鑰 | 直接進入 | 直接進入 |
  | Google／Apple／學校，有通行密鑰 | 403 `auth.errSecondFactorRequired`（同上） | 直接進入 |

  超過 12 小時視同密碼登入。`wrangler.jsonc` 目前是 `"0"`，管理員都準備好後再改為 `"1"`。
- **測試**：`api/test/routes/passkeys.test.ts`、`auth.google.test.ts`。
- Relying party 取頁面來源（允許的 Origin 標頭，否則請求本身的 origin）。

### 22.17 排程點名改為選用（自動開放預設關閉）

- 每個排程有 `auto_open`（migration 0001，預設 0）。只有開啟時 cron 才會到點自動開放；關閉時展開的點名單維持 `scheduled`，教師可手動開始（`POST /attendance/{atid}/open`），整個時窗過後仍由 cron 改為 `cancelled`。
- `POST /courses/{cid}/attendance-schedules` 可帶 `auto_open`（預設 false）；`PATCH /attendance-schedules/{sid} {auto_open}` 隨時切換（封存課程 409），只有值真的改變時稽核 `attendance.schedule.update`。排程 JSON 含 `auto_open`。
- 遷移：既有、未刪除的排程設為 `auto_open=1`，原本已排好的自動點名照常進行；只有之後新建的預設關閉。
- App：建立排程對話框「到點自動開放」開關（預設關）；排程卡片上可直接切換，關閉時不顯示「下次開放」。

### 22.18 即時課堂回饋（T-FBK-03、S-FBK-02，D-17）

學生在課堂中隨時一鍵送出「聽懂了／聽不懂／太快／太慢」（`ok`／`lost`／`fast`／`slow`），老師在即時控制台與投影模式看即時比例與趨勢。對應 2026-12 缺口檢視的 P1。

- **選項（D-17 已決定）**：採缺口檢視建議的四種。兩種講課節奏（太快、太慢）加上理解程度（聽懂了、聽不懂），老師看到就能調整；舊版的「很有趣」不影響教學決策，「我有問題」屬於提問，留給 T-FBK-02 的文字回饋與提問牆。
- **匿名**：一律匿名，沒有記名選項。DO 只為了「每人算一次」保存 `user_id`，從不送出；staff 只收到各選項人數、回饋人數與趨勢。
- **最新為準與失效**：每位學生只有一個目前選擇，再次送出直接覆蓋（快速連點只留最後一次）；送 `null` 撤回；`LIVE_FEEDBACK_TTL`（10 分鐘）後自動失效，比例反映的是「現在」的狀態。前端再點一次已選的選項即撤回。
- **限流**：學生送出 `live-feedback` 每人 30/min（平台 Rate Limiting），開關與重新統計 30/min；DO 端推給 staff 的 `feedback.update` 與作答統計相同，最多每 `LIVE_STATS_THROTTLE_MS`（500 ms）一次，大班同時點擊也只產生少量事件。
- **API**（皆經 `requireActiveCourse`，封存課程 409 `courses.errArchived`）：
  - `PUT /courses/{cid}/live-feedback {open}`（教職員）：開啟時開始新一輪（`round + 1`，清空回饋與趨勢）；已開啟再開啟不影響；關閉時刪除回饋與趨勢。回 staff 檢視。
  - `POST /courses/{cid}/live-feedback/reset`（教職員）：重新統計，清空所有人的選擇、`round + 1`，趨勢保留（看得出何時重新統計）。未開啟 409 `feedback.errClosed`。
  - `PUT /courses/{cid}/live-feedback/mine {choice: ok|lost|fast|slow|null}`（僅學生，天然冪等）：未開啟 409 `feedback.errClosed`。回 `{open, opened_at, round, mine: {choice, expires_at} | null}`。
  - 目前狀態隨 snapshot（`GET /courses/{cid}/live` 與 WS）的 `feedback` 欄位提供：staff 為 `{open, opened_at, round, counts, responders, trend: [{at, counts}]}`，學生為上列的個人檢視。
- **事件**：`feedback.state {open, opened_at, round}`（all；學生遇到新 round 或關閉就清掉自己的選擇）、`feedback.update {round, counts, responders, point}`（staff，`point` 是當分鐘的趨勢點，完整趨勢在 snapshot）、`feedback.mine {round, mine}`（`user:<id>`，同步學生的其他裝置）。
- **趨勢**：DO 以分鐘為單位記錄「該分鐘最後一次變動後的人數」（`LIVE_FEEDBACK_TREND_BUCKET_MS`），最多保留 `LIVE_FEEDBACK_TREND_MAX`（120 點，2 小時）；沒有變動的分鐘由前端沿用上一分鐘。
- **結束**：教師關閉、結束本堂課（`POST /class-sessions/current/end`，沒有播放過題目也會關閉）、課程封存或刪除（`teardown`）、或 `LIVE_IDLE_CLOSE`（12 小時）內沒有任何回饋或教師操作時由 DO alarm 關閉。
- **儲存（遵守 10.3「開放期間只存 DO」，評估後不轉存）**：資料只在 CourseLive DO 的 `live_feedback`、`live_feedback_trend`、`live_feedback_state` 三張表（`units/feedback.ts`），寫入在 `transactionSync` 內完成後才回應，驅逐或重啟不遺失；開放期間與結束後都**不寫 D1**，沒有 migration。不轉存的理由：(1) 資料是匿名、10 分鐘即失效的即時脈動，沒有成績、統計頁或匯出會用到；(2) 轉存後要嘛保存身分（違背匿名），要嘛只剩無法回溯的總數；(3) 不轉存就不需要 seal／flush／驗證狀態機，也不會增加 D1 負載。之後若要做「課後回顧本堂課哪一段聽不懂」，再以 `class_session_id` 為鍵、只轉存分鐘趨勢（不含身分）到新表，沿用 10.3.4 的 chunk upsert。
- **前端**：學生「即時」分頁底部在開啟時出現四個按鈕（觸覺回饋、選中時以該選項顏色標示、失效後自動取消標示）；由課堂工具的「開始收集」開啟（22.111），開啟後老師即時控制台有一列「課堂回饋」：顯示比例條與人數，預設收合，可展開看各選項人數與百分比、每分鐘堆疊趨勢，選單有「重新統計」「關閉回饋」，另有投影按鈕開 `/courses/{cid}/live/feedback`（大字、不顯示任何姓名）。
- **測試**：`api/test/do/feedback.test.ts`（最新為準、撤回、匿名、不寫 D1、驅逐後保留、事件受眾與節流、重新統計、過期、趨勢、隨課堂／閒置／封存關閉、角色），授權矩陣三列；前端 `test/core/realtime/feedback_state_test.dart`、`test/features/live/class_feedback_test.dart`。

### 22.19 平時成績加權（T-GRD-08、S-GRD-02，D-08 修訂）

依 2026-12 缺口檢視 P1 新增。成績總表（T-GRD-04、`grade_summary`）不變，加權結果另開端點與匯出類型，避免既有報表的意義改變。

- **資料**（migration 0001）：`grade_schemes` 每門課一列，只存設定，不存學生分數；每次讀取依 D1 即時計算（同 D-16）。沒有設定時使用預設方案（出席 40、作答率 30、考卷 30；遲到算出席、請假算缺席，與既有出席率一致），學生預設看不到。
- **設定**（`PUT /courses/{cid}/grade-scheme`，staff，`rev` 樂觀鎖，`rev: 0` 為第一次建立）：
  - `weights`：`attendance`、`answer_rate`、`correct_rate`、`exam`、`homework`、`peer`，各為 0～100 的整數，合計必須等於 100（`grades.validation.weightsTotal`）；權重 0 即不納入。
  - `attendance.late_credit`：遲到算幾 %；`attendance.leave_credit`：請假算幾 %，`null` 表示請假不列入分母。準時固定 100%、未到 0%。
  - `visible_to_students`：學生能否讀 `GET /me/grade`（否則 403 `grades.errHidden`）。與 `student_history_enabled` 各自獨立。
  - 寫 audit `grade.scheme`；封存課程不可改（`courses.errArchived`）。
- **各項得分率**（0～1，與其他統計相同只計 `closed` 且未刪除的單位，匿名活動不歸屬個人）：
  - 出席：Σ 計分 ／ 有紀錄的點名單數。學生加入前的點名單沒有紀錄，不列入。
  - 作答率：同 `/stats/students`。
  - 答對率：答對數 ／（作答數 − 無正解的作答數），但考卷的作答要等到已結束、**已公布**且 `review = full`（22.94）才計入對錯，在那之前算作沒有正解；其他活動同 `/stats/students`。教職員的總表、匯出與學生自己看到的用同一個規則（`stats.ts` 的 `shownTally`），所以同一位學生的得分率與平時成績相同；「有正解的作答」是否存在（`available`）也依此判斷。教職員的統計頁（`/stats/*`、`grade_summary`）不變，仍計入所有已結束的考卷。
  - 考卷：各份已結束、**已公布**、非匿名、滿分大於 0 的考卷 `total_score ／ 滿分` 的平均（每份同權）；沒交卷以 0 計。公布後才計入（與作業相同，22.32 Q8），所以待補考的學生不會先被算 0；抽題考卷的滿分為每人滿分（22.32.2）。
  - 作業：各份已發布或已截止、未刪除的作業得分率的平均（每份同權）。有滿分的作業為 `score ／ max_score`（未繳或未評分以 0 計），**公布成績後才計入**；沒有滿分的作業為已繳 1、未繳 0（22.26）。沒有任何計入的作業時此項 `available: false`。
  - 互評：各份已結束互評中，該生收到的分數 ／ 項目滿分的平均（組間模式取所屬快照組別的分數，組內模式取個人分數；只計啟用評分的項目）。
- **合併**：課程完全沒有資料的項目（尚無點名單、考卷、作業、互評或有正解的作答）標為 `available: false`，不列入，其餘權重等比放大；有資料而學生沒有值時以 0 計。例外：沒有可計分的點名單的學生（請假設為不列入（`leave_credit: null`）而紀錄全部是請假，或在最後一次點名後才加入），出席對該生不列入，其餘權重等比放大（決定，2026-12-27）；`GET /me/grade` 對該生回 `available: false`，教師總表的項目仍是整門課的，該格為 null。平時成績 = Σ 權重 × 得分率 ／ Σ 可用權重 × 100，取兩位小數。
- **回應**：`GET /grades` 回 `{scheme, components: [{key, weight, available}], assignments: [{id, title, due_at, max_score, scores_released}], results: [{user_id, display_name, student_no, seat_no, scores, homework: {<hid>: {submitted, score}}, total}], next_cursor}`，依座號分頁；`GET /me/grade` 回 `{components, scores, attendance, total}`。兩者都 `private, no-store`、不走 Edge 快取：考卷批改、作業與互評不遞增 `stats_rev`。
- **匯出**：`kind: weighted_grades`，欄位為座號、學號、姓名、各權重大於 0 的項目（`出席（40%）`，沒有資料的註明「未納入」，數值為百分比）與平時成績，之後每份作業一欄（22.26）。
- **App**：教師在「學生與成績」的「平時成績」看總表（可排序；沒有資料的項目在表上方以刪除線標示、不出現欄位），「權重設定」對話框編輯權重（合計不是 100% 時不能儲存）、遲到／請假計分與「學生可查看」。學生端在自己的統計頁最上方顯示平時成績卡片，課程未開放時不顯示。


### 22.20 校務系統串接：學校帳號登入與選課同步（C-AUTH-07）

讓學校採購後不必逐門課建課、逐一加學生：師生用學校帳號登入，課程與修課名單依學校的選課資料自動建立與更新。

**學校帳號登入（OAuth 2.0／OpenID Connect）**（migration 0001：`school_sso`、`sso_flows`、`sso_handoffs`；`user_identities.provider` 新增 `school`）

- **設定**：每校一組，平台管理員在管理後台「校務系統串接」填寫（需最近登入），學校管理員唯讀。欄位：授權／Token／Userinfo 端點、JWKS、Issuer、Client ID／Secret（AES-GCM 密封存放，金鑰由 `SECRET_KEY` 以 HKDF 導出）、scope、學校 Email 網域、欄位對應（`sub`、`email`、`name`、學號、身分欄位與代表教師的值）。`POST /admin/sso/discover {url}` 讀 `.well-known/openid-configuration` 帶入端點。所有網址必須是 https。回呼網址固定為 `<站台>/api/v1/auth/sso/callback`，須登記在學校的登入系統。
- **流程**：授權碼＋PKCE（S256），`state`、`nonce` 每次隨機，`sso_flows` 只存雜湊、10 分鐘、只能用一次（`UPDATE … WHERE consumed_at IS NULL … RETURNING`）。有 `id_token` 時以 JWKS 驗 RS256、`iss`、`aud`、`nonce`；只支援 OAuth 2.0 的學校改由 Userinfo 取得身分。
  - Web：`GET /auth/sso/{schoolId}/start?return_to=` 設 `__Host-uc_sso`（HttpOnly、Secure、Lax、600 秒）綁定瀏覽器，防登入 CSRF；回呼設定工作階段 cookie 後轉回 `return_to`（只接受站內路徑），失敗轉到 `/login?sso_error=<code>`。只在 cookie 模式且 App 與 API 同源時提供。
  - App（iOS／Android）：以系統的驗證瀏覽器（ASWebAuthenticationSession／Custom Tabs，`flutter_web_auth_2`）開啟 `start?client=native&code_challenge=`，回呼轉到 `com.cycleuni.unicou:/sso?code=`（失敗為 `?sso_error=`；macOS 相同，Windows 改為本機連接埠，見 §22.83），App 以 `POST /auth/sso/exchange {code, code_verifier}` 換取工作階段；交接碼 2 分鐘、只能用一次，且綁定 App 的 PKCE challenge。
- **帳號對應**：先以 `(school, sub)` 找已連結的帳號；否則只在 Email 網域屬於學校設定的網域時以 Email 對應既有帳號並連結（管理員帳號一律不以 Email 連結，回 `auth.errSchoolEmailTaken`）；都沒有則建立帳號。登入時寫入學校與學號，身分欄位符合教師值時把學生帳號升為教師（不降級）。
- **錯誤**：`auth.errSchoolSsoUnavailable`（未啟用）、`auth.errSchoolSsoFailed`、`auth.errSchoolSsoNoEmail`、`auth.errSchoolAccountMismatch`、`auth.errSchoolEmailTaken`、`auth.errSchoolHandoffInvalid`。

**選課同步**（`courses.school_id`、`courses.external_key`，唯一索引 `(school_id, external_key)`；`school_roster_sources`、`school_roster_syncs`）

- **資料列**：`{course_code, course_title, role: teacher|ta|student, email, name?, student_no?}`，一列一人一門課。課程以 `external_key = "<學期>|<課號>"` 對應：第一次出現時建立（第一位教師為主授教師，其餘教師為共同教師，助教加入為助教），之後沿用。沒有教師的課程不建立（`schools.validation.rosterNoTeacher`）。名單中尚無帳號的人建立待啟用帳號，之後以學校帳號、Google 或 Apple 登入時認領。
- **誰能因名單成為教師**（`AUTH_BACKEND=uniauth`）：學校管理員的上傳與學校 API 只能把信箱在本校網域（含學生網域與子網域）的人建立或升為教師；其他人已是教師才加入（但不視為學校確認過，`self_teachers` 不清除），否則該列回 `schools.validation.rosterStaffDomain`，同課其他列照常同步，主授教師改取下一位可用的。平台管理員上傳不受限。本校沒有網域資料時只接受既有教師。
- **退選**：同步只移出 `joined_via = 'import'` 且不在這次名單上的學生；以加課碼或由老師手動加入的學生、教師與助教不會被移除。
- **上傳**：由後台解析檔案後走分段匯入（§22.116、§22.117）。原本的 `POST /admin/schools/{id}/roster-sync` 已於 §22.117 移除；`syncRoster` 的規則仍由學校 API 與匯入套用使用。
- **學校 API**：`PUT /admin/schools/{id}/roster-source {enabled, url, token?, term}`（權杖密封存放；學期或網址變更時重新開始），`POST …/roster-source/run` 立即執行（近期登入）。每小時的排程對每校每天同步一次，每次最多 20 秒，未完成時記下游標，下一個整點續跑。學校需提供的介面：

  ```
  GET {url}?term={學期}[&cursor={next_cursor}]
  Authorization: Bearer {token}
  → 200 { "rows": [ {course_code, course_title, role, email, name?, student_no?} ], "next_cursor": "…" | null }
  ```

  同一門課的所有列必須在同一頁（同步會移出該課名單中沒有的學生）。失敗（非 2xx、逾時 15 秒、格式不符）記為 `admin.errRosterSourceFailed`，下一個整點從同一游標重試。
- **紀錄**：學校 API 每批寫入 `school_roster_syncs`（來源 api，改版前另有 upload；學期；摘要：課程數、新建、加入、移出、問題數），`GET /admin/schools/{id}/roster-syncs` 供管理後台顯示；摘要裡有問題的列附 Email，保留 90 天；本人刪除帳號時清除該 Email，問題本身保留。設定變更與同步寫稽核 `school.sso_update`、`school.sso_delete`、`school.roster_source_update`、`school.roster_sync`。刪除學校時一併清除這些設定，課程保留但不再受學校管理。

### 22.21 匿名提問牆（T-INT-05、T-INT-06、S-INT-03、S-INT-04，D-22）

學生在課堂中隨時匿名提問，其他學生按讚，依讚數或時間排序；老師標記已回答、置頂、隱藏，可開關、清空，並可投影。對應 2026-12 缺口檢視的 P1（Slido／Mentimeter 的核心功能）。仿照 §22.18 的課堂回饋，做成 CourseLive DO 的一個單元（`api/src/durable-objects/live/units/qa.ts`）。

- **匿名（D-22，比照 D-05）**：DO 保存提問者與按讚者的 `user_id`，只用來做每人冷卻、題數上限、「每人每題一讚」與「不能讚自己」，以及日後的濫用處理；任何 API 回應、WS 事件、快照或匯出都不帶 `user_id`。學生只知道哪些是自己的提問（`mine`）、哪些按過讚（`voted`）；staff 什麼身分都看不到。
- **限制**：字數 1～`LIVE_QA_MAX_CHARS`（200，以字元計，前後空白去除，zod `qa.validation.text`／`textTooLong`）；同一學生兩次提問間隔 `LIVE_QA_ASK_COOLDOWN`（10 秒，429 `qa.errTooFast`，`extra.wait` 秒數；被隱藏的提問也算）；每位學生未被隱藏的提問最多 `LIVE_QA_MAX_PER_USER`（10）則、整面牆最多 `LIVE_QA_MAX_QUESTIONS`（300）則（409 `qa.errFull`）。平台 Rate Limiting：提問與撤回 10/min、按讚 60/min、教師操作 30/min。
- **API**（寫入皆經 `requireActiveCourse`，封存課程 409 `courses.errArchived`）：
  - `PUT /courses/{cid}/live-qa {open}`（教職員）：開啟；關閉只停止新提問與按讚，清單保留，重新開啟接續原清單。回 staff 檢視 `{open, opened_at, questions}`。
  - `POST /courses/{cid}/live-qa/clear`（教職員）：刪除所有提問與讚並關閉。
  - `POST /courses/{cid}/live-qa/questions {text}`（僅學生，201）：未開啟 409 `qa.errClosed`。回該題的學生檢視。
  - `DELETE /courses/{cid}/live-qa/questions/{qid}`（僅學生，只能撤回自己的，204；否則 404 `qa.errNotFound`）。
  - `PUT /courses/{cid}/live-qa/questions/{qid}/vote {up}`（僅學生，天然冪等）：未開啟 409 `qa.errClosed`；自己的提問 409 `qa.errOwnQuestion`；不存在或已隱藏 404 `qa.errNotFound`。
  - `PATCH /courses/{cid}/live-qa/questions/{qid} {answered?, pinned?, hidden?}`（教職員，至少一個欄位，`qa.validation.flag`）。
  - 目前狀態隨 snapshot 的 `qa` 欄位提供：`{open, opened_at, questions: [{id, text, created_at, votes, answered, pinned, hidden?(staff), mine?, voted?(學生)}]}`，排序為置頂、讚數多、較早者在前；學生看不到被隱藏的提問。
- **事件**：`qa.state {open, opened_at, cleared}`（all；`cleared` 時前端清空清單）、`qa.question {…}`（新提問或狀態變更；學生版送 all／新的 `students` 受眾，staff 版含 `hidden` 送 staff）、`qa.removed {id}`（撤回送 all，被隱藏只送 `students`）、`qa.votes {votes: [{id, votes}]}`（all，與作答統計相同最多每 `LIVE_STATS_THROTTLE_MS` 一次，由 DO alarm 合併送出）、`qa.mine {id}`、`qa.voted {id, voted}`（`user:<id>`，同步本人其他裝置）。`Audience` 為此新增 `students`（非 staff 的連線）。
- **結束與保存**：只存在 DO 的 `live_qa_question`、`live_qa_vote`、`live_qa_state` 三張表，**不寫 D1、沒有 migration**；清空、結束本堂課（`POST /class-sessions/current/end`，沒有播放題目也會清空）、課程封存或刪除（`teardown`）、或 `LIVE_IDLE_CLOSE`（12 小時）內沒有任何提問、按讚或教師操作時由 alarm 整面刪除。理由同 §22.18：匿名、課堂即時、沒有成績或匯出用途；若之後要做「課後提問整理」，只轉存文字與讚數（不含身分）。
- **前端**（`app/lib/features/live/qa_wall.dart`）：學生「即時」分頁底部在提問牆開啟（或仍有提問）時出現「提問牆 · N 則提問」列，點開 `/courses/{cid}/live/qa`：熱門／最新排序、讚數按鈕（自己的提問改為撤回）、底部輸入框與匿名說明，關閉時顯示提示並隱藏輸入框。由課堂工具的「開放提問」開啟（22.111）；開放中或仍有提問時，老師即時控制台有一列「提問牆」：開關、題數、「查看」與投影按鈕；同一頁面對 staff 顯示每題的「標記已回答／置頂／隱藏」選單，右上選單可停止提問與清空（需確認）。投影 `/courses/{cid}/live/qa-projector`：大字依讚數列出，不顯示被隱藏的提問與任何身分。
- **測試**：`api/test/do/qa.test.ts`（匿名、每人一讚、排序、字數與冷卻與上限、撤回、隱藏、事件受眾與節流、不寫 D1、隨課堂／閒置／封存清空、角色），授權矩陣六列；前端 `test/core/realtime/qa_state_test.dart`、`test/features/live/qa_wall_test.dart`。

### 22.22 問答題文字雲（T-LIVE-17）

問答題（`text`，不含圖片作答）的答案即時聚合成文字雲，對應缺口檢視 P2。全在前端計算（`app/lib/features/live/word_cloud.dart`），後端沒有新增任何東西，沿用現有的 `GET /activities/{aid}/responses`（控制台 `console`、投影 `projector` 檢視，後者在 `show_names=0` 時本來就不帶姓名）。

- **斷詞**：Flutter 沒有 `Intl.Segmenter`，採不需字典的做法：(1) 去頭尾標點後不含空白、不超過 8 字的簡短答案整句當一個詞（「用一個詞形容…」類題目最常見）；(2) 其餘答案中的連續漢字切成重疊雙字詞（bigram），含「的、了、是、我、很…」等虛詞的組合略過；(3) 拉丁字母與數字取整個單字、轉小寫，略過常見英文停用詞與單一字母。每則答案中同一詞只算一次，避免單人重複灌字。
- **呈現**：取最常出現的前 40 個（控制台 30 個），字級依次數在最小與最大字級間線性縮放，最常出現的排在中間、粗體；顏色依詞固定，畫面更新時不跳色。
- **位置**：控制台在問答題的「N 則回答」下方直接顯示；投影模式在答案上方有「答案卡片／文字雲」切換，預設卡片（不改變既有行為）。答案更新的時機與答案卡片相同（作答數變化時重新讀取）。
- **限制**：雙字詞會產生少量跨詞組合（例如「得機」），以次數排序後通常不會進入前段；需要更好斷詞時再評估把 `Intl.Segmenter`（Web）或伺服器端斷詞加進來。
- **測試**：`test/features/live/word_cloud_test.dart`（斷詞、計數與排序、字級、控制台顯示與投影切換）。

### 22.23 學習預警（T-GRD-09、C-GRD-01）

台灣各大學的高教深耕計畫要求「學習預警與輔導」機制與成果數據；點名、作答、作業與平時成績的資料都已在 D1，這裡補上規則、排程、通知與報表。學生端完全不顯示預警（避免標籤化），教師可選擇傳一則關懷訊息。

- **資料**（migration 0001）：
  - `alert_settings` 每門課一列（`config_json`、`rev` 樂觀鎖）；沒有列時用預設規則，全部開啟。`courses.department`（自由文字，最多 60 字）是學校統計的歸屬系所，由教師在預警設定中填寫。
  - `learning_alerts`：每個（課程、學生、規則）**一列**（唯一索引），欄位 `value`／`threshold`（觸發時的數值與門檻）、`status`（`open`｜`cared`｜`resolved`）、`note`、`triggered_at`、`checked_at`、`cleared_at`、`handled_by`／`handled_at`、`care_sent_at`、`episode`、`rev`。
- **規則**（`schemas/alerts.ts`，皆可個別關閉，`enabled: false` 關閉整門課；只計 `closed` 且未刪除的單位，匿名活動不歸屬個人）：
  - `consecutive_absence.count`（2～20，預設 2）：學生最近 N 張有紀錄的點名單都是「未到」（請假不算）。`value` 為連續缺席次數。
  - `absence_rate.percent`／`min_sheets`（預設 20%／3）：未到 ÷ 有紀錄的點名單 > 門檻，且已有至少 `min_sheets` 張。
  - `answer_rate.recent`／`percent`（預設 5 題／50%）：課程最近 N 個已結束、非匿名、非互評的題目中作答的比例 < 門檻（組別作答依 D-14 快照算給組員）；題目不足 N 題時不判斷，在最早那題結束後才加入的學生暫不判斷。
  - `grade.below`（預設 60）：平時成績（22.19）< 門檻；沒有任何可計分項目（`total` 為 null）時不判斷。
  - `overdue_homework.count`（預設 1）：已發布或已截止、截止時間已過、在學生加入後才截止、沒有繳交的作業份數 ≥ 門檻。
- **排程**（`jobs/learningAlerts.ts`，cron `0 23 * * *`＝台北 07:00，`runAlone`）：對未刪除、未封存、有在學學生且未關閉預警的課程，每次 4 門並行呼叫 `evaluateCourse()`；單一課程失敗只記錄、不中斷。對每門課：
  - 條件成立且沒有列 → 新增（`open`，episode 1），計入「新預警」；
  - 條件成立且列已標 `cleared_at` → 重新開啟為新一輪（`status: open`、清除處理欄位與 `care_sent_at`、`episode + 1`、保留備註），計入「新預警」；
  - 條件成立且列仍有效 → 只更新 `value`／`threshold`／`checked_at`，**不再提醒**；
  - 列仍有效但條件不再成立（含學生退選、規則關閉） → 設 `cleared_at`（App 顯示「已改善」）。
  - 有新預警時，對該課程有裝置的教師與助教各送一則 `alert` 推播（14.2），同一天同一人去重。
- **API**（staff；學生 403）：
  - `GET|PUT /courses/{cid}/alert-settings`：規則、`department`（`null` 或空字串清除）、`rev`；寫 audit `alert.settings`；封存課程不可改。
  - `GET /courses/{cid}/alerts?status=&include_cleared=1`：`{results, counts: {open, cared, resolved}}`，`open` 在前、新的在前，最多 1000 筆；預設不含已改善的列，`counts` 只計仍有效的列。列含學生姓名、學號、座號與 `handled_by_name`。
  - `PATCH /courses/{cid}/alerts/{aid}`：`{rev, status?, note?}`（備註最多 1000 字），狀態改變時記錄 `handled_by`／`handled_at`（改回 `open` 則清除）；寫 audit `alert.update`。
  - `POST /courses/{cid}/alerts/{aid}/care`：`{message}`（1～200 字），每一輪預警限一則（409 `alerts.errCareAlreadySent`）；學生已退選或沒有可推播的裝置 → 409 `alerts.errNoDevice`；推播未設定 → 503 `common.errUnavailable`。先以 `care_sent_at IS NULL` 條件更新佔位再送出，送出失敗時還原。`open` 的預警自動改為 `cared`。訊息只推播、不存 D1；audit `alert.care` 只記長度。
  - `GET /admin/stats/alerts?days=&school_id=`（A、SA；`days` 1～400，預設 180）：期間內觸發的預警依課程與系所彙總：修課人數、預警學生數、預警次數、各規則次數、已關懷、已處理、處理率（(已關懷＋已處理) ÷ 預警次數）。SA 只看得到授課教師屬於自己學校的課程（同 `statsScope`）。
  - `GET /admin/stats/alerts/export?format=csv|xlsx`：同上，每門課一列（學校、系所、課程、學期、授課教師、修課人數、預警學生數、預警次數、各規則、已關懷、已處理、處理率%），同步回傳檔案（CSV 含 BOM；文字格防公式注入）。
- **App**：「學生與成績」的清單與「作答統計」頁進入「學習預警」（`/courses/{cid}/stats/alerts`）：依狀態篩選（含各狀態數量）、可顯示已改善的列；點一筆可改狀態、寫備註、傳關懷訊息（預設一段問候，可改寫）；「預警設定」對話框調整各規則、門檻與系所，超出範圍時不能儲存。
- **管理後台**：`/admin/alerts/`「學習預警」頁：總計卡片、依系所表、依課程表，匯出 CSV／Excel；平台管理員可選學校。

### 22.24 課程討論區與私訊老師（T-FBK-04、S-FBK-03、T-FBK-02 一對一回覆）

課後也留得住的文字交流，分兩塊：全班看得到的**公開討論**（老師開主題、學生留言，例如「一分鐘心得」），以及學生與老師一對一的**私訊老師**。與 §22.18 課堂回饋、§22.21 提問牆不同：存在 D1，不隨課堂結束清除，也不匿名。

- **資料**（migration 0002）：`discussion_topics`（標題 1～100 字、說明最多 5000 字、`replies_open`、軟刪除）、`discussion_replies`（1～2000 字、軟刪除）、`course_messages`（每門課每位學生一串，`student_id` 為對話的學生、`sender_id` 為實際發送者，1～2000 字）、`courses.messages_open`（預設關閉）。上限在 `POLICY.DISCUSSION_*`。
- **公開討論 API**：
  - `GET /courses/{cid}/discussions`（成員，分頁，新到舊）：每個主題帶 `reply_count`、`last_reply_at`、`replies_open`、`edited`。
  - `POST /courses/{cid}/discussions {title, body?}`（教職員，201）。
  - 還原（docs/11 §8，刪除後 30 天內）：`POST /discussions/{did}/restore`（教職員）；`POST /discussions/{did}/replies/{replyId}/restore`（教職員任何留言；作者只能還原自己刪的，以稽核紀錄 `discussion.reply_delete` 判斷）。
  - `GET /discussions/{did}`（成員）：主題與所有留言（舊到新）。留言的 `author` 帶 `staff`；教職員另看得到學生的 `student_no`，同學之間只看得到姓名。`mine` 標出自己的留言。
  - `PATCH /discussions/{did} {title?, body?, replies_open?}`（教職員）：只改 `replies_open` 不算編輯（`edited` 不變）。`DELETE /discussions/{did}`（教職員，204）。
  - `POST /discussions/{did}/replies {body}`（成員，201）：主題關閉留言時學生得到 409 `discuss.errClosed`，教職員仍可留言。`DELETE /discussions/{did}/replies/{replyId}`：作者本人或教職員（同學 403）。
- **私訊老師 API**：
  - `PUT /courses/{cid}/messages/open {open}`（教職員）：開關學生私訊。關閉只擋學生傳新訊息，舊對話照常可讀，教職員隨時可回覆。
  - `GET /courses/{cid}/messages`（教職員）：`{open, threads}`，每串帶學生（姓名、學號、座號）、最後一則、則數、`awaiting_reply`（最後一則是學生傳的），最新的在前。
  - `GET`／`POST /courses/{cid}/messages/me`（學生）：等同 `{uid}` 為本人，給不知道自己使用者 id 的呼叫端（AI 工具）。
  - `GET /courses/{cid}/messages/{uid}`（教職員看任一學生；學生只能看自己，`uid` 為本人，否則 404）：`{open, student, messages}`，舊到新，每則帶 `from_student`、`mine`。
  - `POST /courses/{cid}/messages/{uid} {body}`（201）：學生只能傳到自己那串，未開放時 409 `discuss.errMessagesClosed`；對象必須是這門課的學生（否則 404）。
- 寫入（建立主題、留言、私訊、開關）都經 `requireActiveCourse`；平台 Rate Limiting 各 30/min。不推播（D-18）。帳號合併與刪除沿用既有規則：課程紀錄保留在「已刪除的使用者」名下。
- **App**：課程新增「討論」分頁（教師在「公告」組內，22.112），上方切換「公開討論／私訊老師」（教職員為「學生私訊」）。主題頁列出留言，底部「我要留言」輸入框；教職員右上選單可編輯、關閉／開放留言、刪除。私訊：學生直接看到自己的對話與輸入框，未開放時顯示「私訊功能關閉中，老師開啟後才能傳訊息」；教職員先有「開放學生私訊」開關，再列出各學生的對話（待回覆者標記），點進去回覆。
- **測試**：`api/test/routes/discussions.test.ts`、授權矩陣。

### 22.25 題組與考卷逐題投影（T-LIVE-09、T-QST-11、T-EXAM-01）

原本投影模式只顯示題組與考卷的第一題（22.9 的待處理項目），現在教師可在控制台與投影模式逐題切換。

- **後端資料**：不需要新增事件。DO 的 `stats.update`（節流 `LIVE_STATS_THROTTLE_MS`，10.7）與 `GET /activities/{aid}/stats` 本來就帶每一題的 `items[]`（`option_counts`、`answered_count`、`correct_count`；記名題才有 `answered_user_ids`，匿名題沒有，D-05）。問答題的答案卡片與文字雲以 `GET /activities/{aid}/responses?item={item_id}&view=projector` 只讀目前這一題，`show_names=0` 時不帶姓名（D-21）。
- **考卷作答中不給學生任何全班結果**：考卷在結算完成（`closed`）之前，也就是 `open` 與結算中（`closing`／`flushing`／`flush_failed`），即使教師打開「公布正解」，學生也不會收到 `stats.update`、`activity.updated` 的正解，`GET /activities/{aid}/stats` 對學生回 403 `live.errNotRevealed`，`GET /activities/{aid}/my-response` 也不帶 `is_correct`／`score`，交卷後也一樣（`CourseLive.keyLocked` 對 `exam` 一律鎖定，`sendKeyAfterAnswer` 不送）。結算完成後依公布狀態開放（S-EXAM-02）。題組與單題在結算完成前公布，只有已作答的學生（或組）看得到正解與全班結果；結束後的寬限內仍收作答，所以其他人要等結算完成，由 `activity.settled` 直接帶到，不必重新讀取。兩邊共用 `policies/keyLock.ts` 的 `keyHeld`。教師控制台不受影響；投影畫面全班都看得到，所以考卷作答中（`open`）投影只顯示題目、全體作答數與「本題 n 份作答」，加一行「結束後顯示結果」：不顯示正解、各選項的作答分布、「其他」的文字，也不顯示問答題的答案卡片或文字雲。考卷結束（結算中或已結束）後才依原樣顯示。
- **控制台**：題組與考卷上方有題號列（「全部」與 1…N）與上一題／下一題按鈕，鍵盤 ← → 也可切換；預設「全部」（逐題列出，與先前相同），選一題時只顯示該題的題目、統計圖、正解標示、作答名單與文字雲。投影按鈕帶 `?item=` 讓投影從同一題開始。
- **投影模式**：一次一題，大字顯示「第 n / N 題」、上一題／下一題（大按鈕）與可橫向捲動的題號列，← → 切換；每題顯示自己的統計圖（公布後標示正解）、全體作答數與「本題 n 份作答」、問答題的答案卡片／文字雲切換，沿用單題的元件。
- **前端**：`app/lib/features/live/item_nav.dart`（`ItemNavigator`、`ItemKeys`），`projector_page.dart`、`live_console.dart`；`ActivityStats.item()` 在多題時找不到該題就回 `null`，不再借用第一題的數字。
- **測試**：`api/test/routes/exam.test.ts`（考卷作答中學生收不到統計與正解、教職員拿到每一題的統計）；`app/test/features/live/projector_items_test.dart`（含考卷作答中只顯示作答數、結束後才顯示結果）。

### 22.26 作業評分（T-HW-03、S-HW-02）

原始資料的作業只有繳交，平時成績（22.19）的「作業」因此只能用繳交率。這裡讓作業可以選擇性設滿分、逐份給分與評語，平時成績改用得分率；不設滿分的作業維持只看繳交。

- **資料**（migration 0003）：`assignments.max_score`（`REAL NULL`，`> 0` 且 `≤ 1000`，最多兩位小數；NULL＝不評分）、`assignments.scores_released`（0／1，預設 0）；`assignment_submissions.score`（`REAL NULL`，`≥ 0`）、`feedback`（預設空字串，最多 2000 字）、`graded_by`、`graded_at`。一份繳交一個評分；學生重傳時評分保留（`graded_at < submitted_at` 表示評分後又重傳，App 提示教師）。
- **設定滿分**：`POST /courses/{cid}/assignments`、`PATCH /assignments/{hid}` 多收 `max_score`（數字或 `null`；超出範圍或超過兩位小數（例如 10.125）為 `hw.validation.maxScoreRange`，分數本來就取兩位小數，滿分不需要更細）；`PATCH` 另收 `scores_released`。已有分數高於新滿分時回 400 `common.errValidation`（`fields.max_score: hw.validation.maxBelowScores`）；改為 `null` 時分數保留在 D1 但不再顯示或計分，之後再設滿分即恢復；App 在已有分數時關掉「評分」開關會先跳確認對話框說明這點。
- **評分**：`PUT /assignments/{hid}/submissions/{uid}/grade {score: number|null, feedback?, version?}`（教職員，沿用 `byAssignment(STAFF)`；與考卷批改相同，封存課程仍可評分（22.11）；平台 Rate Limiting `hw-grade` 120/min）。
  - `score` 需作業有滿分（否則 409 `hw.errNoMaxScore`），範圍 0～滿分（否則 400，`fields.score: hw.validation.scoreRange`），伺服器取兩位小數；`score: null` 表示只寫評語或清除分數。沒有滿分的作業也能只寫評語。
  - 學生沒有繳交 → 409 `hw.errNotSubmitted`；已被移出課程的學生（不在繳交清單上）→ 404 `common.errNotFound`。`score: null` 且評語為空＝清除評分（`graded_by`／`graded_at` 回到 null，回應的 `graded_at` 為 null）。可重複呼叫修改，每次更新 `graded_by`／`graded_at`，寫 audit `assignment.grade`（`details` 只記 `user_id` 與分數，不記評語）。
  - `version`（選填，整數 ≥ 1）是教師批改的那一版（繳交清單的 `version`）：學生在批改期間已重新繳交時回 409 `common.errConflict`（附 `current_version`），不寫入成績、稽核，也不通知。沒帶的（舊版 App、MCP）照舊評在目前這一版上。
  - 回 `{user_id, score, feedback, graded_at}`。
- **公布**：比照計分考卷的 `revealed`（`exams.ts` 只在公布後回分數），作業成績也採「教師公布後才可見」，不是給分後立即可見——避免批改到一半學生就看到部分分數。教師在作業頁按「公布成績」（`PATCH {rev, scores_released: true}`），可取消公布。計分作業若還有已繳未評分的份數，確認對話框會提醒「公布後以 0 分計算」。
- **回應**：作業 JSON 多 `max_score`、`scores_released`（教職員與學生都有）。`GET /assignments/{hid}/submissions` 的已繳列多 `score`、`feedback`、`graded_at`（未公布也看得到）。學生 `GET /courses/{cid}/assignments` 的 `my_submission.grade` 只在 `scores_released` 且該份已評分時為 `{score, feedback, graded_at}`（沒設滿分時 `score` 為 null），否則為 `null`。
- **平時成績**（22.19 作業項目改寫）：計入的作業＝已發布或已截止、未刪除，且（有滿分且已公布，或沒有滿分且已結束）。沒有滿分的作業只看繳交，截止前學生還能交，若先以未繳 0 計會讓平時成績在期限內被壓低，所以要等截止日已過（或教師手動結束）才計入；**沒有截止日**的不計分作業可能永遠不會結束，維持原本的規則，發布即計入（未繳以 0 計）。有滿分的作業不看截止日，只看是否公布。每份的得分率：有滿分 `score ／ max_score`（未繳、已繳未評分以 0 計，截在 0～1）；沒有滿分 已繳 1、未繳 0。作業項目＝計入作業得分率的平均（每份同權）；沒有任何計入的作業時 `available: false`。未公布的計分作業暫不計入，因此教師端總表與學生端 `/me/grade` 的結果一致，也不會從平時成績回推未公布的分數。學習預警（22.23）的 `grade` 規則直接使用平時成績，因此跟著改用得分率；`overdue_homework` 只看繳交，不受影響。
- **成績總表與匯出**：`GET /grades` 多 `assignments`（計入順序同匯出：依截止日，無期限排最後）與每列 `homework: {<hid>: {submitted, score}}`（含未公布的分數，供教師檢視）。`grade_summary` 與 `weighted_grades` 匯出在最後加每份作業一欄：欄名 `作業：<標題>（滿分 10）`，未公布者為 `（滿分 10，未公布）`，沒設滿分者為 `（繳交）`（App 的成績總表欄名同樣標「未公布」）；值為分數、「未評分」或「未繳」，沒設滿分的作業為「已繳」／「未繳」。文字格沿用公式注入防護。
- **App**：作業編輯頁新增「評分」開關與「滿分」欄位（預設 100，0 或超出範圍時不能儲存）。教師作業頁的簡介列顯示「滿分 N 分」，按鈕列多「公布成績／取消公布」（確認對話框）與目前狀態；繳交清單的計數為「已繳 x / y 人 · 已評分 a / b 份」，每列顯示分數（或「未評分」）、評語與「評分後學生又重新繳交，待重新評分」（`graded_at < submitted_at`），點列或鉛筆按鈕開啟評分對話框（手機與寬螢幕相同：分數欄附「給滿分」、評語欄，本地先檢查範圍）。對話框送出畫面上那一版的 `version`；收到 409 `common.errConflict` 時保留已輸入的分數與評語，提示學生又重新繳交、這次沒有儲存，重讀該生那一列顯示新的檔案，教師再按一次儲存才評在新版上（讀不到時仍帶舊版號，下次儲存照樣被擋並再讀一次）。學生作業頁在「我的繳交」下方顯示「成績」：已公布時為分數與評語卡片，未公布時提示「老師公布後，這裡會顯示你的分數與評語」，已公布但自己這份尚未評分時顯示「未評分」；成績公布後學生又重新繳交（評分時間早於這份的繳交時間），成績卡下方註明「此成績對應前一版繳交，老師尚未依新版本重新評分」（重新上傳後本機也保留原成績並顯示此註記，直到老師重新評分）。作業編輯頁在已有分數時關掉「評分」開關，會先確認（分數被隱藏、不計入平時成績，重新開啟即恢復）。教師端「已評分」的計數：計分作業以有分數為準（只寫評語仍算未評分），不計分作業以有評語為準。「統計 › 平時成績」表格在平時成績欄後加每份作業一欄。
- **測試**：`api/test/routes/assignmentGrading.test.ts`（評分、公布、驗證（含滿分兩位小數）、平時成績（不計分作業截止前不計入）與匯出），授權矩陣新增一列；App `test/features/assignments/assignments_test.dart`（編輯滿分、手機與寬螢幕評分、公布、學生端、關閉評分的確認、重新繳交後的標示）與 `test/features/grades/grades_test.dart`（作業欄、未公布標記）。

### 22.27 單選「其他」自由填寫與匯入題目（T-QST-13、T-QST-14）

兩項都在題庫：單選題可加一個「其他」讓學生寫自己的答案（問卷、調查最常用），以及從 Excel／CSV 一次建立多題。標籤欄（`activities.tags_json`）一併加入，先由匯入與 API 寫入，為之後的標籤篩選（T-QST-16）鋪路。

- **資料**（migration 0004，`0001_init.sql`）：`activity_items.allow_other`（0/1，預設 0，只用在 `single`）、`activities.tags_json`（JSON 字串陣列，`NULL`＝沒有標籤，≤ 1000 字元）。課程複製與題目複製都帶過去。
- **「其他」**：
  - 出題：`items[].allow_other`（只有 `single` 可為 true，否則 `activities.validation.allowOtherType`）。**考卷不能開放「其他」**：自由填寫無法自動計分，在考卷裡只會是 0 分的陷阱；建立或修改考卷時只要送出的 `items` 有 `allow_other: true`，不論狀態一律 400（`fields['items.N.allow_other']: exam.validation.noOther`）。規則之前已存的考卷資料不遷移、照常作答與計分（「其他」0 分），下次修改題目時才會被要求關掉。題目回應的每個 item 都帶 `allow_other`（含 DO 快照與學生端）。
  - 作答：`answer: {other: "<文字>"}`，前後空白去除後 1～`OTHER_TEXT_MAX_CHARS`（200，以字元計，比照提問牆的短文字上限，遠小於選項 500 字與問答 1000 字）；題目沒有開放時 400 `live.errInvalidAnswer`（`fields.answer: live.validation.otherNotAllowed`），空白或過長 `fields['answer.other']: live.validation.otherText`。存成 `answer_json = {"options": [], "other": "…"}`，所以所有只看 `options` 的程式（抽點、快問快答改答案後重新批改）自然把它當成「沒選任何選項」。
  - 正確與計分：「其他」一律不算對。題目有正解時 `is_correct = 0`（計入答對率分母），沒有正解時 `null`；考卷（`scoreAnswerJson`）有配分的單選題給 0 分。
  - 統計：`computeStats` 對開放「其他」的題目多回 `other_count`（DO 即時 `stats.update`、D1 結算後、檢討頁共用同一函式）；`option_counts` 不含它。「其他」的文字不放進統計，照舊由 `GET /activities/{aid}/responses` 取得（答案原樣 `{options: [], other}`）；匿名題不帶 `user_id`、姓名（D-05），投影檢視在 `show_names = 0` 時也不帶姓名。
  - 匯出：`activity_result` 的「回答」欄寫成 `其他：<文字>`。
  - 抽點（T-INT-03 選項抽籤）：`POST /courses/{cid}/draws` 的 `scope: option` 除了 `option_id`，也可改送 `other_item_id`（二擇一，兩者都送或都沒送為 `draw.validation.optionRequired`），從該單選題答「其他」的學生中抽；題目須屬於這個活動、是單選且開放「其他」，否則 `fields.other_item_id: draw.validation.optionUnknown`。開放中讀 DO 的作答（`item_id` 相同且答案有 `other`），結算後讀 D1（`json_type(answer_json, '$.other') = 'text'`，`lib/sql.ts` 的 `jsonIsText`）。`draw.result` 多 `other_item_id`。App 的抽籤對話框在「選了某選項的人」的選單最後多一項「其他」（題組有多題開放時為「第 n 題：其他」）。
  - App：出題編輯器在單選題選項下方有「開放「其他」」開關；學生作答在選項最後多一列「其他」，選了才出現 200 字的輸入框（選其他選項時取消），空白不能送出；考卷的出題編輯器不顯示這個開關（規則前存下、已開啟的題目顯示停用的開關與說明，儲存時關閉）。舊考卷作答同樣支援，本機草稿一併保存；交卷（含修改後再交）時若有題目選了「其他」卻沒寫內容，提示「第 n 題選了「其他」但沒有填寫內容」並不送出——否則這題不會送出，伺服器保留舊答案，畫面卻顯示已選「其他」（時間到的自動交卷不擋，這題維持原答案）。公布正解後（含歷史紀錄），學生的長條圖標出自己選了「其他」，下方仍顯示自己寫的內容；考卷批改的逐生檢視顯示「其他：…」。控制台、投影與檢討頁的長條圖多一列「其他」（字母位置顯示「…」），下方「「其他」的回答（N）」預設收合，展開只列文字、不列姓名；「其他」的文字對每個開放「其他」的題目各自以 `?item=` 逐頁載完（`app/lib/features/live/other_texts.dart`；作答清單一頁 100 筆且跨所有題目，只抓一頁會漏），標題的數字用統計的 `other_count`（文字還在載入時也正確）。控制台在任何題目的「其他」票數變動時（包括學生改答案、作答數不變）重新載入文字；投影只載目前這一題的文字，作答數或「其他」票數變動時重載，問答題的答案卡片也逐頁載完；檢討頁只在看最新一輪時載入文字（作答清單只有最新一輪），並逐頁載完。
- **匯入題目**：
  - **解析放在 API**：沿用匯出 xlsx 已在用的 `fflate`（解壓縮）加上自寫的最小 SpreadsheetML 讀取（`lib/xlsxRead.ts`：第一個可見的工作表（隱藏的略過）、共用字串／rich text／inline 字串（含 `_x000D_` 跳脫）、數字、布林；公式取快取值；只有格式、沒有內容的儲存格不算一列（Excel 對框線或清除內容後的範圍會寫出這種格子）；垂直合併的儲存格（例如合併的章節欄）往下沿用左上角的值，橫向合併不展開；每個 XML 部分解壓前先看原始大小，單一部分超過 16 MB、或全部合計超過 32 MB 即拒絕，防壓縮炸彈），CSV 用既有的 `parseCsv`（RFC 4180、可有 BOM；新增 `keepBlank` 讓列號與試算表一致），且以嚴格 UTF-8 解碼：不是合法 UTF-8（例如 Excel 中文版預設的 Big5「CSV」）回 `qimport.errUnreadable`，不會匯入亂碼。理由：預覽與寫入跑同一套驗證、錯誤訊息與列號只有一個來源；前端不需要額外的 xlsx 套件（Web 版體積），測試也能直接在 vitest 涵蓋。
  - **無狀態兩步**：`POST /courses/{cid}/question-imports/preview` 只回預覽、不寫任何東西；`POST /courses/{cid}/question-imports?status=draft|ready`（預設 `ready`）把同一個檔案再送一次，重新解析驗證，**任何一列有錯就整份拒絕**（422 `qimport.errInvalidRows`，`extra.errors: [{row, field, message}]`），否則在一個 D1 batch 內全部寫入（`INSERT … SELECT FROM json_each`，每 50 題一句，不受 100 參數上限影響），並寫 audit `activity.import`（題數、狀態、新增章節數）。不另存暫存檔或預覽表，因此沒有過期、清理或併發的問題；代價是檔案要上傳兩次（上限 1 MB，可接受）。
  - **冪等**：寫入端點接受選填的 `Idempotency-Key`（UUID，做法同 `POST /courses/{cid}/quick`）。鍵與「課程＋狀態＋檔案位元組」的雜湊、回應一起存在 `question_import_keys`（8.3），與題目同一個 batch 寫入：同一個鍵重送同一份檔案與狀態，回 200 與第一次的結果（`Idempotent-Replayed: true`），不會重複建題；同一個鍵換了檔案或狀態為 422 `common.errIdempotencyMismatch`；兩個同鍵的請求同時到達時，後到者的 batch 因主鍵衝突整批回滾，改回第一次的結果。鍵保留 24 小時（`IDEMPOTENCY_TTL`）。逐列錯誤的請求不存鍵（沒有寫入）。App 對每份選定的檔案、每種狀態各產生一個鍵，回應遺失後再按一次匯入會帶同一個鍵。兩者皆為教職員、`requireActiveCourse`、平台 Rate Limiting 30/min。
  - **請求本體**：原始檔案（`text/csv`、xlsx 的 MIME、`application/vnd.ms-excel` 或 `application/octet-stream`；以 zip 檔頭 `PK\x03\x04` 判斷是否為 xlsx），或 JSON `{csv}`；上限 `QUESTION_IMPORT_BODY_MAX`（1 MB，超過 413）。其他 MIME 415。
  - **範本**：`GET /courses/{cid}/question-imports/template?format=xlsx|csv&lang=zh|en`（教職員；預設 xlsx、中文欄名），標頭加四列示範（單選、多選、單選開放其他、問答；多選的正解示範用字母 `A,B`，因為那一題的選項本身是數字）。xlsx 範本的每一欄（含預留的選項欄）都設為文字格式（`styles.xml` 的 `numFmtId=49`「@」，`<cols>` 整欄套用，`XlsxWriter({textColumns})`），教師之後在範本裡輸入的 `1,2`、`3/4`、`50%` 會保持原樣。
  - **格式限制**：讀取的是儲存格的值，不是畫面上的樣子。自己建立的 xlsx 若沒有先把欄位設為文字，Excel 會把 `1/2`、`3-4` 等自動轉成日期（讀到的是日期序號，例如 `45658`）、把 `50%` 存成 `0.5`、把分數 `1/4` 存成 `0.25`，匯入的就是轉換後的值；CSV 由 Excel 另存時也已是轉換後的文字。App 的匯入說明提醒這一點：用範本、先把欄位設為「文字」，或直接編輯 CSV。
  - **欄位**（第一個非空白列為標頭，不分大小寫、忽略空白與底線；中英欄名皆可）：`題型／type`（必要；`single`／`單選`、`multi`／`多選`／`複選`、`text`／`問答`）、`題目／prompt`（必要）、`選項1…選項N／option1…`，也接受 `選項A…選項T`、`Option A…`、`OptionA…`，以及單獨的 `A…T`（A＝1，至 T＝20；依編號排序，空白格略過）、`正解／答案／correct`、`開放其他／其他／allow_other`（是／否、yes／no、1／0、空白＝否）、`章節／chapter／folder`、`標籤／tags`。缺題型或題目欄 400 `qimport.errNoHeader`；沒有資料列 `qimport.errEmpty`；超過 `QUESTION_IMPORT_MAX_ROWS`（200）題 `qimport.errTooManyRows`（`extra.max`）；不是可讀的 xlsx／文字檔 `qimport.errUnreadable`。
  - **正解**：以逗號、頓號或分號分隔；數字是選項位置（1 起算），單一英文字母是位置（A＝1），其他文字比對選項內容。數字同時是另一個選項的文字時（選項為 2、3、5，正解寫 2：是第 2 個選項「3」還是選項「2」？）無法判斷，該列回 `correctAmbiguous`，請改用字母或選項文字；數字所指的位置剛好就是同文字的選項（選項 1、2、3 寫 2）不算模稜兩可；數字超過選項數但等於某個選項的文字（選項 10、20、30 寫 20）視為選項文字。單選最多一個正解，多選可多個，可留空（不計答對率）；問答題不可有選項或正解。
  - **逐列驗證**（`qimport.validation.*`，每列可多個欄位錯誤）：`typeInvalid`、`promptRequired`、`promptTooLong`（5000）、`needTwoOptions`、`tooManyOptions`（20）、`optionTooLong`（500）、`textHasOptions`、`textHasCorrect`、`correctInvalid`、`correctAmbiguous`、`singleOneCorrect`、`otherInvalid`、`otherSingleOnly`、`folderTooLong`（50）、`tooManyTags`（10）、`tagTooLong`（30）。預覽回 `{total, valid_count, error_count, new_folders, rows: [{row, type, prompt, options: [{label, is_correct}], allow_other, folder, tags, errors: [{field, message}]}]}`，`row` 是檔案中的列號（標頭為第 1 列）。
  - **寫入**：每列一個 `question`（一個 item，標題取題目前 50 字，記名、個人作答、不限時，與 API 新增題目的預設相同）；章節依名稱對到課程現有資料夾，沒有的依出現順序新增在最後；標籤存 `tags_json`。
  - **標籤 API**：`POST /courses/{cid}/activities` 與 `PUT /activities/{aid}` 接受 `tags`（每個 1～30 字、最多 10 個，去除前後空白與重複；`[]` 清除；任何狀態都可改，與標題、資料夾相同）；教職員的題目與題庫列表回傳 `tags`。標籤不可含換行等控制字元（`activities.validation.tagInvalid`；否則 JSON 跳脫後可能超過 `tags_json` 的 1000 字上限），上限以去除重複後計算；匯入時儲存格內的換行視為分隔。App 目前只顯示在匯入預覽，篩選留給 T-QST-16。
  - **App**：題庫列表右上的「匯入題目」圖示開啟 `/courses/{cid}/activities/import`：說明欄位與限制、下載 Excel／CSV 範本（依介面語言）、選擇 .xlsx／.csv → 預覽（總題數、可匯入、錯誤列數、將新增的章節；錯誤列排在最前，標出「第 N 列」與「欄位：原因」）；正解顯示為字母加選項文字（例如「A（玉山）」），方便看出數字被當成位置；有錯誤時匯入按鈕停用並提示修正檔案後重選；沒有錯誤時可選「已儲存（可直接播放）」或「草稿」再匯入，完成後回題庫並重新載入列表與章節（不論從哪個返回方式離開）。檔案以位元組（非串流）送出，存取權杖過期而重送時仍可重送同一份檔案。
- **測試**：`api/test/routes/questionOther.test.ts`（定義檢查、作答與驗證、即時與結算的 `other_count`、匿名的作答清單、匯出欄位、考卷拒絕開放「其他」、規則前的考卷資料 0 分）、`api/test/routes/questionImport.test.ts`（範本可直接預覽且為文字格式、CSV BOM、xlsx 逐列錯誤與列號、選項欄的字母欄名、正解模稜兩可、整份拒絕、寫入與章節、Idempotency-Key 重送與不符、檔案層級錯誤與上限、標籤 API）、`api/test/lib/xlsxRead.test.ts`、`api/test/do/draw.test.ts`（答「其他」的人抽點，開放中與結算後），授權矩陣三列；前端 `test/features/live/other_answer_test.dart`（含考卷編輯器不顯示開關、控制台與投影逐題逐頁載入與改答案後更新）、`test/features/live/console_ext_test.dart`（抽「其他」）、`test/features/exam/exam_answer_test.dart`（「其他」空白不能交卷）、`test/features/activities/question_import_test.dart`（重送帶同一個 Idempotency-Key）。

**一次匯入多個檔案（Zuvio 單題下載；不需 migration）**

目的：Zuvio 的「下載數據」一檔一題，老師要能一次選完，趕在 2027-01-22 備份截止前搬完題庫。只還原題目；作答、點名與成績不匯入，也不儲存上傳的檔案。

- **考慮過的做法**：App 逐檔呼叫 API（30/min 會被擋，跨檔重複檢查與冪等也失效）、`multipart/form-data`（boundary 每次不同，同一個鍵重送會被當成換了檔案）、打包成一個 zip 走現有兩支端點（採用：全部在同一個 batch，位元組固定，冪等照舊）。
- **格式**：`format: 'bundle'`。`application/zip` 裡有 `.xlsx`／`.csv` 且沒有任何 `.xml`／`.qti` 時才是多檔包，其餘照舊當 QTI（智慧大師的匯出同時含 XML 與 CSV）。略過 `__MACOSX/`、`._*`、`~$*` 與其他副檔名。
- **合併**（`services/activities/sheetBundle.ts`）：每個檔案各自經過 `parseQuestions`，依 zip 內順序合併；`row` 重編為 1…N，`source` 是檔名，一檔多題時另有 `source_row`（檔案內的列號）。重複檢查因此跨檔有效。
- **讀不懂的檔案**不影響其他檔案：變成一列 `field: file` 的錯誤（`fileUnreadable`、`fileNotRecognized`、`fileNoQuestions`、`fileTooLarge`）。同儕互評與出缺席檔沿用 `notQuestionFile`。與 QTI 相同，`?skip_invalid=1` 時匯入其餘題目並回 `skipped`；`new_folders` 只算可匯入的題目。
- **上限**：上傳 20 MB（同 QTI）、每檔 1 MB、200 個檔案、合計 200 題、所有 xlsx 解開合計 `QUESTION_BUNDLE_UNZIPPED_MAX_BYTES`（64 MB）；超過回 `qimport.errTooLarge` 或 `qimport.errTooManyRows`。
- **個人題目集**（22.72）的匯入同樣適用。
- **App**：檔案選擇器可多選。選一個檔案時行為不變；選多個時只收 `.xlsx`／`.csv`，打包一次（zip STORE，檔名 UTF-8，同名檔加編號），預覽與匯入送同一份位元組。預覽每題標出檔名。
- **未驗證**：有設正解的 Zuvio 檔沒有真實樣本，正解對不上時留空並提示（docs/09 §13.3）；計分考卷、題組與批次匯出的 `.tar.gz` 不支援。

### 22.28 考卷作答監控（T-EXAM-09、S-EXAM-03，D-07）

考卷進行中，學生端偵測離開作答畫面與多裝置開啟並回報，教師在控制台即時看到，考卷結束後仍可查看。**自 22.30 起為每份考卷的設定（T-EXAM-11，預設關閉）**；以下各項只適用於開啟監控的考卷，未開啟者學生端不告知、不偵測，伺服器 409 `exam.errMonitorOff`。依 D-07：離開超過 5 秒（`POLICY.EXAM_MONITOR_SUSPICIOUS_MS`）記為可疑，**只記錄，不自動交卷、不扣分、不做任何處置**。

- **資料**（migration 0005，`exam_monitor_events`，見 8.3）：存在 D1 而非 DO——監控紀錄量小、不屬於作答資料集、考卷結束後要能直接讀，因此不走 DO 的開放期間暫存與轉存；DO 只負責推播給 staff。每筆依 `run_no` 區分（重設後從新的一輪開始）。`kind`：`device`（某裝置開啟考卷，不顯示，只用來計數；帶裝置類型 `client`／`os`／`browser`）、`leave`（一次離開與回來）、`multi_device`（第二台以上裝置開啟，帶當時的 `device_count`；可疑，`suspicious = 1`）。
- **時間**：伺服器收到時間 `received_at` 為準（列表排序、推播時間）。`left_at`／`returned_at` 為學生裝置時鐘，只供參考；`duration_ms` 取兩者相減（同一時鐘，誤差抵消），上限為考卷已開放的時間與 24 小時，`> 5000` 為 `suspicious`。
- **API**：
  - `POST /activities/{aid}/monitor-events {device_id, client?, os?, browser?, run_no?, events}`（僅課程學生；staff 403；`os`／`browser` 為種類列舉，見 22.30）：`events` 1～50 則（`POLICY.EXAM_MONITOR_BATCH_MAX`），每則帶用戶端 `id`：`{kind: "open", at}`（本裝置開啟考卷）、`{kind: "away", at}`（剛離開：推播 `monitor.away`，並先存成未結束的離開，見下）、`{kind: "leave", left_at, returned_at, picker?, after_submit?}`、`{kind: "beat", at}`（監控仍在執行，可作答時約每 60 秒一次；不是事件，見下）。格式錯誤一律 `monitor.validation.events`。非考卷 409 `exam.errNotExam`；考卷未開啟監控 409 `exam.errMonitorOff`；考卷不在 `open` 409 `exam.errMonitorClosed`；`run_no` 與目前這一輪不同 409 `exam.errStaleRun`（App 收到任一 409 即丟棄暫存）。本輪沒有作答紀錄的學生（例如還沒真正開始）回 200 `stored: 0`，什麼都不存：回 409 會讓 App 從此停止回報。去重：`(activity_id, run_no, user_id, client_id)` 唯一索引，重送同一批只存一次；同一裝置只記一次 `device`。`multi_device` 與 `device` 在同一個 D1 batch（交易）內寫入：`INSERT … SELECT … WHERE` 本次的 `device` 列確實寫入且該生不同裝置數 ≥ 2，兩台同時開啟也只會記一筆、不會漏記；舊裝置重送 `open` 不會多記。限流：平台 Rate Limiting 30/min（22.32.5 起改為 60/min）；每位學生每輪最多存 `EXAM_MONITOR_MAX_PER_USER`（500）則，超過的不存。回 `{stored, suspicious_after_ms}`（`stored` 不含心跳與未結束的離開）。離開以外的訊號（複製貼上、離開全螢幕、失焦，App 的分割畫面、截圖、錄影）走同一個端點，見 22.68。
  - **心跳附在草稿上**：`PUT /activities/{aid}/draft` 可帶 `beat: {device_id}`，等同該裝置另送一則 `beat`，規則相同（考卷開啟監控、`open`、有作答紀錄、同一輪）。收下時回應帶 `beat: true`；不收時不帶，草稿照常儲存，App 改由 `monitor-events` 自己送，由那個端點說明原因。以 App 的上傳與回報器模擬一位學生持續作答 1 小時（每 5～45 秒改一次答案、每 1～3 分鐘換題）：請求從 141～241 個降為 61 個；300 人的 1 小時考卷約從 4.2～7.2 萬個降為 1.8 萬個，免費方案每天 10 萬個。
  - `GET /activities/{aid}/monitor`（教職員，任何狀態）：`{activity_id, run_no, status, enabled, suspicious_after_ms, summary, students, events, truncated}`（`enabled`、`summary` 與學生列的狀態欄位見 22.30）。`events` 為目前這輪的離開與多裝置事件，新到舊，最多 `EXAM_MONITOR_FEED_LIMIT`（300）則；`students` 為全班（22.30），預設可疑次數多、累計離開久者在前。
- **開始作答前沒有題目**：即時事件（`activity.opened`／`activity.updated`，含補送）、即時快照與 `GET /activities/{aid}` 只在學生於本輪有作答紀錄之後才帶題目，且只帶自己的題目（抽題卷原本就如此，現在所有考卷相同）；結束或公布後，沒有作答紀錄的學生也看不到題目。清單、首頁、考前確認頁與個人統計都不含題目文字。教職員收到的內容不變。App 的考卷頁本來就只從 REST 讀題目，開始、公布、修改與看成績都不需要即時資料帶題目。
- **未結束的離開**：收到 `away` 就存一列 `leave`（沒有 `returned_at`、`duration_ms`）；同一裝置、`left_at` 等於 `away.at` 的 `leave` 把該列補完，先後順序不拘，重送不會多記。補完不受 500 筆上限影響。同一裝置同一 `left_at` 的第二份 `leave`（兩個分頁補送同一次離開），不論事件 id、先後或是否同時送達，都是同一列，保留較長的長度。
  - 同一裝置之後再送 `open`（App 被關掉後重新開啟考卷），視為已回來，長度先用伺服器的兩次收到時間相減；原本的 `leave` 之後若送達，改用它的長度。
  - 該生的**另一台裝置**送來 `open` 或 `beat`，表示已換到那台繼續作答，離開也到此結束，長度算到那一刻（同樣是 5 秒規則），並推播已回來；是否同時用兩台由 `multi_device` 標示。例外：送 `beat` 的裝置自己也在離開中則不算（部分計時器在背景仍會執行）。原裝置之後回報的 `leave` 只能把長度改短，不能改長。已交卷或屬於先前時段（補考前）的離開不受影響。只有心跳的請求仍是一個敘述（CTE），真的結束了離開才多讀一次姓名並寫 DO。
  - 同一裝置之後又有另一次離開，表示中間已回來，但不知何時：列為一次離開、長度為空、不列可疑。
  - 其餘為「離開後未返回」（`no_return: true`）：交卷或該生的作答時間結束後，從伺服器收到 `away` 算到那一刻，超過 5 秒為可疑，計入離開次數、累計時間與匯出。還能作答時只顯示為「離開中」，不進動態流與統計。
  - 已交卷者的 `away` 不存。
- **監控資料是否完整**（`services/exams/monitorData.ts`、`exam_monitor_beats`）：任何一次收下的回報都算「還在」；兩次之間超過 3 分鐘（`EXAM_MONITOR_GAP_MS`）的部分記為缺漏，用伺服器時間。只算該生可作答的時間：班級時段加個人延長，以及自己的補考時段；第一次交卷後不再計算。讀取時加上「開始作答到第一次回報」與仍在進行的缺漏。
  - 每次回報是一個原子的 `INSERT … ON CONFLICT DO UPDATE`：兩台裝置同時回報，同一段缺漏只算一次。它也是每次回報的第一個寫入，該列的鎖讓同一學生的交易依序執行（取代 advisory lock）；`leave` 直接更新未結束的那一列（`ON CONFLICT DO UPDATE`），因此一次離開仍是 3 個敘述，心跳是 2 個（登入檢查與這一列）。未結束的離開在讀取時以視窗函式一次掃過該輪的離開：逐筆子查詢在 200 人、20,100 列、2,010 筆未結束且統計資料過時的情況下要 29 秒，改後約 0.08 秒。只有心跳的請求只寫這一列，不寫 DO、不佔 500 筆上限；每分鐘一次，在 60/min 的限流內。
  - `handed_in_at` 由交卷時的 Worker 寫入（只有開啟監控的考卷，多一個敘述；盡力而為；失敗時由 App 的下一次回報補上）。不能用 `submissions.submitted_at` 代替：修改答案會改寫它，由草稿結算的考卷則是最後一次儲存的時間。
  - `data`：`none`（開始作答超過 2 分鐘，沒有收到任何回報；`gap_ms` 為已開始的時間）、`gaps`（有缺漏）、`ok`（完整，或還沒開始）、`unknown`（不送心跳的舊版 App，或未開啟監控）。缺漏永遠不算可疑。
- **交卷後的紀錄**（`after_submit: true`，可帶在 `leave` 與訊號）：可修改答案的考卷交卷後仍記錄。伺服器只在該生確實已交卷時採用，採用後照常顯示並標明，不列可疑，也不計入其他統計；學生列與匯出另有 `after_submit: {leave_count, away_ms, signal_count, no_fullscreen_ms}`（一律回傳，沒有就是 0）。離開若在交卷前已收到 `away`，或往回推算早於第一次交卷，則不採用，照一般規則判斷。沒有長度的訊號（例如貼上）伺服器無從得知實際發生時間：改過的用戶端可以扣住交卷前的貼上，交卷後才以這個標記送出。
- **推播**（`CourseLive.monitorPush`，受眾 staff）：已結束的離開與多裝置事件送 `monitor.event`；`away` 與回來各送一則 `monitor.away {away}`，讓控制台顯示「離開中」，回來即消失（動態流保留時間紀錄）。DO 同時記下目前離開中的學生（`live_monitor_away`，22.30），之後才打開的監控頁也看得到；已交卷學生的 `away` 不推播、不記，交卷時清除並推播 `monitor.away {away: false}`。推播失敗不影響已存的紀錄。
- **匯出**：開啟監控的考卷，`exam_scores` 最後附十一欄：離開作答畫面次數、可疑離開次數（超過 5 秒；只算離開，不含多裝置）、累計離開秒數、作答裝置數（沒有開啟紀錄為空白）、裝置類型（22.30）、其他紀錄與監控資料（22.68），以及交卷後離開次數、交卷後離開秒數、交卷後其他紀錄數、交卷後不在全螢幕秒數。未開啟監控的考卷不附這些欄位。
- **學生端**（`app/lib/features/exam/exam_monitor.dart` 的 `ExamMonitorReporter`，接在 `exam_answer_view.dart`）：只在考卷開啟監控、學生已接受告知（22.30）、考卷開放且可作答（未交卷或修改中、未逾時）時啟動；已交卷但仍可修改時繼續，之後的紀錄帶 `after_submit`，收據寫明監控還在進行。交卷後不能再改、逾時、結束或離開頁面即停止；停止時仍在佇列中的事件（例如交卷前最後一次離開）再重試最多 3 次（`examMonitorRetriesAfterStop`），之後留在本機，下次開啟同一份考卷時補送。生命週期 `resumed` 以外（`inactive`＝視窗失焦或系統對話框、`hidden`＝分頁隱藏、`paused`＝背景）都算離開（22.32.5 修訂為 App 的 `inactive` 不算；22.68 再修訂為網頁失焦而頁面仍可見只記 `blur`）：離開時立即送一則 `away`，回來時把起訖時間排入佇列送出 `leave`。佇列與「離開起點」存在本機（`uc_exam_monitor_<aid>`，Web 為 `localStorage`），網路或 5xx／429 失敗時保留並依 2、5、15、30 秒退避重試，網路恢復立即補送；App 被關掉或分頁重新載入後再次開啟考卷時補完上次的離開。只有確定不會再收的回應才停止並清空：409 `exam.errNotExam`、`exam.errMonitorOff`、`exam.errMonitorClosed`、`exam.errMonitorSubmitted`、`exam.errStaleRun` 與 426；其他一律保留重試。每次回報的 body 帶 `run_no`。因 `errMonitorClosed` 停止後，作答時間或個別時段改變時立即重新啟動，考卷在這一端仍可作答時每分鐘再試一次。整批 400 時改為逐則送出，只丟掉不被接受的那一則。啟動時送 `open`（帶 `device_id` 與裝置類型），由伺服器判斷多裝置；同時送第一則 `beat`，之後每分鐘一則，沒有其他事件也送，不排入佇列（補送舊心跳沒有意義）。這一分鐘有改過答案、又沒有事件要回報時，心跳附在草稿上一起送（`offerBeat`、`takeBeat`），所以作答中每分鐘一個請求，不是兩個；伺服器沒收下就自己再送一次。離開、失焦與不在全螢幕的長度取裝置時鐘差與單調計時（`Stopwatch`）兩者較大者，往回調時鐘不會變短。視窗失焦後 3 秒內（`examMonitorBlurLeads`）隱藏才併為一次離開，否則先記失焦、離開從隱藏時起算。瀏覽器分頁回到前面但沒有焦點時，離開到此結束，改記失焦到取得焦點為止。同一瀏覽器的兩個分頁共用本機暫存：暫存記下分頁代號，以 Web Locks 判斷該分頁是否還開著，還開著就不接手也不覆寫；已關閉才補完，`left_at` 相同，伺服器只留一筆。登出或換帳號時立即停止所有回報器（`examMonitorsProvider`），不再送出；別的帳號留下的暫存直接丟棄。作答頁標題下方固定顯示告知文字：本考卷會記錄離開作答畫面的時間、多裝置開啟與裝置類型，供老師參考，不會自動交卷或扣分（個資透明告知）。
- **教師端**（`app/lib/features/exam/exam_monitor_page.dart`）：開啟監控的考卷，控制台的考卷列在作答中顯示「作答監控」摘要（離開中 N 人、可疑 N 次、最新一筆動態與「作答監控」按鈕）。`/courses/{cid}/activities/{aid}/monitor` 頁改為 22.30 的儀表板。`LiveState.monitor` 收到 `monitor.event` 或 `monitor.away` 時重新讀取紀錄。考卷結束後從測驗統計頁右上、題庫與結算後的教師按鈕列進入（都只在開啟監控時顯示）。全班列表多一欄「監控資料」：沒有資料、缺少多久、完整或無法判斷，附最後回報時間、失焦總時間、不在全螢幕總時間、選取視窗總時間、瀏覽器不支援全螢幕，以及交卷後仍可修改期間的合計（離開次數與時間、其他紀錄、不在全螢幕）；不認得的種類顯示為「其他紀錄」；一律中性呈現，不加入可疑、不上色，並說明缺資料不代表作弊。動態流的每個可疑標記下方有一行說明：代表什麼、可能的無害原因。伺服器沒有 `data` 欄位時（舊版）不顯示這一欄。
- **限制**：偵測完全在用戶端，學生可以用修改過的用戶端略過，也可以照送心跳但不報其他事件，或謊稱貼上的是本卷內容；這是 D-07「只記錄供參考」的前提。完全不送會顯示為「無監控資料」，只送開啟事件則顯示為 `unknown`。行動裝置下拉通知列、來電等系統畫面也會短暫算成離開（通常不到 5 秒，不會列為可疑）。
- **測試**：`api/test/routes/examMonitor.test.ts`（可疑門檻、去重、多裝置、推播、只在開放時收、長度上限、角色、結束後可讀、匯出欄位）、`examIntegrity.test.ts`（心跳與缺漏、未結束的離開、換裝置與兩個分頁、沒有作答紀錄與輪次不符、訊號長度、交卷後的紀錄、匯出、舊版 App）、`examBeforeStart.test.ts`（開始作答前沒有題目）、`test/perf/live.test.ts`（每種回報的敘述數），授權矩陣兩列；App `test/features/exam/exam_monitor_test.dart`（回報器：離開與回來、弱網暫存與補送、被關掉後補完、409 停止；`LiveState` 監控事件；學生告知與 `open`；教師頁動態、排序、即時離開與結束後查看）、`exam_monitor_reporter_test.dart`（心跳、哪些回應才停止、失焦與不在全螢幕的長度、本卷內貼上、交卷後）、`exam_monitor_page_test.dart`（新舊伺服器的監控資料、各事件的說明）、`exam_integrity_view_test.dart`（遮住題目、時間到自動交卷、各種例外、交卷後繼續、不能選取）。

### 22.29 上課前提醒、行事曆訂閱與推播整備（C-FBK-02、C-FBK-03、C-FBK-01）

缺口檢視 2026-12 P2：「課表匯出到行事曆（ICS 訂閱）」與「上課前推播提醒」。上課提醒不經伺服器推播，改由 App 在裝置上排程本地通知；行事曆訂閱由 API 產生 iCalendar。推播（C-FBK-01）的程式已完成，本節補上整條路徑的檢查與修正，實機驗證步驟見 `docs/runbook-push.md`。

**上課前提醒（C-FBK-02）**

- **設定**：帳號 › 通知（`/me/notifications`）的「上課前提醒」：開關與提前 5／10／15／30 分鐘。**預設關閉；開啟時預設 10 分鐘。** 設定存在裝置上、**依帳號分開**（`shared_preferences` `uc_class_reminders:<user_id>`，`{enabled, lead}`），不寫入伺服器，換裝置要重新開；共用裝置上 B 登入不會沿用 A 的設定，登出也不清除任何帳號的設定（只取消裝置上的排程）。舊版的裝置層級設定（`uc_class_reminders`）在升級後由升級時登入的帳號接手，之後刪除；升級時若沒有人登入（App 啟動確認為未登入），直接刪除，不交給下一個登入的人（2026-12-09 使用者決定）。學生與教師都可用。開啟時先向系統要通知權限，被拒絕則維持關閉並提示到系統設定允許。
- **系統設定關閉通知**：使用者在系統設定撤銷 UniCou 的通知權限後，若上課提醒仍開著（或推播可用且帳號仍開著任一推播偏好），通知設定頁顯示「通知已在系統設定關閉：開關雖然開著，但收不到通知」與「前往系統設定」按鈕（`openAppNotificationSettings`，iOS／Android）。進入頁面時與 App 回到前景時重新檢查（iOS `checkPermissions().isEnabled`、Android `areNotificationsEnabled`）；開關本身不自動改變。Web 不適用。
- **排程**（`app/lib/features/timetable/class_reminders.dart`）：來源與週課表相同——`GET /courses` 的 meetings（各課程自己的節次表推算的時間）與 `GET /me/timetable` 自行新增的課（讀取失敗不影響課程的提醒）。每堂課一則**每週重複**的本地通知（`flutter_local_notifications` 的 `zonedSchedule` + `DateTimeComponents.dayOfWeekAndTime`，時區是課程地區的時區，自行新增的課用裝置的時間，見 §22.103），App 不開也會每週響；提前時間跨過午夜時移到前一天。沒有開始時間的課略過；同一門課同一天同一時間只排一則。iOS 每個 App 最多 64 則待送本地通知，因此最多 60 則（`reminderMax`），id 固定在 7100～7159，重排時只取消這個範圍，不動推播或其他通知。
- **Android 通知類別**：App 啟動時（與切換語言時）建立兩個通知類別，名稱依 App 語言：`course_updates`「課程通知」（伺服器推播；`AndroidManifest.xml` 的 `com.google.firebase.messaging.default_notification_channel_id`，後端每則推播也帶 `android.notification.channel_id: course_updates`）與 `class_reminders`「上課提醒」（本地排程）。使用者可在系統設定分別關閉或調整。id 定義於 `app/lib/core/notifications/android_channels.dart` 與 `api/src/services/notify/fcm.ts` 的 `ANDROID_CHANNEL_ID`，兩邊須一致。
- **Android 通知小圖示**：Android 只取小圖示的透明度畫成白色剪影，所以不能用 App 圖示（不透明方塊會變成白色方塊）。改用 `res/drawable/ic_stat_notification.xml`：UniCouMark 的 U 字形，白色、透明底的向量圖；`AndroidManifest.xml` 以 `com.google.firebase.messaging.default_notification_icon` 指定給背景推播，`default_notification_color` 用品牌藍 `#264A7A`；上課提醒（`plugin_local_notifier.dart`）用同一個圖示與顏色。名稱定義於 `android_channels.dart` 的 `androidNotificationIcon`，`test/core/notifications/android_notification_icon_test.dart` 檢查三處一致。後端推播不另帶 `icon`，舊版 App 照舊顯示 App 圖示。
- **重排時機**：`classReminderPlanProvider` 依「登入的使用者、該使用者的提醒設定、語言、課程列表、自行新增的課」重算；結果不同才先取消舊的再全部重排。登出時清空（計畫為空）；換帳號時依新帳號的課表重排（`coursesProvider` 依登入的使用者重新讀取，不沿用前一個帳號的課程列表）。課表讀取失敗或載入中保留上一次的排程；**冷啟動時 session 尚在還原、或裝置設定尚未讀入前，計畫維持載入中，不會先清空再重排**（否則離線冷啟動會把提醒全部取消且無法補回）。點通知開啟該課程（`/courses/{cid}`），自行新增的課開啟 `/timetable`；只接受這兩種路由。由通知冷啟動 App 時，先記下路由，等 session 還原為已登入後再開啟（與推播相同）；未登入則忽略。每則是每週重複的觸發，不會被「用掉」，因此 60 則上限限制的是一週內不同的上課時段數，不是涵蓋週數，不需要定期補排；超過 60 個時段時依星期與時間排序，週末最後的時段會被略過。
- **平台**：iOS／Android（`PluginLocalNotifier`）。Android 使用不精確鬧鐘（`inexactAllowWhileIdle`，不需要 `SCHEDULE_EXACT_ALARM`），省電模式下可能晚幾分鐘；`RECEIVE_BOOT_COMPLETED` 與套件的 receiver 讓重開機後仍會響；需要 core library desugaring 與 compileSdk 37（套件要求）。iOS 在 `AppDelegate` 設定 `UNUserNotificationCenter` delegate，App 在前景時也顯示。**Web 不支援**：設定頁改顯示說明（請在 iOS／Android App 開啟）。
- **限制**：不知道學期起訖、停課與假日，假日也會提醒（使用者可暫時關閉）；課表在其他裝置被修改、或被退選／課程封存時，要等這台 App 重新讀取課程列表（重新啟動、進入課表或課程列表下拉重整）才會重排；App 只從背景回到前景不會重新讀取。在系統設定撤銷通知權限後，開關仍顯示開啟，但設定頁會提示並提供前往系統設定（見上）；只關閉 Android 的單一通知類別不在偵測範圍。

**行事曆訂閱 ICS（C-FBK-03）**

- **資料**：`calendar_feeds`（migration 0006，見 8.3）。token 為 32 bytes 隨機值（base64url 43 字），網址中只有 token，不含使用者 id、email 或其他個資。資料庫只保存 token 的 SHA-256（migration 0008），網址只在開啟或重設當下回傳一次；外流時重設即可。
- **API**（端點見 9.2 帳號）：`GET /me/calendar-feed`；`POST` 開啟或重設（產生新 token，舊網址立即 404，`last_fetched_at` 歸零；`include_assignments` 未給時沿用原值、預設 false）；`PATCH {include_assignments}`；`DELETE` 停用（刪列）。網址為 `{API 所在 origin}/api/v1/calendar/{token}.ics`（Worker 同時服務 App 與 API，origin 取自請求）。
- **訂閱內容**（`GET /calendar/{token}.ics`，`services/calendar/feed.ts`、`ics.ts`）：
  - 課程：與週課表相同的課程集合（`listMyCourses`：有效成員、未刪除、未封存，學生只看得到對學生顯示的課程），每個 meeting 一個 `VEVENT`：`DTSTART;TZID=Asia/Taipei`（學期開始後第一個該星期幾）、`DTEND`、`RRULE:FREQ=WEEKLY;UNTIL=<學期結束前一秒 UTC>`、`SUMMARY` 課名、`LOCATION` 教室、`DESCRIPTION` 節次與授課教師；自行新增的課相同（`DESCRIPTION` 為節次與填寫的教師）。UID 為 `meeting-<id>-t<學期序號>@unicou`／`personal-<id>-t<學期序號>@unicou`，換學期時視為新活動。
  - 學期：沒有學校行事曆資料，採台灣學期慣例（與統計的學期相同，`statsTime.termIndex`）：第一學期 8/1～隔年 2/1，第二學期 2/1～8/1，Asia/Taipei 午夜。
  - 作業截止日（`include_assignments`）：上述課程中非草稿、未刪除、有截止時間且截止於本學期開始後一年內的作業，最多 500 筆；`SUMMARY` 為「作業截止：<標題>」（依帳號語言）、`DTSTART` 為截止時間（UTC）、不佔用時間（`TRANSP:TRANSPARENT`）的零長度事件，`DESCRIPTION` 為課名。
  - 文件：`VERSION:2.0`、`METHOD:PUBLISH`、`X-WR-CALNAME`（「UniCou 課表」／“UniCou timetable”）、`X-WR-TIMEZONE:Asia/Taipei`、`REFRESH-INTERVAL`／`X-PUBLISHED-TTL` 6 小時、`VTIMEZONE Asia/Taipei`（+0800，無日光節約）；CRLF 換行、75 octets 折行（不切斷 UTF-8 字元）、TEXT 跳脫（RFC 5545）。`DTSTAMP` 取產生時的整點；`ETag` 以去掉 `DTSTAMP` 行後的內容計算，內容不變時跨小時也不變（`If-None-Match` 回 304）。
- **回應標頭**：`Content-Type: text/calendar; charset=utf-8`、`Content-Disposition: inline; filename="unicou.ics"`、`Cache-Control: private, max-age=900`、`ETag`（`If-None-Match` 相符回 304）、`X-Robots-Tag: noindex, nofollow`、`Referrer-Policy: no-referrer`。
- **限流**：行事曆服務（Google 等）從共用 IP 抓取，因此正常抓取只受每個 token 10/min 限制（金鑰為 token 的 SHA-256 前綴，不把 token 放進限流金鑰）；每 IP 只計**查不到**（404：格式不符、未知、已重設或停用的網址）的請求，`POLICY.CALENDAR_ICS_MISS_LIMIT` 120/分（Rate Limiting binding，只在查不到時記一次，不寫 DO），用完後該 IP **只有查不到的請求**回 429，有效網址照常 200——共用 IP 上的失效訂閱或猜測網址不會擠掉其他人的有效訂閱，有效抓取與查不到的請求都不碰 DO。代價：額度用完後格式正確但不存在的 token 仍會先做一次有索引的 D1 查詢才回 429（每 IP 另受全域 `apiThrottle` 限制）；全域 `apiThrottle` 照常。未知 token、格式不符、帳號被刪除、停用或封鎖一律 404 `calendar.errFeedNotFound`。
- **App**（帳號 › 上課 › 行事曆訂閱，`/me/calendar`，`app/lib/features/timetable/calendar_feed.dart`）：未開啟時說明與「產生訂閱網址」；剛開啟或重設時顯示網址（可選取）、複製、「加入行事曆」（以 `webcal://` 開啟系統行事曆，打不開時提示複製網址手動訂閱）、「包含作業截止日」開關、最近讀取時間、重設網址與停用（皆需確認）；並提醒拿到網址的人都看得到課表。Web 同樣可用。

**推播整備（C-FBK-01）**

從 token 註冊到送出逐段檢查（API：`routes/pushTokens.ts`、`services/notify/*`、`queues/push.ts`；App：`core/push/*`），伺服器端（儲存、扇出、FCM v1 送出、401 重新取 access token、429／5xx 重試、`UNREGISTERED`／`SENDER_ID_MISMATCH`／指向 token 的 `INVALID_ARGUMENT` 刪除 token、去重）未發現錯誤。修正的是 App 與原生設定，這些問題會讓實機完全收不到推播：

- Android 沒有套用 Google Services Gradle plugin，`Firebase.initializeApp()` 讀不到設定，推播一直是關閉狀態。改為 `settings.gradle.kts` 宣告 `com.google.gms.google-services`，`app/build.gradle.kts` 在 `android/app/google-services.json` 存在時才套用（沒有檔案照常建置、推播關閉）。
- iOS 沒有 `aps-environment` entitlement 與 `UIBackgroundModes remote-notification`，拿不到 APNs token，也就沒有 FCM token。已加入（App ID 需開 Push Notifications capability，否則簽章失敗）。`GoogleService-Info.plist` 不進版控，新增建置步驟「Copy Firebase Config」在檔案存在時複製進 App bundle。
- iOS 在 APNs token 到達前呼叫 `getToken()` 會失敗，而失敗後不會重試，第一次安裝的使用者可能永遠沒有註冊。改為先等 APNs token（最多 5 秒），且 App 回到前景時若尚未註冊（或之前註冊失敗、離線）會再試一次；同時發生的註冊請求依序執行，不會重複送出。
- 設定檔（`google-services.json`、`GoogleService-Info.plist`、`lib/firebase_options.dart`）加入 `.gitignore`。
- 未經「登出」而變成未登入（refresh 失敗、session 在 App 關閉期間過期）時，後端的 token 列仍屬於舊帳號，鎖定畫面會繼續收到舊帳號的通知。改為在這種情況下於裝置上 `deleteToken()`（沒有 session 可呼叫 API），FCM 之後回報 `UNREGISTERED`，後端即刪除該列；下次登入註冊新 token。明確登出（`unregister`）已刪除過，不重複。

- Android 推播原本未指定通知類別，背景推播落在 FCM 預設的「其他」類別。改為 App 建立「課程通知」（`course_updates`）並設為 FCM 預設類別，後端 payload 帶 `android.notification.channel_id`；上課提醒使用自己的「上課提醒」類別（見上）。

伺服器需要的 secret 為 `FCM_SERVICE_ACCOUNT`（服務帳戶 JSON），`FCM_PROJECT_ID` 可留空（取服務帳戶的 `project_id`）。**實機驗證尚未執行**：需要 Firebase 專案、APNs 金鑰與實機，步驟與勾選清單見 `docs/runbook-push.md`。

**測試**：`api/test/routes/calendarFeed.test.ts`（開啟、重設後舊網址 404、停用、內容與 RRULE／時區、快取標頭與 304、作業截止日只含非草稿、帳號封鎖後 404、401、正常抓取不計入 IP、查不到才計入、用完後該 IP 只有查不到的回 429 而有效網址與其他 IP 照常）、`api/test/queues/push.test.ts`（payload 帶 `channel_id`）、`api/test/services/calendarIcs.test.ts`（跳脫、折行、學期邊界、第一個上課日、整份文件）、授權矩陣 5 列；App `test/features/timetable/class_reminders_test.dart`（排程計畫、跨午夜、上限、預設值、`nextWeekly`、開啟後排程與改提前時間重排、登出清空、不動其他通知、離線冷啟動保留既有提醒、未登入冷啟動清除、通知冷啟動開頁、換帳號依新帳號重排、設定依帳號分開與舊設定遷移、登出保留各帳號設定、Android 通知類別與名稱、點通知開頁、權限被拒、系統設定關閉通知時的提示與回到前景重新檢查、Web 說明、`SharedPrefsClassReminderStore` 遷移）、`test/features/timetable/calendar_feed_test.dart`（開啟、複製、webcal、作業開關、重設、停用、開不了行事曆的提示、帳號選單）、`test/core/push/push_service_test.dart`（還沒有 token 時回到前景再註冊、只問一次權限、session 結束未登出時刪除裝置 token）；API 另測跨小時 `ETag` 不變仍回 304。

### 22.30 防作弊設定與作答監控儀表板（T-EXAM-11、T-EXAM-12；修訂 22.28）

參考 Zuvio「作答監控」：作答監控改為每份考卷的開關（預設關閉），教師監控頁改為全班狀態儀表板，並審查 22.28 的設計與實作（修正見文末）。

**設定（T-EXAM-11）**

- **儲存**：`activities.settings_json.monitor`（boolean），與 `shuffle_items`、`shuffle_options`、`multi_scoring` 同在考卷設定（`exam`）。API：`POST /courses/{cid}/activities` 與 `PUT /activities/{aid}` 的 `exam.monitor`（預設 false；`exam` 整個物件取代，App 一律送完整物件）；`toActivityJson`（教職員與學生）與教職員的題庫列表回傳 `exam`。驗證錯誤 `exam.validation.monitor`。
- **鎖定**：考卷設定只在 `draft`／`ready` 可改；其他狀態（`scheduled`、`open`、結算中、`closed`）送 `exam` 一律 409 `live.errNotEditable`（開或關都一樣）。重設（`POST /activities/{aid}/reset`）把考卷改回 `ready`、`run_no + 1`，因此新一輪前可改。App 編輯頁在不可編輯時停用開關，副標題說明「考卷已開放…重設為新一輪後可修改」。
- **只有考卷**：`exam` 只對 `kind = exam` 有效（題組、單題忽略）；複製題目（`duplicate`）以 `examSettingsOf` 帶入、複製到其他課程原樣複製 `settings_json`，兩者都沿用設定；匯入題目只建立單題，不涉及。
- **關閉時**：學生端不顯示告知、不啟動回報器；`POST /activities/{aid}/monitor-events` 409 `exam.errMonitorOff`（先於狀態檢查；舊版 App 收到 409 即清空暫存停止）；教師端不顯示控制台摘要、題庫／結算按鈕列／測驗統計頁的「作答監控」入口；直接開啟監控頁顯示「這份考卷沒有開啟作答監控」（`GET /monitor` 回 `enabled: false`，不報錯）；`exam_scores` 匯出不附監控欄位。
- **既有資料**：migration 0001_init.sql 把已有 `exam_monitor_events` 的考卷設為開啟（它們是在舊的「一律監控」規則下記錄的），紀錄入口不會消失。

**學生告知**

（22.92 起告知內容併入考前確認頁，按一次開始即接受；下述告知卡只在已開始的學生換到新裝置時出現。）開啟監控的考卷，在可作答時先顯示告知卡（`exam-monitor-gate`）取代題目：會記錄離開作答畫面的時間與次數、是否在多台裝置開啟、裝置類型（只記平台與瀏覽器種類，不記型號或完整瀏覽器資訊）；只供老師參考，不自動交卷或扣分。按「我已了解，開始作答」後才顯示題目並啟動回報器（送 `open`）。接受紀錄存在本機（`uc_exam_monitor_ack_<aid>` ＝ `<user>:<run_no>`），重新整理不再詢問；換裝置或新一輪會再問一次。作答頁標題下方的告知文字同步加上裝置類型。

**裝置類型**

- App 在裝置上判斷，只送列舉：`client`（`web`／`ios`／`android`／`other`）、`os`（`windows`／`macos`／`linux`／`chromeos`／`ios`／`android`／`other`）、`browser`（`chrome`／`edge`／`firefox`／`safari`／`opera`／`samsung`／`other`；App 不送）。Web 由 `navigator.userAgent` 判斷（`monitor_device_web.dart`，條件匯入），順序 Edge → Opera → Samsung → Firefox → Chrome → Safari（後者的字串包含在前者中）；iPadOS 13 以後自稱 Macintosh，以 `maxTouchPoints > 1` 判為 iOS。**User-Agent 字串不離開裝置，伺服器也不讀 User-Agent 標頭。**
- 存在 `device` 列的 `os`／`browser`（0007）；顯示為「Web · Windows · Chrome」「iOS App」「Android App」（產品名稱，不翻譯）。同一學生多台裝置依開啟順序列出不重複的類型，以「、」分隔；匯出欄位相同。

**儀表板（T-EXAM-12）**

- **「已進入／已檢視」的訊號**：採考卷的作答紀錄（submission），不採監控的 `open` 事件。學生開啟考卷頁（`GET /activities/{aid}`）時伺服器即建立 `in_progress` 作答紀錄並記 `started_at`（伺服器時間，S-EXAM-01 既有行為），不依賴回報器在弱網下是否送達，也與監控開關無關。狀態分割：`not_entered`（沒有作答紀錄）、`in_progress`（有紀錄未交卷）、`submitted`（`submitted`／`graded`）。開放中從 DO 讀（新的 RPC `CourseLive.examMonitorState`：`live_submissions` 與 `live_monitor_away`），DO 已無此單位（結算後）改讀 D1 `submissions`；`draft`／`ready`／`scheduled` 視為全員未進入。注意：停在考前確認頁（22.92）的學生沒有作答紀錄，算「未進入」；已開始、換裝置後看到告知卡的學生已有作答紀錄，計入「已檢視題目」。
- **統計**（`summary`）：`roster` 應考人數（課程有效學生）、`not_entered` 未進入試題（有效學生中沒有作答紀錄者）、`entered` 已檢視題目（有作答紀錄，含已交卷）、`submitted` 已送出、`suspicious` 可疑動態數（列出的學生的 `suspicious_count` 加總）、`away_now`。四個作答狀態的計數只算課程有效學生（應考＝未進入＋已檢視），已不在課程中的學生仍列在下方但不計入；可疑與離開中計入所有列出的學生。只在監控開啟時於 App 顯示。
- **學生列**（`students`）：課程有效學生全部列出，再加上本輪有作答紀錄或監控事件但已不在課程中的人（`removed: true`）。每列：`user_id`、姓名、座號、學號、`state`、`started_at`、`submitted_at`、`away_since`（目前離開中起點，伺服器時間；只在 `open` 且未交卷時）、`devices [{client, os, browser}]`、`leave_count`、`suspicious_count`（超過 5 秒的離開＋多裝置事件）、`away_ms`、`device_count`、`last_event_at`、`signal_count`、`data`、`gap_ms`、`last_seen_at`、`blur_ms`、`no_fullscreen_ms`、`fullscreen_unsupported`、`picker_ms`、`after_submit`（22.28、22.68）。每則事件另帶 `no_return`、`after_submit`、`internal`，訊號也帶 `duration_ms`。
- **目前離開中**：DO 的 `live_monitor_away`；`away` 寫入、`leave`（回到作答畫面）或交卷刪除，單位清除與重設時一併刪除。寫入 DO 的推播失敗時（Worker 只記 log），讀取時若該生有比離開起點更晚存下的 `leave`，視為已回來。監控頁開啟後才離開的學生由 `monitor.away` 推播即時加上，回來由 `monitor.event`（存下的 `leave`）或 `monitor.away {away: false}` 移除；兩種推播都會讓頁面重新讀取。
- **App**（`exam_monitor_page.dart`）：規則說明、五格統計、離開中學生；「全班學生狀態／即時警示動態」切換。全班：寬螢幕為表格（座號、學生、狀態〔下方紅字「離開作答畫面」，切回即消失；已不在課程中另註〕、裝置類型、離開次數、可疑次數、累計離開），各欄可點標題排序，預設可疑次數多者在前；手機（`WindowSize.compact`）為每生一張卡片，排序改用下拉選單；「只看可疑」篩選有可疑事件、多裝置或目前離開中的學生。警示動態沿用 22.28 的動態流（時間、明細、可疑標記），結束後仍可查看。
- **匯出**：見 22.28（加「裝置類型」欄）。

**審查 22.28（已修正）**

1. **多裝置同時開啟漏記**：原本先讀已知裝置、再另一個 batch 寫入，兩台裝置同時開啟時兩邊都看到 0 台，只存兩筆 `device`、不記 `multi_device`（統計顯示 2 台但警示動態沒有）。改為同一個 D1 batch 內條件寫入（見 22.28 去重段）；重送舊裝置的 `open` 不會多記。
2. **多裝置事件的「可疑」不一致**：App 把多裝置標為「可疑」，但資料列 `suspicious = 0`，可疑次數與總計都沒算進去。改為寫入 `suspicious = 1`（0007 一併更新舊資料）；匯出的「可疑離開次數（超過 5 秒）」欄只算離開，維持欄名語意。
3. **「離開中」只存在教師端記憶體**：監控頁在學生離開之後才打開就看不到；學生離開中直接交卷，教師端「離開中」不會消失。改由 DO 保存目前離開中的學生（見上），交卷清除並推播，已交卷學生的 `away` 不再顯示。
4. **交卷前最後一次離開可能遺失**：回報器 `stop()` 只送一次，失敗不重試，`dispose()` 又取消計時器；弱網下交卷時剛結束的離開會留在本機直到下次開啟同一份考卷（通常不會再開）。改為停止後仍重試最多 3 次（2、5、15 秒），之後才留在本機。
5. **一律啟動、無告知前置**：改為設定，並在作答前告知（見上）。
6. **題庫列表沒有考卷設定**：結算後教師按鈕列無從判斷是否開啟監控；教職員的列表改回傳 `exam`。

**審查 22.28（需要產品決策，未實作）**

- **行動裝置 `inactive`**：下拉通知列、控制中心、來電都會算一次離開（通常不到 5 秒，不列可疑，但計入離開次數與累計時間）。建議：iOS／Android 只把 `hidden`／`paused` 算離開，Web 維持視窗失焦算離開。
- **限流與事件數**：每次離開要兩個請求（`away` 與 `leave`），平台限流每人 30/min，每分鐘切換超過約 15 次就會 429：`leave` 會重試補送，`away` 會遺失（只影響即時的「離開中」）。建議放寬到 60/min，或 `away` 與上一筆 `leave` 合併送出。每人每輪 500 筆上限，超過的不存且不告知教師；建議在學生列標示「紀錄已達上限」。
- **交卷後的事件**：伺服器只檢查考卷 `open`，已交卷學生（例如允許修改時）送來的 `leave` 仍會存。App 交卷即停止回報，影響小；若要嚴格，可在 DO 確認作答紀錄仍為 `in_progress` 或修改中才收。
- **「已檢視題目」與告知卡**：目前開啟考卷頁即建立作答紀錄，看到告知卡但未接受者也算已檢視。若要只算接受告知後，需讓學生的 `GET` 在監控開啟時不建立作答紀錄、改由接受時另一個請求建立（會改變 S-EXAM-01 的開始時間語意）。
- **`scheduled` 期間不能改設定**：與其他考卷設定一致（排程即鎖定）；若希望排程後仍可改監控開關，需另外放寬。
- **時鐘與竄改**：離開長度取學生裝置起訖時間相減（抵消時鐘偏差），上限為已開放時間；修改過的用戶端仍可少報或不報（22.28 限制，D-07「只記錄供參考」的前提）。
- **Web 的多螢幕／分割視窗**：點到另一個視窗即算離開（失焦）；若常見於電腦教室，可考慮 Web 只在分頁隱藏時算離開，失焦另列為「失焦」不計可疑。

**測試**：API `api/test/routes/examMonitor.test.ts`（預設關閉 409 `exam.errMonitorOff`、`enabled: false`、匯出不附欄位；開放後鎖定、重設後可改、複製與跨課程複製沿用、題組不帶；儀表板的應考／未進入／已檢視／已送出、目前離開中在之後讀取仍可見、回來與交卷清除、交卷後的 `away` 不顯示、結束後由 D1 讀狀態；兩台裝置同時開啟只記一筆多裝置；匯出的可疑離開與裝置類型；未知裝置種類 400），`api/test/routes/exam.test.ts`、`api/test/services/grading.test.ts` 預設值。App `test/features/exam/exam_monitor_test.dart`（User-Agent 種類判斷與標籤；回報器帶裝置類型、交卷後有限次重試、`errMonitorOff` 停止；告知卡先於題目、接受後才回報並記住；關閉時不告知不回報；儀表板統計、狀態、裝置類型、紅字離開中與即時更新、排序、只看可疑、警示動態；手機卡片；未開啟的提示；測驗統計頁的入口只在開啟時出現），`test/features/exam/exam_builder_test.dart`（開關預設關閉、送出完整設定、開放後停用並說明）。

### 22.31 問答題正解自動批改與跨課程挑題組卷（T-EXAM-07、T-EXAM-08）

**T-EXAM-07 問答題設定正解**

- **範圍**：只有計分考卷（`kind = exam`）的文字問答題（`type = text` 且不要求圖片）可設正解；單選／多選、圖片作答題回 `exam.validation.keyTextOnly`，題組、單題、快問快答回 `exam.validation.keyExamOnly`。題組（不計分）不開放：既有答對率規則是「沒有正解的題目不計入答對率分母」，題組的問答題維持沒有正解、不進分母；要做填空練習請用考卷。考卷的有正解問答題會寫 `responses.is_correct`，因此依同一規則計入課程答對率（`grades`、`stats`、`me/stats` 都以 `is_correct IS NOT NULL` 為分母）。
- **儲存**：沿用 0001 的 `activity_items.correct_text`（不需 migration）。一行一個可接受答案；每行去除前後空白、刪除空行後以 `\n` 串接存入，全部空白視為沒有正解（NULL）。上限：`POLICY.TEXT_KEY_ANSWERS_MAX` 20 個答案（`exam.validation.keyTooManyAnswers`）、整段 `TEXT_KEY_MAX_CHARS` 2000 字（`exam.validation.keyTooLong`）。教職員一律看得到 `items[].correct_text`；學生只在與選擇題正解相同的條件下（公布且考卷已不在作答中）看到，之前回 `null`。DO 推給學生的題目（`publicItems`）不含正解。
- **比對規則**（功能清單 §10「字元精準比對、不分大小寫、多空格算零分」）：作答與每個可接受答案都去除前後空白、Unicode NFC 正規化後轉小寫，完全相同即對。**內部空白必須完全一樣**（`a  b` ≠ `a b`、`ab` ≠ `a b`），不做全形／半形轉換、不忽略標點。不做「不 trim」的理由：學生的文字作答在收件時（SDD §10.4）就已去除前後空白，資料庫裡沒有前後空白可比；「多空格」解讀為作答內部多打的空白。NFC 是為了不同輸入法組字（如 é 的組合字元）不被判錯，不算放寬比對。
- **計分**：DO 在交卷時與選擇題一樣當場計分：對＝該題配分、錯＝0，`is_correct` 1／0（`scoreAnswerJson`、`acceptAnswer`），流入 `responses.score`，`graded_at` 為 NULL 表示「自動」。沒有正解的問答題照舊人工批改。
- **成績組成**（`examScores`）：`auto_score`＝`graded_at IS NULL` 的分數總和（選擇題＋有正解問答題的自動分）；`manual_score`＝`graded_at IS NOT NULL`（人工給分）總和；`status`：還有問答／圖片題的作答沒有分數（`score IS NULL`）才是 `submitted`，否則 `graded`。所以全部是選擇題與有正解問答題的考卷，結算即為 `graded`。
- **人工覆寫**：有正解的問答題仍可在批改頁人工給分（`PATCH /responses/{rid}/grade`、`grades:bulk`），寫入 `graded_by`／`graded_at`，`is_correct` 改為「是否給滿分」；人工分數優先於自動分。清除人工分數（`score: null`）會還原為依正解的自動分與對錯，不會變成未批改。
- **作答後修改正解**：`PUT /activities/{aid}/items/{iid}/correct-text`（body `{correct_text, rev}`，`rev` 為考卷的 `activities.rev`）。
  - 可在 `draft`／`ready`／`scheduled`／`closed` 修改（這些狀態 DO 不持有考卷；每次開放／重新開放都由 D1 重建題目設定）。`open` 回 409 `exam.errKeyWhileOpen`（作答中的正解在 DO 裡，避免兩邊不一致），結算中回 409 `live.errSettling`。未開放前也可直接在編輯頁改（`items[].correct_text`）。
  - `closed` 時同一個 D1 batch：以 `rev` 守門更新 `rev`、題目的 `correct_text`，重算**本輪**該題所有 `graded_at IS NULL` 的作答（`score`、`is_correct`，`grade_rev + 1` 讓開著的批改頁偵測衝突），重算受影響作答紀錄的總分與狀態，`stats_rev + 1`（上鎖順序見 §22.58.2）；稽核 `exam.key_update`（舊／新正解、重算筆數）。人工給過分的作答分數一律不動（條件寫在 UPDATE 裡，讀取與寫入之間有人批改也安全），但 `grade_rev` 也 + 1：清除人工分數會還原成依正解的自動分，同時送出的清除讀到的可能是舊正解，所以回 `common.errConflict`，重讀後再清除（成績更正保留的人工分數也一樣）。回傳 `{activity, regraded, kept_manual}`。
  - 移除正解（`null`）：自動分清為 NULL，這些作答回到待批改，作答紀錄回到 `submitted`。
  - 只重算目前這一輪：重設前的舊輪已凍結（批改舊輪回 `exam.errStaleRun`），不受影響。重設後（`ready`、新一輪）可改正解，新一輪交卷即用新正解。
  - **重新開放同一輪**：DO 由 D1 重建題目（含新正解）並載回已存的作答；沒改的作答 flush 為 no-op，保留 D1 中重算過的分數；改過的作答由 DO 以新正解計分並清除人工分數（既有規則）。
  - 封存課程與批改一樣可改（修正既有成績）。
- **一致性**：批改頁（自動 vs 人工以 `graded_at` 區分）、測驗統計（題目多 `keyed`、`manual_count`；有正解問答題有答對數／答對率，`graded_count` 含自動分）、`exam_scores` 匯出（各題分數直接取 `responses.score`，沒有分數為空白）、學生的作答結果（`my-response` 的 `is_correct`、`score`）都讀同一組欄位。檢討頁（T-LIVE-11）與 DO 統計的答對數也把有正解的問答題算進去。
- **App**：考卷編輯的問答題（未要求圖片）多「正解（選填）」多行欄位與規則說明；批改頁每筆有分數的問答作答標「自動」或「人工」，自動分不算未儲存；依題批改時顯示正解與「設定正解」，對話框說明會重算自動分、保留人工分，完成後顯示「已重算 N 筆，保留 M 筆人工分數」；開放中顯示 `exam.errKeyWhileOpen` 的訊息。測驗統計的有正解問答題另顯示答對數。學生在公布後看到「正解：…」與自己的得分。

**測試（T-EXAM-07）**：API `api/test/routes/examTextKey.test.ts`（比對規則；只限考卷文字題、正規化、學生在公布前看不到、複製沿用；交卷自動計分、結算 `graded`、統計與批改清單與學生結果一致；人工覆寫、清除還原自動分；結束後改正解只重算自動分、`stats_rev`、`grade_rev`、樂觀鎖、開放中 409；移除正解回到待批改；重新開放同一輪；重設後可改且不動舊輪）、`api/test/authz/matrix.test.ts`。App `test/features/grading/grading_key_test.dart`（自動／人工標示、自動分不算未儲存、改正解與重算提示、開放中錯誤訊息、編輯頁送出正解、圖片作答題沒有正解欄）。

**T-EXAM-08 從其他課程挑題組卷**

- **來源課程**：`GET /courses/{cid}/question-sources`（目標課程的教職員）列出使用者以教師或助教（`course_members` 有效）身分所在、未刪除、與目標同一學校的其他課程，封存課程也列（排在最後，`archived: true`）。學校＝`COALESCE(courses.school_id, 擁有者 users.school_id)`；兩邊都沒有學校視為相同，一邊有一邊沒有視為不同。
- **挑題**：編輯頁「從其他課程加入題目」→ 選課程 → 依章節（`GET /courses/{src}/folders`、`GET /courses/{src}/activities?folder=`）或關鍵字篩選 → 展開題目（`GET /activities/{aid}`）預覽各小題（題型、配分、選項與正解、問答正解、是否含圖）→ 勾選 → 加入。一次最多 `POLICY.QUESTION_PICK_MAX` 100 題，且不超過考卷剩餘題數；互評不列。
- **`POST /courses/{cid}/question-picks`** `{source_course_id, item_ids}`：教職員、`requireActiveCourse`（目標封存回 409 `courses.errArchived`）、10/min。來源與目標相同回 400 `courses.validation.pickSameCourse`；不是來源課程的教職員回 404（不透露存在）；不同學校回 403 `courses.errCrossSchool`；有任何一題不存在或所屬活動已刪除回 400 `courses.validation.pickItemNotFound`。回傳 `{items, files_copied}`，依 `item_ids` 順序，每題為編輯器輸入格式（題型、題目、字數、要求圖片、開放其他、選項與正解、附圖、詳解檔、問答正解；配分只在來源為考卷時帶入，其他來源為 null 由教師填）並附 `source {course_id, activity_id, activity_title, item_id}`。稽核 `exam.questions_pick`。
- **快照**：伺服器不改任何考卷；編輯器把題目加到考卷（若只有一題空白題則取代它），配分可逐題調整，儲存時沿用一般建立／更新（新 id）。之後來源題目被修改或刪除不影響考卷。
- **檔案**（`services/courses/mediaCopy.ts`，`copy-activities` 共用）：題目附圖、選項附圖、詳解檔只取來源課程中 `committed` 的檔案，複製為目標課程的新 `files` 列（`course_id` 為目標、`owner_id` 為操作者、R2 key `c/<cid>/<purpose>/<id>`），先寫 `pending`、逐一複製 R2 物件，最後與稽核同一個 batch 改為 `committed`。上限每次 `COPY_MEDIA_FILES_MAX` 100 個（`courses.validation.copyTooManyFiles`）、合計 `COPY_MEDIA_BYTES_MAX` 200 MB（`copyFilesTooLarge`）。學生只能下載目標課程的副本，不能下載來源原檔。來源 R2 物件不存在時該檔不複製、題目欄位為 null，殘留的 `pending` 列由既有清理排程刪除。挑題後未儲存考卷時，副本成為沒有被引用的 `committed` 檔（與上傳後放棄編輯相同）。
- **`copy-activities` 一併修正**：上限 50 → 100 題；改為複製附圖與詳解檔（同上）；限同一學校（`courses.errCrossSchool`）；標籤、單選「其他」、考卷設定（含作答監控、正解）照舊帶過去。

**測試（T-EXAM-08）**：API `api/test/routes/questionPicks.test.ts`（來源清單：同學校、教職員、含封存；快照順序、附圖與詳解檔複製為目標課程檔、存成考卷、刪除來源後不受影響、學生只能下載副本、已刪除題目；權限：只在目標當助教 404、兩邊助教可、學生 403、同課程、跨校（含 copy-activities）、封存來源可、封存目標 409；copy-activities 複製附圖並帶標籤、監控、正解）、`api/test/authz/matrix.test.ts`。App `test/features/exam/question_picker_test.dart`（選課程含封存標示、章節篩選、預覽正解、勾選計數、送出內容、取代空白題、配分可改並隨考卷送出；沒有可用課程的提示）、`test/features/courses/course_settings_v11_test.dart`（複製題目改用 question-sources、上限 100、封存標示）。


### 22.32 每人抽題與個別延時／補考（T-EXAM-13、T-EXAM-14；migration 0001_init.sql）

> **狀態：已實作（後端 2026-12-08，App 2026-12-09）。** 功能 ID 為 T-EXAM-13（每人抽題）、T-EXAM-14（個別延長時間與補考時段）；migration 為 `0001_init.sql`（22.31 沒有用到新的 migration，所以本節改用 0009）。22.32.0～22.32.10 是設計；22.32.11 的開放問題已決定；**實際實作、API 契約與和設計不同之處見 22.32.12**，兩者不一致時以 22.32.12 為準。8.3、9.2、9.4、01-feature-list 的對應條目已補上。

**目標**

- **A. 每人抽題**：考卷可定義「抽題組」，每位學生從一組題目中抽 N 題；伺服器抽、伺服器存，每人總分一致。
- **B. 個別延長時間與補考時段**：教師可為個別學生加時（分鐘或倍率），或另開補考時段（起訖時間），用於身心障礙、請假補考等情況。

#### 22.32.0 程式驗證結論（設計前提）

**V1. 既有的「重新開放 → 結束轉存」**

相關程式：`services/activities/live.ts` `openActivity`；`CourseLive.openActivity`；`units/activity.ts` 的 `activityOpenStmts`、`hydrateRows`、`submissionsStmt`、`responsesStmt`、`verifyStmts`；`units/examScores.ts`。

- **`run_no` 不變**：`openActivity` 以 `runNo: r.run_no`、`reopen: r.status === 'closed'` 呼叫 DO。只有 `POST /reset` 會遞增 `run_no`。因此抽題、時段、監控資料都以同一個 `run_no` 延續，不會壞。
- **載入全部作答**：DO 丟棄本機副本，`hydrateRows` 以 500 筆一頁，把該輪**所有人**的 `submissions` 與 `responses` 從 D1 載回 DO。載入的欄位包含 id、rev、`answer_json`、`is_correct`，**不含** `score`、`graded_by`、`graded_at`、`grade_rev`。
- **結束時轉存全部作答**：DO 裡的所有列都會轉存（submissions → responses → verify）。
  - upsert 帶 `setWhere excluded.rev > rev`：rev 沒變的列不會被寫入，所以 D1 的 `score`／`graded_by`／`graded_at`／`grade_rev`（人工分數）**不會被覆蓋**。
  - rev 變大的列（學生修改了答案）改用 DO 算的 `score`，並清除 `graded_by`／`graded_at`，這是既有規則。
  - verify 以 `examScores` 從 `responses.score` 重算該輪所有已交卷的總分與 `graded` 狀態。因為人工分數仍在，重算結果不變。
  - verify 的完整性檢查比對 D1 的總筆數、rev 總和與 DO 的 `sealed_*`。**這個檢查要求 DO 持有全部的列**。
- **T-EXAM-07（22.31）的前提**：自動、人工標記必須只寫在 D1，且不得遞增 `responses.rev`，才能沿用「rev 沒變就不寫」的保護。如果 22.31 在 DO 中改標記並遞增 rev，轉存會清掉人工分數。這點要與 22.31 對齊，並列入測試。
- **會覆蓋 D1 的考卷時間欄位**：重新開放時，`activityOpenStmts` 把以下欄位寫成新值：
  - `opened_at = now`
  - `ends_at = now + duration_sec`：倒數會從頭再算一次。
  - `closed_at = NULL`、`close_reason = NULL`
  - `allow_revise`、`duration_sec`
  - `stats_rev + 1`

  結束時 verify 再寫入 `closed_at = effective_end_at`、`ends_at`，以及 `revealed`、`allow_revise`、`show_names`（取 DO 的設定）。原本班級時段的開始、結束時間因此遺失。
- **會通知全班**：
  - `openActivity` 每次都會 `enqueuePush({event: 'activity', run: run_no})`。去重鍵為 `push:activity:{aid}:{run}:{uid}`，`queue_dedupe` 保留 7 天（`QUEUE_DEDUPE_TTL`）。所以 7 天內第一次開放時沒推播到的人（例如當時在線而略過、後來才裝 App 的人）會收到推播，7 天後則全班再推播一次。
  - DO 也一律對 `'all'` 廣播 `activity.opened`，內容含 `publicItems`（全部題目）。在線的學生會立即看到「開放中」。
- **開放中修改設定會影響全員**：`patchLive` 在開放中設定正解（`correct`）會重新批改 DO 中所有答案。如果因此遞增 rev，轉存時會清除人工分數。
- **結論**：補考**不能**直接沿用 `openActivity`，改為新的「限定重新開放」（22.32.3）：只載入、只轉存補考學生；不推播；不改寫班級時段欄位；`run_no` 不變；開放中禁止會改動其他學生資料的操作。

**V2. `in_progress` 作答紀錄建立在哪裡**

- 建立在 DO：學生的 `GET /activities/{aid}`（考卷）呼叫 `CourseLive.startExam`，在 `transactionSync` 中寫入 DO 的 `live_submissions`（`status: 'in_progress'`、`started_at`、`order_seed`）。
- 開放期間 D1 沒有這一列，要到結算時 `submissionsStmt` 才寫入（`order_seed` 用 `COALESCE` 保留第一次的值）。DO 已無此單位時（`gone`），不會建立任何東西。
- **因此抽題放在 DO**：在同一個 `transactionSync` 內寫入 `live_submissions.assigned_json`，並隨 submissions 轉存 D1。D1 的寫法（`COALESCE`，與 `order_seed` 相同，永不覆蓋）見 22.32.2。

#### 22.32.1 名詞與核心判斷

- **班級時段**：所有學生共用的作答期間，從開放到「班級結束」。班級結束是下列三者最早發生的：倒數到（`ends_at`）、排程關閉（`scheduled_close_at`）、教師按「結束」。
  - 發生的時間記在新欄位 `activities.general_ended_at`。
  - 沒有任何個人時段的考卷照舊：班級結束就是單位結束，`general_ended_at` 與 `closed_at` 相同。
- **個人時段**（`exam_windows`，每位學生每輪一列，可同時帶「延長」與「補考」，見 22.32.3）：
  - **延長**：在班級時段中作答時，截止時間 = 班級結束 + 額外時間。
  - **補考**：絕對的起訖時間 `[makeup_starts_at, makeup_ends_at]`。
- **openFor(X, t)**（對學生 X 而言考卷是否開放）＝ 單位在 DO 中為 `open`，且下列任一成立：
  1. 班級時段進行中：`general_ended_at IS NULL` 且（`ends_at IS NULL` 或 `t ≤ ends_at + LIVE_SUBMIT_GRACE_MS`）。
  2. X 有延長，且 `t ≤ my_ends_at + grace`；`my_ends_at = (general_ended_at ?? ends_at) + extra`。
  3. X 有補考，且 `makeup_starts_at ≤ t ≤ makeup_ends_at + grace`。

  另外，已交卷且不允許修改的學生不能再寫入（`live.errAlreadyAnswered`）。
- **待結時段**：個人時段的結束時間仍在未來，涵蓋尚未開始的補考與進行中的延長、補考。只計課程中仍有效的學生；已退選或已移除的學生，其時段失效，不再阻擋任何事。
- **唯一判斷點**：`policies/exam.ts` 的 `examWindow()` 改為接受 `personal` 參數，回傳 `null` 或錯誤碼。
  - 使用處：`startExam` 的建立條件（目前是 `phase === 'open' && now ≤ ends_at`）、`submitExam`、監控收件、學生端顯示狀態、倒數。
  - **每個請求都在當下以伺服器時間呼叫它**，不依賴關閉排程是否已執行。

#### 22.32.2 A：每人抽題

**資料**（migration 0001_init.sql）

- `activity_items.draw_group TEXT NULL`：題目所屬的抽題組代號，`NULL` 表示固定題。代號存在題目上，不在 `settings_json` 存題目 id，因為複製時題目會換新 id，代號字串則原樣保留。
- `activities.settings_json.draw_groups`：`[{key, title?, pick}]`，放在考卷設定 `exam`。
  - `key` 符合 `^[a-z0-9_-]{1,16}$`，最多 20 組（`EXAM_DRAW_GROUPS_MAX`）。
  - `title` 最多 40 字，只給教師看。
  - `pick` 介於 1 與該組題數之間。
- **DO**：`live_submissions.assigned_json`（抽到的題目 id，依原 `sort`），與作答紀錄在同一個交易寫入（見 V2）。
- **D1 `submissions.assigned_json TEXT NULL`**：結算時由 `submissionsStmt` 轉存。
  - 衝突時用 `COALESCE(submissions.assigned_json, excluded.assigned_json)`，與 `order_seed` 相同，第一次寫入後永不覆蓋。
  - `hydrateRows` 一併載回 DO。
  - 這是**權威來源**。
- **D1 `exam_item_assignments (activity_id, run_no, user_id, item_id, draw_group)`**：
  - 主鍵 `(activity_id, run_no, user_id, item_id)`，索引 `(activity_id, run_no, item_id)`。
  - 由 verify 批次在同一個交易中，從 `submissions.assigned_json` 以 `json_each` 展開寫入（`INSERT … SELECT … ON CONFLICT DO NOTHING`，只在 verify 生效時）。
  - 只是供統計與批改查詢用的索引表，可隨時由 `submissions` 重建。
  - 只存抽題組的題目，固定題不存。

**編輯驗證**（`POST /courses/{cid}/activities`、`PUT /activities/{aid}`，只對 `kind = exam`）

- 同一組題目的配分必須相同且不可為空（`exam.validation.drawPoints`）。
  - 每人總分 = Σ 固定題配分 + Σ(`pick` × 該組配分)。API 與編輯頁都回傳 `total_points`。
  - 每人題數 = 固定題數 + Σ `pick`（後面的統計用 `items_per_student`）。
- 其他驗證：
  - `pick` 超出範圍或組內沒有題目：`exam.validation.drawPick`。
  - 題目指到不存在的組：`exam.validation.drawGroupUnknown`。
  - 組代號重複或格式錯誤：`exam.validation.drawGroups`。
- 同組題型不強制相同，混合題型時 App 提示可能有難度差異。`pick` 等於組內題數時允許，App 提示「等於全考」。
- **鎖定**：與考卷設定（22.30）相同，只在 `draft`／`ready` 可改。以下變更在其他狀態一律 409 `live.errNotEditable`：
  - `draw_groups`
  - 題目的 `draw_group`
  - 抽題組題目的 `points`
  - 新增或刪除題目

  重設為新一輪後可改。

**抽題時機與演算法**

- **時機**：在 `CourseLive.startExam` 建立 `in_progress` 作答紀錄的同一個 `transactionSync` 內抽題（V2）。已有紀錄就沿用，用戶端不抽。
- **演算法**：
  1. 各組依 `key` 排序。
  2. 每組的種子為 `fnv1a("{aid}:{run_no}:{uid}:draw:{key}")`。
  3. 組內題目依 `(sort, id)` 排序，以既有的 `shuffle()`（mulberry32 Fisher–Yates）打亂後取前 `pick` 題。
  4. 抽題種子與 `order_seed` 分開，所以開關「題序隨機」不影響抽到哪些題。
- **可重現**：同一組輸入一定抽出相同結果，DO 在寫入前重啟也一樣。**但以存下的結果為準**，程式改版不會改變已抽的題目。測試以固定輸入的快照驗證。
- **分布**：每題被抽中的次數為獨立隨機，不做平均分配（Q2）。

**與題序／選項隨機（T-EXAM-02）**：先決定抽到的集合（固定題＋抽中題，依原 `sort`），再套用 `examOrder(items, order_seed, settings)`。選項隨機照舊逐題進行；計分以選項 id 為準，與順序無關。

**作答與防外洩**

- 下列各處對學生只給抽到的題目（`publicItems` 依收件人過濾）：`GET /activities/{aid}`、WS `activity.state`／`activity.updated`、`my-response`、公布後的詳解與 review。
- 抽題考卷的 `activity.opened` 改為**不附題目**（只帶 id 與標題），學生開卷時再以 GET 讀自己的題目。
- 附圖、詳解檔的授權要多檢查「這題分配給該生」。
- `submitExam` 收到未分配的題目時整份拒收，回 409 `exam.errItemNotAssigned`。
- 教職員照舊看到全部題目，並看到抽題組標示。

**草稿（`exam_draft_store`）**：鍵維持 `uc_exam_draft_{aid}`，內容加 `items`（已分配的題目 id）。還原時只取「作者與輪次相符」且「題目屬於伺服器目前回傳的分配」的答案，其他的丟棄。舊草稿沒有 `items` 時，也以伺服器的分配過濾。

**重設與重新開放**：

- 重設（`run_no + 1`）：用新的種子重抽。舊輪的分配以 `run_no` 保留。
- 同一輪重新開放、限定重新開放：從 `submissions.assigned_json` 還原，不重抽。

**統計與呈現**

- **逐題統計（每題只算抽到該題的學生）**：
  - **測驗統計**（`exam-stats`）：每題加 `drawn_count`（抽到的學生數）與 `assigned_submitted_count`（抽到且已交卷）。`correct_rate` 的分母改為 `assigned_submitted_count`。題目依抽題組分段。每人總分相同，平均與分布照舊。
  - **控制台與逐題投影**（22.25）：每題顯示「本題 n 份作答／抽到 m 人」。題號列加小標「抽題」。考卷作答中與個人時段中，投影只顯示作答數。
  - **批改頁**：
    - 逐題：只列抽到的學生，進度條的分母為抽到且已交卷的人數。
    - 逐生：只列該生的題目。
    - `grades:bulk` 對未抽到的學生回 `exam.errItemNotAssigned`。
    - `graded` 狀態只看該生的題目（`examScores` 本來就依該生的 responses 判斷，不需要改）。
  - **匯出 `exam_scores`**：未抽到的題目填「—」，加一欄「抽到的題目」。`activity_result` 只列抽到的學生。
- **每人題數為分母（作答率等），共用一個 helper**：
  - 新的 `services/stats/applicable.ts`：`applicableItemCounts(db, courseId, filter)`，以 SQL 子查詢回傳每個（單位、學生）的「應作答題數」。
    - 一般單位：題目數。
    - 抽題考卷：`items_per_student`（固定題 + Σ `pick`）。**每位學生都相同，包括從未開卷、因此沒有分配的學生**，所以缺考仍照全部題數算未作答。
    - 依章節彙總時，取每個單位的應作答題數加總。
  - 「已作答」照舊以 responses 計數；答對率的分母（已作答 − 無正解）不變。
  - 下列地方全部改用這個 helper，不再自己 `COUNT(activity_items)`：
    1. **T-GRD-01 個人作答狀況**：`stats.ts` `studentStats`（`total_items`，依章節／題目）。
    2. **T-GRD-02 課程（章節）作答狀況**：`stats.ts` `folderStats`。目前分母為 `items × roster`，改為 Σ 各單位的應作答題數 × 在學人數。
    3. **T-GRD-04 成績彙整總表**：`stats.ts` `summaryStats`，以及匯出 `grade_summary`（`generators.ts` 的 `r.total_items`）。
    4. **S-GRD-01 學生自己的統計**：`stats/me.ts` `myStats`（各章節 `total_items`）。
    5. **平時成績的作答率、答對率項**（22.19）：`grades.ts`（經由 `studentStats`），以及匯出 `weighted_grades`。
    6. **學習預警 `answer_rate`**（22.23）：`alerts.ts` `answerRateCandidates`。「最近 N 題」改為「最近 N 個應作答的題目單位」：依結束時間由新到舊累加各單位的應作答題數，直到達 N；抽題考卷以 `items_per_student` 計入。分子為該生在這些單位的作答數，因此每位學生的分母都是 N（或最後一個單位使總數略超過 N 時的實際數）。
       - 取代第一版「排除抽題組題目」的做法。
       - 判斷順序以單位為準，最後一個單位不拆開，只要求總數 ≥ N。
    7. **逐題列表**（T-GRD-01 依題目）：抽題組的題目只對抽到的學生顯示；未抽到的學生顯示「—」，不算未作答。
  - 新增匯出或統計時，都必須使用這個 helper（寫在 `applicable.ts` 的檔頭註解）。
- **學生公布後**（S-EXAM-02）：只看得到自己抽到的題目、答案、得分與詳解。

#### 22.32.3 B：個別延長時間與補考時段

**資料**（migration 0001_init.sql）

- `exam_windows`（每生每輪一列，唯一鍵 `(activity_id, run_no, user_id)`）：
  - `id PK`、`activity_id`、`run_no`、`user_id`。
  - **延長**：`extra_sec INTEGER NULL`（1～10800），或 `multiplier_pct INTEGER NULL`（110～300，以 5 為級距）；兩者至多擇一。
  - **補考**：`makeup_starts_at INTEGER NULL`、`makeup_ends_at INTEGER NULL`，兩者同時為空或同時有值。
  - `CHECK`：延長或補考至少一項。
  - `reason CHECK IN ('accommodation','leave','other')`；`note`（最多 200 字，只給教職員看，不匯出）。
  - `created_by`、`created_at`、`updated_at`、`rev`。
  - 索引 `(makeup_starts_at)`、`(makeup_ends_at)`，供排程與「待結時段」查詢使用。
  - **為什麼一列容得下「倍率＋補考」**：倍率只套用在班級時段（學生有來考時的截止時間）。補考是絕對起訖，App 建立時預設長度為「考卷時長 × 倍率」並讓教師調整，存下的起訖已經含加時，不再疊加。同一位學生兩者都設時，有來考就用延長，沒來考就用補考時段，不會互相衝突。
- `activities.general_ended_at INTEGER NULL`：班級結束時間。
- `activities.first_revealed_at INTEGER NULL`：這一輪第一次公布的時間。公布時以 `COALESCE` 寫入，取消公布不清除，重設（新一輪）時清除。
- `activities.makeup_base_json TEXT NULL`：限定重新開放時，非補考學生在 D1 的筆數與 rev 總和（verify 用，見下）。只在限定重新開放期間有值。
- 不新增 `status`、`close_reason` 的列舉值（兩者都是 CHECK，改動要重建表）。D1 `status = 'open'` 且 `general_ended_at IS NOT NULL`，就表示「班級已結束、個人時段中」。
- **DO**：`live_exam_windows`，存該單位本輪的時段，開放時從資料庫載入。時段異動時 Worker 以 RPC 通知，DO 自己從資料庫重讀整份再套用，同一活動一次一個，所以同時的兩次異動不論誰先到都以資料庫為準；讀不到時才用 RPC 帶來的內容。開始補考與中途加入補考學生也排在同一個佇列。

**延長的計算**

- 額外時間 = `extra_sec`，或 `duration_sec × (multiplier_pct − 100) / 100`（取整到秒）。
- 倍率只適用有倒數的考卷，不限時考卷用倍率回 `exam.validation.windowMultiplier`。
- 以相對值保存：教師按「延長」使 `ends_at` 後移時，延時學生一起後移；教師提前結束時，從結束那一刻起再給額外時間。
- 個人截止時間不得超過 `now + LIVE_IDLE_CLOSE`（`live.errExtendBeyondCap`）。

**補考的限制**：

- `makeup_ends_at > makeup_starts_at`，長度不超過 3 小時（`LIVE_DURATION_MAX`），`makeup_ends_at` 在 60 天內，建立時 `makeup_starts_at ≥ now − 60 秒`（`exam.validation.windowRange`）。
- 補考時段**不另外倒數**，作答到 `makeup_ends_at` 為止（Q4）。

**特殊情況的定義**

| 情況 | 規則 |
|---|---|
| 已交卷（`submitted`／`graded`）的學生被設補考 | 只有允許修改的考卷可以，而且只等同「在補考時段內可修改」。不允許修改的考卷回 409 `exam.errAlreadySubmitted`：補考是給沒考到的人，不是重考 |
| 作答中（`in_progress`，開了卷沒交）的學生被設補考 | 可以。補考時沿用同一份分配與開始時間；因為考卷交卷前答案只在本機草稿，換裝置時答案要重寫，App 提示 |
| 已交卷的學生被設延長 | 允許修改的考卷可以（延長修改時間）；否則 409 `exam.errAlreadySubmitted` |
| 某生的延長已過期（班級已結束、單位仍在個人時段中）再加延長 | 單位仍 `open` 且該生未交卷時可以，等於重新給時間，即時生效；單位已 `closed` 時回 409 `exam.errWindowExpired`，請改設補考 |
| 補考時段已過再修改 | 改為新的未來時段，等同另開一場；已過的補考作答保留 |
| 補考進行中縮短或刪除 | 立即生效（下一個請求就判斷為已結束）；DO 重排鬧鐘 |
| 設定對象不是本課有效學生 | 409 `exam.errNotStudent` |
| 這一輪曾經公布過（`first_revealed_at` 非空） | 新增、延長、補考一律 409 `exam.errEverRevealed`，即使目前已取消公布（取消不能抵銷已外流的正解）；只可縮短或刪除 |

**DO 生命週期**

- **延時：同一個開放期間延續。**
  - 班級結束時，如果有延時學生（`openFor` 仍成立且未交卷，或允許修改），DO 不進入 `closing`，而是寫入 `general_ended_at`（DO 與 D1），單位仍為 `open`。
  - 沒有延時學生時照常結束。
  - 推播：對有時段的學生與 staff 送 `activity.updated`；對其他學生送「學生視角已結束」的 `activity.updated`（見下方「學生端顯示」）。
  - 最後一位延時學生的時間到，或全部已交卷且不允許修改時，照常 `closing → flushing → closed`。
  - 強制結束的 `close_reason` 為 `manual`，否則依班級結束的原因。
- **補考：限定重新開放**（新的 RPC `CourseLive.openMakeup`，**不使用** `openActivity`）：
  - **D1**：一道條件 UPDATE，條件為 `status = 'closed' AND run_no = ? AND first_revealed_at IS NULL`。
    - 寫入：`status = 'open'`、`flushed_at = NULL`、`status_changed_at`、`hard_close_at = makeup_ends 的最大值 + grace`、`makeup_base_json`、`stats_rev + 1`（考卷暫時離開統計，與 10.3.7 相同）。
    - **不改** `opened_at`、`ends_at`、`closed_at`、`close_reason`、`duration_sec`、`allow_revise`、`revealed`、`general_ended_at`。
  - **DO**：只載入補考學生（本次時段有效者）在本輪的 submissions 與 responses，含 `assigned_json`。
    - 用 `hydrateRows(…, userIds)`，加上 `respondent_key IN (…)` 篩選。
    - 其他學生的筆數與 rev 總和存為 base。
    - DO 的 config 帶 `general_ended_at`，所以其他學生的 `examWindow` 判定為已結束。
  - **不推播**：不呼叫 `enqueuePush`，不廣播 `activity.opened`。只對補考學生（`user:{uid}`）與 staff 送 `activity.updated`。補考學生是否要額外推播見 Q9。
  - **轉存**：只轉存 DO 中的列（補考學生）。
    - verify 的完整性檢查改為比對「base + DO」與 D1 的總數。
    - verify 寫入 `status = 'closed'`、`flushed_at`、`response_count`／`submission_count`、`makeup_base_json = NULL`。**不寫** `closed_at`、`ends_at`、`close_reason`、`revealed`、`allow_revise`、`show_names`。
    - `examScores` 只重算補考學生的作答紀錄。
  - **開放期間禁止的操作**：會改動其他學生資料，或使 base 失效的操作，一律 409 `exam.errMakeupOpen`：
    - 批改（既有規則已 409 `live.errStillOpen`）
    - `patchLive` 的 `correct`、`revealed`、`allow_revise`、`extend_sec`
    - 重設
    - 編輯題目
  - 補考期間新增另一位學生的補考：DO 以 RPC 載入該生的列，並把他的筆數從 base 移到 DO。
  - 為什麼可以只載入一部分：非補考學生在這段期間無法寫入（`examWindow`），D1 也不能批改，所以 base 不會變。
- **關閉觸發**（二擇一的決定：**結束一律由 DO 鬧鐘處理；補考開始由每分鐘的排程處理**）：
  - 延時、補考的結束：DO 已經持有開放中的單位，且 `scheduleAlarm()` 已經負責倒數與閒置上限。
    - 截止時間由 `min(ends_at, hard_close_at)` 改為：
      - 延時階段：`max(各有效個人截止時間)`
      - 補考階段：`max(makeup_ends_at)`
    - 每次時段異動的 RPC 都重排鬧鐘。
    - 鬧鐘精準到秒；既有的 `liveSweeper` cron 作為 DO 失效時的備援。
  - 補考開始：單位此時是 `closed`，DO 裡沒有它，DO 鬧鐘無從排程。改用每分鐘的 `jobs/scheduledActivities.ts`（與排程開放同一支），掃描 `makeup_starts_at ≤ now < makeup_ends_at` 且考卷為 `closed` 的時段，呼叫 `openMakeup`。
    - 為了不讓學生等最多 1 分鐘：補考學生在時段內開卷（`GET /activities/{aid}`）時，若考卷仍是 `closed`，Worker 立即呼叫 `openMakeup`（冪等，條件 UPDATE 保證只開一次）。
  - 無論是哪一個觸發，每個請求都以 `examWindow()` 判斷，排程延遲不會讓學生多寫或少寫。
- **為什麼延時與補考用不同機制**：延時若用重新開放，學生會在中間被切斷；補考若延續開放期間，會長時間佔住 DO 並阻擋批改。

**學生端顯示（D1 `status` 仍為 `open` 的兩個階段）**

- 學生讀取活動列表、課程卡片、首頁、`GET /activities/{aid}`、WS 時，伺服器依該生計算**學生視角的狀態**：
  - 沒有有效時段（含已過期、尚未開始的補考）：回傳 `status: 'closed'`，`ended_reason: 'time_up'`，`results_pending: true`。
    - App 顯示「作答時間已結束」：不是錯誤，也不是開放中，不顯示作答按鈕。
    - 選 `closed` 是為了相容舊版 App：舊版會照「已結束」顯示，並且只讀 `my-response`，而伺服器在公布前不給分數與正解（見下方對照表第 5 項）。
  - 時段有效：`status: 'open'`，帶 `my_window`、`my_ends_at`。
  - 尚未開始的補考：`status: 'closed'`，加 `my_window.state = 'pending'`；App 顯示「補考時段：…」。
- 教職員看到真實狀態：「班級作答已結束・延時作答中 n 人」或「補考中 n 人」。
- 限定重新開放期間，全班學生的列表、首頁一律是學生視角，不會出現「開放中」，也不會收到推播或 `activity.opened`。

**倒數（S-EXAM-01，以伺服器時間為準）**：

- App 用 `my_ends_at ?? ends_at`，並以既有的時鐘差校正。
- 延時學生在不限時考卷、教師尚未結束時，顯示「老師結束後你還有 N 分鐘」。
- 時間到依 `my_ends_at` 自動交卷。
- 補考學生在時段開始前不顯示題目、不建立作答紀錄。

**所有依賴「考卷 open」的地方**

| # | 位置 | 改為 |
|---|---|---|
| 1 | `startExam` 建立作答紀錄、抽題 | 只在 `openFor(X)` 成立時 |
| 2 | `submitExam`、`acceptAnswer` | `examWindow(..., personal)`，寬限套在個人截止時間 |
| 3 | 倒數、自動交卷 | `my_ends_at`；DO 鬧鐘見「關閉觸發」 |
| 4 | `keyLocked`（22.25） | 單位 `open`（含延時階段與限定重新開放）與結算中照舊鎖定；`closed` 但有待結時段時，對學生也鎖定 |
| 5 | `my-response` 的 `is_correct`／`score` | 條件改為「未 `closed`，或有待結時段，或從未公布」 |
| 6 | 投影只顯示作答數 | 單位 `open`，或有待結時段 |
| 7 | 控制台 | 延時中、待補考、補考中的名單與時間 |
| 8 | 監控收件 | `openFor(X)` 加上 22.32.5 的交卷後規則 |
| 9 | 監控儀表板 | 學生列加 `window`，統計加 `windows: {active, pending}`，可篩「補考中」 |
| 10 | 排程關閉 | 觸發「班級結束」，不切斷個人時段 |
| 11 | 教師「結束」 | 同上；另有 `{force: true}` 強制結束所有人（需確認） |
| 12 | `hard_close_at` | 不早於最晚的個人截止時間 |
| 13 | 課堂結束 | 考卷本來就不受影響 |
| 14 | 學生的列表、首頁、課程卡片 | 學生視角狀態（見上） |
| 15 | `exam-stats`、批改 | 仍只在 `closed`；待補考時註明「n 人待補考」 |
| 16 | 公布 | 見下方「公布限制」 |
| 17 | 重設 | 有待結時段需 `{confirm_windows: true}`；限定重新開放期間 409 `exam.errMakeupOpen` |
| 18 | 刪除考卷或課程 | 立即結束，時段失效 |
| 19 | 統計、平時成績、預警（只計 `closed`） | 限定重新開放期間考卷暫時不計入（`stats_rev` 已遞增），結束後恢復 |

**公布限制**

- 有任何待結時段時，下列操作都回 409 `exam.errWindowsPending`，`details` 帶學生名單與最晚結束時間：
  - 設定公布（`revealed: true`）
  - 投影顯示結果
  - 學生可讀的全班彙總
- 採「拒絕」而不是自動延後公布，理由見第一版（Q5）。
- **這一輪曾經公布過**（`first_revealed_at` 非空）就不能新增或延長任何時段（`exam.errEverRevealed`），即使目前已取消公布，限定重新開放也不會執行（條件 UPDATE 擋下）。
- 待結時段只計有效學生。
- 平時成績：對仍有待結時段的學生，該考卷不計入考卷項目（不算 0）。

**教師「結束」與排程關閉**：

- 按「結束」時若有延時學生，確認框列出姓名與截止時間，主要按鈕為「結束班級作答」，次要的破壞性按鈕為「立即結束所有人（含延時）」。
- 強制結束不刪除尚未開始的補考。
- 排程關閉只會觸發班級結束，不會強制。

**API**（教職員：教師與助教；學生 403）

- `GET /activities/{aid}/windows`：本輪全部時段，加上每人的 `state`、`my_ends_at`、作答狀態、`general_ended_at`、待結與進行中的人數。
- `PUT /activities/{aid}/windows/{user_id}`：建立或修改，body 為 `{extra_sec?|multiplier_pct?, makeup_starts_at?, makeup_ends_at?, reason, note?, rev?}`。
  - 修改時帶 `rev` 樂觀鎖，衝突回 `common.errConflict`。
  - 寫入 audit `exam.window`，不記 `note`。
- `DELETE /activities/{aid}/windows/{user_id}`：刪除。進行中的時段刪除後立即失效。
- `POST /activities/{aid}/windows:bulk`：同一設定套用多人，最多 200 人。
- 錯誤碼：

| 錯誤碼 | HTTP | 情況 |
|---|---|---|
| `exam.errNotExam` | 409 | 不是考卷 |
| `exam.errNotStudent` | 409 | 對象不是本課有效學生 |
| `exam.validation.windowExtra` | 400 | 延長量超出範圍，或 `extra_sec` 與 `multiplier_pct` 同時給 |
| `exam.validation.windowMultiplier` | 400 | 不限時考卷用了倍率 |
| `exam.validation.windowRange` | 400 | 補考起訖不合法 |
| `exam.validation.windowEmpty` | 400 | 延長與補考都沒有 |
| `exam.errAlreadySubmitted` | 409 | 已交卷且不允許修改 |
| `exam.errWindowExpired` | 409 | 單位已 `closed`，不能再加延長 |
| `exam.errEverRevealed` | 409 | 本輪曾經公布 |
| `exam.errMakeupOpen` | 409 | 限定重新開放期間禁止的操作 |
| `exam.errWindowsPending` | 409 | 公布、重設時還有待結時段 |
| `exam.errItemNotAssigned` | 409 | 作答或批改時，題目未分配給該生 |
| `live.errExtendBeyondCap` | 422 | 超過閒置上限 |

- 限流：寫入 60/min。

**WS 事件**

- `activity.updated`（逐收件人產生）：學生視角的 `status`、`my_window`、`my_ends_at`；staff 多 `general_ended_at` 與時段人數。
- `exam.window`（新）：受眾為 staff 與當事學生，帶 `{activity_id, run_no, user_id, state, my_ends_at}`。

#### 22.32.4 兩者的交互

- **補考沿用同一輪的抽題**：班級時段曾開卷者沿用 `assigned_json`（限定重新開放時載回）；沒開過卷者在補考第一次開卷時才抽，演算法相同。不重抽的理由見第一版（Q3）。
- **跨輪次**：時段、分配、`first_revealed_at` 都屬於該輪，重設後全部從頭開始。
- **補考期間的監控**：沿用考卷的監控設定，事件記在同一輪。儀表板可篩「補考中」，匯出加「作答時段」欄。

#### 22.32.5 作答監控的決策（修訂 22.28／22.30）

1. **手機的 `inactive` 不算離開**：iOS／Android 只有 `paused`／`hidden` 算離開；Web 維持「分頁隱藏或視窗失焦」都算（22.68 修訂：網頁失焦而頁面仍可見只記一次 `blur`，接著被隱藏才算離開）。判斷依平台而定。告知文字同步修改。
2. **限流**：每人 60/min；500 筆上限不變，達上限時學生列標示 `capped`。
3. **交卷後拒收**：Worker 先以 RPC `CourseLive.examWindowFor` 取得該生的狀態，再依序判斷：
   - `in_progress` 且 `openFor`：收。
   - 已交卷，且在交卷後 60 秒內（`EXAM_MONITOR_POST_SUBMIT_GRACE`，用來補送交卷前的最後一次離開）：收。
   - 已交卷、允許修改，且 `openFor`：收，這就是「修改中」的定義。標明 `after_submit` 者不列可疑（22.28）。
   - 其他情況：409 `exam.errMonitorSubmitted`。
   - DO 已無此單位：沿用 `exam.errMonitorClosed`。
4. **App 版本標頭**：
   - **標頭**：ApiClient（原生與 **Web** 都送）在每個請求加上 `X-UniCou-App: <platform>/<semver>+<build>`。
   - **CORS**：`middleware/cors.ts` 的 `CORS_ALLOW_HEADERS` 加入 `X-UniCou-App`，否則 Web 的預檢會失敗。
   - 標頭可偽造，只供相容性判斷（D-07 的前提不變）。
5. **教師監控頁防抖動**：
   - `monitor.event`、`monitor.away`、`exam.window` 觸發的重讀：事件後 1 秒（最多 3 秒）重讀，之後兩次重讀至少間隔 10 秒，最後一個事件後必定再讀一次；時段或時間變更不受 10 秒限制。
   - 同一時間只有一個請求，期間又有新事件時，結束後再讀一次。
   - 「離開中」的紅字仍即時套用。

#### 22.32.6 角色 × 狀態

| 狀態 | 教師／助教 | 一般學生 | 延時學生 | 補考學生 |
|---|---|---|---|---|
| `draft`／`ready` | 編輯題目、抽題組；`ready` 可預設時段 | 看不到 | 看不到 | 看不到 |
| `scheduled` | 設定鎖定；可設時段 | 尚未開放 | 同左，另顯示「你有額外 N 分鐘」 | 同左，另顯示補考時間 |
| `open`（班級時段） | 控制台、監控、延長、結束；不能批改 | 作答，倒數到 `ends_at` | 作答，倒數到 `my_ends_at` | 可照班級時段作答 |
| 延時階段（D1 `open`，有 `general_ended_at`） | 控制台顯示延時名單；可強制結束；不能批改或公布 | **作答時間已結束**（學生視角為 `closed`） | 作答到 `my_ends_at` | 未開始時看到補考時間 |
| `closed`，有待結時段 | 批改、統計、匯出（註明待補考）；**不能公布**；投影不顯示結果 | 已結束，看不到結果 | 已結束，看不到結果 | 補考時間卡片 |
| 限定重新開放（補考中） | 監控、補考名單；不能批改、公布、改設定、重設 | 作答時間已結束；不推播 | 作答時間已結束 | 作答到 `makeup_ends_at` |
| `closed`，無待結時段 | 批改、統計、匯出、公布 | 已結束；未公布時看不到結果 | 同一般學生 | 同一般學生 |
| 已公布（含曾經公布過） | 同上；不能新增或延長時段 | 看自己的題目、答案、得分、詳解 | 同一般學生 | 同一般學生 |

#### 22.32.7 App 畫面

- **考卷編輯**：
  - 「抽題組」區塊：組標題、每人抽幾題、「抽 N／M 題・每題 x 分」。配分不一致時紅字並停用儲存。
  - 頁首顯示「每人 n 題、總分 X 分」。
  - 開放後停用。
- **個別時段**：
  - 入口：控制台、考卷詳細頁、監控頁的「個別時段（n）」。
  - 列表每人一列：類型、時間、狀態、原因。
  - 新增對話框：
    - 多選學生。
    - 「延長時間」（分鐘或倍率）與「補考時段」兩個區塊可同時填。補考的預設長度 = 考卷時長 × 倍率。
    - 原因、備註。
  - 被 `exam.errEverRevealed` 或 `exam.errWindowsPending` 拒絕時，以對話框說明原因並列出名單。
- **學生端**：
  - 倒數依 `my_ends_at`，加小字「含延長 N 分鐘」。
  - 補考學生的時段前卡片。
  - 「作答時間已結束」的狀態卡（不是錯誤）。
  - 426 時顯示更新對話框。
  - 抽題時題號連續，不顯示題庫大小。

#### 22.32.8 權限、帳號合併、複製、刪除

- **權限**：時段限教職員讀寫（`requireCourseStaff`），封存課程不可寫。學生只讀得到自己的 `my_window`，不含原因與備註。
- **帳號合併**：`exam_windows`、`exam_item_assignments` 與 `submissions.assigned_json`（屬於該作答紀錄）改掛到保留的帳號。被併入的帳號在任一課程有待結時段時，回 `auth.errMergeBusy`。
- **退選、刪除帳號**：紀錄保留，時段失效。
- **複製**（題目、跨課程）：帶 `draw_group` 與 `draw_groups`，不帶時段、分配、`first_revealed_at`。T-EXAM-08 匯入的題目為固定題。
- **刪除考卷**：時段失效。

#### 22.32.9 匯出欄位

- `exam_scores`：
  - 加「作答時段」（班級／延時 +N 分或 ×1.5／補考 起～迄）與「抽到的題目」。
  - 未抽到的題目填「—」。
  - 待補考的學生，總分填「待補考」。
  - 不匯出原因與備註。
- `grade_summary`、`weighted_grades`：作答率改用 `applicable.ts`；考卷欄在該生待補考時填「待補考」。

#### 22.32.10 測試計畫

**第一批（實作限定重新開放前先寫，鎖住既有行為的風險）**：`api/test/routes/examMakeup.test.ts`

1. A、B 兩位學生。考卷結束後教師對 A 的問答題人工給分。為 B 設補考時段，並觸發限定重新開放，B 作答、交卷，時段結束後轉存。驗證：
   - A 的 `responses.score`／`graded_by`／`graded_at`／`grade_rev` 與 `submissions.total_score`／`status` 不變。
   - `run_no` 不變。
   - `opened_at`／`ends_at`／`closed_at`／`close_reason` 不變。
   - `queue_dedupe`／推播佇列沒有新的 `activity` 事件。
   - 在線的 C 沒收到 `activity.opened`。
   - B 的答案已轉存，且自動計分。
2. 同上，但在 A 給分後改為走 `openActivity`（既有的重新開放）。這是回歸基準：記錄既有行為（會推播、會改寫時間欄位、人工分數保留），作為限定重新開放與它不同之處的對照。
3. 限定重新開放期間，C 開卷得到學生視角 `closed`；交卷回 `live.errTimeUp`；批改、`patchLive`、重設回 409。
4. 與 22.31 對齊：T-EXAM-07 自動標記過的 A，經限定重新開放後標記不變。

**其他**

- **純函式**：抽題快照、`examWindow` 各情況、`my_ends_at`、`applicableItemCounts`。
- **抽題**：
  - 編輯驗證與鎖定。
  - DO 內抽題、`assigned_json` 轉存後由 `COALESCE` 保留、重新開放後還原、`exam_item_assignments` 由 verify 寫入。
  - 學生拿不到未抽到的題目（GET、WS、`activity.opened`、詳解、附圖）。
  - 送未分配的題目回 409。
- **每人題數分母**：T-GRD-01、02、04、S-GRD-01、平時成績、預警、`grade_summary`、`weighted_grades`。抽題考卷中，缺考與有作答的學生分母相同。
- **延時**：
  - 班級結束後延時學生可交卷，其他學生為學生視角 `closed`。
  - DO 鬧鐘依最晚截止時間、時段異動時重排鬧鐘。
  - 強制結束、排程關閉不切斷延時學生。
  - 已交卷、已過期、`closed` 後再延長的各種錯誤碼。
- **補考**：
  - cron 開啟，以及學生開卷時即時開啟（冪等）。
  - 補考中新增另一位學生。
  - 兩段補考之間可以批改。
- **公布**：
  - 有待結時段時回 409。
  - 曾公布後取消公布，再新增時段回 `exam.errEverRevealed`。
  - 退選的學生不阻擋公布。
- **監控**：
  - 手機 `inactive` 不算離開。
  - 交卷 60 秒內收，之後回 409；允許修改時收。
  - 60/min 限流。
  - 426 的各種組合、交卷不檢查、CORS 預檢允許 `X-UniCou-App`。
- **其他**：帳號合併、複製、授權矩陣。
- **App**：
  - 編輯頁。
  - 學生作答（題目、草稿、倒數、「作答時間已結束」卡、426 對話框）。
  - 時段頁。
  - 監控頁防抖動。

#### 22.32.11 開放問題與決定

> 2026-12-08 已全部決定，依下列各項實作。

- **Q1 補考期間能否批改**：限定重新開放的那幾小時不能批改，其他時間都可以。**決定：維持。**
- **Q2 平均分配題目**：**決定：獨立隨機，統計頁顯示 `drawn_count`。**
- **Q3 補考重抽或換題**：**決定：沿用原抽題；要換題請另建補考考卷。**
- **Q4 補考逐人計時**：**決定：以固定起訖為準，預設長度 = 考卷時長 × 倍率。**
- **Q5 公布採拒絕**：**決定：拒絕（409 `exam.errWindowsPending`）。**
- **Q6 助教能否設時段**：**決定：可以（讀寫）。**
- **Q7 重設時時段是否沿用**：**決定：不沿用；下一階段另做課程層級的預設加時名單。**
- **Q8 考卷計入平時成績的時機**：**決定：與作業一致，考卷公布後才計入平時成績**（22.19 已修訂）。
- **Q9 補考學生推播**：已驗證既有的開放推播路徑（`openActivity` 的 `enqueuePush` 與對全班廣播 `activity.opened`）在限定重新開放時不會觸發，因為改走 `openMakeup`。要不要另外只對當事學生推播一則補考提醒，**決定：要，只推給當事學生一則，可在通知設定（`exam_makeup`）關閉；不對全班推播。**
- **Q10 不限時考卷的倍率**：**決定：禁止。**

#### 22.32.12 實作對照（後端，2026-12-08）

**資料**（`api/src/db/migrations/0001_init.sql`，詳見 8.3）

- `activities`：`general_ended_at`、`first_revealed_at`、`makeup_base_json`。migration 時把已公布的輪次的 `first_revealed_at` 補成 `COALESCE(closed_at, updated_at)`，已結算考卷的 `general_ended_at` 補成 `closed_at`。
- `activity_items.draw_group`、`submissions.assigned_json`、`exam_item_assignments`、`exam_windows`：與 22.32.2／22.32.3 相同；`exam_windows` 另加索引 `ix_exam_windows_user (user_id)`，供帳號合併查詢。
- DO（8.4）：`live_exam_windows (activity_id, run_no, user_id, extra_sec, multiplier_pct, makeup_starts_at, makeup_ends_at)`，開放時從 D1 載入、時段異動時以 RPC `syncExamWindows` 同步；`live_submissions.assigned_json`。
- 政策值：`EXAM_DRAW_GROUPS_MAX = 20`、`EXAM_MONITOR_POST_SUBMIT_GRACE = 60 秒`、補考最遠 60 天、建立時起點最多早於現在 60 秒。

**唯一判斷點**：`durable-objects/live/policies/exam.ts` 的 `examAccess(timing, personal)` 回 `{open, ends_at, state}`，`state` 為 `class`／`extended`／`makeup`／`pending`／`ended`；`examWindow()` 以它判斷交卷。DO 與 Worker（D1 路徑）都呼叫同一支。

**API 契約**

| 方法 | 路徑 | 權限 | 限流 | 說明 |
|---|---|---|---|---|
| GET | `/activities/{aid}/windows` | S（教師、助教） | R；`private, no-store` | 回 `{activity_id, run_no, status, general_ended_at, makeup_open, first_revealed_at, pending_count, active_count, results}`；每列見下方「時段列」，另加 `display_name`、`seat_no`、`student_no`、`active`（仍是本課有效學生）、`submission_status` |
| PUT | `/activities/{aid}/windows/{user_id}` | S；封存課程不可寫 | 60/min | body `{extra_sec?, multiplier_pct?, makeup_starts_at?, makeup_ends_at?, reason, note?, rev?}`，回時段列；`rev` 不符回 409 `common.errConflict`（`current_rev`） |
| DELETE | `/activities/{aid}/windows/{user_id}` | S；封存課程不可寫 | 60/min | 204；沒有這列回 404 |
| POST | `/activities/{aid}/windows:bulk` | S；封存課程不可寫 | 60/min | body 同 PUT 但多 `user_ids`（1～200、不可重複），不帶 `rev`；整批先驗證、全部成功或全部失敗，覆蓋這些學生原有的時段；回 `{results: [時段列]}` |
| POST | `/activities/{aid}/close` | S | 60/min | body 可選 `{force?: boolean}`。有延時學生時只結束班級時段（回 `status: 'open'`、`general_ended_at`）；`force: true` 立即結束所有人 |
| POST | `/activities/{aid}/reset` | S | 10/min | body 可選 `{confirm_windows?: boolean}`。有待結時段時須帶 `true`，否則 409 `exam.errWindowsPending`；補考中 409 `exam.errMakeupOpen` |
| POST | `/activities/{aid}/monitor-events` | 課程學生 | **60/min**（原 30/min） | 交卷後規則見 22.32.5 #3；回 409 `exam.errMonitorSubmitted` |

- **時段列**：`{user_id, run_no, extra_sec, multiplier_pct, makeup_starts_at, makeup_ends_at, reason, note, rev, created_by, created_at, updated_at, state, my_ends_at, pending}`。`note` 只在教職員端點出現，不寫入 audit，不匯出。
- **欄位驗證**一律回 400 `common.errValidation`，欄位碼放在 `details.fields`：`window: exam.validation.windowExtra｜windowEmpty`、`multiplier_pct: exam.validation.windowMultiplier`、`makeup_starts_at｜makeup_ends_at: exam.validation.windowRange`；抽題組為 `drawPoints`、`drawPick`、`drawGroupUnknown`、`drawGroups`（`exam.validation.*`）。
- **新錯誤碼**：`exam.errAlreadySubmitted`、`errEverRevealed`、`errItemNotAssigned`、`errMakeupOpen`、`errMonitorSubmitted`、`errNotStudent`、`errWindowExpired`、`errWindowsPending`（409）。`errWindowsPending` 的 `details` 帶 `{user_ids, latest_end_at}`。
- **學生端的回應欄位**：
  - `GET /activities/{aid}`、活動列表、首頁、課程卡片：學生視角 `status`；時段有效時 `my_window {state, ends_at, starts_at, extra_sec}` 與 `my_ends_at`；沒有有效時段的進行中考卷為 `status: 'closed'`、`ended_reason: 'time_up'`、`results_pending: true`。活動列表另列出「已結束但該生有時段」的考卷，首頁不列尚未對該生開放的考卷。
  - 抽題考卷：學生只拿到自己的題目；所有人都看到 `items_per_student`；`draw_group` 與 `settings.exam.draw_groups` 只給教職員。
- **教職員端的回應欄位**：
  - `exam-stats`：每題 `drawn_count`、`assigned_submitted_count`（`correct_rate` 以它為分母），整體 `items_per_student`、`draw_groups`、`pending_windows`；每位學生 `assigned_item_ids`、`makeup_pending`。
  - `GET /monitor`：每位學生 `window`、`capped`（達 500 筆）；`summary.windows {active, pending}`。
- **WS**：`exam.window`（staff 與當事學生，`{activity_id, run_no, user_id, state, my_ends_at}`）；延時階段與補考開始時對學生逐人送學生視角的 `activity.updated`；抽題考卷的 `activity.opened` 不附題目。
- **推播**：補考開始時只推給當事學生（deliver 事件 `makeup`，去重鍵 `push:makeup:{aid}:{run}:{starts_at}:{uid}`），使用者可在 `notify_prefs.exam_makeup` 關閉（預設開）。
- **公布限制涵蓋的範圍**：伺服器只在「設定公布」（`patchLive` 的 `revealed: true`）檢查待結時段。學生可讀的全班彙總（`/stats` 學生視角）與 `my-response` 的分數、正解本來就只在 `revealed` 時給；而有待結時段就不能公布、曾公布過就不能新增時段，所以這兩項自然涵蓋。投影「顯示結果」是教職員端的顯示，由 App 在有待結時段（`GET /windows` 的 `pending_count > 0`）時隱藏，見 22.32.13。
- **App 版本標頭**：`X-UniCou-App: <platform>/<semver>+<build>`，CORS 已允許。只在學生開卷（GET）、`startExam`、`monitor-events` 且考卷開啟監控、有抽題組或該生有時段時檢查；交卷不檢查。
- **補考開始**：每分鐘 cron（`jobs/scheduledActivities.ts` 回報 `makeups`），以及補考學生在時段內開卷時立即開啟（冪等）。

**與設計（22.32.0～22.32.10）不同之處**

1. **`makeup_base_json` 只存 `{user_ids}`**（DO 持有哪些學生），不存其他學生的筆數與 rev 總和。verify 的完整性檢查改為只比對「這些學生在 D1 的筆數與 rev 總和」與 DO 的 `sealed_*`（以 `respondent_key IN (…)` 限定）。理由：其他學生在補考期間不能寫入、也不能批改，他們的列不參與這次轉存，比對它們沒有意義；而且少一份要跟著同步的計數（補考期間新增學生時只需加入名單）。
2. **補考期間延長不生效**：限定重新開放期間只看補考時段（`examAccess` 的 `makeup` 旗標），延長只用在班級時段。單位 `closed` 後加延長照設計回 `exam.errWindowExpired`。
3. **`grades:bulk` 不另外檢查分配**：學生交卷時已拒收未分配的題目（`exam.errItemNotAssigned`），未抽到的學生不會有那題的作答紀錄，批改端無從寫入，所以這個檢查在結構上不會發生。
4. **補考期間的統計與作答列表讀 D1**：教職員的統計、`responses`、`my-response` 對非補考學生與全班彙總改讀 D1（`readsLive`），補考學生的新作答在結算後才出現。這避免把只含少數學生的 DO 資料當成全班。
5. **學習預警 `answer_rate`**：抽題考卷以整個單位計入（`items_per_student`，不拆開）；一般單位仍逐題計入，與既有行為相容，不改為設計寫的「全部以單位累加」。
6. **`exam_scores` 匯出**：「作答時段」欄只在有任何時段時出現，「抽到的題目」欄只在有抽題組時出現；沒有這些功能的考卷匯出不變。
7. **平時成績不需要「待補考」欄**：公布要等所有待結時段結束（Q5），且考卷公布後才計入平時成績（Q8），所以計入時不會有人待補考。`weighted_grades` 不加這一格。
8. **考卷作答在公布後才計入 `correct_rate`**：學生自己的統計與平時成績的答對率項，只計入已結束、已公布且 `review = full` 的考卷（22.94、22.19）；在那之前 `answered` 照計，`correct` 與 `correct_rate` 不含。教職員的統計不受影響。
9. **考卷的最低 App 版本**：已移除（§22.86：不保留舊版 App 的相容路徑），全站只用 `MIN_APP_VERSION`。

**測試**：`api/test/routes/examMakeup.test.ts`（22.32.10 第一批：補考主流程與只推給補考學生、學生開卷即時開啟、`openActivity` 對照組、補考期間各操作 409、延時流程、待結時段時拒絕公布與曾公布後拒絕新增、驗證與權限）、`api/test/routes/examDraw.test.ts`（編輯驗證、SQL 與 `paperShape` 一致、抽題完整流程與統計分母、複製、426、監控交卷後 60 秒規則），以及授權矩陣、CORS、`grades.test.ts`（Q8）。

#### 22.32.13 實作對照（App，2026-12-09）

- **考卷編輯**（`exam_editor_fields.dart`、`activity_editor.dart`）：抽題組區塊（組名、每人抽幾題的加減鈕、「抽 N／M 題・每題 x 分」）；每題卡片以下拉選單選「固定題」或某一組；刪除一組時其題目改回固定題。組內沒有題目、抽題數超出、配分不同時在該組下方說明原因，並停用「儲存」與「存為草稿」。頁首總分改為「每人 n 題、總分 X 分」。開放過後整個區塊停用。
- **個別時段頁**（`/courses/{cid}/activities/{aid}/windows`，`exam_windows.dart`）：寬螢幕為表格，手機為卡片；每列顯示座號、姓名、延長或補考時段、原因、目前狀態（班級時段／延時中到幾點／補考中／待補考／已結束）。入口：控制台（未結束時）、考卷結束後的教職員按鈕列、題庫中未結束的考卷、監控頁右上角。
- **新增／編輯對話框**：從名冊多選學生（可搜尋，最多 200 人）；延長時間為「不延長／分鐘／倍率」三選一（倍率只在有倒數的考卷出現）；補考時段為日期、開始時間與長度（台北時間），預設長度 = 考卷時長 × 倍率（或加上分鐘），最多 3 小時；原因、備註。一位學生用 `PUT`（已有時段時帶 `rev`），多位用 `windows:bulk`，選到已有時段的學生時提示「會取代原有的個別時段」。補考進行中（`makeup_open`）加延長時提示「此次不生效」；時間從各自開始起算的考卷，延長會算進補考的作答時間，改為提示不會超過補考時段結束。
- **錯誤列出名單**：`exam.errWindowsPending`、`errEverRevealed`、`errAlreadySubmitted`、`errWindowExpired`、`errNotStudent` 以對話框說明原因並列出學生（名字從 `GET /windows` 或名冊對照），`errWindowsPending` 另顯示最晚結束時間。
- **結束考卷**：控制台按「結束」前先讀 `GET /windows`。有延長時間且尚未交卷的學生時，對話框列出名單與各自的結束時間，可選「結束班級時段」（`close`）或「全部結束」（再確認一次後 `close {force: true}`）。`general_ended_at` 已有值時一般 `close` 不會有作用，所以直接詢問是否全部結束。
- **清除紀錄**：收到 `exam.errWindowsPending` 時列出名單再確認一次，確認後帶 `confirm_windows: true` 重送。**公布**：收到同一錯誤時以「還不能公布」對話框列出名單與最晚結束時間。
- **控制台與投影**：控制台的考卷列顯示「延時中 n」「補考中 n」（滑過顯示名單）「待結時段 n」，收到 `exam.window` 或活動狀態改變時重讀 `GET /windows`。投影頁在考卷進行中或有待結時段時不顯示結果分布。統計頁逐題顯示「n 份作答／抽到 m 人」（抽題組的題目），有待結時段時顯示人數，學生列標示「待補考」。監控頁新增「只看補考中」篩選、延時／補考中與待補考的統計、每位學生的時段狀態與「已達紀錄上限」。
- **學生端**：倒數以 `my_ends_at` 為準並顯示「含延長 N 分鐘」（不限時的考卷顯示可在教師結束後繼續作答的分鐘數）；補考中顯示「補考時段」標籤；補考尚未開始時顯示開始時間的卡片，時間到自動重讀；沒有有效時段時顯示「作答時間已結束」（不是錯誤）。只顯示伺服器給的題目，題數顯示每人題數。草稿另存當時的題目 id，還原時只取回目前試卷上、且草稿當時也在試卷上的題目。
- **即時事件**：`exam.window` 存成每份考卷的序號（教職員頁面據此重讀）；學生自己的一份另更新 `my_ends_at` 與狀態，狀態變成已結束時切到「作答時間已結束」。`activity.updated` 帶的 `my_window`／`my_ends_at`／`ended_reason` 也會套用。
- **作答監控**：監控頁的重讀改為 1 秒延遲、最長 3 秒、一次只發一個請求（期間有新事件就再讀一次），`monitor.away` 與 `exam.window` 也觸發。手機 App 的 `inactive`（下拉通知、來電橫幅）不算離開，只有 `paused`／`hidden`／`detached` 才算；Web 的視窗失焦仍算。
- **App 版本**：每個請求（含 Web）帶 `X-UniCou-App: <web|ios|android|macos|windows|linux>/<版本>+<build>`，版本取自套件資訊。更新提示見 22.79。商店網址：Google Play 由應用程式 id 得出，App Store 用 `APP_STORE_URL`（22.79），未設定時只請使用者更新。
- **通知設定**：新增「我的考卷補考開始」（`exam_makeup`）開關。
- **與設計不同之處**：
  1. 補考時段的開始以日期加時間、結束以長度（分鐘）輸入，而不是兩個時間點；長度上限 3 小時與 API 相同。
  2. 一次設定多位學生一律用 `windows:bulk`（會覆蓋他們原有的時段）；只選一位時用 `PUT` 並帶 `rev`。
- **後端修正**：學生視角的 `GET /activities/{aid}` 原本把 `exam.draw_groups`（含組名）一併給學生，與上面「只給教職員」不符；已改為學生視角移除 `draw_groups`（`api/test/routes/examDraw.test.ts` 補了斷言）。
- **測試**：`app/test/features/exam/exam_builder_test.dart`（抽題組驗證、停用儲存、送出內容、開放後鎖定）、`exam_windows_test.dart`（個別時段頁與對話框、名單錯誤、手機版、結束／公布／清除紀錄、投影隱藏、統計）、`exam_student_windows_test.dart`（自己的倒數與延長說明、作答時間已結束、待補考卡片、草稿只還原自己的題目、426 對話框 Web／App、手機 `inactive`、`exam.window` 狀態）、`exam_monitor_test.dart`（延遲重讀）、`account_settings_test.dart`（`exam_makeup`）。

### 22.33 教師帳號申請與審核（T-AUTH-01、S-AUTH-04、C-AUTH-10，A-07 恢復審核）

2026-11-26 曾改為「勾選我是教師即成為教師、學生可自行轉換」（移除 `teacher_status` 與後台審核）。2026-12-09 決定恢復審核，但**只審自行申請**；可信來源仍直接成為教師。依目前程式重新實作（Drizzle、學校 SSO、選課名單同步、帳號合併都在舊版之後），未還原舊 commit。

**決定**

- **資料用新表 `teacher_applications`（migration 0001_init.sql，見 8.3），不恢復 `users.teacher_status`**：需要保存學校、退回理由、審核者與時間，且退回後可再申請、要留下歷次紀錄；放在 `users` 只能留最後一次。每人同時最多一筆待審由部分唯一索引 `ux_teacher_apps_pending` 保證（並行重送也只會成功一筆）。migration 只建表，不改 `users`，**不會降級任何既有教師**。
- **申請中的帳號是完整可用的學生**（`role=student`），可加課、作答，不能開課。
- **申請不收集個人資料**（2026-12-14 使用者決定）：申請人只選學校，不再填單位／職稱與備註；審核者看到的是帳號本身的姓名與 Email、所選學校（以及共用帳號時的「學校信箱」標記）。migration 0001_init.sql 刪除 `unit_title`、`note` 兩欄，已存的內容一併清除。這個 migration 不是向後相容：舊版 Worker 仍會讀這兩欄（`GET /me` 等），要用 `npm run deploy`（先 migrate 立即 deploy），部署後不可把 Worker 回滾到 0142 之前的版本。
- **端點**：新增 `/me/teacher-application`（GET／POST／DELETE）。舊的 `POST /me/become-teacher` 已移除。
- **「註冊時勾我是教師」**：系統沒有註冊表單（帳號由 Google／Apple／學校帳號首次登入建立，回應 `created: true`）。App 在首次登入、同意條款（`POST /me/terms`）之後，若使用者勾了「我是教師」，就顯示申請表並呼叫同一個 `POST /me/teacher-application`；`requireAuth` 在未同意條款時回 403 `auth.errTermsRequired`，所以順序必須是先條款後申請。
- **審核單位**：申請選的學校（`school_id`）決定由誰審：該校的 school admin（與平台 admin）；`school_id: null`（學校不在清單）只由平台 admin 審。與申請人 `users.school_id` 無關。
- **核准不改帳號學校**（2026-12-09 使用者決定）：核准只把角色升為 teacher，不設定、也不覆寫申請人帳號的所屬學校（`users.school_id`）；帳號沒有學校的教師仍沒有學校，由本人在 App 設定或經校務 SSO／名單帶入。退回、撤回、自動關閉同樣不改學校。
- **立即生效**：核准時在同一個 D1 batch 把申請改為 approved 並把 `role` 由 student 改為 teacher。`middleware/auth.ts` 每個請求都從 D1 重讀 `role`（`loadAuthUser`，無快取），所以**下一個請求就能開課**，不需要換 token；**不 bump `token_version`**（那會讓使用者被登出）。申請人已是 teacher（其他來源先改了）時只結案，回應 `promoted: false`。

**狀態**

`pending` →（admin 核准）`approved`／（admin 退回，理由必填）`rejected`／（本人撤回）`withdrawn`。`closed_via` 記錄結案來源：`self`（本人撤回）、`admin`（審核，或 admin 改角色）、`sso`、`roster`、`merge`、`ban`、`delete`。退回、撤回後可再申請（新的一筆）；同時最多一筆 pending。

**可信來源與帳號異動**（皆寫稽核 `teacher_application.close`，`details {user_id, status, via}`）

| 來源 | 角色 | 待審申請 |
|---|---|---|
| 學校帳號登入，宣告帶教師身分（`services/accounts/auth.ts` `applySchoolProfile`；新建帳號直接 teacher，沒有申請可關） | student → teacher | approved，`sso` |
| 校方選課名單同步列為授課教師（`services/schools/rosterSync.ts` `ensureStaffAccount`） | student／global ta → teacher | approved，`roster` |
| admin `PATCH /admin/users/{uid}` 設 `role` | 依設定 | 設 teacher → approved；設 ta／admin → withdrawn（皆 `admin`）；設 student 不動 |
| admin 停權（`is_banned: true`）或停用（`is_active: false`） | 不變 | withdrawn，`ban` |
| 本人刪除帳號 | — | withdrawn，`delete` |
| 帳號合併（UniAuth `account.merged` 事件） | 任一方是 teacher 且目前帳號是 student 或 global ta → teacher（目前帳號是 admin 時不動；稽核 `account.merge` `details.became_teacher`）。目前帳號是為這次合併新建、尚未登入過時，另依 22.40.6 帶入 admin 或 global ta | 合併後是 teacher：兩邊待審都 approved（`merge`）；否則兩邊都待審時保留目前帳號的、另一筆 withdrawn（`merge`）；只有被併入的一方待審時移到目前帳號、仍待審；歷次紀錄都移到目前帳號 |
| 刪除學校 | — | 該校申請的 `school_id` 改 NULL，改由平台 admin 審 |

老師以加課碼加入他人課程的行為不變。2026-12-23 起平台與學校管理員也可以，身分同樣是學生；只有全域 `ta` 帳號不行。

**資料保存**（2026-12-09 使用者決定：無用紀錄只保存半年）

- **申請紀錄**（`teacher_applications`）：已結案的申請——`approved`、`rejected`、`withdrawn`，不論是審核、本人撤回或自動結案（`sso`／`roster`／`admin`／`merge`／`ban`／`delete`）——自結案時間（`reviewed_at`；缺時以 `updated_at`）滿 `TEACHER_APPLICATION_RETENTION`（183 天）後刪除整列（含退回理由）。`pending` 一律保留，不論送出多久。
- **做法**：每日清理（cron `0 19 * * *`，`jobs/cleanup.ts`）以 `purgeBefore` 每輪最多刪 `CRON_BATCH_LIMIT`（200）筆，超過的由同一次執行的下一輪處理（`backlog`，`cleanupUntilDone` 最多 24 輪），與其他到期清理相同。
- **刪除後**：`GET /me` 的 `teacher_application` 回 `{status: "none", application: null}`（若該筆是最近一筆）；被退回的人超過半年就看不到退回理由，可以直接重新申請；後台教師審核頁也不再列出。已核准者的角色不受影響（teacher 照舊）。
- **稽核紀錄分工**：審核決定本身保存在稽核（`audit_events`：`teacher_application.submit`／`.withdraw`／`.approve`／`.reject`／`.close`，`details` 有 `user_id`、`school_id`、`promoted` 或結案來源，不含退回理由文字），依 `AUDIT_RETENTION_DAYS`（365 天）另行刪除。所以半年後仍可在稽核頁（平台 admin）查到「誰在何時核准／退回了誰」，但查不到申請內容與理由。

**API 契約**

申請物件 `TeacherApplication`（本人看到的形狀）：

```jsonc
{
  "id": "0193…",
  "school": { "id": "0193…", "name": "示範大學" }, // null = 未選學校（平台審核）
  "status": "pending", // pending | approved | rejected | withdrawn
  "reject_reason": null, // status=rejected 時必有
  "closed_via": null, // self | admin | sso | roster | merge | ban | delete；pending 時 null
  "created_at": 1765238400000,
  "reviewed_at": null, // 結案時間（核准／退回／撤回／自動關閉）
  "updated_at": 1765238400000
}
```

- `GET /me`（以及所有回傳帳號 JSON 的端點：`PATCH /me`、`POST /me/terms`、登入回應等）多一個 `teacher_application: { status, application }`；`GET /me/teacher-application` 回同一個物件。
  - `status`：`none`（從未申請、最近一筆是撤回，或最近一筆已核准但帳號現在不是 teacher——例如 admin 改回 student）／`pending`／`approved`／`rejected`，由**最近一筆**與目前角色決定；App 以 `status` 判斷：`none`／`rejected` 的 student 可以申請；`application` 是最近一筆（含 withdrawn），從未申請為 `null`。
  - 退回時 `application.reject_reason` 是給申請人看的理由。
- `POST /me/teacher-application` body：
  - `school_id`：**必須出現**，學校 id（`GET /schools` 的清單）或 `null`（不在清單）；不存在的學校 400 `fields.school_id = schools.validation.unknown`。
  - 其他欄位一律不收：舊版 App 仍會送的 `unit_title`、`note` 照常接受但直接忽略，不儲存也不回傳（schema 不是 strict）。
  - 回 **201** `{status: "pending", application}`。錯誤：teacher 409 `users.errAlreadyTeacher`；已有待審 409 `users.errTeacherApplicationPending`；global ta／admin 403 `common.errForbidden`；格式 400 `common.errValidation`（zod 預設訊息）。限流 30/min 與每人每日 10 次（`TEACHER_APPLY_LIMIT`）。稽核 `teacher_application.submit`。
- `DELETE /me/teacher-application`：撤回待審申請，回 200 `{status: "none", application: {… status: "withdrawn", closed_via: "self"}}`；沒有待審 404 `common.errNotFound`。稽核 `teacher_application.withdraw`。「修改」＝撤回後重新送出（退回後則直接再送）。
- `PATCH /me` `notify_prefs.teacher_application`（boolean，預設 true）：審核結果推播開關。
- `GET /admin/teacher-applications`：查詢參數 `status`（預設 `pending`｜`approved`｜`rejected`｜`withdrawn`｜`all`）、`school_id`（平台 admin 限定某校；school admin 指定別校 403 `admin.errForbiddenTarget`）、`no_school=true`（只看未選學校者，僅平台 admin，school admin 403 `admin.errForbiddenTarget`）、`q`（申請人 email／姓名包含）、`cursor`、`limit`。新到舊排序。school admin 一律只看到 `school_id` 是自己學校的申請；沒有學校的 school admin 403 `admin.errNoSchool`（同其他 /admin）。回應 `{results, next_cursor}`，每筆是 `TeacherApplication` 加上：

```jsonc
{
  "user": {
    "id": "…",
    "email": "…",
    "display_name": "…",
    "role": "student",
    "school": { "id": "…", "name": "…" } // 申請人目前的資料；可為 null
  },
  "reviewed_by": { "id": "…", "display_name": "…" } // null = 尚未審核或自動關閉
}
```

- `POST /admin/teacher-applications/{appId}/approve`（無 body）：回上述 admin 物件加 `promoted`（boolean：這次是否把 student 改成 teacher）。`POST …/reject` body `{reason}`（trim 後 1–500 字，必填）：回 admin 物件。兩者都要近期登入（401 `auth.errRecentSignInRequired`）、限流 30/min（`admin-users`，與 `PATCH /admin/users` 共用）；不是 pending 409 `admin.errApplicationClosed`（`extra.status` 為目前狀態）；不存在、或 school admin 處理別校（含未選學校）的申請 404。稽核 `teacher_application.approve`（`details {user_id, school_id, promoted}`）／`.reject`（`details {user_id, school_id}`，不含理由文字），在狀態確定改變後才寫（搶輸的一方不留紀錄）。
- `GET /admin/overview` 多一個頂層 `pending_teachers`：待審數；school admin 只算申請自己學校的。

**推播**：核准或退回後，若申請人 `notify_prefs.teacher_application` 未關閉，直接投遞一則 `deliver`（`event: teacher_application`，無 `course_id`，`status: approved|rejected`，去重鍵 `push:teacher_application:<appId>:<status>:<uid>`）。通知標題「UniCou」，內文只說通過（可以建立課程）／未通過（請到「帳號」查看原因），**不含理由**；`data = {v: "1", type: "teacher_application", application_id, status, route: "/me"}`。可信來源自動關閉不推播。不寄信（系統目前不寄信）。

**種子**：`api/scripts/seed-local.mjs` 恢復 `pending@unicou.test`（學生，帶一筆申請「示範大學」的待審申請，可由 `school@unicou.test` 或 `admin@unicou.test` 審核）。

**前端（已實作，2026-12-09）**

App：

1. 帳號模型（`SignedIn.teacherApplication`，`core/auth/teacher_application.dart`）讀 `GET /me` 的 `teacher_application`，缺欄位視為 `none`；`NotifyPrefs.teacherApplication` 對應 `notify_prefs.teacher_application`，帳號 › 推播通知的「教師申請結果」開關只對學生顯示。
2. 首次登入：登入回應為 201（新帳號）、角色是 student 且從未申請時，`SessionService` 在條款同意之後標記 `welcome`，首頁開啟時顯示一次歡迎頁（22.109），選「我是教師」並確認兩次後送出申請，可選學生略過。網頁版學校帳號登入走 callback 設 cookie、不經過登入回應，不會詢問（之後在設定申請；學校帳號帶教師身分者本來就直接是教師）。
3. 帳號 › 個人資料的「申請教師帳號」（`features/auth/teacher_application.dart`）：`none`／撤回後顯示申請入口；`pending` 顯示送出時間、學校與「撤回申請」（確認後 `DELETE`）；`rejected` 顯示退回理由與審核時間、「修改後重新申請」（表單預填上一筆）；teacher 不顯示。首頁與帳號選單在 `pending`／`rejected` 顯示提示卡，點擊開個人資料。
4. 推播 `type: teacher_application` 的 `route: /me` 可開啟（`pushRoute` 接受 `/me` 與 `/me/<section>`）；收到（前景）或點開時重新讀 `GET /me`；App 回前景時若有待審申請也重新讀。角色改變時重新讀課程列表與首頁，核准後立即出現「建立課程」。
5. 錯誤碼訊息使用既有 ARB（`err_users_errAlreadyTeacher` 等）；新字串中英雙語；窄螢幕與寬螢幕（帳號頁左右兩欄）皆可用。

後台（`docs/04-admin.md` §4.5）：`/teachers/` 教師審核頁（狀態篩選預設待審、平台 admin 可篩學校與「未選學校」、搜尋、游標分頁；核准確認、退回必填理由 1–500 字；已結案顯示結果、結案方式、審核者、時間與理由；409 `admin.errApplicationClosed` 提示並重新整理）；導覽列「教師審核」旁顯示待審數；總覽多「待審教師申請」卡（可點）與「前往審核」待辦；`admin/src/lib/errors.ts` 加 `admin.errApplicationClosed`、`users.errAlreadyTeacher`。

**測試**：`api/test/routes/teacherApplications.test.ts`（送出與 `GET /me` 狀態、審核中仍是學生不能開課、重複申請 409、欄位驗證與未知學校、teacher 409／ta 與 admin 403、撤回後再申請、退回需理由且申請人看得到、退回後再申請、核准後同一個 token 立即可開課與推播內容、推播可關閉、已是教師時只結案、school admin 只看與處理自己學校（跨校 404、`no_school` 與指定別校 403）、總覽待審數、近期登入、刪除學校後改由平台審、學校帳號登入帶教師身分關閉申請、學生身分登入不關閉、名單同步、admin 改角色與停權、刪除帳號、帳號合併三種情況）；授權矩陣新增 6 列（含 school admin 矩陣）。

### 22.34 整門課複製到新學期（migration 0001_init.sql）

`POST /courses/{cid}/copy`，`Idempotency-Key` 必填，body `{title, semester?, description?}`（省略 `description` 則沿用原課程）。僅主授教師（`courses.owner_id`；共同教師 403 `courses.errPrimaryOnly`），且帳號為 teacher；原課程可為封存。原課程屬另一所學校（`courses.school_id` 與操作者不同）回 403 `courses.errCrossSchool`。限流 60/min。

- **帶走**：說明、對學生可見、歷程開關、節次表、系所、私訊開關；資料夾；所有未刪除的活動（含題目、選項、互評指標、標籤、考卷設定；`draft` 維持 `draft`，其餘為 `ready`）；作業（一律草稿、無截止時間，含附件）；平時成績加權；學習預警規則。
- **不帶**：任何成員（含助教、共同教師）、分組、作答、成績、出缺席、公告、討論、加入碼（產生新的）、每週上課時間與點名排程、依日期自動建立的資料夾（其中的活動在新課程為未分類）、SEB／Take a Test／瀏覽器檢查設定（回應 `seb_not_copied` 為需重新設定的活動數）。
- **檔案**：複製成新課程自己的 R2 物件與 `files` 列，刪除舊課程不影響。來源物件遺失者略過並計入 `files_missing`。
- **不會出現半套課程**：新課程的所有列在單一 D1 batch 寫入。檔案先複製（`pending`、尚無課程），每個請求最多 `COPY_MEDIA_FILES_MAX`（100）個／`COPY_MEDIA_BYTES_MAX`（200 MB），避免超過 Workers 子請求上限；未完成回 **202** `{status: "copying", files_done, files_total}`，用戶端以**相同 key 與 body** 再送一次直到 201。進度存 `course_copies`（保留 `IDEMPOTENCY_TTL`）；中途放棄的檔案由每日的上傳清理刪除。App 依帳號與課程把未完成的 key 與 body 存在本機，重新整理後顯示為「中斷」並以同一把 key 續傳；完成、被拒或放棄即清掉，超過 24 小時（`IDEMPOTENCY_TTL`）丟棄。
- **回應**：201（重送已完成的請求為 200）`{status: "done", course, copied: {folders, activities, assignments, files, files_missing}, seb_not_copied}`，`course` 同 `GET /courses/{cid}`（owner 視角）。同一 key 換內容 422 `common.errIdempotencyMismatch`。
- 順帶修正：`copy-activities` 不再複製快速提問的 `idem_key`（原作者複製自己的快速提問會撞唯一索引）。

**測試**：`api/test/routes/courseCopy.test.ts`、授權矩陣。

### 22.35 題目健檢（item analysis）

`GET /activities/{aid}/item-analysis`：教職員（owner、助教，同考卷統計）；任何活動種類；只算已結束的目前這輪（409 `live.errStillOpen`／`live.errSettling`／`live.errNotClosed`）。依 `stats_rev` 做 edge cache。只回彙總數字，不含使用者 id、姓名或文字答案，匿名活動亦可用。不計公開遊玩訪客。不需 migration。程式：`services/stats/itemAnalysis.ts`。

- **分母**：考卷為有抽到該題且已交卷者（空白算錯，與考卷統計的 `correct_rate` 相同）；其他活動為回答該題者（分組作答每組算一份）。
- **可計分**：有正解的選擇題、有文字正解的問答題；其餘 `status: "not_scored"`（仍給選項分布）。
- **鑑別度**：高低分組差 `D = p(高) − p(低)`，高低分組各 27%，依**其他題**的答對比例排序（避免本題灌高自己的 D）；組界同分者平分名額。選這個而非點二系列相關，是因為同一組分法可直接呈現各選項的高／低分組選擇率。
- **資料不足**：少於 10 人 `status: "insufficient_data"`，所有比率與人數分布為 null。鑑別度另需至少 20 人、每份至少 4 題可計分、其他題分數有差異，否則 null 並附 `discrimination_unavailable`（`too_few_respondents`｜`too_few_items`｜`no_spread`；未計分題兩者皆 null）。
- **旗標**（題）：`too_hard`（答對率 < 0.3）、`too_easy`（> 0.9）、`negative_discrimination`（D < 0）、`low_discrimination`（0 ≤ D < 0.2，且非太易／太難）、`unused_distractor`（有錯誤選項選擇率 < 5%）、`possible_miskey`（高分組選某錯誤選項多於正解；複選題另需超過半數高分組選它）。（選項）：`unused_distractor`、`attracts_strong`（高分組比低分組多 ≥ 0.1）、`possible_miskey`。

回應：

```jsonc
{
  "activity_id": "…", "run_no": 1, "kind": "exam", "respondent_count": 20,
  "thresholds": { "min_respondents": 10, "min_respondents_discrimination": 20, "min_items_discrimination": 4 },
  "items": [{
    "item_id": "…", "sort": 0, "type": "single", "prompt": "…",
    "status": "ok", // ok | insufficient_data | not_scored
    "respondent_count": 20, "answered_count": 20, "blank_count": 0, "other_count": 0,
    "correct_count": 10, "correct_rate": 0.5,
    "discrimination": 1, "discrimination_unavailable": null, "group_size": 5,
    "options": [{ "option_id": "…", "label": "A", "is_correct": true, "count": 10, "share": 0.5, "upper_share": 1, "lower_share": 0, "flags": [] }],
    "flags": ["unused_distractor"]
  }]
}
```

**測試**：`api/test/services/itemAnalysis.test.ts`（公式與旗標）、`api/test/routes/itemAnalysis.test.ts`（實際作答與結算、與考卷統計一致、權限）、授權矩陣。

### 22.36 邀請效期與續期（修訂 6.7；不需 migration）

寒假匯入的名單要能撐到開學。`INVITE_TTL` 90 天，`local` 與 `uniauth` 兩種模式都適用；任何續期都只延後、不提前。

- **UniAuth 同步**（`AUTH_BACKEND=uniauth`）：`createInvite` 帶 `expiresAt`；續期一律先呼叫 `extendInvites`（每次最多 500 筆），UniCou 只寫入 UniAuth 回覆的日期，所以 UniAuth 不會比 UniCou 先刪。UniAuth 不認得的 id 不續期。部署順序：UniAuth 先。
- **刪除前先問 UniAuth**：使用者可能已在 UniAuth 認領（重設密碼、確認 Email）但還沒打開過 UniCou。清理工作刪除前以 `extendInvites`（`expiresAt` 帶現在時間，不會延長任何人）查詢，列在 `activated` 的改為已啟用、清掉到期日；呼叫失敗則本次不刪任何邀請。
- **自動續期**：每日清理工作在刪除到期邀請**之前**執行。待啟用成員所屬課程（未刪除、未封存）在 `INVITE_ACTIVITY_WINDOW`（14 天）內開過活動或點名，且距上次續期已滿 `INVITE_RENEW_EVERY`（7 天），就續到現在＋90 天。每次最多 2000 筆。不掛在開活動／點名的請求上。
- **手動續期**（教職員，封存課程不可）：`POST /courses/{cid}/invites/renew`（全部）、`POST /courses/{cid}/members/{uid}/invite/renew`（單一；已認領或沒有期限者 409 `roster.errInviteNotPending`）。回 `{renewed, activated, not_renewed, invite_expires_at}`。
- **可見性**：`GET /courses/{cid}/members` 每列 `invite_expires_at`（已認領為 null），外層 `invites: {pending, expiring_soon, earliest_expires_at, warning_days: 14}`（全課程，不受分頁影響）。到期提醒：UniCou 沒有站內通知匣，`GET /courses/{cid}/badges` 對教職員回 `invites_expiring`（上限 100，學生為 null）。

**測試**：`api/test/routes/invites.test.ts`、授權矩陣。

### 22.37 加課碼與重複身分（migration 0001_init.sql）

學生用個人信箱自行加課，名單上又有以學校信箱建立的待啟用邀請時，同一人會有兩個帳號。以下 `local`、`uniauth` 兩種模式都適用（合併連結除外）。

- **加課帶學號**：`POST /courses/join {code, student_no?}`。未帶時用個人檔案的預設學號。相容舊版 App：只有 `JOIN_STUDENT_NO_MIN_APP_VERSION` 有設定、請求的 `X-UniCou-App` 版本不低於它、且帳號是學生時，缺學號才回 400（`fields.student_no = courses.validation.studentNoRequired`）；預設空字串＝不強制。
- **命中未認領邀請**（同課程、學號相同不分大小寫、尚未到期）：409 `courses.errClaimInvitation`，不建立成員，只回 `email_domain`（不回信箱），並計入加課碼失敗限流，避免拿學號探名單。學生登出後以學校信箱登入即認領。
- **學號已被已啟用成員使用**：照舊以空學號加入，想用的學號記在成員列的 `student_no_taken`，教職員在名單上看得到（22.69）；個人預設學號原本是空的才存入輸入值（不覆蓋已有的），供下面比對。
- **疑似重複**（僅教職員的 `GET /courses/{cid}/members?role=student`）：每列 `duplicates: [{user_id, display_name, email, activated, reason}]`；`reason` 為 `student_no`（學號相同）或 `name`（同姓名且至少一方沒有學號）。比對全課程。
- **合併**：一律由學生本人在 UniAuth 帳號中心進行，UniCou 不提供合併。`GET /config` 的 `account_center_url`（`ACCOUNT_CENTER_URL`，僅 `uniauth` 模式）供 App 連結。兩帳號在同一門課也能合併，規則見 22.40。
- **合併被拒**：UniCou 回覆 `ackMerge(ok:false)` 的原因寫入 `merge_refusals`（保留 90 天，成功合併即清除），名單每列 `merge_refused: {reason, at} | null`。UniAuth 自己擋下的（跨產品、逾時）UniCou 收不到。

**測試**：`api/test/routes/duplicates.test.ts`。

### 22.38 UniAuth 帳號入口（`AUTH_BACKEND=uniauth`；不需 migration）

帳號屬於 UniAuth，UniCou 的使用者列只是鏡像（沒有密碼、沒有登入方式）。`local` 模式完全不變。

- **`GET /config`**：`account_center_url`（`ACCOUNT_CENTER_URL`，例 `https://cycleuni.com/account/`）、`register_url`（`…/account/register`）、`password_reset_url`（`…/account/forgot-password`）。後兩者由前者推導（結尾斜線不拘）。`local` 模式或未設定時三者皆為空字串。`signup_enabled` ＝ `register_url` 非空。
- **註冊與忘記密碼**：一律在 UniAuth 的託管頁完成，UniCou 不提供對應 API。登入頁（App／Web）有 `register_url` 時顯示「建立 CycleUni 帳號」，Email／密碼表單內有 `password_reset_url` 時顯示「忘記密碼？」，以外部瀏覽器開啟（只允許 https）。管理後台登入頁只顯示「忘記密碼？」。託管頁目前沒有「返回 UniCou」：使用者完成後自行回到 UniCou 用 Email 與密碼登入（頁面上有說明）。
- **本地帳號管理停用**：`DELETE /me` 回 409 `auth.errManagedByAccountCenter`（在近期登入檢查之前）。連結／解除連結登入方式與帳號合併的 API 已移除，兩種模式皆回 404，身分管理一律在帳號中心。App 的「登入與安全」改為帳號中心連結（管理、刪除帳號）。在 UniAuth 刪除帳號後由 `account.deleted` 事件匿名化 UniCou 資料。
- **仍由 UniCou 處理**：`POST /auth/logout-all`（撤銷的是 UniCou 自己的工作階段）。工作階段查核、重新驗證身分與通行密鑰見 22.39。

**測試**：`api/test/routes/uniauthAccount.test.ts`、`api/test/routes/uniauthInviteExpiry.test.ts`、`app/test/features/auth/uniauth_account_test.dart`。

### 22.39 UniAuth 切換收尾（`AUTH_BACKEND=uniauth`；migration 0001_init.sql）

除了刪除帳號後的課程處置與指派教師（依資料判斷），以下行為只在 `uniauth` 模式；`local` 不變。RPC 契約見 UniAuth `docs/02-rpc-api.md`。

- **UniAuth 錯誤碼對應**（`unwrapAuth`）：UniCou 有的代碼照傳；`auth.errIdTokenInvalid` → `auth.errInvalidCredentials`、`auth.errInvalidCode` → `auth.errSignInCodeInvalid`、`auth.errAccountRestricted`（UniAuth 制裁中，`extra` 照帶）→ 403 `auth.errAccountDisabled`、`auth.errEmailUnverified` → `auth.errEmailNotVerified`、`auth.errStaffPasswordSignIn`（CycleUni 員工已有其他登入方式卻用密碼）→ `auth.errSecondFactorRequired`、`auth.errStaffPasskeyRequired`（員工移除最後一種密碼以外的登入方式）→ `auth.errPasskeyLast`；其餘不認得的代碼 → 503 `common.errUnavailable`。
- **登入方式的證據**：UniAuth 以 `ctx.amr`（`pwd`／`google`／`apple`／`sso`／`passkey`）說明登入方式，不帶 `passkeyAt`；`amr` 有 `pwd` 以外的方式時，UniCou 以 `ctx.authTime` 記兩步驟驗證的時間（不會晚於實際時間，只可能提早失效）。App 的學校登入經交接碼換 session，時間記在 `sso_handoffs.proven_at`（migration 0016）。

- **Email 必須已確認**：UniAuth 允許未確認的帳號登入，任何人都能先用別人的信箱註冊。UniCou 在建立或認領鏡像列之前拒絕 `emailVerified=false`（403 `auth.errEmailNotVerified`）：登入、Google／Apple、換綁、重新驗證、授權碼交換。
- **refresh 查核**：每次輪替呼叫 `checkSession`（逾時 5 秒）。`locked`、`deleted`、`not_found`、`emailVerified=false`、`tokenVersion` 與該 session 開始時不同（改密碼、重設密碼、信箱主人確認接管）→ 撤銷整個 refresh family（稽核 `auth.refresh_uniauth_revoked`）。`deleted` 而且 UniAuth 明說是本人刪除（`deletion: 'account'`）時，另外執行與 `account.deleted` 事件相同的刪除（事件遺失時的補救，`services/accounts/uniauthDeletion.ts`）；刪除失敗回 503、不撤銷，下次 refresh 再試。`deletion` 是 `'merged'`（已併入另一個帳號，資料屬於留下的帳號）、沒有這個欄位（舊版 UniAuth）或不認得的值時只撤銷。版本記在 `refresh_tokens.auth_token_version`（每個 session 各自記，不是使用者列）。學校 SSO 帳號 UniAuth 不認得且從未記錄版本者照常。查核成功時順便更新鏡像的姓名、Email、語言、使用者名稱（UniAuth 的語言多一個 `zh-HK`，UniCou 沒有港式中文，鏡像存成 `zh-TW`，見 `lib/uniauth.ts` 的 `localeHere`；登入、`PATCH /me` 同樣處理）；`consentsOutdated` 時刪掉本地同意紀錄。
- **UniAuth 答得慢**（資料庫剛從休眠醒來時多等 1 秒以上）：自己的讀取完成後最多再等 `UNIAUTH_REFRESH_WAIT`（0.2 秒）。還沒有答案，而且上次成功查核在下一項的寬限時數內，就先輪替；答案在回應送出後處理（`confirmLate`）：要撤銷就撤銷整個 family，剛發出的權杖下一個請求就失效；沒問題則更新 `auth_checked_at`，姓名等變更寫進鏡像。沒有得到答案時不更新查核時間，所以連續答不出來仍受寬限時數限制。沒查核過或超過寬限時數的 session 一律等到有答案。
- **UniAuth 連不上**：fail-open，自 `auth_checked_at`（上次成功查核）起 `UNIAUTH_CHECK_GRACE_HOURS`（預設 6）內照常輪替；超過回 503 `common.errUnavailable`，不發新權杖但也不撤銷 session，UniAuth 恢復後同一個 refresh token 照常輪替（放了一夜的分頁剛好在故障時醒來，不會被登出）。
- **重新驗證身分**：`POST /auth/reauth` 改由 UniAuth `reauthProof` 驗證（請求格式不變），成功後以密碼確認的新 session 沿用原本的兩步驟驗證紀錄與時間，以 Google／Apple 確認則重新記錄。`GET /me/identities` 回 UniAuth 的登入方式（`getAuthState`），格式不變。開啟「一定要通行密鑰」的帳號回 403 `auth.errSecondFactorRequired`。沒有 CycleUni 密碼、但學校帳號的密碼可由 UniAuth 查驗的人（UniAuth `docs/18`），`GET /me/identities` 多回 `school_password: {email}`，確認身分的對話框以同一個密碼欄位（標為「學校密碼」，上方是學校帳號的 Email）收學校密碼，送出的格式與密碼相同（`provider: "sso"`）；學校沒回應回 503 `auth.errSchoolUnreachable`，次數太多回 429 `common.errThrottled`。學校在自己頁面登入的人沒有這個欄位，經 CycleUni 的頁面確認。App 本來就沒有變更密碼的畫面（在帳號中心做）。
- **網頁版的「確認身分」**（`reauth_dialog.dart`）：按鈕與登入頁是同一個元件（`ProviderSignInButtons`）。按下後在**另一個小視窗**開 CycleUni 登入頁（`prompt=login`，PKCE），原頁面與等待中的操作不動。小視窗回到 `/login?code&state`（`state` 以 `app.window.` 開頭）時，`main` 不啟動 App，只用 `BroadcastChannel` 把代碼交回原頁並關閉；COOP 會切斷 `window.opener`，也因此無法得知使用者直接關掉視窗，所以對話框全程可操作。原頁以 `{provider: "account_center", code, code_verifier, redirect_uri}` 呼叫 `POST /auth/reauth`；伺服器向 UniAuth 兌換後，必須是同一個帳號，且 `ctx.authTime` 在 `POLICY.REAUTH_CODE_MAX_AGE`（5 分鐘）內。CycleUni 登入頁也能輸入密碼，所以兩步驟驗證只依 `ctx.amr` 認定。`/auth/rebind` 不接受這種證明。密碼仍可直接在對話框輸入。
- **授權碼登入**：`POST /auth/uniauth/exchange {code, code_verifier, redirect_uri, client, device_label?}`，回應同登入（新帳號 201）；`local` 模式 404；授權碼無效 400 `auth.errSignInCodeInvalid`。管理後台登入頁的「用 CycleUni 帳號登入」走 `<account_center_url>authorize`（PKCE、`prompt=login`）再呼叫它。
- **登入後回來的網址**：App、管理後台與 MCP 共用 `https://<站台>/auth/callback`（`api/src/lib/signInCallback.ts`，在 `run_worker_first`），UniAuth 只需要登記這一個。發起登入的一方在 `state` 前面加上自己的名字，這個入口依名字轉（302）到寫死的位置：`app.` → `/login`、`admin.` → `/admin/login/`、`mcp.` → `/mcp/callback`；只帶 `code`、`error`、`state`。認不得的 `state` 轉到 `/login`，不帶登入碼。它不保存也不驗證任何東西：PKCE 與 `state` 的比對仍由發起的一方做，換碼時的 `redirect_uri` 就是這個共用網址。新增登入來源時只改這裡，不用改 UniAuth。舊版網頁仍會用原本三個網址，等它們不再使用才從 UniAuth 移除。熱重載開發（8080、4321）沒有這個入口，要測 CycleUni 登入請用 `npm start`（8787），並在本機 UniAuth 登記 `http://localhost:8787/auth/callback`。
- **在 App 內新增通行密鑰、用通行密鑰確認身分**：帳號頁安全區的「新增通行密鑰」在裝置做得到時就地完成（`/me/passkeys/register/options|verify`，需最近登入），確認身分的對話框對「有通行密鑰且裝置能用」的帳號多一顆「使用通行密鑰」（`POST /auth/reauth/passkey/options` → `POST /auth/reauth {provider: "passkey"}`）；`uniauth` 模式由 UniAuth `passkeyRegistrationOptions`／`verifyPasskeyRegistration`／`passkeyLoginOptions`／`reauthProof {type: "passkey"}` 處理，`local` 模式用本地通行密鑰（確認身分後新的工作階段同時通過兩步驟驗證）。「做得到」＝網頁：瀏覽器支援 WebAuthn 的 JSON 輔助函式，`uniauth` 模式還要 `getClientCapabilities().relatedOrigins`；iOS 16 以上、Android 9 以上，且只有 `uniauth` 模式；桌面 App 沒有。origin：瀏覽器用 `Origin` 標頭；App 沒有這個標頭，Android 用簽章內容裡的 `android:apk-key-hash:…`，iOS 是帳號中心的來源，允不允許都由 UniAuth 決定。失敗（例如 Android 的簽章指紋還沒登記，UniAuth `docs/04` §10.2）用文字說明（`client.errPasskeyUnavailable`／`client.errPasskeyExists`），新增改到帳號中心、確認身分改用其他方式；使用者自己關掉不顯示任何訊息。原生端是同一段 `PasskeySignIn`（`available`／`create`／`use`），網頁是 `app/lib/shared/auth/passkeys_web.dart`。
- **App 的通行密鑰登入（iOS／Android）**：沒有專用按鈕，由系統提供。登入頁開啟時 App 取得 challenge（`POST /auth/passkey/options`）交給系統：iOS 16 以上在 Email 欄位的鍵盤上方建議（欄位標為 username；按「CycleUni 帳號登入」展開表單時游標直接進欄位），Android 9 以上在裝置有通行密鑰時跳出系統視窗，每次開啟登入頁最多一次。選了就送 `POST /auth/passkey {challenge_id, response, client: "native", device_label?}`，回應同登入（新帳號 201）；`local` 模式 404。開啟兩步驟驗證的帳號也能直接登入，並算管理員第二道驗證。UniAuth 的 `signInWithPasskey` 做全部驗證；UniCou 只在 `clientDataJSON.origin` 是 `android:apk-key-hash:…` 時把它當 `origin` 轉送，允不允許由 UniAuth 決定。沒有通行密鑰、使用者關掉、系統太舊或任何取得失敗都不顯示訊息，其他登入方式照常。原生端是自己的小程式（`AppDelegate.swift`／`PasskeySignIn.kt` 的 `PasskeySignIn`、`app/lib/shared/auth/passkey_offer.dart`），沒有用套件。要先完成的設定見 `app/README.md`「通行密鑰」。
- **顯示 CycleUni 登入狀態（FedCM，僅網頁）**：登入頁開啟時請瀏覽器顯示目前在 cycleuni.com 登入的帳號，按一下就登入，不離開頁面。UniAuth 是身分提供者（UniAuth `docs/02-rpc-api.md` §4.5），回傳的就是授權碼，走同一個 `POST /auth/uniauth/exchange`。只是多一種選擇：Chrome／Edge 132 以上才有；瀏覽器不支援、沒有人登入、使用者關掉或任何失敗都不顯示錯誤，原本的按鈕（轉址）照常可用。`mediation: required`：一定要使用者按下，登出後不會自動登入。按了別的登入方式或離開頁面就收掉視窗。CSP `connect-src` 由 `ACCOUNT_CENTER_URL` 的來源決定（`app/tool/gen_headers.dart`）。
- **管理員兩步驟驗證**（修訂 22.16）：`ADMIN_PASSKEY_REQUIRED="1"` 時，session 必須來自密碼以外的登入（通行密鑰、Google、Apple、學校；`exchangeCode`、`signInWithIdToken`、`rebind` 的 `ctx.amr` 有 `pwd` 以外的方式，12 小時內；2026-12-22 使用者決定），token 輪替後仍算。只用密碼或超過 12 小時回 403 `auth.errSecondFactorRequired`＋`via: "account_center"`，後台導向登入頁並說明；`"0"` 時不要求。UniCou 本地 passkey 不看，`/me/second-factor/*` 回 409 `auth.errManagedByAccountCenter`；`/me/passkeys*` 轉給 UniAuth。上線順序與緊急解除見 `runbook-launch.md` §10。
- **姓名與語言以 UniAuth 為準**：`PATCH /me` 的 `locale` 先呼叫 UniAuth 的 `setLocale`，成功才以回傳值寫入鏡像（UniAuth 的 zh-HK 存成 zh-TW）；`display_name` 只能在帳號中心修改，送來新的名字回 409 `auth.errManagedByAccountCenter`，送來原本的名字視為沒改、其餘欄位照常儲存。UniAuth 不認得的帳號（`checkSession` 回 not_found、`setLocale` 回 errNotFound）兩者都只改本地。其他個人設定仍屬 UniCou。`username` 同樣以 UniAuth 為準，但**第一次可以在 UniCou 輸入**：帳號還沒有使用者名稱時，`PATCH /me` 的 `username` 轉給 UniAuth 的 `setInitialUsername`（格式、保留字、重複由它檢查，錯誤 `users.errUsernameTaken`／`users.errUsernameReserved` 原樣傳回），成功後以它回傳的值寫入鏡像；已經有了就只能在帳號中心改或清除，`PATCH /me` 送來不同的值回 409 `auth.errManagedByAccountCenter`（UniAuth 那邊已有、鏡像還沒同步時回 `common.errConflict`，同樣讀作此錯誤）。App 的個人資料頁：沒有時可輸入並儲存，有了之後唯讀並附帳號中心連結。本地另一個帳號已佔用同名時，鏡像保留舊值、不擋登入。
- **頭像以 UniAuth 為準**：`users.avatar_url` 與 `users.avatar_visibility`（migration 0031）是 UniAuth `picture`、`avatarVisibility` 的鏡像，登入、token 輪替與按需同步時更新。誰看得到只在帳號中心設定：`self`（本人）｜`friends`（本人與已接受的好友；邀請還沒接受不算）｜`everyone`（任何人，含未登入）。改了之後 UniAuth 送 `profile.changed`，UniCou 隨即重讀這個人的資料；問不到 UniAuth 時由佇列重試。UniAuth 還沒有這個設定的版本只給 `avatarUrl`，當成 `everyone`。`GET /me` 一律回傳本人的 `avatar_url`，好友清單與個人頁依檢視者決定，看不到時為 `null`；App 在右上角帳號按鈕、帳號頁、課表的好友列、好友面板與個人頁顯示，沒有、載入中或載入失敗時顯示名字的第一個字，帳號頁則顯示人形圖示（`PersonPhoto`）。好友看到的是對方上次同步時的頭像。圖片由裝置直接向 `*.googleusercontent.com` 或 `assets.unibooks.app`（從 UniBooks 移轉的帳號）讀取，不經 UniCou；網頁版有設 `ACCOUNT_CENTER_URL` 時，CSP 的 `img-src` 與 `connect-src` 才放行這兩個來源。名單、討論區等課程頁面不顯示頭像。
- **按需同步**：姓名、頭像、Email、語言、使用者名稱在帳號中心改了之後，原本要等下次登入或 token 輪替（網頁最久 15 分鐘）才進來。App 開啟帳號頁時呼叫 `POST /me/sync`（每分鐘最多一次；API 端 10 次／分鐘），伺服器向 UniAuth 做一次 `checkSession`，用同一個鏡像函式寫回並回傳最新的 `GET /me`。UniAuth 逾時、不可達、鎖定或不認得該帳號時什麼都不改，仍回 200；`local` 模式直接回傳目前帳號。
- **條款版本**：收到 `consent.changed`（document `cycleuni` 或 `unicou`）寫入 `uniauth_terms`；有效版本＝`TERMS_VERSION+<最後變更時間>`，所以先前的同意全部失效，使用者照既有流程（403 `auth.errTermsRequired` → `POST /me/terms`，UniCou 轉記到 UniAuth）重新同意。同一版本重送無作用。
- **主授教師刪除 CycleUni 帳號**（`account.deleted`）：刪除不可逆，所以不看 `standing.version`，一律套用。其所有課程封存並記 `courses.owner_deleted_at`，教師資料照常匿名化；共同教師保留身分但不接手。封存課程唯讀、學生仍看得到成績。解除封存回 409 `courses.errOwnerDeleted`。`local` 模式的 `DELETE /me` 照舊要求先處理課程。
- **指派新教師**：`POST /admin/courses/{cid}/teacher {email}`（平台管理員，或有 `unicou.school.teaching` 的校方管理者——只限本校課程與本校網域的教師，見 docs/04-admin.md §2；近期登入、30/min）。對象須是啟用中的教師帳號且不是該課學生（助教、共同教師會升為主授）；課程仍有主授教師時 409 `courses.errOwnerActive`。回課程詳情（維持封存，由新教師決定何時解除）。`GET /admin/courses[/{cid}]` 的 `owner` 多 `deleted`。

**測試**：`api/test/routes/uniauthCutover.test.ts`、`api/test/routes/ownerDeleted.test.ts`、`api/test/routes/uniauthAccount.test.ts`、授權矩陣。

### 22.40 同一門課的兩個帳號合併（修訂 22.15、22.37；不需 migration）

出缺席和成績合在一起；**兩邊同一筆紀錄衝突時，以學校信箱那個帳號為準**。只有一邊有的紀錄一律保留。合併由 `uniauth` 的 `account.merged` 事件觸發，執行 `mergeData`。實作：`services/accounts/mergeShared.ts`。

#### 22.40.1 哪個是「學校信箱帳號」

逐門共同課程判定，與合併方向（保留哪個 user id）無關：A 併入 B 和 B 併入 A 留下的紀錄相同。依序比較，第一個分出高下的條件決定（括號為稽核的 `basis`）：

1. 信箱網域在課程所屬學校的 `school_sso.email_domains_json`（學校取 `courses.school_id`，沒有則取主授教師的 `school_id`）（`school_domain`）；其次是學術網域 `.edu`、`.edu.xx`、`.ac.xx`（`academic_email`）。
2. 名單由學校或教職員建立（`joined_via` 為 `import`、`manual`、`invite`），勝過加課碼加入（`roster`）。
3. 較早加入該課程（`joined_first`）。
4. user id 較小（`user_id`）。

#### 22.40.2 仍然拒絕

- 被併入帳號已停權（`is_banned`）或停用（`is_active = 0`）：`auth.errMergeSuspended`。否則課程與角色會經由另一個帳號取回。停權狀態不移到保留的帳號，也不改保留帳號的停權與啟用狀態。名單上給課程教職員的說明不提停權。
- 任一共同課程中一個是教職員（`owner`／`ta`）、另一個是學生，**包括已移出的紀錄**：`auth.errMergeRoleConflict`。不可藉合併把學生紀錄變成教職員的，或讓學生帳號取得教職員身分。
- 被併入帳號的任一課程（含全部共同課程）有進行中的點名或活動；被併入帳號（共同課程中也包括保留的帳號）還有未結束的考試時段：`auth.errMergeBusy`。
- `auth.errMergeSharedCourse` 已移除；`merge_refusals` 裡 90 天內的舊紀錄以一般說明顯示。

#### 22.40.3 逐表規則

「學校者勝」＝兩邊都有時保留學校信箱帳號的那一筆、刪除另一筆。

| 資料 | 衝突鍵 | 規則 |
| --- | --- | --- |
| `course_members` | 課程 | 併成一筆：任一邊 `active` 即 `active`（否則 `removed`）；兩邊都是教職員時取較高角色（`owner` > `ta`）；加入時間取較早；座號、學號先取在用（active）的那筆、再依學校者勝，空缺用另一邊補；已被第三人使用的號碼不取回 |
| `attendance_records` | 點名單 | 開單時系統替每人寫入的缺席佔位列（`source='system'` 且 `absent`）不算紀錄：有真實紀錄的一邊勝。兩邊都真實（自行簽到或教職員登記）才學校者勝。重算 `record_count` |
| `submissions`＋`responses`（含人工給分、總分）＋`exam_item_assignments` | 活動＋run | 以**整份作答**為單位，不逐題混合（抽題與總分屬於同一份卷）。沒有任何作答且沒有人工總分的空白卷輸給有內容的；其餘學校者勝。重算 `response_count`／`submission_count`。小組作答（`g:`）是小組的紀錄，只改 `user_id` |
| `assignment_submissions`（繳交、分數、評語） | 作業 | 學校者勝（另一個檔案不再被引用） |
| `exam_windows`（延時／補考） | 活動＋run | 學校者勝 |
| `seb_exemptions` | 活動 | 學校者勝；只有一邊有則保留 |
| `group_members` | 課程 | 學校者勝 |
| `activity_group_snapshots` | 活動＋run | 學校者勝 |
| `peer_reviews` | 活動＋run＋評者＋對象＋項目 | 兩帳號互評的列合併後成為自評，刪除。重複時保留學校帳號寫的，其次是評學校帳號的 |
| `learning_alerts` | 課程＋規則 | 學校者勝（每日排程會重算） |
| `early_warning_reviews` | 課程 | 學校者勝（§22.60） |
| `exam_monitor_events` | 活動＋run＋`client_id` | 兩邊紀錄都保留；只有 `client_id` 相同時學校者勝 |
| `exam_monitor_beats` | 活動＋run | 學校者勝 |
| `announcement_reads`、`course_seen` | 公告／課程分頁 | 聯集；已讀時間取較早，最後瀏覽取較晚 |
| `course_messages`、`discussion_topics`／`replies`、`seb_events` | 無 | 全部改到保留的帳號（私訊串合為一串） |
| 評分者、修改者欄位（`graded_by`、`updated_by`、`handled_by`、`set_by`、`decided_by`） | 無 | 改到保留的帳號 |
| `seb_logins` | 無 | 被併入帳號的一次性登入碼刪除 |

其他資料（好友、課表、檔案、建立者欄位、教師申請等）同 22.15。封鎖（`user_blocks`）不論被併入帳號是封鎖者或被封鎖者都改到保留的帳號：重複的保留既有的一筆，兩帳號互相封鎖的刪除；合併後彼此有封鎖的好友關係刪除（同 22.63）。非共同課程的資料沒有衝突，整筆移轉。

**CourseLive DO** 不需處理：有進行中單元時拒絕合併；重新開放（含補考）一律丟棄 DO 內舊副本、從 D1 重載；提問牆與即時回饋是短期匿名資料。

#### 22.40.4 原子性與重送

- 先讀取並決定要刪哪些列，再以**一個 D1 batch（單一交易）**寫入：刪除落敗列 → 改 key → 重算計數 → 停用舊帳號 → `stats_rev` +1。敘述以 JSON 參數整批處理，數量隨資料表與共同課程數成長，不隨紀錄數成長。中途任何一步失敗，兩個帳號完全不變。
- batch 第一句寫稽核，並要求被併入帳號尚未刪除、未停權且未停用；兩次併發投遞時後到的整批失敗，讀取後才停權的也整批失敗，重送時以 `auth.errMergeSuspended` 拒絕。讀取後才出現的新列會撞唯一索引而整批回滾；點名列刪除時比對 `rev`。
- 佇列重送：成功後舊帳號已停用，`mergeFromEvent` 直接 `ackMerge(ok)`，不再寫任何資料。
- 快取：成績與統計以 `courses.stats_rev` 為版本，在 batch 內失效。課程清單的快取版本（12.1）在 batch 之後更新。

#### 22.40.5 稽核

`account.merge` 的 `details`：`courses`、`became_teacher`（變成教師時）、`role_carried`（帶入的角色 `admin`／`ta`，22.40.6）、`shared: [{course_id, school_account, basis}]`、`overridden_count`、`overridden: [{table, course_id, ref, run_no, dropped}]`（最多 2000 筆；`dropped` 是被刪紀錄所屬的帳號）。只有 id，不含答案、分數、評語。匿名活動不記 `ref`／`run_no`（D-05）。被刪掉的佔位列與空白卷不算覆蓋，不列入。**被覆蓋的紀錄是永久刪除**，稽核不能用來還原。

**測試**：`api/test/routes/mergeShared.test.ts`。

合併後的試聽身分（§22.43）：仍在課程中的紀錄只要有一筆是正式生，合併後就是正式生。

#### 22.40.6 保留的帳號在 UniCou 還不存在時

- `mergeFromEvent` 先建一列 `student`，信箱為佔位 `merged-target+<id>@invalid.unicou`，第一次登入時換成真的。合併被拒絕時這一列會留下，所以建立時不給任何權限。
- 角色在合併的同一個 batch 內帶入，且只在保留的帳號仍是佔位信箱（從未登入過）時：被併入的是 `admin`，帶入 `role`、`admin_scope`、`school_id`，與原帳號完全相同；是 global `ta`，保留的帳號是 student 時改為 `ta`；`teacher` 依 22.33 的規則。已有的角色不會降低。值在寫入時從被併入帳號的那一列讀取。
- 已登入過的保留帳號不會因合併成為 admin 或 global ta。

### 22.41 題目品質：迷思概念標籤、出題提醒、誘答分流（migration 0001_init.sql）

全部是固定規則與統計，不接 LLM。

#### 22.41.1 迷思概念標籤

- **資料**：`item_options.misconception`（`NULL`＝沒標）。每個選項一個標籤，去前後空白後 1～60 字（`POLICY.MISCONCEPTION_MAX_CHARS`）、不可含控制字元，空字串存 `NULL`。正解選項上的標籤照存（答案鍵之後可能改），統計時忽略。
- **API**：`POST /courses/{cid}/activities`、`PUT /activities/{aid}` 的 `items[].options[].misconception`（錯誤 `activities.validation.misconceptionTooLong`／`misconceptionInvalid`）。教職員的 `GET /activities/{aid}`、`question-picks` 回傳它。標籤是分析用的中繼資料，作答過的題目仍可用 `PUT /activities/{aid}/misconceptions` 改（22.48.2）。
- **只給教職員**：學生與公開遊玩訪客的任何回應都沒有這個欄位（作答中、公布答案後、結束後、WebSocket、考卷）。`toActivityJson` 只在 `staff` 檢視輸出；`CourseLive` 的快照不讀這一欄。匯出只有教職員能做，且匯出內容不含標籤。
- **複製**：題目複製、跨課程複製、跨課程挑題、整門課複製都帶著。
- **匯入**：選填欄 `迷思1…`／`misconception1…`（也接受 `選項A迷思`、`Option 1 misconception`），編號對應同編號的選項欄。沒有這些欄的舊檔照常匯入。錯誤（欄位 `misconception`）：`qimport.validation.misconceptionNoOption`（有標籤但該選項空白）、`misconceptionTooLong`、`misconceptionInvalid`。預覽的 `options[]` 多 `misconception`。範本把新欄加在最後。
- **統計**（併入 22.35 的回應）：`options[].misconception`，以及
  `misconception_status`：`none`（沒有任何錯誤選項被標）｜`insufficient_data`（有標，但這些題的作答都不到 10 人）｜`ok`；
  `misconceptions: [{label, count, respondent_count, share, items: [{item_id, count, option_ids}]}]`，依人數多到少。
  只差全半形、大小寫、空白的標籤視為同一個。`count`＝至少選過一次帶該標籤錯誤選項的人（同一人跨多題算一次），`respondent_count`＝被問到含該標籤題目的人，不到 10 人的題不計。分組作答每組算一份。App 在題目健檢上方列前三名與對應題號。
- 範圍是單一活動；跨活動／跨週彙總未做。

#### 22.41.2 出題提醒（只在 App，`features/activities/question_quality.dart`）

出題編輯器邊打邊檢查，題目匯入預覽每一列套同樣兩條。只是提醒，不擋儲存、發佈或匯入。原則：寧可漏報。

長度以「寬度」算：中日韓與全形字 2，其他 1。

1. **正解顯著最長**：至少 3 個選項且全部有字、沒有圖片、恰好一個正解、正解含文字（純數字不算）；正解寬度 ≥ 最長錯誤選項的 1.5 倍，且至少多 12（6 個中文字或 12 個字母）。
2. **選項幾乎相同**：正規化後完全相同。正規化只拿掉不會變成另一個答案的差異：全半形、多餘空白、句尾的句號／逗號／分號、三個詞以上句子的句首大寫；寬度 ≥ 20 的中文選項再忽略「的」與逗號、頓號。否定詞、數字、符號、單位、其他大小寫一律保留（「會增加／會減少」「Co／CO」不報）。有圖片的選項不比。刻意不用編輯距離類的相似度：只差一兩個字的平行誘答（大於／小於、具有／不具有）是正常題目。

規格中的「≥500 題人工標註、誤報率 <10%」與教師忽略率尚未量測。

#### 22.41.3 誘答分流

`item-analysis` 的每題多 `wrong_pattern: {kind, wrong_count, top_option_id, top_share} | null`。只看單選題的錯誤選項被選次數（空白與「其他」不算）。

| `kind` | 條件 | App 的說法 |
|---|---|---|
| `concentrated` | 最多人選的錯誤選項占錯答 ≥ 0.65 | 錯得很集中：建議重講（附該選項與其迷思標籤） |
| `scattered` | 分布均勻度（正規化 Shannon 熵）≥ 0.9，且最大占比 ≤ 0.5 | 錯得很分散：建議先複習基礎 |
| `mixed` | 兩者之間 | 不顯示 |
| `insufficient_data` | 作答不到 10 人，或錯答不到 10 次 | 不顯示 |

`null`：不是計分的單選題、錯誤選項少於 3 個、錯答比例低於 0.3（不是全班性問題），或該題被標 `possible_miskey`（先確認答案）。

閾值在 `POLICY.DISTRACTOR_*`。依據：錯誤選項少於 3 個時，隨機亂猜也很容易「集中」。3 個錯誤選項、10 次錯答下若完全隨機，某一個拿到 7 次以上的機率是 3 × P(Bin(10, 1/3) ≥ 7) ≈ 6%（4 個錯誤選項約 1.4%），所以 0.65 不太會是巧合；樣本更大時更低。均勻度 0.9 約相當於三個選項 50／30／20 或更平均。這些是起始值，尚未用實際課堂資料回測。「分散＝先備知識不足」是教學上的推測，畫面以「可能」表述。

**測試**：`api/test/routes/misconceptions.test.ts`（儲存、四種複製、匯入、統計、學生與訪客拿不到）、`api/test/services/itemAnalysis.test.ts`；App `test/features/activities/question_quality_test.dart`、`misconception_test.dart`、`question_import_test.dart`。

### 22.43 加退選對帳、校務匯出格式、計分簿回填（migration 0001_init.sql）

三項都是教職員功能，`local`、`uniauth` 兩種模式行為相同。

#### 22.43.1 加退選對帳與試聽生（P1-17，migration 0001_init.sql）

- **試聽生**：`course_members.auditing`。可作答、簽到、交作業，但不進任何計分統計：成績總表與資料夾統計、平時成績（含其給出的互評）、考卷統計、題目健檢、匯出、學習預警、點名彙總、活動回顧、作業待批人數。本人的 `GET /courses/{cid}/me/grade` 回 `auditing: true`、`total: null`。刻意不過濾的是課堂操作：點名名單、抽籤、分組、考試時段、監考畫面、批改佇列、上課中的即時人數。判斷條件集中在 `services/roster/counted.ts`。
- **標記**：`POST /courses/{cid}/members {…, auditing?}`、`PATCH /courses/{cid}/members/{uid} {auditing}`。名單匯入或校務同步列到的試聽生改為正式學生（匯入回應 `promoted`）；校務同步不會移除試聽生。
- **差異報告**：每次匯入與校務同步有差異時寫入 `roster_diffs`。`GET /courses/{cid}/roster-diffs`（最近 30 筆）每筆含 `source`（`import`／`sync`）、`applied`、`added`、`removed`、`missing`。匯入只新增，不在檔案中的現有學生列在 `missing`（預覽回應也有），由教師決定是否移除。
- **凍結**：`GET|POST|DELETE /courses/{cid}/roster-freeze`（讀取限教職員，凍結與解除限授課教師）。`roster_freezes` 記錄時間、操作者、當時的人數與學號清單；解除只填 `unfrozen_at`／`unfrozen_by`，不刪紀錄，兩者都寫稽核事件。凍結期間「誰計分」不能改：新增、移除正式學生、切換試聽、匯入新學生回 409 `roster.errFrozen`；用加課碼加入者成為試聽生；校務同步只寫 `applied: false` 的差異報告。
- **退選**：沿用 `status = 'removed'`，作答與成績紀錄不刪；`GET /courses/{cid}/members?role=withdrawn` 列出。
- **已知限制**：帳號側的流程（待啟用邀請到期清除、帳號合併、帳號刪除）仍可能改變已凍結課程的人數。

#### 22.43.2 校務匯出格式（P1-10，migration 0001_init.sql）

- 適用 `grade_summary`、`weighted_grades`。`GET /courses/{cid}/export-layouts/{kind}` 回 `{kind, available: [{key,title}], mine, course}`；`PUT` 送 `{scope: "mine"|"course", layout|null}`（null＝刪除）。
- `layout = {columns: [{key, title?, value?}]（1～60）, encoding: "utf-8-bom"|"utf-8"|"big5", header}`。`key: "text"` 是每列相同的固定文字欄。版面指到的欄位已不存在時保留該欄、內容留空。
- 匯出時以 `POST /courses/{cid}/exports {kind, format, params: {layout}}` 帶入。編碼只影響 CSV。Big5 以 `TextDecoder('big5')` 反查表產生，不支援的字寫成 `?`，並列在工作的 `params.unencodable`（最多 50 字）。
- 尚未以任何學校的實際上傳格式驗證。

#### 22.43.3 計分簿回填與預檢（P1-18，不需 migration）

- `GET /courses/{cid}/gradebook/sources`；`POST .../gradebook/inspect {file(base64), sheet?}`、`.../preflight {file, mapping}`、`.../fill {file, mapping, digest}`。伺服器不保存上傳檔。每分鐘 30 次、請求上限 3 MB、資料列上限 2000。
- `mapping = {sheet, header_row, id_column, fills: [{column, source}]}`，`source` 為 `total`、`component:<key>`、`exam:<id>`、`homework:<id>`。欄位由教師自己選。
- 預檢類型：`missing_score`、`duplicate_student_no`、`student_no_conflict`、`withdrawn`、`out_of_range`、`not_submitted`，另有 `auditor`、`unknown_student`、`formula_cell`、`not_in_file`。`fill` 必須帶預檢回傳的 `digest`；其間成績或名單有變回 409 `grades.errReportStale`。
- `student_no_conflict`：課程中有兩位以上使用中的學生（含試聽生）持有這個學號（22.69 的衝突），無法判斷該列是誰，整列不填；`name` 為 null，每列一筆。使用中的學生仍優先於已退選的同號學生。衝突的成員只有在檔案裡沒有這個學號時才列入 `not_in_file`。
- 回填只改指定儲存格，且只寫數字（沒有公式注入的可能），其餘 zip 內容原樣保留，並要求開檔時重算。拒絕含巨集的檔案；解壓上限 300 個項目、單一部分 8 MB、合計 20 MB。讀不了回 400 `grades.errGradebookUnreadable`。
- 尚未以任何學校的實際範本驗證。

**App**：名單頁選單「加退選對帳」（`/courses/{cid}/roster/enrolment`）；匯出頁的「校務匯出格式」與「回填學校計分簿」（`/courses/{cid}/stats/gradebook`）。預檢報告的 `student_no_conflict` 顯示「學號衝突」，展開後說明該列不填、到名單處理衝突後再產生一次預檢報告；App 不認得的類型列在「其他項目」。

**測試**：`api/test/routes/rosterEnrolment.test.ts`、`exportLayouts.test.ts`、`gradebook.test.ts`、授權矩陣；`app/test/features/roster/enrolment_test.dart`、`grades/gradebook_test.dart`、`exports/exports_test.dart`。

### 22.44 資料審查包、範例課程與公開介紹頁（migration 0001_init.sql）

**資料審查包**（`api/src/services/admin/trustPack.ts`）

- `GET /admin/trust-pack?include_audit=true|false`（管理後台「資料審查包」`/review-pack/`；平台管理員與學校管理員可下載，10 次／分，寫稽核 `admin.trust_pack_download`）。回 `application/zip`：`unicou-review-pack.html`；`include_audit=true` 另附 `audit-log.csv`（最多 10,000 筆，不含 IP 與 User-Agent；僅平台管理員，其他人 403）。
- 內容：資料流向（含「不呼叫第三方 AI 模型」）、個資類別與保存期限、子處理者清單、返還與銷毀、資通系統防護基準對照（自評草稿，不是合規聲明）、委託條款範本（待法務審閱）、30 分鐘 POC 驗收清單。目前只有繁體中文。
- 保存天數取自 `POLICY`，子處理者的「啟用／未啟用」取自這個部署的環境變數。**新增任何對外服務、清除工作或改變刪除行為時，要同步改這個檔案。** `GA_MEASUREMENT_ID`、`CLARITY_PROJECT_ID` 實際在 Web 建置時使用，審查包讀 Worker 的同名變數，兩邊要一致。

**範例課程**

- `courses.is_sample`（migration 0001_init.sql）。`GET /courses`、`GET /courses/{cid}` 回 `is_sample`。
- `POST /courses/sample`（全域教師；與建立課程共用限流）：建立一門範例課程，含一張已結束的手動點名、兩題題目、一份可開考的考卷，沒有任何學生，加課碼停用。內容語言依使用者語系。已經有就回原本那門（200），新建回 201。
- `DELETE /courses/{cid}/sample`（主授教師；不要求近期登入）：204。不是範例課程 409 `courses.errNotSample`；已有其他成員 409 `courses.errSampleHasMembers`（改走一般刪除）。刪除方式與一般刪除課程相同（軟刪除）。

**App**

- 課程列表的三步驟引導（匯入名單 → 開第一堂課 → 匯出成績），只給能開課、且自己的非範例課程少於兩門的人；可關閉，記在本機（`uc_onboarding_hidden`）。引導內有「建立範例課程」；教師常見問題頁頂端也一直有這顆按鈕（引導關閉後仍可建立）。
- 範例課程頁頂端橫幅可一鍵刪除（主授教師）。
- 教師常見問題 `/help/teacher`（引導與帳號頁可進入）。客服信箱取 `GET /config` 的 `support_email`（`SUPPORT_EMAIL`），空值顯示尚未提供。
- 課程設定頁的「不使用第三方 AI 模型」徽章：點開說明資料去向；該建置有載入 GA／Clarity 時一併列出。

**公開介紹頁**

- 在說明中心（UniCou-About 的 `docs/welcome.md`、`docs/en/welcome.md`）：`/about/welcome` 與 `/about/en/welcome`。
- 狀態頁（`site/src/`）的色票、基本樣式與 logo 在 `site/shared/`。MCP 登入與同意頁因 CSP 不載入外部檔案，自帶一份，由 `mcp-server/test/pages.test.ts` 比對。
- 聯絡信箱與價格說明直接寫在該頁；`SUPPORT_EMAIL`（`api/wrangler.jsonc` vars）只用於 App 與審查包。
- 頁面的「從 Zuvio 搬過來」說明題目可多檔匯入（22.27），名單與過去紀錄的處理方式。

**測試**：`api/test/services/trustPack.test.ts`、`api/test/routes/sampleCourse.test.ts`、授權矩陣、`app/test/features/onboarding_test.dart`。

### 22.42 學校主檔與教師自動核准（`AUTH_BACKEND=uniauth`；migration 0001_init.sql）

全部只在 `uniauth` 模式；`local` 行為與回應格式不變（0122 只新增欄位與資料表）。本節在 `uniauth` 模式下修訂 22.33 的「可信來源自動關閉不推播」：校園 SSO 身分別使待審申請核准時會推播。實作：`services/schools/registry.ts`（主檔）、`staffRules.ts`（誰算教職員）、`services/accounts/schoolIdentity.ts`（登入時套用）。

#### 22.42.1 兩邊學校 id 的對應

UniAuth 的學校 id 是 `<REGION>-<CODE>`（`TW-NTU`）；UniCou 的是 uuid，使用者、課程、申請、節次表、名單串接都指向它。**本地 id 不變**，`schools.uniauth_id`（唯一）記對應。

| 欄位 | 擁有者 | 同步時 |
|---|---|---|
| `name`（已對應的學校） | 主檔（`translations['zh-TW'].name`，否則 `name`，截到 60 字） | 覆蓋；與別間撞名時保留原名 |
| `uniauth_id`、`uniauth_domains_json`、`uniauth_student_domain`、`uniauth_active` | 主檔 | 覆蓋 |
| `periods_json`、`school_sso`、`school_roster_sources`／`_syncs`、`staff_affiliations_json`、`auto_approve_staff_domain` | UniCou | 不動 |

既有本地學校的比對（只在主檔學校還沒有對應列時）：

1. 名稱相同（主檔任一語言的名稱；忽略大小寫、多餘空白，「臺」＝「台」）；沒有時
2. 本地校園 SSO 的 `email_domains` 與主檔網域有交集。
3. 只有在「剛好一間符合，且沒有另一間主檔學校也想要它」時自動對應；否則新增一列（撞名時名稱加 ` (TW-XXX)`），由平台管理員手動更正。

主檔停用的學校不刪列（成員與課程保留），只從 `GET /schools` 隱藏；停用且本地沒有的不新增。主檔沒有的學校仍可手動新增。

#### 22.42.2 同步與快取

本地 `schools` 表就是快取（不另放 KV）。觸發：

- `school.changed` 事件：`listSchools({since})`，`since = min(已套用版本, 事件版本 − 1)`。UniAuth 先編版本號再寫資料列，所以事件宣告的版本一定重抓。
- 每小時 cron `school-registry`：補漏。
- 查不到某個 registry id 時（SSO 登入、信箱比對、SSO 按鈕清單）：`getSchool` 取一筆寫入。
- 平台管理員手動：`POST /admin/schools/registry-sync`（全量）。

已套用版本存在 `platform_settings` 的 `uniauth.schools_version`。已知限制：UniAuth 先編版本號再寫資料列，若同步剛好落在兩者之間且該次的 `school.changed` 事件遺失，增量同步會漏掉那一筆；手動全量同步可補回。

#### 22.42.3 登入時套用學校

所有 uniauth 登入路徑（密碼、Google／Apple、換綁、授權碼）。盡力而為：失敗只記 log，不擋登入。

- **校園 SSO**（`exchangeCode` 的 `ctx.schoolId`／`schoolClaims`）：學號與身分別寫入 `user_school_identities`；沒有學號時填入（不覆蓋），學校則一律改成這所（管理員除外）。教師自己的課程放不進該校節次表時不改，登入照常，之後可自己選這所。
- **綁定後不自己選學校**：`user_school_identities.uniauth_school_id` 對應到 UniCou 的學校時，`PATCH /me` 的 `school_id` 只接受那所，其他（含 `null`）回 409 `users.errSchoolManaged`。校方管理員（`admin`＋`school`）一律不能自己改學校，因為那就是他的管理範圍。條件也在 UPDATE 內再比對一次。`GET /me` 的 `school_managed` 為 true 時（綁定且已在該校，或校方管理員），App 只顯示學校，不給選。
- **解除綁定**：平台管理員把這個人改到別的學校或改成無，`uniauth_school_id` 一併清空；下次以學校帳號登入會重新綁定。
- **其他登入**：帳號沒有學校時以 `matchSchoolByEmail` 設定。使用者自己清掉學校後，下次登入會再填。
- **管理員帳號一律不設學校**：校方管理員的權限範圍就是 `school_id`。

`user_school_identities` 在刪除帳號時刪除，帳號合併時搬到保留的帳號。

#### 22.42.4 教師自動核准

學生也用學校網域，所以**信箱網域本身不能證明是教師**。

| 依據 | 結果 |
|---|---|
| 校園 SSO 的身分別是教師 | 登入當下 student → teacher；待審申請以 `sso` 核准並推播 |
| 信箱是所選學校的網域 | 仍是 `pending`，佇列標示「學校信箱」（`school_email`） |
| 同上，且該校開啟「教職員網域自動核准」 | 送出申請時直接核准（`closed_via: admin`、`auto_rule: staff_email`、`reviewed_by: null`），推播 |

- **身分別**：以 `;`、`,`、`|` 分割，去掉 `@scope`。任一值是 `student`／`學生` 就不核准；否則任一值在清單內才核准。預設清單只含教師身分 `faculty, teacher, 教師, 專任教師, 兼任教師`（行政職員的 `staff`／`教職員`，以及 `employee`、`member` 都不算）。平台管理員可逐校改清單，空清單＝該校永不依身分別核准。
- **網域自動核准**：預設關閉，僅平台管理員可開。只有主檔列出學生專用網域（`studentEmailDomain`）且另有其他網域的學校能開（否則 400 `schools.validation.noStudentDomain`）。信箱網域必須**完全等於**某個非學生網域（子網域不算）。改對應的主檔學校時自動關閉。
- **管理員的否定優先**：退回申請、或把教師改回其他角色後，兩種自動核准都不再對該帳號生效（`auto_teacher_blocked_at`）；管理員核准或改回教師即解除。名單同步（22.33）不受此限，行為不變。
- 只自動升 student；不降級任何人。

#### 22.42.5 待審佇列

`GET /admin/teacher-applications` 每筆多 `school_email`、`auto_rule`、`overdue`（待審超過 `TEACHER_REVIEW_SLA` 48 小時）。後台教師審核頁顯示「學校信箱」「超過 48 小時」標記。申請人看審核狀態與收通知沿用 22.33；App 只多處理「送出即核准」。

#### 22.42.6 校園 SSO 改走 UniAuth

學校的 OIDC 設定改在 UniAuth（`PUT /account/api/admin/schools/{TW-XXX}/sso`）；UniCou 的 `PUT /admin/schools/{id}/sso` 回 409 `auth.errManagedByAccountCenter`，本地設定保留但不讀。App 用的三個端點不變，所以 App 不需改版：

- `GET /auth/sso/{schoolId}/start`：302 到 `<ACCOUNT_CENTER_URL>authorize?client_id=unicou&school=TW-XXX&prompt=login&…`（PKCE），CycleUni 頁面直接轉到該校登入。
- `GET /auth/sso/callback`：以 `exchangeCode` 換碼；web 設 cookie，native 照舊發一次性 hand-off code。

**要改登記的回呼網址**：

| 登記在哪裡 | 值 |
|---|---|
| 校方的身分系統（原本登記 `https://<UniCou>/api/v1/auth/sso/callback`） | `https://cycleuni.com/account/api/sso/callback` |
| UniAuth `clients.unicou.redirect_uris`（新增，保留 `/admin/login/`） | `https://<UniCou>/api/v1/auth/sso/callback` |

原生 App 建置時的站台網址必須是登記的那個 origin。回滾到 `local` 前校方要仍接受舊網址（建議兩個都留）。

#### 22.42.7 API（皆 `uniauth` 模式；`local` 為 404；平台管理員、近期登入、30/min）

- `POST /admin/schools/registry-sync` → `{version, created, linked, updated}`
- `PUT /admin/schools/{id}/uniauth` `{uniauth_id: "TW-NTU" | null}` → 學校 JSON。該主檔學校已有另一列時：沒有任何資料就刪掉那列，否則 409 `admin.errSchoolInUse`；主檔查無 400。
- `PUT /admin/schools/{id}/teacher-rules` `{auto_approve_staff_domain: boolean, staff_affiliations: string[] | null}` → 學校 JSON。
- `GET /admin/schools` 每列多 `registry: {id, email_domains, student_email_domain, active} | null`、`teacher_rules: {auto_approve_staff_domain, staff_affiliations, can_auto_approve_by_domain}`。

**測試**：`api/test/routes/schoolRegistry.test.ts`、授權矩陣；App `test/features/auth/teacher_application_test.dart`。

### 22.45 SEB 保護涵蓋所有讀題途徑（P0-9；不需 migration）

原本的 SEB 閘門只在 `/activities/*` 的四條路由。一般瀏覽器的課程學生可以從即時快照與 WebSocket 事件讀到題目與選項、用 download-url 取得題目圖片，公開作答的訪客也能打開要求 SEB 的單題。完整規格見 `docs/05-seb-api.md` §3。

- **判斷點**：`services/seb/access.ts`。`assertSebAccess`（活動路由）、`assertSebFileAccess`（圖片）、`assertOpenToGuests`（公開作答）、`liveLock`（CourseLive）。教職員、豁免、`record` 模式的語意不變。
- **即時頻道**：要求 SEB 的活動，非豁免學生的快照與 `activity.opened`／`activity.updated` 為 `items: []`、`seb_locked: true`。WebSocket 帶不了 SEB 標頭，所以在 SEB 內也一樣，由 App 改走 REST 讀題。
- **DO 狀態**：`meta` 鍵 `seb:<activity_id>` 存 `{enforced, exempt[]}`；開放、補考、接管時載入，`PUT …/seb/settings` 與 `PUT …/seb/exempt/{uid}` 之後呼叫 RPC `syncSeb`。部署時已開放的活動在下一次快照或 `hello` 補載。沒有副本時一律不送題目。送訊息與作答路徑不查 D1。
- **圖片**：`POST /uploads/{fid}/download-url` 對學生多一個查詢，找出使用該檔且進行中、開了 SEB／Take a Test 的活動。簽章網址本身不再檢查。
- **部署**：App 要和 API 一起更新。舊版網頁在 SEB（macOS／iOS，靠 JavaScript API）裡不會替 download-url 帶金鑰，考題圖片會載不出來。

**測試**：`api/test/seb/leaks.test.ts`、`app/test/features/live/student_answer_test.dart`、`app/test/core/network/interceptors_test.dart`。

#### 22.45.1 SEB 閘門加固（migration 0001_init.sql）

完整規格見 `docs/05-seb-api.md` §2.5–§2.9。SEB 是提高作弊成本、留下紀錄，不是保證。

- **每位學生自己的金鑰**：學生只接受自己最新一次啟動、設定內容沒變的設定檔 CK（`seb_logins.config_key` 與內容指紋 `settings_key`，只存 CK）；老師儲存但內容沒變時不寫資料庫、舊檔仍有效；全班 CK 與全班檔案（`GET …/seb/config`）只給教職員。`browser_exam_key`／`both` 與「直接使用範本」的檔案只能全班共用，強度在 BEK。
- **閘門細節**：HEAD 等同 GET；任一方式 `required` 時只有 `required` 的方式算數（Take a Test 只記錄不能代替 SEB）；首次通過方式寫 `seb_events.reason = pass.<方式>`、金鑰對但 User-Agent 沒有 SEB 標記寫 `seb.userAgent`，兩者都是固定 id 的 `INSERT OR IGNORE`，每位學生每份考試最多一列，isolate 記得已寫過；`GET …/seb/status` 與受保護請求共用判斷、失敗紀錄與錯誤金鑰額度（`POLICY.SEB_CHECK_FAIL_LIMIT`，30 次／10 分）。先判斷金鑰：正確的一律放行、不碰額度（沒有 DO 呼叫）；只有 `required` 考試、帶了 SEB 金鑰卻不對（`seb.invalid`、`seb.nonce`）才扣；`record` 模式永不 429。
- **`strict_nonce`（選用，預設關）**：無狀態的短效 nonce，`HMAC(活動 | 學生 | 30 秒時段)`，接受目前與前一個時段（約 60 秒）；不建表、不寫資料庫、沒有取 nonce 的端點。伺服器在受保護請求的回應（含 403）與 status 帶 `X-UniCou-Seb-Nonce`，`SebInterceptor` 記下最新的值放進下一個請求網址的 `seb_nonce`（必須在 SEB 雜湊涵蓋的網址內：請求網址或 JavaScript API 的頁面網址），被 `seb.nonce` 擋下時用拒絕回應帶的新值重送一次。nonce 帶著自己的時段，過期但確實是本人的不寫 `seb_events`、不扣額度（閒置的學生就是這樣），偽造或缺少的照常記錄。取捨：約 60 秒內同一組標頭可重用。預設關：閒置後第一個請求多一次重送（一個付費請求）、Take a Test 帶不了、macOS／iOS 的做法未經實機確認；Take a Test 也算數時設定頁關閉這個選項。
- **`ip_allow`（選用，預設不限）**：CIDR（IPv4／IPv6）；依 `CF-Connecting-IP` 判斷，範圍外 `seb.network`，IP 不儲存。範圍只有老師知道。
- **即時頻道副本**：`syncSeb` 讀不到新設定時刪掉舊副本（不送題目直到重讀），API 重試一次後回 503 `seb.liveSync`。
- **需要真的 SEB 確認**：Windows 標頭是否涵蓋查詢字串；macOS／iOS 的 `replaceState` 後 `updateKeys` 是否照新網址重算；各平台 User-Agent。

**測試**：`api/test/seb/hardening.test.ts`（含寫入次數：正確金鑰不碰額度、通過紀錄只寫一列）、`leaks.test.ts`（即時頻道同步失敗、圖片 nonce）、`examSession.test.ts`、`login.test.ts`、`app/test/core/network/interceptors_test.dart`、`app/test/features/seb/*`。

#### 22.45.2 設定檔加密、App 鎖定與網址白名單（migration 0001_init.sql）

SEB 是「提高作弊成本、留下紀錄」，不是保證（`docs/05-seb-api.md` 開頭）；給老師的說明照這個口徑，「SEB 或 Take a Test」寫明強度等同 Take a Test，結束密碼欄位註明設定檔只存未加鹽的 SHA-256。以下都是每場考試的選項，預設關閉（各項保護的預設、理由與成本見 `docs/05-seb-api.md` §2.10）：

- **監考密碼**（`proctor_password`）：發出的每份 `.seb`（全班與個人）以 `pswd`（RNCryptor v2：AES-256-CBC、PBKDF2-SHA1 10 000 次、HMAC-SHA256 涵蓋標頭與密文）加密；salt 由 `SECRET_KEY` 依考試與設定內容衍生、金鑰每個 isolate 快取，IV 每份隨機，PBKDF2 不必每次下載都算；學生在考場由監考人員輸入。以 `sealSecret` 封存在 `seb_settings.proctor_password_sealed`，不回傳、不記錄，`SECRET_KEY` 輪替時重新封存；封存值打不開時回 409 `seb.proctorPassword`，不改發明文檔。上傳的加密範本以監考密碼重新加密；沒有監考密碼時，設定頁註明範本的加密不保留。規格：`docs/05-seb-api.md` §5.1、§5.2。
- **App 鎖在考試頁**：網頁版在 SEB 內（JavaScript API 或 User-Agent 的 `SEB/`），路由守衛只允許該考試、登入、同意條款與 `/seb/quit`；考試頁返回鍵改為確認離開 SEB（載入結束網址）。開書考（`options.open_book`，經 `GET …/seb/status` 的 `open_book` 傳給 App）另可開課程公告；考試專用 session 的 `/exam-session` 也一樣（「課程教材」按鈕）。不知道鎖哪份考試時（例如直接使用範本）允許從課程列表選考試。規格：§7.1。
- **收窄網址白名單**（`options.narrow_url_filter`）：設定檔只放行考試頁、登入、考試專用 session 的頁面、`/seb/quit`、`/api/v1/*`、App 本身的檔案（開書考加課程公告）與 `allowed_hosts`。不多讀寫也不多請求，但**未在實機 SEB 驗證**，所以預設關；走過 §5.3 的檢查清單後可改為預設開。SEB 在內容過濾關閉時只過濾頁面載入，所以 App 內換頁仍靠上一項。

**測試**：`api/test/seb/file.test.ts`、`api/test/seb/filter.test.ts`、`api/test/jobs/reseal.test.ts`、`app/test/features/seb/seb_lock_test.dart`、`app/test/features/seb/seb_hardening_settings_test.dart`。

### 22.46 個資語意對齊與上線設定防呆（migration 0001_init.sql）

#### 22.46.1 保存與刪除

repo 裡沒有隱私權政策草稿（政策另外發布），所以對照表以資料審查包（`api/src/services/admin/trustPack.ts`）的敘述為準；政策定稿時逐句比對這張表。下表只列本節改動過的敘述，其餘列的來源見審查包的「依據」欄。天數都取自 `api/src/lib/policy.ts`，例外是 App 常見問題 `faqGpsA` 的「30 天」寫在 arb 裡，改常數時要一起改。

| 敘述 | 實作 | 測試 |
|---|---|---|
| 每次點名結束滿 30 天清除該次的簽到座標與中心點；出席結果與場外標記保留 | `services/attendance/attendance.ts` `purgeAttendanceCoords`（`ATT_GPS_RETENTION_DAYS`） | `test/routes/attendanceSchedules.test.ts` |
| 刪除帳號時一併清除 passkey、WebAuthn 挑戰、第二因素紀錄、學校登入交接碼、個人匯出版面 | `services/accounts/deletion.ts`；migration 0001_init.sql 清掉先前已刪除帳號的殘留 | `test/routes/deleteAccount.test.ts` |
| 新帳號的課表預設只有自己看得到 | `db/schema.ts` 的預設值與 `services/roster/roster.ts` 的批次匯入 | `test/routes/rosterImport.test.ts` |

- 考試監控事件仍照 §12.5「資料保存」：不依時間到期，考卷或課程刪除時移除。P0-11 建議的 180 天期限與該決定衝突，沒有實作。
- 既有帳號的 `timetable_visibility` 不改（分不出是自己選的好友可見，還是沿用舊預設）。D1 欄位的 `DEFAULT` 仍是 `'friends'`（改它要重建 `users`），所以新增 `users` 的原生 SQL 必須自己寫出值。
- 刪除帳號仍保留：同意紀錄 `user_consents`，以及課程紀錄。

#### 22.46.2 `SECRET_KEY` 輪替

選填 secret `SECRET_KEY_PREVIOUS`：只用來解開存放中的學校密文（SSO Client Secret、選課 API 權杖），每日清理把它們改用 `SECRET_KEY` 重新密封（`services/schools/reseal.ts`）。JWT、點名碼、好友通行碼等不接受舊金鑰。步驟見 runbook §8。測試：`test/jobs/reseal.test.ts`。

#### 22.46.3 網站分析與第三方腳本

- Clarity 畫面錄製的允許清單只剩沒有內容的啟動畫面 `/`。首頁、課表、課程清單會顯示課名、教師與待辦標題，加入課程頁有學號；App 畫在 canvas 上，Clarity 的文字遮蔽不能當保證，所以改成暫停而不是遮蔽。腳本與事件名稱照舊送出。
- `accounts.google.com/gsi/client` 只在顯示 Google 按鈕時載入。原本是 `google_sign_in_web` 外掛註冊時就載入；`app/packages/google_sign_in_web_off` 取代它（網頁版的按鈕本來就直接用 Google Identity Services）。CSP 只在有 `GOOGLE_CLIENT_ID` 時放行該腳本。

#### 22.46.4 上線設定與法務連結

- 新 var `ABOUT_BASE`（說明中心網址），由 `app/tool/defines.dart` 傳給 App；空值時不傳。正式建置沒有它時，App 不顯示「關於」，沒有 `PRIVACY_URL`／`TERMS_URL` 的文件連結會提示無法開啟；不再指向 localhost。
- `npm run deploy:check` 缺 `SITE_ORIGIN`、`PRIVACY_URL`、`TERMS_URL`、`ABOUT_BASE` 任一即中止（`api/scripts/deploy-config.mjs`；測試 `test/lib/deployConfig.test.ts`）。原生正式建置缺後三項會失敗；Web 建置不擋（CI 用空值建置）。
- `PRIVACY_URL`／`TERMS_URL` 是說明中心自己的頁面（`ABOUT_BASE` 加 `/privacy`、`/terms`）時，App 和「關於」一樣開：加上 `?embed`、目前的外觀與語言（英文走 `/en`）。改在瀏覽器分頁開啟時（Windows App、體驗版）拿掉 `?embed`，保留說明中心自己的選單。
- 同意條款頁固定顯示「打不開文件？」與 `SUPPORT_EMAIL`。瀏覽器分頁與 iframe 裡的載入失敗偵測不到，所以不是出錯時才顯示。
- passkey 的 RP ID 策略見 runbook §6。

### 22.47 送出意圖的保存與補送（P0-10；只改 App，不需 migration）

考卷時間到自動交卷時剛好斷線，三次重試用完後不會再送；即時作答與簽到也一樣，重整或關掉 App 後 Idempotency-Key 就不見了。

**伺服器規則不變。** 是否收下仍只看伺服器收到的時間（寬限 `LIVE_SUBMIT_GRACE_MS` = 1.5 秒），App 不送、伺服器也不採信「按下的時刻」。因此「時間到時請求根本沒到伺服器」在恢復連線後會被拒；補送能救的是：時限內恢復連線、不限時或仍在自己時限內的活動、以及請求其實已收到但回應遺失（同一 key 重放原結果）。

- **佇列**：`app/lib/features/outbox/`。按下交卷／送出／簽到時，第一個請求之前就把完整內容與 Idempotency-Key 寫進本機（`uc_outbox_<活動或點名 id>`），重送的 body 完全相同。登出時與草稿一起清除；只送目前登入者的項目。
- **時機**：呼叫端重試 1、2、4 秒後仍連不上 → 背景以 5、10、20、30、60 秒（之後固定 60 秒，另加隨機延遲；離線時暫停，§22.78）重送；網路恢復、App 回到前景、重新啟動時立即送。掛在 App 根層，不需要開著那個頁面。
- **補送前先問伺服器**（`GET …/my-response`）：已收到 → 視為送達、不再送；`run_no` 變了（重設）→ 丟棄；之後在別台裝置送過更新的 → 丟棄；不允許修改的考卷則照送，由伺服器決定（另一份可能是自動交的草稿，10 秒內會讓給這一份），被拒時告知學生。考卷另讀一次活動：按下之後開了補考 → 不送；被加時且原本是倒數結束自動交的 → 不送，讓學生用新的時間（自己按的交卷照送）。
- **被拒**：再查一次伺服器有沒有（結算後 Idempotency 紀錄會刪除，重放會回 `live.errClosed`），沒有才顯示「沒有交卷成功」；查不到就只說無法確認。考卷另分兩種（22.70）：以 `from_draft` 交出者，本輪只要已有交卷就算送達，若只有自己的時間結束、全班仍在作答，則說明伺服器已儲存的答案會計分；其他交卷不在伺服器的考卷裡（帶 `changed` 者只比對那些題目），則說明以伺服器上已儲存或已交出的答案計分，未送達的修改不計入。自動交卷第一次送出就因時間到或已交過而被拒時也這樣說明，不顯示錯誤。考卷草稿保留在本機直到學生按「知道了」之後的下一次讀取。超過 24 小時（`IDEMPOTENCY_TTL`）不再送。結束的項目不再保留 GPS 座標與點名碼。
- **改答案**：可作答期間任何修改都丟掉等待中的那份，要再按一次交卷。
- **點名碼**：碼 10 秒輪換、換碼後 5 秒內仍收，且錯碼會計入學生的失敗次數，所以帶碼的簽到只在按下後 15 秒內重送。
- **SEB**：補送走原本的端點，標頭在送出當下由 `SebInterceptor` 加上，本機不存任何 SEB 金鑰或題目內容；在 SEB 外被拒就結束，不重試。
- **畫面**：待送出／送出中／已送達／被拒的提示出現在考卷、即時頁、簽到頁與首頁。待送出的文字明說逾時不保證計分。
- **即時題目草稿**：沿用 `ExamDraftStore`。
- **輪詢**：有題目開放中（未過 `ends_at`）時，WebSocket 斷線後的輪詢不進入 stalled，維持每 60 秒一次（仍只在有人使用時）。

**未做**：伺服器端草稿同步與到時自動收卷。要讓「斷網到時限後」也能計分只能走這條，屬新功能，待決定。

**測試**：`app/test/features/outbox/outbox_test.dart`、`app/test/core/realtime/live_controller_test.dart`。

### 22.48 考卷標題與已作答題目的標籤（不需 migration）

#### 22.48.1 考卷標題不得外洩題目

沒填標題的活動會以第一題開頭 50 字命名，而標題出現在題目清單、首頁、即時頁與推播，學生在能讀題之前就看得到。

- **建立**：`POST /courses/{cid}/activities` 的 `kind: exam` 必須帶 `title`（草稿亦然），否則 400 `fields.title = exam.validation.titleRequired`。App 編輯器同步必填。其他種類不變；`PUT` 省略 `title` 仍代表不改。
- **SEB**：`PUT /activities/{aid}/seb/settings` 要把 SEB 或 Take a Test 設為 `required` 時，若標題仍是自動截取的（任何種類），回 400 `common.errValidation`、`reason: seb.needTitle`。
- **舊資料**：不改寫。考卷標題等於某一題開頭時（`services/activities/titles.ts` 的 `isAutoTitle`），學生看到的是「考試」：題目清單、活動內容、首頁、即時快照、`activity.opened`（這則事件教職員收到的也是「考試」）、補考推播。教職員的 REST 讀取與快照仍是原標題。老師事後改過題幹、使標題不再吻合的舊考卷認不出來。只遮 `kind: exam`：已經要求 SEB 的其他種類若是自動標題，仍照原樣顯示。替代標題固定為中文「考試」，不隨語系。

**測試**：`api/test/routes/examTitle.test.ts`、App `test/features/exam/exam_builder_test.dart`。

#### 22.48.2 已作答題目的迷思概念標籤

- `PUT /activities/{aid}/misconceptions`（課程教職員；封存課程不可；60/min）：`{rev, options: [{option_id, misconception: string | null}]}`，回傳教職員檢視的活動（`rev` +1）。沒列到的選項不變。
- 任何狀態都可以（含進行中、已結束、重設後），只有結算中回 `live.errSettling`。`rev` 過期回 `common.errConflict`；`option_id` 不屬於該活動回 404。
- body 是 strict：題幹、選項文字、正解、配分都沒有欄位可送，只寫 `item_options.misconception`。同時遞增 `stats_rev`，題目健檢立即反映。
- App：內容鎖定的題目只有標籤欄可打字；按儲存先送標籤，再送標題與章節。重設過的題目（`run_no > 1`）題目欄位一併鎖定，原本儲存會被 `live.errNotEditable` 拒絕。

**測試**：`api/test/routes/misconceptions.test.ts`、授權矩陣；App `test/features/activities/misconception_test.dart`。

### 22.49 同儕教學兩輪投票、同構轉移題、信心校準（P1-2、P1-13、P1-14；migration 0001_init.sql）

全部是固定規則與計數，不接 LLM。適用範圍：`question`／`quick`、個人作答、單一的單選或多選題。題組、考卷、小組作答、文字與圖片題不支援（`learning.errNotSupported`）。

#### 22.49.1 資料

- `activity_learning(activity_id PK, confidence, transfer_activity_id, updated_at)`；沒有列＝都沒開。
- 信心度與第一輪投票放在該筆作答的 `answer_json` 裡：`{options, confidence?, first?: {options, confidence?}, revoted?}`。不加 `responses` 欄位，因此寫回 D1、重新開放、帳號合併都跟著作答走。
- `confidence`：`sure`（有把握）／`unsure`（不確定）／`guess`（用猜的）。

#### 22.49.2 信心度（S-LIVE-11）

`PUT /activities/{aid}/learning {confidence: true}` 開啟，題目進行中也可以切換。`POST /activities/{aid}/responses` 多一個選填 `confidence`，沒開啟時忽略；它算進冪等雜湊。伺服器不強制必填（舊版 App 照常作答），新版 App 在開啟時要求選。公開作答的訪客不收信心度。作答熱路徑沒有新增 D1 查詢：是否收集寫在 CourseLive 的設定裡，開放時讀一次。

#### 22.49.3 兩輪投票

`POST /activities/{aid}/rounds {action: 'discuss', discussion_sec: 10…900（預設 120）}`：

1. 目前每筆作答記成 `first`，題目原本的倒數取消，`discussion_ends_at` 之前一律拒收（`live.errDiscussing`）。
2. 倒數結束（或 `{action: 'revote'}` 提前結束）後，每人可以再投一次（即使沒開「允許修改」）。沒再投的人，第一輪答案就是最後答案。
3. 老師照常結束題目。

答案已公布就不能開始討論（`learning.errRevealed`）；討論開始後公布答案，看過答案的人不能再改。快照與 `activity.updated` 多 `confidence`、`two_round: {discussion_ends_at}`，學生快照的 `mine[].revoted`。這些欄位不含題目內容，不影響 §22.45。

投影畫面在討論與第二輪期間不顯示長條圖；公布答案後在長條圖下方列出各選項「第一輪 → 第二輪」。**限制**：按下開始討論之前，第一輪的分布仍照原本行為出現在投影畫面上（開啟決策卡時，有正解的題目作答中不顯示分布，見 §22.57.2）。

#### 22.49.4 同構轉移題

`PUT /activities/{aid}/learning {transfer_activity_id}`（`null` 解除）。目標必須是同一門課的另一題支援題型、兩題都有正解、匿名設定相同。`POST /activities/{aid}/transfer/push`：本題若進行中就結束（不公布答案），再用一般的開放流程開啟目標題（SEB 規則照舊）。目標必須是 `ready`（`learning.errTransferNotReady`）。刪除目標題＝解除連結。**題目複製與整門課複製不帶這兩個設定。**

#### 22.49.5 教師端報表 `GET /activities/{aid}/learning`

`{supported, settings: {confidence, transfer}, two_rounds, discussion_ends_at, answered, suppressed, result: {confidence: {levels, quadrants}, rounds: {first, second, revoted, changed, transitions}, verdict}, transfer_result}`

| `verdict` | 條件（`POLICY.PEER_UNDERSTOOD_AT` = 0.7） |
|---|---|
| `understood` | 第一輪答對率 ≥ 70%（全班都懂） |
| `needs_discussion` | 不到 70%，還沒有第二輪 |
| `understood_after_discussion` | 第二輪 ≥ 70%（討論後懂） |
| `not_understood` | 第二輪仍不到 70%（討論後仍不懂） |
| `insufficient_data` | 不到 5 人 |

沒有正解時 `verdict` 為 `null`。討論進行中 `second`、`transitions` 為 `null`。

`transfer_result`：`{matched, first_correct, second_correct, transfer_correct, conformity: {base, wrong}, gained}`，只計兩題都答的同一批人。從眾風險＝重投答對的人裡，變式題答錯的比例（`wrong / base`）。

#### 22.49.6 校準

- 四象限：高信心＝`sure`，低信心＝`unsure`／`guess`，與對錯相乘。
- `GET /courses/{cid}/calibration`（教職員）：各信心度的答對數（校準曲線）、四象限、過度自信清單（作答 ≥ 10 且「有把握但答錯」≥ 20%，最多 20 題；概念取那些錯答所選選項的迷思標籤，沒有就用題目標籤）。只計已結束、個人作答的當次結果。
- `GET /courses/{cid}/my-calibration`（學生本人）：自己的四象限、逐題趨勢、複習清單。只計**已公布答案**的題目；課程關閉學生回顧時回 `available: false`。清單只給活動標題，不給題目內容。
- 複習日期是讀取時推算的，不另存、不推播：有把握但答錯 → 作答後 1 天；沒把握但答對 → 3 天。P1-4 的間隔複習佇列已做出來，這份清單現在直接取自它，提醒也只從它發（§22.52.1）。
- 公布答案後，學生畫面依象限給固定的說明文字；迷思概念標籤仍只給教職員（§22.41.1）。

#### 22.49.7 隱私

- 任何逐筆回應（教師作答清單、匯出、檢討頁、WebSocket、統計推播）都不含 `confidence`、`first`；老師只看得到加總。本人在 `my-response` 讀得到自己的 `confidence`。
- 匿名題作答不到 5 人（`POLICY.LEARNING_ANONYMOUS_MIN`）時報表 `suppressed: true`、不給任何細分；課程彙總整題排除；轉移對照需同一批 ≥ 5 人。
- 兩題匿名設定不同時不做逐人對照（`comparable: false`），否則記名那題會指出匿名那題是誰答的。
- 匿名題**進行中**，報表的 `confidence`、`rounds.revoted`／`changed`／`transitions`、`transfer_result`（任一題還開著時）一律是 `null`，結束後才給：否則每送出一筆加總就加一，老師看得到是誰剛按。各輪的選項票數照常給（原本的即時統計就有）。
- 具名題不遮：老師本來就看得到每個人的答案，但進行中逐筆看加總變化，理論上推得出剛送出那個人的信心度。

**測試**：`api/test/routes/learning.test.ts`、`api/test/services/learningAnalysis.test.ts`、授權矩陣；App `test/features/learning/peer_instruction_test.dart`。規格中的教師試用與抽查指標尚未量測。

### 22.50 自助功能：下載我的資料、全站公告與狀態頁、成績試算（不需 migration）

#### 22.50.1 下載我的資料

`POST /me/data-export`（本人；需近期登入；每人每小時 `DATA_EXPORT_LIMIT` = 5 次；寫稽核 `account.data_export`）回 JSON 附件（`format: "unicou.my-data"`、`version: 1`，時間皆為 epoch 毫秒）。同步組好直接回傳，不進 `export_jobs`、不寫 R2。實作：`services/accounts/dataExport.ts`。

- **內容**：`profile`、`settings`（語言、通知、課表可見度、節次、行事曆訂閱是否開啟、推播裝置的平台、每日讀書提醒的時間、自己存的校務匯出格式）、`school_identity`（學校登入給的學號與身分別，§22.42）、`personal_timetable`、`personal_timetable_history`、`ai_tool_changes`（30 天內經 AI 工具做的修改；課程的修改只列種類與時間，因為內容可能是別人的姓名與成績）、`study_exams`（自己填的考試日期）、`review_progress`（錯題複習進度：課程、活動、題目 id、階段、下次與上次時間，§22.52）、`question_sets`（自己的題目集，含題目、正解與練習結果，§22.72）、`question_set_pictures`（題目集圖片的 id、檔名、類型、大小、狀態與上傳時間，§22.95）、`terms_accepted`、`teacher_applications`、`courses`、`grades`、`attendance`、`submissions`、`answers`、`assignment_submissions`、`peer_reviews_written`、`discussion_topics`、`discussion_replies`、`messages_sent`、`exam_monitor_events`、`exam_monitor_signals`、`exam_monitor_data`（監控資料是否完整）。信心度（§22.49）存在作答內容裡，隨 `answers` 一起匯出。
- **複習進度的限制**：有一筆進度就代表那題答錯或沒把握，所以只列已結束、非匿名且正解已公布的題目（目前這一輪）。
- **只含本人**：他人的 id、姓名與文字不在內（互評只列自己寫的、不含對象；私訊只列自己送出的）。小組作答算組內每個人的，註明是否本人送出。
- **匿名活動整個排除**（D-05）：D1 存有作答者，但檔案不能把匿名作答連回個人。提問牆與課堂回饋本來就只在 DO 且匿名。
- **考試保護**（22.45）：只含 `closed` 的活動與點名單；任何題目、選項、正解、詳解與圖片都不輸出（作答只有題目 id 與自己填的內容）。對錯與分數在公布（`revealed`）後才有；作業分數與評語在公布成績後才有。
- **沿用畫面上的限制**：課程關閉「學生可看紀錄」（D-19）時不含該課出席，`courses[].attendance_included` 為 false；加權成績只列開放學生查看的課程。
- **不含**：密碼、登入方式、session、passkey（帳號資料屬 UniAuth）、行事曆與推播的 token、簽到座標與裝置 id、好友關係、匿名活動、學習預警紀錄。只有 id、供系統運作且到期即清的紀錄（`course_copies`、`merge_refusals`）與教職員的名單紀錄（`roster_freezes`、`roster_diffs`）也不含。
- **帳號刪除**：複習進度、讀書提醒、考試日期、學校身分、自己的匯出格式一併刪除；名單差異報告裡以 email 與學號記錄的本人項目改為只剩帳號 id，校務同步錯誤紀錄裡的本人 email 清空。**帳號合併**：考試日期、學校身分、匯出格式移到留下的帳號（兩邊都有同一份匯出格式時留下的帳號的優先）；複習進度與提醒時間不搬（複習日期由作答重新推算）。名單凍結與差異報告是當時的紀錄，裡面的舊 id 不改寫。
- **App**：「帳號 → 隱私」的「下載我的資料」。用 JSON 回應型別（不是 bytes），重新驗證身分的攔截器才讀得到錯誤碼。

**測試**：`api/test/routes/dataExport.test.ts`、權限矩陣一列、`app/test/features/auth/data_export_test.dart`。

#### 22.50.2 全站公告與服務狀態頁

- **資料**：同一時間最多一則，存 `platform_settings` 鍵 `site.notice`：`{id, level: "info"|"warning", message_zh, message_en, published_at, ends_at}`。中文必填、英文選填（空白時顯示中文），各 300 字以內，純文字。每次發布換新 `id`。歷史只留在稽核（`site_notice.publish`、`site_notice.withdraw`）。
- **管理**（僅平台管理員；寫入需近期登入）：`GET /admin/site-notice` → `{notice}`（含已到期的）；`PUT /admin/site-notice`（`ends_at` 選填，須是未來時間）→ `{notice}`；`DELETE /admin/site-notice` → 204。後台頁 `/admin/site-notice/`。
- **公開**：`GET /status` → `{status: "ok"|"degraded", notice}`，不需登入，`Cache-Control: public, max-age=30`。只說正常與否，不含哪個依賴壞掉、版本或設定（那些在 `/health`，限平台管理員）。每次開 App 都會問，所以公告走讀穿快取（12.1，命名空間 `site-notice`，30 秒，發布／撤下時 bump）：每個 isolate 每 30 秒一次版本讀取，讀得到就是 `ok`；結束時間在每次讀取時判斷。KV 等其他依賴的檢查仍看`/health`。
- **狀態頁**：Astro 靜態頁（`site/src/`），`scripts/build-site.sh` 建置後放到 `/status/`；它套用 App 的 CSP，所以 script 一律是檔案、不內嵌。以 `credentials: 'omit'` 讀 `/api/v1/status`，每分鐘一次；連不上時顯示「目前連不上服務」。它和 API 部署在同一個 Worker，整個站台下線時這個頁面也打不開。
- **App**：`features/notice/site_notice.dart`，掛在 `MaterialApp.builder`，所有頁面（含登入前）上方顯示橫幅。啟動與回到前景時讀取；關閉後記住該 `id`（`uc_notice_dismissed`）。讀不到就不顯示。
- 不發推播。

**測試**：`api/test/routes/siteNotice.test.ts`、權限矩陣、`app/test/features/site_notice_test.dart`。

#### 22.50.3 成績試算（只改 App）

學生的「平時成績」卡片多一個「成績試算」：對每個權重大於 0 的項目（22.19）輸入假設的得分率（0～100），即時看到加權總成績。對話框明說這是試算、不會送出；不發任何請求，也不保存。

- **規則與後端相同**（`features/grades/grade_whatif.dart` 的 `weightedTotal` 對應 `combine()`）：只算有資料的項目、其餘權重等比放大；有資料而沒有值以 0 計（缺交輸入 0）；超出 0～1 夾住；取兩位小數。兩邊跑同一份案例 `app/test/fixtures/grade_combine.json`，改規則時兩個測試都要過。
- **尚未評分的項目**（`available: false`）輸入分數後才納入計算；留白就維持不計。已有分數的項目也可以改，留白沿用目前值。
- 試聽生沒有學期成績，不顯示入口。課程未開放學生看成績時整張卡片本來就不存在。
- 以「項目」為單位，不能逐份試算。考卷學生端沒有每份滿分；作業清單其實帶有滿分、截止時間與已公布分數，可以做成逐份輸入，目前沒做。

**測試**：`app/test/features/grades/grade_whatif_test.dart`、`api/test/lib/gradeCombine.test.ts`。

### 22.51 講台操作：遙控器、QR 帶碼、投影片提問

#### 22.51.1 投影遙控器（不需 migration）

老師用手機控制教室電腦上的投影畫面。**配對方式是同一帳號**：手機登入同一個帳號即可，沒有另外的配對碼，也沒有未登入裝置可以控制的路徑。

- **開放、停止、公布**：沿用既有的 `POST /activities/{aid}/open`、`/close`、`PATCH /activities/{aid}/live`，權限不變。
- **投影游標**：`GET`／`PUT /courses/{cid}/projector`（課程教職員；PUT 120/min）。PUT body `{activity_id, item}`（strict，`item` 0–999；活動不屬於該課程回 404），兩者都回 `{activity_id, item, screens}`，`screens` 是這個帳號目前連著的投影頁數。游標存在 CourseLive 的 `meta`（`projector:<user_id>`），**每個帳號一份**：助教的指令動不到老師的投影。
- **事件**：PUT 後對該帳號在這門課的連線送 `projector.cursor`（seq 0，不進事件緩衝，重連後用 GET 取回）。內容只有 id 與索引，不含題目（§22.45）；學生收不到。投影頁連上或離開時，該帳號的其他教職員頁（遙控器）也立刻收到一次，只在連線之間轉送，不寫入。
- **投影頁**：開啟時回報自己顯示的題目；收到游標就換題或換小題（同一個頁面，全螢幕不中斷）；用鍵盤或簡報筆換小題也回報。被遙控器換到尚未開放的題目時只顯示「下一題準備好了」，開放後才出現題目。
- **遙控器**（`/courses/{cid}/live/remote`，課堂工具的「手機遙控投影」，22.111）：開放作答、停止作答、公布答案、下一題四顆大按鈕固定在畫面下方。「下一題」在題組裡是下一小題，否則把下一個「已儲存」的題目（依建立順序）放上投影，**不會**自動開放。測驗與互評只能換小題，其餘仍在主控台操作。停止作答不先詢問，改為提供「復原」。
- 同一個瀏覽器的兩個分頁各自連線（§10.8），遙控器與投影可以在同一台電腦上開。

**測試**：`api/test/routes/projector.test.ts`、授權矩陣；App `test/features/live/projector_remote_test.dart`。

#### 22.51.2 QR 帶入代碼（只改 App）

- **加課**：投影的 QR 是 `<site>/courses/join?code=<加課碼>`，加入頁填好代碼，學生仍要自己按「加入」（學生還要填學號）。未登入時走 `login?from=`，代碼保留。
- **簽到**：需要點名碼的簽到單，QR 是 `…/attendance/check-in?sheet=<id>&code=<目前點名碼>&exp=<伺服器毫秒>`，碼一換 QR 就換。掃描後自動簽到。
- **防代簽規則**：QR 和數字是同一個 6 位碼、同樣的時段與寬限（§10.11：10 秒一換，換碼後 5 秒內舊碼仍收）、同樣的錯碼次數限制、裝置與 GPS 標記。所以一張 QR 截圖和一張數字的照片價值相同，最多約 15 秒後失效。`exp` 是該組碼的 `ends_at + grace_ms`，只讓 App 知道不要送出過期的碼（否則白白算一次錯誤），過期時請學生重掃或手動輸入；改 `exp` 沒有用。
- **限制**：在那十幾秒內把畫面即時傳給遠方同學，仍然簽得到，和把數字傳出去一樣。要擋這種情況得用 GPS 模式。
- **App 內掃碼**（2026-12-15；2026-12-23 起相機直接在簽到頁上，手機與平板自動開啟，網頁版也有，§22.78）：用 `mobile_scanner`，只認 QR。掃到的網址必須是這個站台的簽到連結、而且 `sheet` 是同一張點名單，才帶入代碼並送出；其他 QR 顯示「這不是這張點名單的 QR」。
- 用手機內建相機掃：裝了 App 就直接開 App，沒裝則開網頁版（§22.98；Android 尚未啟用）。

**測試**：App `test/features/attendance/check_in_test.dart`、`console_test.dart`、`test/features/courses/join_course_test.dart`、`test/shared/projector/projector_qr_test.dart`。

#### 22.51.3 投影片提問（PDF 最小版，migration 0001_init.sql，功能旗標預設關閉）

項目 P1-11。老師上傳一份 PDF，在 UniCou 全螢幕翻頁，停在哪一頁就按一下在那一頁出題。

**開關**：Worker var `SLIDES_ENABLED`，只有 `"1"` 是開（`wrangler.jsonc` 預設 `"0"`）。關閉時所有投影片路由回 404、`GET /config` 的 `slides_enabled` 為 false、App 不顯示入口；作答、題庫與投影都不受影響。清理排程在關閉時照樣執行。

**轉圖**：在老師的瀏覽器裡用 pdf.js（`pdfjs-dist`，固定版本）把每頁轉成長邊 1600 px 的 WebP（Safari 不能寫 WebP，改 JPEG），超過單頁上限就降品質、再降解析度。**PDF 本身不上傳。** pdf.js 由 `scripts/build-site.sh` 從 `api/node_modules` 複製到同源的 `/pdfjs/`（含 cMap，中文字型不內嵌的 PDF 才畫得出來；不含執行 PDF 腳本的 quickjs），只在上傳時才下載，不進 Flutter bundle。所以只有網頁版能上傳（原生 App 只能投影已上傳的），而且 `flutter run` 的開發伺服器沒有 `/pdfjs/`，要用建好的網站測上傳。

**寫死的上限**（`POLICY.SLIDES_*`）：PDF 20 MB（App 端）、50 頁、單頁圖 1 MB、一份合計 20 MB、每門課 100 MB 且最多 20 份。份數與容量在同一個 INSERT 裡檢查。

**API**（`/courses/{cid}/slides*` 限課程教職員；寫入類另要求課程未封存，刪除除外）：

| 路由 | 內容 |
|---|---|
| `GET /courses/{cid}/slides` | `{results:[{id,title,page_count,bytes,ready,created_at}], used_bytes, quota_bytes}` |
| `POST /courses/{cid}/slides` | `{title, rights_confirmed: true, pages:[{content_type:"image/webp"\|"image/jpeg", size}]}` → 201 `{id}`；滿了回 `slides.errQuota` |
| `PUT /courses/{cid}/slides/{deckId}/pages/{page}` | 圖片原始 bytes；型別與檔頭須符合宣告、大小不得超過宣告 → 201 `{page, ready}`；全部到齊才能投影 |
| `GET /courses/{cid}/slides/{deckId}` | `{id,title,page_count,pages:[{page,url}], questions:[{page,activity_id,title,status}], expires_in}` |
| `GET /slides/pages/{deckId}/{page}?t=` | 5 分鐘簽名網址；帶了登入憑證時必須是簽給同一人 |
| `POST /courses/{cid}/slides/{deckId}/pages/{page}/questions` | `{type:"single"\|"multi"\|"text"}`，可帶 `Idempotency-Key` → 既有的快速出題（立即開放），回 Activity，並記下頁碼 |
| `DELETE /courses/{cid}/slides/{deckId}` | 立即刪除圖片與資料列；出過的題目與作答留在題庫 |
| `GET /activities/{aid}/slide` | 只給選修學生 → `{url}`：出這一題的那一頁的 5 分鐘簽名網址（簽給本人）；沒有就是 `{url:null}` |

**資料**：`slide_decks`、`slide_pages`、`slide_questions`（0130）；圖片在 `UNICOU_R2_FILES` 的 `slides/{course}/{deck}/{page}`。清理排程刪掉超過 24 小時未傳完的與已刪除課程的投影片（每次最多 20 份）。

**學生看到的那一頁**：從投影片出的題目，學生的作答頁在題目上方顯示那一頁的小圖，按下放大、可縮放。只有那一頁，學生沒有投影片或頁面的清單。只在學生看得到這一題時給網址（進行中；關閉後限課程開放學生查看已結束活動），題目有 SEB／Trust Token 設定、投影片已刪除或開關關閉時不給。測驗與互評不會從投影片出題。頁碼在題目開放**之前**就記下，學生一看到題目就問得到。

**不在作答熱路徑上**：沒有新的 Durable Object 方法或廣播，也沒有每個學生的寫入。App 在題目顯示**之後**另外問一次（只有快速題、而且開關開著時；全班分散在 3 秒內），一個敘述（搭登入查詢）；作答不等它，問不到就只顯示題目。

**SEB（§22.45）**：投影片路由只給教職員；學生只有上面那一條，只拿得到快速題所在的那一頁，需要 SEB 的題目一律不給。出題只能建立快速題，碰不到考卷。

**App**：即時分頁上方的「投影片提問」→ `/courses/{cid}/live/slides`（上傳前要勾授權確認、可刪除、顯示用量）→ `…/slides/{deckId}` 全螢幕投影。下方直接列出上一頁、下一頁、出單選題、出複選題、出簡答題；開放中換成已作答人數、停止作答、看結果；停止後可公布答案。方向鍵與簡報筆翻頁。「看結果」疊在投影片上打開，返回時仍是全螢幕（投影平台改為最後一個投影頁關閉才退出）。

**不做**：學期末自動提醒刪除（只在頁面上寫一句）。

**還沒做**：P1-11 的驗收（轉圖時間、300 人推題 p95、旗標開關的壓測、教師試用）都還沒量。

**測試**：`api/test/routes/slides.test.ts`、授權矩陣；App `test/features/slides/slides_test.dart`（轉圖以假的代替）、`question_slide_test.dart`（學生端）。轉圖本身只用兩頁的樣本在瀏覽器裡、套正式的 CSP 手動跑過。

### 22.52 錯題間隔複習、交錯排程、考試倒數、課堂報告（P1-4、P2-18、P1-22、P2-5、P2-7；migration 0001_init.sql）

全部是固定規則與計數，不接 LLM。

#### 22.52.1 錯題間隔複習（P1-4）

**一套排程**（`services/learning/schedule.ts`），複習佇列、§22.49.6 的 `my-calibration` 複習清單、每日提醒都讀它：

| 課堂作答 | 第一次到期 |
|---|---|
| 答錯（不論信心度） | 作答後 1 天 |
| 答對但「不確定／用猜的」 | 作答後 3 天 |
| 答對且有把握，或沒填信心度 | 不排 |

複習時答對往後一階（1 → 3 → 7 天），7 天那次也答對＝熟練、不再出現；答錯回到 1 天。佇列每次讀取時從作答推算，`review_states(user_id, item_id, run_no, step, due_at, reviewed_at)` 只記複習後的進度，另有 `ix_review_states_item (item_id)`（migration 0035：刪除題目時要連帶刪除進度，沒有它每刪一題都要掃整張表）；活動重設（`run_no` 改變）後舊進度失效。首頁與每日提醒只要數量，由 `reviewCountsRead` 在 SQL 裡算好、只回一列；第一次到期的規則因此有兩份，`firstSchedule` 與它旁邊的 SQL 版 `firstDueAt`，要一起改（`review.test.ts` 核對兩邊數字相同）。複習不寫 `responses`，不影響成績與任何統計。`my-calibration` 的 `reviews` 直接取自這個佇列（只留「有把握但答錯」「沒把握但答對」兩類、熟練的不列），所以適用下面同一套可見規則；**比 §22.49.6 原本少了匿名題**與要求 SEB 的題目。錯題熱點與課後報告的迷思標籤和題目健檢用同一個方式合併寫法差異（全半形、大小寫、空白）。

**哪些題目看得到**（只在 `eligibleAnswers` 一處判斷；複習會給出題幹與正解）：本人、個人作答的選擇題、有正解；活動目前這一輪已結束**且已公布答案**（進行中、補考重開、未公布一律沒有）；**匿名活動不列入**（匿名作答不做成個人清單）；活動要求 SEB 或 Take a Test（`required`）一律不列，連豁免學生與結束後也是，避免繞過 §22.45；本人還有未結束的補考時段不列；課程中仍是有效學生，且課程對學生可見、開放回顧、未封存。小組作答與文字、圖片題不支援。

**API**

| 路由 | 誰 | 回應 |
|---|---|---|
| `GET /me/review/queue?course_id=` | 本人 | `{due_count, scheduled_count, learned_count, next_due_at, items[≤20]}`；items 不含正解 |
| `GET /me/review/book?course_id=` | 本人 | `{total, items[≤200]}`，含 `my_option_ids`、`my_correct`、各選項 `is_correct`、`step`、`due_at` |
| `POST /me/review/items/{iid}` `{options: [id]}` | 本人 | `{correct, correct_option_ids, step, due_at, learned}`；沒到期 `review.errNotDue`（409），不在自己的清單 404 |
| `GET/PUT /me/study-reminder` `{enabled?, hour?: 0–23}` | 本人 | `{enabled, hour}`（台灣時間，預設 19） |
| `GET /courses/{cid}/review-hotspots` | 教職員 | `{items[≤20]: {activity_id, activity_title, item_id, prompt, answered, wrong, misconceptions: [{label, picks}]}}`；作答不到 5 人的題目不列；不含任何人 |

**提醒**：通知偏好新增 `study_reminder`，**預設關閉**（其他偏好預設開啟），`PATCH /me` 也能改。每小時排程 `study-reminders`（掛在既有 `17 * * * *`）找出選了這個小時的人，有到期題目才發；`study_reminders.last_sent_day` 先占位再送，佇列再以 `push:study:<日期>:<uid>` 去重，**每人每天最多一則**。內容只有題數；點開到 `/study`。帳號刪除與合併會刪掉另一邊的 `review_states`、`study_reminders`。

**App**：「題目」分頁的「錯題複習」（開始複習、錯題本、提醒開關與時間；`/study` 仍可用，轉到這裡，見 22.74）；首頁在有複習資料時出現一張卡片；教師的作答統計頁多「錯題熱點」。

**測試**：`api/test/routes/review.test.ts`、`api/test/services/reviewSchedule.test.ts`、授權矩陣；App `test/features/study/study_page_test.dart`。

#### 22.52.2 相似概念交錯（P2-18）

只決定一次複習（最多 20 題，仍按逾期最久者先取）**裡面的順序**，不改變任何到期日。規則在 `services/learning/interleave.ts`：

1. 一題的概念＝它的第一個標籤；沒有標籤就以所屬活動為概念。
2. 兩個概念的任一對標籤「字元二元組 Dice 係數」≥ 0.4（`POLICY.REVIEW_SIMILAR_TAGS`）視為易混淆，歸為同一族；族內各概念輪流出題。不相似的概念各自成族、依序排。
3. 標籤含「單字、詞彙、生字、片語、字彙、vocab、spelling」的是單字類：永遠自成一族，同一組集中練習。

**限制**：相似度只看標籤文字，看不出「用詞不同但容易混淆」的概念。規格要求的「交錯組對集中組、延遲 ≥7 天」對照量測**沒有做**（沒有分組，也沒有記錄每次複習的歷史）。測試：`api/test/services/reviewSchedule.test.ts`、`review.test.ts`。

#### 22.52.3 考試倒數與衝刺排程（P1-22；migration 0001_init.sql）

**倒數哪些日期**（60 天內，只有學生本來就看得到的）：自己在 App 寫下的考試日期（`study_exams`，只有本人看得到）、自己的補考時段、所屬課程已發布作業的截止時間。**老師排程但尚未開放的考試不列入**：學生目前看不到它，倒數不能成為洩漏管道。只有標題與時間，沒有題目。

**時段規則**（`services/learning/plan.ts`，台灣時間）：考試與補考在 14、10、7、5、3、2、1 天前各排一小時；作業在 2、1 天前。時段優先用學生選的提醒時間，撞到課表（課程上課時間與自訂課表）就往同一天後面找（最晚 21:00 開始），再往前找（最早 08:00），整天都滿就跳過。一天最多一個時段，兩個日期同一天時給比較近的那個。

| 路由 | 回應 |
|---|---|
| `GET /me/study-plan` | `{events: [{id, kind: exam\|makeup\|assignment, title, course_title, at, days_left}], sessions: [{start_at, end_at, event_id, title}]}` |
| `GET /me/study-plan.ics` | 尚未過去的時段與各日期的 `text/calendar` 檔（一次性匯入；不加進訂閱連結） |
| `POST /me/study-exams {title, exam_at}` | 201 `{id, title, exam_at}`；未來的日期最多 50 個（`review.errTooManyExams`） |
| `DELETE /me/study-exams/{id}` | 204；不是自己的 404 |

**提醒**：沿用 §22.52.1 的同一則每日提醒（同一個開關、同一個時間、每天最多一則）。當天有考試或補考的複習時段時，即使沒有到期題目也會發，內容帶「「名稱」還有 N 天」。

**App**：`/study` 的「考試倒數」（新增／刪除日期、建議時段、下載 .ics）；首頁卡片顯示最近一場考試的倒數（作業已在首頁待辦，不重複）。規格的「7 日留存與開啟率基線」沒有量測。

**測試**：`api/test/routes/studyPlan.test.ts`、`test/features/study/study_page_test.dart`。

#### 22.52.4 課後學習報告、前後測、課堂節奏時間軸（P2-5、P2-7；不需 migration）

以既有的 `class_sessions`（點名或播題時自動建立）為一堂課。**只有教職員**看得到，只計**已結束**活動目前那一輪、不含試聽生；全部是班級加總，不含任何人。

| 路由 | 回應 |
|---|---|
| `GET /courses/{cid}/class-sessions` | `{items[≤50]: {id, date, started_at, ended_at, activity_count}}`，新的在前，只列有已結束活動的 |
| `GET /courses/{cid}/class-sessions/{sid}/report` | `{session, students, participants, participation_rate, correct_rate, timeline: [{activity_id, title, kind, anonymous, group, opened_at, closed_at, minute, answered, participation_rate, correct_rate, suppressed}], misconceptions[≤10]: [{label, picks}]}` |
| `GET /courses/{cid}/learning-gain?pre={aid}&post={aid}` | `{pre, post, status: ok\|insufficient_data\|not_comparable, matched, pre_rate, post_rate, gain}` |

- `timeline` 按開放時間排，`minute` 是距該堂開始的分鐘數。小組活動不算個人參與率（`null`）。
- 整堂參與人數只累計**具名、個人作答**的活動（匿名活動不說是誰，整堂都匿名時為 `null`）。
- 匿名活動作答不到 5 人：`suppressed: true`、不給答對率，也不進整堂答對率與迷思排行。
- 前後測：同一課程兩個已結束活動，只算兩邊都作答的人；各人分數＝有正解題目的答對比例；`gain = (post − pre) / (1 − pre)`（前測已 100% 時為 `null`）。不到 5 人 `insufficient_data`；匿名設定不同或小組作答 `not_comparable`。

**App**：教師的作答統計頁「課後報告」。**限制**：報告是打開時即時計算，不另存、不寄送；目前只在畫面上看，沒有匯出。

**測試**：`api/test/routes/classReport.test.ts`、授權矩陣；App `test/features/study/class_report_test.dart`。

### 22.55 值得查看的作答：作答異常與快速猜測偵測（P1-21，不需 migration）

結束的考試裡，作答方式和全班明顯不同的考卷，列給教職員看，附上數字。**只是提示**：不是作弊判定，不自動扣分，不改任何成績或統計，學生看不到。只用規則與統計，不接 LLM。

`GET /activities/{aid}/answer-patterns`（教職員：任課老師、助教；`Cache-Control: private, no-store`）。只適用考試（其他活動與任何匿名活動 `409 exam.errNotExam`），而且要已結束（`live.errStillOpen`、`live.errSettling`、`live.errNotClosed`）。

```json
{"activity_id": "…", "run_no": 1, "status": "ok|insufficient_data", "paper_count": 30, "min_papers": 10,
 "students": [{"user_id": "…", "display_name": "…", "seat_no": 3, "student_no": "…", "reasons": [
   {"code": "fast", "seconds_per_item": 2.1, "class_median_seconds_per_item": 38.5, "correct": 4, "scored": 20},
   {"code": "same_position", "run_length": 12, "position": 3, "correct_in_run": 2},
   {"code": "reversed_difficulty", "easy_correct": 1, "easy_count": 10, "hard_correct": 8, "hard_count": 10}]}]}
```

`students` 只含有理由的人，依座號排（不是嚴重程度排行）。交卷少於 10 份時 `insufficient_data`、清單為空。只看已交的考卷，不含試聽生。

| 規則 | 條件（常數 `ANSWER_PATTERN`） |
|---|---|
| `fast` 作答時間很短 | 答了至少 8 題；（交卷時間 − 開卷時間）÷ 作答題數 < 8 秒，**且** < 全班中位數的 35% |
| `same_position` 連續同位置 | 單選題（至少 3 個選項）依**學生看到的**題序與選項順序（用 `order_seed` 還原亂序），連續至少 8 題選同一個位置，且其中答對不超過一半 |
| `reversed_difficulty` 難易顛倒 | 自動計分題至少 10 題、對錯各至少 3 題、題目答對率相差至少 0.3；normed Guttman errors ≥ 0.65（0 = 完全照難易順序，0.5 = 無關，1 = 完全相反）。答對率只算考卷上有該題的人（抽題） |

- **不儲存**：讀取時從 D1 算，沒有新表，所以不影響資料匯出、帳號刪除與合併。作答路徑（CourseLive）沒有任何改動。
- **做不到的**：考試是整卷一次交，沒有每題作答時間，也沒有改答紀錄，所以 `fast` 看的是整卷平均，「改答行為」沒有納入。開卷時間不明（沒開卷就交）時不判斷速度。離開畫面的時間不扣除（看監控紀錄，§22.28）。
- **驗收**：`api/test/services/answerPatterns.test.ts` 以固定種子產生 100 班模擬資料（每班 54 位依 Rasch 模型作答的一般學生，加上快速猜測、直線作答、難易顛倒各 2 份）：召回率分別為 100%、99.5%、100%，一般考卷被列出的比例 0.2%。這是模擬資料，門檻還沒有用真實考試校準。

**App**：考試統計頁的「值得查看的作答」（`/courses/{cid}/activities/{aid}/answer-patterns`），頁首固定標明僅供複查、不代表作弊、不影響分數；每個理由用白話附數字，可直接打開該生考卷。

**測試**：`api/test/services/answerPatterns.test.ts`、`api/test/routes/answerPatterns.test.ts`（含「呼叫前後作答與成績完全相同」、學生 403）、授權矩陣；App `test/features/stats/answer_patterns_test.dart`。

### 22.53 新題型與公式（P1-7、P1-5、P1-6）

#### 22.53.1 LaTeX 與化學式（P1-7；只改 App）

- **儲存**：題目與選項仍是純文字，伺服器、匯入匯出、複製、考卷、補交佇列都不變；公式只在顯示時排版。舊版 App 看到的是原始碼。
- **分隔符號**：行內 `\( … \)`，獨立 `\[ … \]` 或 `$$ … $$`，化學式可直接寫 `\ce{ … }`。**單一 `$` 不是分隔符號**，「NT$100」與既有題目的顯示不變。沒有公式的文字就是原本的 `Text`。
- **排版**：`flutter_math_fork`（KaTeX 的 Dart 實作，Apache-2.0）在畫布上繪製，字型隨附（`font-src 'self'` 即可，不改 CSP）；沒有 HTML、不發任何網路請求，套件不支援 `\href`、`\includegraphics`。解析失敗時顯示原始碼。
- **限制**（`math_syntax.dart`）：單一公式 600 字元、每段文字 40 個；含 `\def`／`\newcommand`／`\let`／`\rule` 等巨集定義或任意尺寸指令者不排版。
- **mhchem**：套件沒有 `\ce`，`mhchem.dart` 把常用子集轉成一般 TeX：下標、電荷、同位素、係數、狀態符號、鍵（`-`、`=`、`#`）、水合物（`*`）、反應箭頭（`->`、`<-`、`<->`、`<=>`，可帶 `[上][下]` 標籤）、`v`／`^`。其餘 mhchem 語法不支援。
- **Web 大小**：排版器以 `deferred as` 載入（約 750 KB 的獨立分段，第一次遇到公式才下載）；`main.dart.js` 增加約 30 KB。KaTeX 字型約 660 KB 列在 FontManifest，Web 啟動時會下載。
- **版面**：套件的根號、箭頭、括號用 `LayoutBuilder`，不能回答 intrinsic size；`math_render.dart` 以估計值回答（只影響詢問 intrinsic 的父元件），`VoteBars` 改用 `Stack` 不再用 `IntrinsicHeight`。投影的題幹有公式時改為整塊等比縮小。
- **範圍**：作答、考卷、投影、老師主控台、回顧、批改、題目健檢、考試統計、挑題、匯入預覽；題目編輯器有即時預覽。清單標題（由題幹推得）仍顯示原始碼。

#### 22.53.2 圖片熱點題（P1-5；migration 0001_init.sql）

- **儲存**：`activity_items.type` 的 CHECK 只允許原本四種，重建資料表會連帶清掉 `item_options`，所以不重建：新題型存成 `type = 'text'`，真正題型在 `ext_type`，定義（含正解）在 `spec_json`。API 一律以 `coalesce(ext_type, type)`（`db/itemType.ts`）回傳 `hotspot`。migration 只加欄位，可先於新 Worker 套用。
- **題目**：`items[].type = 'hotspot'`，圖片就是 `media_file_id`（沿用既有的授權下載與 SEB 保護，沒有新的讀檔路徑），`items[].hotspot = {aspect, tolerance, regions[]}`；區域是 `{shape:'circle', x, y, r}` 或 `{shape:'rect', x, y, w, h}`，座標為圖片比例（x、w、r 以寬、y、h 以高），`aspect` = 高 ÷ 寬，`tolerance` 0～0.1（以寬計）。最多 10 區。可播放需要圖片；考卷另需至少一區（無區域＝沒有正解的「你會點哪裡」）。
- **正解保護**：`hotspot` 整個欄位只給老師，或與其他題型的正解同一條件下（公布後）給學生；即時推播、快照、考卷、下載我的資料都不含。
- **作答**：`{point:{x, y}}`（0～1，伺服器取四位小數）。伺服器判定落點是否在任一區域或其容許範圍內；考卷得滿分或 0。離線補交佇列照舊（同一個 `Answer`）。
- **統計**：`stats.items[].points = [[x, y], …]`，依座標排序、不含作答者；學生看到的時機與選項票數相同。投影在公布前不畫落點也不畫區域。
- **其他路徑**：複製（單題、整門課、跨課挑題）帶 `ext_type`／`spec_json`；題目健檢視為有正解的題目；成績匯出寫成「[圖上位置] 左 x%、上 y%」；公開試玩不支援；CSV 匯入不支援，列錯誤 `qimport.validation.typeNeedsEditor`。

#### 22.53.3 參數化數值題（P1-6；沿用 migration 0001_init.sql）

- **題目**：`items[].type = 'numeric'`，題幹用 `{{a}}` 代入變數；`items[].numeric = {variables:[{name, min, max, step, decimals}], formula, tolerance:{mode:'abs'|'rel', value}}`。變數最多 8 個，名稱英文字母開頭、不可與函式或常數同名；每個變數最多 100,000 種取值。儲存同熱點題（`ext_type` / `spec_json`）。
- **公式**：伺服器自寫的解析器（不使用 eval）：`+ - * / ^`、括號、`pi`、`e`、`sqrt abs ln log exp sin cos tan asin acos atan round floor ceil min max`；最長 200 字、有巢狀深度上限。存檔時任一組數值算不出有限結果就拒絕（`activities.validation.numericNotFinite`）：組合數 5,000 以內全部檢查，超過則檢查兩端極值與 300 組抽樣；抽樣漏掉的情況在作答時一律判錯。
- **誤差**：`abs` 為 |作答 − 正解| ≤ value；`rel` 為 ≤ value × |正解|（0.01 = 1%），正解為 0 時等同要求剛好 0。正解是整數（2^53 以內）時原樣保留，其他取 12 位有效數字（若會因此把非整數變成整數，例如 10^12 / 3，則不取位）。連續加減後只剩二進位小數的捨入（不超過過程中最大數的 1e-14，例如 0.1 + 0.2 − 0.3）視為 0，全為整數的加減除外；`sin`、`cos`、`tan`、`ln`、`log`、`acos` 在零點附近亦同（例如 `sin(pi)`）。誤差為 0 時的「相等」：正解是整數時為 1e-9 × min(1, |正解|)；其他為 1e-9 × max(1, |正解|)，但不超過 |正解| 的百萬分之一（所以 0 不等於 4.8e-19）；誤差範圍含兩端。
- **每人的數值**：由 `活動 id : run_no : 作答者（u:使用者 或 g:小組）: 題目 id : 變數名` 的雜湊決定，不需另存即可重現；重新開放（新 run）會換一組。題目開始後內容鎖定，所以不會中途改變。
- **稽核與重算**：接受作答時把當時的數值寫進 `answer_json = {number, vars}`；判分只看這份紀錄與題目公式，任何時候重算結果相同。學生送出的 `vars` 會被拒絕。
- **學生端看得到什麼**：只有代入自己數值的題幹（`GET /activities/{aid}`，沿用 SEB 與考卷的所有限制）；公布後多一個 `expected`（自己這組的正解）。變數範圍、公式、容許誤差永遠不送到學生端。即時推播與快照送到每位學生的那一份，也已代入他（分組作答時是他那組）自己的數值，鑰匙到他手上時同樣多一個 `expected`，所以全班開題不必再走 REST；只有分組作答但還沒有組的學生仍拿到樣板與 `pending_values: true`，App 看到後改走 REST。教職員的推播仍是樣板。活動標題裡的 `{{…}}` 對學生顯示為 `?`。
- **限制**：不可匿名（數值會認出作答者，`activities.validation.numericNotAnonymous`）；公開試玩、CSV 匯入不支援；統計只有作答數與答對數（各人題目不同，答案分布沒有意義）。考試結束後不支援修改公式重算（既有的「改正解」只支援考卷文字題）。
- **預覽**：`POST /courses/{cid}/numeric-preview`（課程教師／助教）`{prompt, numeric}` → `{samples:[{values, prompt, answer}]}` 三組，不寫入任何資料。

#### 22.53.4 不認識的題型

- 對這些題型送出文字答案一律回 `live.errInvalidAnswer`，不會存下任何答案。
- App 遇到不認識的題型顯示「請更新 App」，不顯示輸入框、不能送出。

### 22.54 開放答案分群（規則版，不接 LLM、不用嵌入模型）

三個功能共用 `app/lib/features/clustering/answer_clusters.dart`，全部在老師的裝置上算。伺服器端沒有分群程式、沒有新的 Durable Object 方法，作答路徑多不出任何 D1 查詢。

**分群規則**：答案取前 200 字，全形轉半形、轉小寫、去標點；漢字取單字（權重 0.35）與相鄰兩字，先去掉「的、了、是、會」等虛詞；拉丁詞與數字整個算。以 TF-IDF 向量的 cosine ≥0.3 併入最接近的群；只有一則的群進「未分類」。否定（不、沒、無、非、未、not…，排除「非常、不同」等）、出現的數字、增減方向詞（增加／減少、上升／下降…）任一不同，就不會自動放在同一群。最多比 1,000 則，超過的顯示則數。

**效果上限**：只看得到共同用字。換一種說法（同義詞、簡稱、中英混用）會分開；用了同樣的詞卻講錯的答案會混在一起；清單外的反義詞（例如「膨脹／收縮」）分不出來。所以結果一律由老師看過、可改。

#### 22.54.1 即時分群工作台（P1-15，只改 App）

即時主控台的簡答題在文字雲下方有「分群」→ `/courses/{cid}/activities/{aid}/clusters?item=`（讀取用既有的 `GET /activities/{aid}/responses`，學生沒有權限）。

- 每群顯示則數、代表答案、共同詞與次數；另列未分類池與占比，可一鍵指派到最接近的群。
- 老師可拖曳（長按）或用選單合併群組、把單則移到別群／拆成新群／丟回未分類、加自訂關鍵詞（含該詞的答案先歸成一群）。關鍵詞或手動合併造成否定、數字不一致時，該群顯示提醒。
- 畫面上一律不顯示姓名，不論活動是否匿名。
- 只在開頁與按「重新抓取答案」時讀資料，不跟著即時推播重抓。手動改過的群組保留，新答案併入最接近的群。
- 「投影釘選的群組」開本機的全螢幕投影頁。分群結果與釘選只存在這次執行的 App 記憶體裡，不同步到其他裝置（手機遙控器看不到），重開就沒有。
- 「轉成追問投票」把代表答案帶進單選題草稿，老師改寫後建立（用既有的建立活動 API，不自動開放）。原題停止作答前不能用。

**還沒量**：教師回報的分群可用率（≥70%）。300 則的分群時間有單元測試（遠低於 10 秒）。

**測試**：`app/test/features/clustering/`。

#### 22.54.2 短答分群批改（P2-14，只改 App）

考試批改頁「逐題」模式的簡答題多一個「依相似答案分群批改」開關（預設關）。

- 每群可輸入一個分數按「填入本群（草稿）」：只填進成員的分數欄，**不送出任何請求**；老師按頁面原本的「儲存」才走既有的 `grades:bulk`（`grade_rev` 樂觀鎖、稽核、重算總分都不變）。系統不會自己給分。
- 不覆蓋：已手動批改的、標準答案已給分的（分數 >0）、這次老師自己改過的欄位。
- 每次填入可復原（儲存後也能復原成原值再儲存一次）；每個人的分數欄照常可個別改。
- 群內否定、數字或增減方向不一致時（只會來自手動合併），填入前要再確認。
- 分群調整同 §22.54.1，只在記憶體。

**與規劃文件的出入**：06 文件寫「首版僅形成性作業，正式考試批次套分不做」，但 UniCou 目前只有考試能對簡答題評分（題組、單題沒有分數，作業只收檔案），也沒有形成性／總結性的區分。這裡的做法是「草稿＋逐群確認＋老師按儲存」，不是系統批次套分；是否要在驗證前先對考試隱藏，由產品決定。**200 份真實短答的誤群率 <10%、省時 ≥40% 都還沒驗證。**

**測試**：`app/test/features/grading/cluster_grading_test.dart`。

#### 22.54.3 匿名自我解釋與理由分群（P2-20，migration 0001_init.sql）

單一的單選／複選題（與 §22.49 信心度同一範圍：`question`／`quick`、個人作答）可開「請學生寫一句理由」（主控台開關，作答中也能開關，預設關）。

**學生端**：送出按鈕上方多一格選填、最多 30 字的理由，並寫明「老師看到的理由不顯示姓名」。只讀得到自己的理由；沒有任何看別人理由的路徑。

**儲存**：放在 `responses.answer_json` 的 `reason`，旗標在開題時讀進 CourseLive 設定，**作答時不多查 D1**。逐筆作答輸出（主控台、投影、`/responses`、複習頁、匯出）一律拿掉；本人的 `my-response` 與「下載我的資料」才看得到。

**API**（都限課程教職員）：

| 路由 | 內容 |
|---|---|
| `PUT /activities/{aid}/reasons` | `{enabled: boolean}` → `{enabled}`；不支援的題型回 `learning.errNotSupported`；課程須未封存 |
| `GET /activities/{aid}/reasons` | `{activity_id, status, supported, enabled, minimum: 3, count, results:[{reason, option_ids \| null}]}` |
| `POST /activities/{aid}/responses` | 多收選填 `reason`（去頭尾空白、≤30 字，超過回 400 `explain.validation.reason`）；沒開時忽略 |

**兩輪投票（§22.49）**：理由跟著寫它的那一票。第二輪沒寫理由時，列表仍用第一輪的理由與當時選的選項。

**匿名規則**：`results` 沒有使用者、作答 id、姓名、時間，依文字排序；題目 `closed` 之前 `count` 是 null（看不到理由陸續冒出來的時間點）；少於 3 則時只給則數。某個選項組合的理由少於 3 則時 `option_ids` 為 null；被遮掉的合計仍少於 3 則時，再從最小的組合遮起，直到遮住的至少 3 則。**限制**：理由的文字本身可能透露身分（自稱、特殊用語），這個擋不住。

**分群**：`…/clusters?source=reasons`，同 §22.54.1 的工作台，每群多顯示各選項的則數；老師釘選代表理由投影。

**還沒量**：分群教師可用率 ≥70%。30 字的理由很短，共同用字少，未分類比例預期比長答案高。

**上線**：先套 migration 0001_init.sql（只新增一張表），再部署 Worker 與 App。舊版 App 不送 `reason`，行為不變。

**測試**：`api/test/routes/reasons.test.ts`、授權矩陣；App `test/features/clustering/reasons_test.dart`。

### 22.58 成績更正、公布版本、逐題依據與申訴（P1-24；migration 0001_init.sql、0044_score_versions_appeals.sql）

**範圍**：只做考卷（`kind='exam'`）本輪、已結束（`closed`）且沒有補考正在進行時的更正；開放中回 `exam.errKeyWhileOpen`。封存課程也可以做。權限同 §22.31 改正解（owner、TA）。公布版本、學生的逐題依據與申訴見 22.58.5～22.58.7。

#### 22.58.1 三種操作

| op | 單選 | 複選 | 有正解的文字題 | 人工批改的文字題 | 熱點 | 參數數值 | 圖片作答 |
|---|---|---|---|---|---|---|---|
| `set_key` 改正解 | 一個選項 | 可 | 可 | 可（變成有正解） | 重畫區域 | 改公式、誤差（變數不可改） | 不可 |
| `add_accepted` 新增多解 | 任選其一即對 | 不可 | 多一行答案 | 不可 | 多加區域 | 不可 | 不可 |
| `full_credit` 整題送分 | 可 | 可 | 可 | 可 | 可 | 可 | 可 |

不可的組合回 409 `exam.errCorrectionUnsupported`。複選的「多解」需要第二組完整答案，現有正解格式放不下。熱點圖的長寬比不可改。

- 單選有多個正解時，選中任一個即對（`policies/choice.ts` 的 `choiceCorrectness`，DO 即時判分、考卷判分、複習共用）。沿用這種題目開放或排程時不會被「單選只能一個正解」擋下；但在編輯器重新送出整題仍會被擋。
- 送分記在 `activity_items.full_credit_run = run_no`：有交卷且拿到該題（含抽題）的人都得滿分，**空白作答也算**；沒交卷的人不算。答對／答錯紀錄不變。重開新的一輪後送分失效，改過的正解則保留。對同一題再做 `set_key`／`add_accepted` 會取消送分。清除送分題的人工分數時回到滿分。
- 之後的補考從 D1 重建考卷，會用更正後的正解與送分。

#### 22.58.2 試算與套用

`services/exams/corrections.ts` 的同一個 planner 供兩者使用。

- 試算只讀不寫。回傳 `digest`，涵蓋活動版本、輪次、題目、更正內容、所有作答的版本與批改版本、各卷總分、名單是否凍結。
- 套用需帶 `Idempotency-Key`、`digest`、`reason`（1～200 字）。`digest` 不符回 409 `exam.errCorrectionStale`；同一 key 重送回原結果（`replayed: true`，標頭 `Idempotent-Replayed`），同一 key 換內容回 `common.errIdempotencyMismatch`。
- 寫入是一個 D1 batch：先鎖住考卷，再依 id 順序鎖住本輪所有作答（同時進行的批改先完成，之後的批改要等這個 batch 結束；整班批改也依 id 順序上鎖，不會互相等待），接著是帶條件的 `INSERT … SELECT`（再次檢查版本、狀態、作答指紋、凍結狀態），其餘每一句都以該筆紀錄存在為前提。不改 `responses.rev`。
- **上鎖順序**：所有會改分數的寫入（單筆批改、整班批改 T-EXAM-05、改正解 T-EXAM-07、成績更正）都依同一個順序取鎖：考卷 → 作答（依 id）→ 作答紀錄 `submissions`（依 id）→ 課程；用不到的一層略過，但不可倒過來，否則兩個請求可能互相等待而有一個失敗。為了別的事改到同樣這些列的寫入也照這個順序先鎖住再改：帳號合併與刪除（對同一個帳號一次只跑一個，用每個帳號一把的 advisory lock；不先鎖 `users` 那一列，因為老師申請、清除過期邀請、用代碼加入都是最後才改它；課程排在最後才鎖，因為點名、名單等寫入也是先鎖紀錄、最後才鎖課程）、清除過期邀請、快問快答結束後改正解。定時清除學號（22.69）同樣先改名單、再依 id 鎖課程，正被別人修改的成員留到下次。作答紀錄要先用**單獨一句**鎖住，再用下一句重算總分（`examScoresForSubmissions` 一次給這兩句）：READ COMMITTED 下每一句的快照在該句開始時決定，若由重算的 UPDATE 自己等鎖，等到之後加總的仍是對方提交前的分數，同時批改同一份考卷不同題的人就會有一方的分數沒算進總分。改正解也因此先鎖住該題本輪所有作答（含人工批改的），才重算自動分。
- **人工分數**：預設保留。試算列出「更正後分數會不同」的人工批改作答，只有列在 `override_manual` 的才取代（並清掉批改人與時間，紀錄保留原分與原批改人）。
- **名單凍結（§22.43）**：凍結只固定名單、不固定成績，所以允許更正，但必須帶 `acknowledge_frozen: true`，否則 409 `exam.errCorrectionRosterFrozen`；紀錄標記 `roster_frozen`。
- 已下載的匯出檔不會改變；之後產生的匯出用新分數（送分的空白作答也會出現在題目欄）。
- 沒有「復原」：要改回就再做一次更正。
- App：試算進行中鎖住所有正解欄位，套用送出的內容就是畫面上這份試算的內容；改採手改分數的重新試算失敗時，勾選回到畫面上試算所用的狀態。

#### 22.58.3 紀錄、學生端、通知

- `score_corrections`（誰、何時、理由、更正前後的正解）與 `score_correction_changes`（每張受影響考卷的題分、總分前後、被取代的人工分）。另寫稽核 `exam.score_correction`。
- 學生只拿得到自己的列：題號、操作、理由、題分與總分前後；不含正解、操作者與他人資料。成績公布且考卷為結束狀態時才有。
- 通知事件 `regrade`：只在成績已公布時，推給總分有變的在學學生，不含分數；偏好鍵 `score_change`（預設開）。每次更正每人一則。
- 資料下載含本人的 `score_corrections`。帳號合併會一併改掛。帳號刪除時保留（屬課程成績紀錄）。複製課程／考卷不帶送分狀態。

#### 22.58.4 API

| 端點 | 說明 |
|---|---|
| `POST /activities/{aid}/items/{iid}/corrections:preview` | 教學人員。`{change, override_manual?: uuid[]}` → `{item_id, op, run_no, points, key_before, key_after, revealed, roster_frozen, pending_windows, no_change, counts, students[], digest}`；限流同批改 |
| `POST /activities/{aid}/items/{iid}/corrections` | 教學人員，需 `Idempotency-Key`。另帶 `reason`、`digest`、`acknowledge_frozen?` → `{correction, replayed}` |
| `GET /activities/{aid}/corrections` | 教學人員：`{results, versions}`（完整紀錄、本輪公布版本）；學生：`{results, questions, appeals_until}`（自己的變動、逐題依據與自己的申訴） |
| `POST /activities/{aid}/items/{iid}/appeals` | 學生本人，`{category: 'key'\|'grading'\|'other', text}`（10～1000 字），可帶 `Idempotency-Key`，10/min → 201 |
| `GET /activities/{aid}/appeals` | 教學人員：`{enabled, results}`，待回覆的在前 |
| `PATCH /activities/{aid}/appeals/{id}` | 教學人員，`{decision: 'accepted'\|'rejected', text}`（`rejected` 必填 `text`） |
| `PUT /activities/{aid}/appeal-settings` | 教學人員，`{enabled}` |
| `POST /courses/{cid}/exports` | `exam_scores` 可帶 `params.version_no`，匯出該版本當時全班的分數 |

`change` 為 `{op:'full_credit'}`，或 `{op:'set_key'\|'add_accepted', option_ids? \| correct_text? \| hotspot?:{regions, tolerance?} \| numeric?:{formula, tolerance:{mode:'abs'\|'rel', value}}}`。
`counts`：`papers, answered, blank, changed, up, down, marks_changed, manual_kept, manual_replaced`。
`students[]`：`user_id, display_name, student_no, seat_no, auditing, answered, item_before, item_after, total_before, total_after, manual?{response_id, score, corrected, replace}`。

**已知限制**：`pending_windows`（尚未結束的個別補考）之後用新正解計分，但不在這筆紀錄裡。考試統計的單題平均不含空白作答拿到的送分（總分統計有含）。§22.31 的舊「改正解」端點照舊可用，但不會出現在更正紀錄。

**App**：考試主控台（已結束）與考卷頁（有待回覆時是按鈕，否則在選單）的「申訴（n）」、「檢討與批改」頁籤 → `/courses/{cid}/activities/{aid}/appeals`；考試統計頁的「成績更正」→ `/courses/{cid}/activities/{aid}/corrections`；學生在公布後的考卷頁看到自己的變動；帳號設定多一個通知開關。

**上線**：先套 migration 0001_init.sql（一個新欄位、兩張新表），再部署 Worker，最後 App。22.58.5～22.58.7 另需先套 0044（一個有預設值的欄位、三張新表），舊版 Worker 與 App 不受影響。

#### 22.58.5 公布版本

- **何時**：考卷為 `closed` 且 `revealed` 時，分數對學生可見。公布（含開放中先公布、結束時生效，以及補考結束）記 `published`；已公布的分數因更正、改正解（22.31）、單筆或整班批改而改變，記 `corrected`（成績更正另記 `correction_id`）。撤回公布期間的批改不記，下次公布時一併記入。
- **內容**：`score_versions`（活動、輪次、版本號 1、2、…、時間、操作者、原因、雜湊）與 `score_version_rows`（每張已交卷的卷：總分、各題分數含送分）。操作者為空表示結束考試時自動公布。
- **由資料庫寫入**（`services/exams/versions.ts`）：和改分數的寫入同一個 transaction，一句 `INSERT … SELECT`，雜湊用 SQL 的 `sha256()`；Worker 不讀任何分數。雜湊的正規文字是依 `submission_id` 排序、每張卷一行 `submission_id\t總分\t各題分數(jsonb 文字)`；用 `submission_id` 而不是使用者，帳號合併改掛後雜湊仍然相符。
- **沒有變動就不寫**：和「每張卷最後一次記下的分數」比對，全部相同就不新增版本。
- **單張卷的批改**：版本只含分數有變的卷（整班批改也只含有變的卷）；某一版的完整內容是每張卷在該版本號以前最新的一列。每一輪的第一版一定是完整的。
- **上鎖順序**：依 22.58.2，批改先鎖考卷那一列；公布與批改因此互相等待，後者一定看得到前者的分數，版本號也不會重複。
- **migration 之前就公布的考卷**沒有版本。之後第一次變動時寫下一個完整版本，原因是 `corrected`（記的是變動後的分數；變動前的沒有記錄）。第一版沒有可比較的前一版：API 的 `changed` 是 `null`，畫面不顯示卷數，學生的逐題依據不列任何變化（成績更正自己的紀錄照列）。
- **保存**：隨課程刪除；帳號刪除時和 `score_corrections` 一樣保留；帳號合併改掛，重複而丟掉的卷連同它的列一起刪。
- 教學人員在成績更正頁看到版本（時間、操作者、原因、幾張卷有變），並可匯出任一版的 CSV／XLSX。沒有「還原」。

#### 22.58.6 學生的逐題依據

併在 `GET /activities/{aid}/corrections`（考卷頁本來就讀的那一個請求）。成績已公布、考卷結束且 `review` 不是 `score` 時，每一題（抽到的題）回 `by`（`key` 依正解、`person` 人工批改、`full` 整題送分、`null` 尚無分數）、`changes`（各版本間這一題分數的變化與更正理由）。不回正解（正解仍只依考卷設定在題目上顯示），也不回批改人。

#### 22.58.7 申訴

- 對自己公布後考卷的某一題提出：類別（正解有誤／批改有誤／其他）與 10～1000 字。每人每題同時只能有一件待回覆（部分唯一索引）；回覆後，該題分數和回覆當下不同時才能再提。
- **期限**：含這張卷的最新版本起 14 天（`POLICY.EXAM_APPEAL_DAYS`；沒有版本時以首次公布時間起算）。教學人員可對單一考卷關閉（`activities.appeals_off`，預設開放）。封存課程唯讀。
- 回覆 `accepted`／`rejected`；**成立不會自動改分**，頁面在該件旁放批改與成績更正的按鈕。
- 通知：教學人員收站內通知 `exam_appeal`（每份考卷每天一則，不推播）；學生收 `exam_appeal_answered`（站內與推播）。兩者都只含考卷名稱，不含申訴內容。
- 只有本人與該課程的教學人員讀得到（目前沒有「不能批改的助教」這種權限，助教都能批改）。回覆寫稽核 `exam.appeal_answer`；開關申訴的值有改變時寫稽核 `exam.appeal_settings`。
- 個資：資料下載含本人的 `score_appeals`；帳號刪除時和作答一樣保留（課程紀錄）；帳號合併改掛。錯誤碼 `exam.errAppealPending`、`exam.errAppealUnavailable`、`exam.errAppealAnswered`。

**測試**：`api/test/routes/scoreCorrections.test.ts`、授權矩陣；App `test/features/exam/score_correction_test.dart`、`exam_answer_test.dart`。

### 22.56 題庫互通與匯入檢核（P1-3、P2-23；不需 migration）

#### 22.56.1 QTI 匯入（P1-3）

沿用 §22.27 的兩支匯入 API 與精靈，沒有新的資料表。`Content-Type` 是 `application/zip`（或 `x-zip-compressed`）、`application/xml`、`text/xml` 時當 QTI 讀（`services/activities/qti/read.ts`），其他照舊當 CSV／xlsx。

- **格式**：QTI 3.0 內容套件（`imsmanifest.xml` 列出的 item）；沒有 manifest 的 zip 取其中所有 item XML（無法解析的 XML 也列為一列，回報讀不出來；能解析但不是 item 的與 macOS 的 `__MACOSX/`、`._*` 略過）；也接受單一 item XML。2.x 的駝峰元素名（`choiceInteraction`）同樣讀得懂。QTI 1.x 回 `qimport.errQtiVersion`。每個 item 變成一個 `question` 活動。
- **題型**：

| QTI | UniCou |
|---|---|
| choice，`cardinality=single`（含是非題） | `single` |
| choice，`cardinality=multiple` 或 `max-choices≠1` | `multi` |
| text entry（一個填空；句中的空格顯示為 `____`） | `text`；可接受答案見下方「填空答案」 |
| extended text | `text` |
| 其他題型、一題多個作答欄位、沒有作答欄位 | 該題不匯入，預覽寫出原因 |

- **正解**：QTI 3.0 以 `correct-response` 為準；沒有時看 `mapping`，單選取分數最高的選項（同分時該題不匯入，回報 `singleOneCorrect`，QTI 1.2 亦同），多選取所有正分選項。QTI 1.2 中 `setvar action="Subtract"` 的條件不算正解；單選取分數最高的條件（部分給分不算），多選保留所有正分選項。
- **內容**：標記一律轉純文字（`script`／`style` 連內容丟掉；`<sup>`／`<sub>` 轉 `^`／`_`）。MathML 有附 TeX（`annotation encoding="application/x-tex"`）時轉成 §22.53.1 的 `\( … \)`；沒有附的題目不匯入（拿掉標籤後的字元會讓題目變成另一題）。
- **圖片**：題幹與每個選項各取第一張，依檔頭（`sniff`）限 jpeg／png／webp／heic、≤10 MB。提交時走 §22.31 的做法：先寫 `pending` 的 `files` 列（`item_media`／`option_media`）、放進 R2，再和題目同一個 batch 改為 `committed`；中途失敗由既有的上傳清理刪掉。只有圖片的選項補上 alt 或字母當文字。
- **填空答案**：填寫進 `correct_text`（22.31：一行一個、不分大小寫、全對全錯）。QTI 2.x／3.0 取 `correct-response` 與 `mapping` 中分數最高的答案；QTI 1.2 取該空 `respcondition` 中分數最高的 `varequal`（可多個）。下列不寫入、列入警告，不猜測：部分給分的答案、區分大小寫且含大小寫字母的答案（`case="Yes"`／`case-sensitive`）、含換行的答案、超過答案數或字數上限（整組不寫）、一題多個空格、簡答申論題的參考答案、只寫在 1.2 `title` 裡的答案。個人題庫匯入保留答案（放不進去的以 `textKeyUnsupported` 列出）；課程匯入建立的是單題，只有考卷能存正解，因此全部以 `textKeyDropped` 列出、不寫入。
- **不靜默遺失**：預覽每題帶 `errors[]`（不匯入）與 `warnings[] {code, detail?}`（匯入但少了這部分）：`textKeyDropped`、`textKeyUnsupported`、`imageDropped`、`extraImageDropped`、`optionLabelAdded`、`feedbackDropped`、`mediaDropped`、`titleAsPrompt`。預覽回應多 `format: 'sheet' | 'qti'`；QTI 列多 `source`、`has_image`、`options[].has_image`。
- **提交**：CSV／xlsx 仍是全有或全無。QTI 套件通常沒辦法由老師改檔，所以 `?skip_invalid=1` 時匯入可匯入的題目，回應多 `skipped`；沒帶而有錯誤時照舊 422。

**不可信輸入**：

| 風險 | 做法 |
|---|---|
| XXE、實體展開 | 自寫的 XML 讀取器（`lib/xml.ts`）：出現 `<!DOCTYPE`／`<!ENTITY` 就拒絕；只解五個內建實體與數字參照；深度 64、節點 20,000 |
| 解壓炸彈 | 上傳 ≤20 MB、≤1000 個檔、單一 XML ≤512 KB（直接上傳單一 XML 也一樣）、XML 合計 ≤4 MB、解開合計 ≤40 MB（解壓前依宣告大小檢查）；超過回 `qimport.errTooLarge` |
| zip slip、SSRF | 只在記憶體裡解開，R2 key 由伺服器產生；圖片參照只在 zip 內解析，`..` 跳出根目錄、絕對路徑、反斜線、任何 URL（含 `data:`）一律不用，伺服器不發任何請求 |
| 假圖片 | 依檔頭判斷型別，不看副檔名；SVG、GIF 不收 |

題數上限同 CSV（200），圖片最多 100 張。

#### 22.56.2 QTI 匯出

`GET /courses/{cid}/question-exports/qti?folder_id=`（課程教師／助教，封存課程也可以；10/min；寫稽核 `activity.export_qti`）→ `application/zip`，QTI 3.0 內容套件：`imsmanifest.xml`、`items/{item_id}.xml`、`media/{file_id}.{ext}`、`export-report.txt`。header `X-UniCou-Exported`、`X-UniCou-Skipped`。zip 邊產生邊送出，記憶體裡一次只有一張圖。

- 範圍：課程所有未刪除活動的題目（同儕互評除外），題組與考卷拆成單題。單選、多選、問答；考卷填空題的標準答案以 `correct-response`＋`mapping` 帶出；匯回個人題庫會保留（22.56.1）。
- 不匯出（列在 `export-report.txt`）：上傳圖片作答、圖片熱點、參數化數值、沒有題幹的題目。章節、標籤、迷思標籤、詳解、配分、活動設定與「其他」選項不在檔案裡。
- 上限 1000 題、300 張圖、200 MB，超過回 `qimport.errExportTooLarge`（可改選單一章節）；沒有可匯出的題目回 `qimport.errNothingToExport`。

**還沒驗證**：沒有用 Moodle 或其他產品實際匯出／匯入過檔案。測試用的是照 QTI 3.0 規格手寫的樣本，以及「匯出後再匯入結果相同」。Moodle 官方文件只提到舊版 QTI，沒有看到 3.0 支援；P1-3 的驗收「Moodle 匯出可完整匯入、匯出可被 Moodle 匯入」尚未達成。匯出的 XML 也沒有用 1EdTech 的 XSD 驗證。

**測試**：`api/test/routes/qti.test.ts`、授權矩陣；App `test/features/activities/question_import_test.dart`。

#### 22.56.3 外部題目匯入檢核（P2-23）

老師帶進來的題目（含校外 AI 產生的）走既有的匯入（CSV／xlsx／QTI），沒有另外的入口。固定字串規則，不接 LLM，題目與任何學生資料都不送出伺服器。**只是提醒，不擋匯入。**

預覽回應每題多 `checks: [{code, detail?}]`（`services/activities/importChecks.ts`；提交時不跑；有 `errors` 的題目不匯入，也不檢核）：

| `code` | 條件 | `detail` |
|---|---|---|
| `duplicateInFile`／`duplicateInFileKeyDiffers` | 和檔案裡較前面的題目題幹相同、選項相同（順序不拘）；後者是正解不一樣 | 那一題的列號 |
| `duplicateInBank`／`duplicateInBankKeyDiffers` | 同上，對象是本課程最新的 2000 題 | 那一題的標題 |
| `noKey` | 選擇題沒有正解（開放「其他」的調查題不報） | |
| `allCorrect` | 多選題全部選項都是正解 | |
| `conflictingOptions` | 兩個相同的選項一個是正解一個不是 | 選項字母 |
| `answerInText` | 題幹有「答案：B」這類字樣，或選項標著「（正確答案）」、✓ | |
| `optionPrefix` | 每個選項都依序自帶編號（A.、(1)） | |
| `markdown` | 含 `**粗體**`、程式碼圍欄或 `#` 標題 | |

「相同」只忽略全半形、空白、中文字旁的空格與句尾標點；大小寫、數字、符號保留。有圖片的題目不比重複。

P1-12 的兩條出題規則（正解顯著最長、選項幾乎相同）仍只在 App（`question_quality.dart`），匯入預覽套用同一個函式，所以和出題端的健檢一致。伺服器的檢核與這兩條規則對每種匯入來源都跑（含 Zuvio 單題檔與多檔合併、QTI、個人題目集；個人題目集沒有「和題庫重複」），Zuvio 題庫搬家時的健檢（P1-12）就是這一步。App 預覽固定顯示：「UniCou 不驗證 AI（或任何來源）題目的正確性，匯入前請老師逐題審閱」。

**不做**：事實正確性、雙重正解、詞彙洩漏等語意檢查。

**測試**：`api/test/routes/importChecks.test.ts`；App `test/features/activities/question_import_test.dart`。

### 22.57 課堂脈衝與關題決策卡（P1-19、P1-30）

全部是固定規則與計數，不接 LLM。

#### 22.57.1 30 秒課堂脈衝（P1-19，不需 migration）

和 §22.18 的課堂回饋放在一起（同一組路由、控制台同一列、學生端同一塊底部區域），差別是：回饋是學生隨時按、一直開著；脈衝是老師發起、30 秒、每人一次、三軸一起答。不計分、不進成績、不上投影。

- **三軸**：理解 `understanding: clear|partly|lost`、節奏 `pace: slow|ok|fast`、音量 `volume: quiet|ok|loud`。
- **API**：
  - `POST /courses/{cid}/live-feedback/pulse`（教職員）開始；進行中再按回傳同一次。
  - `POST /courses/{cid}/live-feedback/pulse/end`（教職員）提前結束。
  - `PUT /courses/{cid}/live-feedback/pulse/mine {understanding, pace, volume}`（學生）。三項必填，只有第一次算數；結束後 409 `feedback.errPulseOver`。
  - 教職員回應與快照 `pulse`：`{round, running: {ends_at, responders} | null, results: [{round, at, responders, counts | null, alerts}]}`；學生：`{round, running: {ends_at, answered} | null}`。學生拿不到任何加總。
- **推播**：`pulse.state {round, ends_at | null}` 給全班（開始、結束各一次）；`pulse.update {round, responders}` 只給教職員、最多每秒一次；`pulse.result` 結束時只給教職員。
- **匿名**：只存在 CourseLive，不寫 D1。學生的選擇直接加到計數器，沒有任何一列同時放著「誰」和「選了什麼」；判斷是否答過用「每次脈衝一個隨機鹽的 HMAC(user_id)」，結束時鹽與雜湊一起刪除。也不推任何只給本人的事件（事件緩衝區會留下誰、什麼順序）。進行中老師只看得到人數；加總在結束後才出現，不會一票一票跳。不到 5 人（`PULSE_MIN_RESPONDERS`）連資料庫都不留加總。限制：全班一致時（例如 5 人全選聽不懂）加總本身就說明了每個人。進行中持有該 DO 全部資料的平台人員，理論上可用鹽重算誰答過（看不出選什麼）。
- **提醒規則**（`pulseAlerts`，`POLICY.PULSE_*`；起始值，尚未用實際課堂資料回測）：聽不懂 ≥ 30% → 再講一次；太快 ≥ 40% → 放慢；太慢 ≥ 40% → 加快；太小聲／太大聲 ≥ 30% → 調音量。
- **趨勢**：保留本堂最近 20 次結果；下課、封存、刪課時清除。
- **App**：控制台「課堂回饋」列直接有「30 秒脈衝」按鈕，下方顯示倒數與人數，結束後是一句大字提醒、三軸百分比、各次「聽不懂」比例，可收起。學生端在底部出現三排按鈕，按完第三個就送出。
- **測試**：`api/test/do/pulse.test.ts`、授權矩陣三列；App `test/features/live/pulse_test.dart`。「發起到可作答 < 3 秒」只有一次廣播、沒有查詢，未做真實網路量測；教師質性回饋未收集。

#### 22.57.2 關題決策卡與重教驗證（P1-30，migration 0001_init.sql）

旗標 `DECISION_CARD_ENABLED`（預設 `"0"`；`GET /config` 的 `decision_card_enabled`）。關閉時下列路由一律 404、投影與控制台照舊、作答不受影響。適用範圍同 §22.49，且題目要有正解。

**和規格「關題後」的差異**：P1-2 的第二輪只能在題目還是 `open` 時開始（重開是新的一次作答，兩輪配不起來），所以老師按「收答，看建議」時不結束題目，而是進入 **held**：停止收件（寬限同關題，之後 409 `live.errHeld`）、取消倒數、全班收到 `held: true`，題目仍開著。之後三個按鈕走既有路徑。倒數自己跑完、或老師直接按結束的題目，控制台在看到題目結束時自動出卡，只是「討論」不能按。held 之後不能恢復收件（要嘛選一個動作，要嘛結束）。

**規則**（`services/learning/decision.ts`，純函數，閾值 `global_v1`；2026-12-10 定案，下稱 D1）：

- 分母：已加入＝停止作答當下「連線中的學生 ∪ 已作答的學生」，由 CourseLive 在停止時數一次（不在作答路徑上）；沒有記到時（題目在旗標開啟前就結束）改用課程學生數。
- 已答 < 12 或未答率 > 40% → 不給建議。否則答對率 > 70% 推進；35%～70% 同儕討論；< 35% 重講後驗證。
- 未答率 > 20% 且 ≤ 40%：照給建議，加「參與率偏低」。信心：已答 ≥ 30 且未答 ≤ 20% 高；12～14 低；其餘中。
- 最多人選的錯誤選項 ≥ 已答的 25%：卡片標出該選項（有 §22.41 迷思標籤就帶名稱，App 由教職員版題目資料對應，推播裡沒有標籤）。
- 較早的 P1-30 規格寫「未答率 > 20% 優先顯示疑似網路／參與問題」，和 D1 不一致；照後定案的 D1 做。
- 探索（30／65／30）與嚴謹（40／75／20）兩組影子建議只寫進紀錄。**沒有做**：任何閾值設定介面、D1 所述「覆寫達門檻後解鎖三預設」。

**API**（教職員）：

| 路由 | 說明 |
|---|---|
| `GET /activities/{aid}/decision` | `{card, repair}`，都可能是 `null` |
| `POST /activities/{aid}/decision` | 進行中的題目先 held，再算卡並寫入紀錄；回同上 |
| `POST /activities/{aid}/decision/action {action: discuss\|verify\|advance\|ignore}` | `discuss`＝開始 90 秒討論（§22.49.3）；`verify`＝`transfer/push`（§22.49.4）；`advance`＝公布答案並結束；`ignore`＝結束。回 `{action, verify_activity_id}`。一張卡只能處理一次（409 `learning.errNoCard`） |
| `PUT /activities/{aid}/decision/reason {reason}` | 改選其他動作後的選填原因：`threshold\|no_time\|understood\|explain_first\|bad_question\|other` |
| `GET /activities/{aid}/transfer/suggestions` | `{suggestions: [{activity_id, title, shared_misconceptions, shared_tags, same_folder}]}`，最多 5 題：同課、`ready`、可作驗證題者，依共同迷思標籤、共同題目標籤、同資料夾排序 |

`card`：`{round, thresholds_version, recommendation, confidence, low_participation, joined, answered, suppressed, correct_rate, nonresponse_rate, distractor: {option_id, rate, clustered} | null, sure_wrong, teacher_action, chosen_action, override_reason, actions: {discuss: bool, verify: {activity_id, title} | null}}`。匿名題作答不到 5 人時 `suppressed`，不給答對率與選項。

**修復判定**：`verify` 開出的題目結束後，它的 `repair` 是 `{source_activity_id, verdict, answered, correct_rate, cluster_rate}`。`repaired`＝答對率 ≥ 70% 且「原本最多人錯選的那個迷思」< 15%（以正規化後相同的迷思標籤找驗證題的錯誤選項）；找不到可比對的標籤時只看答對率（`cluster_rate: null`，畫面註明）。不到 12 人 `insufficient_data`。要不要再教由老師決定，系統不自動做任何事。

**紀錄**（`decision_cards`，每題每次開放每輪一列；重新開放沿用同一個 `run_no`，所以另用開放時間區分，舊紀錄保留）：D1 列的欄位、`teacher_action`（accepted／changed／ignored）、實際動作、原因、驗證題與修復結果、`closed_at`／`acted_at`／`verified_at`（閉環耗時）。只有加總，沒有任何使用者 id。P1-25 的證據累積尚未實作，目前紀錄就留在這張表；沒有匯出或報表介面。

**畫面**：控制台題目上方一個「收答，看建議」按鈕；卡片是一句建議（大字）、一句理由、三個直排按鈕（建議的那個是主按鈕）、一個略過。投影：作答中只顯示「作答中」與已作答人數，held 時顯示「老師確認中」。學生端 held 時顯示「作答已結束，老師確認中」。

**測試**：`api/test/services/decision.test.ts`（D1 全部邊界與影子計算）、`api/test/routes/decision.test.ts`（流程、驗證與修復、倒數結束、匿名、旗標關閉、300 筆作答出卡 < 1 秒）、授權矩陣；App `test/features/learning/decision_card_test.dart`。**沒有做**：真實部署環境的 300 人壓測與開／關 p95 對照、試點指標（接受率、綁定時間）。

### 22.59 排序診斷題（含 Parsons 步驟排序；P1-31 輕量版；migration 0001_init.sql）

老師寫 4～6 個步驟，學生排出順序；停止作答後看全班把哪兩步排反。**只做形成性診斷，不判對錯、不計分。**

#### 22.59.1 題目與儲存

- `items[].type = 'ordering'`，`items[].ordering = {steps: [{text}], interchangeable: [索引]}`。`steps` 的順序就是正解；每步 1～200 字、不可重複。`interchangeable` 是唯一一組「先後都算對」的步驟：相鄰、至少 2 個、不能是全部。沒有選項。
- 儲存：0132 的 `ext_type` 有 CHECK 只允許 `hotspot`／`numeric`，SQLite 不能放寬而不重建資料表，所以 0138 加 `activity_items.ext_kind`（`type = 'text'`，定義在 `spec_json`）。API 型別一律是 `coalesce(ext_kind, ext_type, type)`。之後的新題型用 `ext_kind`。
- 存檔時伺服器替每一步產生隨機 id（編輯器送來的 id 忽略），並打亂出一個 `shown` 順序，保證它不是任何一個正確順序。複製活動、整門課、跨課沿用。

#### 22.59.2 作答與正解保護

- 學生與即時推播拿到的是 `items[].cards = [{id, text}]`（依 `shown` 排列，全班相同）。`ordering`（正解順序、可互換組）只給老師，或公布後（與其他題型的正解同一條件）給學生。
- 作答：`{order: [步驟 id…], unsure?: 步驟 id}`，`order` 必須是每個 id 各一次；`unsure` 是「最不確定的一步」，最多一個。
- `responses.is_correct` 一律是 null、沒有分數，所以不進答對率、計分簿的各項成績、錯題複習與題目健檢。作答路徑只做排列檢查，不多查 D1。
- App：拖曳把手或每張卡片的上移／下移按鈕；移動過任一張卡片後才能送出。離線補交（§22.47）照舊（同一個 `Answer`）。

#### 22.59.3 診斷

停止作答後（不在作答中計算），`GET /activities/{aid}/stats` 與 `/review` 的 `stats.items[].ordering`：

| 欄位 | 定義 |
|---|---|
| `count` | 計入的作答數 |
| `steps[] {id, correct_count, unsure_count}` | 依正解順序。放對位置的人數（可互換組的步驟放在該組任一位置都算）；標為最不確定的人數 |
| `reversed_pairs[] {first_id, second_id, count}` | 正解中相鄰的兩步（可互換組與前後鄰居各成一對，組內不算）被排反的人數，取前 3、不含 0 |
| `distance {zero, one_two, three_plus}` | Kendall 距離（順序相反的步驟對數，組內的對不算）為 0、1–2、≥3 的人數 |
| `partial_credit_avg` | 順序正確的對數比例之平均（0～1），沒有作答為 null。只是預覽，不寫入任何分數 |

學生看得到的時機與其他統計相同（公布後）。老師主控台停止作答後顯示三張圖；投影要公布後才顯示（圖上的編號就是正解），之前只列打亂的卡片與作答數。主控台「同題重排」= 清除紀錄（開新的一輪）後立刻開放，一次按鍵、不另外確認；上一輪留在檢討頁。

#### 22.59.4 開關

`ORDERING_ENABLED`（`wrangler.jsonc` 預設 `"1"`）。其他值：建立、修改、開放、排程含排序題的活動回 400 `activities.validation.orderingDisabled`；`GET /config` 的 `ordering_enabled` 為 false，App 不提供這個題型。已經開放中的活動照常作答。

#### 22.59.5 其他路徑

| 路徑 | 行為 |
|---|---|
| 考卷 | 不可放（草稿也不行）：`exam.validation.orderingNotInExam`；跨課挑題選到排序題同樣拒絕。因此沒有 SEB 或考試計分的情況 |
| 成績更正（§22.58） | 一律 409 `exam.errCorrectionUnsupported`（含送分） |
| 資料匯出 | 成績匯出的回答欄寫成「步驟 → 步驟 → …（最不確定：…）」；下載我的資料是原始 `{order, unsure}` |
| QTI（§22.56） | 匯出時略過並列在 `export-report.txt`；匯入不支援 |
| CSV／xlsx 匯入 | 列錯誤 `qimport.validation.typeNeedsEditor` |
| 公開試玩 | 不支援 |
| 不認識的題型（§22.53.4） | 不認識排序題的 App 顯示「請更新 App」 |

**不做**：正式計分、多個可互換組或多組正解、縮排層級、干擾卡。

**還沒驗證**：手機完成率與時間、300 人同時送出的 p95 壓測（功能開／關對照）、教師出題時間與試點使用。

**上線**：先套 migration 0001_init.sql（只加一個欄位），再部署 Worker，最後 App。

**測試**：`api/test/routes/ordering.test.ts`；App `test/features/live/ordering_test.dart`。

### 22.60 第 4 週早期預警草稿與導師交接單（P1-28 窗口內版本；migration 0001_init.sql）

學習預警（22.23）每天自動檢查、一條規則一列，適合持續追蹤；期初要的是另一件事：把訊號按**學生**彙整成一份名單，讓老師逐一判斷，再把判斷結果交給導師。這裡加在 22.23 旁邊，不改它的排程、資料與管理後台統計。

- **草稿是即時計算的**：老師打開才算，沒有排程、不推播、不寫 `learning_alerts`。老師按下之前，沒有任何事發生在學生或導師身上。
- **訊號**（`services/alerts/earlyWarning.ts`）：
  - 沿用課程的預警設定與門檻：`consecutive_absence`、`absence_rate`、`answer_rate`、`overdue_homework`（各規則的開關照舊；整門課關閉預警時不列新名單，已做的決定保留）。
  - 新增 `correct_rate`（只在草稿用，固定值 `CORRECT_RATE`）：最近 10 題自動批改（`responses.is_correct` 非 null）的作答，至少 5 題且答對率 < 40%。組別作答依快照算給組員。
  - **不用** `grade`：加權總分無法追溯到特定紀錄，第 4 週時也只是出席與作答再算一次。
  - 匿名活動與互評不讀；只列 `countedStudents`（試聽生、已退選者不列，確認後才退選的也會從名單與交接單消失）。
- **可追溯**：每個原因帶 `records: [{type: 'attendance'|'activity'|'assignment', id, title, at}]`（新到舊，最多 20 筆，`record_count` 是總數）：缺席的點名單、沒作答的題目、答錯的題目、沒交的作業。
- **週次**：系統沒有學期行事曆，`week` 從課程最早一筆紀錄（已結束的點名、非匿名活動，或已過期限的作業）起算。草稿任何時候都能開；少於 4 週時畫面提示紀錄還少。
- **資料**：`early_warning_reviews`，每（課程、學生）一列，只有老師決定過才有：`decision`（`confirmed`｜`excluded`）、`reasons_json`（決定當下的原因與紀錄）、`note`（給導師的說明，最多 500 字）、`decided_by`、`decided_at`。刪除課程時由每小時清理移除；學生刪除帳號時，該學生的列（含老師寫給導師的說明）一併刪除；合併帳號時比照 `learning_alerts`（同課兩列保留校務帳號那列）。不在學生的個資下載裡（同 22.23）。
- **API**（owner、TA；學生 403、非成員與管理員依 `requireCourseRole`）：
  - `GET /courses/{cid}/early-warning`：`{enabled, since, week, counts: {pending, confirmed, excluded}, students: [{user_id, display_name, student_no, seat_no, decision, note, decided_at, decided_by_name, reasons: [{rule, value, threshold, total, record_count, records}], new_rules}]}`。待確認的在前、原因多的在前。已決定的學生顯示決定當下的 `reasons`；之後才成立的規則列在 `new_rules`。
  - `PUT /courses/{cid}/early-warning/{uid}`：`{decision: 'confirmed'|'excluded'|null, note?}`；`null` 改回待確認；省略 `note` 保留原文、空字串清除。決定和原本相同（例如只改說明）時只改 `note`，原因快照、`decided_by`、`decided_at` 不變；改為 `excluded` 時清除 `note`（排除的學生不上交接單，說明也不留）。回應是該學生的一筆（同 GET 的 `students[]`），只有寫入新決定時才重新計算整門課：改回待確認或只改說明時，回應的 `reasons` 是上次決定時的快照、`new_rules` 為空，App 以回應更新清單中那一筆，不重新讀取整份草稿。不是本課計分學生 → 404；沒有任何原因可確認 → 409 `earlyWarning.errNotListed`；封存課程不可改。audit `early_warning.decide`。
  - `POST /courses/{cid}/early-warning/handoff`（無 body）：回傳 CSV（BOM、防公式注入），只含已確認的學生，欄位固定為 `課程,學期,學號,姓名,需要關心的原因,教師說明,確認日期,確認教師`；原因寫成文字，列最近 5 筆紀錄的日期與名稱。沒有已確認的學生 → 409 `earlyWarning.errNothingConfirmed`。audit `early_warning.export` 只記人數。
- **App**：「學習預警」頁的「第 4 週預警草稿」按鈕（`/courses/{cid}/stats/early-warning`）：分「待確認／已確認／已排除」，一鍵確認或排除，可附說明，原因可展開看紀錄；「已確認」分頁下載交接單。
- **沒做**：PDF（repo 沒有可嵌中文字型的 PDF 產生器；CSV 可用試算表列印）；導師帳號或寄送（系統沒有導師角色，由老師自行轉交）；老師手動加入規則沒列出的學生；跨班常模（P2-27）。

**驗收量測**：`counts.confirmed ÷ (confirmed + excluded)` 就是草稿與老師判斷的一致率（只量得到誤報，量不到漏列）。

**測試**：`api/test/routes/earlyWarning.test.ts`、權限矩陣、`mergeShared.test.ts`；App `test/features/alerts/early_warning_test.dart`。

### 22.61 回饋先行揭曉門檻與一次修訂重繳（P1-26 試點版；migration 0001_init.sql、0032_reveal_original_files.sql）

**範圍**：只做作業（`assignments`），不含考卷。每份作業各自開關，預設關閉，沒有全域旗標：沒開啟的作業行為和 §22.26 完全一樣。

#### 22.61.1 規則

- **開啟條件**（`setReveal`）：作業有滿分；成績還沒公布（否則 `hw.errRevealReleased`）；已不收件（截止或關閉，否則 `hw.errRevealStillOpen`）；每份繳交都有分數**和**文字評語，且至少一份（否則 `hw.errRevealUngraded`，`extra.count`）。期限 `until` 要晚於現在、最多 60 天（`hw.validation.revealUntil`）。開啟後、期限到之前可以再改期限與是否收修訂版；期限過了就不能再改或關閉（`hw.errRevealClosed`），因為這時分數已經顯示給所有人，改了會再藏起來；要結束請直接公布成績。
- **誰看得到分數**：所有學生端讀作業分數的地方都經過 `services/assignments/reveal.ts` 的 `scoreVisible(released, gate, reply, at)`：已公布 → 看得到；沒開啟 → 看不到（同 §22.26）；開啟中 → 本人已回應，或已過期限，才看得到。本人回應過的，之後就算教師關閉也照樣看得到（看過的分數不會收回）。不需要排程，讀取時判斷。用到的地方：作業列表（`my_submission.grade`）、`my-feedback/*`、個人資料下載（§22.50.1）。平時成績（`countsInGrade`）不變，仍只在公布後計入；教師端總表、匯出照舊。
- **學生流程**：作業列表多 `feedback_first: {until, allow_revision}`，學生的 `my_submission` 多 `feedback_first: {graded, opened, responded}`。按「查看評語」→ `PUT …/my-feedback/open`（第一次記錄開啟時間，作為開啟率）→ 看到評語與逐行拆開的要點（`points`，評語的每一非空行）。選一點，寫 20～200 字（以 Unicode 字元計，App 與伺服器同樣數法）說明；老師允許時可改成上傳一個修訂版（說明可不填）→ `PUT …/my-feedback/response`，回應立刻帶分數。每人每份作業一次；同樣內容重送回原結果，不同內容 409 `hw.errRevealResponded`；過期 `hw.errRevealClosed`。修訂檔要是本人、本課、`assignment_submission` 用途、已上傳完成，且不是原繳交檔（否則 `hw.errFileInvalid`）。
- **原作業不被取代**：回應期限內，已繳過的學生 `PUT my-submission` 換檔回 409 `hw.errRevealLocked`（作業重新開放也一樣；同一個檔案重送是重試，照常回 200；從沒繳過的學生仍可補繳）；回應時記下原繳交的**所有**檔案 id（一份最多 10 個），修訂檔另存。修訂版只能在期限內透過那一次回應上傳（一次修訂）。過了回應期限，回饋先行就結束了（分數已全部顯示），教師重新開放作業時，已繳過的學生可以照一般作業重新繳交；作業沒有另外的「允許重複繳交」設定，一般作業截止前本來就可以重傳（S-HW-01）。回應記下的所有原繳交檔與修訂檔在重傳後仍保留，和該作業的繳交檔一起到期（§12.6）。已在別份作業使用的檔案不能當修訂檔（`hw.errFileInvalid`）。卡片遇到 `hw.errRevealClosed`／`hw.errRevealResponded`／`hw.errRevealOff` 會重新讀取，不會停在只能再被拒的表單。
- **教師流程**：`GET …/feedback-first` 名單只列已評分或已開啟的學生，狀態 `not_opened`／`opened`／`responded`，加總 `counts`（含待確認數）。提醒（`POST …/remind`）推給已評分、還沒回應的學生，事件 `feedback`、依 `score_change` 偏好，每份作業六小時一次（`hw.errRevealRemindedRecently`），過期或已公布時 `hw.errRevealClosed`；課程對學生隱藏時不推播（`pushed: false`），也不佔用這次提醒。採納／不採納（`PUT …/replies/{uid}`）只記錄決定與誰、何時，不改分數；要改分照一般評分（§22.26）。關閉（`DELETE`，期限前）回到一般公布方式：還沒回應的學生看不到分數，已回應的照樣看得到，回應保留。教師隨時可以照常「公布成績」，公布後所有人都看得到。

#### 22.61.2 資料

- `assignment_reveals`：一列＝已開啟。`assignment_id`、`until_at`、`allow_revision`、`reminded_at`、`enabled_by`、`created_at`。
- `assignment_reveal_replies`：每位開過評語的學生一列。`opened_at`、`responded_at`（只寫一次）、`point`（當時選的那行字）、`note`、`original_file_id`（原繳交的第一個檔案）、`original_file_ids_json`（原繳交的所有檔案 id，格式同 `assignment_submissions.file_ids_json`；NULL＝只有 `original_file_id`）、`revision_file_id`、`result`（accepted／rejected）、`resolved_by`、`resolved_at`。關閉時保留。
- 稽核：`assignment.reveal_on`、`assignment.reveal_off`、`assignment.reveal_remind`、`assignment.reveal_respond`、`assignment.reveal_result`。
- 帳號合併：回應跟著繳交走（同一作業兩個帳號都有繳交時，和繳交一起取捨）；`enabled_by`、`resolved_by` 改掛。帳號連結一併改掛學生的回應；過期未認領的邀請帳號刪除時一併刪除。個人資料下載含本人的回應（`feedback_response`）。

#### 22.61.3 API

| 端點 | 說明 |
|---|---|
| `GET /assignments/{hid}/feedback-first` | 教學人員。`{enabled, until, allow_revision, reminded_at, scores_released, ungraded, counts{students, not_opened, opened, responded, to_review}, results[{user_id, display_name, student_no, seat_no, state, opened_at, responded_at, point, note, revision_file_id, revision_file_name, result}]}` |
| `PUT /assignments/{hid}/feedback-first` | 教學人員。`{until, allow_revision}` → 同上 |
| `DELETE /assignments/{hid}/feedback-first` | 教學人員。204 |
| `POST /assignments/{hid}/feedback-first/remind` | 教學人員。`{students, pushed}` |
| `PUT /assignments/{hid}/feedback-first/replies/{uid}` | 教學人員。`{result: accepted\|rejected}`；還沒回應 409 `hw.errRevealNoResponse` |
| `PUT /assignments/{hid}/my-feedback/open` | 學生。`{until, allow_revision, feedback, points[], graded_at, max_score, revealed, score?, response}`；`score` 只在 `revealed` 時出現。沒開啟 `hw.errRevealOff`、沒繳交 `hw.errNotSubmitted`、沒評分 `hw.errRevealNotGraded` |
| `PUT /assignments/{hid}/my-feedback/response` | 學生。`{point, note, file_id?}` → 同上；不收修訂版時帶檔 `hw.errRevealNoRevision` |

**App**：教師在作業頁（計分、非草稿、未公布或已開啟時）按「回饋先行」→ `/courses/{cid}/assignments/{hid}/feedback-first`：開啟（3／7／14 天、是否收修訂版）、調整期限、提醒、關閉，名單逐人顯示要點、說明、修訂檔下載與採納／不採納。學生在作業頁成績區看到回饋先行卡片（`feedback_first_card.dart`）。

**和 06 P1-26 的差異**：沒有「系統標示差異段落」（繳交是檔案，不做文件比對），教師看修訂檔自行比較；「量規逐項評語與扣分點」以文字評語逐行代替（目前作業沒有量規）；回補分不做（列 P2-26）。

**上線**：先套 migration 0001_init.sql（兩張新表，只新增），再部署 Worker，最後 App。`original_file_ids_json` 由 0032_reveal_original_files.sql 加入，同樣要先套 migration 再部署（新版 Worker 收作業時就會讀這一欄）；繳交還是原來那一份的舊回應會一併補上，其餘維持 NULL。舊版 App 不認得 `feedback_first`：學生端只會看到「尚未公布成績」（分數本來就不會送出，不會外洩），要更新 App 才能回應；教師端看不到回饋先行入口，但照常可以公布成績。

**測試**：`api/test/routes/feedbackFirst.test.ts`（開啟條件、揭曉、一次回應、修訂檔、鎖重繳、提醒、採納、資料下載）、授權矩陣；App `test/features/assignments/feedback_first_test.dart`。**沒有做**：試點量測（開啟率、閉環完成率、教師結案時間）。

### 22.62 數量上限、地區學期制與自動封存（migration 0001_init.sql）

**地區學期制**（`services/courses/terms.ts`）：各國學期不同，先預建 8 種，學期字串照當地習慣寫、原樣顯示，App 只翻譯地區名稱。

| id | 時區 | 學期起始 | 學期字串 |
|---|---|---|---|
| `tw` 台灣（預設） | Asia/Taipei | 8/1、2/1 | `115-1`、`115-2`（學校同步的 `1151` 也看得懂） |
| `hk` 香港 | Asia/Hong_Kong | 8/1、1/1 | `2026-27 S1`、`2026-27 S2` |
| `cn` 中國大陸 | Asia/Shanghai | 8/1、2/1 | `2026-2027-1`、`2026-2027-2` |
| `jp` 日本 | Asia/Tokyo | 4/1、9/1 | `2026-1`、`2026-2` |
| `kr` 韓國 | Asia/Seoul | 2/1、8/1 | `2026-1`、`2026-2` |
| `us` 美國 | America/New_York | 8/1 Fall、1/1 Spring | `Fall 2026`、`Spring 2027` |
| `au` 澳洲 | Australia/Sydney | 1/1、7/1 | `2026 S1`、`2026 S2` |
| `uk` 英國 | Europe/London | 9/1 Autumn、1/1 Spring、4/1 Summer | `Autumn 2026`、`Spring 2027`、`Summer 2027` |

每學期從起始日的當地午夜到下一學期起始日（不含）。學年中的寒暑假算在前一學期內，所以任何時間點都恰好落在一個學期。

**地區怎麼決定**：每門課自己記一份（`courses.term_region`），之後改學校或老師的設定不會動到已經存在的課。

1. 新課程：建立時選的地區。
2. 沒選：老師上次選的（`users.term_region`；建立時選了和原本不同的地區就記下來）。
3. 老師沒選過：學校的（`schools.term_region`，平台管理員在管理後台「學校」頁設定，`PATCH /admin/schools/{id}` 的 `term_region`，可設 null）。
4. 都沒有：`tw`。

其他規則：

- 複製課程沿用原課程的地區。
- 學校管理（名冊同步）的課程沿用學校給的字串，用學校的地區解析；解析不了時學期邊界為 null，不會被隱藏，也不會自動封存。
- `GET /courses/terms` 回 `{region, regions: [{id, current, next}]}`，每個學期是 `{code, starts_at, ends_at}`。`region` 是這位老師新課程預設的地區。App 的地區與學期選單只用這支 API，不在 App 重算一份規則（課表的學期用 `GET /config` 的同一份，見 22.75）。

**選學期**：建立、複製、編輯時只能選該地區的「本學期」或「下學期」，沒給就用本學期。

- 字串不是該地區的寫法：`courses.validation.semesterInvalid`。
- 其他學期：`courses.validation.semesterNotSelectable`（`extra: {current, next}`）。
- 地區不在清單內：`courses.validation.regionInvalid`。
- 編輯時沒改地區和學期就不檢查，舊值保留；改了才套同一條規則。
- 課程存下學期的起訖（`courses.term_starts_at`、`term_ends_at`），課程 JSON 多 `region`、`starts_at`、`ends_at`。
- 課表、今日課程、行事曆訂閱與好友週課表只放學期期間內的課：`starts_at` 還沒到或 `ends_at` 已過的課不出現，課程列表照常顯示。這是讀取時即時判斷，不寫資料庫。App 的上課提醒用同樣的欄位過濾；課表分學期顯示，見 22.75。

**學期結束自動封存（每日排程）**：分成兩種處理。

- 即時：課表類的顯示在讀取時就排除已結束的學期（上一點），不需要等封存，也不寫資料。
- 排程：真正的封存放在每天 03:00（台北）那一輪 cron（`0 19 * * *`，和資料一致性檢查同一輪），由 `lifecycle.archiveEndedTerms` 一次封存所有學期已結束、`auto_archive` 開著、還沒封存的課。沒有人打開的課也會封存。之後和手動封存一樣唯讀（§22.11）。

封存怎麼做：

- 整批處理，不逐門課寫。每批最多 500 門：一次 SELECT 取 id，再一個批次做三件事：封存、取消排定的點名、每門課寫一筆 `actor_id` 為 null、`details: {"reason":"term_ended"}` 的稽核。一次最多 10 批，在 Free 方案每次 50 次 D1 呼叫之內；剩下的隔天繼續。
- 不寫 KV，也不呼叫 Durable Object。課程與課程列表的快取最多 5 分鐘後跟上。還開著的直播單元由 live sweeper 照封存課程的規則收掉。
- 學期結束到下一次 03:00 之間，課程還沒封存，但已經不在課表上。
- 老師解除封存（`setCourseArchived`）時，如果學期已經結束就把 `auto_archive` 設 0，之後的每日排程不會再封存它。改到新學期時 `auto_archive` 回到 1。
- 學期結束到下一次 03:00 之間的排程工作：JobAlarm 每次執行排程工作前，先用同樣的整批封存處理學期已結束、而且有到期排程（點名、活動播放、考試補考）的課（`archiveEndedTermsWithDueWork`，每次最多 `CRON_BATCH_LIMIT` 門），之後排程工作照封存課程的規則放棄這些工作，不會開啟。

**封存列表依學期排列**：`GET /courses?archived=true` 依學期開始時間新到舊（沒有學期的排最後，22.71），同學期再依封存時間新到舊。App 的封存頁在學期改變處加一個學期標題，沒有學期的歸在「未分學期」。

**快取**：改學期不會清所有成員的課程列表快取，最多 5 分鐘後生效，和改課名一樣。

**Migration 0001_init.sql**：只用 `ALTER TABLE … ADD COLUMN`，搬到 Postgres 時照抄即可。

- `schools.term_region`、`users.term_region`、`courses.term_region`：TEXT。
- `courses.term_starts_at`、`term_ends_at`：INTEGER，epoch ms。
- `courses.auto_archive`：INTEGER NOT NULL DEFAULT 1。

**上限**（`POLICY`，`GET /config` 會公開給 App）：

| 項目 | 值 | 說明 |
|---|---|---|
| `COURSES_PER_TERM_MAX` | 1000 | 同一位老師同一學期自己建立的課程數，已刪除的也算；學校管理的不算。超過回 409 `courses.errTermCourseLimit`。檢查是一次 `COUNT(*)`，不多寫任何資料。 |
| `ROSTER_MAX` | 1000（原 500） | 每門課學生數；手動、加入碼、匯入、學校同步都走同一個檢查。 |
| `GRADES_BULK_MAX` | 1000（原 500） | 跟著名單上限，一次批次給分可以涵蓋全班。 |
| `ASSIGNMENT_ATTACH_MAX` | 20（原 App 寫死 5） | 作業說明的附件數；後端 zod 驗證 `hw.validation.tooManyAttachments`。學生繳交仍是每份作業一個檔案。 |
| `HOMEWORK_MAX_BYTES` | 95 MiB（原 100 MiB） | 檔案經 Worker 串流上傳到 R2，受 Cloudflare 請求內容上限限制：Free 與 Pro 方案 100 MB，超過回 413，上限依 zone 方案而不是 Workers 方案。留一點餘裕，不論 100 MB 指 10^8 還是 100 × 2^20 位元組都不會碰到。 |

來源（2026-12-15 查閱）：

- Workers 限制：https://developers.cloudflare.com/workers/platform/limits/ （請求內容 Free/Pro 100 MB、Business 200 MB；Free 方案 CPU 10 ms、子請求 50 個）。
- R2 計價：https://developers.cloudflare.com/r2/pricing/ （免費 10 GB-月儲存、每月 100 萬次 A 類與 1000 萬次 B 類操作，流量免費）。R2 單次上傳上限 5 GiB：https://developers.cloudflare.com/r2/platform/limits/
- D1 限制：https://developers.cloudflare.com/d1/platform/limits/ （Free 每個資料庫 500 MB、每帳號 5 GB）。

**其他數量的上限**：課程人員、活動、作業、公告、討論、資料夾、點名、學生可加入的課程數等見 22.73。全校或全站的檔案總容量仍沒有上限（22.73 有評估）。

**測試**：`api/test/routes/courseTerms.test.ts`（8 種地區的學期換算與日光節約午夜、預設與可選學期、地區的記憶與學校設定、編輯、配額、今日課程過濾、每日封存與解除封存、封存列表排序）、`assignmentAttachLimit.test.ts`、`rosterImport`／`settle.flush` 改用新的名單上限；App `test/features/courses/course_terms_test.dart`、`course_list_test.dart`、`course_copy_test.dart`、`course_archive_test.dart`、`timetable/timetable_test.dart`。

### 22.63 檢舉與封鎖（App Store Guideline 1.2；migration 0001_init.sql）

使用者會在課程討論、課堂問答與個人頁看到別人寫的內容，所以上架前要有檢舉、封鎖與聯絡方式（聯絡方式已有 support 信箱與意見回饋）。

**封鎖**（`user_blocks`，封鎖者 × 被封鎖者）：`POST /me/blocks {user_id}`、`DELETE /me/blocks/{uid}`、`GET /me/blocks`。封鎖時同一批寫入刪掉兩人的好友關係（含待回覆的請求）。之後：
- 任一方向有封鎖，加好友一律回「找不到使用者」（用連結時 `friends.errUserNotFound`，用好友 QR 時 `friends.errPassInvalid`），被封鎖的人看不出差別。
- 被封鎖的人打開封鎖者的個人頁是 404；封鎖者打開對方的個人頁會看到 `blocked: true`、沒有課表。未登入的訪客照舊。
- 課程討論：一般成員看不到自己封鎖的人的留言（同一個查詢用 NOT EXISTS 濾掉，不多一次讀取）；老師與助教看得到全部，因為他們負責管理課程。
- 對方不會收到通知。

**檢舉**（`content_reports`）：`POST /reports {kind, target_id, course_id?, reason, note?}`，`kind` 是 `reply`（討論留言）、`question`（課堂問答提問，要帶 `course_id`）、`user`（個人）或 `question_set`（分享的題目集，22.82）。理由四選一：垃圾訊息、騷擾、不當內容、其他；補充說明最多 500 字。只能檢舉自己看得到的內容（討論留言與提問要是該課程成員），同一人對同一內容只記一次，每人每分鐘 10 次。
- 課程內容的檢舉給該課程的老師與助教：`GET /courses/{cid}/reports`（未處理的，最新在前，附留言內容與作者；不顯示檢舉人）、`POST /courses/{cid}/reports/{rid}/resolve`（同一內容的未處理檢舉一起標為已處理，寫稽核紀錄 `report.resolve`）。刪除內容沿用原本的刪留言、隱藏提問。
- 平台管理者看全部，包含檢舉個人（只限平台管理者，校方 403；一律 `private, no-store`；不回 Email）：
  - `GET /admin/reports?status=&kind=&cursor=&limit=`：`status` 是 `open`（預設）或 `resolved`，可再選一種 `kind`，新到舊，游標分頁。每筆有理由、補充說明、課程、內容所屬的人與處理者；留言只給前 `REPORT_EXCERPT_CHARS`（200）字，不含檢舉人。一句 SQL。
  - `GET /admin/reports/{rid}`：單筆全文，加上檢舉人 `reporter`、內容所屬帳號 `person`（含是否停權或停用；帳號已刪除為 null）、討論主題；題目集另附 `snapshot` 與 `items`（22.82）。一句 SQL，另寫一筆稽核 `admin.report_view`，因為會看到檢舉人是誰。
  - `POST /admin/reports/{rid}/resolve`：同一內容的未處理檢舉一起標為已處理，稽核 `report.resolve`。
  - `DELETE /admin/reports/{rid}/share`（要近期登入）：關閉被檢舉題目集的分享連結，稽核 `admin.question_set_unshare`（`{report_id}`）。只能經由檢舉找到題目集，管理者不能任意翻看別人的題目集。可重複呼叫，只記一次；題目集已刪除或檢舉的不是題目集回 404。已存的副本不受影響，擁有者可以再次分享（新的連結）。
  - 課堂提問沒有內容也沒有提問者（`target`、`person` 為 null）：問答牆是匿名的（D-05），資料只在 Durable Object。
  - `GET /admin/overview` 多 `open_reports`（未處理筆數；校方為 null）。
- 已處理的檢舉在 `REPORT_RETENTION`（180 天）後由每日清理刪除；未處理的保留。
- 刪除帳號時刪掉他的封鎖（兩個方向）、他送出的檢舉，以及別人對他個人的檢舉。

**App**：討論留言（別人的、非老師）右側選單「檢舉這則留言」「封鎖」；課堂問答別人的提問有檢舉按鈕；個人頁右上選單「檢舉這個人」「封鎖」，封鎖後顯示「你已封鎖這個人」與「解除封鎖」；隱私設定有「已封鎖的人」清單；課程討論分頁（老師與助教）有「檢舉」按鈕，打開時才讀取，不增加分頁本身的請求。

**後台**（`admin/src/pages/reports/`、`lib/reports.ts`）：「檢舉」只給平台管理者，校方看不到選單，直接輸入網址也只會看到說明、不送請求。
- `/reports/` 列表：預設未處理，可選狀態與類型。`/reports/detail/?id=`：單筆內容、檢舉人、課程與帳號連結，按鈕是「標記為已處理」與「關閉分享連結」，都先確認。標記後重讀這一筆，因為課程的教師或助教可能已先處理，處理者與時間要以資料庫為準。
- 「查看帳號」開 `/users/?id=<uuid>`，以 id 搜尋；停權與停用在使用者頁處理。
- 選單的未處理筆數取自每頁本來就會讀（並快取）的總覽，不另外請求，也不輪詢。檢舉資料不進 `sessionStorage`。
- 使用者寫的文字一律只成為文字節點，不當 HTML；`user-text` 另外隔離文字方向控制字元。
- 需要重新登入時，`next` 帶查詢字串，登入後回到同一筆。
- 後台不能刪除留言、隱藏提問或刪除題目集；前兩者由課程的教師與助教在 App 處理。

**測試**：`api/test/routes/safety.test.ts`、`api/test/routes/sharedQuestionSets.test.ts`（關閉被檢舉題目集的分享）、`api/test/authz/matrix.test.ts`（新路由）、`admin/test/reports.test.ts`、`admin/test/shell.test.ts`、`app/test/features/safety/safety_test.dart`。

### 22.64 上架打包與安裝大小（不需 migration）

依 2026-12-14 的上架與打包檢查修正；尚未部署，不考慮舊設定。

- **Android 簽章**：release 一律用 `android/key.properties` 指定的上傳金鑰（金鑰與密碼由擁有者自備、不進版控）；設 `UNICOU_STORE_BUILD=1`（`tool/build_native.sh`）時，缺金鑰或 `google-services.json` 直接停止。沒有 `key.properties` 的本機 release 才退回 debug 金鑰。
- **Android 備份**：`allowBackup="false"` 加 `dataExtractionRules`，雲端備份與換機轉移都不帶 App 資料；否則 `uc_device_id`（點名的裝置 id）會被複製到新手機，安全儲存的權杖在新機也解不開。另開 `enableOnBackInvokedCallback`（預測返回），投影頁離開全螢幕改回 edge-to-edge。
- **ML Kit**：`mobile_scanner` 改用不內建模型（`useUnbundled`），安裝檔小 3～10 MB；第一次掃描由 Play 服務下載模型，沒有 Play 服務的手機不能在 App 內掃好友條碼（仍可用使用者名稱加好友）。
- **iOS**：權限說明改為 `en`／`zh-Hant` 的 `InfoPlist.strings`、`CFBundleLocalizations`；`ITSAppUsesNonExemptEncryption=false`；Google 登入的反轉 client id 由建置步驟從 `GOOGLE_IOS_CLIENT_ID` 加入 `CFBundleURLTypes`（沒設就不加、按鈕也不顯示）；Release 缺 `GoogleService-Info.plist` 直接停止。geolocator 的 `BYPASS_PERMISSION_LOCATION_ALWAYS=1` 由 `tool/build_native.sh ios` 設定（Swift Package Manager 只在命令列建置時讀這個變數），打包後檢查 archive 裡沒有 `requestAlwaysAuthorization`（ITMS-90683）。
- **中文字型只給 Web**：NotoSansTC（Regular 5.68 MB＋Bold 子集 1.37 MB）改為 `platforms: [web]` 的 assets，由 `lib/core/theme/web_fonts.dart` 在 `runApp` 前以 `FontLoader` 註冊（與設定檔同時下載，失敗時照常啟動），`web/index.html` 先 preload。Android／iOS 每次安裝少約 7 MB，中文改用系統字型（PingFang TC／Noto Sans CJK，依 App 語系挑字形）；`fontFamilyFallback` 仍寫 `NotoSansTC`，原生找不到這個 family 就交給系統。標題的 NotoSerifTC 子集仍在所有平台。Golden 圖不受影響（差異與改動前逐一相同）。
- **第一個畫面只等常用字**：Web 先載 `NotoSansTC-Regular-Common.otf`（約 6 千字＋`lib/` 內所有字，1.4 MB）與 Bold 子集；完整 Regular（5.7 MB）、標題的 NotoSerifTC 與 KaTeX 在第一個畫面之後才載入（`loadDeferredWebFonts`，示範站同），啟動前少下載約 6 MB。罕用字在完整字型到之前會短暫缺字，載入後自動重排。`tool/split_font_manifest.dart` 在建置時把後兩者移出 `FontManifest.json`。新字串帶進常用字型沒有的字時測試會失敗，執行 `tool/subset_cjk_font.py` 重建。
- **Play 正式版存取權**：Play Console 是個人開發者帳號，正式版前要先有封閉測試（至少 12 位測試人員連續加入 14 天，內部測試不算），期滿才能申請 production；步驟見 `app/README.md`「Play 正式版前的封閉測試」。A-19 的 Play 內測若要算進這 14 天，要用封閉測試軌道。
- **原生打包腳本** `tool/build_native.sh`：`--obfuscate --split-debug-info=symbols/<平台>/<版本> --tree-shake-icons`，符號不進安裝檔、留在本機供 `flutter symbolize`；Android 的 R8 `mapping.txt` 要上傳 Play Console。
- **Web 輸出瘦身**（`tool/build_web.sh`）：刪掉瀏覽器從不下載的檔案——所有 renderer 的 `*.js.symbols`、實驗性 renderer `wimp.*` 與 `canvaskit/webparagraph/`（只在 loader 選項 `enableWimp`／`preferWebParagraph` 時載入，預設 bootstrap 沒有設）、`flutter.js` 與 `flutter.js.map`（`index.html` 只載 `flutter_bootstrap.js`，它已內含 loader）及 bootstrap 裡的 `sourceMappingURL` 註解、`.last_build_id`。實測 `build/web` 61.7 MB → 45.5 MB；瀏覽器實際下載的內容不變。`NOTICES`（授權聲明）保留。
- **其他檢查**：pubspec 的 assets 只剩字型（品牌 SVG、測試圖檔不打包）；KaTeX 字型（約 640 KB）公式需要；`flutter_local_notifications_web` 的 3.4 KB service worker 與 `sign_in_with_apple` 的 Android 模組（Android 不提供 Apple 登入）會進原生安裝檔，但都很小，而且是套件自己宣告的，不值得為此 fork。

### 22.65 Edge 入口與未登入流量的限流（上線前審查）

**入口**：`api/wrangler.jsonc` 的 `workers_dev`、`preview_urls` 改為 `false`，只有 `unicou.app` 進得來，WAF 規則才擋得到全部流量。Edge 規則（一條速率限制規則、不開 Bot Fight Mode）與用量、帳單告警在 Cloudflare 後台設定，步驟見 runbook §3、§7。

**未登入請求不寫 DO**：RateLimiter DO 每次計數都寫一列，免費方案 DO rows written 每天 10 萬列，登入洪水原本會先把這個額度用完。改成：

| 入口 | 改前 | 改後 |
| ---- | ---- | ---- |
| 登入（密碼、Google、Apple、rebind、UniAuth、學校 SSO、SEB） | DO 6000/分 per IP | binding `UNICOU_LIMIT_6000_PER_MIN`（key `login:ip:<ip>`） |
| 密碼登入 per（email, IP） | DO 10/分 | binding `UNICOU_LIMIT_10_PER_MIN` |
| 無法歸屬的 refresh token | DO 6000/分 per IP | binding `UNICOU_LIMIT_6000_PER_MIN`（key `refresh:ip:<ip>`） |
| 公開作答加入 | DO 300/10 分 per IP | binding `UNICOU_LIMIT_300_PER_MIN` |
| 行事曆 `.ics` 查不到 | DO 120/分 per IP | binding `UNICOU_LIMIT_120_PER_MIN` |

密碼登入的失敗計數（`LOGIN_FAIL_LIMIT`，per（email, IP））仍在 DO，因為要嚴格一致，只在密碼錯誤時寫。這條路由只存在於本機開發與測試（§22.86），正式環境的密碼由 UniAuth 檢查。binding 的計數是各地資料中心各自計、近似值，適合每分鐘的上限，不適合「5 次錯誤就鎖」這類規則。

**WebSocket 連線數**：見 §10.8 `LIVE_CONN_PER_USER`，超過時關掉同一人最舊的連線（4009）。

**測試**：`api/test/routes/auth.rateLimit.test.ts`（登入走 binding、超過每帳號上限時沒有 DO 計數、IP 超額在讀 body 前就 429；refresh 偽造 token 走 binding）、`api/test/routes/calendarFeed.test.ts`、`api/test/do/courseLive.ws.test.ts` 與 `api/test/routes/homeLive.test.ts`（第 6 條連線換掉最舊的，其他照常）、`api/test/security/launch.test.ts`（binding 額度與 POLICY 一致、`workers_dev` 關閉）。

### 22.67 SEB 登入碼加固與考試專用 session（migration 0001_init.sql）

設定檔或 Take a Test 連結裡的一次性登入碼原本是 15 分鐘、換到一般的 14 天 session（略過密碼與第二道驗證），拿到檔案的人等於拿到這個學生的帳號。完整規格見 `docs/05-seb-api.md` §4.1–§4.3、§7。

- **登入碼**：5 分鐘（`POLICY.SEB_LOGIN_TTL`）、只能用一次（單一條件式 UPDATE）；同一學生同一份考試產生新碼時舊的未用碼作廢。不記錄、不比對 IP。
- **考試專用 session**：refresh 家族記下活動（`refresh_tokens.exam_activity_id`），access token 帶活動、課程與結束時間。只放行考試頁需要的呼叫（`services/seb/examScope.ts` 的清單：`/me`、登出、該課程的標頭與即時頻道、該考試的題目／作答／交卷／監控／SEB 狀態、上傳與該課程檔案的圖片網址、開書考時該課程的公告），其餘 403 `auth.errExamSessionScope`。學生作答時間結束（含延時、補考、教師提早結束）加 2 分鐘時 access token 失效，最長 6 小時（`EXAM_SESSION_GRACE`、`EXAM_SESSION_MAX`）；refresh token 只以 6 小時上限為期，所以老師之後延長考試，學生仍能 refresh；refresh 仍是同一場考試的專用 session，結束後 401 `auth.errExamSessionEnded` 並撤銷家族。
- **短碼**：`both`／`browser_exam_key` 的設定檔不能帶代碼（BEK 由整份設定算出，每人不同的起始頁會讓教師貼的 BEK 對不上），學校 SSO 又被 SEB 的網址過濾擋住，所以這兩種模式的學生原本在 SEB 裡登不進去。學生在已登入的裝置按「取得考試登入碼」（`POST /activities/{aid}/seb/short-code`，8 碼、5 分鐘、一次），在 SEB 的考試頁輸入（`POST /seb/short-login`），換到同樣的考試專用 session。只存 HMAC（`seb_logins.short_hash`，部分索引只含有短碼的列）；短碼以拒絕取樣產生；每份考試 10 分鐘最多 300 次錯誤（`POLICY.SEB_SHORT_LOGIN_FAIL_LIMIT`）。一次性登入碼的 5 分鐘從 SEB 下載設定檔時起算（`seb_logins.fetched_at`）。
- **App**：考試專用 session 只顯示 `/exam-session`；結束後顯示「考試已結束，請離開 SEB」；在 SEB／Take a Test 內未登入時顯示短碼輸入畫面。
- **預設**：`config_key`（BEK 要老師從固定檔案貼上，且隨 SEB 版本與平台不同；BEK 模式的檔案也帶不了登入碼）；`both` 在設定頁標為「高風險考試」選項。
- **待實機確認**：SEB 的使用者代理是否帶 `SEB/`（Windows、macOS、iOS 各版）、`quitURL` 從頁面導向是否確實關閉 SEB、Take a Test 內的短碼輸入。

### 22.68 作答監控的標準模式：其他訊號、App 原生防護與網頁全螢幕（migration 0001_init.sql；修訂 22.28、22.30、22.32.5）

依 2026-12-14 防作弊檢查（第三節）與業主決定：**考試的「標準」防作弊模式就是 UniCou 自己的作答監控，網頁、Android、iOS App 都適用**；只記錄、不自動處置（D-07）；不做 AI 監考，不開鏡頭、不錄螢幕。原本 SEB 頁的「標準」等級是另一套互不相通的瀏覽器行為記錄（每次事件一個請求、存完整 User-Agent、沒有告知卡、資料永不刪除），已整個併入作答監控並移除（尚未部署，不保留相容）。

**一個開關**

- 考卷的 `settings_json.monitor`（22.30）就是開關；新增 `monitor_fullscreen`（預設 false，只在 `monitor` 開啟時有意義；與其他考卷設定同樣在開放後鎖定）。考試編輯頁的「作答監控」下方多一個「網頁作答時要求全螢幕」開關。
- SEB 設定頁的「標準」等級＝開啟作答監控（`docs/05-seb-api.md` §9）：`PUT …/seb/settings` 的 `monitor: {enabled, fullscreen}` 寫入同兩個欄位，只在 `draft`／`ready` 時寫，並讓考卷 `rev + 1`；`GET …/seb/settings` 回 `monitor: {enabled, fullscreen, locked}`。「嚴格」等級預設打開全螢幕。
- 移除：`seb_settings.browser_json`、`POST /activities/{aid}/seb/browser-events`（路由、考試專用 session 的放行清單、授權矩陣列）、`GET …/seb/status` 的 `browser_checks`、`seb_events` 的 `browser.*` 原因、App 的 `BrowserWatch` 與 `browser_events_*.dart`。監控資料一律不含 User-Agent（22.30）。

**其他訊號（`exam_monitor_signals`，見 8.3）**

- **種類**：`clipboard`（`action`：`paste` 貼上、`copy` 複製、`cut` 剪下；只記動作，不記內容）、`fullscreen_exit`（離開考試要求的全螢幕，只在曾經進入後才算）、`no_fullscreen`（考卷開著但不在全螢幕、題目被遮住的時間，帶 `duration_ms`；或 `action: "unsupported"`：這個瀏覽器沒有全螢幕，每份考卷一次）、`picker`（在 UniCou 自己的檔案或相機選取視窗中、未超過允許時間，必須帶 `duration_ms`）、`blur`（網頁視窗失焦但頁面仍可見，可帶 `duration_ms`）、`multi_window`（App 與其他 App 並排：分割畫面、Split View、Slide Over、台前調度）、`screenshot`（截圖）、`recording`（螢幕錄影或鏡像投放）。
- **可疑**：貼上、離開全螢幕與三種 App 訊號為可疑；複製、剪下、失焦、不在全螢幕、選取視窗，以及標明 `internal` 的貼上（內容是在本卷內複製的，由裝置比對，內容不送出）只記錄，不算可疑。學生列的 `suspicious_count` 加上可疑訊號的筆數，另有 `signal_count`（不含 `unsupported`、`picker` 與交卷後的訊號）；達到 500 筆上限的計算把離開事件與訊號合在一起。
- **API**：同一個 `POST /activities/{aid}/monitor-events`，`events` 多一種 `{id, kind, at, action?, count?, duration_ms?, internal?, after_submit?}`（`clipboard` 必須帶 `paste`／`copy`／`cut`；`no_fullscreen` 必須帶 `duration_ms` 或 `action: "unsupported"` 其中之一；其他種類不得帶 `action`；`picker` 必須帶 `duration_ms`；`duration_ms` 只限 `blur`、`no_fullscreen` 與 `picker`，上限為考卷已開放的時間；`internal` 只限貼上；`count` 1～1000）。去重、狀態檢查、限流與 409 同 22.28／22.32.5。`leave` 可帶 `picker: true`（見下）。
- **不推播**：訊號不呼叫 `CourseLive.monitorPush`（每次推播都是 DO 的寫入）。教師的監控頁在任何一位學生的下一次推播（離開、回來）或按重新整理時重新讀取，就會看到；考卷結束後照常可查。
- **顯示與匯出**：監控頁的動態流與離開、多裝置事件合併，依伺服器收到時間排序（例如「貼上 3 次」「分割畫面 1 次」）；`exam_scores` 匯出多一欄「其他紀錄」（例如「離開後未返回 1、貼上 2、離開全螢幕 1、失焦 1（12 秒）」；舊版 App 沒有長度時只列次數），以及「監控資料」（完整／缺少 n 分鐘／無監控資料／App 未回報）與交卷後的四欄（22.28）。學生自己的資料匯出含 `exam_monitor_signals` 與 `seb_events`。刪除考卷或課程時與 `exam_monitor_events`、`seb_events` 一起在下一次每日清理移除（12.5）；帳號合併時改掛到保留的帳號。

**App 端合併（寫入量）**

- `ExamMonitorReporter`（`app/lib/features/exam/exam_monitor.dart`）把同一種訊號（貼上、複製、剪下分開算）**從第一次起 5 分鐘內**合併成一則（`examMonitorFoldWindow`；`at`＝第一次的時間、`count`＝次數），5 分鐘到才排入佇列送出；交卷或離開頁面時立刻送出。合併中的訊號存在本機的暫存（`uc_exam_monitor_<aid>` 的 `folded`），重新整理或 App 被關掉後下次開啟時送出。離開（`leave`）仍是回來時立刻送出，訊號不跟著提早送。
- **每位學生每份考卷的上限**（60 分鐘的考卷）：訊號最多 8 種 × 12 個 5 分鐘 = 96 則（每則 D1 寫兩列，約 192 列），只為訊號送出的請求最多 12 個；一般學生通常 0～2 則、0～2 個請求。訊號的 DO 寫入為 0。伺服器另有每人每輪 500 則的上限（離開與訊號合計）。
- 對照：舊的 SEB 瀏覽器行為記錄每個事件一個請求（每人 120/分 限流）、同一原因 10 秒內一筆，一小時最多約 1,440 列。

**網頁**

- **失焦與離開**（修訂 22.32.5 第 1 點的網頁部分）：視窗失焦（`inactive`）但頁面仍可見，只記一次 `blur`；失焦後頁面接著被隱藏（`hidden`），才算離開，起點是失焦的時間。分頁被切走仍是離開。App 的 `inactive` 照舊不算（22.32.5）。
- **複製貼上**：作答頁整頁的 `copy`／`cut`／`paste` 事件（`monitor_browser_web.dart`，條件匯入），不阻止、不讀剪貼簿內容。右鍵選單不再記錄。
- **全螢幕**（`app/lib/features/exam/exam_fullscreen.dart`）：考卷開啟 `monitor_fullscreen` 時，學生按開始（或在告知卡接受）的同一次點按中要求全螢幕（瀏覽器規定必須由使用者操作觸發）。可作答而不在全螢幕時，題目、題目一覽與底部按鈕都遮住：看不到、報讀不到、鍵盤也到不了，但輸入的內容與狀態保留；開在考卷上方的對話框、選單與大圖一併關閉。剩餘時間、一行原因、「進入全螢幕」按鈕與尚未送達的交卷通知（可在此重送）留著，時間照走、草稿照存、時間到照常自動交卷。離開全螢幕記一次 `fullscreen_exit`；不在全螢幕的時間記為 `no_fullscreen`（一次不超過 5 秒不記；已離開頁面的時間算離開，不重複計）。
  - **不遮**：瀏覽器沒有全螢幕功能（例如 iPhone 的 Safari；每份考卷記一次 `no_fullscreen` `action: unsupported`）；按了遮罩上的按鈕兩次都沒有進入（3 秒沒有回應也算；題目照常顯示，上方留一行說明與按鈕，時間照記，成功進入後重新計算）；考試專用 session 與 SEB、Take a Test；已交卷且不能再修改的檢視；App；UniCou 自己的選取視窗開著時（最多 2 分鐘）。
- **交卷後仍可修改**：收據、按鈕與告知照常顯示，下方的題目一樣遮住（同樣的例外與按鈕），附一行原因；全部送達時再說明已寫完就不需再做任何事（還有未送達的交卷、此裝置上未交出的修改或漏掉的圖片時不說）；否則可以先交白卷、在全螢幕外看題查資料再修改。不能再修改後題目照常顯示。沒有接受告知的裝置也遮住，但不回報。
- **本卷內的貼上**：網頁把這次開啟後在作答頁複製或剪下的文字留在記憶體中（最多 50 段，換行正規化），貼上時在裝置上比對，相同就帶 `internal: true`。文字不寫入儲存、不送出；重新整理後就不認得，仍記為一般貼上。
- **不能選取**：開啟監控的考卷，`ExamAnswerView` 在任何路由都以 `SelectionContainer.disabled` 包住；學生自己的輸入欄不受影響。

**UniCou 自己的選取視窗**

作答時用 UniCou 的相機、相簿或檔案視窗上傳答案（`shared/uploads/file_source.dart` 的 `filePickerFnProvider`，以 `whileOwnPicker` 包住），這段期間 App 被系統暫停或網頁失焦不算離開、不推播「離開中」，合併記為中性的 `picker`（次數與總時間，不算可疑）；視窗開啟超過 2 分鐘後才發生的離開照常記錄。單次超過 2 分鐘（`ownPickerAllowance`）才回來，仍記一筆離開（從開啟時起算），標上 `picker`（監控頁顯示「在相機或檔案視窗開始」）；網頁的檔案視窗讓視窗失焦超過 2 分鐘，則照常記一次 `blur`。是否在選取視窗中，以離開或失焦**開始**那一刻為準。

**App 原生防護**（`app/lib/features/exam/exam_native_protection.dart`；Android `ExamProtection.kt`、`MainActivity.kt`；iOS `AppDelegate.swift` 的 `ExamProtection`）

- **何時開啟**：**只在老師開啟作答監控的考卷**（`settings_json.monitor`），學生接受告知之後、考卷可作答時開啟，不能再作答或修改、離開頁面、登出即關閉（業主 2026-12-18 決定；原本所有考卷都開）。沒開監控的考卷在 App 作答時可以截圖、錄影，切換器也照常顯示畫面，不偵測任何訊號。透過 `com.cycleuni.unicou/exam_protection`（`setActive`，回傳開啟當下的狀態）與 `…/events`（`multi_window`／`screenshot`／`recording`）兩個 channel，Dart 端轉成 `MonitorSignal`（`monitor_signals.dart`）。
- **Android**：`FLAG_SECURE`（截圖、錄影、投放與最近使用畫面都看不到題目）；分割畫面或自由視窗用 `onMultiWindowModeChanged`，開啟時已在分割畫面也記一次；Android 14 以上 `registerScreenCaptureCallback`（`DETECT_SCREEN_CAPTURE`，只偵測實體按鍵截圖）；Android 15 以上 `addScreenRecordingCallback`（`DETECT_SCREEN_RECORDING`，變成「錄影中看得到本 App」時記一次）。兩個權限都是安裝時授予、不跳出詢問。
- **iOS**：App 進入非作用中（`UIScene.willDeactivateNotification`，例如 App 切換器）時以啟動畫面蓋住視窗，回到作用中移除；`UIApplication.userDidTakeScreenshotNotification` 記截圖（iOS 無法阻止截圖）；`UIScreen.capturedDidChangeNotification`（iOS 17 以上讀 `sceneCaptureState`，以下讀 `UIScreen.isCaptured`）變成錄影或鏡像中時記一次，開啟時已在錄影也記一次。iPad 的 Split View／Slide Over／台前調度由 Dart 比對視窗與螢幕大小（`isPartialWindow`，容許 2%），每次變成只佔部分畫面記一次。
- **Windows**：`SetWindowDisplayAffinity`（`windows/runner/flutter_window.cpp`），優先 `WDA_EXCLUDEFROMCAPTURE`（Windows 10 2004 以上，視窗不出現在截圖、錄影、螢幕分享與遠端協助中），不支援時用 `WDA_MONITOR`（顯示為黑色）。盡力而為，沒有事件通道，也不回報截圖。同一個 `exam_protection` channel；作答頁關閉、出錯被移除、登出與視窗關閉時都會關掉。
- **未編譯**：開發環境沒有 Android SDK、Xcode 與 Visual Studio，C++／Kotlin／Swift 未經編譯；Dart 端以假的 method／event channel 測試。

**任何 App 都做不到的**：第二台裝置、用手機拍螢幕、旁邊有人、修改過的用戶端不送事件；網頁擋不了其他 App 與截圖；iOS 不能阻止截圖，沒有 MDM 不能強制引導使用模式，考試模式（`AEAssessmentSession`）要 Apple 核准；iPad 只能整個 App 關閉多工。因此維持「只記錄、不自動處罰」。之後可選：Android 螢幕固定、iOS 讀引導使用模式狀態。

**需要實機確認**：Android 14／15 在 `FLAG_SECURE` 下截圖與錄影回呼是否仍觸發（畫面被擋，回呼可能不觸發或錄影狀態一直是看不到）；Android 分割畫面與自由視窗的回呼；iOS 切換器的遮蓋、截圖通知、錄影與 AirPlay 鏡像；iPad Split View、Slide Over、台前調度的大小判斷；相機與相簿在 Android／iOS 是否觸發 `paused`（2 分鐘內不記）；各瀏覽器的全螢幕與 `fullscreenchange`（遮住題目、拒絕進入、檔案視窗結束全螢幕）；瀏覽器中複製與貼上的文字比對；Windows 的截圖、螢幕分享與遠端協助是否看不到視窗。

**測試**：API `api/test/routes/examMonitorSignals.test.ts`（各種訊號去重、可疑判斷、不推播、選取視窗的離開標記、驗證、上限合計與匯出、學生資料匯出、SEB 標準等級＝監控開關且開放後鎖定、SEB 不再有瀏覽器檢查的路由與欄位）、`api/test/jobs/deletedData.test.ts`（刪除後清除訊號與 SEB 紀錄）、`api/test/routes/mergeShared.test.ts`；App `test/features/exam/exam_monitor_test.dart`（5 分鐘合併與上限 1000、離開不帶動訊號提早送、重新載入後補送、網頁失焦與離開、App 的 `inactive`、選取視窗 2 分鐘、訂閱裝置訊號）、`test/features/exam/exam_native_protection_test.dart`（channel 開關、開啟當下的狀態、無 channel 時不出錯、未開監控的考卷不開啟、監控考卷在告知期間不開、接受後開、交卷與離開頁面關閉、iPad 分割畫面）、`test/features/seb/seb_settings_page_test.dart`、`test/features/seb/seb_models_test.dart`。

### 22.69 學號保護：自填、衝突與保留期限（migration 0001_init.sql、0038_student_no_case.sql、0039_student_no_origin.sql、0040_student_no_taken.sql；修訂 22.37）

學生加課時自己填的學號只是「自稱」，不能讓先填的人占走名單上別人的學號；學號是個資，也不該在不需要後一直留著。

**狀態**（`course_members.student_no_state`，見 8.3）

- `claimed`：學生用加課碼加入時自己填的（含個人預設學號）。教師手動加入、名單匯入帶的學號直接是 `confirmed`。
- 同一個學號已有人用（任何狀態，含衝突中的）：加課照舊以空學號加入，不回錯誤（22.37），並把想用的學號（輸入的，或個人預設）記在 `student_no_taken`（migration 0040），供教師處理。雙方都**不**標為 `conflict`，持有者的狀態不變：否則任何有加課碼的人輸入同學的學號，就能讓那位同學的成績回填整列被略過（22.43）。
  - 只在 `student_no` 為 NULL 時有意義。每次寫入或清除學號都一併清為 NULL：教職員設定、確認、清除，學號讓給別人，匯入，手動加入。重新加入時以這一次加課的結果為準；移除後由教師恢復則照舊。
  - 向後相容：只新增一個可為 NULL 的欄位，不回填。舊版 Worker 寫入學號時不會清掉它，所以讀取時一律先看 `student_no` 是否為 NULL（`takenNoSql`）。
- 退選後重新加入（加課碼或匯入）：用這次給的學號，沒給就沒有；不帶回舊列上的學號，以免其間已給了別人而加不回來。加課碼帶的正是原本已確認的學號時仍是確認，不退回 `claimed`。
- 教師手動加入的學號已有人持有（任何狀態，含衝突中的）：回 400 `fields.student_no = roster.validation.studentNoTaken`，避免衝突中的學號出現第三個人。

**大小寫不同是同一個學號**（`b1` 與 `B1`）

- 課程內所有學號比較都去掉前後空白、不分大小寫：加課碼加入、手動加入、改學號與確認、匯入（檔案內重複、與成員比對、確認匯入的 SQL）、學校同步與其試跑、恢復成員、合併帳號、疑似重複提示、22.88 的比對、MCP 工具的說明。TypeScript 用 `numberKey`（`lib/studentNo.ts`），SQL 用 `studentNoKeySql`（`services/roster/studentNo.ts`），規則相同，要一起改。
- 儲存與顯示照原本輸入的寫法，不改寫既有資料。例外：名單證實了學生自填的學號（確認匯入、22.88 的確認）時，改用名單檔案的寫法。用加課碼重新加入時若仍是原本已確認的學號，保留原本的寫法。
- 唯一索引 `ux_cm_course_student_no` 改以 `UPPER(student_no)` 建立（migration 0038）。建立前，同一門課只差大小寫的使用中成員先標為 `conflict`（索引略過衝突列），由教師處理；不刪改任何學號。向後相容：舊版 Worker 只做完全相同的比較，寫入只差大小寫的學號時撞到索引，走既有的處理（加課以空學號加入、手動加入與改學號回 `studentNoTaken`、匯入回 409 `roster.errImportConflict`），可以回滾。

**衝突的結束**

- 持有者離開或換掉學號後，若課程中只剩一位使用中的成員以 `conflict` 持有該學號，那一位在同一個交易內改狀態：學號來自名單（見下方「學號的來源」）為 `confirmed`，自填的為 `claimed`（仍待教師確認）。還有兩位以上則不變。
- 適用：改學號、清除學號、教師移除、自行退出、學校同步移除、帳號刪除、過期邀請清除、合併帳號（兩個帳號就是衝突的雙方時，只要其中一個的學號來自名單即為 `confirmed`）。共用 `settleConflicts`；先取課程的名單鎖（`lockCourse`／`lockRosters`），兩位同時離開也不會互相看成還在。移除與退出只有在學號衝突時才取鎖。
- 一次檢查整門課的衝突，所以先前留下的單獨 `conflict` 會在這門課下一次發生上述動作時一併改正；教師也可以直接確認它。沒有為此做 migration。
- 恢復成員（22.12）：學號已有人持有（任何狀態）回 400 `studentNoTaken`；否則恢復，原本是 `conflict` 的依同一規則改為 `confirmed` 或 `claimed`。
- 學號的來源記在 `course_members.student_no_from_roster`（migration 0039），每次寫入學號時一起寫：
  - 1：名單匯入、學校同步、教師手動加入、教職員設定或確認學號，以及名單證實了自填的學號（確認匯入、22.88 的確認）。
  - 0：學生用加課碼加入時自填。重新加入時帶的正是原本已確認的學號，則仍為 1。
  - NULL：沒有學號。學號清除時（教職員清除、衝突中讓出、帳號刪除、保留期限到期）一併清為 NULL。
  - 合併帳號：跟著保留下來的學號走；兩個帳號的學號相同時，任一個來自名單即為 1。所以名單帳號的成員列帶著另一個帳號自填的學號時，仍算自填。
  - 來源不明（0039 之前的列，或舊版 Worker 寫入的列）也是 NULL，以 `joined_via = 'import'` 判斷。`claimed` 的學號一定是自填的，所以匯入使它成為 `conflict` 時補記為 0。
  - 向後相容：只新增一個可為 NULL 的欄位，不回填。舊版 Worker 的寫入都列明欄位，不受影響，可以回滾；但它改寫學號時不會更新已有的來源，要等新版下一次寫入這個學號才會更正。

**學生看得到自己的狀態**：`GET /courses/{cid}` 對學生多回 `my_student_no`（string | null）與 `my_student_no_state`（`claimed`／`confirmed`／`conflict`／null），只有本人的；教職員的回應沒有這兩欄。每次即時讀取，不進課程快取。

**匯入時遇到自填學號**

- 檔案內重複：要新增的列，學號若也出現在檔案的其他列（已是成員的列或錯誤列，不論先後），該列是錯誤列 `roster.validation.duplicateStudentNo`，其餘照常匯入；已是成員的列不變。兩列都要新增時，第一列照常、之後的列是錯誤。同一個 Email 重複的列只錯在後面那一列。學校同步與其試跑相同（`numbersHeldTwice`，`lib/studentNo.ts`）。成員自填了這個學號，但檔案中他自己的列沒有學號或是別的學號時，不算重複，照下一點處理。
- 預覽：學號與已確認的成員相同仍是錯誤列；與自填（或衝突中）的相同則照常匯入，該列帶 `claim_conflict: {user_id, display_name}`，`summary.claim_conflicts` 計數。App 在預覽標示「學號衝突」與「與「某某」自填的學號相同」。
- 確認匯入（同一個 batch）：檔案裡就是本人、學號也相同的自填改為 `confirmed`；其他人自填的學號出現在檔案裡，雙方都標為 `conflict`，由教師決定（不會把檔案列本人的自填標成衝突）。

**教師處理**（`PATCH /courses/{cid}/members/{uid}/student-no`，教師與助教、課程未封存、60/分）

- 不帶 `student_no`（或帶的就是他目前的學號，不分大小寫）：確認這位成員的學號；其他以 `claimed`／`conflict` 持有同一學號的人學號清除（已確認的不受影響）。
- `student_no` 為字串：改成這個學號並標為確認；已有人持有則回 400 `fields.student_no = roster.validation.studentNoTaken`。
- `student_no: null`：清除。對沒有學號、只有 `student_no_taken` 的學生就是「不處理」：清掉這個記錄。
- 學生的 `student_no_taken` 已沒有人持有時，把它當字串送來即可設定；仍有人持有則照上面回 `studentNoTaken`。只有 `student_no_taken` 的學生不帶 `student_no` 無從確認，回 400 `studentNoInvalid`。
- 一個 batch：成員更新、`stats_rev` +1、稽核 `roster.student_no`（只記結果 `confirmed`／`cleared`，不記學號）。不推播、不遞增快取版本（沒有快取的畫面顯示學號）。寫入後送 `roster` 提示（9.4.4）給教職員，以及每一位狀態有變的成員：本人、學號被清除的人、衝突因此結束的人。
- 名單（`GET /members?role=student`）每列多 `student_no_state` 與 `student_no_taken`（string | null，單一成員的 `GET /members/{uid}` 也有），第一頁多 `student_no_conflicts`（全課程待處理人數：`conflict` 的成員，加上沒有學號但有 `student_no_taken` 的使用中學生，一次 COUNT；之後的頁為 0）；`student_no_state=claimed|conflict` 可篩選，`conflict` 包含這兩種人。學生在課程中看不到 `student_no_taken`，加課的回應也不提；只有本人「下載我的資料」（22.50）的該課程一列與學號並列。通知 `student_no_conflict_roster` 的人數只算 `conflict`；成績表、統計與匯出不受影響。App：自填顯示「自填學號，待確認」、衝突顯示「學號衝突」（文字與圖示，不只靠顏色）；有衝突時名單上方提示並可「僅顯示學號衝突」；這兩種列的「更多」選單有確認、改成其他學號、清除。沒有學號的使用中學生（衝突中讓出、被清除、加入時沒填）同一個選單有「設定學號」，用同一個對話框與 API；有 `student_no_taken` 的學生標示「學號衝突」與「加入時填的學號 X 已有人使用」，持有者不標示；「設定學號」的對話框預先填入 X，另有「略過這個衝突」（先確認，送 `student_no: null`）。已確認的學號沒有學號動作，教職員列與封存的課程也沒有。篩選中重讀名單時（自己處理或別人處理後的即時提示）若已無衝突，App 關閉篩選、顯示整份名單，不會停在「名單中尚無學生」。封存的課程只顯示，不能處理。學生端課程各頁上方的橫幅依 `my_student_no_state` 顯示 `claimed` 或 `conflict` 的說明，`confirmed` 與 null（含剛被清除）不顯示；收到 `roster` 提示就重讀課程。

**衝突的通知**（`student_no_conflict`）：匯入造成的衝突通知課程的教職員，但不通知上傳檔案的人自己。學校 API 的每日同步沒有人操作，稽核雖記為第一位教師，通知仍送給所有教職員，包括他（`commitImport` 的 `unattended`）。

**保留期限**（每日清理，`STUDENT_NO_*_RETENTION`；`student_no_taken` 適用相同規則）

- 退選或被移除的學生：30 天後清除學號。
- 封存超過 365 天的課程：所有成員的學號清除。
- 已刪除的課程：下一次清理就清除（課程刪除不能復原）。
- 帳號刪除：當下清除這個人在所有課程的學號。
- 每條規則每輪最多 `CRON_BATCH_LIMIT` 列，同一個 batch 遞增受影響課程的 `stats_rev`（統計與匯出快取跟著失效）。
- 合併帳號（22.40）時，學號、狀態與來源跟著保留下來的那一列走（來源的例外見「衝突的結束」）。`student_no_taken` 只在合併後沒有學號時保留，以保留下來的那一列為先。

**測試**：`api/test/routes/studentNo.test.ts`、`api/test/db/studentNoCase.test.ts`、`api/test/jobs/cleanup.test.ts`（student-number retention）、`api/test/routes/admin.rosterSync.test.ts`（同步衝突的通知）、`api/test/authz/matrix.test.ts`（學生看不到）、`app/test/features/roster/student_no_test.dart`、`roster_import_test.dart`。

### 22.70 考卷伺服器端草稿（不需 migration）

考卷答案原本只在裝置上，直到交卷。時間到時全班同時自動交卷，若剛好斷線（重試 1、2、4 秒，寬限只有 1.5 秒）就是零分，手機壞了則全部遺失。因此 App 另把草稿盡力備份到伺服器。

- **API**：`PUT /activities/{aid}/draft`（`{seq, answers: [{item_id, answer}]}`，答案形狀同交卷）、`GET /activities/{aid}/draft`（只讀自己的）。僅限學生、考卷 `open` 且在該生作答時間內（含個別延長、補考）；已交卷（含允許修改的考卷）409 `live.errAlreadyAnswered`；經 SEB 門檻（`/activities/*`）；本文上限 128 KB（`POLICY.EXAM_DRAFT_BODY_MAX`）、每人 30/min。舊版 App 不會呼叫，行為不變。
- **儲存**：只存 CourseLive DO 的 SQLite（`live_exam_drafts`，每人每輪一列，覆寫），**不寫 D1**，因此每次儲存沒有 D1 寫入成本；Worker 端只用既有的課程身分查詢。逐題用 `acceptAnswer` 驗證（影像答案要是本人已上傳的檔案），不符的題目不存並在回應 `rejected` 列出（App 保留本機版本）；不屬於該生考卷（抽題）的題目整份拒絕 `exam.errItemNotAssigned`。沒有帶 `base` 時，`seq` 較小的請求不覆蓋較新的草稿。
- **兩台裝置**（欄位全為選填，舊版 App 不送，行為不變）：每次 PUT 都是整份考卷，只比 `seq` 時，另一台一直開著的舊頁面會蓋掉較新的內容。
  - PUT 的 `base`（整數或 null）是這台裝置最後知道的伺服器草稿 `seq`（null＝沒有）。伺服器現有的 `seq` 不是 `base` 時不儲存，回 200 `{stale: true, seq, saved_at, saved, rejected: [], draft}`，`draft` 為現有草稿（同 GET 的形狀），App 合併後以新的 `base` 重送。相符就儲存，存下的 `seq` 為 `max(現有 + 1, 送來的)`，並在回應中告知。
  - `seq` 與內容都和現有的相同＝重送，照已儲存回應；`seq` 相同但內容不同＝兩台選了同一個數字，視為 `stale`。沒有現有草稿時一律儲存。比較與儲存在 DO 內同一個同步步驟完成，同時送達也只有一份成立。
  - PUT 的 `run_no`：與目前這一輪不同時 409 `exam.errStaleRun`，不儲存。
  - 交卷的 `from_draft: true`（自動交卷、而且頁面上沒有伺服器缺少的內容）：不論時間，以伺服器草稿為考卷；沒有草稿時以送來的答案為準。驗證、計分、抽題、冪等與一般交卷相同；已不符題目的個別答案略過，同結算。實際採用草稿時回應帶 `from_draft: true`（時間到時的空白卷改用草稿也是），`answers` 列出收下的題目。已交卷者一律 409 `live.errAlreadyAnswered`，允許修改的考卷也是，因為草稿一定比交卷舊。
  - 以 `from_draft` 採用草稿的考卷，在 10 秒內（`POLICY.EXAM_DRAFT_REPLACE_MS`）且仍在一般交卷的時間與寬限內，可被另一次「有答案、沒有 `from_draft`」的交卷取代一次，不允許修改的考卷也可以。取代是整份：後者沒有的題目變成未作答，因此兩台誰先送到，結果都一樣。同一列 `submissions`，`rev` 加 1；人數、統計與結算都由 DO 目前的資料計算，封存前也還沒有寫入資料庫，所以不會重複計算。限 10 秒是因為交卷後不再監控，否則可以先交再繼續寫。其他第二次交卷照舊拒絕。
  - 交卷的 `changed: [item_id, …]`（只限考卷的自動交卷，不可與 `from_draft` 並用）：這台裝置在它所知的伺服器草稿之後改過的題目。頁面上只要有一個字沒送出就送整份，而那份可能是舊的，會蓋掉另一台寫的內容；帶 `changed` 時，列出的題目以 `answers` 為準（`answers` 沒有＝清空），其餘以伺服器草稿為準；若這次是取代 `from_draft` 的考卷，其餘以那份考卷為準。因此兩台誰先送到，內容都相同。
    - 沒有草稿、也還沒有交卷時，就是送來的整份。草稿中已不符題目的答案略過；`changed` 的題目照一般規則驗證，不在考卷裡的題目與 `answers` 相同地拒絕。抽題、草稿裡的檔案、冪等（同一把鍵換了 `changed` 為不符）、時間、寬限與 10 秒內只取代一次都不變；以 `changed` 交的考卷不能再被取代。
    - 修改已交的考卷（允許修改）時只動 `changed` 的題目，其餘保留已交考卷的內容，不採用這個頁面送來的，也不看草稿（草稿比交卷舊），沒有草稿時也一樣；沒有答案的題目照舊保留原答案。
    - 合併過的回應帶 `merged: true`，`answers` 列出收下的題目，App 讀回考卷顯示。學生按下的交卷不帶 `changed`。
  - DO 的 `live_submissions.from_draft` 記錄這個狀態，不寫入資料庫。測試：`api/test/routes/examTwoDevices.test.ts`。
- **不是作答**：草稿不進 `live_answers`、統計、投影、教師控制台、轉存與匯出；其他學生與教師都讀不到（GET 只回本人）。DO 重啟後仍在。
- **結算**：考卷封存（`seal`，收尾寬限結束後）時，仍是 `in_progress`（沒交卷）且有草稿的學生，其草稿轉成一份 `submitted` 的繳交：`submitted_at` 為草稿最後儲存時間，選擇題自動計分、問答題待批改，與一般交卷相同；已交卷者不受影響（草稿丟棄）；沒有草稿者維持 `in_progress`。處理在封存計數之前、同一個交易內，之後該考卷所有草稿刪除。單一學生的作答時間先結束、考卷仍因他人延長而開放時，其草稿到整份考卷封存才結算。
- **App**：本機草稿仍是主要備份（16.8）；伺服器草稿距上次 60 秒（有變更時）送出，開啟監控時與每分鐘的心跳同一個請求（22.28）；換題時若已過 60 秒也送。進背景、離開頁面、恢復連線與作答時間結束前不等間隔，立即送出，失敗不提示、不阻擋作答與交卷。離開頁面或進背景時若上一次上傳還沒結束，等它結束後接著送剛打的內容；登出、換帳號或整個 App 關閉而離開的頁面不送。
- **App 還原與合併（換裝置）**：載入可作答且未交卷的考卷、以及 App 回到前景時讀 `GET .../draft`（最多每 10 秒一次，這段時間內再要求的在結束時補讀一次；已交卷、已結束不讀）。第一次顯示前最多等 2 秒，讀不到就照常開啟。
  - 本機草稿另存三項：`seq` 與 `synced`（最後已知的伺服器草稿；與本機答案相同時只記 `sent`），以及 `tried`（每題所有已送出、但不知道有沒有送達的答案，依序記 `seq` 與答案的摘要，送出前先寫入；收到儲存成功或合併後清空）。上傳帶 `base`（即 `seq`）與 `run_no`。
  - 讀到另一台裝置的草稿、或上傳得到 `stale` 時逐題合併：這裡在 `synced` 之後改過的題目（包括清空）保留；其餘以伺服器為準，包括在那裡清空的。`tried` 裡有和現在不同的答案，也算這裡改過、尚未送達（例如 A 改成 B 沒收到回應，又改回 A）。例外：這裡的答案是 `tried` 的最後一筆、之後的伺服器草稿又不同，視為另一台看過後改的，以伺服器為準；但伺服器的答案若是這台自己送過的舊值，仍保留這裡的。合併後以新的 `base` 在下一個上傳時機再送；連續被擋超過 5 次就等下一次修改。只有答案真的改變的欄位才會更動，游標不會跳。
  - 讀到之前（或確認沒有草稿之前）不上傳；讀取失敗時每 24 秒重試，恢復連線時立即重試，本機照常儲存。
  - 恢復連線時，失敗後拉長的上傳間隔歸零並立即上傳（尚未讀到伺服器草稿時先讀再傳）；自己的時間結束前 8 到 12 秒（隨機，避免全班同時）若有未送達的內容再上傳一次。這兩種額外上傳與前一次至少相隔 5 秒，低於伺服器的每分鐘 30 次。
  - 還原不算寫過字。不在考卷裡的題目、已不符題型或選項的答案不還原。標記與所在頁不跟著走。
  - 自動交卷時，頁面上沒有伺服器缺少的內容就帶 `from_draft: true`（不論在這台有沒有寫過字），回應帶 `from_draft` 時再讀回考卷顯示；有伺服器缺少的內容（包括被 `rejected` 的）則送出畫面上的答案，並以 `changed` 列出在這裡改過（含清空）的題目 id，伺服器只取這些題目，其餘以它持有的草稿或被取代的 `from_draft` 考卷為準；回應帶 `merged: true` 時同樣再讀回考卷。按下交卷與修改已交的考卷都不帶 `changed`，送的是整份。
  - 結束前 5 秒內聽到另一台裝置交卷，而這裡有未送達的內容、考卷又不允許修改時，立刻以 `changed` 送出：另一台若是以草稿自動交卷，伺服器把這些題目併入；若是學生按的，伺服器拒絕，改顯示那一份。只有從本機還原、又沒讀到過伺服器草稿的頁面不送，因為它可能比交出的那份舊。
  - 仍會遺失的情況：兩台改了同一題，後合併的那台為準；兩台在結束時都有未送達的修改，只有先到的那份算數（帶 `changed` 交出的考卷不能再被取代）；另一台由學生按下交卷後，這裡未送達的修改；離線到寬限之後才連上的修改（以伺服器草稿計分，並告知學生）；允許修改的考卷，未送達的修改留在收據下方，等學生自己交出。
- **教師結束考試**：App 收到考卷離開 `open`（倒數到期、個別時間到、教師結束都一樣）就立刻把畫面上的答案交卷，不等下一次草稿；寬限內送達即為正式交卷。沒寫過字的頁面在教師結束時不送出（同一份考卷可能開在另一台裝置或分頁），除非它有從本機還原、伺服器沒有的內容，而且已讀過伺服器草稿；結束後才收到的空白卷也以伺服器草稿的答案為準。沒趕上時由最後的草稿結算，且考卷關閉後畫面顯示伺服器收到的答案，不再顯示只留在裝置上的修改。

### 22.71 自訂日期與無限期課程（migration 0013_course_dates.sql）

課程除了學期制（22.62），還可以自己選日期，或不設結束日。`courses.date_mode` 明確記錄是哪一種；邊界為 NULL 早已代表「學期字串解析不出來」，不拿來兼用。

| `date_mode` | 意思 | `semester` | `starts_at` | `ends_at` |
|---|---|---|---|---|
| `term`（預設） | 學期制，22.62 不變 | 學期字串 | 學期開始 | 學期結束 |
| `range` | 手動選開始與結束日 | null | 開始日 00:00 | 結束日隔天 00:00（不含） |
| `open` | 無限期 | null | 開始日 00:00，沒填為 null | null |

日期都是課程地區（`term_region`）時區的日期。沿用 `term_starts_at`、`term_ends_at` 兩欄，所以課表、今日課程、好友週課表與到期封存都不必另寫一套。

**API**：`POST /courses`、`PATCH /courses/{cid}`、`POST /courses/{cid}/copy` 多收 `date_mode`、`start_date`、`end_date`（`YYYY-MM-DD`，結束日是最後一天，含當天）。課程列表與詳情多回 `date_mode`。

- 沒給 `date_mode` 的建立與複製就是學期制，舊版 App 不受影響；複製不沿用原課程的自訂日期。
- 編輯時改日期一定要帶 `date_mode` 和該模式的全部日期。只帶 `semester`（舊版 App）表示移到那個學期。`date_mode: "term"` 沒帶 `semester` 時用本學期。
- 送回一樣的日期不算更動：不檢查、不動 `auto_archive`，所以日期已過的課仍可改名。真的更動時 `auto_archive` 回到 1。
- 學校管理的課程（名冊同步）只能是學期制。
- 錯誤都在 `fields`：`dateModeInvalid`、`dateNotForMode`（這個模式不收的欄位）、`dateInvalid`、`dateRequired`、`dateOrder`、`dateEnded`（結束日早於今天）、`dateTooFar`（離今天超過 `COURSE_RANGE_MAX_DAYS`）、`dateTooLong`（長度超過它）、`dateModeManaged`，前綴 `courses.validation.`。

**無活動封存**：每天 03:00 那一輪的 `inactive-archive`（`lifecycle.archiveInactiveCourses`）封存 `COURSE_IDLE_DAYS`（365）天沒有活動的無限期課程，做法與效果和 `archiveEndedTerms` 相同，稽核 `details` 為 `{"reason":"inactive"}`。

- 不在請求中記「最後活動時間」。先用課程自己的 `updated_at` 篩選（部分索引 `ix_courses_open_idle`），再看既有資料有沒有一年內的時間：活動、點名、上課場次、公告、作業（含截止日與繳交、批改）、討論主題與回覆、訊息、簡報、新成員。每批一個查詢。
- 作答不另外查：開啟與結束都會更新活動的 `status_changed_at`，而且活動有最長開放時間。
- 只瀏覽課程不算活動。開始日在一年內或還沒到的也不封存。
- 解除封存會更新 `updated_at`，一年從那時重新算起。

**行事曆訂閱**：每門課依自己的日期重複，不再一律套用台灣學期。各地區的學期課用自己的起訖；`range` 用自己的日期；`open` 從開始日（沒填用建立日）到台灣下一學期結束，這個界線一年只動兩次，ETag 平時不變。日期內沒有那個星期幾的課不輸出。學期字串解析不了的課照舊用目前的台灣學期。

**封存列表**：有學期的在前、依學期新到舊；沒有學期的（含 `range`、`open`）集中在最後。

**上限**：`range` 與 `open` 不屬於任何學期，改算同一位老師最近 365 天建立的這類課程（含已刪除），同樣以 `COURSES_PER_TERM_MAX` 為限，超過回 409 `courses.errTermCourseLimit`。建立、複製、從學期制改過來時檢查。`COURSE_RANGE_MAX_DAYS`（1096）與 `COURSE_IDLE_DAYS`（365）由 `GET /config` 公開。

**測試**：`api/test/routes/courseDates.test.ts`。

### 22.72 個人題目集（migration 0014_question_sets.sql）

不屬於任何課程的題目：學生自行匯入來練習；教師先上傳，之後再挑題加入自己教的課程。錯題複習沿用 22.52（`/me/review/*`），不在這裡。

**資料與成本**：一份題目集就是一列，所有題目放在 `items_json`，讀一份是一句 SQL；清單只讀中繼資料、不讀題目。練習由 App 在本機批改，作答不送請求，練習結束才寫一次結果。不使用 Durable Object，也不發即時提示；圖片放在 R2（22.95）。一份題目集最多 `QUESTION_SET_ITEMS_MAX`（500）題，App 取自 `GET /config`。以下句數都含登入重讀 1 句：清單、讀取、改名、儲存結果各 2 句，匯入預覽 1 句，建立與修改題目各 5 句（交易與鎖，同一次來回；有圖片時 6 句），加入課程（不論幾題）9 句；帶 `Idempotency-Key` 再加 2 句。

**題目**：`{id, type: single|multi|text, prompt, media_file_id, options: [{id, label, media_file_id, is_correct, misconception}], allow_other, correct_text, tags, chapter}`。

- 規則與課程匯入相同（題目必填、選擇題至少 2 個選項、單選最多 1 個正解、標籤與迷思概念的限制），所以存得進來的題目都能加入課程。選擇題可以沒有正解（調查題），App 練習時不計對錯。
- `id` 可由 App 給 UUID，沒給由伺服器產生；選項 `id` 只在題內唯一。修改時送回原 `id` 就會保留，練習結果才對得上。
- `correct_text` 是問答題可接受的答案（一行一個，格式同 22.31），只能由 JSON 建立或修改時填；檔案匯入只有 QTI 的填空答案會帶入（22.56.1）。`null` 由本人自評。
- `chapter` 是題目所屬的部分（檔案匯入時取自「章節」欄），App 依它分部分顯示與練習（22.95）。QTI 帶來的章節與標籤過長時截到上限（50、30 字），匯入的題目集才能原樣送回修改。

| 端點（皆為本人；別人的題目集一律 404） | 說明 |
|---|---|
| `GET /me/question-sets` | `{sets: [{id, title, item_count, bytes, rev, created_at, updated_at, clear_at}]}`，依更新時間新到舊；`clear_at` 見 22.97 |
| `GET /me/question-sets/template?format=&lang=` | 匯入範本（與課程的相同，不必是課程教師） |
| `POST /me/question-sets/preview` | 檢查檔案，不寫入。本體與回應同 `POST /courses/{cid}/question-imports/preview`；`new_folders` 一律為空，`checks` 不比對題庫；超過 512 KB 在預覽就回 413 |
| `POST /me/question-sets` | 原始檔案（`?title=`，QTI 可加 `skip_invalid=1`）、JSON `{title, csv}` 或 JSON `{title, items?}`。201，中繼資料加 `skipped`。可帶 `Idempotency-Key`（比對檔案位元組、名稱與 `skip_invalid`） |
| `GET /me/question-sets/{id}` | 中繼資料加 `items`、`progress`、`history`（22.99）、`share`（22.82）。AI 工具的請求 `share` 一律是 `null`，另附 `shared`（docs/11 §3） |
| `GET /me/question-sets/{id}/share` | `{title, shared}`，不含連結；關閉分享的修改紀錄讀這個（docs/11 §8） |
| `PUT /me/question-sets/{id}` `{title, items}` | 用同一個 id 整份放回，還原 AI 工具的修改或刪除用（docs/11 §8）。已刪除的只有 30 天內、由 AI 工具刪除的才能放回；別人的 id 與其他情況是 404；練習結果與分享連結不會回來 |
| `PATCH /me/question-sets/{id}` `{rev, title?, items?}` | `items` 整份取代。回中繼資料；有送 `items` 才回 `items`。版本不符 409 `common.errConflict`（`current_rev`） |
| `DELETE /me/question-sets/{id}` | 204 |
| `PUT /me/question-sets/{id}/progress` `{items: {題目 id: {last_correct, wrong_count, at}}, sessions?, forget_sessions?}` | 204，`items` 整份取代（只練部分題目時，App 要先與讀到的 `progress` 合併再送），不動 `rev` 與 `updated_at`。最多 500 筆；已不在題目集裡的題目讀取時略過 |
| `POST /me/question-sets/{id}/add-to-course` `{course_id, item_ids, folder_id?, status?}` | 該課程的教師或助教，課程未封存。201 `{created, activity_ids, status, text_keys_dropped}`。可帶 `Idempotency-Key` |
| `POST`、`DELETE /me/question-sets/{id}/items` | 加上幾題、移除幾題，不必送整份（22.95） |
| `POST`、`DELETE /me/question-sets/{id}/share` | 開啟、關閉分享連結（22.82） |

**圖片**：題目與選項都可以有圖片，QTI 的圖片也會存下來，見 22.95。

**加入課程**：複製成 `question` 活動，與課程匯入共用同一段寫入（`questionInserts`），預設 `ready`、照題目集的順序、稽核 `activity.import`（`format: question_set`）。全部成功或全部不寫。之後兩邊各自獨立。`correct_text` 只有考卷能存（22.31），加入時不帶過去，數量在 `text_keys_dropped`；`chapter` 不會自動建立章節，由 `folder_id` 指定。與課程匯入一樣不發 `course.changed`。

**上限**（`POLICY`，並放進 `GET /config` 的 `policy`）：每人 `QUESTION_SETS_MAX` 50 份（409 `qset.errTooMany`；以每人一把的 advisory lock 計數，同時建立也不會超過）、每份 `QUESTION_SET_ITEMS_MAX` 500 題（一次匯入或一次加上最多 `QUESTION_IMPORT_MAX_ROWS` 200 題）、請求 `QUESTION_IMPORT_BODY_MAX` 1 MB（壓縮檔同課程匯入，`QTI_IMPORT_BODY_MAX` 20 MB）、題目 JSON `QUESTION_SET_MAX_BYTES` 512 KB（413）、每人所有題目集合計 `QUESTION_SETS_TOTAL_MAX_BYTES` 5 MB（409 `qset.errStorageFull`，帶 `max_bytes`、`used_bytes`；建立與修改題目都在同一把鎖內檢查，沒有變大的修改一律可存）、名稱 `QUESTION_SET_TITLE_MAX_CHARS` 100 字。合併帳號後可能超過份數或總量，資料全部保留，只是不能再新增或變大。限流只用 Rate Limiting binding（匯入、建立與加入課程 30/分，其他寫入 60/分）。

**考試專用 session**（22.67）：採允許清單，這些端點不在內，一律 403 `auth.errExamSessionScope`。

**測試**：`api/test/routes/questionSets.test.ts`、授權矩陣、`api/test/seb/examSession.test.ts`。

### 22.73 數量上限（migration 0015_files_course.sql，只加索引）

**課程人員**：一門課的教師＋助教最多 `COURSE_STAFF_MAX`（20）人，未接受的邀請也算（邀請當下就是有效成員列，所以接受邀請不會再增加）。超過回 409 `courses.errStaffLimit`，附 `{max}`。
- 新增教師、新增助教、平台管理員指派教師：與正式寫入同一批，先取課程鎖再計數（`roster/capacity.ts` 的 `staffGuard`），同時新增也不會超過。邀請陌生信箱時先查一次，避免替加不進來的人建帳號。
- 已經是有效人員的人一律放行，所以助教升教師不受影響；原本就超過上限的課程保留所有人，只是不能再加。課程已沒有教師時，平台管理員指派不受上限限制，否則課程會永遠沒人能管理。
- 校務名單同步：先處理教師再處理助教，放不下的列在該課程的 `errors` 回報，其他列與學生照常同步。
- 帳號合併：只會把兩列合成一列，人數不會增加，不檢查。課程複製只帶入新的開課教師。

**其他數量**：共用 `api/src/lib/caps.ts`，超過一律回 409 `common.errLimitReached`，附 `{what, max}`。計數寫在新增那一句 INSERT 的時間欄位裡，超過就讓整批失敗，**不多送任何 SQL**，也沒有計數欄位（例外：帶圖片的匯入多一次查詢，先確認放得下才存圖片）；作答與簽到路徑完全沒動。只算未刪除的列，刪除後就有空位。這裡不加鎖，同時送出的請求可能略微超過，只有座位、分組與課程人員需要精確。

| `what` | 上限 | 範圍 |
|---|---|---|
| `activities` | 2,000 | 每門課；複製活動、複製課程、匯入題目同樣適用 |
| `assignments` / `announcements` / `topics` | 300 / 1,000 / 2,000 | 每門課 |
| `replies` | 1,000 | 每個討論主題 |
| `messages` | 2,000 | 每門課每位學生的私訊（不能刪除） |
| `folders` | 200 | 每門課；活動自動建立的日期資料夾不計也不擋，複製課程帶來的資料夾不擋 |
| `attendance_sessions` / `attendance_schedules` | 1,000 / 40 | 每門課；排程會先算進它要建立的所有場次 |
| `joined_courses` | 100 | 每位學生未封存的課程；只擋自己用代碼加入，教師加入與名單匯入不擋 |
| `activity_runs` / `score_corrections` | 100 / 100 | 每個活動 |
| `roster_freezes` | 100 | 每門課已解除的凍結 |
| `blocks` / `reports` | 1,000 / 100 | 每人；檢舉只算未處理的，重複封鎖或檢舉同一對象不受影響 |
| `course_files` | 5,000 | 每人每門課的檔案數，與容量配額同一個查詢 |

加退選差異報告每門課只留最新 `ROSTER_DIFFS_KEEP`（30）筆，也就是畫面原本顯示的筆數；新增時同一句刪掉更舊的。

**`EXAM_WINDOWS_BULK_MAX` 維持 200**：考試進行中，每位學生要一次 Durable Object 呼叫，免費方案一個請求的子請求數有限；全班延長應使用考試本身的延長功能。資料庫寫入已改成一句多列。

**檔案容量**：每人每門課 2 GB、每門課 30 GB 的配額現在也套用在複製活動與匯入題目的圖片；整門課程複製仍不檢查（有自己的檔案數與容量上限）。R2 免費額度是整個帳號 10 GB，所以 30 GB 在免費方案擋不住任何事，單一課程就能超過。配額數值未更動。`ix_files_course` 讓配額查詢不必掃描整張 `files`。

**測試**：`api/test/routes/staffLimit.test.ts`、`api/test/routes/caps.test.ts`。

### 22.74 題目分頁與帳號入口（App；不需 migration）

**導覽**

- 底部導覽為首頁、課程、題目、課表。帳號改由右上角的頭像開啟，手機、平板、桌面共用同一個機制：`AppShell` 用 `UHeadEnd` 提供 `AccountButton`，`UTopBar` 在沒有返回鍵的頁面把它放在標題列最右邊；首頁沒有標題列，放在鈴鐺右邊（載入中與錯誤畫面也有，才有辦法登出）。大螢幕點開是選單，其他尺寸直接開帳號頁。
- `/me` 與 `/me/:section` 移出 shell，成為蓋在上面的一頁。頭像以 `push` 開啟，返回時原分頁的狀態還在；由連結直接開啟時返回首頁。從帳號頁往下開也用 `push`：`go` 會卸掉底下的 shell。
- `/study` 保留（通知連結用），轉到 `/questions?tab=review`。首頁第一行太窄時省略問候語，不壓縮日期。

| 路徑 | 內容 |
|---|---|
| `/questions?tab=review\|sets` | 「錯題複習」（22.52 的內容）與「我的題目」。沒指定時：學生開複習，其他人開我的題目，除非已載入的課程中有以學生身分修的課（不為此多送請求）；之後停在上次的區塊 |
| `/questions/import` | 與課程匯入同一頁（`QuestionImportPage`，沒有課程代碼時存成自己的題目集） |
| `/questions/:id`（`?select=all`） | 題目集：練習、編輯、改名、刪除、加入課程 |
| `/questions/:id/edit`（`?item=`） | 新增或修改一題 |
| `/questions/:id/practice`（`?only=wrong`、`?shuffle=1`） | 練習 |

**版面**：分段切換靠內容左緣、只佔文字寬。「錯題複習」分成幾個有標題的區塊，各是一張卡片：今日複習（題數與「開始複習」）、考試倒數（新增日期與加入行事曆在標題列）、建議時段（先列 3 個）、錯題本（先列 5 題）、提醒。`expanded` 以上分兩欄（左：今日複習、錯題本；右：倒數、時段、提醒），否則依上述順序一欄。作答中只顯示題目。桌面寬度時，此頁與題目集、分享頁從左緣起使用整頁寬；修改題目是表單寬；練習一次一題、置中。

**請求數**：區塊第一次顯示才讀資料，不輪詢、不自動重試（失敗顯示「重試」）。清單與題目集讀一次後由各次回應更新，不重讀。複習區塊離開 15 分鐘以上再回來才重讀，也可下拉更新。題目集頁讀課程清單（整個登入期間共用一份）判斷是否任教；章節在選了課程後才讀。

**練習**：全部在本機進行，作答不送請求。選擇題完全相符才算對；問答題依可接受的答案比對（去頭尾空白、不分大小寫），沒有答案時自評，比對為錯也可改為「我答對了」。沒有正解的選擇題不計分也不記錄。結束或中途離開時，把本次結果併入讀到的 `progress`，以一個 `PUT …/progress` 送出；沒作答就不送。失敗時顯示重試按鈕，不自動重送。直接關閉瀏覽器分頁時，該回合尚未送出的結果會遺失。

**編輯**：每次儲存送整份 `items`，保留題目與選項 `id`、迷思概念、標籤、章節。遇到 409 會重讀題目集、保留表單內容並請使用者再存一次；第二次儲存只取代這一題，其他人的修改不受影響。

**加入課程**：任一未封存課程的教師或助教可用，匯入完成後也可直接前往。選課程、章節（可不指定）、草稿或可開放；每種選擇組合各有一把 `Idempotency-Key`。有問答題答案未帶入時會說明，並提供課程題庫的連結。

**與伺服器的差異**：伺服器比對問答題時另做 Unicode NFC 正規化，Dart 沒有內建，App 練習時不做，由「我答對了」補足。

**測試**：`test/features/questions/questions_test.dart`（含中英文、320 px、字級 200%、深色）、`test/core/routing/router_test.dart`、`test/features/auth/account_test.dart`（各帳號子頁開啟後返回，內容仍在）。

### 22.75 課程日期的選擇與分學期的課表（App；不需 migration）

**課程日期**（後端規則見 22.71）：建立、編輯、複製課程的表單先選「學期／自訂日期／無限期」，再填該種的欄位（`CourseDateFields`）。

- 日期一律是課程地區的日期，不用裝置時區。邊界必為當地午夜，所以 App 只需各地區的標準時差，四捨五入到最近的午夜就是正確的日期，有沒有日光節約時間都一樣（`regionDay`）。`ends_at` 是最後一天的隔天，顯示與選擇時減一天。
- 建立與複製成學期制時不送 `date_mode`（舊版後端相容）。編輯時日期或地區有改才送，並送該模式的全部日期；從自訂日期改回學期制送 `date_mode: "term"`。
- 起訖沒選或順序不對，送出前就擋；其他錯誤（`fields`）顯示在對應欄位。
- 學校管理的課程固定學期制：課程詳情給教師與助教多回 `school_managed`。
- `GET /config` 沒有 `COURSE_IDLE_DAYS` 的舊後端不顯示這個選擇；課程沒有 `date_mode` 當作 `term`。
- 課程列表與課程設定在原本顯示學期的地方顯示日期或「無限期」。封存列表沒有學期的課仍集中在「未分學期」，各列顯示自己的日期。
- 複製中斷後續傳要送一樣的內容，所以日期和名稱一起存在裝置上。

**課表的學期**（`TimetableTerms`）：頁面標題就是目前顯示的學期（字比一般頁面標題小），點一下開選單切換。看好友的課表、或課程還沒讀到時，標題是「課表」。

- 不增加請求：各地區的本學期與下學期放進 `GET /config` 的 `terms`（`[{id, current, next}]`，形狀同 `GET /courses/terms` 的 `regions`；純計算、邊緣快取，不查資料庫）。目前是哪個學期由 App 依時鐘判斷，跨學期時不必重新載入。沒有 `terms` 時從課程自己的學期推算，再沒有就只寫「本學期」。
- 用哪個地區的學期：進行中的學期課最多的地區；沒有進行中的就看全部學期課，再看所有課程；都沒有用台灣。數量相同依地區 id。
- 下學期：開始前 45 天內，或已經有課在裡面（無限期的課不算，否則永遠都有）就出現在選單。45 天內而且已有課時，學期名稱旁的箭頭多一個小圓點（報讀時說「下學期 115-2 的課表」），從選單切換；不另外佔一行，也不自動切換。
- 預設是本學期，學期一到就跟著換。選擇只在頁面開著時有效，不儲存。
- 以前的學期：第一次選擇時才讀 `GET /courses?archived=true`，之後沿用。失敗不自動重試，顯示重試按鈕。只列有上課時間的學期；沒有落在任何所列學期的課（其他地區、自訂日期）自成一項。

| 課程 | 本學期 | 下學期、以前的學期 |
|---|---|---|
| 學期制 | 現在在期間內（和上課提醒、首頁相同） | 該課學期的中間點落在這個學期。同地區就是同一學期；不同地區只會落在其中一個 |
| 自訂日期 | 和學期重疊而且還沒結束；還沒開始的會標日期，不會顯示進行中 | 只要重疊 |
| 無限期 | 開始日早於學期結束 | 下學期：開始日早於學期結束。以前的學期不顯示 |
| 學期字串解析不出來 | 顯示 | 不顯示 |
| 自己手動加的課 | 顯示 | 不顯示，也沒有新增按鈕 |

今天、現在時間線與進行中只在本學期顯示。好友的課表仍然只有目前這週。上課提醒、首頁與行事曆訂閱不變。

**測試**：App `test/features/courses/course_dates_test.dart`、`course_copy_test.dart`、`test/features/timetable/timetable_terms_test.dart`；API `system.test.ts`、`courseDates.test.ts`。

### 22.76 學生個資與資訊安全檢查（不需 migration）

給老師的說明、資料位置、控制措施、未解決風險與主控台檢查清單在 [`security-privacy.md`](security-privacy.md)。這次改了：

- **錯誤訊息不帶參數值**：drizzle 把查詢參數（姓名、email、學號）寫進 `Failed query` 訊息，進而流入日誌與 Sentry。`db/index.ts` 在拋出處移除，保留 SQL 與 `cause`。
- **日誌與 Sentry 不存網址**：`invocation_logs: false`；Sentry 事件只留 method 與 `route` 標籤。行事曆權杖在路徑裡，後台搜尋字在查詢字串裡。
- **Sentry 只在有錯誤時啟動**：HTTP 請求不套 SDK 的請求包裝，`lib/sentry.ts` 的 `withErrorReports` 只記下請求，`captureError` 要回報時才在 `waitUntil` 裡初始化 SDK，沒出錯的請求不付這個 CPU 成本。所以請求的錯誤事件沒有 breadcrumb，前後文看 Workers Logs；cron、queue、Durable Object 仍用 SDK 的包裝。不設 `tracesSampleRate`（設 0 也不行）：有設值時，呼叫端帶 `sentry-trace` 標頭就能讓 SDK 送出含網址路徑的追蹤資料，而 `beforeSend` 不處理追蹤資料。
- **檔案邊緣副本**：命中時也回 `private, max-age=300`（原本回副本自己的 `max-age=3600`，共用代理可保存），寫入改用 `waitUntil`，不再先把整個檔案讀進記憶體。上傳檔與投影片共用 `serveWithEdgeCopy`。
- **照片拍攝地點**：上傳的 JPEG 在串流經過時就地清空 GPS 與 XMP，長度與方向不變，不增加請求或 SQL。
- **`GET /admin/users`**：`email` 只在超級管理員帶 `show_email=true` 時回傳，否則為 `null`；查詢寫稽核 `admin.user_list`（`{searched, emails_shown, results}`，不記搜尋字）。`PATCH` 的回應同樣為 `null`。
- **學校串接密鑰**：SSO 的 `token_endpoint` 或選課 API 的 `url` 換了主機而沒有重新輸入密鑰，回 400 `schools.validation.secretAgain`。
- **校務名單同步紀錄** 90 天後刪除（`ROSTER_SYNC_RETENTION`），摘要含無法排入者的 email。
- **資料審查包**：改正資料庫（Neon，並列為子處理者）、刪除課程與帳號的範圍、作業檔案與學號期限。
- **匯出**：公式防護加上全形 `＝＋－＠` 與換行。

**測試**：`authz/matrix.test.ts` 的「student personal data sweep」以學生、被移除的學生與訪客讀取每一條 GET，確認沒有同學的 email 或學號，且只有六個公開端點可被共用快取。新增 GET 路由會自動納入。其他：`db/queryErrors`、`lib/photoLocation`、`lib/sentry`、`routes/uploads`、`routes/admin`、`jobs/cleanup`。

### 22.77 降低資料庫、Durable Object 與排程用量（migration 0019 只刪除沒用到的索引）

目標是在免費方案上撐最多的人。用量、額度與升級時機見 `docs/database.md`「成本與免費方案」。

**登入檢查順便讀**（`middleware/firstRead.ts`、`db/read.ts`、`middleware/auth.ts`）：每個請求本來就要一句確認帳號與登入狀態。現在路徑指到的課程身分、SEB 設定、點名單，以及路由自己的讀取（`signedInWith`）都合在同一句。

- 每個請求仍然重新讀登入狀態、角色與課程身分，沒有跨請求記憶，所以撤銷登入、移除成員、隱藏課程在下一個請求就生效。
- 檢查的順序與錯誤碼不變。路由的資料先讀出來，但檢查沒過就不使用。
- 沒有預先讀到的資源，守門程式自己查詢；`sebGate` 不會因此放行。
- 每多一次來回，離資料庫遠的使用者就多等一趟：台灣的網路業者常把請求送到美國西岸的機房，從那裡到新加坡的資料庫一趟約 200 ms。所以讀取要能在身分還沒確認前就送出：看得到什麼由同一句 SQL 判斷（`isStaffOf`，例如活動清單的 `activityListRead`），第二段讀取用子查詢接第一段（例如學習分析的 `learningRead`）。
- 首頁（`GET /me/home`）只有一句：課程清單直接讀資料庫（`myCoursesRead`，不經 `user-courses` 快取），各清單用 `myCourseIds` 子查詢決定讀哪些課程，條件與「我的課程」同一份；開放中考試的個人時段與標題也在同一句。子查詢一律經 `lib/sql.ts` 的 `inIds`（`= ANY(ARRAY(SELECT …))`），才會走索引。
- 經 UniAuth 登入：帳號與公開資料一起讀，加上建立登入，共 2 句；學校登入再加一句（寫下學校的說法，同時讀學校）。帳號剛建立、或學校、身分在這次登入中變了，才重讀公開資料。App 換發學校登入碼是兩趟：用掉登入碼並讀帳號（一筆交易）、建立登入。
- 要先問 CourseLive 才知道該讀什麼時，兩邊同時問：進行中的作答列表同時讀全班姓名，名單外的人才另外查一次。

**一次寫入只送一句**（`lib/writeTogether.ts`、`services/courses/oneWrite.ts`）：交易的 BEGIN 與 COMMIT 各算一句，所以改兩張表原本要 4 句。現在把各個寫入放進同一句的 CTE，一樣是全部成功或全部不做。

- `writeTogether`：各寫入互不相依時用。`writeCounted` 另外回傳第一個寫入改到幾列，後面的寫入可用 `firstApplied` 當條件，第一個沒改到列就不做。
- `oneWrite`、`oneWriteRow`：後面的寫入要看前面有沒有改到列時用（`wrote(i)`、`auditWhen`）。
- 同一句裡的各個寫入看到的是同一份舊資料，也不保證先後。後一個寫入要讀到前一個的結果，或兩個寫入會改到同一列時，仍用 `runBatch` 的交易。
- 寫完不再重讀一次組回應：回應用寫入的值，或 `RETURNING` 的值。
- 沒有變動就不寫：公告已讀、全部已讀、討論區已讀，沒有新內容時不碰資料庫。

**統計只讀一門課的列**（`services/stats/scope.ts`）：`responses` 與 `attendance_records` 放所有課程的列，索引在活動與點名單上。直接 JOIN 時 Postgres 會高估列數而掃整張表，所以先用 `= ANY(ARRAY(SELECT …))` 找出課程的活動，再走索引。新增統計時照用。清單參數一律用 `lib/sql.ts` 的 `inList`（`= ANY($1)`）：長度不同仍是同一句，Postgres 可以重用查詢計畫。

**公告內文放 Cache API**（`services/announcements/announcements.ts`、`lib/cache.ts` 的 `cachedRevision`）：

- 先授權。每次都從資料庫讀公告的 id、標題、`rev`、作者名字、已讀與未讀數，再用 `id.rev` 清單的雜湊當鍵找內文。
- 編輯、刪除、發布、作者改名都立即生效。只有附件資訊在 `rev` 沒變時被改動，最多晚 1 小時。快取裡只有內文與附件清單，沒有已讀狀態、姓名或依角色不同的內容。
- 讀內文時 `rev` 已經變了就不存。快取失敗就讀資料庫。

**不快取**：答案與正解、未開放或排程中的內容、每位學生各自的抽題、已讀狀態、姓名學號。題目與活動定義也不快取：App 上課時的題目由 WebSocket 送來，`GET /activities/{id}` 很少呼叫，而且合併後只剩 2 句，快取省不到多少，卻多了洩漏正解的風險。

**CourseLive 的寫入列數**（`durable-objects/live/store.ts`）：`live_answers` 等五張表改為 `WITHOUT ROWID`，並拿掉次要索引（索引每列都算一次寫入）。`live_answers` 的主鍵改成 `(activity_id, run_no, respondent_key, item_id)`。舊物件在下次啟動時於同一個交易內轉換。**不能回滾到這版之前**：舊程式用舊主鍵寫入，已轉換的課程會拒絕所有作答，出問題要往前修（`runbook-launch.md`「回滾後的 Durable Object 與 Queue」）。結算與統計改成掃描該活動的列，讀取列數變多，但寫入額度緊得多（數字見 `database.md`）。閒置期限落後 60 秒以上才寫回，所以閒置關閉最多早 60 秒（總長 12 小時）。即時統計的 `stats.update` 與 `answer.accepted` 不寫入 `events`（`seq` 0），重連時依目前資料補送。

**每小時排程**（`jobs/hourly.ts`）：每次執行後把「下次可能有事的時間」存進 JobAlarm，時間沒到就不碰資料庫。

- 會產生工作的寫入（作業期限、加入課程、提醒設定、名單來源）會清掉這個時間，清單在 `middleware/jobsWake.ts` 的 `HOURLY_WORK_ROUTES`。
- `PATCH /me` 不在清單內：只有送出 `notify_prefs` 時才可能產生每小時工作（學習提醒開關），由 `updateProfile` 自行通知；改語言、關閉提示等不會呼叫 JobAlarm。
- 清除失敗就在 KV 記一筆，下一個整點補跑。無法判斷時照常執行。
- 沒有任何通知時最多睡 6 小時（`HOURLY_IDLE_MAX`）。例如名單同步剛加入的學生，作業到期提醒最多可能晚 6 小時。JobAlarm 的對帳也在這裡：平台放棄的 alarm、或沒有錯誤就遺失的喚醒，原本 1 小時內補上，現在最多 6 小時，會影響排程點名、排程活動與 live sweeper。
- **新增每小時工作時**，要同時在 `nextHourlyAt` 加上它的時間，並把會產生工作的路由加進 `HOURLY_WORK_ROUTES`。

**測試**：`perf-budget.test.ts`（每個熱門路由的句數上限）、`middleware/firstRead.test.ts`、`routes/announcementsCache.test.ts`、`jobs/hourly.test.ts`、`do/courseLive.cost.test.ts`。

### 22.78 自動重試的上限與簽到相機（只改 App；不需 migration）

#### 22.78.1 自動重試

**政策**（`core/network/retry_policy.dart`）：`ProviderScope(retry: appRetry)` 取代 Riverpod 預設（任何錯誤都重試 10 次，0.2 秒起，這就是行事曆訂閱看起來每秒重試的原因）。

- 只重試可能自行恢復的錯誤：無回應、502、503、504，以及 `Retry-After` 不超過 15 秒的 429。其他 4xx、500、程式錯誤只請求一次。
- 最多再試 2 次，間隔 2、6 秒，各加 0–50% 隨機延遲。之後顯示錯誤與重試按鈕，每按一次請求一次。
- App 在背景、離線或閒置 10 分鐘時不重試。
- 設定、表單選項與已有重試按鈕的頁面用 `noRetry`，失敗就直接顯示按鈕。
- 題目、選項與作答的圖片（`features/activities/media_image.dart`）照同一套規則，另外 429 的 `Retry-After` 在 1 分鐘內也等：考卷不在本頁的題目仍保持掛載，圖片會一起載入，可能超過每分鐘 120 次的上限，而且沒有別的動作會再要一次。之後在圖片的位置顯示「重新載入圖片」，點一次請求一次；圖片點選題也一樣，投影畫面的一般圖片只自動重試。403、404 不重試，也沒有按鈕。
- 重複讀取用 `PollLoop`：失敗後等 5、10、20、40 秒，連續失敗 5 次停止，顯示「已停止自動更新」與按鈕。

| 迴圈 | 原本 | 現在 | 達到上限後 |
|---|---|---|---|
| Provider 預設 | 0.2→6.4 秒，10 次，任何錯誤 | 2、6 秒，2 次，僅暫時性錯誤 | 重試按鈕 |
| 行事曆訂閱、學期選項、點名排程 | 同上 | 不自動重試 | 重試按鈕 |
| 登入更新遇 503 | 0.4、1.2 秒 | 1、3 秒＋隨機 | 錯誤頁的重試 |
| 即時連線 | 上限 0.5→30 秒，最短 0.25 秒，8 次 | 上限 2→30 秒，最短 1 秒，8 次，遵守 `Retry-After` | 橫幅按鈕、回到前景 |
| 即時連線中斷時的輪詢 | 5、15、30、60 秒 | 同左＋隨機 | 橫幅按鈕；有開放中的題目或點名時每 60 秒繼續 |
| 待送匣（作答、交卷、簽到） | 5、10、20、30 秒，不停 | 5、10、20、30、60 秒＋隨機，離線暫停，遵守 `Retry-After` | 不放棄；連線恢復或回到前景立即送，另有按鈕 |
| 考試監控事件 | 2、5、15、30 秒，不停 | 再加 60 秒＋隨機 | 不放棄；連線恢復立即送 |
| 考卷草稿備份 | 每 60 秒 | 失敗後 24 秒，連續失敗時逐步拉長到 120 秒 | 不停；本機有完整副本 |
| 匯出狀態（頁面、對話框） | 每 3 秒，不停 | 伺服器完成時通知（§9.4.6），另每 60 秒保底讀取一次，10 次 | 按鈕 |
| 統計計算中（202） | 照伺服器秒數，不停 | 至少 3 秒並逐次拉長，10 次 | 按鈕 |
| 互評主控台與投影 | 每 5 秒，失敗也不停 | 成功時每 5 秒，連續失敗 5 次停止 | 按鈕 |
| 投影遙控 | 每 30 秒，不停 | 連續失敗 5 次停止 | 按鈕 |
| 點名碼投影 | 失敗後每 3 秒，不停；第一次就失敗則不再讀取 | 3、5、10、20、30、30、30 秒＋隨機，離線時不請求也不計次 | 投影列的按鈕 |
| 推播權杖登記 | 每次回到前景 | 失敗後至少隔 1 分鐘 | 下次回到前景 |

檢查後不需修改：課程複製（2、5、10 秒後給按鈕）、站台公告（10 分鐘）、教師申請（3 分鐘）、好友（回到前景且隔數分鐘）、APNs 權杖（只在裝置上等，5 次）、字型與延遲載入（一次）、上傳（手動）。

**行事曆訂閱**：伺服器只在開啟或重設時回傳連結（只存雜湊）。App 原本接著又讀一次，把連結蓋掉，所以連結從未顯示；現在直接使用該次回應，也少一次請求。

#### 22.78.2 簽到頁的相機

點名碼只有輪換的一種（`code_required`）。需要碼、點名開放、尚未簽到、沒有待送的簽到、也不在考試中時：

- **手機與平板**（iOS、Android 的 App 與瀏覽器）自動以後鏡頭掃描；**筆電與桌機**（含觸控 Windows 筆電）先顯示輸入欄，相機在按鈕後。判斷用 `defaultTargetPlatform`：網頁版由 Flutter 依作業系統判定，並以觸控點數分辨自稱 Mac 的 iPad。
- 預覽在同一頁，高度為畫面的 35%（120–280 px），輸入欄一直都在。掃到這張點名單的碼就送出並關閉相機；掃錯或過期會說明原因並繼續掃；被拒絕的同一個 QR 不再送出。
- 沒有權限、相機被占用或無法使用時改為輸入，並說明原因。同一次執行不再自動開啟，按鈕仍可再試。
- 簽到、離開、被其他頁面蓋住、進入背景時釋放相機，回來時再開啟。背景由生命週期事件直接釋放，因為隱藏的 App 不會重繪。
- **解碼器**：瀏覽器有 `BarcodeDetector` 就用它，否則載入同源的 `/zxing/`（`zxing-wasm` 3.1.6，由 `scripts/build-site.sh` 從 `api/node_modules` 複製，需要時才下載）。套件預設的 CDN 會被 CSP 擋下，CSP 沒有放寬。`flutter run` 沒有 `/zxing/`。套件指定 3.1.8，升級時兩者一起確認。

**測試**：App `test/core/network/retry_policy_test.dart`、`test/features/attendance/check_in_camera_test.dart`、`console_test.dart`、`test/features/timetable/calendar_feed_test.dart`，以及待送匣、草稿、匯出、統計與 `live_socket` 的測試。

### 22.79 網頁外框顏色、App 更新、示範站（不需 migration）

**外框顏色**：瀏覽器與 PWA 的狀態列、導覽列與捲動超出的區域，只有啟動畫面是藍色。`PageGround`（`MaterialApp` 之下）在 Flutter 第一次畫面後，把 `html`、`body` 背景與第一個 `theme-color` 改成目前外觀的紙張色，系統深淺色或使用者固定的外觀改變時跟著改。Flutter 引擎自己會另外加一個 `theme-color`（主色），瀏覽器取第一個，所以不受影響。`manifest.json` 的顏色只用在安裝後的啟動畫面，維持不變。後台的 `theme-color` 改為深淺各一個紙張色。

**App 更新**

- 更新後回到原本的畫面：Google Play 與 App Store 都沒有這個功能（Play 文件：安裝後 App 從主畫面重新開始）。由 App 自己做：iOS、Android 在換頁時把目前路徑（只有路徑、`tab` 與 `view`，不含其他參數）存在裝置的 session 範圍，登出就清除。下次啟動時，**版本不同**而且在 30 分鐘內才開回那一頁，只用一次；一般冷啟動照常到首頁。連結與通知優先；頁面權限照原本的規則重新檢查。不還原：考試、即時分頁與底下所有頁面、簽到、投影簽到碼、加入課程、登入、SEB 頁面、個人連結。網頁重新載入本來就會停在原網址。
- Android 用 Google 的 `com.google.android.play:app-update` 2.1.0（最低 API 14），以一個小的 method channel（`PlayUpdates.kt`）呼叫。沒有用第三方套件 `in_app_update`：只需要四個呼叫，少一個要跟著 Flutter 與 Gradle 升級的相依套件。
- 每次啟動最多問 Play 一次，而且要在首頁、課程、題目、課表其中一頁、沒有未送出的作答時。有新版時由 Play 的對話框詢問，背景下載；完成後在這四頁上方顯示「新版本已下載完成／重新啟動」。課程頁、考試、簽到與對話框都蓋在它上面，不會被打斷。拒絕後同一版本七天內不再問，更新的版本隔天才問。不輪詢，不呼叫自己的伺服器。
- iOS：Apple 沒有 App 內更新的 API，App 改讀 App Store 的公開查詢 `https://itunes.apple.com/lookup?id=<編號>&country=tw`（`store_updates.dart`，編號取自 `APP_STORE_URL`）。請求直接送到 Apple，只帶 App 編號：沒有登入憑證、`X-UniCou-App` 或任何使用者資料；逾時 5 秒，任何失敗都當作沒有新版，不提示。回應的 `Content-Type` 是 `text/javascript`，由 App 自行解析 JSON，`bundleId` 不符也當作沒有。詢問時機與 Android 相同（每次啟動最多一次、在上述四頁、沒有未送出的作答、版本仍受支援）。商店版本高於目前版本，且裝置的 iOS 不低於 `minimumOsVersion`（讀不到系統版本就照常提示）時，在這四頁顯示「有新版本 x.y.z」與「稍後／更新」；「更新」開 App Store 頁。按任一個按鈕後本次執行不再顯示，同一版本七天、更新的版本一天內不再提示。網頁、Android、macOS 與示範站不查詢。
- `MIN_APP_VERSION`（`GET /config`，啟動時本來就會讀）高於目前版本時，開啟 App 先看到「這個版本已停止支援」：Android 執行 Play 的全螢幕更新（不行就開商店頁），iOS 開 App Store（`APP_STORE_URL`，有上架編號後填入 `wrangler.jsonc`），網頁重新載入。可以「先繼續使用」，以免有人在上課或考試前被擋住。
- 這個版本不認得的頁面（連結、通知）顯示「請更新 UniCou」與更新、回首頁按鈕；不認得的活動種類顯示同樣的說明與按鈕，教師端不會用題目編輯器開啟；不認得的題型維持 22.53.4 的說明。

**示範站（`/demo/`）**：真的 App（`lib/main_demo.dart`）接上頁面裡的假資料，教師與學生（`?as=student`）兩種身分、中英文（`?lang=zh|en`）都能走完每一頁。

- **歡迎頁**（`lib/demo/demo_welcome.dart`）：網址沒有指定身分（`?as=teacher|student`、`?exam=`、`?quit=`）也沒有指定頁面時，先顯示 App 的歡迎頁（22.109，`WelcomePage.demo`），只有「認識 UniCou」與「選身分」兩步：示範站送不出通知，所以沒有通知那一步；選教師也不需要確認。「開始使用」以 `?as=` 重新載入，進該身分的首頁。帶頁面的既有連結（說明中心的「立刻體驗」、考試設定檔）照舊直接開啟。
- 資料：`demo_fixtures.dart` 是錄下的一門課（英文對照在 `demo_english.dart`），其餘由 `DemoWorld` 產生；點名、即時題、批改由 `DemoBackend` 演出。學期跟著日曆，課程有學期制、自訂日期、無期限、學校名單、下學期與封存各一。題目集、公告、討論、好友、課表等在記憶體裡可以修改，重新整理就還原。
- 使用者能做的事都在記憶體裡真的做得到：建立、加入、複製與封存課程，出題、開放與作答，點名，作業與檔案，名單、助教與分組，互評，提問牆與即時回饋。同學的反應由示範演出；檔案留在頁面裡，邀請只顯示為待接受，不寄信。主要示範課程的名單預先放一組學號衝突（一人來自名單、一人自填）與一位自填學號待確認的學生；學號的確認、修改、清除、移除與匯入（不分大小寫、預覽的 `claim_conflict`、確認匯入後雙方標為衝突）照伺服器規則（22.69），在主要示範課程任選一個檔案匯入時，最後一列會撞到那個自填的學號。各領域的路由在 `lib/demo/world/`，同一路徑優先於 `DemoWorld` 的基本答案。
- 仍然不做的動作（刪除帳號、通行密鑰、重新驗證、推播 token、資料匯出、教師申請、考試登入碼、儲存考試的安全設定與 SEB 範本、投影片、填入成績表、匯出 QTI、刪除主要示範課程）列在 `DemoWorld.refused` 或由路由拒絕，回 403 `client.errDemoReadOnly`；沒準備的讀取回 404 `client.errDemoNoData`。兩者只在用戶端，伺服器沒有這兩個代碼。App 新增端點時 `test/demo/demo_endpoints_test.dart` 會失敗，要在兩張表擇一加入。「登出」在示範站改名「清除示範資料並重新開始」：重新載入頁面（保留網址的語言、考試與橫條參數，拿掉身分，所以回到歡迎頁重選），資料都在記憶體，載入後就是原始內容；不會到登入頁，也不碰 unicou.app 的 localStorage。
- **考試安全試考**：主要示範課程有三份考試（全螢幕、Take a Test、SEB），老師在列表按「以學生身分試考」（開新分頁），或直接開 `?exam=fullscreen|tat|seb`（加 `-en` 為英文，都是學生身分）。只由頁面判斷是否在 SEB／Take a Test 內（Take a Test 還要回報已鎖定電腦，每次查詢狀態時重新詢問，否則顯示 `docs/05-seb-api.md` §8.1 的說明），沒有金鑰與伺服器檢查。建置時（`tool/gen_demo_seb.dart`，`scripts/build-site.sh` 用第一個 `SITE_ORIGIN`）寫出靜態的 `/demo/seb/exam-zh.seb`、`exam-en.seb`（不加密、沒有結束密碼，格式與 `docs/05-seb-api.md` §1 相同），結束網址是 `/demo/?quit=seb[-en]`。真的 SEB 與 Take a Test 無法在 CI 或開發容器執行，**部署後要各手動試一次**。
- 不連外：沒有 API、WebSocket、分析、推播與 service worker；設定存在記憶體，不碰正式 App 的 localStorage。文件一律開新分頁，匯入範本複製到 `/demo/templates/`。CSP 的來源寫成 `<SITE_ORIGIN>/demo/`（本機為 `wrangler dev` 的兩個位址），連同站的 `/api` 也連不到；網站換網域時要一起改 `SITE_ORIGIN`，否則示範站會是空白。只有同源的說明中心可以用 iframe 放它，`noindex`。
- 快取同 App：檔名沒有雜湊，進入點每次重新驗證，`canvaskit`、`assets`、`icons` 保存七天。`run_worker_first` 只有 `/api/*`，所以示範站不執行 Worker。
- 粗體字型子集缺「饋」等字時，引擎會向 `fonts.gstatic.com` 要字型，被 CSP 擋下後字就不見（正式 App 也是）。Regular 檔另外登記成 `NotoSansTC Full` 放在備援字型最後（22.64：第一個畫面之後才載入）。
- 檢查：`test/demo/`（禁止真的連線，走完 `pages.json` 每一頁）；建置後 `node app/tool/check_demo.mjs` 用 Chrome 走同一份清單，有任何 `/demo/` 以外的請求、CSP 違規或主控台錯誤就失敗。

**測試**：`test/core/theme/page_ground_test.dart`、`test/core/update/`、`test/core/push/push_service_test.dart`、`test/features/live/hotspot_test.dart`。Play 的對話框、背景下載與重新啟動只能用 Play 安裝的版本驗證（內部測試軌道放兩個版本）。iOS 的提示只在裝置版本低於商店版本時出現，要在實機以舊版本號的建置確認。

### 22.80 MCP server 的 API 端（不需 migration）

讓使用者用自己的 AI 工具查詢與準備資料。設計、端點、工具與白名單見 [docs/11-mcp-server.md](11-mcp-server.md)；UniCou 本身仍不接任何 LLM。這裡只記 API 端的實作（`api/src/mcp/`）。

- **入口**：`src/index.ts` 先問 `mcp/site.ts`，依路徑決定請求是不是 MCP server 的（`mcp-server/`，同一個 Worker，用到才載入）。它只拿到 `mcpGateway()`（介面在 `contract.ts`）、自己的 Durable Object 與限流，沒有資料庫與金鑰。預期內的拒絕回代碼，不丟例外；其餘錯誤照常記錄並回 `unavailable`。
- **開關**：Worker var `MCP_ENABLED`，只有 `"1"` 是開，且需要 `AUTH_BACKEND="uniauth"`。關閉時既有連線下一個請求就失效。
- **ticket**：JWT 新類型 `mcp`（6.3），不寫資料庫，也不建立 `refresh_tokens`。停權、刪除、`token_version` 改變由每次重讀帳號發現；續期沿用 22.39 的 UniAuth 檢查，到期時間不變，含管理權限的不能續期。
- **兩步開通**：`signIn` 換 CycleUni 的 code，回傳帳號目前的身分種類與 `mcp_identity`；使用者同意後 `open` 重查帳號與身分才發 ticket。
- **呼叫**：每次簽一張 60 秒的 access token（多一個 `mcp` claim），對 app 自己送請求。白名單由閘道與 `authenticate()` 各判斷一次；`requireCourseRole` 再依這門課的身分只算那一組 scope（`owner`／`ta`：`teacher:*`；`student`：`student:*`），所以一個連線可以同時用在教的課與修的課。
- **查詢參數**：`open`（課程頁附的即時頻道 ticket）、`friends`（好友名單）與 `show_email`（使用者清單的 Email，22.76）一律拒絕，因為會讓白名單內的讀取多給清單以外的東西。
- **寫入**：題目與作業強制 `draft`；考卷與互評不能建立。
- **管理權限與通行密鑰**（`ADMIN_PASSKEY_REQUIRED="1"`）：同意任何 `admin:*` 時要用通行密鑰登入，記在該連線的 id 上（`session_second_factors`）；連線在通行密鑰滿 `SECOND_FACTOR_TTL` 時結束，最長 8 小時。
- **上限與稽核**：單次回應最多讀 512 KB，超過回 413。連線記 `auth.mcp_connect`（scope、用戶端名稱）；之後的動作由原本的路由記錄，User-Agent 是 `UniCou-MCP`。

**測試**：`api/test/mcp/scope.test.ts`（白名單逐列與永遠不可呼叫的清單）、`gateway.test.ts`、`site.test.ts`（路徑的分流，以及一次完整連接）。

### 22.81 首頁的掃碼按鈕（只改 App；不需 migration）

首頁標題列的鈴鐺與帳號之間有一個掃碼按鈕（`features/scan/`），一個相機處理所有 UniCou 的 QR code：

| QR code | 結果 |
|---|---|
| 投影上的點名碼 | 開啟該點名單的簽到頁並帶入代碼，行為同用手機相機開啟連結（§22.51.2） |
| 加入課程 | 開啟加入課程頁，加課碼已填好，由學生自己按加入 |
| 好友條碼 | 開啟對方的個人頁並帶著條碼，看到是誰之後按一下才加入 |
| 個人連結 | 開啟個人頁 |
| 分享的題目集 | 開啟分享的題目集，看過之後由本人按下儲存（§22.82） |
| 其他 | 說明不是 UniCou 的 QR code，相機繼續掃 |

- **不開啟掃到的網址**：`parseScan` 只認這個站台（主機、連接埠、`<base href>` 路徑）的上述五種連結，並用取出的欄位重新組出 App 內的路徑。其他網站的 `/@name` 或本站的其他頁面都不算。
- 相機與簽到頁共用 `ScanPanel`、`attendanceCameraProvider`（§22.78.2）：手機、平板與網頁版都有；沒有相機支援的平台不顯示按鈕。離開或進入背景時釋放相機，沒有權限時說明原因並可重試。
- 示範站沒有東西可掃，不提供相機，也就不會詢問訪客權限。
- **測試**：`test/features/scan/`（App 產生的每一種 QR 都能對應到頁面；其他網站與格式都不行）。

### 22.82 分享個人題目集（migration 0018_question_set_sharing.sql）

題目集（22.72）的擁有者可以開啟分享，得到一條連結與 QR code。拿到連結且已登入的人可以先看題目，再存一份到自己的題目集。沒有公開目錄，也不能搜尋；`/me/question-sets/{id}` 對別人仍是 404。

| 端點 | 說明 |
|---|---|
| `POST /me/question-sets/{id}/share` `{renew?}` | 擁有者開啟分享，回 `{token, shared_at}`。已開啟時回同一條，連點兩次不會讓剛顯示的連結失效；`renew: true` 換新連結，舊的立即失效 |
| `DELETE /me/question-sets/{id}/share` | 204。關閉分享，連結立即失效 |
| `POST /shared-question-sets/open` `{token}` | 看題目：`{mine: false, id, title, item_count, updated_at, owner: {id, display_name}, items}`；自己的連結回 `{mine: true, id}`，App 直接開自己的題目集 |
| `POST /shared-question-sets/save` `{token}` | 201，存成自己的題目集並回中繼資料。可帶 `Idempotency-Key` |
| `GET /admin/reports/{rid}` | 平台管理者看單筆檢舉；題目集另附 `snapshot`（檢舉當下的文字）與 `items`（目前的題目，已刪除為 null） |

**連結**
- `token` 是 32 bytes 亂數（256 bits）的 base64url，存在 `question_sets.share_token`（部分唯一索引）。存原文而不是雜湊：擁有者之後要能再打開同一條連結與 QR code，而它能打開的內容就在同一列，雜湊保護不到更多東西。
- 開關分享不算編輯，`rev` 與 `updated_at` 不變，不會讓編輯中的畫面出現 409。
- token 錯誤、已關閉、已換新、題目集已刪除、擁有者被停權／停用／刪除、任一方向有封鎖，一律回相同的 404 `qset.errShareNotFound`，看不出原因。合併帳號後連結照常有效。
- `open` 與 `save` 合計每人每分鐘 30 次，在查詢之前計數，錯誤的連結也算。回應一律 `private, no-store`。考試專用 session 與 MCP 都不能呼叫。

**token 不外流**：API 只從請求本體收 token，不放在網址，所以請求紀錄、指標、Sentry 與路由名稱都不會有它；資料庫錯誤訊息原本就會去除參數。`POST …/share` 不支援 `Idempotency-Key`，因為儲存的回應會留下 token。資料匯出只寫 `shared` 是或否。App 的處理見下方。

**看題目時不含答案**：沒有正解、可接受的答案與迷思概念，只有 `has_answer`。題目集是拿來練習的，先看到答案就失去作用；答案會隨副本一起存下。這不是保密措施，擁有連結的人存一份就看得到答案，App 在開啟分享時會說明。

**副本**
- 沒有圖片的題目集（有圖片的見 22.95）以一句 `INSERT … SELECT` 在資料庫內複製，題目不經過 Worker；連結、封鎖、50 份與 5 MB 上限都在同一句判斷，並與建立題目集共用同一把每人的 advisory lock。看題目 2 句、開關分享 2 句、儲存 5 句 SQL（含登入重讀；帶 `Idempotency-Key` 再加 2 句）。
- 不含擁有者的練習結果與分享狀態。題目 `id` 沿用：它只需要在同一份題目集內唯一，練習結果也是每份各自儲存。
- 從此各自獨立：擁有者之後的修改不會同步，關閉分享、刪除題目集或帳號也不影響已存的副本。

**檢舉**（22.63）：`POST /reports {kind: "question_set", target_id: 題目集 id}`。只能檢舉別人曾分享過的題目集；`shared_at` 在關閉分享後保留，所以先關閉也躲不掉。檢舉不屬於課程，只給平台管理者。擁有者可以事後修改或刪除，所以檢舉時另存一份純文字（`content_reports.snapshot`，最多 `REPORT_SNAPSHOT_MAX_CHARS` 20,000 字）與擁有者 `owner_id`；清單不附全文。擁有者刪除帳號時一併刪除，已處理的檢舉 180 天後清除。平台管理者在後台的「檢舉」看全文，並可關閉分享連結（22.63）；擁有者可以再次分享，要完全阻止需停用帳號。

**App**（`features/questions/share_set_dialog.dart`、`shared_set_page.dart`）
- 題目集頁的「分享」按鈕：開啟分享、QR code（`ProjectorQr`，任何主題都是白底）、複製連結、換新連結、停止分享；後兩者先確認。開啟前就說明誰看得到、副本包含答案、修改不會同步。App 沒有系統分享功能的套件，所以只提供複製與 QR code。
- 連結是 `<site>/shared-questions?key=<token>`，不放在 `/questions/` 底下，因為那裡的任何名稱都是題目集 `id`。未登入時經過啟動畫面、登入與同意條款後會回到連結。
- 儲存按鈕在整個頁面使用同一個 `Idempotency-Key`，重試不會多存一份。選單可檢舉題目集與封鎖分享的人。示範站可操作全部流程。
- token 不外流：分析用的路徑不含查詢字串（`redactPath`），更新後回到的頁面（`last_route`）不記錄這一頁。GA 會替沒有指定網址的事件補上網址列與來源網址，`/login?from=…` 就會帶出 token，所以 `web/analytics.js` 先替所有事件設定去除查詢字串的 `page_location` 與 `page_referrer`；Clarity 的腳本一執行就記下網址，所以等到第一個允許錄製的畫面才載入，而帶有查詢字串的網址一律不算（`isSensitiveLocation`）。加課碼與好友條碼的連結同樣受惠。限制：直接從連結進入時，在這些畫面都不會載入 Clarity；但若先從沒有查詢字串的 `/` 進站，腳本已經載入，之後在站內開啟分享連結時只靠暫停錄製，Clarity 暫停時是否仍會記下網址未能驗證（加課碼與好友條碼原本就是如此）。

**部署**：只加可為空的欄位並放寬 `kind` 的 CHECK，舊版 Worker 不受影響。

**測試**：`api/test/routes/sharedQuestionSets.test.ts`、授權矩陣、`api/test/seb/examSession.test.ts`、`api/test/mcp/scope.test.ts`；`app/test/features/questions/`、`scan/`、`app/test/core/`（路由、登入後返回、分析）、`app/test/demo/`。

### 22.83 macOS 與 Windows 桌面 App（App 與 API；不需 migration）

同一份 Flutter 程式多兩個 runner（`app/macos/`、`app/windows/`），Bundle ID 與 iOS 相同（`com.cycleuni.unicou`）。平台差異集中在 `PlatformCapabilities`（`isDesktop`、`webView`、`loopbackSignIn`）。

| 功能 | macOS | Windows |
|---|---|---|
| 登入 | 系統瀏覽器開 CycleUni 頁面，以 `com.cycleuni.unicou:` 回到 App | 系統瀏覽器，回到 `http://127.0.0.1:<連接埠>/sso` |
| 權杖存放 | 登入鑰匙圈（Keychain） | 以 DPAPI 加密、只有該 Windows 使用者能解開的檔案 |
| 推播、上課提醒、鎖定畫面題目 | 無 | 無 |
| 掃 QR code 點名 | 按按鈕才開相機 | 無（`mobile_scanner` 不支援），輸入代碼 |
| 掃好友條碼、拍照上傳 | 無，用連結或選檔案 | 同左 |
| GPS 點名 | 有（電腦的定位通常不準） | 同左 |
| 說明與條款 | App 內頁面 | 開啟瀏覽器 |
| 訂閱行事曆 | 系統行事曆（`webcal:`） | 先開 Google 日曆 |
| 投影 | 保持螢幕開啟，F 鍵或按鈕全螢幕 | 同左 |
| Safe Exam Browser | 以 `seb://` 開啟 SEB | 同左 |
| 更新提示 | 有設定 `APP_STORE_URL` 才有按鈕 | 只有文字 |

**登入**

- 共用帳號時登入頁的 Apple、Google 與 CycleUni 按鈕都開啟 CycleUni 的頁面（只差哪一種登入方式排在最前面），App 裡沒有帳號密碼表單。
- `GET /auth/sso/account/start?code_challenge=[&port=][&method=]`：與學校登入同一套流程，但不指定學校，302 到 `<ACCOUNT_CENTER_URL>authorize?client_id=unicou&prompt=login&fresh=1`（`reauth=1` 時不帶 `fresh`）。只在 `AUTH_BACKEND=uniauth` 提供，否則 `auth.errSchoolSsoUnavailable`。**UniAuth 登記的 redirect URI 不變**，仍是 `/api/v1/auth/sso/callback`。
- `port`（1024–65535，`/{schoolId}/start?client=native` 也接受）：回呼改轉到 `http://127.0.0.1:<port>/sso`（RFC 8252 §7.3），成功與失敗都一樣。網址由伺服器組成，請求只能給連接埠，不能指定別的主機。連接埠由系統分配，只在登入進行中開啟、只綁 127.0.0.1，收到 `/sso` 的答案或 10 分鐘後關閉；網頁以程式或圖片發出的請求（`Sec-Fetch-Mode` 不是 `navigate`）不算答案。
- 交接碼綁定 App 的 PKCE challenge，別的程式攔到或塞入的代碼都換不到工作階段。
- Windows 無法得知瀏覽器分頁被關掉，登入頁提供「取消」。
- 需要重新確認身分時（`auth.errRecentSignInRequired`）：見 §22.91。
- 沒有共用帳號時（`local`，本機開發）：macOS 有帳號密碼表單，Windows 顯示機器人驗證無法使用。
- 桌面 App 上線前要先部署含這個端點的 API。

**考試監控**：桌面沒有截圖與錄影偵測。Windows 作答監控的考卷時，視窗不出現在截圖、錄影與螢幕分享中（22.68）；macOS 沒有防截圖。視窗失去焦點記為 `blur` 與總時間（不列為可疑），最小化記為離開（macOS 還包括視窗被完全遮住），考前告知依平台列出實際會記錄與不會記錄的項目。事件的 `client` 是 `other`、`os` 是 `macos`／`windows`，名單與匯出顯示「macOS App」「Windows App」。要防護的考試請用 SEB。

**視窗**：最小 360×560，預設 1200×800，不超過螢幕；記住上次的位置與大小（macOS 用視窗的 autosave；Windows 存在 `HKCU\Software\CycleUni\UniCou`，含最大化）。隱藏或最小化的視窗維持即時連線。

**桌面功能**（`app/lib/core/platform/desktop_shell.dart`，兩個 runner 共用頻道 `com.cycleuni.unicou/desktop`，沒有新增套件）

- **選單與快捷鍵**：首頁、課程、題目、課表、通知是 ⌘1–⌘5，設定 ⌘,，返回 ⌘[，重新整理 ⌘R，都在 macOS 的選單列。Windows 沒有選單列，按鍵是 Ctrl+1–5、Ctrl+,、Alt+←、Ctrl+R 或 F5。有對話框開著、在考試中或在編輯頁時不會跳離；「返回」照常詢問未儲存的內容。
- **連續出題**：新增單一題目（課程題庫）或個人題目集的題目時，「儲存並新增下一題」照「儲存」存檔後留在空白的編輯器：沿用題型、選項數與作答設定（資料夾、作答方式、匿名、可改答案、時限、容許誤差），不沿用標題、題幹、選項文字、答案與圖片；每題各有自己的 id 與冪等鍵。題組、考卷、互評與既有題目沒有此按鈕。Ctrl+S（Mac 為 ⌘S）等同「儲存」（互評表單除外）。手機也有這個按鈕。
- **重新整理、表格與選單**：桌面 App 的重新整理（Ctrl+R／⌘R、F5）會重讀顯示伺服器資料的頁面，並保留搜尋、篩選、排序與未儲存的輸入；編輯器、考試與即時頁、排座號及開啟中的對話框除外。電腦上（含瀏覽器）欄位超出寬度的表格會顯示橫向捲軸，可拖曳、用 Shift＋滾輪或鍵盤操作。選單可用上下鍵、Home／End、字母、Enter／空白鍵與 Esc 操作，關閉後焦點回到按鈕。
- **批改**：作業批改視窗列出學生繳交的檔案並可直接開啟；分數欄按 Enter 儲存並批改下一位（最後一位為儲存），Ctrl+S／⌘S 儲存。考卷批改頁 Enter／Shift+Enter 與 Tab 在分數間移動，→ 到「設定為滿分」，← 到圖片答案；有無效分數時按儲存會跳到該欄，不送出。
- **拖曳檔案**：匯入題目、匯入名單（CSV 模式）、學生繳交作業的頁面可以把檔案放到視窗的任何位置，檢查與選檔案相同；一次放多個只取第一個。可以放入時 macOS 會顯示外框，Windows 只有游標會變。
- **剪貼簿圖片**：選圖片的選單多一個「貼上剪貼簿的圖片」（Windows 只讀 PNG 格式，剪取工具、瀏覽器與 Office 都會提供）。
- **存檔後**：提示附「在 Finder 中顯示」或「在檔案總管中顯示」。
- **系統的書寫功能（macOS）**：考卷作答中（不論從考試頁或題目列表開啟）與考試頁關閉書寫工具、行內預測與自動完成，離開後恢復。其他頁面的書寫工具改完後，結果才交給 Flutter；期間文字若已改變，或文字欄的內容和 Flutter 不同步（例如 VoiceOver 開啟時），就不套用，避免蓋掉使用者的文字。聽寫、「服務」選單與全系統的翻譯，App 無法關閉；Windows 沒有對應的開關。要限制這些請用 SEB。
- **第二螢幕**：投影全螢幕使用視窗所在的螢幕，先把視窗移到投影機再按 F。Flutter 3.50 stable 沒有正式的多視窗 API，所以沒有獨立的投影視窗。網頁版（電腦瀏覽器、cookie 登入）另有「在新視窗投影」：以固定名稱的視窗開啟投影頁並切斷 `opener`，主控台留在原視窗；在主控台換小題時，正在投影同一活動的視窗會跟著換，離開投影即關閉該視窗。

**macOS**：App Sandbox，權限只有對外連線、使用者選取的檔案、相機、定位；Debug 另有 JIT 與本機伺服器。鑰匙圈用登入鑰匙圈而不是 data protection keychain，因為後者需要 provisioning profile；改用要先有正式簽章，既有登入會失效一次。

**限制**

- Windows 的程式只在 CI 編譯（`.github/workflows/windows-app.yml`：runner 或外掛變動時，或手動執行），還沒有在實機跑過。
- 桌面選取的 HEIC 照片會原檔上傳（手機會轉成 JPEG），裡面的拍攝位置不會移除。
- 上傳與簽章步驟：`docs/runbook-launch.md` §13。

**測試**：`app/test/desktop/`、`app/macos/RunnerTests/`（選單、拖曳、書寫工具；CI 沒有跑，要在 Mac 上執行）、`app/test/shared/projector/projector_platform_test.dart`、`app/test/features/exam/exam_monitor_test.dart`、`api/test/routes/schoolRegistry.test.ts`、`api/test/routes/auth.schoolSso.test.ts`。

### 22.84 摺疊機與平板（只改 App；不需 migration）

**裝置實際回報的尺寸**（模擬器量測，dp；iPad 尚未在模擬器量測）：

| 裝置 | 視窗 | 安全區 | 摺痕 |
|---|---|---|---|
| Pixel 10 Pro Fold 展開 | 852×883 | 上 56、下 32 | x=426，寬 0；平放 `postureFlat`、半開 `postureHalfOpened` |
| 同上，闔上 | 443×970（橫放 970×443） | 上 62、下 24（橫放左 62） | 無；相機開孔 `cutout` |
| iPhone Duo 展開 | 951×669（轉直 669×951） | **右 84**、下 34（轉直上 82） | 只有半開時有：x=455.5～495.5，寬 40（含兩側各 20 的邊界） |
| 同上，闔上 | 466×678 | **右 84**、下 34 | 無 |
| Android 平板 10 吋 | 1280×800、800×1280 | 上 24 | 無 |

- iPhone Duo 的狀態列在畫面**右側**，不在上方。不在課程外框裡的頁面（帳號子頁、簽到頁）原本會畫到時鐘底下，現在由 `UPage` 統一避開左右安全區；手機橫放時的相機開孔同理。寬度要看頁面實際拿到的（`LayoutBuilder`），不能用視窗寬度：投影頁的頂列也因此修正。
- Flutter 的 iOS 引擎不回報 `displayFeatures`。`FoldRegions`（`AppDelegate.swift`）讀 UIKit 的 `reservedRegions`（division，iOS 27.1 起），`IosFold`（`core/layout/ios_fold.dart`）放進 `MediaQuery`，其餘版面與 Android 走同一條路。API 在執行時查找，較舊的 Xcode 也能建置。

**狀態不遺失**：摺疊、展開、旋轉、改視窗大小時 Activity 不重建（`configChanges`），元件也留在樹的同一個位置：`TwoColumns`、`TwoPanes`、`ListDetail` 只搬動內容，不重建。打到一半的表單、考卷與課堂作答、開著的對話框與選單、課程分頁都保留；簽到與掃碼的相機只開一次。

**版面**：

- 半開且摺痕由上到下時：清單＋詳情的分欄線對齊摺痕；對話框、選單與底部面板只放在其中一側；簽到頁與考卷（`OneSideOfFold`）整頁放在左側，倒數與按鈕不會壓在摺痕上。
- 半開立在桌上（摺痕左右向）且**相機開著**時，簽到頁的相機在上半、代碼與按鈕在下半（`FoldSplit(axis: Axis.vertical)`）；沒開相機時照一般版面，倒數卡片可能橫跨摺痕。課堂作答頁兩種半開姿勢都沒有另做。
- 首頁與課程設定的兩欄（`TwoColumns`）看頁面自己的寬度（扣掉側邊導覽與狀態列）：寬度 ÷ 字級倍率不到 420 dp 就改單欄，Fold、Duo 與 8 吋平板在 200% 字級不會把字拆斷。網頁版相同。
- 教師控制台需要至少 480 dp 高才分兩欄（兩欄在同一個捲動區內，22.111）；摺疊機闔上橫放時改成一欄捲動。

**原生功能**：

- 上課中（開放中的題目、點名、考卷）螢幕不變暗：`KeepAwake` 計數，最後一個放開才恢復；只在 Android 與 iOS。
- 考試作答欄（`ExamTextInput`）關閉自動更正、拼字檢查、智慧標點與輸入法學習，選單只留剪下、複製、貼上、全選；其他欄位維持系統功能。手寫輸入（Scribble、觸控筆）兩者都能用。Android 不設 `enableSuggestions: false`，因為那會讓中文輸入法無法使用；Flutter 沒有提供關閉 Apple Writing Tools 的設定。
- 接鍵盤的平板：⌘／Ctrl＋1～9 切換目的地；有對話框時不作用。
- 監考中的「分割畫面」改為持續 1 秒才記錄，摺疊 Duo 的瞬間不會誤記。代價是不到 1 秒的分割畫面不會記錄。
- 只有一個 scene，也沒有 Android `Presentation`，所以外螢幕或第二螢幕不會另外顯示考卷；鏡像輸出照 §22.68 記為錄影。

**設定檢查**：Android 沒有鎖方向，也沒有關閉 `resizeableActivity`；iPad 四個方向都支援，`TARGETED_DEVICE_FAMILY` 為 `1,2`，沒有 `UIRequiresFullScreen`。App 沒有使用系統分享面板，不需要 anchor。

**測試**：`test/layout/fold_state_test.dart`、`test/layout/fold_tasks_test.dart`（摺疊中的作答、相機、對話框、選單、側邊狀態列）；`test/layout/layout_matrix.dart` 對每一頁加上 Fold、Duo 與 iPad 的尺寸，中英文、100% 與 200% 字級。

### 22.85 網址不跳動的啟動與 Cloudflare 網站分析（不需 migration）

重新整理 `/@username` 時，網址、分頁標題與畫面原本都會動好幾次。現在依序只看到啟動畫面、要開的頁面，網址與標題不變。

- **網址**：Static Assets 遇到路徑裡的 `@` 會先 307 轉到 `/%40…`，App 再改回來。`scripts/build-site.sh` 寫出 `_redirects`：`/@* / 200`（代理，不是轉址），直接在原網址回 App。只含靜態檔規則，不會執行 Worker。
- **畫面**：網頁版在確認登入狀態時保留啟動畫面（`FirstPage.holdLaunchScreen`，最多 5 秒；失敗時立刻放開並顯示重試），第一個頁面直接就位、不滑入；之後的換頁動畫不變。測試 `test/core/routing/first_page_test.dart`。
- **標題**：`splash.js` 在離開頁面時把標題記在 `sessionStorage`，同一分頁重新整理同一網址時先放回；App 在第一個頁面命名之前不改標題（`UDocumentTitle.current`）。
- **Cloudflare Web Analytics**：由 Cloudflare 自動加進網頁，原本被 CSP 擋下。var `CF_WEB_ANALYTICS` 為 `1` 時，App 的 `script-src` 只多放行 `https://static.cloudflareinsights.com/beacon.min.js/`；數據送往本站的 `/cdn-cgi/rum`。管理後台與 `/demo/` 的 CSP 維持不放行。它會送出頁面路徑（不含 query 與 `#`，但包含課程 id 與 `/@username`），已列入校方審查文件與課程設定頁的資料說明。

### 22.86 移除人機驗證與密碼登入（2026-12-24；不需 migration）

正式環境的登入全部是第三方：CycleUni 帳號、Apple、Google、學校帳號。登入用的 Email 與密碼只在 CycleUni 自己的頁面輸入，那一頁有它自己的人機驗證，所以 UniCou 不再載入 Turnstile，也不再經手登入密碼。不保留舊版 App 的相容路徑（沒有已發行的舊版）；這條規則適用全站：改 API 時直接改成新格式，不為舊版 App 加判斷或保留舊端點，需要時調高 `MIN_APP_VERSION`。資料庫 migration 仍須讓上一版 Worker 照常運作，那是為了部署空檔與回滾（`docs/database.md`）。

- **手機 App**：登入頁見 §22.91（原本是系統原生的 Apple、Google 視窗，加上「用 CycleUni 帳號登入」）。
- **通行密鑰**：iOS 原本依附在 Email 欄位的鍵盤建議；欄位沒了，改成和 Android 一樣，開啟登入頁時由系統詢問一次，而且只在這台裝置有通行密鑰時出現（`preferImmediatelyAvailableCredentials`）。
- **管理後台**：只有 CycleUni 帳號（§22.91）。
- **本機開發與自動化測試**：沒有 CycleUni 可用，所以保留 Email 與密碼。`passwordSignInEnabled`（`AUTH_BACKEND` 不是 `uniauth`，而且 `ENVIRONMENT` 不是 `production`）同時決定 `POST /auth/login` 是否存在（否則 404）與 `GET /config` 的 `password_sign_in`；App 與後台只在後者為 true 時顯示表單。`.dev.vars.example` 已設 `AUTH_BACKEND=local`。正式環境若誤設成本機帳號，`/health` 會對平台管理員列出警告，密碼登入仍是 404。
- **仍然會輸入密碼的地方**：已登入後的「再次確認身分」（`POST /auth/reauth`）與更換連結帳號（`/auth/rebind`），由 UniAuth 檢查。兩者本來就沒有人機驗證。
- **訪客公開作答**（`/public/*`）：新訪客不需要驗證，靠上限（22.115 重新評估過）：每 IP 每分鐘加入次數、錯誤代碼次數（`PUBLIC_CODE_FAIL_LIMIT`）、每場每分鐘新訪客數與總數（`PUBLIC_GUESTS_PER_MINUTE`、`PUBLIC_GUESTS_PER_ACTIVITY`）。
- 一併移除：`TURNSTILE_SITE_KEY`、`TURNSTILE_SECRET`、`/config` 的 `turnstile_site_key` 與 `password_reset_url`、CSP 對 `challenges.cloudflare.com` 的放行、錯誤代碼 `auth.errTurnstileFailed`。

**部署前提**：UniAuth 的 client `unicou` 要有 redirect URI `https://<站台>/api/v1/auth/sso/callback`。沒有的話，手機與桌面 App 的「用 CycleUni 帳號登入」會失敗。**Cloudflare 上的 Turnstile widget 不能刪**：UniAuth 的登入頁用同一個 site key。

### 22.87 名單匯入：檔案格式與轉檔程式（不需 migration）

學校系統的檔案只在**網頁版**轉檔；伺服器只收 UniCou 自己的格式，不處理也不接收原始檔。轉檔程式在 `api/src/services/roster/convert/`（與 API 共用測試環境與 xlsx 讀取程式；API 本身只用到其中的 `table.ts`），依內容（不看副檔名）判斷格式與編碼。

- **網頁版**：`scripts/build-site.sh` 用 esbuild 打包成 `/roster/convert.js`（約 19 KB，`Cache-Control: no-cache`，與 API 同時更新）。老師選檔後才下載，在瀏覽器轉檔，只送出 `{rows, source}`；報表中的班級、出缺席紀錄不會離開老師的電腦。腳本載入失敗時顯示連線錯誤，不會改送原始檔。示範網站（22.79）不載入。
- **iOS、Android、macOS、Windows**：沒有瀏覽器環境，只收 UTF-8 的 CSV（送出 `{csv}`）與貼上的名單，並提示其他檔案改用網頁版。Big5 的 CSV 在 App 內就拒絕（`fileNeedsWeb`），不會送出亂碼。
- 每種格式都以學號比對已在 UniCou 的學生（§22.88）；直接送 `text/csv` 本文已移除。校務名單同步不變。

| 檔案 | 處理 |
|---|---|
| xlsx、xls（Excel 97-2003）、csv（UTF-8 或 Big5） | 欄位名稱列可以在前 20 列內的任何一列，上方的課程資訊略過；只放「學號」（或 `student_no`）欄或只放 Email 欄也算有效表頭，有「姓名」的表頭在前 20 列內優先於較弱的表頭，標題列如「學號名單」不視為表頭。沒有表頭但全檔只有一欄、且每個非空儲存格皆符合學號格式（英數字與連字號、4～20 字元、至少一個數字）時，含第 1 列一併匯入；其餘無法判斷者以 `fileMissingColumns` 拒絕。xlsx 的純數值儲存格若為整數，轉成不含科學記號與小數點的字串；文字儲存格保留前導零 |
| 致理空白點名表 1、2（xlsx、xls、doc、rtf、csv、xml） | `.doc` 的內容其實是 RTF。排版用的 xls 每頁重複表頭，且表頭與資料不同欄；點名表 1 的 xlsx 把姓名放在「座號」欄。取學號之後第一個非空白、非數字的儲存格 |
| 致理空白缺曠總表（xlsx、xls、doc、rtf）、缺曠總表（副檔名 `.xls`、內容是 HTML） | 學號、姓名、班級在同一格；合併儲存格與分頁造成的重複只取一次 |
| Zuvio 出缺席檔（xlsx） | 只讀彙總區；去掉 `<學校>_` 前綴，拆開「姓名（學號）」。檔案內的學校信箱**不使用**（22.88） |
| 課程座位表、空白缺曠總表的 XML | 檔案裡沒有學生資料，以 `fileNoStudents` 拒絕 |
| PDF、Crystal Reports 原始檔、其他 XML | 以 `fileUnsupported` 或 `fileUnreadable` 拒絕 |

- 缺曠與請假紀錄不讀取。「班級」是學生的原班級，不當成組別；老師在點名表自行加上的 Email、組別欄會讀取。
- **Big5 造字**：`TextDecoder('big5')` 會把 cp950 的造字區讀成香港字，姓名會無聲變成別的字。這些字（以及 Unicode 私用區字元）改以「〓」表示，該列回 `name_unclear: true`，由 App 提醒在檔案中改正姓名。
- 回應的 `source`：`table`、`chihlee`、`zuvio_attendance`。
- **範本下載**：`GET /api/v1/courses/{cid}/roster-imports/template?format=csv|xlsx&kind=full|numbers&lang=zh|en`（教職員限定、不寫入資料）。App 先抓網站的靜態檔 `/templates/roster-{import|numbers}-template[-en].{csv|xlsx}`（`site/templates/`，內容相同、不執行 Worker），抓不到才呼叫這個 API。`full` 含學號、姓名、電子郵件、組別與兩筆虛構範例列（`example.edu`）；`numbers` 只有學號欄與兩筆範例。xlsx 的學號欄設為文字格式（`numFmtId="49"` `@`）以保留前導零；CSV 附 UTF-8 BOM 方便 Excel 開啟中文。兩種範本都能直接通過匯入解析。App 在選檔頁提供「範本」區（各含 Excel 與 CSV）與兩種格式的範例。
- **測試**：`api/test/routes/rosterFile.test.ts`、`api/test/services/rosterXls.test.ts`（檔案在測試中組成，人名與學號皆為虛構）、`app/test/features/roster/roster_import_test.dart`。

### 22.88 只有學號的名單：與學生自填的學號比對（不需 migration）

在串接學校系統之前，學生一律用個人帳號，以加課碼加入並自填學號（22.69）。因此不再用「學號＋網域」產生 Email：匯入學校信箱會先建立另一個成員，之後用個人帳號加入的學生會撞上 `courses.errClaimInvitation`。

- **何時比對**：名單沒有任何一列含 `@`。有 Email 的名單仍走原本的帳號流程（T-ROS-02）。以網域補成信箱的 `email_domain` 已移除。
- **預覽**（`mode: "match"`）：學號不分大小寫與現有學生比對，不建立帳號、不建立邀請、不加入任何人。貼上每列一個學號（有或無表頭）亦同，前導零以文字保留。`summary` 另計 `no_name`（不含於 `confirm` 與 `name_differs`）。

| `status` | 意義 | App |
|---|---|---|
| `matched` | 學號已確認 | 只顯示 |
| `confirm` | 學生自填，姓名相同（忽略空白與全半形） | 預設勾選 |
| `name_differs` | 學生自填，姓名不同；並列兩個姓名。名單沒有姓名時另附 `no_name: true`（不用 `confirm`，因為舊版 App 會自動勾選） | 預設不勾，可全選；`no_name` 顯示「名單沒有姓名，請核對」與帳號姓名 |
| `conflict` | 可能不只一人：學號衝突，或另一位沒有學號的成員填過這個學號或姓名相同 | 不可勾，到名單處理 |
| `not_joined` | 沒有成員持有這個學號 | 只顯示 |
| `error` | 該列有錯 | 只顯示 |

- 學號與顯示名稱都是學生自己填的，先加入的人不一定是本人，所以**一律由老師確認**；有第二個人主張同一學號或姓名時不提供確認。
- **確認**：`POST /roster-imports/{iid}/confirm-numbers`，body `{user_ids}`，必須是該預覽中 `confirm` 或 `name_differs` 的成員。寫入時再檢查成員仍在課程中、學號（不分大小寫）與姓名未變、仍是 `claimed`、沒有別人填同一學號；不符的略過並計入 `changed`。一份預覽只能確認一次，兩種預覽的 commit 不能互用（409 `roster.errImportNotPending`）。稽核 `roster.student_no_match` 只記人數。不產生名單差異報告。
- **組別**：只套用到已確認或這次確認的成員。
- **預覽不保存未加入者**：`roster_imports.rows_json` 只存已是成員的列。老師可以另外選擇保留名單（22.89），學生加入後再比對；沒有保留就再匯入一次。
- **測試**：`api/test/routes/rosterMatch.test.ts`、`app/test/features/roster/roster_import_test.dart`。

### 22.89 保留名單，供之後加入的學生比對（migration 0020_course_rosters.sql）

老師通常在學生加入前就拿到名單。比對預覽（22.88）可以按「保留名單」，之後不必再選檔案。

- **只存** 學號、姓名、組別，每門課一份，重新保留就整份取代。不存 Email、班級、出缺席，也不存原始檔。
- **不自動確認**：`POST /roster-imports` 帶 `{saved: true}` 會用保留的名單產生一般的比對預覽，確認仍走 `confirm-numbers` 與它的所有檢查。學生端完全不會得知某個學號在不在名單上。
- **`GET /roster-list`** 只回 `{saved, rows, saved_at, to_confirm}`，沒有姓名或學號。`to_confirm` 用與預覽相同的比對函式（`compareRows`）計算。App 在名單頁顯示「N 位可以確認」。
- **寫入檢查**：長度上限與預覽相同，學號不分大小寫不得重複、不得含 `@`，組別數 ≤ `GROUPS_MAX`，不得含 U+0000（JSONB 存不了）。
- **有效期限在讀取時判斷**（`savedRosterLive`），不另存到期時間：課程未封存、未刪除；保留後學期尚未結束；未滿 `SAVED_ROSTER_RETENTION`（210 天）。所以手動封存、學期末自動封存、改短學期都立即生效。學期結束後才保留的名單（課程解除封存）適用 210 天。每日清理（`jobs/cleanup.ts`）刪除失效的名單；刪除課程的清理也會刪。
- **帳號刪除、退出課程**：名單上的那一列不會跟著消失，因為它是課程的名單，與帳號沒有連結；老師可隨時刪除整份名單，否則到期刪除。
- **對外說明**：公開的隱私權政策（`unicou.app/about/privacy`，不在本倉庫）上線前要補上：老師可保留含未加入學生的學號、姓名、組別，以及上述期限。
- **稽核**：`roster.list_save`（只記人數）、`roster.list_delete`。課程複製、匯出與 MCP 不含這份名單。
- **測試**：`api/test/routes/savedRoster.test.ts`、`app/test/features/roster/roster_import_test.dart`。

### 22.90 AI 工具可以編輯，以及修改紀錄與還原（2026-12-24；migration 0021、0022）

使用者自己看得到、改得到的，AI 工具（MCP）大多也能做；例外、工具清單與把關見 docs/11 §3、§4。這裡只記資料與路由。

- **`ai_changes`**（0022）：AI 工具每做一次修改寫一列。欄位：`actor_id`、`course_id`（本人自己的東西為 null）、`target`、`target_id`、`parent_id`、`action`、`title`、`before_json`、`after_json`、`undo_json`（還原要送的請求）、`check_json`（還原前比對的讀法）、`undone_at`、`undone_by`、`created_at`。內容可能含學生姓名與成績，保留 `AI_CHANGE_RETENTION`＝30 天，由每日清理刪除；單筆超過 64 KB 不存內容。
- **`ai_change_dismissals`**（0022）：誰在哪一門課、哪一類的提示關到什麼時候。
- 路由（只給登入的人；AI 工具的連線不能呼叫）：`GET /ai-changes?course_id=`（不帶是本人自己的；教職員看整門課，學生只看得到自己做的）、`POST /ai-changes/{id}/undo`、`PUT /ai-changes/dismissals`。
- 匯出個人資料含 `ai_tool_changes`：自己的東西附內容，課程的只有種類與時間。
- 一次處理多人的工具上限 10 人：每人一個請求，全部算在同一次 Worker 執行（docs/11 §6）。

### 22.91 所有 App 都在 CycleUni 的頁面登入（2026-12-25；不需 migration）

取代 §22.86 的手機登入頁（系統原生的 Apple、Google 視窗）。Android 原本沒有 Apple 登入，Google 也要靠另外建立的 Android、iOS OAuth 用戶端。

- **登入頁**：共用帳號時，iOS、Android、macOS、Windows 與網頁版顯示同樣的按鈕（Google、Apple、CycleUni 帳號），全部開啟 CycleUni 的頁面，只差哪一種方式排在最前面。App 用系統的登入瀏覽器（`browserSignInProvider`）。通行密鑰仍由系統在開啟登入頁時詢問（§22.86）。
- **Google 標誌**：登入按鈕用標準的四色 G（`GoogleMark`，形狀與顏色同 UniAuth 的 `google.svg`），深色模式也不換色；Google 的品牌規範不允許單色或自製的字母。
- **順序與大小**：Google 在最上面，Apple 緊接在下，兩顆按鈕大小與樣式相同（App Store 審查準則 4.8、Apple HIG）。蘋果標誌（`AppleMark`）用 UniAuth 的 `apple.svg` 圖形，與 G 同高。三顆按鈕的標誌靠左對齊、文字置中（`UButton.iconAtStart`），中文一律寫「使用 …… 登入」，與 UniAuth 相同。UniAuth 的登入頁也是這個順序。
- **確認身分**：App 用同一趟流程（`browserReauthProvider`），但起點多帶 `reauth=1`：CycleUni 拿到的是 App 自己的 PKCE challenge，回呼不兌換代碼，原樣轉給 App（`com.cycleuni.unicou:/sso?code=…` 或 Windows 的 `127.0.0.1`）。App 再以網頁版既有的 `POST /auth/reauth` `{provider: 'account_center', code, code_verifier, redirect_uri}` 兌換，`redirect_uri` 是 `/api/v1/auth/sso/callback` 的完整網址。所以規則和網頁版完全相同：必須是目前這個帳號（否則 `auth.errReauthWrongAccount`、計入失敗次數，而且不會為對方寫入任何資料），而且是 5 分鐘內的登入（`REAUTH_CODE_MAX_AGE`，以 UniAuth 回報的時間為準，網址上的 `prompt=login` 被拿掉也擋得住）。登入用的交接碼不能拿來確認身分。有密碼的帳號仍可直接在對話框輸入。Windows 不知道瀏覽器分頁已關閉，所以等待時「取消」可以按。
- **`GET /config`**：新增 `google_enabled`，決定要不要顯示 Google 按鈕。正式環境的 `google_client_id` 改為空字串：UniCou 不再自己驗證 Google 登入，1.0.0 版 App 也因此不顯示會失敗的 Google 按鈕（Apple 與 CycleUni 按鈕照常）。
- **管理後台**：移除 Google 自己的按鈕與 CSP 對 `accounts.google.com` 的放行，只留「用 CycleUni 帳號登入」。
- **Google Cloud**：UniCou 的 Android 與 iOS 用戶端已刪除；Web 用戶端在這一版部署、UniAuth 的 `CLIENT_GOOGLE_AUDIENCES` 移除 `unicou` 之後才能刪。UniAuth 自己的用戶端不能動。
- `local` 帳號（本機開發）仍可用 App 自己的 Apple／Google 登入。`POST /auth/apple` 保留給 1.0.0 版 App。
- **測試**：`api/test/routes/schoolRegistry.test.ts`、`app/test/features/auth/uniauth_account_test.dart`、`reauth_account_center_test.dart`、`app/test/desktop/desktop_guards_test.dart`。

### 22.92 考前確認頁（S-EXAM-01；2026-12-24；不需 migration）

學生進入考試時先看到自己登入的身分與考試資訊，按「開始作答」才讀取題目。目的是避免用錯帳號、開錯考卷或誤觸就開始，不是防作弊機制。所有學生考試都適用，一般瀏覽器、SEB、Take a Test 與 App 相同。

- **API**：`GET /activities/{aid}/exam-entry`（`services/exams/entry.ts`）回 `state`、`run_no`、`title`、`course_title`、`display_name`、`student_no`、`email`、`question_count`、`ends_at`、`monitor`、`monitor_fullscreen`，以及 `timing`、`duration_sec`、`latest_end_at`（22.94）。`state` 為 `ready`（現在可作答且尚未開始）、`started`、`submitted`、`unavailable`（不在這位學生的作答時間內）；不是考卷時只回 `{state: 'not_exam'}`。
- **不開卷**：讀取時不建立作答紀錄、不抽題。題數為每人實得題數（`paperShape`），標題沿用不引用題目的規則，因此不需 SEB 即可讀。`GET /activities/{aid}` 仍會開卷，舊版 App 行為不變。
- **計時**：截止時間是全班（或個人延長、補考）的，停在確認頁時照常倒數（`timing = 'personal'` 的考卷從按下開始才起算，22.94）；`started_at` 改為按下開始的時間。
- **App**（`features/exam/exam_entry.dart`）：`ExamEntryGate` 包在考試頁、考試專用 session 頁與單一活動頁的 `StudentActivityView` 外、`SebGate` 內。只有 `ready` 顯示確認頁，其餘直接顯示原本的畫面。頁首不顯示「考試」（單一活動頁不顯示「題目」）：內容最上方就是考試名稱；載入、錯誤與要求使用 SEB 的畫面也一樣，瀏覽器分頁標題與螢幕閱讀器仍讀得到這個名稱（`UPage.showTitle`；單則公告、單份作業、單一討論主題、分享的題目集、新課程設定、個人頁與「請更新」頁也這樣處理，讀取失敗時在錯誤訊息上方寫出是什麼沒讀到，`ErrorView.subject`）。作答畫面重讀考卷前先問 `ExamEntryScope.admits`：等待中的考試開放、補考開始或開了新一輪時，先回到確認頁，不會直接開卷。查詢之後、即時頻道連上之前才開放的考試也一樣：頻道顯示開放而那次查詢還沒看到時，再問一次（每次開放只問一次）。
- **監控**：開啟監控的考卷把告知內容放在確認頁，按開始即記下接受並進入全螢幕（22.30）。
- **讀取失敗**：顯示錯誤與重試，不顯示題目。例外：這台裝置記得這個帳號已開始這一輪（按過開始，或伺服器曾回 `started`／`submitted`；`uc.v1.u.<user>.exam_started.<aid>`）時直接進入考卷；還有未送出的交卷時，錯誤畫面一併顯示。伺服器回 404（沒有這個端點，或考卷還看不到）時顯示原本的畫面。

### 22.93 考場模式（S-EXAM-01；2026-12-24；不需 migration）

考卷要和平時互動一眼分得出來，長考卷也要找得到路（考場的框架、分頁、題目一覽、標記與檢查頁）。設定與 API 在前，App 端在後。

- **設定**：`activities.settings_json.page_size`，與其他考卷設定（`exam`）放在一起。值為 1～50 的整數，或 `null`＝全部題目在同一頁。預設 `null`（新考卷也是），老師沒有改就和原本一樣。
- **寫入**：`POST /courses/{cid}/activities` 與 `PUT /activities/{aid}` 的 `exam.page_size`；`exam` 整個物件取代，沒帶就是 `null`。其他值（0、51、小數、字串）回 400 `common.errValidation`，欄位碼 `exam.page_size: exam.validation.pageSize`。與其他考卷設定同樣在開放後鎖定。
- **讀取**：教職員的考卷與學生的考卷（`GET /activities/{aid}` 的 `exam`）都帶 `page_size`；儲存值缺少或不合法時讀作 `null`。複製考卷、複製到其他課程，以及 SEB 設定頁改監控開關，都保留這個值。`GET /activities/{aid}/exam-entry` 不變。
- **分頁**：伺服器不分頁，只送出設定。App 依學生自己那一份考卷（抽題、亂序之後）的順序切頁。
- **舊版 App**：忽略這個設定，全部題目顯示在同一頁。

**App**（`features/exam/exam_room.dart` 為框架，`exam_review.dart` 為檢查頁與收據，`exam_answer_view.dart` 為考卷本身）

- **框架**：可作答時才有。頂部固定顯示考試名稱、學生姓名與學號（取自考前確認頁；沒有時用帳號名稱）、剩餘時間與草稿儲存時間；底部是上一頁、題目一覽、下一頁。寬度 900 以上時題目一覽在右側，可以收合；收合後底部列出現「題目一覽」按鈕，按下再展開（只在這次作答有效）。題目以線分隔，不放在卡片裡。返回按鈕在考試名稱左側，作答時頁面不另外顯示標題列（`exam_head.dart`；確認頁與交卷後仍在標題列）；開書考的「課程教材」按鈕也併入，寬度不足 800 時例外，保留標題列。剩餘時間右側可切換深淺色（就是帳號頁的外觀設定，只存在本裝置；考試瀏覽器裡到不了帳號頁）；寬度不足 360 時不顯示。整個寬度都能捲動，不只中間的題目（確認頁也一樣）。考試有防護時，考試名稱旁顯示「考試防護：標準／完整」與說明按鈕，寬度不足時只剩盾牌按鈕（`docs/05-seb-api.md` §7）。監控告知卡顯示時沒有底部列與題目一覽。
- **分頁**：題號依整份考卷連續編號。不在本頁的題目仍保持掛載，文字、上傳中的圖片與草稿不受換頁影響。全部同一頁時沒有上一頁與下一頁。
- **題目一覽**：每個題號標示已作答、已標記與是否在本頁，以圖示、框線與文字區分，不只靠顏色；點選後到該題並移動焦點。
- **標記**：每題可標記「回頭再看」。標記與換頁不是作答：不觸發草稿上傳、不丟棄待送出的交卷，老師結束考試時也不因此交卷。
- **隱藏時間**：只隱藏數字，倒數、語音提示與時間到自動交卷照常。最後 5 分鐘自動顯示，且不能再隱藏。
- **檢查頁**：最後一頁的按鈕是「檢查並交卷」，取代原本的確認對話框，修改答案時也一樣。它是考場裡的一個步驟，不是另一個路由：題目、倒數與監控都保持掛載。內容為已作答題數、未作答與已標記的題號（點選即回到該題）、交卷後能否修改，離線時說明交卷會先存在裝置上。未作答只提醒，不阻擋；選了「其他」但沒有填寫時，先帶到該題，不開啟檢查頁。返回時回到原來的頁與捲動位置。交卷按鈕不在「檢查並交卷」的位置，連按兩下不會交卷。
- **只交一次**：時間到、老師結束、按下交卷，以先發生者為準，送出中與送出後的其他觸發都不再送。已有一份待送出時，再按只會重送同一份（同一個 `Idempotency-Key`）。新一輪、考試關閉、時間到或在其他裝置交卷時，檢查頁自動關閉。
- **收據**：伺服器收到後，頁面最上方顯示交卷時間、已作答題數、能否再修改與何時公布結果，焦點移到收據並由螢幕閱讀器讀出；下方在同一頁列出全部答案。還在裝置上等待送出的交卷只顯示待送出通知，不顯示收據；若先前已交過一次，待送出通知排在那次的收據之前。從收據按「修改答案」回到考場第 1 頁。下方若含這台裝置尚未交出的修改（另一台裝置已交卷、仍可修改），收據寫明這點與交出的方法，不顯示題數；時間到不會自動交出這些修改。本機草稿記錄自己是不是「修改中」、改的是哪一次交卷（伺服器給的交卷時間，只比對是否相同，不和裝置時鐘比較）：重新整理後，同一次交卷的修改會接續，其他的都算尚未交出的修改。
- **已交卷且不能再改**：頁面一律顯示伺服器的答案，包括這台裝置原本有一份待送出、後來作廢或被拒絕的情況；被拒絕仍會告知。交卷被接受之前就開始的讀取不套用，改為重讀；新一輪仍優先。另一台裝置交卷後再修改，這裡也會重讀。
- **送出中與等待送出**：不顯示「未交卷」或「未於作答時間內交卷」，改顯示送出中或待送出通知。
- **上傳中的圖片**：檢查頁列出圖片尚未上傳完成的題目，只提醒、不阻擋。交卷後才傳完的圖片不更動送出中或等待中的交卷：交卷未成功時自動加入答案；等待送出時可由學生按鈕加入（須再次交卷）；已被接受時不顯示為已交，收據註明未包含。
- **送出中遇到時間到**：那一次若只是暫時被拒（429、登入失效），結束後再自動交一次；其他拒絕不重送。自動交卷本身遇到 429 時存入待送出，依伺服器要求的時間重送。考試延長或重新開放後，新的結束時間會再自動交卷。
- **保存位置**：答案、標記與所在頁存在這台裝置的草稿（`uc_exam_draft_<user>_<aid>`）；伺服器草稿與交卷內容只有答案；換裝置時答案由伺服器草稿還原（22.70），標記與所在頁不會跟到其他裝置，老師也看不到。重新整理後回到原來的頁。是否在檢查頁、是否隱藏時間都不保存。待送出的交卷在 outbox（22.47）。

### 22.94 考試規則：交卷即定、考後看到什麼、個人計時、交卷顯示分數（S-EXAM-01、S-EXAM-02；2026-12-25；不需 migration）

設計見 `docs/superpowers/specs/2026-12-25-exam-rules-design.md`。只適用於 `kind = 'exam'`，題組、單題與互評不變。本節與前面各節（22.25、22.28、22.32、22.70、22.93）提到「允許修改的考卷」處不同時，以本節為準。

**設定**：都放在 `activities.settings_json`（API 的 `exam`），開放過就鎖定，複製考卷與複製到其他課程時沿用（`latest_end_at` 除外）。更新時沒帶的這四個欄位保留原值，所以舊版 App 儲存考卷不會改掉它們；儲存值缺少時讀作預設值。

| 欄位 | 值 | 預設（缺少時） | 驗證代碼 |
| --- | --- | --- | --- |
| `review` | `full`、`paper`、`score` | `full` | `exam.validation.review` |
| `timing` | `class`、`personal` | `class` | `exam.validation.timing` |
| `latest_end_at` | 毫秒或 `null`；只限 `personal` | `null` | `exam.validation.latestEndAt` |
| `score_on_submit` | boolean | `false` | `exam.validation.scoreOnSubmit` |

**交卷即定**

- 考卷不能修改已交的答案。建立、更新、開放與即時控制仍接受 `allow_revise`，但沒有作用，儲存與回應都是 `false`；以前存成 `true` 的考卷也照 `false` 處理。再交一次回 409 `live.errAlreadyAnswered`。
- 自動交卷的合併（`from_draft`、`changed`、`merged`，22.70）不變：那是同一次交卷，不是修改。

**考後看到什麼（`review`）**

| | 交卷後、公布前 | 公布後 |
| --- | --- | --- |
| `full` | 題目與自己的答案 | 加上分數、正解、詳解 |
| `paper` | 題目與自己的答案 | 加上總分與各題得分；沒有正解、詳解、對錯 |
| `score` | 只有收據 | 只有總分 |

- 由伺服器扣住，不靠 App 隱藏。`score` 的考卷在該生交卷或時間到之後，`items` 為空陣列，`my-response` 的 `results` 為空陣列。
- 涵蓋的途徑：考卷、`my-response`、草稿、即時快照與推播、清單與首頁、統計（請求與推播）、更正紀錄、錯題複習與信心校準、個人統計、檔案下載、個人資料匯出。教職員看到的不變。
- 結算完成前就公布的考卷，學生在結算完成後才看得到「公布後」那一欄（22.25）。
- `paper` 的統計只有各題作答人數。`paper` 與 `score` 的答案不進錯題本，在個人統計與平時成績的答對率中算作沒有正解的題目；`full` 的考卷在公布前（或收回公布後）也是如此。
- 個人資料匯出一律保留自己的答案（不含題目）；`score` 沒有各題分數與更正，`paper` 有分數但沒有對錯。
- 檔案：`score` 的題目附圖只在作答時可下載；詳解檔在 `paper` 與 `score` 一律不可下載；`full` 的考卷在公布前不會把詳解檔的代號給學生（下載本身不另外檢查是否已公布）。同一個檔案若也用在其他已給學生的教材，仍依那邊的規則。學生自己上傳的答案圖片不受影響。

**個人計時（`timing = 'personal'`）**

- `duration_sec` 從 `submissions.started_at` 起算，也就是伺服器第一次把考卷給學生的時間。讀確認頁不算；重新整理、換裝置、重新連線都不會重新起算。只用伺服器時間。
- 個人截止時間 = min(開始 + 時長 + 個別延長, 班級結束 + 個別延長)。沒有時長時只看班級結束；兩者都沒有就沒有截止時間。
- 班級結束（`latest_end_at`）可不設。考卷開放或排定開放時必須是未來的時間；複製、重設時清除；再次開放時若已過就清除，除非該次呼叫另給。過了班級結束（加上自己的延長）就不能開始。活動的 `ends_at` 就是班級結束，不是某位學生的截止時間。
- 排定結束（`scheduled_close_at`）成為班級結束，兩者都有時取較早者，不改時長。
- 補考：補考開始前就開始的學生，可寫到補考時段結束；在補考時段內開始的，有完整時長（含延長），最晚到時段結束。
- 老師結束考試或到了班級結束 E 之後：截止時間為 min(開始 + 時長 + 延長, E + 延長)。自己的時間在 E 之前就到的學生不再有寬限。
- 加時（`extend_sec`）記在 `settings_json.added_sec`，只屬於這一輪，不寫進 `duration_sec`，複製與重設不沿用。全班的時長都加長，有班級結束時一起延後，沒有則不會產生。每次加時都通知學生。已交或已收的考卷不會重新打開。沒有時長也沒有班級結束時回 400（`extend_sec: exam.validation.extendNoLimit`）。
- `policies/exam.ts` 的 `examAccess` 仍是唯一判斷「能不能寫、寫到何時」的地方；草稿、交卷、監控缺漏、考試專用 session、補考、公布、清單與首頁都用它的結果。

**到時收卷**

- 學生的截止時間加上交卷寬限（1.5 秒；老師結束時 5 秒）過後，DO 把他的草稿收成考卷，只動這一位。頁面自己的交卷因此先到。之後才到的交卷照 22.70 合併，10 秒從該生的截止時間起算。
- 只有還有草稿未收的學生才會排 alarm（DO 的 `meta`：`exam_due:<unit>`）。收一次後草稿就刪除，內容全都不能用時也一樣，所以同一時刻不會重複觸發。收卷與刪除草稿在同一個 transaction，重跑或驅逐後重來都不會產生第二份。
- 開始了但沒有存過草稿的學生：狀態仍是 `in_progress`，顯示時間到、未交卷。沒有人會為此喚醒 DO，所以不會主動推播，下一次讀取或推播時才帶到。
- 收卷視同在那一刻交卷（監控的 `handed_in_at`），之後的加時不會變成缺漏。
- 閒置上限不會在班級結束加最長延長之前、或還有人的時間沒到時關閉考卷；沒有班級結束、也沒有人在寫時照舊關閉。加時與延長的 12 小時檢查，不因班級結束很遠而拒絕。
- 還有人的時間沒到時不能公布：409 `exam.errWindowsPending`（`user_ids`、`latest_end_at`）。
- 成本（40 人）：存草稿時多讀 2 列（自己的延長、`exam_due`），第一次存草稿才可能重設 alarm。收一次卷約讀「還有草稿的人數 × 4」列，40 人各自不同時間到，整場約 3,300 列、40 次 alarm；同時到期則一次收完。不寫 Postgres，開啟監控的考卷每收一份多 1 個敘述。清單與首頁每門有進行中個人計時考卷的課程多 1 次 DO 呼叫。

**交卷顯示分數（`score_on_submit`）**

- 開啟時，交卷回應與 `my-response` 帶 `early_score: { score, max, pending_items }`：目前已評的總分、滿分、還在等老師評分的已作答題數。沒有各題對錯與正解。由草稿收走、另一台裝置還能補上答案的那一小段時間（§22.70）不給分數，改回 `early_score_wait_ms`，App 過了這段時間再讀一次；否則學生可以看到分數後再改答案。隨之後的批改與更正變動；到時收卷也算交卷。
- 沒開、還沒交卷，或已公布時沒有這個欄位；公布後以公布的分數為準。公布前不進成績、學生統計與通知。

**給學生的欄位**

- `GET /activities/{aid}/exam-entry` 多 `timing`、`duration_sec`（含這位學生的延長與加時，`null`＝不限）、`latest_end_at`（這位學生最晚能寫到何時：班級結束加上自己的延長，補考時為時段結束；`null`＝沒有，或 `class`）。`ready` 且 `personal` 時 `ends_at` 為 `null`。
- 考卷、即時狀態與清單的 `my_ends_at` 是自己的截止時間；開始前為 `null`，開始後 `null` 代表不限時，不代表時間到。
- 即時快照與給該生的 `activity.opened`／`activity.updated`：每份考卷都有 `handed_in`（手動交卷或到時收卷）；`personal` 另有 `timing`、`duration_sec`、`latest_end_at`（同上，都是這位學生的）。快照另有 `review`。
- 開始作答時推播 `activity.updated` 到該生的其他裝置。時間到之後，快照與推播一律是 `phase: 'closed'`、`ended_reason: 'time_up'`、`results_pending: true`；考卷與清單則是 `status: 'closed'`。
- `my-response` 有 `review`；`submission` 有 `submission_id`、`rev`、`submitted_at`，`rev` 與交卷回應及 `submission.accepted` 的相同，可用來分辨哪一次交卷算數。

**給教職員的欄位**：考卷的 `exam.timing`、`exam.latest_end_at`；即時狀態的 `timing`、`duration_sec`（含加時）、`latest_end_at`；監控頁最上層的同名欄位與每位學生的 `ends_at`（自己的截止時間）。

**限制**：DO 的資料若遺失而由 Postgres 重建，進行中考卷的開始時間與草稿不在 Postgres，無法還原（22.70 的既有限制）。

### 22.95 個人題目集的圖片，以及加上與移除幾題（2026-12-25；migration 0024、0025）

個人題目集（22.72）的題目與選項可以附圖。圖片屬於個人，不屬於課程；分享（22.82）、加入課程與匯入都會處理圖片。

**資料**

- 圖片是 `files` 的一列：`purpose = 'set_media'`、`course_id` 為空、R2 key `u/{userId}/set_media/{id}`。合併帳號後 key 不變，讀取一律以資料列的 `r2_key` 為準。
- 題目與選項各有 `media_file_id`（UUID 或 `null`）。之前存的題目沒有這個欄位，所有讀取（本人、分享、匯出、檢舉）一律回 `null`；送出時可以省略。選項有圖片時文字仍是必填，與課程題目相同。
- 0024 只改中繼資料並建一個部分索引，新的 CHECK 為 `NOT VALID`；0025 才驗證舊資料，自成一個交易，不擋讀寫。

**端點**

| 端點 | 說明 |
|---|---|
| `POST /uploads` `{purpose: "set_media", content_type, size, name?}` | 任何已登入的人。帶 `course_id` 回 400；其他用途仍必須帶。只收圖片，單檔 `IMAGE_MAX_BYTES`。之後的 `PUT` 不變 |
| `POST /uploads/{fid}/download-url` | `set_media` 只給本人，其他人（含管理者）404 |
| `POST /me/question-sets/{id}/items` `{items}` | 在最後加上 1～200 題，題目格式同建立。201，中繼資料加 `item_ids`（新題目的 id，依送出順序）。可帶 `Idempotency-Key` |
| `DELETE /me/question-sets/{id}/items` `{item_ids}` | 移除這 1～200 題，200 回中繼資料。不在裡面的 id 略過，一題都不在時 404。其他題目與練習結果不變。用來收回上一個端點加的題目 |
| `GET /me/question-sets/{id}`、`POST /shared-question-sets/open` | 另帶 `pictures: {expires_in, urls: {file_id: url}}`：前 `QUESTION_SET_PICTURE_URLS`（30）張圖片的網址，只含擁有者本人已上傳完成的 `set_media`，與逐張索取的條件相同；和題目同一句讀出，顯示題目集時不必每張各發一次請求。AI 工具讀題目集時沒有這個欄位 |
| `POST /shared-question-sets/picture` `{token, file_id}` | 分享連結裡的一張圖片：`{url, expires_in}`。每人每分鐘 120 次，與 `open`、`save` 分開計算 |

**誰的圖片能用**：建立、`PATCH`、`PUT` 與加上題目時，每個 `media_file_id` 都必須是本人已上傳完成的 `set_media`，否則 400 `common.errValidation`，`fields` 指出每一個位置（`items.3.media_file_id`、`items.3.options.1.media_file_id`：`activities.validation.mediaNotUsable`）。

**加上與移除題目**：加上題目由資料庫自己接在後面，所以不需要 `rev`，也不會蓋掉同時進行的修改；兩者都讓 `rev` 加一。移除先讀再以讀到的 `rev` 寫入，被搶先時最多重試 3 次，之後回 409 `common.errConflict`。

**上限**：每人 `QUESTION_SET_MEDIA_FILES_MAX` 500 張（409 `common.errLimitReached`，`what: "set_media_files"`）、`QUESTION_SET_MEDIA_TOTAL_MAX_BYTES` 100 MB（413），另有未完成上傳的上限 `UPLOAD_PENDING_MAX`。與題目集共用每人一把的 advisory lock，在寫入的那一句裡檢查，同時上傳也不會超過。兩個值都在 `GET /config` 的 `policy`。

**分享**

- `open` 的題目與選項帶 `media_file_id`。前幾張的網址隨 `pictures` 附上，其餘用 `picture` 取得：與 `open` 相同的條件，加上該圖片必須在這份題目集裡、且屬於擁有者。任何拒絕都是同一個 404 `qset.errShareNotFound`。
- 儲存副本時，圖片複製成自己的檔案，之後擁有者刪除題目集或帳號都不影響。複製期間題目集被修改時回 409 `common.errConflict`，不會存下一半新一半舊的內容。圖片會計入自己的上限。原檔已經不在的圖片，副本裡為 `null`。
- 考試專用 session 不能上傳或讀取題目集的圖片（403 `auth.errExamSessionScope`；別人的圖片仍回 404，不透露是否存在）。

**存別人分享的題目集**：一次最多複製 `COPY_MEDIA_FILES_MAX`（100）張圖片，超過回 `common.errLimitReached`（`what: set_media_files`），因為每張都要在同一個請求裡讀寫 R2 各一次。

**加入課程**：圖片複製成課程的 `item_media`、`option_media`，同一張圖用在題目與選項時各一份。適用課程的檔案上限與 `COPY_MEDIA_FILES_MAX`、`COPY_MEDIA_BYTES_MAX`。

**匯入**：QTI 的圖片存成 `set_media`，同一張圖只存一份。預覽不寫入任何東西，`has_image` 與課程匯入相同。

**全部成功或什麼都不留**：需要複製或存入圖片的動作，先寫 `pending` 的列、再放 R2 物件，最後與題目集同一個交易改成 `committed`。失敗時只收回仍是 `pending` 的列與其物件：若交易其實已成功、只是回應遺失，圖片不會被刪掉。收回途中失敗的留給每日的清理。

**清理**（`cleanupFiles` 的 `orphanSetMedia`）

- `committed_at` 超過 `UNREFERENCED_FILE_TTL`（7 天）才檢查，每輪最多 `CRON_BATCH_LIMIT` 張，由舊到新；沒有到期的就只送這一句查詢，不開交易。仍被本人的題目集使用，或出現在 `AI_CHANGE_RETENTION`（30 天）內的 AI 修改紀錄裡（還原時要用）的，把 `committed_at` 移到現在，7 天後再看；其餘改為 `orphaned`，由同一輪刪除。
- 每次寫入題目時，用到的圖片若一天內就會輪到清理檢查，在同一個交易裡更新 `committed_at`；其他的不寫，改一題不會重寫整份題目集的圖片。因此清理不會動到正要存進題目集的圖片；反過來，正在被清理的圖片也存不進題目集。
- 清理先鎖住這批圖片，再用下一句重新讀題目集；若合在同一句，會看到鎖定之前的題目集，兩個帳號正在合併時會誤刪。

**帳號**：刪除帳號時，圖片（含未完成的上傳）立即改為 `orphaned` 並清除檔名，不再發出網址；先前發出的網址在其他機房可能還有邊緣快取，最晚 5 分鐘後隨 token 到期失效。物件由每日的清理刪除；合併帳號時跟著題目集走；下載我的資料列出圖片的中繼資料。平台管理者看檢舉時，題目帶 `media_file_id`，但不能開啟圖片。

**測試**：`api/test/routes/questionSetPictures.test.ts`、授權矩陣、`api/test/seb/examSession.test.ts`、`api/test/mcp/me.test.ts`。

**App**

- **編輯**：題目與每個選項各一張圖片，用課程編輯器的同一個控制項（`ImageUploadField`，`purpose: set_media`，不帶 `course_id`）。圖片還在上傳或上傳失敗時不能儲存，失敗的要重試或移除。圖片的類型與大小上限取自 `GET /config`。
- **顯示**：題目集頁面、練習（作答前後）與分享頁面，點圖片可放大。先用隨題目集附上的網址；沒有附上、已到期或回 404 的，本人的用 `download-url`、分享頁面的用 `picture` 另外索取，token 只放在請求內容。取回的圖片留在記憶體快取，捲動時不重複索取。
- **匯入與加入課程**：檔案匯入的預覽標出含圖片的題目；加入課程前顯示會一併複製幾張（同一張圖用在題目與選項算兩張）。一次最多加入 200 題（`QUESTION_IMPORT_MAX_ROWS`）。
- **部分**：題目的 `chapter` 就是它所屬的部分（編輯器欄位「部分／章節」，列出現有的部分可點選）。相同名稱的題目排在一起，部分依第一次出現的順序，題號照畫面順序在整份題目集連續；有部分的題目集裡沒有部分的題目歸在「未分部分」，整份都沒有部分時與以前相同。兩個部分以上時上方有跳到部分的按鈕，練習前可以選全部或其中幾部分（網址只帶部分的序號）。部分可以整個改名，一次 `PATCH`。清單只建立畫面附近的題目。
- **即將清除**：題目集的 `clear_at`（epoch ms，沒有時 `null`）不為空時，清單與題目集頁面顯示清除日期；打開題目集即保留，清單隨後重新讀取。

### 22.96 考卷與題組分部分（2026-12-25；migration 0026）

考卷（`exam`）與課程題組（`set`）的題目可以像紙本考卷一樣分成幾個部分，各有標題（「第一部分 基礎網路」）。單題、快問快答、互評與個人題目集沒有。

- **資料**：`activity_items.section TEXT NULL`（1～100 字）。連續且標題相同的題目就是一個部分，沒有另外的資料表；`NULL` 是不屬於任何部分。不連續而標題相同的是兩個部分。
- **寫入**：`items[].section`，選填、可為 `null`；去除前後空白，全空白視為 `null`。錯誤：`activities.validation.sectionTooLong`、`sectionInvalid`（換行或控制字元）、`sectionKind`（其他類型的活動）。
- **舊版 App 與不認得這個欄位的用戶端**：更新時**所有**題目都沒有 `section` 這個鍵，就沿用已存的標題，不會清掉。題目送來時沒有 id，所以依序對應：類型與題目文字相同的那一題（同位置優先）、題數沒變時同位置的那一題、都沒有就跟前一題同一部分。只要有一題帶了這個鍵，其他沒帶的就是 `null`。因此新版 App 對考卷與題組一律送出，沒有也送 `null`。
- **讀取**：跟著題目一起給，有標題的題目才有 `section`：活動內容、學生的考卷、即時快照與推播、檢討。看不到題目的時候也看不到標題（`review = 'score'` 交卷後、還沒有自己的考卷、SEB 未通過、沒抽到的題目）。
- **題目隨機**（`shuffle_items`）：題目只在自己的部分內移動，部分的順序不變；不屬於任何部分的連續題目也自成一段。每段用不同的種子（`order_seed` 與段落序號）。整份考卷都沒有標題時，順序與以前完全相同（同一個種子、同一個結果），進行中的考試不受部署影響；測試寫死了幾組種子的結果。抽題（22.32.2）不變，抽完後照原順序分段。
- **複製**：複製活動、複製到其他課程、整門課複製與還原都保留。從其他考卷挑題（`question-picks`）不帶標題。匯出不含標題。
- **編輯**：題目列的按鈕「從這題開始新的部分」在該題上方加一個標題欄，之後的題目都屬於它，直到下一個標題。新增與挑進來的題目接在最後一個部分；刪掉一個部分的第一題，標題留給其餘題目；移除標題，題目併入前一個部分。標題空白，或與前一個部分相同（會合成一個部分）時不能儲存，欄位下方說明原因。後者只有 App 檢查：伺服器收到的兩段本來就分不開。
- **顯示**：標題在該部分第一題上方，對螢幕閱讀器是標題：作答中與交卷後的考卷、題組作答、老師的即時頁（只看一題時也顯示它屬於哪個部分）、投影、檢討頁。考卷分頁時，從部分中間開始的頁再顯示一次並加上「（續）」。題號在整份考卷連續。考卷的題目一覽與交卷前檢查依部分分組；沒有分部分的考卷與以前相同。
- **段落**：題目文字的換行與空行原樣保存與顯示。

### 22.97 一年沒用的個人題目集：先通知，30 天後清除（2026-12-25；不需 migration）

學生的個人題目集（22.72）超過 `QUESTION_SET_UNUSED_AFTER`（365 天）沒有人使用，就通知本人；再過 `QUESTION_SET_CLEAR_GRACE`（30 天）仍沒有人使用才刪除。用的是 migration 0024 已加的 `last_viewed_at` 與 `clear_notified_at`；0024 套用前就有的題目集從套用那天起算。

**什麼算使用**

- 本人：打開一份（`GET /me/question-sets/{id}`，AI 工具讀取也算）、儲存練習結果、修改（標題、題目、加上、移除、放回）、匯入題目、加入課程、開啟分享。
- 別人：用分享連結打開或儲存副本。
- 不算：列出題目集、`GET …/share`、關閉分享、被拒絕的請求。

**怎麼記錄**（`services/questionSets/views.ts`）

- 本來就會寫入該列的動作，在同一句一起更新，並清除待處理的通知。存副本（沒有圖片）也在同一句。
- 只讀取的動作（打開、別人打開、加入課程、存有圖片的副本）每份一天最多寫一次，用 `waitUntil` 在回應之後寫，使用自己的資料庫連線（請求的連線隨回應關閉）。寫入失敗只記 `question_sets.view_failed`，不影響請求。
- **例外：有待處理的通知時，先寫入再回應**（多一句 SQL，只發生在這 30 天內的第一次）。這次使用與刪除誰先誰後由這句決定：寫到了就不會被刪；題目集剛好已被刪除則回 404，不會顯示一份已經不存在的題目集。
- 使用不是編輯：不動 `rev` 與 `updated_at`。

**每日工作**（`jobs/questionSetExpiry.ts`，台北 07:00）：通知會推播，所以不放在凌晨 3 點的清理。分批執行，做不完的隔天繼續，重複執行不會重複通知。依序：

1. **取消通知**：擁有者不是學生（`users.role`），或已停用、停權、刪除時，清掉 `clear_notified_at`。之後又符合條件，會重新通知並重新計算 30 天。
2. **刪除**：通知滿 30 天、通知後沒有使用、已 365 天沒有使用，而且擁有者是可以登入的學生。`DELETE` 對要刪除的那一列再檢查一次所有條件，等待另一個交易的鎖之後也會重新檢查。
3. **通知**：每人每天最多一則（`question_set_expiring`），一份寫名稱，多份寫數量；依收件人語言，一併推播。`clear_notified_at` 與收件匣的通知在同一句寫入（`notifyWith`）：通知寫不進去，就不會有日期，也就不會刪除。

教師、助教與管理者的題目集不會通知也不會清除。合併帳號時，被併入帳號的收件匣會刪除，所以移過來的題目集也取消通知。

**圖片**：題目集刪除後，沒有其他題目集使用的圖片由既有的 `orphanSetMedia`（22.95）清掉，最晚約再過 `UNREFERENCED_FILE_TTL`（7 天）。

**API**：題目集的中繼資料多了 `clear_at`（毫秒；最早的刪除時間，沒有待處理的通知時是 `null`）。實際刪除在這之後的第一次每日工作。下載我的資料多了 `last_viewed_at`、`clear_notified_at`。

**推播的頁面**：收件匣的連結是 `/questions?tab=sets`；推播則開 `/notifications`，因為目前的 App 收到不在清單上的推播頁面（`pushRoute`）會顯示「請更新 App」。App 支援後才能改。

**紀錄**：`question_sets.expiry` 只有數量，沒有名稱。

**測試**：`api/test/jobs/questionSetExpiry.test.ts`。

### 22.98 用連結開啟 App（2026-12-26；不需 migration）

用手機內建相機掃 QR 時，裝了 App 就直接開到那一頁，沒裝則照舊開網頁版。QR 的內容、防代簽規則（22.51.2）與 API 都沒有改。設計見 `docs/superpowers/specs/2026-12-25-app-links-design.md`。

**目前只有 iOS。** Android 還缺 Play 的應用程式簽署金鑰指紋：要先有 `/.well-known/assetlinks.json`，才能在 `AndroidManifest.xml` 加上連結；沒有通過驗證時，Android 11 以下每次掃描都會問要用哪個 App 開啟。

**會開 App 的網址**（只有這四種，都在 `unicou.app`）

| 網址 | 頁面 |
| --- | --- |
| `/courses/join` | 加入課程，代碼已填好，學生仍要自己按「加入」 |
| `/courses/{cid}/attendance/check-in` | 簽到，帶著有效的代碼時自動簽到 |
| `/shared-questions` | 分享的題目集 |
| `/@名稱` | 個人頁與好友通行碼（`?pass=`），加好友仍要自己按 |

考試、登入、`/admin`、`/about`、`/api`、`/mcp` 都留在瀏覽器。好友通行碼和一般個人頁連結一起開 App，因為 Android 14 以下不能依 `?pass=` 區分。

**網站**

- `site/well-known/apple-app-site-association` 由 `scripts/build-site.sh` 複製到 `/.well-known/`，是靜態檔，不經過 Worker。檔名沒有副檔名，所以 `app/tool/gen_headers.dart` 指定 `Content-Type: application/json`。通行密鑰的 `webcredentials` 仍由 `cycleuni.com` 提供。
- **App Store 橫幅**：`app/web/app-banner.js` 加上 `apple-itunes-app` 標籤，由 iPhone 與 iPad 的 Safari 顯示。以載入時的網址判斷，簽到頁與考試頁不加；示範站沒有這個檔案。

**App**

- **網址帶著主機名稱**：系統交給 App 的是完整網址，go_router 會原樣保留。`redirectFor` 的第一條規則先去掉主機名稱，再用其他規則處理；否則 App 沒開著時，登入檢查只記得站內路徑，連結會遺失。主機名稱不檢查：換的只是頁面，每一頁的規則照常執行。
- **剛手動登出也保留連結**：手動登出後不記住前一位使用者的頁面，但之後才收到的連結是新的，照樣帶到登入頁的 `from`。
- **iOS 的第一個畫面不等太久**：App 沒開著時，iOS 要等第一個畫面出來才交出連結，超過 3 秒就放棄，也不通知 App。所以 iOS 最多等 `/config` 1.5 秒（`iosFirstFrameConfigWait`），還沒有回應就先開始；登入頁這時顯示沒有連線與「重試」，設定到了自動換成登入方式。網頁版與 Android 不變。
- **頁面已經開著**：只有查詢參數改變時，頁面不會重建。簽到頁與加入頁在連結改變時重新讀取，送出途中收到的新連結略過。簽到頁會送出新的有效代碼，過期的不送，簽到完成後不再送；加入頁只填入新的代碼，仍要學生自己按「加入」。
- 其他頁面在前面時，連結會取代它。表單有未儲存的修改時先詢問（`BrowserLeaveGuard`），點推播通知則不會問。首頁這類最上層頁面的對話框或掃描頁開著時，加課連結的頁面在它下面，關掉才看得到。

**測試**：App `test/core/routing/app_links_test.dart`、`guards_test.dart`、`test/core/config/app_config_start_test.dart`、`test/features/auth/login_test.dart`、`test/features/attendance/check_in_test.dart`、`test/features/courses/join_course_test.dart`、`test/features/friends/friends_social_test.dart`、`test/tool/gen_headers_test.dart`；`admin/test/appBanner.test.ts`。系統開啟連結與 Safari 橫幅只能用實機確認（`docs/runbook-launch.md` §14）。

### 22.99 個人題目集的練習歷史（2026-12-27；migration 0033）

每練完一輪記一筆：日期、有對錯結果的題數、答對題數。App 與 AI 工具（MCP）的練習都記。

- **存放**：`question_sets.history_json`，新到舊，最多 `QUESTION_SET_HISTORY_MAX`（100）筆，每筆 `{id, at, scored, right, only_wrong, via}`。不另開資料表：刪除、一年沒用的清除、合併帳號都跟著題目集走，存一次練習仍是一句 `UPDATE`。
- **寫入**：`PUT /me/question-sets/{id}/progress` 的 `sessions`（一次最多 20 筆，可省略；舊版 App 不送）。`id` 由用戶端產生，重送不會重複計；清單在 `UPDATE` 裡從該列算出，兩台裝置同時送都會留下。`via`（`app`／`mcp`）由伺服器依登入方式決定。
- **`only_wrong`**：只練之前答錯的題目（含練完後「再練答錯的」）。正確率不能與整份練習相比，所以要標示。
- **中途離開**：已有對錯結果的題目照樣記一筆。沒有結果的題目不計入 `scored`。
- **復原**：還原 AI 工具記錄的練習時，用 `forget_sessions` 一併移除那幾筆歷史；AI 工具自己不能送這個欄位。
- **誰看得到**：只有本人。分享連結與別人存的副本都不含；列入下載我的資料（`practice_history`）。
- **MCP**：`save_question_set_progress` 每次呼叫記一輪，說明要求整場問完再呼叫一次；`get_question_set` 附最近 20 筆 `practice_history`。

**測試**：`api/test/routes/questionSets.test.ts`、`api/test/mcp/me.test.ts`、`mcp-server/test/me.test.ts`、`app/test/features/questions/practice_history_test.dart`。

### 22.100 實測後的小修（2026-12-27；不需 migration）

- **名單匯入**：沒有姓名的新學生在預覽標示，並說明會先以 Email 開頭的文字顯示。同一個學號重複時一律說「學號重複」，不說 Email 重複。邀請相關文案寫明系統不會寄信。
- **公布作業成績**：平時成績沒有開放給學生時，確認視窗說明要到哪裡開放。讀不到設定時不提，不擋公布。
- **開關**：關閉是灰色凹槽加紙色滑塊，開啟是墨藍底加同樣的滑塊；只有停用且關閉時是空心框。
- **點名時間**：見 §22.103。點名單的預設標題由伺服器以課程地區的時間寫入。
- **作業滿分**：進入欄位時全選，直接輸入就會取代預設的 100。

### 22.101 作業可交連結（2026-12-27；migration 0034）

- 學生可只交連結，或連結與檔案一起交，合計 1 到 10 個。`PUT my-submission` 收 `{file_ids?, links?}`，每次都是完整內容；沒有 `links` 等於沒有連結。
- 只收 `https`，不收網址內含帳號密碼的（`https://bank.example@evil.example`），長度上限 2000。存成瀏覽器的標準寫法。伺服器不讀取連結內容，也不查標題；App 一律顯示完整網址，用系統瀏覽器開啟。
- `assignment_submissions.links_json` 依序存放；只有連結時 `file_id` 是 NULL（它有外鍵，不能存空字串）。API 對外回 `file_id: ''`，因為已安裝的 App 要求它是文字。是否已繳看 `version`，不看 `file_id`。
- 連結與檔案同屬課程紀錄：刪除帳號後保留，個人資料匯出包含連結。檔案到期清除時，連結不受影響；只有連結的作業不會被標成檔案已到期。
- App 只有一個「新增」按鈕，按下後選「檔案」或「連結」。
- MCP：`list_submissions` 與學生的 `list_assignments` 會列出連結，並註明 UniCou 沒有檢查過。

### 22.102 可關閉的提示在底部（2026-12-27；不需 migration）

- 「透過 AI 工具（MCP）修改」、網站公告、「有新版本」改由 `UNoticeDock` 放在頁面底部：手機占滿寬度、在導覽列上方，600 dp 以上在右下角，寬度依內容（最多 420 dp），未滿 1200 dp 時 MCP 提示只有一行。依視窗寬度判斷，不分網頁或 App。短暫提示（toast）同樣改到右下角，並自動浮在它上面。
- 這些提示會停留到有人關閉，所以不能蓋住頁面最後一列或按鈕：卡片浮在頁面上，周圍不鋪底色、也不擋點擊，頁面仍占滿整個高度，並把卡片高度加進底部留白，捲到底時最後一列會停在卡片上方。鍵盤開啟時先收起。
- 頁面的工具（搜尋、篩選、新增按鈕）和下面的清單共用同一個捲動範圍（`UHeadBody`、`PagedListView(head:)`），矮視窗或大字時一起捲動。只有必須一直看得到的列（例如送出、儲存列）固定不動。
- 滑鼠提示文字（`UTooltip`）放在按鈕下方，放不下就改到上方，左右也不會超出視窗。
- 不能關閉、由頁面狀態決定的提示（課堂進行中、已封存、學號衝突、空課程、範例課程）留在頁首。

### 22.103 時間以使用者的時區顯示（2026-12-27；不需 migration）

- **儲存**：伺服器一律存 UTC epoch 毫秒，不變。
- **顯示**：作業、考試、點名與首頁待辦都以裝置的時區顯示。課程地區（`term_region`，沒有就是台灣）的時間不同時，在後面加註，例如「11:00 · 課程時間 10:00（台北）」；日期不同才加日期。兩邊時間相同就不加註。
- **選取**：老師選截止日、開放時間、補考時間時，用的是自己裝置的時間；不同時在旁邊顯示對應的課程時間。預設的作業截止是裝置時間一週後的 23:59。
- **大量時間的畫面**（監考、延長名單）只在上方寫一次「以你的時間顯示，課程時間以台北為準」。
- **例外：點名排程**。每週固定的星期與時間跟著上課走，所以用課程地區的時間（送出 `timezone`），對話框會寫明；下次開放時間仍以裝置時間顯示。以前建立的排程保留原本的時區。
- **點名單的預設標題**是存下來的文字，不會隨看的人改變，所以用課程地區的時間。
- 夏令時間：課程地區用 `package:timezone` 的資料，裝置用系統的時差，都以該時刻的時差計算。
- **課表、今日課程、好友與個人頁的週課表**：課程的每週時段先換算成裝置的時間與星期，以「這一週」的那一天計算（夏令時間會讓某些週差一小時）。跨過午夜的課拆成兩段。詳細資料會寫課程當地的節次與時間。自行新增的課是使用者自己的時間，不換算；好友自行新增的課照對方寫的時間顯示。
- **今日課程**：伺服器仍以台灣時間列出；裝置與所有課程都在台灣時間時直接採用，否則由 App 計算；每次讀取首頁時請伺服器一併附上課程清單（`?courses=1`），所以不會用到舊課表，也不多發請求（`knownCoursesProvider`）。換算過的課不顯示節次，因為那是課程當地的節次。
- **上課提醒**：課程的提醒以課程地區的時區每週重複。自行新增的課，裝置不在台灣時間時以 UTC 重複，每次開 App，或回到 App 時發現裝置的時差變了，就重新排定。
- **行事曆訂閱**：課程以課程地區的時區輸出（`VTIMEZONE`）；自行新增的課仍是台灣時間，因為伺服器不知道裝置的時區。

App 的換算都在 `app/lib/core/time/course_zone.dart`（`CourseZone`、`courseZoneProvider`），每週時段在 `app/lib/features/timetable/own_week.dart`。

**測試**：`app/test/core/time/course_zone_test.dart`、`app/test/features/assignments/assignment_zone_test.dart`、`app/test/features/attendance/attendance_zone_test.dart`、`app/test/features/timetable/own_week_test.dart`、`api/test/routes/attendance.test.ts`、`api/test/services/calendarIcs.test.ts`。

### 22.104 手機選字與編輯視窗（2026-12-27；不需 migration）

- **選字**：用滑鼠可以選取頁面上任何文字；手機與平板（含瀏覽器）不行，因為手指停一下再捲動就會變成選字。要複製的內容（公告、討論、訊息、作業說明、評語、連結、錯誤細節）用 `USelectableText`，手機長按仍可選取。
- **選取選單**：瀏覽器裡的剪下／複製／貼上按鈕改用 App 自己的字型（`uSelectionMenu`）。工具包的按鈕沒有指定字型，中文會變成方框。
- **編輯視窗的刪除**：放在標題列右側（`UDialog.titleAction`），不排在「取消」旁邊，按下後先確認。分享題組的「停止分享」也與「複製連結」分開。
- **鍵盤打開時**：高度不足 560 且只有兩個按鈕時改為並排，讓表單多一點空間；放大字體時維持直排。內容捲到標題下方時，標題下出現一條線。

**測試**：`app/test/shared/ui/selection_test.dart`、`dialog_test.dart`。

### 22.105 上課時的 Durable Object 用量（2026-12-28；DO 內的表加欄位，不需 migration）

每堂課原本有三項用量可以省，而且不必改變老師與學生看到的內容。

- **首頁通知**：開題、關題與點名原本對每位開著首頁頻道的成員各呼叫一次 `UserLive.notify`（1 次 DO 請求），但上課時大部分的人就在這門課裡。
  - `UserLive` 在 `snapshot` 與 `home.alone` 告訴 App「首頁是不是只有你這一份開著」（`alone`，依 `hello.device_id` 判斷）。
  - 是的話，App 在課程連線的 `hello.home`（之後改變時用 `home` 訊息）告訴 `CourseLive`，首頁的變動就從這條連線送。推送不計請求。
  - 同一人在另一台裝置也開著首頁、首頁連線斷了、或 App 還沒有回報時，照舊經過 `UserLive`，兩台裝置都會收到。
  - App 端由 `HomeRelay`（`core/realtime/home_relay.dart`）連接兩條頻道，套用方式與原本相同。
- **點名人數**：簽到不再存 `attendance.updated` 事件，也不再每人重數整張表。`queueAttendance` 以記憶體計時，每 0.5 秒最多重數一次，再逐筆送出這段時間的變動，格式不變。老師重新連線時補送目前人數與最近 200 筆紀錄（`sendAttendance`）。
- **防重複紀錄**：簽到與一題的第一次作答，把 key、內容雜湊與回應存在該列自己的 `request_json`，不再另寫 `idem`。
  - 修改答案仍寫 `idem`，所以較早請求的重試只會得到當時的回應，不會蓋掉較新的答案。
  - 已簽到的人再簽一次只回目前狀態，不寫任何列。
  - 檢查只看同一題、同一張點名單：同一把 key 用在別題，會視為新的作答。App 每次送出都用新的 key，不受影響。

| 量測（workerd，自動測試的模擬課堂） | 之前 | 現在 |
|---|---|---|
| 60 人、點名 1 次、10 題，含隔天清除：每人寫入列 | 39.3 | 26.1 |
| 同上：每人讀取列 | 433 | 328 |
| 同上：`UserLive` 請求（全班都開著首頁與課程，App 已更新） | 1,342 | 0 |
| 1,000 人在約 2 分鐘內簽到：讀取列 | 約 151 萬 | 約 27 萬 |
| 同上：寫入列 | 3,037 | 1,022 |

**測試**：`api/test/do/courseLive.day.test.ts`（列數上限）、`attendance.events.test.ts`、`api/test/routes/homeLive.test.ts`、`responses.test.ts`、`attendance.test.ts`、`app/test/features/home/home_live_test.dart`。

### 22.106 按鈕依功能分組、題目圖片全螢幕放大（2026-12-27；不需 migration）

設計見 `docs/superpowers/specs/2026-12-27-grouped-actions-design.md`。只改 App 的排列，沒有移除功能，API 不變。與前面各節描述的按鈕位置不同時，以本節為準。

**按鈕**（`app/lib/shared/widgets/action_bar.dart`）

- 一個畫面最多一個主要按鈕，依狀態決定：題目作答中是「開啟控制台」，已結束的考卷是「批改」，其他是「開放作答／再次開放」。旁邊放少數常用的，其餘在「⋯」選單，選單有分類標題；不能復原的（清除紀錄、刪除）固定在選單最後、分隔線之後、紅色。
- 手機上主要按鈕占整列，次要按鈕在下一列平分寬度。說明文字（排程時間、草稿為何不能開放）獨立成行，不混在按鈕之間。
- **題目頁**：考卷的「匯出」合併匯出結果與匯出成績；個別考試時間、監控、統計、複製、保留圖片在「⋯」。
- **題庫列表**：搜尋、篩選、「新增題目」；新增章節、匯入、匯出 QTI 在「⋯」。
- **即時控制台**：上課要用的都留在畫面上，分「作答／顯示／考試／工具」四組並標出名稱；只有「清除紀錄」在「⋯」。
- **考卷的檢討、監控、統計頁**：上層改為分段切換，下層才是該組的頁面。
- 作業、公告、匯出、答案分群、個人題目集套用同一套規則。

**版面**：寬視窗的頁面寬度見 22.110。手機維持整個螢幕寬。統計數字用 `StatTiles` 排成等寬格子。

**窄畫面的按鈕文字不折行**（`app/lib/shared/ui/fit_row.dart` 的 `UFitRow`；`USegmented` 與 `ActionBar` 都用它）：並排的按鈕平分寬度放得下就平分，放不下就依文字長度分配，整列仍太長時左右滑動，分段切換會自動捲到選中的那一格。版面測試（`test/layout/`）在一般字級檢查每一頁：按鈕與分段的文字折成兩行就失敗，英文單字被截成兩行、同一畫面出現兩個返回鍵也失敗。課程分頁底下的每一頁（含題目詳細頁）都整頁蓋在課程框架上，只有一列標題與一個返回鍵；`test/demo/demo_app_test.dart` 打開每一頁檢查。

- 手機上「⋯」選單固定在頁首右上角，捲動後仍在（`UPage` 的 `UHeadMenu`）；沒有自己頁首的課程分頁才留在按鈕列。可滑動的列會延伸到螢幕或卡片邊緣，不在頁邊距處截斷。
- 卡片標題旁有按鈕時，標題高度與沒有按鈕的卡片相同（`UHeadedCard`）；`test/demo/demo_app_test.dart` 檢查每張卡片。

**間距**：以距離表示關係，不靠全面加大。同一組內的文字 4、標題到內容 8、並排或相鄰的控制項 8、欄位之間 16、不同組之間 24、有標題的新區塊上方至少 24（主要清單 32）。卡片內距 16；清單卡片之間 12，設定卡片之間 16。課表、表格、即時控制台、投影、考試作答與名單列維持原本密度。

**長說明**（`UHelpText`）：操作與功能的說明超過三行時只顯示兩行，點一下展開；螢幕報讀一次讀出全文。隱私、後果、限制與不能復原的提醒一律顯示全文。

**首頁的複習卡片**（`app/lib/features/study/study_home_card.dart`）由「今天」那一列最右邊的箭頭收合與展開，兩種狀態箭頭都在同一個位置；預設展開，選擇依使用者記在裝置上（`home_review_folded`）。

**課程時間**：欄位、按鈕、標籤或粗體數值只顯示裝置時間，課程時間在下方以小字顯示（`CourseZone.note`）；一般文字才寫在同一行（`withCourse`）。

**題目圖片**（`app/lib/features/activities/media_viewer.dart`）

- 點圖片會占滿整個視窗；雙指、滾輪、點兩下或按鈕縮放，最多 8 倍；Esc、返回或關閉鈕離開。圖片角落有放大標記。解碼上限為每邊 4096 px。
- 選項圖片：點圖片是放大，點選項其他地方才是作答。熱點題點圖片就是作答，所以另有「放大圖片」按鈕；放大後只顯示標記，不接受作答。
- 底下的頁面離開或被遮住時（考試結束、要求回到全螢幕），放大的圖片一起關閉。投影畫面不變。

**測試**：`test/features/activities/media_viewer_test.dart`、`test/shared/widgets/action_bar_test.dart`。

### 22.107 上課畫面與送出按鈕的修正（2026-12-28；不需 migration）

設計審查（`設計審查-UniCou-2026-12-28`）的第 1、2、4、6 項。與前面各節不同時，以本節為準。

- **即時控制台作答中不顯示正解**：老師的電腦畫面可能直接鏡射給全班。題目開放作答時，正解標記、答對人數與每位學生的對錯預設都不顯示；「顯示正解」只影響自己的畫面，新一輪開始時恢復隱藏。結束作答或公布正確答案後自動顯示。考卷原本的規則不變。同一個開關也管同儕討論面板的正解標記與對錯人數（兩輪之間仍在作答）；沒有正解的題目不顯示這個開關。投影頁與手機遙控本來就不顯示。
- **簽到頁的大倒數先數到準時截止**，寫「準時簽到剩餘時間」；過了才換成點名結束的倒數，寫「遲到簽到剩餘時間」。進度條在準時與遲到的分界有刻度，兩端標「遲到」「準時」。不記遲到的點名單（`record_late=0`）只有一個到結束的倒數：伺服器把 `on_time_until` 回成 `closes_at`（快照、`attendance.opened` 與 `GET /attendance/{atid}` 一致）。
- （教師部分由 22.112 取代）**手機上從「管理」或「紀錄」進去的頁面**（題庫、名單、統計、設定）標題是該頁名稱，返回鍵與系統返回都回到「管理」或「紀錄」，不離開課程。學習預警改成蓋在「管理」上面的一頁。平板與電腦的分頁全部看得到，返回仍是課程列表。
- **送出按鈕**（即時作答、交卷、互評、簽到）：正在送時寫「送出中…」；真的沒送到、留在待送出時才寫「立即重送」（`OutboxEntry.onItsWay`）。

### 22.108 自行啟用的教師身分：30 天沒有開課就改回學生（2026-12-29；migration 0037）

設計見 `docs/superpowers/specs/2026-12-29-self-teacher-and-welcome-design.md`。`TEACHER_REVIEW="0"` 時點一下就是教師，而教師可以用 email 查到別人的姓名，所以沒有在教課的帳號不該一直留著這個身分。**只適用於自行啟用的帳號**（`approveBySelf`）；學校登入（SSO）、校務名單、學校教職員信箱、審核通過或管理員設定的教師都不受影響。

**規則**

- 成為教師滿 23 天仍沒有課程：通知一次（收件匣與推播）。
- 滿 `SELF_TEACHER_UNUSED_AFTER`（30 天）、而且通知後滿 `SELF_TEACHER_NOTICE`（7 天）仍沒有課程：改回學生。
- 0037 套用前就有的自行啟用帳號，第一次執行時先收到通知，從那時起仍有完整的 7 天。
- **有課程**：擁有或共同授課一門非範例課程，已封存、已刪除的都算；曾是共同授課教師、後來被移除的也算（教過，而且是別人請來的）。確認一次就永久不再檢查。
- 還是某門課的助教時（課程未刪除）不通知也不改，但不算有課程。
- 改回學生只改 `role`：資料都在、不登出，手上的範例課程仍可開啟與刪除。本人會收到通知，可以再次啟用，重新計算 30 天。

**資料**：`self_teachers`（8.3）。有一列表示「自行啟用、尚未證實」，證實就刪列，沒有列的教師不會被檢查。不放在 `users`，因為名單匯入依欄位位置新增 `users`。0037 以「最近一筆申請是 `approved`、`closed_via = 'self'` 的教師」填入，並排除之後已被確認的人：學校登入帶非學生身分（且未被管理員取消教師資格）、管理員曾把角色設為教師、地址符合學校教職員信箱規則。有疑問時不建立列，那個人就維持教師。套用 0037 到新版 Worker 上線之間由舊版處理的確認不會刪列，兩步應緊接著做（`npm run deploy` 即如此）。

**刪除那一列的地方**

| 來源 | 做法 |
|---|---|
| 學校登入帶教師身分（`schoolIdentity.ts`、`auth.ts` `applySchoolProfile`） | 已是教師的帳號也確認，條件與升為教師相同：學校啟用中、身分別在名單內、沒有被管理員取消過教師資格 |
| 校務名單列為授課教師（`ensureStaffAccount`） | 已是教師的帳號也確認；列為助教不算 |
| 學校教職員信箱規則 | `TEACHER_REVIEW="0"` 時，會被這條規則自動核准的申請直接視為已證實，不建立列 |
| 審核通過、管理員設定 `role`（任何值） | 同一個交易 |
| 課程實體刪除（`jobs/purgeCourses.ts`） | 刪除前先確認授課教師；課程可能在每日工作看到之前就建立又刪除 |
| 刪除帳號 | 一併刪除 |

**帳號合併**：任一方是已證實的教師，合併後就沒有列；保留的學生帳號只因另一方自行啟用才成為教師時，列移過來（保留 `since`；通知清空，因為通知在被併入帳號的收件匣）；保留的帳號原本是全域 `ta` 時不移，改回學生會連助教資格一起失去；兩方都是自行啟用時，保留自己的列。

**每日工作**（`jobs/selfTeacherExpiry.ts`，台北 07:00，分批，重複執行不會重複通知）。依序：

1. **結清**：已有課程、不再是教師或已刪除的帳號，刪列。
2. **取消通知**：停權、停用或正在當助教的帳號，清掉 `notified_at`。這段期間不改身分；結束後重新通知，再給 7 天。
3. **改回學生**：一個交易內先鎖住帳號，再重新檢查全部條件，然後改 `role`、刪列、寫稽核 `teacher.self_expired`（`actor_id` 為 NULL）與收件匣通知。任何一項失敗就都不發生。
4. **通知**：`notified_at` 與收件匣的通知在同一句寫入（`notifyWith`）。

**同時建立課程**：新課程以外鍵指向擁有者，所以進行中的建立會與帳號的鎖互相等待，改身分前一定看得到。剩下的空隙只有「請求已通過教師檢查、還沒寫入課程」的幾毫秒：課程仍會建立，課程權限來自 `course_members`，擁有者可照常使用，只有再開新課程時需要重新啟用教師身分。

**通知**：`self_teacher_expiring`、`self_teacher_expired`，連結與推播都開 `/me/profile`。紀錄 `self_teachers.expiry` 只有數量。下載我的資料多了 `self_teacher`（`{since, notified_at}` 或 `null`）。

**課程容量用完時的 `max_bytes`**：`POST /uploads` 回 413 時，`max_bytes` 是「本人在這門課的剩餘」與「課程的剩餘」中較小的一個；以前課程已滿時仍回本人的剩餘。上限本身不變。

**測試**：`api/test/jobs/selfTeacherExpiry.test.ts`、`api/test/db/selfTeachersBackfill.test.ts`、`api/test/routes/teacherApplications.test.ts`、`api/test/routes/schoolRegistry.test.ts`、`api/test/routes/uploads.test.ts`。

### 22.109 首次登入的歡迎頁、成為教師的雙重確認（2026-12-29；不需 migration）

設計見 `docs/superpowers/specs/2026-12-29-self-teacher-and-welcome-design.md`。取代 22.33 首次登入的「我是教師」對話框；與 22.33 不同時，以本節為準。實作：`app/lib/features/onboarding/welcome_page.dart`。

- **對象**不變：這次登入才建立、而且沒有申請過教師的學生帳號（`SignedIn.welcome`）。學校登入直接成為教師的新帳號、既有帳號、考試瀏覽器不顯示。
- 從首頁開啟全螢幕頁。首次登入帶著連結（加入課程、簽到）時照常開啟該頁，回到首頁才顯示；開啟期間收到的簽到連結蓋在上面。返回鍵與 Esc 回上一步，第一步無作用。
- **畫面**：每一步配一個用 App 自己的卡片組成的小場景（`welcome_scene.dart`），內容是範例，放在淡藍底上。手機與直向平板在上方；寬 700 以上的橫向視窗在左側，第三步的場景跟著所選身分改變。卡片依序滑入一次，減少動態效果時直接顯示。場景不報讀、不隨文字大小縮放；文字超過 1.4 倍或高度不足 540 時，上方的場景讓位給文字。手機與直向平板的第三步沒有上方場景，兩張身分卡片各有自己的小圖。
- **第一步**：UniCou 簡介。標題裡的「UniCou」用 logo 的手繪字形（`UniCouBrandText`），報讀時仍是一般文字。推播 3 秒內沒有初始化完成時，視為這台裝置沒有推播，不讓人等。
- **第二步：通知**。按「開啟通知」才跳系統詢問；「稍後再說」後，這次啟動不再自動詢問該帳號。裝置不支援推播或已允許時略過；系統已拒絕時只說明到哪裡開啟。歡迎頁結束前 `PushService` 不自動詢問，已允許的裝置照常註冊 token。其他帳號的自動詢問與以前相同。
- **第三步：學生或教師**。點卡片只是選取；學生按「開始使用」結束，不送出請求。
- **成為教師的雙重確認**（歡迎頁與帳號頁共用 `TeacherConsent`、`confirmBecomeTeacher`）：先看後果並勾選「我確實是教師」，再於對話框確認，之後才送出申請。後果包含 30 天沒有開課會改回學生（22.108）；`TEACHER_REVIEW` 改為 `"1"` 時這句話要一併修改，因為審核通過的教師不受此限。
- 推播或通知中心開啟 `/me/profile` 時重新讀取帳號，身分改變立即反映在畫面上。
- 示範站（22.79）用同一個頁面的 `WelcomePage.demo`：沒有登入的帳號、通知步驟與教師確認。

**測試**：`app/test/features/onboarding/welcome_page_test.dart`、`app/test/features/auth/teacher_application_test.dart`、`app/test/core/push/push_service_test.dart`。

### 22.110 寬螢幕的版面與捲動（2026-12-30；不需 migration）

只改 App。1200 dp 以下的頁面寬度上限不變（清單與詳情並排的起點見 §16.5，表單欄位的外框在所有寬度都相同）。與前面各節描述的寬度、按鈕位置不同時，以本節為準。

**寬度**（`app/lib/shared/ui/page_width.dart`）

- 頁面占滿導覽右邊的全部空間，不再有整體上限（原本 1440）。底色、標題列、分隔線與捲動區都到兩側邊緣；標題、分頁、按鈕與內容從同一個左邊距開始。
- 寬度限制只加在捲動區**裡面**（`PageInsets`、`PageColumn`、`UHeadBody.width`），種類只有 `PageWidth` 幾種：列表、紀錄與表格用滿；表單與詳情最寬 992（內容 960）並靠左；帳號設定亦同；只有文章（教師常見問題）與單一任務（登入、簽到、進入考試、投影遙控、一次一題）置中。
- 課程清單是卡片格，每張至少 420，依寬度決定一列幾張；首頁兩欄用滿寬度。list-detail 的清單在 360 之後取可用寬度的四分之一，最寬 480。`USegmented` 在桌面視窗最寬 720，靠左；表單裡與欄位同寬。
- 同頁切換的表格，座號與學生欄固定寬度（`UColumn.seatWidth`、`studentWidth`），切換分頁時不移動；欄名與儲存格對齊同一邊。

**表單欄位**（`app/lib/shared/ui/field.dart`、`form.dart`）

- 所有欄位（單行、多行、選單、日期時間、時長、搜尋與篩選）都是同一種外框：同樣的圓角、框線與內距，單行高度與按鈕相同；不再有底線樣式。標籤固定在框的上緣，說明、字數與錯誤和欄內文字對齊同一個左邊。停用時底色與頁面相同。
- 間距由 `UFormColumn` 決定：欄位之間 16，`UFormGroup`（有標題的一組）前後 24。表單裡的開關、`USegmented`、滑桿用同樣的標籤樣式與縮排（`UFormScope`、`UFieldFrame`）。
- 表單最後的按鈕靠右，順序與對話框相同：取消、次要、主要（`UFormActions`）。
- 上課時間的星期、開始與結束節次都有標籤，放得下時並排，否則上下排列。

**捲動**

- 主要捲動區到視窗右緣，用滑鼠的平台在可捲動時一直顯示捲軸，可以拖曳（`UScrollBehavior`）。
- 滾輪在頁面任何位置都有作用：兩側空白、標題列、按鈕列與導覽（`UPageWheel`，每個 `UPage` 都有）。指標下還能捲動的區域優先；兩欄時捲動指標所在的那一欄，該欄沒有可捲動的內容時捲動另一欄。對話框、面板與選單不會帶動後面的頁面。

**同一個動作只出現一次**：清單是空的時候，「新增」這類按鈕只在空白畫面中央，工具列不再重複（`PagedListView.emptyHead`）；工具列的搜尋、篩選與其他按鈕保留。匯出頁相反，按鈕留在所選種類與格式旁。list-detail 的清單是空的時候只顯示一欄，不再請人選擇（`ListDetail.nothingToPick`）。

**測試**：`app/test/demo/wide_pages_test.dart` 以 1920 寬打開示範模式的每一頁（投影畫面除外），檢查捲動區到右緣，並在左、右、標題列與導覽上轉滾輪；`app/test/shared/ui/page_wheel_test.dart`、`app/test/shared/ui/form_test.dart`、`app/test/features/one_action_test.dart`。

### 22.111 教師的課堂頁（2026-12-30；不需 migration）

設計見 `docs/superpowers/specs/2026-12-30-teacher-course-navigation-design.md`（第一步）。只重新編排教師的 `/courses/{cid}/live`：功能、路由、API 與學生畫面都不變，沒有另外的簡易模式。實作：`app/lib/features/live/class_page.dart`、`class_tools.dart`、`ready_questions.dart`、`quick_question.dart`、`just_stopped.dart`。

- **沒有題目開放作答時**，由上而下固定為：
  1. **進行中**：連線提示、點名卡、剛停止的題目、（同時開放多題時）題目選擇列、提問牆、課堂回饋。沒有的不顯示。
  2. **常用動作**：「快問快答」（本頁唯一的主要按鈕，最大）、「開始點名」、「抽籤」。寬視窗排成一列，「快問快答」的寬度是其他的兩倍；手機上「快問快答」獨佔一列，其他兩個在下一列。點名進行中不顯示「開始點名」。快問快答選題型時可開「匿名作答」（`POST /courses/{cid}/quick` 的 `anonymous`），每次預設關閉，開放後不能改（D-05）。
  3. **已備妥的題目**：前三題，標題右側的「查看全部」在原地展開所有題目與草稿。一題都沒有時是一行說明與「新增題目」。
  4. **其他課堂工具**：提問牆、課堂回饋、30 秒理解度調查、手機遙控投影、投影片提問（伺服器開啟時）。窄視窗是一行，列出工具名稱，按下開啟面板；寬視窗（內容寬 720 以上，隨字級放大）在題目右側列出名稱，按下後面板只顯示該工具。說明與開啟只在面板裡。已開啟的提問牆與課堂回饋不在面板裡重複；開啟後頁面捲回頂端。
- **開啟中的提問牆與課堂回饋**（`running_tools.dart`）：主畫面只顯示名稱與一個數字；提問牆是則數，課堂回饋是「不理解 n 人」（尚無回饋時為「0 人已回饋」）。
  - 窄視窗：兩者並排在「常用動作」上方，只開一個時佔整行，文字放不下時上下排列。課堂回饋以面板開啟，主畫面不移動；回饋關閉時面板自動關閉。
  - 寬視窗：不另外加列，工具留在右側原來的位置，標示「開啟中」；課堂回饋在該列下方展開，可在上課時持續查看。
  - 走勢線一次只畫一個選項每分鐘的比例，並寫出起點與目前的百分比；至少兩個分鐘有回饋時才顯示。面板預設為「不理解」，按下任一選項的列即改為該選項；投影畫面固定為「不理解」。沒有回饋的分鐘留空，不畫成 0%。
  - 題目作答畫面：同一組並排的列，寬視窗在兩欄上方並就地展開，窄視窗在題目之後並以面板開啟。
  - 投影、在新視窗投影、關閉與「清除並重新統計」在課堂回饋的面板；投影、在新視窗投影、關閉與重新開啟在提問牆頁。投影因此需按兩次。
  - 提問牆關閉但仍有提問時保留，標示「已結束」。封存的課程只能查看與投影。
- **30 秒理解度調查**進行中與結果自成一行，在上述工具之前，與課堂回饋是否開啟無關。
- 內容最寬 960。
- **點名卡**：剩餘時間、「已到／全班」（準時加遲到）、「投影點名碼」（使用點名碼時）與「前往點名」。
- **題目開放作答時**：手機與單欄視窗依序是點名卡、題目與作答、提問牆、課堂回饋；寬視窗把提問牆與課堂回饋放在題目上方，題目與作答名單左右並排。工具組多一個「其他課堂工具」（手機在「更多」裡），以面板列出上面第 2～4 項（與課堂頁自己的面板不同，那裡只有第 4 項）；控制台自己有抽籤時（它知道目前的題目）不重複列出，互評則照列。題目載入失敗或不支援時也有這個按鈕。從面板開始任何一項都會先關閉面板；課程封存時面板自動關閉。
- **停止作答後**回到課堂頁（以前回題目列表），剛停止的題目留一列：結算中、結算失敗（附重試）或已結束，並可「看結果」；下一題開放時消失。其他教師停止時，控制台留在該題。考試只結束班級時段、仍有學生延長作答時，回到該考試的控制台。同儕互評停止後留在自己的控制台看排名，與以前相同。
- **捲動**：任何寬度都是整頁一起捲動，課程分頁以下沒有固定的區塊，左右兩欄也不各自捲動。例外有兩個：手機的「停止作答／更多」列固定在畫面底部；寬視窗與互評的停止按鈕捲出頂端後，底部出現一行作答人數與「停止作答」（`stop_bar.dart`），捲回後消失。
- **連按**：開啟提問牆、課堂回饋或 30 秒理解度調查後頁面會捲回頂端，其後半秒不接受點按，避免連按兩下時開放了移到手指下的題目。
- **按鈕位置**：題目各列的按鈕在文字右側；放不下時（例如手機上的英文）移到文字下方。
- **點名分頁**：「排程點名」與「出缺席統計」一直顯示；點名進行中可切換「進行中／過去紀錄」。
- **封存的課程**不顯示任何會開始新活動的按鈕，題目仍可查看。
- **名稱**：「可開放作答的題目」改為「已備妥的題目」，「即時控制台」按鈕改為「作答畫面」。

**測試**：`app/test/features/live/class_page_test.dart`、`class_page_layout_test.dart`、`app/test/features/attendance/console_test.dart`。

### 22.112 教師的課程導覽：五組（2026-12-30；不需 migration）

設計見 `docs/superpowers/specs/2026-12-30-teacher-course-navigation-design.md`（第二步）。教師與助教的九個分頁改為五組，手機、平板與電腦相同；功能、分支、網址、API 與學生畫面都不變。實作：`app/lib/features/courses/course_groups.dart`（分組）、`course_shell.dart`（繪製）、`app/lib/core/layout/section_strip.dart`（組內頁面列）、`course_hub_page.dart`（清單）。

| 組 | 組內頁面 | 按下時開啟 |
|---|---|---|
| 上課 | 課堂互動 `live`、點名 `attendance` | 課堂互動 |
| 評量 | 作業 `assignments`、題庫 `activities` | 作業 |
| 公告 | 公告 `announcements`、討論 `discussions` | 公告 |
| 學生與成績 | 附說明的清單（教師的 `hub`） | 清單 |
| 設定 | 無 | 設定 `settings` |

- **按下一組**一律開啟上表的頁面，不記住上次停在哪一頁。前三組的頁面列在導覽之下、頁面之上：圖示加名稱，選中者有淺色底，沒有底線也沒有外框，不會與頁面裡的分段按鈕混淆。
- **學生與成績**分成兩段，寬視窗並排：「學生」有學生名單（`roster`）、分組（`roster/groups`）、出缺席統計（`stats/attendance`）、學習預警（`stats/alerts`）；「成績與統計」有平時成績（`stats?view=grades`）、作答統計（`stats`）、匯出（`stats/exports`），各有一行說明。出缺席統計頁有「點名紀錄」，前往各次點名查看與更正。從任何寬度進入後，標題是該頁名稱，返回鍵與系統返回都回到清單。
- **題庫**：頁面上方切換「題目」與「考卷」，各有自己的新增按鈕。考卷以 `kind=exam` 讀取；「題目」由 App 略過考卷，不需 API 變更。
- **平時成績的網址**：在統計頁切到或離開「平時成績」時網址跟著改，重新整理後留在同一個檢視。其他檢視共用 `stats`。
- **數字與圓點**：組的數字是組內頁面的合計，頁面列各自顯示；開啟「公告」不會把討論標為已讀，開啟「討論」才會。「學生與成績」顯示即將到期的邀請數，清單的「學生名單」也有（封存的課程沒有）。點名或題目進行中而教師在其他組時，「上課」有圓點；考試不算。
- **名稱**：組名用涵蓋內容的一個詞；「學生與成績」例外，因為只寫「學生」時，教師會到「評量」找成績。教師的「即時」改為「課堂互動」（學生仍為「即時」），「名單」改為「學生名單」，課程的「統計」改為「作答統計」。提到位置的說明文字（新手引導、常見問題、遙控、作業成績提示）一併更新。

**測試**：`app/test/features/courses/course_groups_test.dart`、`course_hub_test.dart`、`course_badges_test.dart`、`invite_reminder_test.dart`、`app/test/features/stats/stats_test.dart`。

### 22.113 復原誤刪：刪除後的「復原」與「最近刪除」（migration 0042_deleted_list.sql）

- **刪除後**：App 刪除題目、作業、點名單、點名排程、資料夾、公告、討論主題與回覆後，訊息帶「復原」，呼叫既有的 `POST …/restore`，清單不必重新載入。
- **最近刪除**：課程設定 › 最近刪除（教職員；封存的課程不顯示）。`GET /courses/{cid}/deleted` 一句 `UNION ALL`（部分索引 `ix_*_deleted`）列出 30 天內可還原的項目：`{kind, id, parent_id, title, deleted_at, expires_at, deleted_by}`，cursor 分頁。`deleted_by` 取自稽核紀錄，沒有記錄（資料夾）為 null。排程取消的點名單併入排程、開放時間已過的未開放點名單、主題已刪除的回覆不列。
- **還原回來的與沒回來的**：同各還原路由（9.2）。作業與題目的成績回來、通知不重發；原本排定開放的題目回到 `ready`；公告的附件與已讀紀錄不回來；資料夾不存在的題目列在未分類。
- **測試**：`api/test/routes/deletedList.test.ts`、`app/test/features/deleted/deleted_test.dart`。

### 22.114 教師邀請連結（migration 0043_teacher_invites.sql）

- **誰能做**：能決定該校教師的人（平台管理員，或有 `unicou.school.teaching` 的校方管理者，僅本校）。一般教師不能。後台「教師審核」頁選定學校後有「邀請連結」。
- **連結**：`<site>/teacher-invite?key=<token>`。權杖 256 位元隨機值，資料庫只存 SHA-256，所以只在建立時顯示一次。綁一所學校，`TEACHER_INVITE_TTL` 30 天後過期，可多人使用（清單顯示用過的人數），可隨時結束；每校同時最多 `TEACHER_INVITE_MAX` 20 個有效連結。
- **開啟**：未登入先登入（`/login?from=`）。`POST /me/teacher-invite/open` 回學校，App 顯示「受邀」與「送出申請」；申請走既有的 `POST /me/teacher-application`，帶 `invite`，`school_id` 必須是邀請的學校（否則 400），送出時再驗一次連結。
- **不授予身分**：受邀申請記 `teacher_applications.invite_id`，一律待審，`TEACHER_REVIEW="0"` 時也一樣；只有學校自己的教職員信箱網域規則（22.42）仍照舊直接核准。不帶連結的自行啟用（22.108）不受影響。
- **拒絕**：不存在、已結束、已過期是同一個回答 404 `users.errTeacherInviteInvalid`；校園帳號綁定在別校 409 `users.errTeacherInviteOtherSchool`；已是教師 409 `users.errAlreadyTeacher`；全域 ta／admin 403。
- **審核**：`GET /admin/teacher-applications` 每筆多 `invite {id, created_at, created_by {id, display_name} | null} | null`，`invited=true` 只列受邀的；核准與退回同 22.33。
- **稽核**：`teacher_invite.create`／`.end`（記學校，校方稽核看得到）；`teacher_application.submit` 的 `details.invite_id`。
- **資料**：`teacher_invites(id, school_id, token_hash, created_by, created_at, expires_at, ended_at)`；刪除學校時連同刪除，申請的 `invite_id` 設 NULL。下載我的資料的申請多 `invited`。
- **測試**：`api/test/routes/teacherInvites.test.ts`、授權矩陣；App `test/features/auth/teacher_invite_test.dart`。

### 22.115 訪客即時加入（P2-16；2026-12-31；migration 0045_guest_follow.sql）

- **老師的開關**：上課畫面「作答」組的「開放訪客作答」，預設關。只出現在進行中的 `question`／`quick`、個人作答、單選／多選／文字且沒有任何圖片的題目（訪客不能下載檔案）；考卷、作業、點名、同儕互評、題組、小組題都沒有。已開啟時一直顯示，可隨時關閉。匿名題照常可開（沒有任何現行規則限制）。
- **老師看到的**：開啟後，上課畫面顯示代碼、網址 `<site>/guest`、訪客人數（與班上人數分開）、複製連結與全螢幕代碼＋QR；投影畫面底部顯示 QR、網址與代碼。投影不顯示暱稱與訪客人數；暱稱只在現行「顯示姓名」規則下出現。人數每 15 秒與有人作答時重讀 `GET /activities/{aid}/public`。
- **訪客頁** `/guest?code=`（免登入；登入中也可開；App 內掃描可開，系統相機掃到仍開瀏覽器，不列入 App Links）：代碼＋暱稱（選填）→ 題目 → 「答案已送出」→ 公布後顯示對錯與票數。下一題不用再輸入代碼（`GET /public/next`，用原暱稱加入）。老師關閉訪客作答或題目尚未開放時顯示等待。
- **即時與請求數**：題目的變化走訪客 WebSocket（收到通知才重讀，至多每 3 秒一次）。只有在「沒有可做的事」（已送出且不能改、已公布、已結束、等待中）時才輪詢 `/public/next`，前 2 分鐘每 10 秒、到第 5 分鐘每 20 秒、之後每 30 秒（±20%），等滿 1 小時停止；頁面在背景時停止；socket 連不上時同一節奏重讀題目。
  - Free plan 估算，60 位訪客 10 分鐘：加入、讀題、票證、WebSocket 各 1 次（240）＋作答與重讀（120）＋公布／結束通知重讀（約 120）＋輪詢最壞情況整段都在等（每人 12＋9＋10＝31 次，1,860），**合計約 2,400 個 Worker 請求**（每日額度 100,000 的 2.4%）。`/public/next` 一次一個 SQL 查詢（`guests.token_hash` 唯一索引、`ix_act_public_open`）。每多一題、每人多約 4 次。
- **認領**：裝置保存加入時拿到的 `guest_token`（最多 50 個，7 天）。在訪客頁按「登入以保留作答」後，登入完成自動 `POST /me/guest-claims`；其他情況登入後在首頁或訪客頁先詢問（共用裝置不會自動併給下一個人），「不是我的」只清掉本機紀錄。只憑權杖認領，不比對姓名或暱稱。該題帳號已有作答時保留帳號的；兩個訪客權杖答同一題時保留先送出的。題目仍在進行或結算中回 `pending`，之後再併；該課教職員不搬。整批一個交易。
- **不計分**：以訪客身分給出的作答，不論是否已認領，都不計入任何班級或個人的統計、成績、預警、學習分析與成績匯出（否則成員可用多個訪客試出正解後只認領答對的那個）。`responses.from_guest`（migration 0045）在轉存時對訪客設 1，認領時保持 1；認領後仍是本人的作答：本人的紀錄與資料匯出、該題的即時與結算結果、老師的作答名單與該題作答匯出照常看得到。標記一旦有就保留：老師重開題目、進入第二輪投票或本人改答，同一輪都不改計分；重置後的新一輪沒有標記，照常計分。
  - 不計：成績簿與正答率（含該成分是否成立）、學生／資料夾／個人統計、預警與警示、課堂報告與前後測、錯題熱點與迷思、信心校準、理由彙整、單題學習分析、題目分析。
  - 照常顯示：單題回顧頁、作答名單、單題作答匯出、本人的錯題複習與資料下載。考卷相關查詢不涉及訪客。
- **人數**：開放訪客期間（或作答人數已超過名單時），上課、投影與遙控畫面只顯示「已作答 N 人」，不寫「/ 名單人數」。
- 老師在「訪客認領的同一瞬間」重開題目時，即時狀態可能沒讀到該筆認領（已接受的邊界情況）。
- **刪除**：未認領的訪客在加入 7 天後由每日清理刪除，連同作答與交卷紀錄，題目的人數跟著減少（進行中的題目等結束）。因此超過 7 天的題目結果不再包含未認領訪客的答案。
- **防濫用**：
  - `PUBLIC_CODE_FAIL_LIMIT` 20 → 100／10 分鐘／IP：300 人講堂共用一個位址、手打代碼會錯幾十次；猜中 31^6 種代碼仍需數百萬次。
  - `PUBLIC_GUESTS_PER_MINUTE` 60 → 300／題：整個講堂在同一分鐘掃碼或跟到下一題。`PUBLIC_GUESTS_PER_ACTIVITY` 維持 500，`PUBLIC_JOIN_LIMIT` 維持每 IP 300／分。
  - 剩下的風險：知道代碼的人仍可用程式灌滿一題（最多 500 個假訪客，約 2 分鐘）。上限擋不住這件事；老師可關閉開關或重置題目，這些答案不進任何成績。目前不加 Turnstile，實際發生再評估。
  - 暱稱拒絕控制與不可見字元。訪客權杖只能用於 `/public/*`，且只綁一題；`/public/next` 只給同一課程目前開放訪客的題目。公開路由不讀 cookie，權杖放在標頭，跨站只放行 `APP_ORIGINS`。
- **測試**：`api/test/routes/publicPlay.test.ts`、`api/test/jobs/cleanupSteps.test.ts`、授權矩陣；App `test/features/guest/`。

### 22.116 校務資料匯入：暫存、檢查、逐課套用（migration 0046_school_import.sql）

設計見 `docs/superpowers/specs/2026-12-31-school-import-design.md`。本節是第一步（只有後端）；後台頁面見 §22.117，學校 API 來源與上課時間是之後的步驟。每日排程不變。

- **資料**：`import_runs`、`import_rows`、`import_courses`、`import_sources`、`school_terms`。`import_sources` 目前是空的：現行設定仍讀寫 `school_roster_sources`，等改用新表的那一版由它的 migration 複製，才不會複製到過期的資料；`school_terms` 的編輯介面與課程學期日期見 §22.117。
- **對應模組** `api/src/lib/importMapping.ts`：純函式、沒有任何 import，瀏覽器可直接引用同一份。固定的轉換清單；路徑段 `__proto__`、`prototype`、`constructor` 拒絕；設定的上限在 `MAPPING_LIMITS`，zod 版在 `schemas/imports.ts`。
- **流程**：`collecting → checking → ready｜held → applying → done`，另有 `cancelled`、`failed`。每校同時只有一筆未完成的匯入（部分唯一索引）。`collecting`／`ready`／`held` 24 小時沒有動作即失效（每日清理取消；建立下一筆與套用時也即時判斷）。只有開始者能傳列與要求檢查；開始套用後不能取消。
- **檢查**：單一交易、約 40 道固定的語句（連同 BEGIN、COMMIT 共 41 道），與資料量無關；用暫存表比對，只讀正式資料表、只鎖自己的 `import_runs` 列。規則與錯誤代碼與 `previewCourse` 相同，`test/services/importCheck.test.ts` 以同一批資料比對兩邊。交易內關閉 JIT。一列資料都不改變的課程標為 `unchanged`，套用時不碰；本學期有而檔案沒有的課程只回報（`missing`）。
- **安全閘**（`held`）：檔案沒有任何列、缺少本學期的課程、任一課（匯入學生 10 人以上）移除超過 20%、全校移除超過 10%。被攔下的匯入要由人勾選接受（`accept_held`）才套用。常數在 `lib/policy.ts`（`SCHOOL_IMPORT_*`）。
- **套用**：Durable Object `ImportRunner`（每筆一個），alarm 一次做一門課，租約與重試次數記在匯入列上（重試間隔遞增，5 次後 `failed`）。每課經現行的 `syncCourse`。套用當下的名單與檢查時不同時，以當下為準，但**只移除預覽列出的人**；其餘改回報 `schools.validation.rosterRemovalHeld`。步驟中斷後重做不會重複加入；中斷前已完成的加入可能不計入該課的結果數字。
- **權限**：`unicou.school.import`；他校的匯入 404。只有本校網域可指定教師；平台管理員檢查的匯入（不受網域限制）只能由平台管理員套用。
- **保存**：暫存列在匯入結束 14 天後刪除；本人刪除帳號時立即清空；刪除學校時整批刪除；清除課程時一併刪除該課的匯入結果列。
- **測試**：`test/routes/admin.imports.test.ts`、`test/services/importCheck.test.ts`、`test/lib/importMapping.test.ts`、`test/perf/imports.test.ts`、授權矩陣。

### 22.117 校務資料匯入：後台介面與學期（migration 0047_import_problems.sql）

設計第二步。「校務系統串接」分為三個分頁：**匯入**與**學期**需要 `unicou.school.import`，**來源**需要 `unicou.school.sources`（目前是原有的登入設定與校務 API 表單，第三步再改寫）。

- **讀檔在瀏覽器**：CSV（UTF-8、含 BOM、Big5）與 XLSX（多工作表）。解析在 Web Worker（60,000 列的 XLSX 約需 1.4 秒）。XLSX 不加新相依套件：ZIP 用瀏覽器的 `DecompressionStream`，工作表沿用 Worker 端的 `api/src/lib/xlsxSheet.ts`（由 `xlsxRead.ts` 拆出、沒有任何 import）。公式只取檔案裡存的值；日期顯示為 `YYYY-MM-DD`，補零格式的學號保留前導零。拒收：巨集、外部連結（儲存格裡可點的超連結除外）、`.xls` 與加密檔、解開超過 200 MB（解壓時實際計數）、超過 30 MB、超過 100,000 列。
- **欄位對應**：先認已知的中英文欄名；必填欄（課號、課名、身分、Email）沒有對到時按鈕停用並指出哪幾欄。轉換走 `lib/importMapping.ts`；身分詞、代碼、學號、Email 的全形字轉半形，姓名與課名照原樣。無法送出的列在上傳前列出行號（這些列上的學生會視為不在名單上）。
- **上傳**：每次至多 500 列（且不超過 240 KB）、同時兩個請求；斷線與 5xx 遞增重試，429 依 `Retry-After` 等待，離線時等網路恢復。失敗後「繼續上傳」只送沒到的部分。列上傳完之前離開頁面會先警告；之後可關閉。
- **匯入列表與單筆頁**（`settings/school-integration/detail?id=`）：四個數字、課程逐一展開看人員、問題 CSV（含公式防護）、套用（列出人數並確認；被攔下的要先勾選）、取消、套用進度。輪詢 2 秒起、沒有變化時放慢到 15 秒，頁面隱藏時停止。列表同時列出改版前的同步紀錄。
- **總覽**：最近一筆匯入是 `held`（未失效）或 `failed`（14 天內）時顯示一行與連結（`GET /admin/overview` 的 `import_run`，併在原本的語句裡）。
- **學期**：`GET／POST /admin/schools/{id}/terms`、`PUT …/terms/{code}`（`import`；寫入需近期登入）。起訖日不可顛倒、不可與他學期重疊、代碼不重複，每校上限 100；寫入時鎖住學校列，兩人同時新增重疊的學期只有一筆成功。稽核 `school.term_add`、`school.term_update`。匯入（與學校 API）建立的課程以該學期的起訖日為學期日期，沒有設定時照舊由代碼推算。學期沒有刪除；改代碼不會改已建立課程的對應鍵。
- **問題匯出**：`GET …/imports/{runId}/problems?part=courses|people`，每頁 500；`import_rows` 的部分索引供它查詢。
- **移除**：`POST /admin/schools/{id}/roster-sync` 與舊的上傳畫面。
- **測試**：`test/routes/admin.terms.test.ts`、`test/perf/imports.test.ts`；後台 `test/importFile.test.ts`、`test/importUpload.test.ts`、`test/importPages.test.ts`。
