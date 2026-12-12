# UniCou：UniAuth standing 鏡像（C1–C3）

> 狀態：**已實作並有測試**（`api/`、`app/`、`admin/`，2026-12-11）。設計來源是 UniAuth 的 `docs/11-standing-sync.md`（§3.3、§7、§9、§13 的 C1–C3），帳號邊界決定見 UniAuth `docs/08-account-boundary.md`。本文只記 UniCou 端**做了什麼、為什麼這樣選、沒驗證什麼**。學校驗證（[05-school-verification.md](05-school-verification.md)）**不在這一批**：快照裡的 `school` 欄位收下但不存。（2026-12-12：UniAuth 已不經授權碼傳學號；UniCou 的學號是產品自有資料（教師匯入＋自填），不來自 UniAuth；學校驗證狀態之後經 `getSchoolStatus` 或這份快照的 `school`，將來若取得已驗證學號也只走 `getSchoolStatus`（預留路徑）。見 05 §15、§16。**Q19 已決定（2026-12-12）：之後改讀快照的 `school`**（UniAuth 在 `getStanding` 當下以一個 `db.batch` 組出、隨登入結果與事件推送；UniCou 只把推導出的 `school_id`／`verified_school_id`／`verified_expires_at` 寫進自己的 `users` 列，不存快照本體，走本文 §3 的 `applyStanding` 版本閘門）。**本批未實作**：欄位尚未建、`commitImport` 的 users 寫入列要同步、`schools.id` 還不是 UniAuth 的 id，且 UniAuth 的 `check-contract.mjs` 要移除 UniCou 的 `omitted`；詳見 05 §14 第 19 題。）
> 全部只在 `AUTH_BACKEND=uniauth` 生效；`local` 模式一行行為都沒變（有測試）。

## 1. 一句話

UniCou 把 UniAuth 對一個人的「現況」（帳號狀態與處分、UniCou 的員工角色、條款版本、`tokenVersion`）存在自己的 `users` 列，**請求路徑不打 UniAuth**；只有 refresh、鏡像從沒同步過、或鏡像超過 30 分鐘沒被 RPC 確認時才打一次 `getStanding`。

## 2. 資料（migration `0003_ua_standing.sql`）

- `users` 加 8 欄（只加不改）：`ua_version`（版本閘門，NULL＝從沒同步）、`ua_checked_at`（最後一次**成功 RPC**的本地時間，事件不更新它）、`ua_status`（`ok｜locked｜deleted`）、`ua_restricted_until`（鎖定的到期，NULL＝無期限）、`ua_restriction`（JSON，給使用者看的）、`ua_staff`（JSON，UniCou 角色）、`ua_terms`（JSON，本人已接受的版本）、`ua_token_version`。時間一律毫秒。
- 新表 `ua_state`（`key`、`value`、`updated_at`）：目前只有 `terms` 一列，存各文件的現行版本與 `publishedAt`，以 `publishedAt` 大者勝合併（晚到的舊 `consent.changed` 蓋不回去）。
- `ua_token_version` 與既有 `token_version` **是兩個東西**：後者是 UniCou 自己的 session 計數器，每個請求比對 `claims.tv`。
- 編號：UniCou 原本只到 `0002`，所以就是 `0003`。`users` 新欄位放在資料表最後、drizzle 也放在 `timestamps` 之後，因為名冊匯入（`roster.ts`）用 `INSERT … SELECT` 依資料表順序列出全部欄位（那條 SQL 補了 8 個 `NULL`，測試守著）。

## 3. 套用規則（`services/accounts/standing.ts: applyStanding`，唯一寫入點）

| 來源 | 閘門 | 還會做什麼 |
| --- | --- | --- |
| 事件 | `standing.version >` 本地版本才套用（相同＝重複，什麼都不寫） | `ua_token_version` 只在升高時寫 |
| RPC 結果（登入、`getStanding`、`acceptConsents`） | `<=`（同版本可再套用） | 寫 `ua_checked_at`；`ua_token_version = MAX(...)` |

