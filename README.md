# UniCou

UniCou 的 monorepo：後端 API、Flutter App、管理後台與設計文件放在同一個 repo，一個 PR 就能同時修改後端與前端。

| 目錄 | 內容 | 技術 | 部署 |
| --- | --- | --- | --- |
| [`api/`](api) | 後端 API，以及整個站的 Worker 設定（`api/wrangler.jsonc`） | Hono on Cloudflare Workers（D1、KV、R2、Durable Objects…） | `<domain>/api/*` |
| [`app/`](app) | 前端 App（iOS、Android、Web） | Flutter | `<domain>/`（根目錄，Static Assets） |
| [`admin/`](admin) | 管理後台 | Astro 靜態站 | `<domain>/admin/`（Static Assets） |
| [`docs/`](docs) | 功能清單、SDD、開發計劃、管理後台設計、上線 runbook | Markdown | — |

整個站是**一個 Worker**（`unicou-api`，設定在 `api/wrangler.jsonc`），做法與 UniBooks 相同：App 與 Admin 的建置檔放進 Worker 的 Static Assets（`build/site`，由 `scripts/build-site.sh` 產生），只有 `run_worker_first` 的 `/api/*` 會執行 Hono，其餘請求直接回靜態檔、不經 Worker、不計 Worker 請求費。同一個 origin，所以不需要 CORS。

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
cd api && npm start      # scripts/build-site.sh local + wrangler dev → http://localhost:8787（/、/admin/、/api/v1）
```

`npm start` 提供的是建置好的前端，沒有熱重載。改前端時用各自的開發伺服器：`api/` 執行 `npm run dev`（API 在 8787），再依 [`admin/README.md`](admin/README.md)（`astro dev`，4321）或 [`app/README.md`](app/README.md)（`flutter run`，8080）啟動；本機 `APP_ORIGINS` 只為這兩個開發 port 開 CORS。本機測試帳號見 [`api/README.md`](api/README.md)。

## 錯誤碼合約

後端的 `api/error-codes.json` 由 `api/` 的 `npm run error-codes` 產生並提交，是前後端共用的合約：

- `api` CI 檢查它與程式碼一致（`npm run error-codes:check`）。
- `app` CI 直接讀這個檔案，任何錯誤碼缺翻譯就失敗；改到這個檔案也會觸發 `app` CI，所以後端新增錯誤碼的同一個 PR 就要補上 App 的翻譯。
- `admin` 以 `admin/src/lib/errors.ts` 對照中文訊息，未知代碼會直接顯示代碼。

## CI 與部署

`.github/workflows/` 依目錄分開檢查，只在相關路徑變動時執行；部署只有一個 workflow：

| Workflow | 觸發 | 內容 |
| --- | --- | --- |
| `api` | `api/**` | lint、typecheck、format、測試、錯誤碼、wrangler 設定檢查與 dry-run |
| `app` | `app/**`、`api/error-codes.json` | format、analyze、測試、錯誤碼翻譯、Web 建置、macOS golden |
| `admin` | `admin/**` | astro check、build |
| `deploy` | push `main`（`DEPLOY_ENABLED=true`）→ staging；tag `v*` → production | 先跑上面三個檢查，再 `scripts/build-site.sh`、D1 migration、`wrangler deploy`、smoke |
| `workflows` | `.github/workflows/**` | actionlint |

Repo 變數 `DEPLOY_ENABLED`、`DEPLOY_PHASE`、`CLOUDFLARE_ACCOUNT_ID`、`STAGING_URL`、`PRODUCTION_URL`，secret `CLOUDFLARE_API_TOKEN`，以及 `staging`／`production` environment。

上線前（W 階段）站在 `unicou-api[-staging].<acct>.workers.dev`；上線後（D 階段）以 Custom Domain 掛整個網域（`api/wrangler.jsonc` 的 `*-domain` env）。

## 歷史

本 repo 由 `UniCou-API`、`UniCou-App`、`UniCou-Admin` 合併而成，三者的完整 commit 歷史都保留在各自目錄下（`git log -- api/` 等）。
