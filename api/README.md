# UniCou

UniCou 是課程即時互動平台，參考 Zuvio 的教學互動功能，分教師端與學生端。教師可以點名、出題、即時看作答結果、批改與匯出成績；學生可以簽到、作答、互評與繳交作業。社群、交友、點數等功能不在範圍內。

## 技術架構

| 部分                            | 技術                                                                                                                                                                                      | Repo                |
| ------------------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ------------------- |
| 後端（API Worker `unicou-api`） | Hono on Cloudflare Workers；D1、KV、R2、Durable Objects（即時互動）、Queues、Cron、Rate Limiting、Turnstile、Analytics Engine、Cache API；寄信經 Queue 呼叫外部交易信 API（預設 Mailjet） | `UniCou`（本 repo） |
| 前端（App Worker `unicou-app`） | Flutter，一份程式碼支援手機、平板與桌面 Web（adaptive layout）；Web 版部署為只有 Static Assets 的獨立 Worker                                                                              | `UniCou-App`        |

- 兩個 Worker 各自部署。API（REST 與 WebSocket）在任何階段都只在 `/api/v1/...`。
- 上線前（W 階段）：API 在 `unicou-api.<acct>.workers.dev/api/*`，App 在 `unicou-app.<acct>.workers.dev/`；兩者跨 origin、同 site，API 以 `APP_ORIGINS` 白名單開 CORS，Web 仍用 HttpOnly Cookie（same-site 假設在 M0 以 smoke test 驗證，不成立時改用記憶體 Bearer 後備）。
- 上線後（D 階段）：以 Workers Route 掛在同一網域，`<domain>/api/*` 給 API、`<domain>/app/*` 給 App；同源、CORS 關閉。原生 App 在兩個階段都用 Bearer token。
- 每門課一個 Durable Object，以 hibernation WebSocket 推送題目、統計與點名狀態。作答與簽到在開放期間只存 DO，結束後分批轉存 D1 並驗證筆數；成績統計以 Cache API 版本鍵快取。
- 安全與最佳化設計承襲 UniBooks 後端，並補上 secureHeaders、request ID、Idempotency-Key、cursor 分頁、ESLint 與全面 zod 驗證。

## 文件索引

| 文件                                                                                           | 內容                                                                                                                                                                           |
| ---------------------------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ |
| [docs/01-feature-list.md](docs/01-feature-list.md)                                             | 功能清單：功能 ID（`T-`／`S-`／`C-<模組>-NN`）、優先級（MVP／v1.1／v2）、待決策 D-01～D-21                                                                                     |
| [docs/02-SDD.md](docs/02-SDD.md)                                                               | 軟體設計文件：架構、Cloudflare 資源、認證授權、安全對照、資料模型、API 與 WebSocket 協定、即時互動、狀態機、政策值表、Flutter 架構、測試、CI/CD、待決策、風險、實作對照（§22） |
| [docs/03-dev-plan.md](docs/03-dev-plan.md)                                                     | 開發計劃：里程碑 M0～M6、任務拆分、依賴、建議模型、完成條件、可並行組                                                                                                          |
| [docs/research/zuvio-features-raw.md](docs/research/zuvio-features-raw.md)                     | 研究資料：Zuvio 功能原始整理                                                                                                                                                   |
| [docs/research/unibooks-backend-inheritance.md](docs/research/unibooks-backend-inheritance.md) | 研究資料：UniBooks 後端可繼承的安全與最佳化設計                                                                                                                                |

## 狀態

實作中（後端）：

- M0 完成 B01～B11。M0-B12（W 階段 same-site 驗證）需要兩個 Worker 實際部署到 staging，尚未執行。
- M1 完成 B01～B09：JWT／cookie／認證中介層、註冊／驗證信／登入／登出／改密碼、refresh 旋轉與重放偵測、帳號啟用、課程角色守衛與權限矩陣測試、課程／加課碼／資料夾、名單與 CSV 匯入、admin、寄信 Queue（Mailjet）。M1-B03 的 staging smoke（`smoke/auth-refresh.spec.ts`）同樣待部署後執行。

