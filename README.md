# UniCou

UniCou 的 monorepo：後端 API、Flutter App、管理後台與設計文件放在同一個 repo，一個 PR 就能同時修改後端與前端。

| 目錄 | 內容 | 技術 | 網址 |
| --- | --- | --- | --- |
| [`api/`](api) | 後端 API，以及整個站的 Worker 設定（`api/wrangler.jsonc`） | Hono on Cloudflare Workers（Neon Postgres＋Hyperdrive、KV、R2、Durable Objects…） | `/api/*` |
| [`app/`](app) | 前端 App（iOS、Android、Web） | Flutter | `/`（Static Assets） |
| [`admin/`](admin) | 管理後台 | Astro 靜態站 | `/admin/`（Static Assets） |
| [`site/`](site) | 公開的服務狀態頁，以及題目匯入範本等靜態檔 | Astro 靜態站 | `/status/`、`/templates/`（Static Assets） |
| [`mcp-server/`](mcp-server) | MCP server：讓學生、教師、管理員用自己的 AI 工具讀取 UniCou（由 `api/` 的 Worker 載入，設計見 [`docs/11-mcp-server.md`](docs/11-mcp-server.md)） | Hono on Cloudflare Workers、OAuth 2.1 | `/mcp` |
| [`docs/`](docs) | 功能清單、SDD、管理後台設計、上線 runbook、待辦清單（[`docs/backlog.md`](docs/backlog.md)） | Markdown | — |

各目錄仍是獨立專案（自己的 `package.json`／`pubspec.yaml` 與 README），指令都在該目錄下執行。

## 平台特色與功能

UniCou 是為大學課堂設計的即時互動與正式計分平台：簽到、提問、作答、正式考試、作業與成績匯出在同一門課程內完成，減少教師在多個工具之間搬移名單與分數。登入以 Google、Apple 或學校帳號為主，首次登入即建立帳號；正式環境設定為 CycleUni 統一帳號（UniAuth，`AUTH_BACKEND="uniauth"`）。

> 狀態：主要功能模組已開發完成，公開服務部署進度見 `docs/runbook-launch.md`。

### 教師端功能

#### 課程與名單

- 建立、編輯與封存課程；主授教師、共同教師與助教三級權限，只有主授教師可刪課與移除其他教師。
- 加課碼加入：教師可檢視、重設或停用加課碼，學生輸入加課碼加入課程。
- 名單匯入：CSV 範本匯入、由校務系統複製兩欄貼上、只有學號時自動補學校網域，匯入前可預覽確認；匯入名單先建立待啟用帳號，學生登入後認領。
- 名單維護：單筆加入、檢視修課名單、退選移除與座號排序；成績與點名表依座號排列。
- 分組：手動勾選、輸入組數亂數自動分組，或在名單檔帶入組別欄預先分組。
- 章節分類題目，並可從同校其他課程複製題目（含附圖與詳解檔）。

#### 點名簽到

- 人工點名與快速簽到：教師逐一點名，或設定準時／遲到時窗，讓學生一鍵「我到了」，教師端即時更新。
- 動態點名碼：每張點名單可要求輸入動態碼才可簽到；另有 QR 投影簽到頁供學生掃碼進入。
- GPS 簽到：學生授權定位後由伺服器以距離判定，超出教室範圍標示為疑似場外，由教師人工確認，不自動判定到課。
- 排程點名：依星期與時間排程點名單；到點自動開放為選用開關，預設關閉。
- 人工補簽與請假、出缺席統計（準時、遲到、未到、請假次數與出席率），歷次點名可匯出 CSV／xlsx。
- 簽到座標於該次點名結束 30 天後自動清除。

#### 即時提問

