# UniBooks Hono 後端：可繼承的安全與最佳化設計（摘要）

> 來源：唯讀分析 `/Users/kenchou2006/Documents/GitHub/UniBooks/server`（2026-11-19）。`S=` 代表 `UniBooks/server/`。
> 這份是給 UniCou SDD 用的摘要。細節請回頭讀原始碼，檔案索引在文末。

## 0. 與 UniCou 的關鍵差異

- UniBooks 是單一 Worker，前端 Angular 靜態檔與 API 同源，所以沒有 CORS，改用 `sameOriginGuard`。
- UniCou 的前端是 Flutter（原生 App 加 Web），需要以下改動：
  - 原生 App 走 `Authorization: Bearer`。
  - Flutter Web 若與 API 同源，沿用 Cookie 與 sameOriginGuard；若不同源，需要 CORS 白名單和 Origin 白名單。
- UniBooks 有幾個缺口，UniCou 要自己補：
  - Worker 層 `secureHeaders`
  - request ID 與 access log
  - Idempotency-Key
  - API 的 ETag
  - cursor 分頁
  - ESLint
  - 全面使用 zod（UniBooks 多數路由仍是手寫驗證）

## 1. 結構與工具鏈

### 目錄分層（`S/src/`）
| 目錄或檔案 | 內容 |
|---|---|
| `index.ts` | 全域中介層與路由掛載 |
| `env.ts` | Env 與 AppEnv 型別 |
| `middleware/` | `auth`、`rateLimit`、`error` |
| `routes/` | 薄 controller |
| `services/` | 商業邏輯 |
| `lib/` | 橫切工具：jwt、crypto、session、http、body、upload、media、cache、limits、sql、sql-frag、turnstile、origin、uuid、time、sentry |
| `db/` | drizzle schema 與 migrations |
| `durable-objects/` | 各 DO，加上 `policies/`（純函式，方便單測） |
| `queues/` | email、push |
| `jobs/` | cron 分派 |

### 套件與設定
- 套件版本：hono ^4.13、zod ^4.6、drizzle-orm ^0.45、jose ^6.2、@simplewebauthn/server、@sentry/cloudflare；@cloudflare/vitest-plugin、drizzle-kit、wrangler ^4、typescript、vitest、prettier。
- tsconfig：開啟 `strict`、`noUnusedLocals`、`moduleResolution: bundler`。
- prettier：singleQuote、printWidth 140、trailingComma all。
- 品質閘門：`npm run typecheck`（`tsc --noEmit`）、`npm run format:check`、`npm test`（`vitest run`）。
- 部署：`npm run migrate:remote && wrangler deploy`，先 migrate 再 deploy，所以 migration 必須向後相容。

## 2. Cloudflare bindings
| 類別 | 綁定與用途 |
|---|---|
| D1 | `DB`；另有 `DB_ADS`，讓次要資料拆庫 |
| KV | `KV`：版本化讀穿快取 |
| R2 | `R2`（公開圖片）、`R2_PRIVATE`（敏感檔案） |
| Analytics Engine | 事件寫入 |
| Rate Limiting API | `API_READ_LIMIT`（1500/60s）、`API_WRITE_LIMIT`（300/60s）、`CACHE_BYPASS_LIMIT`、`LIMIT_{30,60,120,600}_PER_MIN` |
| Durable Objects（全部 `new_sqlite_classes`） | `ChatRoom`（hibernation WebSocket）、`UserHub`、`OrderLock`（mutex 兼 cron 互斥）、`RateLimiter`（固定窗）、`ChallengeStore`（WebAuthn challenge 單次取用） |
| Queues | email、push；設定 `max_batch_size`、`max_retries` |
| Cron | 三組 cron，由 `jobs/index.ts` 分派 |
| 其他 | Static Assets `run_worker_first: ["/api/*"]`；`observability` 開啟 logs 與 traces |

- 公開值放 vars；機密用 `wrangler secret put`；`.dev.vars` 不進版控，另附 `.dev.vars.example`。

## 3. 認證

### JWT 與金鑰
- 使用 jose 簽 HS256。只有一把主金鑰 `SECRET_KEY`，長度不足 32 字元就 fail closed。
- 依 token 類型（access、refresh、chat、upload）以 HKDF-SHA256 推導各自的 HMAC 金鑰。payload 帶 `token_type`，驗證時強制比對，因此不同類型的 token 不能互相冒用（`S/src/lib/jwt.ts`）。
- **UniCou 要改掉 HKDF 的 info 前綴和 cookie 名稱**，避免與 UniBooks 互通。
- 壽命：access 15 分鐘、refresh 14 天、chat 1 小時、upload 15 分鐘。