- `tokenVersion` 在閘門之外用 MAX 套用；`tokenRaised`＝這次把它從**已知的舊值**往上推（第一次同步不算）。呼叫端接著 `revokeAllForUser`（UniCou 自己的 `token_version` +1，所有 access token 立即失效，所有 refresh 作廢）。
- 本地沒有這個人的列：事件**忽略**；他首次登入時由登入結果建立。
- 整批在一個 `db.batch`（讀舊 token 版本、閘門 UPDATE、token UPDATE），重複事件 0 列被寫。

## 4. 請求路徑（`standingGate`，由 `middleware/auth.ts` 與 `routes/live.ts` 兩個 WebSocket 升級呼叫）

`loadAuthUser` 一條 SQL 多選 8 個 `ua_*` 欄與 `ua_state` 的純量子查詢，**0 次額外往返**。之後 `UA_STANDING=mirror` 時：

1. 鏡像從沒同步或 `ua_checked_at` 超過 30 分鐘 → `getStanding` 一次（isolate 內 single-flight：10 個並行請求只 1 次；失敗後 60 秒內不再問）。結果以 RPC 規則套用；`tokenRaised` → 403 `errSessionRevoked`（`claims.tv` 已過期）。
2. `decide(mirror, now)`（純函式，`now` 注入）：
   - `deleted` → 撤銷全部、`errSessionRevoked`。
   - `locked` 且（無期限或 `restricted_until > now`）→ 403 `auth.errAccountRestricted`，`extra` 帶 `kind、reason_code、public_note、expires_at、appeal_url`。**不論鏡像多舊，已知的鎖定不會因為 RPC 失敗或過期而解除**；只因它自己的 `expires_at`（本地時鐘）或更新的快照而結束。
   - 本地 `is_banned`／`is_active` 仍在前一步判斷，與平台鎖定取**聯集**（解除其一不會誤開放另一個）。
   - 條款：`ua_terms` 與 `ua_state` 的現行版本都已知且不相等 → 先 `getStanding` 確認一次（使用者可能在帳號中心接受過，那不發事件）；仍不相等才 403 `errTermsRequired`；`pendingTerms` 的路由（`GET /me`、`POST /me/terms` 等）不擋也不問。現行版本未知（`ua_state` 無列）視為未過期。**UniCou 本地的條款閘（`POLICY.TERMS_VERSION`）照舊，兩個閘都要過**；UniAuth 的條款只是多一道。
3. 員工權力（見 §5）：沒有成功 RPC 超過 6 小時（`STANDING_GRACE`）→ 權力歸零，其他功能照常。

匿名請求：0 讀、0 RPC。

## 5. 員工權力：`ua_staff` → UniCou 的 `role／adminScope／schoolId`

`UA_STANDING=mirror` 時，**admin 只來自 UniAuth**（本地 `users.role='admin'` 沒有 UniAuth 背書就是一般學生；teacher／ta／student 仍是 UniCou 本地的概念，不動）：

| UniAuth 快照（`unicou.*` 權限，不休眠、roles 非空、6 小時內有成功 RPC） | UniCou |
| --- | --- |
| `permissions['unicou.admin'].global` | `admin`／`platform`（`schoolId` 沿用本地值） |
| 否則 `permissions['unicou.school_admin'].schools` 非空 | `admin`／`school`；學校＝本地 `school_id`（若在清單內），否則清單排序後第一個 |
| `dormant`、roles 空、鎖定、超過寬限 | 無權力 |

