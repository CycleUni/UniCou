# UniCou

UniCou 的 monorepo：後端 API、Flutter App、管理後台與設計文件放在同一個 repo，一個 PR 就能同時修改後端與前端。

| 目錄 | 內容 | 技術 | 部署 |
| --- | --- | --- | --- |
| [`api/`](api) | 後端 API，以及整個站的 Worker 設定（`api/wrangler.jsonc`） | Hono on Cloudflare Workers（D1、KV、R2、Durable Objects…） | `<domain>/api/*` |
| [`app/`](app) | 前端 App（iOS、Android、Web） | Flutter | `<domain>/`（根目錄，Static Assets） |
| [`admin/`](admin) | 管理後台 | Astro 靜態站 | `<domain>/admin/`（Static Assets） |
| [`docs/`](docs) | 功能清單、SDD、開發計劃、管理後台設計、上線 runbook | Markdown | — |

整個站是**一個 Worker**（`unicou`，設定在 `api/wrangler.jsonc`），做法與 UniBooks 相同：App 與 Admin 的建置檔放進 Worker 的 Static Assets（`build/site`，由 `scripts/build-site.sh` 產生），只有 `run_worker_first` 的 `/api/*` 會執行 Hono，其餘請求直接回靜態檔、不經 Worker、不計 Worker 請求費。同一個 origin，所以不需要 CORS。

各目錄仍是獨立專案：有自己的 `package.json`／`pubspec.yaml`、`wrangler.jsonc` 與 README，指令都在該目錄下執行。

## 開發

需要 Node 22.18 以上；App 需要 Flutter 3.50.0（與 CI 相同）。

```bash
cd api && npm ci && npm run check        # lint、typecheck、format、測試
cd admin && npm ci && npm run check      # astro check + build
cd app && flutter pub get && flutter analyze && flutter test --exclude-tags golden
```

本機整站（一個 port）：

```bash
cd api && npm start      # 建置前端 → wrangler dev → http://localhost:8787（/、/admin/、/api/v1）
node scripts/seed-local.mjs   # 第一次：建立本機測試帳號（在 api/ 執行）
```

`npm run dev`（`npm start` 也會呼叫）第一次會自動建立 `.dev.vars`，每次啟動前套用本機 D1 migration。

`npm start` 提供的是建置好的前端，沒有熱重載。改前端時用各自的開發伺服器：`api/` 執行 `npm run dev`（API 在 8787），再依 [`admin/README.md`](admin/README.md)（`astro dev`，4321）或 [`app/README.md`](app/README.md)（`flutter run`，8080）啟動；本機 `APP_ORIGINS` 只為這兩個開發 port 開 CORS。本機測試帳號見 [`api/README.md`](api/README.md)。

## 錯誤碼合約

後端的 `api/error-codes.json` 由 `api/` 的 `npm run error-codes` 產生並提交，是前後端共用的合約：

- `api` CI 檢查它與程式碼一致（`npm run error-codes:check`）。
- `app` CI 直接讀這個檔案，任何錯誤碼缺翻譯就失敗，所以後端新增錯誤碼的同一個 PR 就要補上 App 的翻譯。
- `admin` 以 `admin/src/lib/errors.ts` 對照中文訊息，未知代碼會直接顯示代碼。

## CI 與部署

做法與 UniBooks 相同：CI 只做檢查，部署在本機執行。

`.github/workflows/ci.yml` 在每次 push `main` 與 PR 時跑：`api`（lint、typecheck、format、測試、錯誤碼、actionlint）、`app`（format、analyze、測試、錯誤碼翻譯；macOS 跑 golden）、`admin`（astro check、build）、`bundle`（建置整站並 `wrangler deploy --dry-run`）。

部署（在 `api/`）：

```bash
npm run deploy:first   # 第一次：建置整站 → deploy（依名稱建立 D1／KV／R2／Queue）→ D1 migration
npm run deploy         # 之後：建置整站 → D1 migration → deploy
```

## Cloudflare 設定（`api/wrangler.jsonc`）

- **一份設定**：就是正式環境（Worker `unicou`）。本機 `wrangler dev` 用同一份，再以 `api/.dev.vars` 覆寫 vars（從 `.dev.vars.example` 自動複製）。
- **不寫死網址**：App、管理後台與 API 同一個 origin，Worker 從請求本身取得 origin（Origin 檢查、信件連結都是）。網域只由 `routes`（Custom Domain）決定：目前沒有網域，所以是空的，站在 `unicou.<帳號子網域>.workers.dev`；買了網域後在 `routes` 加上 `{ "pattern": "<網域>", "custom_domain": true }` 再部署即可。原生 App 例外：手機沒有頁面 origin，所以 `wrangler.jsonc` 有一個 `SITE_ORIGIN` var 只給原生建置用（目前空著，知道網址後填上）。Flutter 的公開設定（`SITE_ORIGIN`、`TURNSTILE_SITE_KEY`）都由 `app/tool/defines.dart` 從 `wrangler.jsonc` 讀取，同 UniBooks 的 `set-env.js`；`APP_ORIGINS` 是瀏覽器跨 origin 白名單，原生 App 用不到。
- **命名**：binding 一律 `UNICOU_*`（`env.UNICOU_DB`、`env.UNICOU_R2_FILES`…），資源一律 `unicou-*`（Analytics Engine 資料集 `unicou_*`），與同帳號的 UniBooks 分開。
- **資源依名稱自動建立**：設定裡沒有 D1／KV ID，`npm run deploy:first` 時建立。
- **還要填的值**：`TURNSTILE_SITE_KEY`、`EMAIL_FROM`（目前是 `TODO_`）。Worker secrets 以 `npx wrangler secret put <NAME>` 設定：`SECRET_KEY`、`TURNSTILE_SECRET`、`EMAIL_API_KEY`、`EMAIL_API_SECRET`、`FCM_SERVICE_ACCOUNT`、`SENTRY_DSN`。

## 歷史

本 repo 由 `UniCou-API`、`UniCou-App`、`UniCou-Admin` 合併而成，三者的完整 commit 歷史都保留在各自目錄下（`git log -- api/` 等）。
