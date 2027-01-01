# MVP 上線前檢查（M4-B07）

可用程式驗證的項目已寫成測試（`test/security/`、`test/authz/`），CI 每次都跑。以下是**需要實際 Cloudflare 帳號**、無法在本機自動驗證的步驟。全部打勾後才能上線。

## 1. 佔位值與資源（A-08）

- [ ] `npm run deploy`／`deploy:first` 會先跑 `deploy:check`（`api/scripts/check-deploy-config.mjs`）：`vars` 仍有 `TODO_`，或下面的必填值缺少就中止；CI 與 `wrangler deploy --dry-run` 不跑這個檢查
- [x] `api/wrangler.jsonc`：`routes` 是 Custom Domain `unicou.app`，`SITE_ORIGIN` 是 https://unicou.app（原生 App 呼叫的網址）。說明中心是另一個 Worker，掛在 Workers Route `unicou.app/about*`，同一主機名稱上 Route 先於 Custom Domain 執行；部署後實際打開 https://unicou.app/about/ 與 https://unicou.app/robots.txt 確認各自由正確的 Worker 回應
- [x] `api/wrangler.jsonc`：`PRIVACY_URL`、`TERMS_URL` 是 https://unicou.app/about/privacy 與 /terms，`ABOUT_BASE` 是 https://unicou.app/about（不含結尾斜線）。`SITE_ORIGIN` 與這三項都是 `deploy:check` 的必填值，網址要是公開的 https。原生正式建置（`dart run tool/defines.dart --production`）缺後三項也會失敗。部署後實際點開登入頁的兩個連結確認打得開
- [ ] `api/wrangler.jsonc`：`SUPPORT_EMAIL` 已填 support@unicou.app（同意條款頁「打不開文件？」會顯示它），上線前確認這個信箱收得到信
- [ ] **先決定正式網域，再讓人註冊 passkey**（§6）
- [ ] `npm run deploy:first`（依名稱建立 KV、R2、Queue 與 DLQ；資料庫是 Neon，先依 `database.md` 建好資料庫與 Hyperdrive 設定 `unicou`）
- [ ] `unicou-exports` 設 lifecycle：7 天刪除（`EXPORT_RETENTION_DAYS` 的後備）
- [ ] 原生 App 上架：準備 Android 上傳金鑰與 `app/android/key.properties`、兩個 Firebase 設定檔，以 `app/tool/build_native.sh android|ios|macos` 打包，並保留每個版本的 `app/symbols/`（清單見 `app/README.md`「上架打包」）
- [ ] Play 正式版：個人開發者帳號要先跑封閉測試，**至少 12 位測試人員連續 14 天**保持加入，期滿才能申請正式版存取權（內部測試不算；見 `app/README.md`「Play 正式版前的封閉測試」），時程至少預留兩週加審核

## 2. Secrets

```bash
npx wrangler secret put SECRET_KEY
```

- [ ] `SECRET_KEY`（≥ 32 字元）
- [ ] `SENTRY_DSN`
- [ ] `CF_ANALYTICS_TOKEN`（選填，Account Analytics: Read；搭配 vars `CF_ACCOUNT_ID`，管理後台才有活躍使用者統計）
- [ ] Google 登入：在 CycleUni 的頁面進行，用 UniAuth 自己的 OAuth 用戶端，UniCou 不用設定（`GOOGLE_CLIENT_ID` 留空，docs/02-SDD.md §22.91）
- [ ] `SECRET_KEY` 一經使用不要隨意更換，遺失與輪替的處置見 §8
- [ ] 學校帳號登入（每校，選填）：在學校的登入系統登記回呼網址 `https://<站台>/api/v1/auth/sso/callback`，scope 至少 `openid email profile`；把 Client ID／Secret 與學校 Email 網域填入管理後台「校務系統串接」，先以測試帳號登入確認身分欄位與教師值，再啟用
- [ ] 選課 API（每校，選填）：學校依 SDD §22.20 的介面提供 https 端點與權杖；在管理後台按「立即同步」確認結果後再啟用每日同步
- [ ] 網站分析（選填）：vars `GA_MEASUREMENT_ID`（GA4，直接從 Google 載入；不要開啟 Cloudflare 的 Google tag gateway，瀏覽器會把登入 Cookie 附在每次回傳上）、`CF_WEB_ANALYTICS`（`1`＝Cloudflare 後台已開啟 Web Analytics 自動加入），只影響 Web App 的建置與 CSP

## 3. WAF 與限流（SDD §10.9、R-01）

程式內的限流擋的是單一帳號或單一 IP 的濫用；請求一進到 Worker 就已經算一次 Workers 請求（免費方案每天 10 萬次），所以分散式的洪水只能在 Edge 擋。下面這些在 Cloudflare 後台設定，程式裡沒有：

