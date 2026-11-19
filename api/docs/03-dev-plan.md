# UniCou 開發計劃

> 版本：v0.2（草案）｜日期：2026-11-19
> v0.2：對齊 SDD v0.2（兩個 Worker、API 一律 `/api`、W／D 兩個部署階段、DO 結束判定與轉存、Cache API 統計、外部交易信 API）。
> 依據：`docs/01-feature-list.md`（功能 ID）、`docs/02-SDD.md`（章節以「SDD §n」引用）。
> 功能 ID 以 `01-feature-list.md` 為準。

## 0. 規則

### 0.1 任務欄位

| 欄位 | 說明 |
|---|---|
| ID | `M<里程碑>-B<序號>`＝後端（repo `UniCou`）；`M<里程碑>-F<序號>`＝前端（repo `UniCou-App`） |
| repo | `UniCou`（Hono／Cloudflare Workers）或 `UniCou-App`（Flutter） |
| 依賴 | 必須先完成的任務 ID；跨 repo 依賴以 API 合約（SDD §9）為界，前端可先以 mock 開發 |
| 複雜度 | S（≤ 0.5 天）、M（1～2 天）、L（3～5 天） |
| 建議模型 | **opus**：架構、安全、DO 並發、資料模型；**sonnet**：CRUD、UI 畫面、測試補齊、文件 |
| 完成條件 | 可直接執行的命令，全部回傳 0 才算完成 |

### 0.2 共用命令

M0 建立後，兩個 repo 都提供單一檢查入口：

- 後端：`npm run check`＝`npm run lint && npm run typecheck && npm run format:check && npm test`
- 前端：`flutter analyze && flutter test`（`dart format --set-exit-if-changed lib test` 由 CI 另跑）

完成條件中的 `npx vitest run test/<path>` 指該任務新增的測試檔必須存在且通過；`flutter test test/<path>` 同理。

### 0.3 里程碑總覽

| 里程碑 | 內容 | 涵蓋功能 | 版本 | 任務數（B／F） |
|---|---|---|---|---|
| M0 | 骨架與基礎設施（含兩個 Worker、CORS、same-site smoke） | SYS 基礎（技術需求） | — | 12／7 |
| M1 | 帳號與課程 | C-AUTH-01～03、T-AUTH-01、S-AUTH-01、T-CRS-01～04、S-CRS-01～02、T-ROS-01～04 | MVP | 9／6 |
| M2 | 點名（含 DO 結算引擎） | T-ATT-01～07、S-ATT-01～02、C-SYS-01、C-SYS-03 | MVP | 7／5 |
| M3 | 即時題目 | T-QST-01～06、T-LIVE-01～10、S-LIVE-01～06 | MVP | 7／5 |
| M4 | 作業／成績／匯出 | T-GRD-01～06、C-SYS-04、T-HW-01、S-HW-01、上線硬化、正式網域切換 | MVP＋v1.1（上傳、作業、xlsx） | 9／4 |
| M5 | v1.1 功能 | 其餘 v1.1（見 M5 表頭） | v1.1 | 10／8 |
| M6 | v2 backlog | 只列清單，不拆任務 | v2 | — |
| **合計** | | | | **54／35＝89** |

MVP 完成＝M0～M4 完成，可上線一堂完整的課（簽到、出題、作答、看結果、匯出成績）。

**部署階段**（SDD §4.1）：M0～M4-B08 都在 W 階段（`*.workers.dev`）開發與驗收；M4-B09 在正式網域就緒後演練並切換到 D 階段。部署相關完成條件中的 `$STAGING_API_URL`、`$STAGING_APP_URL` 指 staging 兩個 Worker 的 URL（W 階段為兩個 workers.dev 主機），由 CI 變數提供。

---

## M0 骨架與基礎設施