- 題庫：單選、多選、問答與圖片作答題，可存草稿、歸入章節，題目與選項可附圖、附詳解檔。
- 每題可設定記名或匿名、個人或分組作答；單選題可開放「其他」自由填寫。
- 快問快答：免預先建題，一鍵開放 A–D 或問答。
- 題目匯入：提供 Excel／CSV 範本，逐列預覽錯誤，全部正確才匯入；重送同一檔案不重複建題。
- 播放與限時：教師播放後學生才收到題目，可設倒數、排程自動開放與關閉；作答名單與各選項票數即時更新，教師決定何時公布正解。
- 開放修改答案、清除紀錄重新作答；隨機抽點可從全班、分組、已作答者、選了某選項或答「其他」的學生中抽出。
- 匿名提問牆（提問、按讚，教師可標記已回答、置頂、隱藏、投影）與一鍵課堂回饋（聽懂了／聽不懂／太快／太慢），教師可看比例與每分鐘趨勢。
- 問答題文字雲、檢討頁（成績分布、各題圖表與全班回答），單題結果可匯出。

#### 正式考試

- 計分考卷：多題組成、逐題配分（可小數），不可匿名；題序與選項順序可隨機，每位學生的順序固定可重現。
- 每人抽題：抽題組每位學生抽 N 題、每人總分一致，學生只看得到自己的題目。
- 個別延長時間與補考時段：為個別學生加時（分鐘或倍率）或另開補考時段。
- 批改：選擇題自動計分（多選可選全對給分或各選項獨立計分）；文字問答可設多個可接受答案自動給分，也可逐題或逐生人工批改，人工給分優先。
- 作答中草稿存本機，時間到自動交卷；教師公布後學生才查看得分、正解與詳解，作答中不顯示全班結果。
- 測驗統計（平均、分布、各題答題狀況）與考卷成績匯出。

#### 作業與同儕互評

- 作業：設定標題、內容、截止日與附件；學生期限內上傳、可重傳，只保留最後一筆。
- 作業評分：逐份給分與評語，公布成績後學生才看得到自己的分數與評語。
- 同儕互評：設定互評項目與分數區間、報告組別（台下只能評當前上台組別），結果自動計算排名與平均，教師可即時看到評分進度。

#### 成績統計與匯出

- 個人與課程作答狀況：依章節與題目列出作答率與答對率；成績彙整總表每位學生一列，彙整出席、作答率與答對率。
- 平時成績加權：教師設定出席、作答率、答對率、考卷、作業、互評權重（合計 100%），系統算出平時成績。
- 匯出 CSV／xlsx：成績總表、平時成績、出缺席、單題結果、考卷成績五種，CSV 含 BOM 避免 Excel 亂碼。
- 學習預警：依連續缺席、缺席率、作答率、平時成績與作業逾期規則每日檢查，教師可標記已關懷／已處理、寫備註與傳關懷訊息；學生端不顯示被預警。
- 課程公告與公開討論區（可關閉留言）、學生私訊老師（教師可開關）。

### 學生端體驗

- 免安裝使用：Web 版以瀏覽器開啟即可簽到與作答，另有 iOS／Android App（Flutter）；介面提供繁體中文與英文。
- 首頁即時總覽：進行中的簽到與活動、今日課程、作業待辦與最新公告一頁看完，課程開放簽到或活動時即時更新，不需手動重新整理。
- 週課表依課程節次自動組成，可自訂新增其他課程，並產生 ICS 訂閱網址在 Google／Apple／Outlook 行事曆訂閱（可含作業截止日）；行動裝置可設定上課前本地提醒（Web 不支援）。
- 零雜訊：介面以課程資訊為主，沒有廣告與動態牆；好友為選用功能，課表可見範圍可自行設定（新帳號預設只有自己可見）。
- 學生可查看自己的點名紀錄、出席率、作答率與答對率，課程開放時查看平時成績；教師也可控制學生是否能查看歷史紀錄。
- 推播通知程式已完成，實機驗證尚未完成。

### 平台特色