- **假設（未驗證）**：UniAuth 的學校 id 與 UniCou `schools.id` 同一空間。UniAuth 的遷移工具（`migrate/staff-roles.ts`）直接拿 UniCou 的 `users.school_id` 當 `unicou_school_admin` 的 scope、並要求它存在於 UniAuth 學校註冊表，所以遷移過的資料成立；之後新增學校時兩邊要同步（待 05 §14 的學校主檔決定）。
- 與 05 的衝突：05 §5 寫「校方管理員由 admin 指派的 `school_id` 仍是 UniCou 本地權限」。本批在 `mirror` 模式改為 UniAuth 授權（任務要求），05 該句需在實作學校驗證時一併更新。
- `/me` 顯示的 `role`／`admin_scope`／`school` 也用同一套（`loadMe`），所以管理後台看到的與 API 判斷一致。
- 後台 `PATCH /admin/users/:id`：`mirror` 模式下改 admin 角色／`admin_scope`（含降級）回 409 `admin.errStaffAtUniauth`；校方管理員「不能動其他管理員」的檢查另外看目標的 `ua_staff`（它的本地 role 可能還是 student）。
- **admin 的第二因素（A5／A6 的決定，使用者可推翻）**：`mirror` 模式下 `requireSecondFactor` **直接放行**。理由：UniAuth 在 production 對每個持有員工角色的帳號強制 `passkey_required`、沒有 passkey 的員工角色休眠（沒有權力），且 UniCou 的 token 只能經 UniAuth 的登入簽發，所以「有權力」已蘊含「這個登入用過 passkey 或託管頁二步驟」（UniAuth docs/08 A2、D.2）。**不做 UniCou 端的 admin passkey**。`local` 與 `legacy` 模式照舊（`ADMIN_PASSKEY_REQUIRED`、本地 passkey 都不動）。非 production 的 UniAuth 不強制 passkey，所以本機開發的 admin API 沒有第二因素。

## 6. Refresh（`rotateRefresh`）

輪替前呼叫 `getStanding` **剛好一次**（寬限期重放與「輸掉輪替競爭而重來」那條路徑不重複呼叫）：

- 成功：套用快照、更新顯示資料（名稱／Email／語言有差才寫一列）；`deleted／not_found` → 撤銷 family、`errSessionRevoked`；`locked` → 撤銷 family、`errAccountRestricted`；`tokenRaised` → 撤銷全部。
- 失敗（例外、`!ok`、binding 缺）：**不寫任何東西**，用鏡像判斷——已知的鎖定仍拒絕，其餘照常輪替。
- **這在 `legacy` 模式也是新行為**（HEAD 的 refresh 完全不問 UniAuth）：`legacy` 下 refresh 現在會因 UniAuth 回報鎖定而拒絕，也會因 `tokenRaised`（例如在 UniAuth 改了密碼）撤銷全部 UniCou session。理由是鏡像要維持新鮮，而這兩件事都是 UniAuth 已經在做的撤銷。`local` 不問。
- **例外**：UniAuth 回 `not_found`（`AUTH_BACKEND` 還是 local 時建立的 family，UniCou 自己的 id 不是 UniAuth 的 id）：`legacy` 下照常輪替（與 HEAD 相同），只有 `mirror` 才撤銷。

## 7. 登入與 write-through

- `mirrorUser(env, user, standing)`：先建立／更新本地列，**再**套用登入結果的 `standing`，最後才讀回列，所以隨後簽的 session 用的是套用後的 `token_version`（UniAuth 密碼變更後的第一次登入不會立刻 `errSessionRevoked`）。登入後第一個請求 0 RPC。`startUniauthSession` 另外對鏡像已知的平台限制回 `errAccountRestricted`。
- `acceptInUniauth` 對 `acceptConsents` 回應中的 `standing` 做 RPC 規則的套用：接受條款後下一個請求不必等事件。
- UniAuth 的拒絕：`unwrapAuth` 把 `auth.errAccountRestricted` 的 `reasonCode／publicNote／expiresAt／appealUrl` 轉成 snake_case 放進 `extra`；`auth.errStaffPasskeyRequired`（409）原樣通過。

## 8. 事件（`queues/uniauthEvents.ts`）