- M2 完成 B01～B07：migration 0002（課堂、點名單、紀錄、排程表）、CourseLive DO（hibernation WebSocket、ticket 握手、事件 ring buffer 與補送、關閉碼、alarm 多工）、結束判定與轉存引擎（closing → flushing → closed、分批冪等 upsert、驗證語句、退避與 flush_failed、status outbox、purge、收養孤兒單位、live sweeper）、點名服務（快速／GPS／人工、簽到經 DO 與 Idempotency-Key、覆寫與請假、動態點名碼）、出缺席統計與 CSV 匯出、點名推送事件與每日一致性檢查。

- M3 完成 B01～B06：migration 0003（活動、題目、選項、分組快照、交卷、作答）、題庫 CRUD（單選／多選／問答、草稿與儲存、記名／匿名、編輯鎖、複製、刪除）、DO 活動生命週期（播放、倒數、硬上限、課堂結束、延長、公布正解、開放修改、closed 後再次開放並自 D1 hydrate）、作答經 DO（Idempotency-Key、接受規則、自動判對）、統計與讀取路由（live → DO、closed → D1）、匿名去識別與投影姓名。M3-B07 的 k6 腳本在 `loadtest/`（含 staging 種子腳本），尚未對 staging 執行。

- M4 完成 B01～B08：版本鍵 Edge 快取統計層（`viewerEdgeCache`，學生鍵含 user id、對瀏覽器 `private, no-store`）、成績統計（個人／章節／總表，大型課程回 202 背景計算）、匯出框架（export_jobs、`EXPORT_QUEUE`、R2 multipart、CSV 與串流 xlsx、7 天過期）、兩段式上傳（sniff、單次寫入、download token、清理 cron）、作業（發布、截止、逾期禁止、重繳只留最後一筆）、權限矩陣與稽核補齊、上線前安全測試（`test/security/`）與 [上線檢查清單](docs/runbook-launch.md)。M4-B09（正式網域 D 階段切換）需要 A-08 的網域，尚未執行。

- M5（v1.1）完成 B01～B10：忘記／重設密碼、`PATCH /me`（語系、預設學號、推播偏好）、助教邀請與移除、課程刪除（DO teardown）、顯示與歷史開關、跨課程複製題目、學生自己的出缺席與統計；貼上匯入、補網域、座號排序、手動／自動分組；排程點名與 GPS 核對；快問快答、題組、檢討頁、清除紀錄、單題匯出；分組作答與圖片作答；抽點；計分考卷與批改；同儕互評；公告與 FCM 推播（migration 0007～0015）。

實作與 SDD 不同之處、新增的端點與待處理事項整理在 [SDD §22](docs/02-SDD.md)。

前端在 `UniCou-App`（Flutter），M0～M5 完成，狀態見該 repo 的 README。
管理後台在 `UniCou-Admin`（Astro），設計見 [docs/04-admin.md](docs/04-admin.md)；後端為既有 `/api/v1/admin/*` 的擴充（migration 0020 `admin_scope`）。

## 開發（後端）

需要 Node 22.18 以上（`scripts/export-error-codes.ts` 用 Node 內建的 TypeScript 型別剝除執行）。

```bash
npm ci
cp .dev.vars.example .dev.vars   # 填入 SECRET_KEY 等
npx wrangler d1 migrations apply DB --local
node scripts/seed-local.mjs      # 本機帳號 admin／school（校方）／teacher／pending（待審教師）／student@unicou.test（已啟用，可直接登入），密碼預設 unicou-local-dev（僅限本機開發，可用 --password 覆寫）
npm run dev                      # http://localhost:8787/api/v1/health
```

