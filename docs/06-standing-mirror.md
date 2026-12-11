# UniCou：UniAuth standing 鏡像（C1–C3）

> 狀態：**已實作並有測試**（`api/`、`app/`、`admin/`，2026-12-11）。設計來源是 UniAuth 的 `docs/11-standing-sync.md`（§3.3、§7、§9、§13 的 C1–C3），帳號邊界決定見 UniAuth `docs/08-account-boundary.md`。本文只記 UniCou 端**做了什麼、為什麼這樣選、沒驗證什麼**。學校驗證（[05-school-verification.md](05-school-verification.md)）**不在這一批**：快照裡的 `school` 欄位收下但不存。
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
- **admin 的第二因素（A5／A6 的決定，使用者可推翻）**：`mirror` 模式下 `requireSecondFactor` **直接放行**。理由：UniAuth 在 production 對每個持有員工角色的帳號強制 `passkey_required`、沒有 passkey 的員工角色休眠（沒有權力），且 UniCou 的 token 只能經 UniAuth 的登入簽發，所以「有權力」已蘊含「這個登入用過 passkey 或託管頁二步驟」（UniAuth docs/08 A2、D.2）。**不做 UniCou 端的 admin passkey**。`local` 與 `legacy` 模式照舊（`ADMIN_PASSKEY_REQUIRED`、本地 passkey 都不動）。非 production 的 UniAuth 不強制 passkey，所以 staging 的 admin API 沒有第二因素。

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
- **production 員工登入缺口**：production 的員工帳號被強制 `passkey_required`，其 UniCou 密碼／Google／Apple 登入會得到 `auth.errSecondFactorRequired`，而 UniCou **沒有**託管頁登入或 UniAuth passkey 流程（UniAuth docs/08 A4／§D.1 只規劃了 UniBooks 的 fallback）。所以 **UniCou admin 在 production 切到 `mirror` 之前，必須先有這條登入路徑**，否則 admin 登入不了。這是 A5 待決的一部分，本批沒做。
- 本地 `POLICY.TERMS_VERSION` 與 UniAuth 條款版本是兩套；兩個閘都過才放行。要不要合併成一套沒有決定。
- 本地 passkey（`routes/passkeys.ts`）仍在；`mirror` 模式下對 admin API 不再有作用。何時移除是 A6，待決。
- 條款確認在 UniAuth 掛掉時：請求路徑的失敗記憶（60 秒）也適用，所以條款過期的使用者在停機期間不會每個請求打一次 RPC（他們被擋住，直到 UniAuth 回來）。
- `ua_staff` 的 school id 與 UniCou `schools.id` 同一空間只是假設（§5）。
- `getStanding` 的 `not_found`：請求路徑當成「問不到」（沿用鏡像）；refresh 當成撤銷。