| ID | 內容 | repo | 依賴 | 複雜度 | 模型 | 完成條件 |
|---|---|---|---|---|---|---|
| M0-B01 | 初始化 API Worker（Hono）：`wrangler.jsonc`（SDD §4.2 全部 binding，無 Static Assets；env `staging`／`staging-domain`／`production`／`production-domain`，每個 env 明確寫 `name`、W 階段 `workers_dev: true`、D 階段 `routes: <domain>/api/*`；§4.3 vars）、所有路由掛在 `/api/*`、tsconfig strict、ESLint flat config、prettier、`npm run check`、`scripts/check-wrangler-envs.mjs`（SDD §18.1） | UniCou | — | M | opus | `npm ci && npm run check && node scripts/check-wrangler-envs.mjs && npx wrangler deploy --dry-run --outdir dist --env staging && npx wrangler deploy --dry-run --outdir dist --env staging-domain` |
| M0-B02 | `env.ts` 型別、`lib/policy.ts`（SDD §12.5 政策值表全數入檔）、`lib/limits.ts`、`lib/ids.ts`（UUIDv7）、`lib/time.ts` | UniCou | M0-B01 | S | sonnet | `npm run check && npx vitest run test/lib/policy.test.ts test/lib/ids.test.ts` |
| M0-B03 | 全域中介層：requestId、secureHeaders（含 CORP `same-site`）、sameOriginGuard（允許 origin＝`API_ORIGIN` ∪ `APP_ORIGINS`、`same-site` 只接受白名單、WS upgrade 同規則）、errorHandler（`{error:{code,request_id}}`）、`readCapped`＋`validate(zod)`、`/api/*` 以外一律 404（SDD §5.3、§6.2、§7） | UniCou | M0-B01 | M | opus | `npm run check && npx vitest run test/middleware` |
| M0-B04 | 限流三層：`apiThrottle`（Rate Limiting binding）、`platformRateLimit`、`RateLimiter` DO 的 `rateLimit`／`outcomeLimit`；429 格式與 `Retry-After` | UniCou | M0-B03 | M | opus | `npm run check && npx vitest run test/middleware/rateLimit.test.ts test/do/rateLimiter.test.ts` |
| M0-B05 | 資料模型 v1：drizzle schema 與 migration `0001`（users、refresh_tokens、one_time_tokens、courses、course_members、roster_imports、folders、audit_events、queue_dedupe），含 SDD §8 全部索引與 CHECK | UniCou | M0-B01 | M | opus | `npm run check && npx wrangler d1 migrations apply DB --local && npx vitest run test/db/schema.test.ts` |
| M0-B06 | `lib/cursor.ts`、`lib/cache.ts`（KV 版本化讀穿＋`invalidates`，課程與我的課程用）、觀看者無關的 Edge cache helper（`/config`、檔案）、`lib/sql.ts`（`json_each` inList） | UniCou | M0-B02 | M | sonnet | `npm run check && npx vitest run test/lib/cursor.test.ts test/lib/cache.test.ts test/lib/sql.test.ts` |
| M0-B07 | `JobLock` DO 與 `runAlone`；`jobs/index.ts` cron 分派骨架；Queue consumer 骨架與 dedupe | UniCou | M0-B05 | M | opus | `npm run check && npx vitest run test/do/jobLock.test.ts test/queues/dedupe.test.ts` |
| M0-B08 | 可觀測性：結構化日誌、Analytics Engine 寫入 helper、Sentry、`/health`、`/config` | UniCou | M0-B03 | S | sonnet | `npm run check && npx vitest run test/routes/system.test.ts` |
| M0-B09 | 錯誤碼匯出：`scripts/export-error-codes.ts`、`/error-codes`、`npm run error-codes:check` | UniCou | M0-B03 | S | sonnet | `npm run check && npm run error-codes:check` |
| M0-B10 | CI：`.github/workflows/ci.yml`（check、兩個階段的 dry-run、依 `DEPLOY_PHASE` 選 env 的 staging 部署、production 需核准、部署後 `/api/v1/health` smoke）、`.dev.vars.example`（含 `EMAIL_API_KEY`／`EMAIL_API_SECRET`）、README 開發說明（SDD §18.1） | UniCou | M0-B01、M0-B09 | M | sonnet | `npm run check && npx actionlint .github/workflows/ci.yml && node scripts/check-wrangler-envs.mjs` |
| M0-B11 | CORS 白名單中介層 `middleware/cors.ts`：`APP_ORIGINS` 解析與啟動檢查（拒絕 `*`、非 https、等於 `API_ORIGIN`）、精確比對、`Vary: Origin`、credentials（cookie 模式）、預檢允許清單與 `Max-Age`、`Expose-Headers`、錯誤回應也帶 CORS、白名單為空時完全關閉且 `OPTIONS` 404（SDD §6.8.2） | UniCou | M0-B03 | M | opus | `npm run check && npx vitest run test/middleware/cors.test.ts test/middleware/origin.allowlist.test.ts` |
| M0-B12 | W 階段 same-site 驗證：`/api/v1/_smoke/*`（`SMOKE_ENABLED=1` 才存在、production 啟動檢查拒絕）、`smoke/cross-origin.spec.ts`（Playwright，Chromium／WebKit／Firefox：從 App 主機頁面帶 credentials 呼叫 API，斷言 `__Host-` 與 Path=/api/v1/auth/ 的測試 cookie 都送出、`Sec-Fetch-Site=same-site`、非白名單 origin 被擋）；結果寫入 A-20（失敗即改 `WEB_AUTH_MODE=bearer`）（SDD §6.8.3） | UniCou | M0-B10、M0-B11、M0-F07 | M | opus | `npm run check && npx vitest run test/routes/smoke.test.ts && npx playwright test smoke/cross-origin.spec.ts` |
| M0-F01 | 初始化 Flutter 專案（ios、android、web）、`analysis_options.yaml`（嚴格 lint）、riverpod_generator、freezed、go_router、gen-l10n（zh_TW）、`env/*.json` | UniCou-App | — | M | opus | `flutter pub get && dart run build_runner build --delete-conflicting-outputs && flutter analyze && flutter test` |
| M0-F02 | `core/layout`：斷點（compact／medium／expanded／large）、`AdaptiveScaffold`、list-detail、投影主題；`shared/widgets` 的 `AsyncView`、`EmptyView`、`ErrorView`；三斷點 golden | UniCou-App | M0-F01 | M | sonnet | `flutter analyze && flutter test test/core/layout test/shared` |
| M0-F03 | `core/network`：dio、`API_BASE`＋固定 `/api/v1` 的 base URL 組裝（同源為空字串）、Web adapter `withCredentials`、RequestId／Idempotency／Auth／Refresh（single-flight）／Error interceptor；`TokenStore`：`WebTokenStore`（cookie；同源讀提示 cookie、跨 origin 用 `/me` 與 `access_expires_at`）、`MemoryTokenStore`（bearer 後備）、`NativeTokenStore`（`flutter_secure_storage`）（SDD §16.6） | UniCou-App | M0-F01 | L | opus | `flutter analyze && flutter test test/core/network` |
| M0-F04 | `core/errors`：`AppError`、`ErrorCodeMapper`（`a.errB` → `err_a_errB`）、`tool/check_error_codes.dart` | UniCou-App | M0-F01、M0-B09 | S | sonnet | `flutter analyze && flutter test test/core/errors && dart run tool/check_error_codes.dart --codes test/fixtures/error-codes.json` |
| M0-F05 | `core/routing`：go_router、`StatefulShellRoute`、登入／角色 redirect 守衛骨架、path URL strategy | UniCou-App | M0-F02 | S | sonnet | `flutter analyze && flutter test test/core/routing` |
| M0-F06 | CI：`.github/workflows/ci.yml`（format、analyze、test、錯誤碼檢查、兩種模式建置與 dry-run、依 `DEPLOY_PHASE` 部署 App Worker、部署後 base href smoke；SDD §18.2） | UniCou-App | M0-F04、M0-F07 | S | sonnet | `flutter analyze && flutter test && npx actionlint .github/workflows/ci.yml && tool/build_web.sh --mode root --env staging && npx wrangler deploy --dry-run --env staging` |
| M0-F07 | App Worker：`wrangler.jsonc`（只有 assets、`not_found_handling: single-page-application`、`html_handling: auto-trailing-slash`、四個 env 與 routes）、`tool/build_web.sh`（根模式 `--base-href /`；route 模式 `--base-href /app/`、資產搬到 `build/site/app/` 並複製 `index.html` 到根、依環境產生 `_headers` CSP）、`env/*.json` 的 `API_BASE`（SDD §4.2、§7.1、§16.1） | UniCou-App | M0-F01 | M | sonnet | `tool/build_web.sh --mode root --env staging && test -f build/site/index.html && grep -q 'base href="/"' build/site/index.html && tool/build_web.sh --mode route --prefix /app --env staging-domain && test -f build/site/app/main.dart.js && grep -q 'base href="/app/"' build/site/index.html && grep -q "connect-src" build/site/_headers && npx wrangler deploy --dry-run --env staging-domain` |