`account.locked／unlocked`、`sanction.created／lifted`、`standing.changed`、`staff.changed`、`school.*`：全部 `applyStanding('event')`，**不用 KV 去重**（版本閘門讓它們冪等）；`tokenRaised` 才 `revokeAllForUser`（`mirror` 模式；`legacy` 模式保留舊規則：`account.locked` 一律撤銷）。`consent.changed` 帶 `publishedAt`，合併進 `ua_state`。`account.deleted`、`account.merged` 保留 KV 去重與原邏輯。沒有 `standing` 的事件（UniAuth 在 `UA_STANDING=legacy` 或舊 outbox）：`account.locked` 照舊撤銷，其餘忽略。

## 9. `UA_STANDING` 旗標（env，預設 `legacy`）

| 值（僅 `AUTH_BACKEND=uniauth`） | 請求路徑 | 備註 |
| --- | --- | --- |
| `legacy`（預設，影子模式） | 與鏡像之前完全相同：本地角色、本地停權；**0 RPC**。鏡像仍由登入、refresh、事件維持，並有 1% 取樣把「鏡像會得出的結果」與本地結果比較，不同就 `console.warn('[standing] mismatch', …)`（不含處分文字，只有 id／角色／是否拒絕） | 比對無 I/O |
| `mirror` | 鏡像決定（§4、§5） | 回滾：改回 `legacy`（欄位只加不刪） |

切換順序依 UniAuth docs/11 §11：先套 `0003`、部署（`legacy`）→ 觀察 mismatch log → 切 `mirror`。**切換前**，所有現有 UniCou admin 必須已經在 UniAuth 有 `unicou_admin`／`unicou_school_admin`（用 UniAuth 的 `migrate/staff-roles.ts`），否則切換當下他們變成一般學生。

## 10. 錯誤碼與語言

新碼：`auth.errAccountRestricted`（403）、`auth.errStaffPasskeyRequired`（409）、`admin.errStaffAtUniauth`（409）。`api/error-codes.json` 與 `app/test/fixtures/error-codes.json` 已更新；App 的 `app_zh.arb`／`app_en.arb`（UniCou 只有這兩種語言）與 `check_error_codes.dart` 通過；後台 `errors.ts`＋`i18n-en.ts`。受限時登入畫面（App 的 `ErrorBanner`、後台登入頁）除了訊息還顯示 `public_note`、到期時間、申訴聯絡方式（有才顯示）。

## 11. 請求路徑 UniAuth RPC 數（「之前」由讀 HEAD 的程式確認；「之後」由 `api/test/services/standing.test.ts` 用計數的 `UNICOU_AUTH` fake 量得）

| 情境 | 之前 | 之後（`mirror`） |
| --- | --- | --- |
| 一般使用者 100 個請求 | 0 | **0** |
| admin 100 個請求 | 0 | **0** |
| 匿名 | 0 | 0 |
| 鏡像過期後 10 個並行請求 | 0 | **1**（single-flight） |
| UniAuth 掛掉、鏡像過期 | 0 | 1（之後 60 秒內 0） |
| 一次 refresh | 0 | **1** |
| 登入後的第一個請求 | 0 | 0 |

「之前」是 0 的原因：HEAD 的 `api/src` 裡**沒有任何** standing RPC 呼叫（`checkSession`、`getStaffScopes` 只有 UniAuth 文件提到，UniCou 的 `lib/uniauth.ts` 沒有宣告），所以這是**新接線，不是減少**；代價是撤銷延遲從「只有本地停權」變成「事件遞送（數秒）、事件遺失時最多一個 access token 壽命（15 分鐘）」，換來 UniAuth 的鎖定與員工撤銷在 UniCou 生效。

## 12. 沒有驗證的