- [ ] **`workers.dev` 與預覽網址已關閉**：`api/wrangler.jsonc` 的 `workers_dev`、`preview_urls` 都是 `false`，只有 `unicou.app` 進得來，Edge 規則才擋得到全部流量。部署後到 Workers & Pages → `unicou` → Settings → Domains & Routes 確認 `workers.dev` 那一列是停用
- [ ] **一條速率限制規則**（Security → WAF → Rate limiting rules；免費方案只有 1 條、只能以 IP 計數、10 秒為一期、擋 10 秒）：只管登入入口，運算式 `starts_with(http.request.uri.path, "/api/v1/auth/") and http.request.uri.path ne "/api/v1/auth/refresh"`（`/auth/refresh` 在 08:10 會整個校園同時送，不要算進來），每 IP 每 10 秒超過 **2,000** 次就封鎖。門檻要高於 Worker 內的 `LOGIN_IP_LIMIT`（6,000／分，約每 10 秒 1,000 次），校園 NAT 的正常尖峰才會先碰到程式內限流（回 429 說明），只有異常的單一 IP 洪水在 Edge 就被擋掉、不算 Workers 請求
- [ ] **不要開 Bot Fight Mode**：免費方案的 Bot Fight Mode 不能用規則略過，會挑戰 App 的 API 呼叫和行事曆服務抓 `.ics`（都不是瀏覽器），學生會登不進去。要擋機器人等升級後用 Super Bot Fight Mode 並把 `/api/` 排除
- [ ] **DDoS**：Cloudflare 的 HTTP DDoS 防護所有方案都預設開著，不用設定；開學第一週到 Security → Events 看有沒有誤擋

- [ ] 若有啟用 Cloudflare WAF 的 IP 速率規則：`/api/v1/activities/*/responses`、`/api/v1/attendance/*/check-in`（以及 `/api/v1/auth/*`）要豁免，否則全校共用少數出口 IP 會被 Edge 擋下。**注意：WAF 豁免只管 Edge 的 WAF 規則，對 Worker 內的 `apiThrottle`／`rateLimit` 沒有作用**；Worker 內的 per-IP 問題已改為程式內處理（見下一項）
- [ ] `apiThrottle` 額度與 `wrangler.jsonc`、`test/security/launch.test.ts` 一致：已登入（access token 簽章正確）per user 讀 1200／寫 300；未登入 per IP 讀 15000／寫 15000（每 60 秒）
- [ ] 依實際學生數與出口 IP 數重新核對估算（SDD 12.5 `API_READ_LIMIT`、`LOGIN_IP_LIMIT`）：目前假設約 13,000 人、4 個出口 IP、分配不均 ×1.5；開學第一週觀察 `common.errThrottled` 的 429 數量與來源（user／IP）

## 4. 備份與回滾演練

主資料庫是 **Neon Postgres**（資料庫 `unicou`），Worker 經 Hyperdrive 連線（見 `database.md`）。D1 已移除，沒有 Time Travel、`wrangler d1 …` 指令，也沒有 D1 migration；schema 只有 `api/src/db/migrations/` 內的檔案（基準 `0001_init.sql`，其後的檔案依序套用）。以下步驟的數字與保留期，**一律以 Neon 主控台與 Neon 官方文件當下的內容為準**，這份文件沒有它們。

### 4.1 備份：Neon 的時間點還原（PITR）

- [ ] 在 Neon 主控台確認專案的方案與**還原視窗（history retention）**，把實際的天數記在下方演練紀錄的「方案保留期」欄（保留期依 Neon 方案而定，這裡不預填數字；超過視窗的時間點無法還原，所以也決定了誤刪後能反應的時間）
- [ ] 確認 production 專案的分支（branch）：正式資料在哪個分支、Hyperdrive 設定（`wrangler hyperdrive get`）指向哪個主機名稱，記錄在值班手冊（負責人：TODO）
- [ ] Neon 的備份在 Neon 帳號內。**帳號本身遺失或被停用不在這個機制的保護範圍**：是否另做邏輯備份（`pg_dump` 到另一個帳號的儲存空間）待決定；決定前不要把「有 PITR」當成「有異地備份」（負責人與頻率：TODO）

### 4.2 還原程序（資料被誤刪或寫壞時）

不要直接覆寫正式分支，先在新分支驗證：

1. 記下事故發生的時間點（UTC）與要找回的資料範圍；必要時先讓 Worker 進入唯讀或維護狀態，避免新寫入蓋過還原結果
2. Neon 主控台 → Branches → 從正式分支在「事故前的時間點」建立新分支（Neon 的 branch from a past point in time）
3. 連到新分支（直連字串）以 `psql` 查證資料是否完整；只要找回少量資料，就從新分支 `pg_dump --data-only -t <表>` 取出後，再匯入正式分支
4. 整庫要退回時：用 Neon 的 restore 功能把正式分支還原到該時間點（Neon 會在還原前保留原狀態的備份分支，名稱與保留方式以主控台為準，**還原前先確認它有建立**），或把 Hyperdrive 改指向新分支：`npx wrangler hyperdrive update <Hyperdrive 設定的 id> --connection-string=<新分支的直連字串> --caching-disabled`，之後 `api/.dev.vars.neon` 的 `DATABASE_URL` 也要改成同一個
5. 還原後：`GET /api/v1/health`（管理員）確認各項檢查、跑 §5 的驗證；Durable Object 內的開放中作答與簽到不在 Neon，**不會跟著回到那個時間點**，還原後要檢查進行中的點名與作答（見 §8「回滾後的 Durable Object 與 Queue」）
6. 事後：把這次的時間點、耗時、問題記進下表

- [ ] 還原演練紀錄（每次演練填一列；上線前至少一次，且只在「從過去時間點建新分支」的非破壞方式上演練）：