**可並行組**
- **G0-a（後端）**：M0-B01 完成後，M0-B02／M0-B03／M0-B05 並行；接著 M0-B04／M0-B06／M0-B07／M0-B08／M0-B09／M0-B11 並行；M0-B10 待 M0-B09。
- **G0-b（前端）**：M0-F01 完成後，M0-F02／M0-F03／M0-F04／M0-F07 並行；M0-F05、M0-F06 收尾。
- **G0-c（跨 repo 收尾）**：M0-B12 待 M0-B10、M0-B11、M0-F07（兩個 Worker 都部署到 staging 才能跑）。其結果決定 M0-F03 的預設 `TokenStore` 與後端 `WEB_AUTH_MODE`（A-20）。
- G0-a 與 G0-b 完全並行（只有 M0-F04 需要 M0-B09 的錯誤碼格式，可先用 fixture）。

---

## M1 帳號與課程（MVP）

| ID | 內容 | repo | 依賴 | 複雜度 | 模型 | 完成條件 |
|---|---|---|---|---|---|---|
| M1-B01 | `lib/jwt.ts` HKDF 分型（info `unicou/v1/jwt/<type>`）、`lib/session.ts`（`__Host-uc_at`、`__Secure-uc_rt`、`uc_session`、`uc_access`）、`middleware/auth.ts`（Bearer 優先、忽略 cookie、每請求重讀 role／is_active／is_banned／token_version）、`requireRecentSignIn`（SDD §6.2～§6.4） | UniCou | M0-B03、M0-B05 | L | opus | `npm run check && npx vitest run test/lib/jwt.test.ts test/middleware/auth.test.ts` |
| M1-B02 | 密碼（PBKDF2 100k、needsRehash、dummy hash）、註冊（S-AUTH-01、T-AUTH-01 含 `teacher_status=pending`）、email 驗證、登入（`client`＝web／native／web_bearer，Origin 必須是允許 origin）、登出、改密碼（C-AUTH-02）、Turnstile；寄信只負責入列 `EMAIL_QUEUE`（consumer 見 M1-B09） | UniCou | M1-B01、M0-B04、M0-B07、M0-B11 | L | opus | `npm run check && npx vitest run test/routes/auth.test.ts` |
| M1-B03 | Refresh 旋轉與重放偵測：family、`client_kind` 通道綁定（含 `web_bearer` 12 小時上限）、60 秒寬限、作廢 family、多個 `uc_rt` cookie 拒絕、D1 故障回 503、`logout-all`；staging 跑真實帳號的跨 origin 登入 → refresh smoke | UniCou | M1-B01、M0-B12 | M | opus | `npm run check && npx vitest run test/routes/auth.refresh.test.ts && npx playwright test smoke/auth-refresh.spec.ts` |
| M1-B04 | 帳號啟用（D-13）：一次性 token、`/auth/activate`、`/auth/activation/resend`、未啟用帳號登入同錯誤回應 | UniCou | M1-B02 | M | opus | `npm run check && npx vitest run test/routes/auth.activate.test.ts` |
| M1-B05 | `requireCourseRole` 中介層與權限矩陣測試框架（路由表 × 角色表驅動，缺列即失敗）；zod 覆蓋率測試 | UniCou | M1-B01 | M | opus | `npm run check && npx vitest run test/authz/matrix.test.ts test/zod-coverage.test.ts` |
| M1-B06 | 課程 CRUD（T-CRS-01、T-CRS-02，含 `courses.stats_rev` 欄位）、加課碼產生／重設／停用（T-CRS-03，D-10）、學生加入（S-CRS-01，outcomeLimit，遞增 `stats_rev`）、我的課程（S-CRS-02）、資料夾（T-CRS-04）；KV 課程快取（`course:`、`user-courses:`） | UniCou | M1-B05、M0-B06 | M | sonnet | `npm run check && npx vitest run test/routes/courses.test.ts test/routes/folders.test.ts` |
| M1-B07 | 名單：單筆加入（T-ROS-01）、CSV 匯入預覽／commit（T-ROS-02，JobLock、500 列 batch、新 email 觸發啟用信）、名單檢視 cursor（T-ROS-03）、退選（T-ROS-04）；audit | UniCou | M1-B06、M1-B04 | L | sonnet | `npm run check && npx vitest run test/routes/members.test.ts test/routes/rosterImport.test.ts` |
| M1-B08 | admin：使用者列表、教師開通（A-07）、停權（立即生效）、稽核查詢 | UniCou | M1-B05 | S | sonnet | `npm run check && npx vitest run test/routes/admin.test.ts` |
| M1-B09 | 寄信 Queue：`EMAIL_QUEUE` consumer、`services/notify/emailProvider.ts` 轉接器介面與 `mailjet.ts`（`EMAIL_API_KEY`／`EMAIL_API_SECRET`、`EMAIL_SANDBOX`、10 秒 timeout）、範本（驗證、啟用、重設、教師開通）、連結以 `APP_URL` 組出；`queue_dedupe` 寄送成功後記錄；401/403/408/429 與 5xx 重試、其他 4xx 永久失敗 ack 並寫 audit；日誌不含地址、連結、token（SDD §14.1、A-06、A-24） | UniCou | M0-B07 | M | sonnet | `npm run check && npx vitest run test/queues/email.test.ts test/services/notify/mailjet.test.ts` |
| M1-F01 | 認證畫面：登入、註冊（含教師勾選）、驗證 email、啟用帳號（D-13）、改密碼；Turnstile 元件（Web 原生、App 以 WebView，A-09） | UniCou-App | M0-F03、M0-F05 | M | sonnet | `flutter analyze && flutter test test/features/auth` |
| M1-F02 | Session bootstrap：Web 同源以 `uc_session`、跨 origin 直接 `/me`（bearer 後備則重新整理即回登入）；原生以 refresh 啟動；角色導向與守衛（全域 ta 不進學生頁）；refresh 失效登出流程 | UniCou-App | M0-F03、M1-F01 | M | opus | `flutter analyze && flutter test test/features/auth/session_test.dart test/core/routing` |
| M1-F03 | 課程列表、建立／編輯課程、加課碼顯示／重設／停用、學生輸入加課碼加入；四態與三斷點 golden | UniCou-App | M1-F02 | M | sonnet | `flutter analyze && flutter test test/features/courses` |
| M1-F04 | 名單畫面（cursor 捲動、搜尋、退選）、單筆加入、CSV 匯入精靈（上傳 → 預覽錯誤列 → 確認） | UniCou-App | M1-F03 | M | sonnet | `flutter analyze && flutter test test/features/roster` |
| M1-F05 | 章節（資料夾）管理畫面 | UniCou-App | M1-F03 | S | sonnet | `flutter analyze && flutter test test/features/courses/folders_test.dart` |
| M1-F06 | admin 畫面：教師開通審核、停權、稽核列表（large 斷點優先） | UniCou-App | M1-F02 | S | sonnet | `flutter analyze && flutter test test/features/admin` |