資料庫遷移目前只有一個基準檔 `src/db/migrations/0001_init.sql`：遠端 D1 還沒部署過，早期 0001～0021 的增量遷移已合併成它（等於當時全部遷移跑完後的最終結構）。之後的結構變更從 `0002_*.sql` 開始加。以前建過的本機 D1 不用重建（基準檔同名，已套用的不會再跑）。

App 端在本機測試時以 `http://localhost:8080` 開啟（與 `APP_ORIGINS` 一致）；Turnstile 用測試 key，一定通過。

### 本機測試帳號

`node scripts/seed-local.mjs` 建立（已啟用、可直接登入），密碼預設 `unicou-local-dev`，**僅限本機開發**，可用 `--password` 覆寫。重跑會把這些帳號的密碼、角色與學校重設回預設值並解除停權；同時建立一間「示範大學」（school@ 與 teacher@ 屬於它）。

| Email                 | 身分                                 | 用途                                                           |
| --------------------- | ------------------------------------ | -------------------------------------------------------------- |
| `admin@unicou.test`   | 平台管理員（`admin_scope=platform`） | 管理後台全部功能，含稽核                                       |
| `school@unicou.test`  | 校方管理員（`admin_scope=school`）   | 管理後台受限版：只管「示範大學」的節次表，無稽核、不能改管理員 |
| `teacher@unicou.test` | 教師（屬於「示範大學」）             | 開課（App 端）；課程節次表跟著所屬學校                         |
| `pending@unicou.test` | 待審教師（`teacher_status=pending`） | 測試管理後台的教師審核；核准後重跑 seed 可還原                 |
| `student@unicou.test` | 學生                                 | 加課、作答（App 端）                                           |

這些帳號只存在本機 D1，staging／正式環境沒有。若登入失敗，先確認前端連的是這個專案啟動的 API 埠（`8787` 被占用時 `wrangler dev` 會換埠；管理後台看 `UniCou-Admin/.env` 的 `PUBLIC_API_BASE`，App 看 `env/local.json`），並確認 `APP_ORIGINS` 含該前端的 origin（管理後台 `http://localhost:4321`）。

| 命令                                                | 用途                                                                              |
| --------------------------------------------------- | --------------------------------------------------------------------------------- |
| `npm run check`                                     | lint + typecheck + format:check + test（本機與 CI 同一入口）                      |
| `npm run error-codes` / `npm run error-codes:check` | 重新產生 `error-codes.json` / 檢查是否過期、`src/` 是否用了未登錄的錯誤碼         |
| `node scripts/check-wrangler-envs.mjs [--strict]`   | 檢查 `wrangler.jsonc` 的 env 設定（SDD §18.1）；`--strict` 另外檢查是否還有佔位值 |
| `npm run actionlint`                                | 檢查 `.github/workflows/ci.yml`（需要 Go）                                        |

### 設定與部署

- `wrangler.jsonc` 目前用佔位值：workers.dev 子網域 `acct`、網域 `unicou.example`、D1／KV ID 全為 0。正式部署前要換成真實值（A-08），換完後 `--strict` 才會通過。
- CI 的部署 job 需要 repo 變數 `DEPLOY_ENABLED=true`、`DEPLOY_PHASE`（`workersdev` | `domain`）、`CLOUDFLARE_ACCOUNT_ID`、`STAGING_API_URL`、`STAGING_APP_URL`、`PRODUCTION_API_URL`，以及 GitHub Environments 的 secret `CLOUDFLARE_API_TOKEN`。
- Worker secrets 以 `wrangler secret put <NAME> --env <env>` 預先設定（`SECRET_KEY`、`TURNSTILE_SECRET`、`EMAIL_API_KEY`、`EMAIL_API_SECRET`、`FCM_SERVICE_ACCOUNT`、`SENTRY_DSN`）。
- Queue consumer 的 binding 等對應 handler 實作時（M1-B09 起）才加入 `wrangler.jsonc`。