| 日期 | 執行者 | 環境 | 還原到的時間點 | 方案保留期 | 耗時 | 結果／問題 |
| ---- | ------ | ---- | -------------- | ---------- | ---- | ---------- |
| 待填 | 待填   | 待填 | 待填           | 待填       | 待填 | 待填       |

### 4.3 Worker 回滾與 migration 順序

- [ ] Worker：部署一版後 `npx wrangler rollback`，確認 `/api/v1/health` 的 `version` 回到前一版（`version` 與各項檢查只對已登入的平台管理員顯示：帶管理員的 access token 去呼叫；匿名只回 `status`）
- [ ] 前端（App、管理後台）與 API 同一個 Worker，rollback 會一起回到前一版
- [ ] **順序：先 migrate，再 deploy。** `npm run deploy` 已依序執行 `deploy:check` → `build:site` → `migrate:remote` → `wrangler deploy`（`api/package.json`）；`migrate:remote` 用 `api/.dev.vars.neon` 的 `DATABASE_URL`（Neon **直連**字串，不是 pooled 也不是 Hyperdrive；一個 migration 是一個交易，記在 `schema_migrations`，已套用的不會重跑）。首次部署用 `npm run deploy:first`（先 deploy 再 migrate）。若改手動分步：`cd api && npm run migrate:remote`，成功後才 `npx wrangler deploy`
- [ ] migration 一律寫成向後相容（新增欄位、資料表、索引；新版 migrate 後舊版 Worker 仍能執行），所以 Worker 回滾**不需要**回滾資料庫。**不向後相容的 migration（刪欄位、改型別、改限制）必須在它的 PR 與這份文件寫明**：用 `npm run deploy`（migrate 後立即 deploy），部署之後不可 `wrangler rollback` 到它之前的版本，要退版只能再發一版。目前已知的這類 migration：`0008_calendar_feed_token_hash.sql`（刪除 `calendar_feeds.token`，不可退回它之前的版本）（負責人每次新增 migration 時複核：TODO）
- **不可退回 2026-12-23 之前的版本**：課堂作答在 Durable Object 裡的主鍵改了（SDD §22.77），舊程式讀不了轉換後的資料，只能往前修
- [ ] 新增的 migration 檔案若被文件引用，檔名必須真的存在：`test/lib/docMigrationRefs.test.ts` 在 CI 檢查

### 4.4 考試頁面防護（SDD §22.114）的發布順序

- [ ] SDD §22.114 的瀏覽器檢查表已填完；沒填完不發布
- [ ] **先部署 API（含 migration 0042、0043），再發布 Android、iOS、Windows、macOS App。** 舊版 API 不認得新的考卷設定，新版 App 儲存考卷會全部被拒（400）
- [ ] App 發布後若要 `wrangler rollback` 到這次之前的版本，新版 App 的老師會無法儲存考卷：網頁版會一起退回，已安裝的 App 不會。這種情況優先往前修。資料庫不需要退回
- 老師還在用舊版 App 時：監控頁把「拖放文字」顯示為「剪下」（仍標為可疑，說明文字是貼上的），把「列印」與「使用多個螢幕」顯示為「其他紀錄」。資料不受影響，更新後即正常顯示，不需要先更新老師的 App
- 學生還在用舊版 App 時：不會遮住題目、沒有浮水印，也不記錄每題時間。要讓所有學生都套用，發布後再調高 `MIN_APP_VERSION`（這批變更沒有調高）

## 5. 部署後驗證

- [ ] `curl -fsS $API_URL/api/v1/health` 回 `status: ok`
- [ ] M1-B03：在瀏覽器登入，放著超過存取權杖的期限（`ACCESS_TTL`，網頁 15 分鐘）再操作，仍保持登入（換發的規則由 `api/test/routes/auth.refresh.test.ts` 檢查）
- [ ] M3-B07 負載測試：`loadtest/` 的腳本以密碼登入，正式環境沒有密碼登入（SDD §22.86），只能對本機帳號的 Worker 跑（`loadtest/lib.js`）。要量正式環境，得先替腳本改用其他取得登入的方式

## 6. 管理員兩步驟驗證與 workers.dev

本節適用 `AUTH_BACKEND="local"`。`"uniauth"` 時管理員的通行密鑰在 CycleUni 帳號中心，UniCou 本地的 passkey 不看也不能增刪，上線順序見 §10。`ADMIN_PASSKEY_REQUIRED` 兩種模式的意思相同：`"1"`＝管理後台需要兩步驟驗證，以通行密鑰、Google、Apple 或學校帳號登入都算，只用密碼不算（判斷只在 `api/src/middleware/secondFactor.ts`，SDD §22.16）。

`ADMIN_PASSKEY_REQUIRED` 在 `wrangler.jsonc` 是 `"1"`（正式環境，2026-12-28 起）；新增管理員前先確認對方有密碼以外的登入方式；本機開發由 `.dev.vars`（`.dev.vars.example` 已列 `ADMIN_PASSKEY_REQUIRED=0`）覆寫為 `0`，已有 `.dev.vars` 的人要自己補這一行。`.dev.vars` 只給本機開發用；測試在 `vitest.config.ts` 固定為 `0`（CI 沒有 `.dev.vars`），開啟後的行為由 `passkeys.test.ts` 與 `uniauthCutover.test.ts` 測試。