- 正式 D1 與真實的 UniAuth service binding（測試用 fake；`getStanding` 的真實回應形狀以 UniAuth `rpc/types.ts` 為準，未在兩邊連跑）。
- **production 員工登入缺口（Web 後台已補，見 §13；App 未做）**：production 的員工帳號被強制 `passkey_required`，其 UniCou 密碼／Google／Apple 登入會得到 `auth.errSecondFactorRequired`。後台現在有託管頁登入（§13）。**Flutter App 沒有**這條路：員工若要在 App 以 admin 身分操作，需先做 §13.6 的設計；在那之前，admin 工作只在 Web 後台進行。
- 本地 `POLICY.TERMS_VERSION` 與 UniAuth 條款版本是兩套；兩個閘都過才放行。要不要合併成一套沒有決定。
- 本地 passkey（`routes/passkeys.ts`）仍在；`mirror` 模式下對 admin API 不再有作用。何時移除是 A6，待決。
- 條款確認在 UniAuth 掛掉時：請求路徑的失敗記憶（60 秒）也適用，所以條款過期的使用者在停機期間不會每個請求打一次 RPC（他們被擋住，直到 UniAuth 回來）。
- `ua_staff` 的 school id 與 UniCou `schools.id` 同一空間只是假設（§5）。
- `getStanding` 的 `not_found`：請求路徑當成「問不到」（沿用鏡像）；refresh 當成撤銷。

## 13. 託管頁登入（UniAuth 的 `/account/authorize`，`require=passkey`）：admin 在 production 的登入路徑

> 狀態：**API 與 Web 後台已實作並有測試**（`api/test/routes/auth.uniauthHosted.test.ts`，30 個測試）。對應 UniAuth `docs/08-account-boundary.md` §D.1，實作照 UniBooks `server/src/services/accounts/uniauthHosted.ts`。只在 `AUTH_BACKEND=uniauth`（其餘 404）。**App（Flutter）沒做**，設計見 §13.6。

### 13.1 流程

1. 後台登入頁（`/admin/login/`）在 `GET /config` 的 `uniauth_hosted` 為真時多一個「用 CycleUni 帳號登入（通行密鑰）」連結，指到 `GET /api/v1/auth/uniauth/start?require=passkey&next=<後台路徑>`。
2. **start**：產生 `state`、PKCE verifier、`nonce`，連同 `next`、`require` 旗標與 10 分鐘到期封成**一個簽章 cookie** `__Host-uc_ua`（HttpOnly、Secure、`SameSite=Lax`、`Path=/`、無 Domain；不寫 D1／KV；MAC 金鑰＝HKDF(`SECRET_KEY`, `unicou/uniauth-hosted`)）。302 到 `UNIAUTH_AUTHORIZE_URL?client_id=unicou&redirect_uri=<本站>/api/v1/auth/uniauth/callback&state&code_challenge&code_challenge_method=S256&nonce&require=passkey`。`Lax` 是必要的：從 cycleuni.com 回來是頂層導覽，`Strict` 不會帶 cookie。
3. UniAuth 託管頁在 cycleuni.com 自己的 origin 做 passkey（不需要 Related Origin Requests，Firefox 可用），帶 `code`＋`state` 回到 callback。
4. **callback**：先在回應中清掉 `__Host-uc_ua`（用不用得上都清）；驗 cookie（MAC、到期、`state` 常數時間比對）→ 有 `error` 參數就拒絕 → **一次** `exchangeCode({code, codeVerifier, redirectUri})` → 比對 `ctx.nonce` → `require=passkey` 時 `ctx.amr` 必須含 `passkey`（UniAuth 的 authorize 本來就會擋，這裡再驗一次）→ `mirrorUser`（standing write-through，`tokenVersion` 升高就撤銷舊 session）→ `syncConsent` → `startUniauthSession`（本地停權／`is_active`、`assertMirrorUsable` 的平台限制、session family、`auth.login` 稽核，`client='web'`）→ 設定 web session cookie → 302 到 cookie 裡的 `next`。
5. 失敗一律 302 到 `<登入頁>?sso_error=<錯誤碼>`（學校 SSO 同一慣例）。登入頁：`next` 在 `/admin` 底下時是 `/admin/login/`，否則（含 cookie 無效時）是 App 的 `/login`。

### 13.2 安全性質（各有一個測試，且拿掉守衛會變紅）

