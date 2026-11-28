# UniCou

UniCou 的 monorepo：後端 API、Flutter App、管理後台與設計文件放在同一個 repo，一個 PR 就能同時修改後端與前端。

| 目錄 | 內容 | 技術 | 部署 |
| --- | --- | --- | --- |
| [`api/`](api) | 後端 API Worker `unicou-api` | Hono on Cloudflare Workers（D1、KV、R2、Durable Objects…） | `<domain>/api/*` |
| [`app/`](app) | 前端 App（iOS、Android、Web），Web 為 App Worker `unicou-app` | Flutter | `<domain>/*`（根目錄） |
| [`admin/`](admin) | 管理後台 Admin Worker `unicou-admin` | Astro 靜態站 | `<domain>/admin/*` |
| [`docs/`](docs) | 功能清單、SDD、開發計劃、管理後台設計、上線 runbook | Markdown | — |

三個 Worker 掛在同一網域（D 階段）：Cloudflare 以最具體的 route 優先，所以 `/api/*`、`/admin/*` 交給各自的 Worker，其餘路徑都由 App 的 `<domain>/*` 處理。App 與 Admin 都是只有 Static Assets 的 Worker（不跑程式、不計 Worker 請求費）。

各目錄仍是獨立專案：有自己的 `package.json`／`pubspec.yaml`、`wrangler.jsonc` 與 README，指令都在該目錄下執行。

## 開發

需要 Node 22.18 以上；App 需要 Flutter 3.50.0（與 CI 相同）。

```bash
cd api && npm ci && npm run check        # lint、typecheck、format、測試
cd admin && npm ci && npm run check      # astro check + build
cd app && flutter pub get && flutter analyze && flutter test --exclude-tags golden
```

本機整合開發：在 `api/` 執行 `npm run dev`（API 在 `http://localhost:8787`），再依 [`admin/README.md`](admin/README.md) 或 [`app/README.md`](app/README.md) 啟動前端。本機測試帳號見 [`api/README.md`](api/README.md)。

## 錯誤碼合約

後端的 `api/error-codes.json` 由 `api/` 的 `npm run error-codes` 產生並提交，是前後端共用的合約：

- `api` CI 檢查它與程式碼一致（`npm run error-codes:check`）。
- `app` CI 直接讀這個檔案，任何錯誤碼缺翻譯就失敗；改到這個檔案也會觸發 `app` CI，所以後端新增錯誤碼的同一個 PR 就要補上 App 的翻譯。
- `admin` 以 `admin/src/lib/errors.ts` 對照中文訊息，未知代碼會直接顯示代碼。

## CI 與部署

`.github/workflows/` 依目錄分開，只在相關路徑變動時執行：

| Workflow | 觸發路徑 | 內容 | 正式部署 |
| --- | --- | --- | --- |
| `api` | `api/**` | lint、typecheck、format、測試、錯誤碼、wrangler 檢查與 dry-run；`main` 部署 staging | tag `api-v*` |
| `app` | `app/**`、`api/error-codes.json` | format、analyze、測試、錯誤碼翻譯、兩種 Web 建置與 dry-run、macOS golden；`main` 部署 staging | tag `app-v*` |
| `admin` | `admin/**` | astro check、build、wrangler dry-run | 手動（`admin/` 內 `npm run deploy -- --env <env>`） |
| `workflows` | `.github/workflows/**` | actionlint | — |

Repo 變數（`DEPLOY_ENABLED`、`DEPLOY_PHASE`、`CLOUDFLARE_ACCOUNT_ID`、`*_URL`）、secret `CLOUDFLARE_API_TOKEN` 與 `staging`／`production` environment 在這個 repo 設定一次，`api` 與 `app` 共用。

## 歷史

本 repo 由 `UniCou-API`、`UniCou-App`、`UniCou-Admin` 合併而成，三者的完整 commit 歷史都保留在各自目錄下（`git log -- api/` 等）。