- [ ] 用 Google、Apple 或學校帳號登入的管理員不必另外設定。只用密碼的第一位管理員：先登入（`/me/passkeys` 不在 `/admin` 之下，沒有 passkey 的管理員也能註冊），在帳號頁註冊 passkey（需「最近登入」且裝置支援 WebAuthn；註冊後本工作階段要再通過一次 passkey 才進得了 `/admin/*`）。**至少註冊兩把**（例如手機＋安全金鑰）：`ADMIN_PASSKEY_REQUIRED=1` 時，沒有連結 Google／Apple 的管理員刪不掉最後一把，但裝置遺失仍會鎖死；連結 Google 或 Apple 就多一條路
- [ ] 鎖死時的緊急解除：把 `wrangler.jsonc` 的 `ADMIN_PASSKEY_REQUIRED` 改 `"0"` 重新部署（或 `對 Neon 資料庫執行 `DELETE FROM user_passkeys WHERE user_id = '<id>'`（`psql` 直連字串）` 清掉遺失裝置的 passkey），登入後重新註冊，再改回 `"1"`
- [ ] `wrangler.jsonc` 的 `workers_dev` 已是 `false`（`*.workers.dev` 不經過 WAF／Edge 快取），所以管理員 passkey 一律在 `unicou.app` 註冊；passkey 綁定 RP ID＝主機名稱，換網域後既有 passkey 失效，需重新註冊

### passkey 的 RP ID 策略

passkey 綁定註冊當下的主機名稱（RP ID 取自請求的網址，沒有設定可改）。換網域後舊的 passkey 一律無法使用，沒有搬移方法。

- 正式網域定案並設好 `routes` 之前，不要請教師或一般管理員註冊 passkey；只在需要時讓部署者本人註冊，並預期換網域時重來
- 之後若要換網域：先把 `ADMIN_PASSKEY_REQUIRED` 改 `"0"` 部署 → 加上新的 Custom Domain → 在新網域登入並重新註冊（至少兩把）→ 改回 `"1"`

## 7. 監控與告警

目前程式端有的訊號：Sentry（`SENTRY_DSN`）、`/api/v1/health`（對已登入平台管理員顯示各項檢查與啟動設定警告）、Workers Analytics Engine 資料集（`unicou_api`、`unicou_live`、`unicou_activity`）、DLQ（`unicou-push-dlq`、`unicou-export-dlq`）。**下表的門檻與通知對象尚未決定，全部待填，不要在填寫前當作已設定。**

| 訊號 | 建議監看的指標 | 告警門檻 | 通知對象／管道 | 負責人 |
| ---- | -------------- | -------- | -------------- | ------ |
| Worker 錯誤率（5xx） | Sentry／Workers 指標 | 待填 | 待填 | 待填 |
| 延遲 p95／p99 | Analytics Engine `unicou_api` | 待填 | 待填 | 待填 |
| `common.errThrottled`（429）暴增 | Analytics Engine | 待填 | 待填 | 待填 |
| DLQ 有訊息 | `unicou-push-dlq`／`unicou-export-dlq` 深度 | 待填 | 待填 | 待填 |
| cron 失敗或停止 | Sentry／Worker 日誌（`JobAlarm` 到期工作、每小時、每日排程） | 待填 | 待填 | 待填 |
| Neon 容量／運算時數／連線數，Hyperdrive 每日查詢額度 | Neon 主控台、Cloudflare 儀表板 | 待填 | 待填 | 待填 |
| `/health` 非 `ok` 或設定警告 | 外部探測（匿名只回 `status`）；它會查資料庫，每分鐘探測會讓 Neon 不休眠，間隔見 `database.md`「成本與免費方案」 | 待填 | 待填 | 待填 |
| 帳單／用量異常 | Cloudflare 帳單通知 | 待填 | 待填 | 待填 |

用量與帳單告警（免費方案超過每日額度時不收費，是請求開始失敗；升級到付費方案的當天要設好）：

- [ ] **付費方案的花費上限**：Billing → Spend Management，Workers 與 Durable Objects 各設一個每月美元上限（到了就停用該產品到下個帳單週期或改上限為止）。後台建立的上限預設沒有收件人，要用 cf CLI 設 `notification_email`，才會在 80%／100% 收到信
- [ ] **付費方案的預算告警**：Billing → Billable Usage → Create budget alert，設全帳號用量費用門檻與收件人（只通知、不擋）
- [ ] **免費方案期間**：每天看一次 Workers & Pages 的用量（請求數、DO rows written），接近每日上限時考慮升級；`unicou_api` 的 429 數量也可以看出是否有人在打

- [ ] 上表每一列都填完，並實際觸發一次測試告警確認通知送得到

## 8. 事故應變與機密處置

### 事故應變流程（檢查清單）

**事實基礎**：能看到事故的訊號、能止血的動作、能復原的步驟，都在這份文件的其他章節；以下把它們串成順序。人名、聯絡方式、嚴重度定義與通報規則沒有決定，標 TODO，不要在填寫前當作已有。