- **開放重導向**：`next` 只收站內路徑（單一前導 `/`、非 `//`、非 `/\`、無反斜線與控制字元、≤512）；否則 `/`。`next` 只從**簽章 cookie** 讀，callback 網址上的 `next` 被忽略；改 cookie 內容會讓 MAC 失敗。
- **state／login CSRF**：cookie 綁定發起的瀏覽器；`state` 不符、無 cookie、偽造、過期（10 分鐘）一律 `auth.errUniauthSignInFailed`，且**不呼叫 UniAuth**。
- **重放**：cookie 是無狀態的，所以**重放由 UniAuth 的一次性 code 擋下**（再加 `nonce`），不是靠這個 cookie；重放時 UniAuth 回 `auth.errInvalidCode`，UniCou 不簽第二個 session（有測試，fake 的 code 同樣是單次）。
- **不洩漏**：`sso_error` 只會是固定幾個碼——`auth.errAccountRestricted`、`auth.errAccountDisabled`、`auth.errSecondFactorRequired`、`auth.errStaffPasskeyRequired`（可行動的拒絕），其餘（state、nonce、code 被拒、鏡像衝突、UniAuth 掛掉、未知碼）都是 `auth.errUniauthSignInFailed`。限制的細節（`public_note`、`expires_at`、`appeal_url`）**不放在網址**；非預期錯誤只寫 log（`console.error`，不含 UniAuth 的文字）。登入頁只顯示白名單內的碼，網址不能讓它顯示別的字。
- **平台限制／本地停權**：重用既有 `startUniauthSession`，所以 UniAuth 的鎖定（`exchangeCode` 回 `auth.errAccountRestricted`）、鏡像已知的鎖定（即使 UniAuth 回的快照版本較舊也不被洗掉，有測試）、本地 `is_banned`／`is_active=0` 都拒絕，不發 session。
- **請求路徑成本**：start 0 次 RPC；callback 1 次（`exchangeCode`）；其後沒有額外 RPC（鏡像由 `exchangeCode` 的 `standing` 寫入，登入後第一個請求 0 RPC）。

### 13.3 UniAuth 端需要的設定（營運）

在 UniAuth 的 `unicou` client 登記 callback 為 `redirect_uri`（精確相等，UniAuth 只認登記過的）：

```
GET   /admin/clients                         # 先讀目前的 redirectUris
PATCH /admin/clients/unicou
{ "redirectUris": [ ...現有的全部..., "https://unicou.app/api/v1/auth/uniauth/callback" ] }
```

production 的 `redirect_uri` 精確為 `https://unicou.app/api/v1/auth/uniauth/callback`（UniCou 網站與 API 同在 `unicou.app`；路徑來自 `routes/uniauthHosted.ts` 掛在 `/auth/uniauth` 的 `GET /callback`）。UniAuth 的 `unicou` client 同時要有 `allowedOrigins` 含 `https://unicou.app`（passkey 的 RPC origin 與 `/.well-known/webauthn` 相關來源）；兩者都是 D1 資料列，不在程式碼裡，見 UniAuth `docs/04-deployment.md` §5.1。

**`redirectUris` 是整個陣列取代**（UniAuth `patchClient` 對沒送的欄位才保留原值），所以一定要先 GET、把現有項目一起送回去。需要 `clients.write` 權限。每個環境（production、`wrangler dev`）的 origin 各登記一條；UniCou 的 App／後台／API 是同一個 Worker、同一個 origin，callback 的 origin 取自請求本身（`selfOrigin`），所以不用設定。
UniAuth 的 `redirect` 規則：https（`http` 只允許 localhost／127.0.0.1）、不含 `#` 片段、不是 `javascript:` 等非 App scheme；一個 client 最多 20 條。

### 13.4 環境變數與 secret