**可並行組**
- **G1-a（後端安全鏈）**：M1-B01 → {M1-B02、M1-B03、M1-B05} 並行 → M1-B04。
- **G1-b（後端 CRUD）**：M1-B05 完成後 M1-B06、M1-B08 並行；M1-B07 待 M1-B04、M1-B06。
- **G1-d（寄信）**：M1-B09 只依賴 M0-B07，可與 G1-a 同時開始。
- **G1-c（前端）**：M1-F01 → M1-F02 → {M1-F03、M1-F06} 並行 → {M1-F04、M1-F05} 並行；以 SDD §9 合約 mock，與 G1-a／G1-b 並行。

---

## M2 點名（MVP）

| ID | 內容 | repo | 依賴 | 複雜度 | 模型 | 完成條件 |
|---|---|---|---|---|---|---|
| M2-B01 | migration `0002`：class_sessions、attendance_sessions（status 含 `closing`／`flushing`／`flush_failed`、`radius_m`、`close_reason`、`status_changed_at`、`flushed_at`、`record_count`）、attendance_records、attendance_schedules（含 `ux_att_open`、`ix_att_due`、`ix_att_unsettled` 等）；drizzle schema | UniCou | M0-B05 | S | opus | `npm run check && npx wrangler d1 migrations apply DB --local && npx vitest run test/db/attendanceSchema.test.ts` |
| M2-B02 | CourseLive DO 骨架：hibernation WebSocket、`/live/ticket`（`ws` token）與 `/live/ws`（`Sec-WebSocket-Protocol`、sameOriginGuard）、attachment、auto-response ping、close codes 4001/4003/4008/4009/4010、每連線限流、`events` ring buffer、`hello`／`snapshot`／補送、alarm 多工（到期表存 storage）、DO storage 綱要（`live_units`、`lseq`、`status_outbox`，SDD §8.4）、WS Origin 白名單、`kick` | UniCou | M1-B05、M0-B11 | L | opus | `npm run check && npx vitest run test/do/courseLive.ws.test.ts test/do/courseLive.alarm.test.ts test/do/courseLive.storage.test.ts` |
| M2-B03 | 點名服務：建立（全班插入 absent `rev=0`，T-ATT-01）、人工點名（T-ATT-02，直接 `closed`）、快速簽到開放／關閉（T-ATT-03）、`check-in` 經 DO（Idempotency-Key 必填、只寫 DO storage、準時／遲到分類、寬限、伺服器時間 C-SYS-03）、覆寫與請假（T-ATT-05，open 時經 DO、結算中 409、closed 後寫 D1 並遞增 `stats_rev`）；結束與轉存接上 M2-B07 引擎（`records` 步驟、`rev ≥ 1` 驗證） | UniCou | M2-B01、M2-B07 | L | opus | `npm run check && npx vitest run test/routes/attendance.test.ts test/do/attendance.concurrency.test.ts test/do/attendance.settle.test.ts` |
| M2-B04 | GPS 判定（T-ATT-04、S-ATT-02，D-03）：教師座標圓心、逐張半徑 `radius_m`（預設 100、50～500 驗證、開放後不可改）、Haversine、`out_of_range`／`low_accuracy`／`confirmed`；動態點名碼（A-04，`unicou/v1/attend-code`、outcomeLimit） | UniCou | M2-B03 | M | opus | `npm run check && npx vitest run test/lib/geo.test.ts test/lib/attendCode.test.ts test/routes/attendance.gps.test.ts` |
| M2-B05 | 出缺席統計（T-ATT-06）與點名 CSV 同步匯出（T-ATT-07，UTF-8 BOM、公式注入防護 `lib/csv.ts`） | UniCou | M2-B03 | M | sonnet | `npm run check && npx vitest run test/routes/attendance.summary.test.ts test/lib/csv.test.ts` |
| M2-B06 | 點名推送事件：`attendance.opened/updated/closed/settled/code`；名單異動 `rosterChanged`；每日一致性檢查（`closed` 的 D1 筆數抽查、超過硬上限未結算告警） | UniCou | M2-B03 | S | sonnet | `npm run check && npx vitest run test/do/attendance.events.test.ts test/jobs/consistency.test.ts` |
| M2-B07 | DO 結束判定與轉存引擎（通用於活動與點名單）：結束觸發（手動、倒數、`hard_close_at`、課堂結束、課程刪除）、`open → closing → flushing → closed` 與 `flush_failed`、寬限與封存（`sealed_count`／`sealed_rev_sum`）、抖動、`json_each` 分批冪等 upsert（≤ 200 列／256 KB、每回合 ≤ 4 chunk）、`flush_cursor` 續傳、驗證語句（筆數＋rev 總和，同 batch 遞增 `stats_rev`）、mismatch 從頭重跑、alarm 退避、status outbox、`purge_after`、`settle()` RPC、`jobs/liveSweeper.ts`（`runAlone('live-sweeper')`，只呼叫 DO 不寫狀態）、收養孤兒單位；每一步注入 DO 重啟的測試（SDD §10.3、§11） | UniCou | M2-B01、M2-B02、M0-B07 | L | opus | `npm run check && npx vitest run test/do/settle.triggers.test.ts test/do/settle.flush.test.ts test/do/settle.restart.test.ts test/do/settle.outbox.test.ts test/jobs/liveSweeper.test.ts` |
| M2-F01 | `core/realtime/LiveSocket`：WS URL 由 `API_BASE` 推導（永遠在 `/api/v1`）、ticket、子協定、`activity.settled`／`attendance.settled` 事件、狀態機、退避加抖動、seq 補送、snapshot、前景／網路恢復重連、時鐘偏移、輪詢後援；`LiveState` reducer | UniCou-App | M0-F03 | L | opus | `flutter analyze && flutter test test/core/realtime` |
| M2-F02 | 教師點名控制台：建立（模式、時窗預設 D-09）、開放／關閉、倒數、即時計數與名單、疑似場外標示、人工覆寫與請假、動態碼投影頁 | UniCou-App | M2-F01、M1-F03 | M | sonnet | `flutter analyze && flutter test test/features/attendance/console_test.dart` |
| M2-F03 | 學生簽到：定位授權流程（geolocator，Web／iOS／Android）、動態碼輸入、Idempotency-Key 重試、結果顯示 | UniCou-App | M2-F01 | M | sonnet | `flutter analyze && flutter test test/features/attendance/check_in_test.dart` |
| M2-F04 | 點名紀錄列表、出缺席統計表、CSV 匯出下載 | UniCou-App | M2-F02 | S | sonnet | `flutter analyze && flutter test test/features/attendance/records_test.dart` |
| M2-F05 | 整合測試：教師開點名 → 學生簽到 → 教師端即時更新（對本機 `wrangler dev`） | UniCou-App | M2-F02、M2-F03、M2-B03 | S | sonnet | `flutter analyze && flutter test integration_test/attendance_flow_test.dart -d chrome` |