- [ ] **1. 發現與分級**：訊號來源 §7（Sentry、`/api/v1/health`、Analytics Engine、DLQ、使用者回報）。嚴重度定義與誰能宣告事故：TODO
- [ ] **2. 指派**：事故指揮、溝通窗口、值班順序與備援聯絡人：TODO（姓名與聯絡管道不在版控內，放團隊密碼管理員旁的值班表）
- [ ] **3. 止血（依序挑最小的動作）**：功能性問題先關閉對應功能（管理後台設定）；新版造成：`npx wrangler rollback`（§4.3；注意不向後相容的 migration 不能退）；疑似機密外洩：先做下方「外洩或遺失 `SECRET_KEY`」與各 secret 的輪替；資料被寫壞：§4.2 的時間點還原；UniAuth 異常：§10「緊急解除」、§11 回滾
- [ ] **4. 通知**：對使用者與學校的公告管道與範本：TODO；涉及個資時的通報時限與對象：TODO（要先確認適用的法規與契約，這份文件不預設）
- [ ] **5. 復原與驗證**：§5 的部署後驗證、`/health`、抽查資料；DLQ 深度歸零或已處理（§8 後段）
- [ ] **6. 事後檢討**：事故後 N 天內（N：TODO）寫時間線、根因、改善項目與負責人，放進下表

| 日期 | 嚴重度 | 摘要 | 止血動作 | 根因 | 改善項目與負責人 |
| ---- | ------ | ---- | -------- | ---- | ---------------- |
| 待填 | 待填   | 待填 | 待填     | 待填 | 待填             |

### 外洩或遺失 `SECRET_KEY`

`SECRET_KEY` 以 HKDF 導出的金鑰用於：access／refresh 等 JWT 簽章（info `unicou/v1/jwt/<type>`）、點名碼（`unicou/v1/attend-code`）、好友課表通行碼（`unicou/friend-pass`）、學校 SSO Client Secret 與選課 API 權杖的密封（`unicou/v1/school-sso-secret`、`unicou/v1/roster-source-token`）、SEB 監考密碼的密封（`seb-proctor-password-v1`）。

- 遺失（沒有備份）：無法還原學校 SSO Client Secret 與選課 API 權杖，管理後台要重新填寫；SEB 監考密碼也要由老師重新設定；所有登入狀態失效。請把 secret 放在團隊密碼管理員，不要只留在 Cloudflare
- 輪替：換新值後，**所有人立即登出**（JWT 驗證失敗）、進行中的點名碼與好友通行碼失效（舊金鑰一律不再驗證任何權杖或代碼）。已密封的學校 SSO Secret、選課 API 權杖與 SEB 監考密碼用雙金鑰過渡，不必重填。步驟：
  1. `npx wrangler secret put SECRET_KEY_PREVIOUS`，填**目前的**值
  2. `npx wrangler secret put SECRET_KEY`，填新值
  3. 等一次每日清理（台北 03:00，cron `0 19 * * *`）。日誌 `secretsResealed` 是改用新金鑰重新密封的筆數；出現 `secret.cannot_be_opened` 表示那間學校要在管理後台「校務系統串接」重新填寫（監考密碼則由老師在該考卷的 SEB 設定重填）
  4. `npx wrangler secret delete SECRET_KEY_PREVIOUS`
- 疑似外洩時照做同樣步驟，並考慮把各校的 Client Secret／權杖在對方系統換掉（舊金鑰外洩時，拿得到資料庫的人解得開舊的密文）
- 輪替時段建議避開上課與考試
- [ ] 輪替演練與各校原值保管方式（待填）

### 回滾後的 Durable Object 與 Queue

- `wrangler rollback` 只切換 Worker 程式版本：**不會回滾資料庫（Neon）、Durable Object 儲存內容、Queue 內的訊息或 R2 物件**
- Durable Object：類別 migration（`wrangler.jsonc` 的 `migrations`，目前 v1～v3）是單向的。回滾到不含某個 DO 類別的舊版會失敗或讓該類別不可用；回滾前確認舊版仍有 `CourseLive`、`UserLive`、`RateLimiter`、`JobLock`、`JobAlarm`、`OAuthStore`。DO 內 SQLite 資料若新版有加欄位或改格式，舊版程式可能讀不懂，**待逐版確認**。**已知不能回滾**：SDD 22.77 改了 `live_answers` 的主鍵，回滾到更早的版本後，已轉換的課程無法作答，只能往前修
- 進行中的即時課堂（`CourseLive`／`UserLive`）在回滾或部署時連線會被切斷，客戶端會重連；避開上課時段
- Queue：回滾後舊版 consumer 會處理新版已送出的訊息，訊息格式若有變動可能解析失敗並進 DLQ（`unicou-push-dlq`、`unicou-export-dlq`）。回滾後檢查 DLQ 深度；問題修好後再重送。DLQ 訊息的保留期待確認（Cloudflare Queues 有保留期上限）
- cron 在回滾後以舊版程式執行；`JobLock` 鎖由 Durable Object 持有，回滾不影響鎖狀態

## 9. R2 備份與還原

用到的 bucket：`unicou-files`（使用者上傳）、`unicou-exports`（匯出檔，7 天 lifecycle，可再產生，不需備份）。

**事實**：R2 沒有 Neon PITR 那樣的時間點還原；物件被刪除或覆寫後，Cloudflare 不會幫你找回（R2 的物件版本控制與 bucket 鎖定是否可用、怎麼設，以 Cloudflare 官方文件為準，**待確認**）。資料庫只存檔案的 key，所以 `unicou-files` 一旦遺失，資料庫裡的紀錄會指向不存在的物件。**因此 `unicou-files` 要自己備份。**