### Cookie
- access 放 `__Host-` 前綴，HttpOnly、SameSite=Lax。
- refresh 放 `__Secure-` 前綴，SameSite=Strict，Path 限在 `/api/v1/auth/`。
- 同時支援 Bearer（`S/src/lib/session.ts`）。

### Refresh 旋轉（`S/src/services/accounts/tokens.ts`）
- D1 白名單，每個 jti 一列，以 family_id 串成同一鏈。
- 用 `db.batch` 做原子旋轉：insert 新 token，同時執行條件式 `UPDATE ... WHERE rotated_at IS NULL`。
- 60 秒寬限內重放，回傳同一對 token（處理多分頁同時 refresh）。
- 超過寬限再重放，作廢整個 family。
- token 儲存層故障回 503，不回 401，避免我方故障把使用者登出。

### 每次請求的使用者狀態
- 每次請求都從 D1 讀 role、isActive、isBanned，所以停權和降級立即生效（`S/src/middleware/auth.ts`）。

### 角色守衛
- `requireStaff`、`requireAdmin`：在子樹上用 `use('*', ...)` 一次鎖住。
- `requireRecentSignIn`：`auth_time` 在 15 分鐘內才放行敏感操作。

### 密碼（`S/src/lib/crypto.ts`、`services/accounts/passwords.ts`）
- PBKDF2-SHA256，迭代 100k（Workers 上限）。
- 比對用 `timingSafeEqual`；參數過時時 `needsRehash` 在下次登入升級。
- 防帳號列舉：帳號不存在時也做一次 dummy hash，讓耗時一致。

### 其他 token
- 單次連結 token：只存 SHA-256，`consume` 用條件式 UPDATE，並行時只會成功一次。
- **時間窗 HMAC token**（`S/src/lib/member-token.ts`）：30 秒時間窗，以 HKDF 推導專屬金鑰，常數時間比對，不儲存。**適合做 UniCou 的動態點名碼或 QR。**
- WebSocket token 放在 `Sec-WebSocket-Protocol` 或 Bearer，絕不放 query string。

## 4. 安全中介層

### 全域順序（`S/src/index.ts`）
```
apiThrottle → sameOriginGuard → onError(errorHandler)
```
其餘中介層掛在路由層級。

### CSRF（`sameOriginGuard`）
- 非安全方法（POST、PUT、PATCH、DELETE）：`Sec-Fetch-Site` 必須是 `same-origin` 或 `none`，`Origin` 必須等於請求自身 origin。
- 兩個 header 都沒有的請求放行（非瀏覽器，不帶 cookie）。
- WebSocket upgrade 另外再檢查一次。

### 三層限流（`S/src/middleware/rateLimit.ts`）
1. `apiThrottle`：用 Workers Rate Limiting binding，以 IP 為 key。刻意寬鬆，因為校園 Wi-Fi 共用 IP。
2. `platformRateLimit(scope, 'N/min')`：key 為 `scope:userId|IP`。
3. `rateLimit`：用 `RateLimiter` DO 的固定窗計數，適合小時級、日級和登入類限制。
   - 另有 `outcomeLimit`，只計失敗次數。

- key 優先用 userId，其次 `CF-Connecting-IP`，不使用 X-Forwarded-For。
- 429 回應：`{"error":{"code":"common.errThrottled","wait":N}}` 加 `Retry-After`。
- 測試環境略過限流。

### Turnstile
- 登入、註冊、忘記密碼時使用；驗證失敗一律拒絕（fail closed），siteverify 有 5 秒 timeout。

### 輸入驗證與請求大小
- `validate(zodSchema, data)`：zod 的 issue message 直接是 i18n key。
- 欄位與數值上限集中在 `lib/limits.ts`。
- 路徑參數用 UUID pattern 驗證。
- `readCapped`：串流讀取 body，超過上限立即取消。JSON body 上限 64KB，超過回 413。

### 錯誤處理（`S/src/middleware/error.ts`）
- 一律回 `{"error":{"code":"<domain>.err<Name>", ...extra}}`。
- 欄位錯誤：`common.errValidation` 加 `fields`。
- 500 只有 development 才附 stack。
- 未處理的例外送 Sentry。

### SQL injection
- drizzle 全參數化；手寫 SQL 用 `frag` 片段組合。
- `inList` 以 `json_each` 繞過 D1 的 100 綁定參數上限。
- FTS 查詢會把輸入跳脫成字面片語。

### 上傳（`S/src/lib/upload.ts`、`S/src/lib/media.ts`）
兩段式流程：
1. 簽發 upload token：伺服器決定 R2 key，token 綁 user、content_type、max_bytes。
2. PUT 上傳：驗 token；`readCapped` 限制大小；`sniffImage` 用魔術位元組確認型別；寫入用 R2 `If-None-Match: *` 單次寫入，重放回 409。
- 物件設為 immutable、快取一年。
- 敏感檔案放 private bucket，讀取時加 `no-store`、`nosniff` 與 `CSP sandbox`。
- 反解 URL 時防路徑穿越。