| 名稱 | 種類 | 說明 |
| --- | --- | --- |
| `AUTH_BACKEND=uniauth` | var | 開關；`local` 時兩個端點 404、`/config.uniauth_hosted=false`（後台不顯示按鈕） |
| `SECRET_KEY` | secret（既有） | ≥32 字元；cookie 的 MAC 金鑰由它導出（info `unicou/uniauth-hosted`）。**換 SECRET_KEY 會讓進行中（10 分鐘內）的託管登入失效**，無其他影響 |
| `UNICOU_AUTH` | service binding（既有） | `exchangeCode` 走這個 |
| `UNIAUTH_AUTHORIZE_URL` | var，**選用** | 預設 `https://cycleuni.com/account/authorize`；本機開發可指到本機的 UniAuth。必須 https（development／test 允許 localhost 的 http），否則 start 回 503 |

沒有新增 secret、migration、binding。

### 13.5 切換清單（admin 在 production 切 `UA_STANDING=mirror` 之前）

1. UniAuth 端：每位 UniCou admin 已有 `unicou_admin`／`unicou_school_admin`（`migrate/staff-roles.ts`），並已註冊至少一把 passkey（沒有 passkey 的員工角色是休眠的）。
2. UniAuth `PATCH /admin/clients/unicou` 登記 callback（§13.3），只登記 production（本機開發的另記，公開前移除）。
3. 部署 UniCou（`AUTH_BACKEND=uniauth`、`UA_STANDING=legacy`）。確認 `GET /api/v1/config` 的 `uniauth_hosted` 為 `true`。
4. 在 **production** 用測試帳號（尚未公開時，UniAuth docs/04 §9）以一個真的 admin 角色從 `/admin/login/` 走一遍：進 UniAuth 頁、做 passkey、回到後台且 `GET /me` 的 `role` 為 `admin`。同時用被鎖定／被本地停權的測試帳號各走一次，確認回到登入頁並顯示限制訊息。
5. production 重複第 4 步（用 admin 自己的帳號），確認可登入。
6. 觀察 `[standing] mismatch` log 安靜後才切 `UA_STANDING=mirror`；**未完成第 4～5 步就切 mirror，admin 會登不進來**。
回滾：把 `AUTH_BACKEND` 或 `UA_STANDING` 改回舊值即可；cookie 與端點都沒有 D1 狀態。

### 13.6 沒有做的與已知限制

- **Flutter App**：沒改程式。App 的 admin 功能在 production 目前只能走 Web 後台。若要做，建議照學校 SSO 的原生流程（`/auth/sso/*`、`com.cycleuni.unicou:/sso`、`ssoHandoffs`）：App 開系統瀏覽器到 `GET /auth/uniauth/start?client=native&code_challenge=<App 的 PKCE>`，callback 驗過後不設 cookie，而是存一筆短效 hand-off 並 302 到 `com.cycleuni.unicou:/sso?code=…`，App 用 `POST /auth/sso/exchange` 的同型端點換 token。需要使用者決定的部分：(a) hand-off 要不要與學校 SSO 共用 `sso_handoffs` 表（要加一欄標示來源）；(b) 原生 App 的 redirect scheme 是否登記在 UniAuth（callback 仍是 https，所以不用登記 custom scheme）；(c) iOS／Android 系統瀏覽器能否完成 passkey（cycleuni.com 的 passkey 在系統瀏覽器上本來就可用）。
- 失敗但 cookie 已失效／不存在時，無法知道是從後台發起的，所以回到 App 的 `/login`（Flutter 登入頁會用 `sso_error` 顯示同一組訊息）。
- 非 admin 的人走完託管流程會得到一般學生 session；後台的 `bootstrap()` 看到 `role != admin` 會登出並回登入頁（既有行為）。
- `astro dev`（4321）與 API（8787）不同 origin：連結指向相對路徑 `/api/v1/…`，callback 也落在 API 的 origin，所以開發時要用 `npm start`（同一個 origin）才走得通。
- **沒有對真實 UniAuth 驗證**：測試的 UniAuth 是 fake（單次 code、回傳 nonce）；真實的 `/account/authorize` 頁、`require=passkey`、`ctx.amr` 內容未連線驗過。