- [ ] **決定備份方式**（以下是選項，不是現況）：(a) 以 rclone／S3 相容 API 定期同步 `unicou-files` 到**另一個帳號或雲端**的 bucket；(b) Cloudflare 的 R2 資料搬移工具（Super Slurper／Sippy 的適用性待確認）。決定者與日期：TODO
- [ ] **備份參數**：頻率 TODO；備份保留期 TODO；備份帳號與存取權限（寫入權限只給同步工作，刪除權限不給）TODO；憑證放哪裡 TODO
- [ ] **備份監控**：同步失敗的告警與負責人 TODO（列入 §7 表格）
- [ ] **還原步驟**：從備份 bucket 把物件複製回 `unicou-files`（**同樣的 key**；資料庫不需改）。範圍小（少數檔案）：依檔案 key 單筆複製；範圍大：整個前綴同步。複製後抽查幾個檔案可由 App 下載（`POST /uploads/{fid}/download-url`）
- [ ] 備份排程已建立，且至少成功還原過一次（日期與執行者填下表）

| 日期 | 執行者 | 備份來源 | 還原範圍 | 耗時 | 結果／問題 |
| ---- | ------ | -------- | -------- | ---- | ---------- |
| 待填 | 待填   | 待填     | 待填     | 待填 | 待填       |

## 10. 切換到 UniAuth（`AUTH_BACKEND="uniauth"`）

### 前置條件

- [ ] **既有帳號**：UniCou 本地帳號的 id 不在 UniAuth 裡，同一個 Email 從 UniAuth 登入會得到 409 `common.errConflict`，且目前**沒有** UniCou → UniAuth 的帳號搬移工具。所以切換只適用於還沒有真實使用者（含管理員列）的資料庫；已有使用者時要先完成搬移（待開發）
- [ ] UniAuth 先部署（需要含 `getAuthState`、`reauthProof`、`setLocale`，且 `exchangeCode` 回傳 `ctx.amr`、`ctx.authTime` 的版本；用過通行密鑰時 `amr` 含 `passkey`）
- [ ] UniAuth 管理 API 為 client `unicou` 登記 redirect URI（`api/wrangler.jsonc` 的 `CLIENT_REDIRECT_URIS`）：`https://<UniCou 站台>/auth/callback`（精確比對；App、管理後台與 MCP 共用，SDD §22.39）。**要先部署 UniAuth 再部署 UniCou**，否則網頁版、後台與 MCP 都無法用 CycleUni 登入
- [ ] UniCou 的 migration 已套用（`npm run deploy` 會做；欄位與資料表都在 `0001_init.sql` 之後的基準內）；queue `uniauth-events-unicou` 與 DLQ 已建立
- [ ] 學校主檔已匯入 UniAuth（`POST /account/api/admin/schools/import`）。學生有專用信箱網域的學校要填 `student_email_domain`
- [ ] 學校帳號登入（SDD §22.42.6）：UniAuth 版本含 `listSsoSchools` 與 authorize 的 `school=`；各校 SSO 設定建在 UniAuth（欄位對應含 `affiliation` 才能自動核准教師）；請校方把回呼網址改登記 `https://cycleuni.com/account/api/sso/callback`；`unicou` 的 `redirect_uris` 加上 `https://<UniCou 站台>/api/v1/auth/sso/callback`
- [ ] `wrangler.jsonc`：`ACCOUNT_CENTER_URL`（例 `https://cycleuni.com/account/`）、`UNIAUTH_CHECK_GRACE_HOURS`（預設 `"6"`）

### 上線順序（避免把管理員鎖在外面）

1. 以 `AUTH_BACKEND="uniauth"`、**`ADMIN_PASSKEY_REQUIRED="0"`** 部署
2. 每位管理員在 UniAuth 完成 Email 確認（未確認的帳號 UniCou 一律拒絕登入），登入 UniCou 一次產生鏡像列，再把該列設為管理員：`對 Neon 的 `unicou` 資料庫執行（直連字串，例如 `psql "$DATABASE_URL"`）：`UPDATE users SET role = 'admin', admin_scope = 'super' WHERE email = '<email>';`（第一位用 `super`；之後的平台管理員由超級管理員在後台授予）`
3. 每位管理員到帳號中心新增通行密鑰（建議至少兩把），或連結 Google、Apple 或學校帳號（這些登入方式都算兩步驟驗證）；只有密碼的管理員在第 5 步之後進不了後台
4. 每位管理員在 `/admin/login/` 按「用 CycleUni 帳號登入」以通行密鑰、Google、Apple 或學校帳號登入，確認進得了後台
5. 全部確認後把 `ADMIN_PASSKEY_REQUIRED` 改 `"1"` 重新部署。改完後再做一次第 4 步
6. 後台「學校」頁按「立即從 CycleUni 同步」，檢查既有學校是否對到正確的主檔代碼（沒對到的會多出一列，用「主檔與教師規則」更正）。需要時逐校設定教職員身分值或網域自動核准

注意：在帳號中心開啟「兩步驟驗證」的帳號，在 App 內用 Email／密碼登入、或用密碼確認身分會被拒絕（`auth.errSecondFactorRequired`）；Google、Apple 與通行密鑰可以直接登入。

