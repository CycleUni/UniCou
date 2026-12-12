# UniCou

UniCou 的 monorepo：後端 API、Flutter App、管理後台與設計文件放在同一個 repo，一個 PR 就能同時修改後端與前端。

| 目錄 | 內容 | 技術 | 網址 |
| --- | --- | --- | --- |
| [`api/`](api) | 後端 API，以及整個站的 Worker 設定（`api/wrangler.jsonc`） | Hono on Cloudflare Workers（D1、KV、R2、Durable Objects…） | `/api/*` |
| [`app/`](app) | 前端 App（iOS、Android、Web） | Flutter | `/`（Static Assets） |
| [`admin/`](admin) | 管理後台 | Astro 靜態站 | `/admin/`（Static Assets） |
| [`docs/`](docs) | 功能清單、SDD、開發計劃、管理後台設計、上線 runbook | Markdown | — |

各目錄仍是獨立專案（自己的 `package.json`／`pubspec.yaml` 與 README），指令都在該目錄下執行。

## 架構（與 UniBooks 相同）

整個站是**一個 Worker**（`unicou`）：App 與管理後台的建置檔放在 Worker 的 Static Assets（`build/site`，由 `scripts/build-site.sh` 產生），只有 `run_worker_first` 的 `/api/*` 會執行 Hono；其餘請求直接回靜態檔，不經 Worker、不計 Worker 請求費。App、管理後台與 API 同一個 origin，所以不需要 CORS。

| | UniBooks | UniCou |
| --- | --- | --- |
| Worker | 一個，前端是 Static Assets，`/api/*` 跑程式 | 同 |
| 設定 | 一份 `wrangler.jsonc`（就是正式環境），本機以 `.dev.vars` 覆寫 | 同（`api/wrangler.jsonc`） |
| 前端設定來源 | `client/scripts/set-env.js` 讀 `wrangler.jsonc` 的 vars | `app/tool/defines.dart` 讀 `wrangler.jsonc` 的 vars |
| 部署 | 本機 `npm run deploy`／`deploy:first` | 同（在 `api/`） |
| CI | 只做檢查，加一次整站 `wrangler deploy --dry-run` | 同（`.github/workflows/ci.yml`） |
| 資源 | 依名稱自動建立，設定裡沒有 ID | 同 |

刻意不同的地方：

- **命名前綴**：binding 一律 `UNICOU_*`（`env.UNICOU_DB`、`env.UNICOU_R2_FILES`…），資源一律 `unicou-*`（Analytics Engine 資料集 `unicou_*`），與同一個 Cloudflare 帳號裡的 UniBooks 分開。`api/test/security/launch.test.ts` 會檢查。
- **前端組成**：Flutter（含原生手機 App）加 Astro 管理後台，而不是單一 Angular。
- **錯誤碼合約**：見下方。
- **資料庫**：和 UniBooks 一樣只跑 D1，不同時支援 Postgres，但 SQLite 專有寫法集中在 `api/src/lib/sql.ts`（lint 會擋其他地方直接寫），何時與如何轉移到 Hyperdrive + Postgres 見 [`docs/database.md`](docs/database.md)。

## 開發

需要 Node 22.18 以上；App 需要 Flutter 3.50.0（與 CI 相同）。

```bash
cd api && npm ci && npm run check        # lint、typecheck、format、測試
cd admin && npm ci && npm run check      # astro check + build
cd app && flutter pub get && flutter analyze && flutter test --exclude-tags golden
```

本機整站（一個 port，`http://localhost:8787` 的 `/`、`/admin/`、`/api/v1`）：

```bash
cd api && npm start
```

第一次另外在 `api/` 執行 `node scripts/seed-local.mjs` 建立本機測試帳號（帳號清單見 [`api/README.md`](api/README.md)）。`npm run dev`（`npm start` 也會呼叫）第一次會自動建立 `api/.dev.vars`，每次啟動前套用本機 D1 migration。

`npm start` 提供的是建置好的前端，沒有熱重載。改前端時用各自的開發伺服器：`api/` 執行 `npm run dev`（API 在 8787），再依 [`admin/README.md`](admin/README.md)（`astro dev`，4321）或 [`app/README.md`](app/README.md)（`flutter run`，8080）啟動。只有這兩個開發 port 是跨 origin，所以本機 `.dev.vars` 的 `APP_ORIGINS` 為它們開 CORS。

## App 的 API 網址與建置設定

App 沒有自己的設定檔。`app/tool/defines.dart` 從 `api/wrangler.jsonc` 的 vars 讀公開值（本機建置再疊上 `api/.dev.vars`），寫成 `build/dart-defines.json`，再交給 `flutter --dart-define-from-file`：