**可並行組**
- **G2-a（後端）**：M2-B01 與 M2-B02 並行 → M2-B07 → M2-B03 → {M2-B04、M2-B05、M2-B06} 並行。M2-B07 是本里程碑最高風險的任務，與即時作答（M3-B04）分開，先以點名單驗證。
- **G2-b（前端）**：M2-F01 與 G2-a 並行開始 → {M2-F02、M2-F03} 並行 → M2-F04；M2-F05 等兩端完成。

---

## M3 即時題目（MVP）

| ID | 內容 | repo | 依賴 | 複雜度 | 模型 | 完成條件 |
|---|---|---|---|---|---|---|
| M3-B01 | migration `0003`：activities（status 含 `closing`／`flushing`／`flush_failed`、`hard_close_at`、`close_reason`、`status_changed_at`、`flushed_at`、`response_count`、`submission_count`、`ix_act_live`／`ix_act_unsettled`／`ix_act_hard_cap`、`closed ⇒ flushed_at` CHECK）、activity_items、item_options、activity_group_snapshots、submissions、responses（`ux_resp`、`ux_sub`、匿名 CHECK、`run_no`、`rev`） | UniCou | M2-B01 | M | opus | `npm run check && npx wrangler d1 migrations apply DB --local && npx vitest run test/db/activitySchema.test.ts` |
| M3-B02 | 題庫 CRUD：草稿／儲存（T-QST-01）、單選／多選／問答（T-QST-02～04）、記名／匿名（T-QST-05）、編輯／複製／刪除（T-QST-06，`rev` 樂觀鎖、open 時欄位限制）、自動日期資料夾 | UniCou | M3-B01、M1-B06 | M | sonnet | `npm run check && npx vitest run test/routes/activities.test.ts` |
| M3-B03 | DO 活動生命週期：open（先 DO 後 D1、D1 失敗撤回、課堂歸組、快照 D-14、`ends_at`、`hard_close_at`）、停止與倒數到期接上 M2-B07 引擎（`submissions`→`responses` 步驟）、延長（不超過硬上限）、公布正解、開放修改、`closed` 後再次開放（從 D1 hydrate、保留未修改答案的批改）、結算中 409（T-LIVE-01～03、07、08） | UniCou | M3-B01、M2-B07 | L | opus | `npm run check && npx vitest run test/do/activity.lifecycle.test.ts test/do/activity.reopen.test.ts` |
| M3-B04 | 作答送出經 DO：Idempotency-Key、接受規則（SDD §10.4，含寬限 1.5 秒、closing 寬限、字數 D-02）、覆蓋與 `rev`、自動判對；只寫 DO storage（`transactionSync` 提交後才回應、開放期間 D1 零寫入）；300 並行送出後結算筆數一致（S-LIVE-02～05） | UniCou | M3-B03 | L | opus | `npm run check && npx vitest run test/do/answer.accept.test.ts test/do/answer.settle.test.ts test/routes/responses.test.ts` |
| M3-B05 | 統計與名單：DO 計數、500 ms 節流推送、喚醒重建；`/stats`、`/responses`、`/my-response` 讀取路由（D1 `open`～`flush_failed` 問 DO、`closed` 讀 D1、`{gone:true}` 退回 D1）與 `flushing → closed` 競態測試；`activity.settled` 推送；匿名去識別（D-05）、投影姓名（D-21）（T-LIVE-04～06、T-LIVE-10、S-LIVE-06） | UniCou | M3-B04 | M | opus | `npm run check && npx vitest run test/do/stats.test.ts test/routes/readRouting.test.ts test/routes/responses.anonymous.test.ts` |
| M3-B06 | 權限矩陣補齊 M2、M3 新路由；`my-response`；學生取得活動時去除正解 | UniCou | M3-B05、M1-B05 | S | sonnet | `npm run check && npx vitest run test/authz/matrix.test.ts` |
| M3-B07 | k6 壓測腳本與 staging 執行：300 VU 作答、300 VU 簽到、20 課程同時結束、300 人 × 50 題考卷結束；驗收指標（SDD §10.9、§17.4，含倒數結束到 `activity.settled` < 5 秒） | UniCou | M3-B05、M2-B03、M0-B10 | M | opus | `npm run check && k6 run loadtest/answer-300.js --env BASE_URL=$STAGING_API_URL && k6 run loadtest/checkin-300.js --env BASE_URL=$STAGING_API_URL && k6 run loadtest/settle-burst.js --env BASE_URL=$STAGING_API_URL` |
| M3-F01 | 題庫與出題編輯器：單選／多選／問答、正解、記名／匿名、草稿、複製、`rev` 衝突處理（expanded 以上 list-detail） | UniCou-App | M1-F05 | M | sonnet | `flutter analyze && flutter test test/features/activities/editor_test.dart test/features/activities/bank_test.dart` |
| M3-F02 | 教師即時控制台：播放、倒數、延長、停止、作答名單、票數圖（fl_chart）、公布正解、開放修改；large 斷點三欄 | UniCou-App | M2-F01、M3-F01 | L | sonnet | `flutter analyze && flutter test test/features/live/console_test.dart` |
| M3-F03 | 投影模式（T-LIVE-09）與開放式回答牆（T-LIVE-10）：大字、高對比、姓名預設隱藏（D-21） | UniCou-App | M3-F02 | M | sonnet | `flutter analyze && flutter test test/features/live/projector_test.dart` |
| M3-F04 | 學生作答：即時接收（S-LIVE-01）、單選／多選／問答（S-LIVE-02、03）、倒數與已作答（S-LIVE-04）、修改（S-LIVE-05）、匿名提示（S-LIVE-06）、送出重試沿用 Idempotency-Key | UniCou-App | M2-F01 | M | sonnet | `flutter analyze && flutter test test/features/live/student_answer_test.dart` |
| M3-F05 | 整合測試：教師播放 → 學生作答 → 教師圖表更新 → 公布正解 | UniCou-App | M3-F02、M3-F04、M3-B05 | S | sonnet | `flutter analyze && flutter test integration_test/live_flow_test.dart -d chrome` |