### 緊急解除

- 管理員進不了後台（通行密鑰遺失、帳號中心的通行密鑰壞掉、回呼網址設錯）：把 `ADMIN_PASSKEY_REQUIRED` 改 `"0"` 重新部署，管理員在 CycleUni 的頁面用任何方式登入後台；修好後改回 `"1"`
- UniAuth 整個連不上：已登入的 session 在 `UNIAUTH_CHECK_GRACE_HOURS` 內照常運作，超過後暫時無法使用（503，但不會被登出，恢復後照常），**新的登入一律失敗**。預期很快恢復就把寬限時數調大並重新部署；否則依下節回滾

## 11. 從 UniAuth 回滾到 `local`

**什麼時候回滾**：UniAuth 長時間無法恢復（超過可接受的寬限時數，沒有人能重新登入），或切換後大量使用者無法登入且短時間修不好。只是短暫故障時先調大 `UNIAUTH_CHECK_GRACE_HOURS`。

**步驟**：`AUTH_BACKEND` 改 `"local"`、`ADMIN_PASSKEY_REQUIRED` 先改 `"0"`（管理員沒有本地通行密鑰，也不用 Google／Apple 登入時），重新部署；管理員能以 Google／Apple 登入，或註冊本地通行密鑰後，再改回 `"1"`。資料庫不需要回滾（UniAuth 相關只新增欄位與資料表，舊版 Worker 也能執行）。

**資料影響**：

- 在 UniAuth 模式建立的帳號沒有本地密碼：用 Google／Apple（同一個已驗證 Email）登入會連到原帳號；**只有密碼的使用者登不進去**，本地模式也沒有重設密碼功能
- 既有登入狀態繼續有效，但不再向 UniAuth 查核：在帳號中心改密碼、鎖定帳號不會反映到 UniCou。若回滾原因涉及帳號安全，同時執行 `UPDATE users SET token_version = token_version + 1` 讓所有人重新登入
- 回滾期間改的顯示名稱、語言只在 UniCou；切回 UniAuth 後下次登入或 refresh 會被 UniAuth 的值覆蓋
- 回滾期間在本地**新建**的帳號（含邀請）id 不在 UniAuth，切回後同 Email 登入會 409。切回前要先處理這些列
- queue 仍會處理 UniAuth 事件（刪除、鎖定、合併、條款版本）。不想套用時，在 `wrangler.jsonc` 移除該 consumer
- 因教師刪除帳號而封存的課程維持封存，管理員指派新教師的功能兩種模式都能用

## 12. MCP server

設計見 `docs/11-mcp-server.md`。前置條件：`AUTH_BACKEND="uniauth"`、`unicou.app` 在同一個 Cloudflare 帳號。

1. UniAuth 的 `CLIENT_REDIRECT_URIS` 有 `https://unicou.app/auth/callback`（全站共用，§10）
2. 部署 `unicou`（push `main` 就會；`MCP_ENABLED` 為 `"1"`）。Durable Object `OAuthStore` 會一起建立。沒有另外的 Worker 或網域要設定
3. 驗證：
   - `curl -s https://unicou.app/.well-known/oauth-authorization-server` 的 `client_id_metadata_document_supported` 是 `true`
   - `curl -si -X POST https://unicou.app/mcp` 回 401，`WWW-Authenticate` 帶 `resource_metadata`。回 HTML 表示 `run_worker_first` 沒有生效
   - `curl -s https://unicou.app/.well-known/oauth-protected-resource/mcp` 回 JSON，`resource` 是 `https://unicou.app/mcp`
   - `https://unicou.app/` 與 `https://unicou.app/api/v1/config` 照常
   - 三種身分各用一個 AI 工具連接一次，並呼叫「我的課程」之類的讀取工具
4. 上線後看 Workers 的 CPU time：Workers Free 每個請求上限 10 ms，本機量不到真實值。出現 `exceededCpu` 就要改用付費方案

**額度**：Workers Free 的每日請求數由整個帳號共用，MCP 用量大會連上課一起受影響（docs/11 §6）。大量開放前改用付費方案。用量異常時在 zone 用 WAF 規則擋下 `unicou.app/mcp*`：在 Worker 裡拒絕的請求仍會計數。

**緊急關閉**：`MCP_ENABLED` 改 `"0"` 重新部署 `unicou`，所有連線在下一個請求失效。單一使用者：停權，或讓他「登出所有裝置」。輪替 `SECRET_KEY` 也會結束所有連線。

## 13. macOS 與 Windows 桌面 App

設計與各平台支援見 `docs/02-SDD.md` §22.83。先部署含 `GET /auth/sso/account/start` 的 API，並確認 UniAuth 的 `clients.unicou.redirect_uris` 有 `https://<UniCou>/api/v1/auth/sso/callback`（§10 已列）。

### macOS

```bash
cd app
dart run tool/defines.dart --production
BYPASS_PERMISSION_LOCATION_ALWAYS=1 flutter build macos --release --dart-define-from-file=build/dart-defines.json
# build/macos/Build/Products/Release/UniCou.app
```

用 Swift Package Manager，不需要 CocoaPods。專案內是 ad-hoc 簽章，只能在自己的 Mac 上試；同一台 Mac 裝過團隊簽章的同名 App 時，第一次開啟會詢問是否存取其他 App 的資料。