- 防代簽：動態點名碼、QR 投影與 GPS 距離標示互相搭配，簽到時窗與作答限時一律以伺服器時間判定。
- Safe Exam Browser（SEB）考試鎖定：每份活動可設定 SEB、伺服器產生 `.seb` 設定檔、學生豁免與被擋嘗試記錄。
- 作答監控：每份考卷可開關（預設關閉），記錄離開畫面、多裝置與裝置類型供教師即時查看；視窗失去焦點時可遮住題目，並在考卷上顯示學號浮水印；不會自動扣分或交卷。
- 校務整合：學校帳號登入採 OIDC／OAuth 2.0（授權碼＋PKCE）；選課名單可由管理員上傳 CSV 或每日呼叫學校 API 同步，自動建立課程並帶入教師、助教與學生，退選自動移出，同步與設定變更留稽核紀錄。
- 投影模式：結果全螢幕投影，題組與考卷可逐題切換；開放式回答與圖片回答可投影瀏覽，問答可切換文字雲。
- 學生資料不送第三方模型：平台本身不呼叫 AI API，智慧功能以規則與統計實現；作業系統內建的輔助功能由使用者自己的裝置提供；考試作答時只能關閉 macOS 的書寫工具、行內預測與自動完成。
- 管理後台可要求兩步驟驗證（通行密鑰、Google、Apple 或學校帳號，不接受只用密碼）；重要操作留稽核紀錄，簽到座標等資料到期自動清除。

### 適用場景

- 大班課程的即時簽到、提問與隨機抽點，需要當場掌握全班作答狀況時。
- 正式計分測驗：需要隨機題序、每人抽題、個別延時、SEB 鎖定或作答監控紀錄的課程。
- 以出席、作答、考卷、作業與互評彙整平時成績，並匯出 CSV／xlsx 後續處理的課程。
- 學校層級導入：以校務 SSO 與選課名單同步開課，學校管理員可查看學習預警統計。
- 從其他平台轉換的教師，可先以通用題目與名單匯入建立課程題庫與修課名單。

## 架構（與 UniBooks 相同）

整個站是**一個 Worker**（`unicou`）：App、管理後台與說明中心的示範版（`/demo/`）的建置檔放在 Worker 的 Static Assets（`build/site`，由 `scripts/build-site.sh` 產生），只有 `run_worker_first` 的 `/api/*` 會執行 Hono；其餘請求直接回靜態檔，不經 Worker、不計 Worker 請求費。App、管理後台與 API 同一個 origin，所以不需要 CORS。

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
- **資料庫**：Neon Postgres，經 Hyperdrive（`UNICOU_DB`）；做法、SQLite 寫法對照與本機／測試設定見 [`docs/database.md`](docs/database.md)。

## 開發

需要 Node 22.18 以上；App 需要 Flutter 3.50.4（與 CI 相同）。

```bash
cd api && npm ci && npm run check        # lint、typecheck、format、測試
cd admin && npm ci && npm run check      # astro check + build
cd site && npm ci && npm run check       # astro check + build + 測試
cd app && flutter pub get && flutter analyze && flutter test --exclude-tags golden
```

本機整站（一個 port，`http://localhost:8787` 的 `/`、`/admin/`、`/api/v1`）：

```bash
cd api && npm start
```

`api/`、`admin/`、`site/` 還沒裝套件時，建置腳本會先各自執行 `npm ci`。不要手動拼湊 `build/site`：名單轉檔（`/roster/convert.js`）等檔案只由 `scripts/build-site.sh` 產生，缺了它，上傳名單會顯示離線錯誤。

第一次另外在 `api/` 執行 `node scripts/seed-local.mjs` 建立本機測試帳號（帳號清單見 [`api/README.md`](api/README.md)）。`npm run dev`（`npm start` 也會呼叫）第一次會自動建立 `api/.dev.vars`，每次啟動前套用本機 Postgres migration（需先啟動本機 Postgres，見 docs/database.md）。

手動套用本機 migration（只套 migration、不啟動 dev server）時，在 `api/` 執行：

```bash
node --env-file=.dev.vars scripts/migrate.mjs   # DATABASE_URL 取自 .dev.vars，連本機 Postgres
```

不要用 `npm run migrate` 跑本機：它不載入 `.dev.vars`，是給正式環境帶 Neon direct 連線字串用的。已套用的 migration 檔案連註解都不能改（checksum 檢查會擋）；本機若因註解修改被擋，更新本機 `schema_migrations` 的 checksum 即可，正式環境已套用的檔案則必須還原。