**可並行組**
- **G3-a（後端）**：M3-B01 → {M3-B02、M3-B03} 並行（M3-B03 另需 M2-B07）→ M3-B04 → M3-B05 → {M3-B06、M3-B07} 並行。
- **G3-b（前端）**：{M3-F01、M3-F04} 並行（不互相依賴）→ M3-F02 → M3-F03；M3-F05 等兩端完成。

---

## M4 作業／成績／匯出

> T-GRD-01～05 為 MVP；C-SYS-04、T-HW-01、S-HW-01、T-GRD-06 為 v1.1，依里程碑名稱一併放在本階段。M4-B07 為 MVP 上線前硬化。

| ID | 內容 | repo | 依賴 | 複雜度 | 模型 | 完成條件 |
|---|---|---|---|---|---|---|
| M4-B01 | 成績統計（D-16 即時計算，只納入 `closed` 的活動與點名單，經 M4-B08 快取層）：個人作答狀況（T-GRD-01）、課程作答狀況（T-GRD-02）、出缺席統計（T-GRD-03）、總表（T-GRD-04）；公式依 GRD 規則；大型課程 202 背景計算 | UniCou | M3-B05、M2-B05、M4-B08 | M | sonnet | `npm run check && npx vitest run test/routes/stats.test.ts test/services/stats.formula.test.ts` |
| M4-B02 | 匯出框架：`export_jobs`（migration `0004`）、`EXPORT_QUEUE` consumer、只讀 D1 且只納入 `closed` 單位（結算中的單題匯出 409）、cursor 分批、R2_EXPORTS multipart、CSV（T-GRD-05）、下載紀錄與 7 天過期；匿名去識別 | UniCou | M4-B01、M0-B07 | L | opus | `npm run check && npx vitest run test/queues/export.test.ts test/routes/exports.test.ts` |
| M4-B03 | xlsx 串流產生（`fflate` SpreadsheetML、inline string、公式注入防護）（T-GRD-06） | UniCou | M4-B02 | M | opus | `npm run check && npx vitest run test/lib/xlsx.test.ts` |
| M4-B04 | 兩段式上傳（C-SYS-04）：files／attachments（migration `0005`）、upload token、readCapped、sniff（jpg／png／webp／heic／pdf）、`If-None-Match: *`、download token、私有讀取標頭、pending 清理 cron | UniCou | M1-B05、M0-B07 | L | opus | `npm run check && npx vitest run test/routes/uploads.test.ts test/lib/media.sniff.test.ts test/jobs/cleanup.test.ts` |
| M4-B05 | 作業（T-HW-01、S-HW-01）：assignments／assignment_submissions（migration `0006`）、發布、截止（D-15 逾期禁止）、PUT 覆蓋只留最後一筆、舊檔 orphaned、繳交清單 | UniCou | M4-B04 | M | sonnet | `npm run check && npx vitest run test/routes/assignments.test.ts` |
| M4-B06 | 權限矩陣補齊 M4 路由；稽核涵蓋匯出、成績、上傳 | UniCou | M4-B02、M4-B05 | S | sonnet | `npm run check && npx vitest run test/authz/matrix.test.ts test/services/audit.test.ts` |
| M4-B07 | MVP 上線前安全檢查：逐條核對 SDD §7（含 HKDF info／cookie 名稱斷言、CSP、secureHeaders、CORS 白名單與 `SMOKE_ENABLED=0`、限流額度、WAF 路徑豁免）、production secrets（含 `EMAIL_API_KEY`／`EMAIL_API_SECRET`）、兩個 Worker 各自的備份與回滾演練 | UniCou | M4-B06、M3-B07 | M | opus | `npm run check && npx vitest run test/security && node scripts/check-wrangler-envs.mjs && npx wrangler deploy --dry-run --env production --outdir dist` |
| M4-B08 | 版本鍵 Edge 快取統計層：`middleware/cache.ts` 的 `viewerEdgeCache`（先授權後查、`caches.default`、鍵含 `stats_rev`＋角色、學生鍵必含 user id、內部合成 URL、Cache API 項目 `max-age=STATS_CACHE_TTL`、對瀏覽器 `private, no-store`、快取失敗退回計算）；所有影響成績的寫入在同一 `db.batch` 遞增 `courses.stats_rev` 的稽核測試（SDD §12.2） | UniCou | M3-B05、M2-B03 | M | opus | `npm run check && npx vitest run test/middleware/viewerEdgeCache.test.ts test/services/statsRev.bump.test.ts` |
| M4-B09 | D 階段切換演練（route 模式）：`staging-domain`／`production-domain` env 的 routes（API `<domain>/api/*`、App `<domain>/app`／`<domain>/app/*`）、zone 根路徑 Redirect Rule、`APP_ORIGINS` 過渡期設定（A-22）、`smoke/route-mode.spec.ts`（同源登入 → refresh → WS、深層連結 `/app/courses/x`、`OPTIONS` 404）；需要 A-08 的網域名稱 | UniCou | M4-B07、M0-F07 | M | opus | `npm run check && node scripts/check-wrangler-envs.mjs && npx wrangler deploy --dry-run --env production-domain --outdir dist && npx playwright test smoke/route-mode.spec.ts` |
| M4-F01 | 統計畫面（T-GRD-01～04）：可排序表格、章節篩選、202 計算中狀態 | UniCou-App | M3-F02 | M | sonnet | `flutter analyze && flutter test test/features/stats` |
| M4-F02 | 匯出與下載紀錄（T-GRD-05、06）：選類型與格式、狀態輪詢、下載（Web 直接下載、原生存檔分享） | UniCou-App | M4-F01 | S | sonnet | `flutter analyze && flutter test test/features/exports` |
| M4-F03 | 上傳元件：選檔（file_picker／image_picker，HEIC 轉 JPEG）、兩段式上傳、進度、失敗重試、大小與型別前端檢查 | UniCou-App | M0-F03 | M | sonnet | `flutter analyze && flutter test test/features/uploads` |
| M4-F04 | 作業畫面：教師建立／編輯／繳交清單；學生上傳、重傳、逾期狀態 | UniCou-App | M4-F03 | M | sonnet | `flutter analyze && flutter test test/features/assignments` |