### 稽核（`S/src/services/admin/audit.ts`）
- `audit_events` 表記錄 actor、action、target、details、ip、ua。
- `auditInsert` 可放進 `db.batch`，與業務寫入同一交易。

### 並發
- 條件式 UPDATE，再看 `meta.changes` 判斷是否成功。
- partial unique index，搭配 `isUniqueViolation` 辨識違規。
- DO mutex。
- cron 用 `runAlone` 避免重複執行。
- 佇列至少投遞一次，所以要用 dedupe 表去重。

### 即時 DO（`S/src/durable-objects/ChatRoom.ts`）
- hibernation WebSocket，搭配 `setWebSocketAutoResponse(ping/pong)`。
- 每個連線限流：20 則 / 10 秒。
- token 過期時以 close code 4001 關閉，帳號被停用用 4003。
- 停權時主動斷線。
- Worker 轉發給 DO 時只帶可信值與白名單 header。

## 5. 最佳化

### KV 版本化讀穿快取（`S/src/lib/cache.ts`）
- 讀取用 `cached(env, ns, key, ttl, fn)`；寫入端在路由掛 `invalidates(ns)` 中介層 bump 版本號，並回 `X-Cache-Version` header。
- 版本值在 isolate 內記憶 30 秒。
- KV 失敗不會讓請求失敗，會退回直接計算。

### Edge Cache API
- `versionedEdgeCache` 與 `publicEdgeCache`：只快取 public 且與觀看者無關的回應。
- 用 `?v=` 繞過快取時，要通過合理性檢查，而且受限流。
- `storeGet/storePut`：把 Edge Cache 當成免費寫入的小型 KV，用在使用者可控的 key（搜尋字串、ISBN）。

### 其他
- `Cache-Control` 搭配 `stale-while-revalidate`。避免 `Vary: Cookie`，否則瀏覽器快取會被分析 cookie 打掉。
- 分頁：`page/page_size`，回 `{count, results}`。UniCou 的高頻表建議改用 cursor 分頁。
- 複合索引：篩選欄位在前、排序欄位在後；必要時用 partial unique index。
- 拆庫：次要資料進另一個 D1，事件進 Analytics Engine。
- `afterResponse`：用 `waitUntil` 把工作放到回應之後。
- cron 每次執行有處理上限，並多撈一筆判斷是否還有積壓。
- 寄信與推播走 Queue。
- 靜態資產不經 Worker。

## 6. 測試與 CI

### 測試（`S/vitest.config.ts`）
- 用 `@cloudflare/vitest-plugin` 跑 Miniflare 整合測試，涵蓋 D1、R2、DO、Queue。
- setup 階段 `applyD1Migrations`。
- 測試專用 `SECRET_KEY`；`ENVIRONMENT: 'test'`。
- `testTimeout` 設 30 秒。
- queue 的 `maxBatchTimeout` 在測試中設為 1，原因是設 0 會讓 Linux CI 卡住。
- 測試寫法：`app.request(path, init, env)`。

### CI（`.github/workflows/ci.yml`）
- 觸發：push 到 main 與所有 PR；同一 ref 的舊 run 會被取消；每個 job 限 15 分鐘。
- 步驟：`npm ci` → typecheck → format:check → test，最後跑 `wrangler deploy --dry-run` 確認可部署。

## 7. 慣例
- REST 路徑為 `/api/v1/<resource>`，欄位用 snake_case。
- 單筆回傳物件本身；清單回 `{count, results}`。
- 錯誤 code 一律是 i18n key，前端負責翻譯。
- 檔頭用區塊註解寫「為什麼」與不變條件。

## 檔案索引（UniBooks/server）
- `src/index.ts`
- `src/env.ts`
- `wrangler.jsonc`
- `package.json`
- `vitest.config.ts`
- `src/middleware/{auth,rateLimit,error}.ts`
- `src/lib/{jwt,crypto,session,http,body,cache,upload,media,turnstile,sql,sql-frag,member-token,limits}.ts`
- `src/services/accounts/{tokens,passwords,oneTimeTokens}.ts`
- `src/services/admin/audit.ts`
- `src/durable-objects/{RateLimiter,OrderLock,ChallengeStore,ChatRoom}.ts`
- `src/queues/email.ts`
- `src/jobs/index.ts`
- `src/db/schema.ts`
- `../.github/workflows/ci.yml`
- `../README.md`（安全設計摘要約在 191-202 行）