`npm start` 提供的是建置好的前端，沒有熱重載。改前端時用各自的開發伺服器：`api/` 執行 `npm run dev`（API 在 8787），再依 [`admin/README.md`](admin/README.md)（`astro dev`，4321）或 [`app/README.md`](app/README.md)（`flutter run`，8080）啟動。只有這兩個開發 port 是跨 origin，所以本機 `.dev.vars` 的 `APP_ORIGINS` 為它們開 CORS。

## App 的 API 網址與建置設定

App 沒有自己的設定檔。`app/tool/defines.dart` 從 `api/wrangler.jsonc` 的 vars 讀公開值（本機建置再疊上 `api/.dev.vars`），寫成 `build/dart-defines.json`，再交給 `flutter --dart-define-from-file`：

| 建置 | `API_BASE`（App 呼叫的 API） | 來源 |
| --- | --- | --- |
| Web（本機或正式） | 空字串＝同源 | 固定；App 由同一個 Worker 提供 |
| 原生 App，本機 | `http://localhost:8787` | `api/.dev.vars` 的 `SITE_ORIGIN` |
| 原生 App，正式 | `SITE_ORIGIN` | `api/wrangler.jsonc` 的 `SITE_ORIGIN`（`https://unicou.app`）；空著時正式建置會直接報錯 |

**為什麼原生 App 要 `SITE_ORIGIN`，而不是 `APP_ORIGINS`**：手機 App 沒有「頁面的 origin」可以推得 API 位址，必須在建置時知道伺服器網址，這就是 `SITE_ORIGIN`（UniBooks 也有同名的 var）。`APP_ORIGINS` 是瀏覽器跨 origin 的 CORS 白名單，原生 App 不送 `Origin`、用 Bearer token 登入，用不到它；部署環境裡它一律是空的。Worker 本身不讀 `SITE_ORIGIN`，它的 origin 取自每個請求（Origin 檢查、信件連結都是）。

```bash
cd app
dart run tool/defines.dart && flutter run --dart-define-from-file=build/dart-defines.json   # 本機開發
tool/build_native.sh android   # 原生正式版（iOS、macOS：tool/build_native.sh ios|macos）；要準備的金鑰與設定檔見 app/README.md「上架打包」
```

Web 建置不用自己跑：`scripts/build-site.sh local|production`（`npm start`／`npm run deploy` 會呼叫）會用 `--web` 產生同源設定。

## 錯誤碼合約

後端的 `api/error-codes.json` 由 `api/` 的 `npm run error-codes` 產生並提交，是前後端共用的合約：

- `api` CI 檢查它與程式碼一致（`npm run error-codes:check`）。
- `app` CI 直接讀這個檔案，任何錯誤碼缺翻譯就失敗，所以後端新增錯誤碼的同一個 PR 就要補上 App 的翻譯。
- `admin` 以 `admin/src/lib/errors.ts` 對照中文訊息，未知代碼會直接顯示代碼。

## CI 與部署

`.github/workflows/ci.yml` 在每次 push `main` 與 PR 時只做檢查：`api`（lint、typecheck、format、錯誤碼、actionlint）、`api-tests`（API 測試，分 4 台平行跑）、`app`（format、analyze、錯誤碼翻譯；另一個 Ubuntu 工作比對 golden 圖）、`app-tests`（App 測試，分 3 台平行跑）、`admin`（astro check、build）、`bundle`（建置整站並 `wrangler deploy --dry-run`）；`ci` 彙總結果，必要的工作全部通過才算過。

部署有兩種方式：push `main` 時由 Cloudflare Workers Builds 自動建置並部署，或在本機執行（在 `api/`）：

```bash
npm run deploy:first   # 第一次：建置整站 → deploy（依名稱建立 KV／R2／Queue）→ Postgres migration
npm run deploy         # 之後：建置整站 → Postgres migration → deploy
```

### 遷移連到哪個資料庫

遷移只看 `DATABASE_URL`，不看 Hyperdrive，所以兩者**必須是同一個 Neon 資料庫 `unicou`**：