**可並行組**
- **G4-a（後端統計匯出）**：M4-B08 → M4-B01 → M4-B02 → M4-B03。
- **G4-b（後端檔案作業）**：M4-B04 → M4-B05；與 G4-a 並行。
- **G4-c（前端）**：{M4-F01、M4-F03} 並行 → {M4-F02、M4-F04}；與 G4-a／G4-b 並行。
- M4-B06 → M4-B07 收尾，完成即 MVP 可在 W 階段上線；M4-B09 在網域就緒後執行，完成即切到 D 階段。

---

## M5 v1.1 功能

涵蓋：C-AUTH-04、C-AUTH-05、T-AUTH-02、S-AUTH-02、T-CRS-05～08、T-ROS-05～10、S-ROS-01、T-ATT-08、T-ATT-09、S-ATT-03、T-QST-07～11、T-LIVE-11～13、S-LIVE-07～10、T-INT-01～02、T-PEER-01～04、S-PEER-01～02、T-EXAM-01～06、S-EXAM-01～02、S-GRD-01、C-FBK-01、T-FBK-01、S-FBK-01。

| ID | 內容 | repo | 依賴 | 複雜度 | 模型 | 完成條件 |
|---|---|---|---|---|---|---|
| M5-B01 | 帳號擴充：忘記密碼／重設（C-AUTH-04）、語系欄位（C-AUTH-05）、個人設定與推播偏好（S-AUTH-02）、助教邀請／移除（T-AUTH-02，D-11：email 帳號、全域 ta 角色、owner 才可管理） | UniCou | M1-B04 | M | opus | `npm run check && npx vitest run test/routes/auth.reset.test.ts test/routes/tas.test.ts` |
| M5-B02 | 課程擴充：刪除課程（T-CRS-05，近期登入、DO `teardown` 結算全部 live 單位後 `kick` 4010）、顯示開關（T-CRS-06）、複製題目（T-CRS-07）、學生歷史紀錄開關（T-CRS-08，D-19）與 S-ATT-03、S-GRD-01 端點 | UniCou | M4-B01 | M | sonnet | `npm run check && npx vitest run test/routes/courses.v11.test.ts test/routes/me.history.test.ts` |
| M5-B03 | 名單與分組：貼上式匯入（T-ROS-05）、補網域（T-ROS-06）、排序（T-ROS-07）、手動／自動分組（T-ROS-08、09）、匯入預設分組（T-ROS-10）、查看所屬組別（S-ROS-01）；migration groups／group_members | UniCou | M1-B07 | M | sonnet | `npm run check && npx vitest run test/routes/groups.test.ts test/routes/rosterImport.v11.test.ts` |
| M5-B04 | 分組作答與圖片作答：播放時分組快照（D-14）、`g:<group>` respondent_key（S-LIVE-08、T-QST-09）、強制上傳圖片（T-QST-08、S-LIVE-07）、題目／選項附圖（T-QST-10） | UniCou | M3-B04、M4-B04、M5-B03 | M | opus | `npm run check && npx vitest run test/do/answer.group.test.ts test/do/answer.image.test.ts` |
| M5-B05 | 快問快答（T-QST-07、S-LIVE-10）、題組問答（T-QST-11，D-20）、檢討頁資料（T-LIVE-11）、單題匯出（T-LIVE-12）、清除紀錄 run_no（T-LIVE-13）、查看正解（S-LIVE-09） | UniCou | M3-B05、M4-B02 | M | sonnet | `npm run check && npx vitest run test/routes/quick.test.ts test/routes/activities.v11.test.ts` |
| M5-B06 | 計分考卷（T-EXAM-01～06、S-EXAM-01～02）：配分小數、題序／選項隨機（order_seed）、多選計分（D-06）、整份交卷（256 KB、Idempotency）、人工批改（`rev`）、測驗統計、詳解檔、成績匯出 | UniCou | M5-B05 | L | opus | `npm run check && npx vitest run test/routes/exam.test.ts test/services/grading.test.ts` |
| M5-B07 | 同儕互評（T-PEER-01～04、S-PEER-01～02）：migration peer_*、項目量表（D-01）、報告組別切換（DO 推送 `peer.targets`）、組間／組內評分、排名與平均、組內互評學生不可回看 | UniCou | M5-B04 | L | opus | `npm run check && npx vitest run test/routes/peer.test.ts test/do/peer.targets.test.ts` |
| M5-B08 | 抽點（T-INT-01、T-INT-02）：DO 內 `crypto.getRandomValues`、`draw.result` 推送、audit | UniCou | M3-B05、M5-B03 | S | sonnet | `npm run check && npx vitest run test/do/draw.test.ts` |
| M5-B09 | 點名擴充：排程點名（T-ATT-09，展開、cron 每分鐘條件式開放、刪除排程只取消未開始者）、GPS 地圖核對資料（T-ATT-08）、座標保留期清除 | UniCou | M2-B04、M0-B07 | M | sonnet | `npm run check && npx vitest run test/jobs/scheduledOpen.test.ts test/routes/attendanceSchedules.test.ts` |
| M5-B10 | 公告（T-FBK-01、S-FBK-01，附件）與推播（C-FBK-01，D-18）：device_tokens、`PUSH_QUEUE` consumer、FCM HTTP v1（OAuth token 以 KV 快取）、在線者排除、無效 token 清除 | UniCou | M4-B04、M0-B07 | M | sonnet | `npm run check && npx vitest run test/routes/announcements.test.ts test/queues/push.test.ts` |
| M5-F01 | 帳號擴充畫面：忘記／重設密碼、英文語系（`app_en.arb` 全量）、個人設定與推播偏好、助教管理 | UniCou-App | M1-F02 | M | sonnet | `flutter analyze && flutter test test/features/settings test/features/roster/tas_test.dart && dart run tool/check_error_codes.dart --codes test/fixtures/error-codes.json` |
| M5-F02 | 課程與名單擴充：刪除課程、顯示開關、複製題目、歷史紀錄開關；貼上式匯入、排序、手動／自動分組、學生看組別 | UniCou-App | M1-F04 | L | sonnet | `flutter analyze && flutter test test/features/courses test/features/roster/groups_test.dart` |
| M5-F03 | 作答擴充：快問快答（教師一鍵、學生端）、圖片作答（S-LIVE-07）、分組作答（S-LIVE-08）、題組問答、查看正解、檢討頁、清除紀錄、抽點翻牌動畫 | UniCou-App | M3-F04、M4-F03 | L | sonnet | `flutter analyze && flutter test test/features/live test/features/activities` |
| M5-F04 | 計分考卷：出卷（配分、隨機、多選規則）、學生作答（倒數、草稿保存、交卷確認）、批改（全班一題／逐生）、測驗統計、學生看成績與詳解 | UniCou-App | M5-F03 | L | sonnet | `flutter analyze && flutter test test/features/exam test/features/grading` |
| M5-F05 | 同儕互評：建立項目與量表、報告組別切換、學生滑動評分與評語、結果排名 | UniCou-App | M5-F02 | M | sonnet | `flutter analyze && flutter test test/features/peer` |
| M5-F06 | 點名擴充：排程點名設定、GPS 地圖核對（T-ATT-08）、學生出缺席歷史（S-ATT-03）、學生統計（S-GRD-01） | UniCou-App | M2-F04 | M | sonnet | `flutter analyze && flutter test test/features/attendance test/features/stats/my_stats_test.dart` |
| M5-F07 | 公告與推播：公告列表與附件、FCM（firebase_messaging，iOS／Android）、未讀標記、點擊通知深層連結 | UniCou-App | M4-F03 | M | sonnet | `flutter analyze && flutter test test/features/announcements test/core/push` |
| M5-F08 | v1.1 整合測試：分組作答、計分考卷交卷與批改、互評主流程 | UniCou-App | M5-F04、M5-F05、M5-B07 | S | sonnet | `flutter analyze && flutter test integration_test/v11_flows_test.dart -d chrome` |