| 建置 | `API_BASE`（App 呼叫的 API） | 來源 |
| --- | --- | --- |
| Web（本機或正式） | 空字串＝同源 | 固定；App 由同一個 Worker 提供，而且 Worker 會同時在 workers.dev 與正式網域服務，寫死網址會讓其中一邊壞掉（正式網域是 `unicou.app`，網站與 API 同一個 origin） |
| 原生 App，本機 | `http://localhost:8787` | `api/.dev.vars` 的 `SITE_ORIGIN` |
| 原生 App，正式 | `SITE_ORIGIN` | `api/wrangler.jsonc` 的 `SITE_ORIGIN`（`https://unicou.app`）；空著時正式建置會直接報錯 |

`TURNSTILE_SITE_KEY` 也從同一處讀，與 Worker 用同一個值。

**為什麼原生 App 要 `SITE_ORIGIN`，而不是 `APP_ORIGINS`**：手機 App 沒有「頁面的 origin」可以推得 API 位址，必須在建置時知道伺服器網址，這就是 `SITE_ORIGIN`（UniBooks 也有同名的 var）。`APP_ORIGINS` 是瀏覽器跨 origin 的 CORS 白名單，原生 App 不送 `Origin`、用 Bearer token 登入，用不到它；部署環境裡它一律是空的。Worker 本身不讀 `SITE_ORIGIN`，它的 origin 取自每個請求（Origin 檢查、信件連結都是）。

```bash
cd app
dart run tool/defines.dart && flutter run --dart-define-from-file=build/dart-defines.json   # 本機開發
dart run tool/defines.dart --production && flutter build appbundle --dart-define-from-file=build/dart-defines.json   # 原生正式版（iOS 用 flutter build ipa）
```

Web 建置不用自己跑：`scripts/build-site.sh local|production`（`npm start`／`npm run deploy` 會呼叫）會用 `--web` 產生同源設定。

## 錯誤碼合約

後端的 `api/error-codes.json` 由 `api/` 的 `npm run error-codes` 產生並提交，是前後端共用的合約：

- `api` CI 檢查它與程式碼一致（`npm run error-codes:check`）。
- `app` CI 直接讀這個檔案，任何錯誤碼缺翻譯就失敗，所以後端新增錯誤碼的同一個 PR 就要補上 App 的翻譯。
- `admin` 以 `admin/src/lib/errors.ts` 對照中文訊息，未知代碼會直接顯示代碼。

## CI 與部署

`.github/workflows/ci.yml` 在每次 push `main` 與 PR 時只做檢查：`api`（lint、typecheck、format、測試、錯誤碼、actionlint）、`app`（format、analyze、測試、錯誤碼翻譯；macOS 跑 golden）、`admin`（astro check、build）、`bundle`（建置整站並 `wrangler deploy --dry-run`）。

部署在本機執行（在 `api/`）：

```bash
npm run deploy:first   # 第一次：建置整站 → deploy（依名稱建立 D1／KV／R2／Queue）→ D1 migration
npm run deploy         # 之後：建置整站 → D1 migration → deploy
```

避開上課時間部署：部署時 Durable Object 最多等 5 分鐘、進入休眠後才換新程式碼，但上課中通常等不到休眠，會重置一次，學生的即時連線會斷線後自動重連（資料不會遺失，見下方）。

## Cloudflare 設定（`api/wrangler.jsonc`）

- **一份設定**：就是正式環境（Worker `unicou`）。本機 `wrangler dev` 用同一份，再以 `api/.dev.vars` 覆寫 vars（從 `.dev.vars.example` 自動複製）。
- **網址**：
  - Worker 不設定任何網址，origin 取自請求。
  - 網域只由 `routes`（Custom Domain）決定：`{ "pattern": "unicou.app", "custom_domain": true }`，網站與 API 都在 `https://unicou.app`（`unicou.app` 要先在同一個 Cloudflare 帳號，部署時自動建立 DNS 與憑證）。`workers.dev` 位址保留作備援。
  - `SITE_ORIGIN` 只給原生 App 建置用（見上方）。
- **資源依名稱自動建立**：設定裡沒有 D1／KV ID，`npm run deploy:first` 時建立。

### 上線前要填的值