| 用途 | 連線設定在哪裡 |
| --- | --- |
| Workers Builds 自動部署時的遷移 | Cloudflare → Worker `unicou` → Settings → Build 的建置變數 `DATABASE_URL` |
| 本機 `npm run deploy`／`npm run migrate:remote` | `api/.dev.vars.neon` 的 `DATABASE_URL`（不進版控） |
| 線上 Worker 讀寫資料 | Hyperdrive 設定（`api/wrangler.jsonc` 的 `UNICOU_DB`） |

- Workers Builds 的指令是 `cd api && node scripts/migrate.mjs && npx wrangler deploy`。`migrate.mjs` 在 Workers Builds 裡只接受 `main`（看 `WORKERS_CI_BRANCH`），其他分支會在連資料庫前以錯誤結束，不遷移也不部署；所以 PR 上的「Workers Builds: unicou」若有開啟分支建置，會是預期中的紅燈，要消掉就到 Settings → Build → Branch control 關閉 Enable Preview Builds。
- `DATABASE_URL` 用 Neon 的**直連**字串（主機名稱不含 `-pooler`），結尾的庫名是 `/unicou`。Neon 主控台預設複製到的是 `/neondb`，要自己改掉。
- 填到別的資料庫時，部署 log 照樣顯示 `applied …` 而且部署成功，但正式資料庫沒有變動（2026-12 發生過，當時填成 `/neondb`）。`neondb` 已在 2026-12-22 刪除，再填成它會讓遷移連線失敗、部署中止；不要重建它。
- 部署後確認：`curl -s https://unicou.app/api/v1/health` 要回 `{"status":"ok"}`。回 `degraded`（503）時用平台管理員身分呼叫，看 `missing_migrations`；也可以直接在 `unicou` 庫查 `SELECT name, applied_at FROM schema_migrations ORDER BY name`。
- 已套用的遷移檔不可修改，否則 checksum 檢查會讓下一次部署失敗；要改就新增一個檔案（[`docs/database.md`](docs/database.md)）。

避開上課時間部署：部署時 Durable Object 最多等 5 分鐘、進入休眠後才換新程式碼，但上課中通常等不到休眠，會重置一次，學生的即時連線會斷線後自動重連（資料不會遺失，見下方）。

## Cloudflare 設定（`api/wrangler.jsonc`）

- **一份設定**：就是正式環境（Worker `unicou`）。共用的 staging（Worker `unicou-staging`）由它自動產生設定，見 [`docs/staging.md`](docs/staging.md)。本機 `wrangler dev` 用同一份，再以 `api/.dev.vars` 覆寫 vars（從 `.dev.vars.example` 自動複製）。
- **網址**：
  - Worker 不設定任何網址，origin 取自請求。
  - 網域只由 `routes`（Custom Domain）決定。目前是 `unicou.app`；`workers_dev`、`preview_urls` 都關閉。
  - `SITE_ORIGIN` 只給原生 App 建置用（見上方）。
- **資源依名稱自動建立**：設定裡沒有 KV ID（Hyperdrive 的 ID 要先 `wrangler hyperdrive create unicou …`），`npm run deploy:first` 時建立。

### 上線前要填的值

| 值 | 位置 | 現況 |
| --- | --- | --- |
| `SITE_ORIGIN` | `api/wrangler.jsonc` vars | `https://unicou.app`；換網域時要重新建置原生 App |
| Custom Domain | `api/wrangler.jsonc` `routes` | `unicou.app` |
| Worker secrets | `npx wrangler secret put <NAME>` | `SECRET_KEY`、`FCM_SERVICE_ACCOUNT`、`SENTRY_DSN`；選填 `CF_ANALYTICS_TOKEN`（後台活躍使用者統計） |
| Google 登入 | `api/wrangler.jsonc` vars | `GOOGLE_CLIENT_ID`（Web client id，公開值）、`GOOGLE_IOS_CLIENT_ID`（iOS）；空著＝不顯示 Google 按鈕 |
| 統計與分析 | `api/wrangler.jsonc` vars | `CF_ACCOUNT_ID`（讀 Analytics Engine）；`GA_MEASUREMENT_ID`（GA4；空著時手機 App 也不送）、`CF_WEB_ANALYTICS`（`1`＝放行 Cloudflare Web Analytics 的腳本）；空著＝關閉 |