**可並行組**
- **G5-a（後端帳號與課程）**：M5-B01、M5-B02、M5-B03、M5-B09、M5-B10 彼此獨立，可同時進行。
- **G5-b（後端作答鏈）**：M5-B03 → M5-B04 → M5-B07；M5-B05 → M5-B06；M5-B08 待 M5-B03。
- **G5-c（前端）**：M5-F01、M5-F02、M5-F03、M5-F06、M5-F07 同時進行；M5-F04 待 M5-F03；M5-F05 待 M5-F02；M5-F08 收尾。

---

## M6 v2 backlog（不拆任務）

依 `01-feature-list.md` v2 項目，待 v1.1 上線後重新評估：

- AUTH：C-AUTH-06 手機綁定、C-AUTH-07 校務串接、S-AUTH-03 免登入作答（D-19：不做）
- ROS：T-ROS-11 分組名單下載、T-ROS-12 分組快照更新
- ATT：T-ATT-10 作答視同出席
- QST：T-QST-12 題目附音檔、T-QST-13 單選「其他」、T-QST-14 匯入題目
- LIVE：T-LIVE-14 排程播放、T-LIVE-15 自訂功能列、T-LIVE-16 教師手機遙控
- INT：T-INT-03 選項抽籤、T-INT-04／S-INT-02 搶答（D-04）、S-INT-01 被抽中通知
- PEER：T-PEER-05 互評匯出
- EXAM：T-EXAM-07 問答正解自動批改、T-EXAM-08 匯入組卷、T-EXAM-09／S-EXAM-03 作答監控（D-07）
- GRD：T-GRD-07 匯出精靈、T-GRD-08 加權總成績（D-08）
- FBK：T-FBK-02～04、S-FBK-02～03 課堂回饋與討論區（D-17）
- HW：T-HW-02 下載全部作業（zip 分卷）

---

## 跨里程碑關鍵路徑

```
M0-B01 → M0-B03 → M1-B01 → M1-B05 → M2-B02 → M2-B07 → M3-B03 → M3-B04 → M3-B05 → M3-B07 → M4-B07（MVP 上線，W 階段）→ M4-B09（D 階段）
M0-B03 → M0-B11 → M0-B12（same-site 驗證，決定 A-20）
M0-F01 → M0-F03 → M2-F01 → M3-F02 → M3-F05
```

- 關鍵路徑上的任務（安全鏈、CORS 與 DO 結算）全部指派 opus，建議由同一位維護者連續負責，降低上下文切換。
- 前端在每個里程碑都以 SDD §9 合約先行開發，後端完成時只需接上真實 API 並跑整合測試。

## 模型指派統計

| 模型 | 任務數 | 類型 |
|---|---|---|
| opus | 36 | 架構骨架、中介層、CORS 白名單、same-site smoke、限流、資料模型、JWT／refresh／啟用、權限矩陣、DO（WS、結算引擎與 sweeper、點名、作答、統計、互評、分組）、GPS 與點名碼、版本鍵 Edge 快取、上傳、匯出框架與 xlsx、壓測、安全檢查、D 階段切換、LiveSocket、session bootstrap、計分考卷 |
| sonnet | 53 | CRUD 路由、統計、作業、公告推播、寄信 Queue、CI、App Worker 建置與部署設定、錯誤碼、所有 UI 畫面、整合測試 |
| **合計** | **89** | 後端 54、前端 35（與 §0.3 一致） |