| 值 | 位置 | 現況 |
| --- | --- | --- |
| `SITE_ORIGIN` | `api/wrangler.jsonc` vars | `https://unicou.app`（已填） |
| `TURNSTILE_SITE_KEY` | `api/wrangler.jsonc` vars | `TODO_` |
| Custom Domain | `api/wrangler.jsonc` `routes` | `unicou.app`（已填；部署前網域必須在此帳號） |
| Worker secrets | `npx wrangler secret put <NAME>` | `SECRET_KEY`、`TURNSTILE_SECRET`、`FCM_SERVICE_ACCOUNT`、`SENTRY_DSN`；選填 `CF_ANALYTICS_TOKEN`（後台活躍使用者統計） |
| Google 登入 | `api/wrangler.jsonc` vars | `GOOGLE_CLIENT_ID`（Web client id，公開值）、`GOOGLE_IOS_CLIENT_ID`（iOS）；空著＝不顯示 Google 按鈕 |
| 統計與分析 | `api/wrangler.jsonc` vars | `CF_ACCOUNT_ID`（讀 Analytics Engine）；`GA_MEASUREMENT_ID`、`CLARITY_PROJECT_ID`（Web App 的 GA4／Clarity）；空著＝關閉 |

完整的上線檢查見 [`docs/runbook-launch.md`](docs/runbook-launch.md)。

## Google 登入與分析（參照 UniBooks）

- **Google 登入**：`POST /api/v1/auth/google` 收 Google ID token，後端用 Google 公開金鑰驗證簽章、issuer、audience（`GOOGLE_CLIENT_ID`）與期限（`api/src/services/accounts/google.ts`，與 UniBooks 相同做法）。只接受已驗證的 Google Email；已連結的帳號依 Google `sub` 登入，否則依 Email 找帳號並連結；從未啟用的帳號（教師邀請的待啟用帳號，14 天內有效）會被認領（連結、啟用並移除他人可能設的密碼）；沒有帳號就建立學生帳號（沒有密碼）。目前不寄任何 Email：沒有自行註冊、啟用連結與忘記密碼（SDD §6.7、§14.1）。一個帳號只連結一個 Google 帳號（`user_identities`，SDD §22.15）。管理後台送 `create_account: false`，只登入既有帳號。Web App 與後台用 Google Identity Services 的按鈕，iOS／Android 用 `google_sign_in`。`GOOGLE_CLIENT_ID` 空著時按鈕不顯示、端點回 503。
- **後台統計**：`/admin/` 的「統計」頁，見 [`docs/04-admin.md`](docs/04-admin.md) §4.4。活躍使用者寫進 Analytics Engine（`unicou_activity`），讀取需要 `CF_ACCOUNT_ID` 與 `CF_ANALYTICS_TOKEN`。
- **網站分析**：Web App 設了 `GA_MEASUREMENT_ID` 或 `CLARITY_PROJECT_ID` 才載入 GA4／Clarity（`app/web/analytics.js`），並自動放寬 CSP；路徑先去掉 query、`#token=` 與 id 才送出。事件：`login`、`sign_up`、`join_course`、`check_in`、`submit_answer`、`submit_assignment`。原生 App 不送。

## Durable Object 重啟與資料

即時互動（作答、簽到）每門課一個 Durable Object。依 Cloudflare 文件，DO 重啟時只會失去記憶體，儲存與 alarm 會保留；UniCou 的設計因此不會遺失已回覆成功的資料：

- 作答與簽到先在 `transactionSync` 寫進 DO 的 SQLite 才回覆；Cloudflare 的輸出閘門保證寫入確認前不會送出回應，寫入失敗就改回錯誤。客戶端以 Idempotency-Key 重試，不會重複計算。
- 恢復所需的狀態都在 DO 儲存裡，不用 `setTimeout`。
- alarm 出錯時自己以退避重排（平台只重試 6 次）；每分鐘的排程掃描是最後一道保險。寫回 D1 可重做，重啟測試在每一步後強制重啟仍會收斂。
- 推播由 Worker 送出，每個收件人有去重鍵，DO 重置不會重複發送。
- 重置會讓即時連線斷一次（部署或 Cloudflare 系統更新），App 會自動重連並續傳。

壓力測試（300 人同時作答、簽到、結算）在 `api/loadtest/`，上線前、還沒有真實使用者時對正式環境跑一次，步驟見 runbook。

## 授權

原始碼公開僅供檢視、學習與非商業的個人研究，採用 [PolyForm Strict License 1.0.0](LICENSE)。
未經授權，不得散布、修改後發布、公開架設或商業使用。這是 source-available 授權，不是開源授權。

## 歷史

本 repo 由 `UniCou-API`、`UniCou-App`、`UniCou-Admin` 合併而成，三者的完整 commit 歷史都保留在各自目錄下（`git log -- api/` 等）。