完整的上線檢查見 [`docs/runbook-launch.md`](docs/runbook-launch.md)。

## Google 登入與分析（參照 UniBooks）

- **Google 登入**：`POST /api/v1/auth/google` 收 Google ID token，後端用 Google 公開金鑰驗證簽章、issuer、audience（`GOOGLE_CLIENT_ID`）與期限（`api/src/services/accounts/google.ts`，與 UniBooks 相同做法）。只接受已驗證的 Google Email；已連結的帳號依 Google `sub` 登入，否則依 Email 找帳號並連結；從未啟用的帳號（教師邀請的待啟用帳號，90 天內有效）會被認領（連結、啟用並移除他人可能設的密碼）；沒有帳號就建立學生帳號（沒有密碼）。目前不寄任何 Email：沒有自行註冊、啟用連結與忘記密碼（SDD §6.7、§14.1）。一個帳號只連結一個 Google 帳號（`user_identities`，SDD §22.15）。管理後台送 `create_account: false`，只登入既有帳號。Web App 與後台用 Google Identity Services 的按鈕，iOS／Android 用 `google_sign_in`。`GOOGLE_CLIENT_ID` 空著時按鈕不顯示、端點回 503。
- **後台統計**：`/admin/` 的「統計」頁，見 [`docs/04-admin.md`](docs/04-admin.md) §4.4。活躍使用者寫進 Analytics Engine（`unicou_activity`），讀取需要 `CF_ACCOUNT_ID` 與 `CF_ANALYTICS_TOKEN`。
- **網站分析**：Web App 設了 `GA_MEASUREMENT_ID` 才載入 GA4（`app/web/analytics.js`），並自動放寬 CSP；路徑先去掉 query、`#token=` 與 id 才送出。事件：`login`、`sign_up`、`join_course`、`check_in`、`submit_answer`、`submit_assignment`。手機 App 用 Firebase Analytics（`app/lib/core/analytics/analytics_native.dart`）送相同的畫面與事件，只在正式建置且 `GA_MEASUREMENT_ID` 有值時開啟；數據進到 Firebase 專案連結的 GA4 資源，設定見 `docs/runbook-push.md` §1。桌面 App 不送。

## Durable Object 重啟與資料

即時互動（作答、簽到）每門課一個 Durable Object。依 Cloudflare 文件，DO 重啟時只會失去記憶體，儲存與 alarm 會保留；UniCou 的設計因此不會遺失已回覆成功的資料：

- 作答與簽到先在 `transactionSync` 寫進 DO 的 SQLite 才回覆；Cloudflare 的輸出閘門保證寫入確認前不會送出回應，寫入失敗就改回錯誤。客戶端以 Idempotency-Key 重試，不會重複計算。
- 恢復所需的狀態都在 DO 儲存裡，不用 `setTimeout`。
- alarm 出錯時自己以退避重排（平台只重試 6 次）；每小時的排程對帳是最後一道保險。寫回資料庫可重做，重啟測試在每一步後強制重啟仍會收斂。
- 推播由 Worker 送出，每個收件人有去重鍵，DO 重置不會重複發送。
- 重置會讓即時連線斷一次（部署或 Cloudflare 系統更新），App 會自動重連並續傳。

壓力測試（300 人同時作答、簽到、結算）在 `api/loadtest/`，上線前、還沒有真實使用者時對正式環境跑一次，步驟見 runbook。

## 授權

原始碼公開僅供檢視、學習與非商業的個人研究，採用 [PolyForm Strict License 1.0.0](LICENSE)。
未經授權，不得散布、修改後發布、公開架設或商業使用。這是 source-available 授權，不是開源授權。

## 歷史

本 repo 由 `UniCou-API`、`UniCou-App`、`UniCou-Admin` 合併而成，三者的完整 commit 歷史都保留在各自目錄下（`git log -- api/` 等）。