**上架 Mac App Store**：發布 GitHub Release 時，`release-native` 會和 iOS 一起打包、簽章並上傳到 App Store Connect（也可以在 Actions 手動選 `macos`）；用 iOS 那三個 `ASC_*` secrets，不需要另外的憑證檔。不會自動送審。目前狀態與公開上架前要做的事：

1. App Store Connect 的 UniCou 已加上 **macOS** 平台（2026-12-31）。已經上傳過建置版本，這個平台不能再移除。
2. 雲端簽章已實際驗證（2026-12-31，1.0.0 建置編號 6）：App 與 `.pkg` 都由 `ASC_*` 金鑰簽好並上傳成功。
3. 公開上架前決定要不要改用 data protection keychain（要 provisioning profile；上線後再改，使用者要重新登入一次）。
4. 用 TestFlight 在 Mac 上做完下面的實機確認，填好 macOS 的描述與螢幕截圖，再選建置版本送審。上架後會取代 Mac App Store 上的 iPad 版，現有使用者會轉到這一版。

**不經 App Store 直接下載**：Apple Developer 建立 *Developer ID Application* 憑證，在 Xcode（`app/macos/Runner.xcworkspace` › Runner › Signing & Capabilities）選 Team，開啟 Hardened Runtime，以 `xcrun notarytool submit … --wait` 公證，再 `xcrun stapler staple UniCou.app`。

第一次在 Mac 實機要確認：登入（瀏覽器完成後回到 App）與重開後仍是登入狀態、選單列與快捷鍵、從 Finder 拖曳檔案到匯入題目／匯入名單／繳交作業、存檔後「在 Finder 中顯示」、貼上剪貼簿圖片、關閉再開的視窗位置、投影全螢幕與保持螢幕開啟、書寫工具在討論區改寫後文字正確而在考試頁沒有出現。

### Windows

GitHub 的 Actions › `windows-app` › Run workflow，artifact `unicou-windows` 是整個資料夾，解壓後執行 `UniCou.exe`。在 Windows 上自己建：Visual Studio 2022 的「使用 C++ 的桌面開發」，之後

```bash
cd app
dart run tool/defines.dart --production
flutter build windows --release --dart-define-from-file=build/dart-defines.json
```

建出來的檔案沒有簽章，SmartScreen 會警告。要發佈需要你決定：

- **Microsoft Store（MSIX）**：Partner Center 開發者帳號、保留名稱，Store 會簽章。
- **直接下載**：自備程式碼簽章憑證，並另做安裝程式。

第一次在 Windows 實機要確認：登入（瀏覽器完成後回到 App）、關閉再開仍是登入狀態、投影全螢幕與保持螢幕開啟、選檔案與存檔、定位、高 DPI 螢幕的視窗大小。

## 14. 用連結開啟 App

設計見 SDD §22.98。**先部署網站，再發布 App**：Apple 的 CDN 可能保留舊的結果約一天。

1. 部署後執行 `curl -si https://unicou.app/.well-known/apple-app-site-association`，要回 200、`Content-Type: application/json`、內容含 `B77T3HT7Y9.com.cycleuni.unicou`，而且沒有轉址。回 HTML 表示檔案沒有部署到
2. 發布 App（TestFlight），用實機確認：
   - [ ] iPhone：App 關閉時、開著時，各用相機掃一次加課 QR，都開 App 並填好代碼
   - [ ] iPhone：網路很慢時（「設定 › 開發者 › Network Link Conditioner」，或訊號弱的地方），App 關閉後掃加課 QR，仍開到加入頁並填好代碼；未登入時，登入後回到加入頁
   - [ ] iPhone：在首頁開著對話框時、開著掃描頁時，各用相機掃一次加課 QR，關掉對話框或掃描頁後看到加入頁，代碼已填好
   - [ ] iPhone：掃簽到 QR，等它過期後在同一頁掃下一個，會完成簽到
   - [ ] iPhone：登出後掃加課 QR，登入後回到加入頁，代碼還在
   - [ ] iPhone：掃好友通行碼，開啟對方的個人頁，可以加好友
   - [ ] iPhone 沒裝 App：開網頁版；Safari 在加入頁顯示 App Store 橫幅，在簽到頁不顯示。一直不顯示的話，表示 Safari 不讀取由程式加上的標籤，改成直接寫在 `app/web/index.html`（每一頁都會有）
   - [ ] iPhone 已裝 App：在 Safari 開加課連結，從那裡用學校帳號登入，和以前一樣在 Safari 完成並回到加入頁
   - [ ] SEB 考試連結和以前一樣

**Android 尚未啟用**：取得 Play Console 的應用程式簽署金鑰 SHA-256 指紋後，照 `docs/superpowers/plans/2026-12-25-app-links.md` 的 Task 5 加上 `assetlinks.json` 與 `AndroidManifest.xml` 的設定，再用實機確認同樣的項目，並檢查最近使用的 App 清單只有一個 UniCou。

## 備註

- `*.workers.dev` 主機上 Cache API 不生效（W 階段統計與 `/config` 每次都會重算）；正式網域（D 階段）才有 Edge 快取效果。
- `SMOKE_ENABLED=1` 只能出現在本機（`.dev.vars`）；production 啟動檢查會讓所有請求回 503。
