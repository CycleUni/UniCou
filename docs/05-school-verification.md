# UniCou 學校驗證與學校身分（School verification via UniAuth）

> 版本：v0.2（草案，僅規格，尚無程式）｜日期：2026-12-12。v0.2：UniAuth 已停送 SSO 學號（UniAuth `1cba440`，決定 08 P1），本文改為只經 `getSchoolStatus` 讀學校資料，不再讀 `ctx.schoolClaims.studentNo`；見 §15
> 範圍：UniCou 如何使用 UniAuth 的「宣告學校、學校信箱驗證、學生證驗證、校園 SSO 自動驗證」，以及 `api/`、`app/`、`admin/` 要做的事。
> 依據：UniAuth `docs/06-school-verification.md`（以下稱 UA-06；`docs/02-rpc-api.md` 稱 UA-02）、`docs/00-concept.md` §5.2／§5.3、`docs/02-rpc-api.md` §3.6／§5；UniCou 本目錄 `02-SDD.md`（§9.2、§22.10、§22.20、A-07、D-12）、`01-feature-list.md`、`04-admin.md`、`database.md`，以及 `api/src`（`schools`、`users.school_id`、`roster`、`schoolSso`、`uniauthEvents`）、`app/lib`（`features/schools`、`features/auth/account_page.dart`）。
> 與其他文件的關係：本文件**不改** SDD 的課程、名冊、點名等行為；只新增「學校身分從哪裡來」。`AUTH_BACKEND=local` 時一切維持現狀（本文件所有新行為只在 `AUTH_BACKEND=uniauth` 生效）。
> 標記「（需求→UniAuth）」者是 UniAuth 尚未實作、由本文件提出的需求（§7）。「待決」集中在 §14。

## 1. 目標與非目標

**目標**

1. 學校身分只有一個來源：UniAuth。使用者選的學校（宣告）與「證明過屬於該校」（驗證）都在 UniAuth，UniCou 只保留查詢需要的鏡像。
2. UniCou 內「以學校歸屬權限或統計」的地方，能分辨**自稱**與**已驗證**（§3），不再把任何人隨手選的學校當成事實。
3. 使用者可以在 UniCou App 內完成驗證（學校信箱、學校 Google 帳號、學生證），不必離開去別的網站找入口。
4. 校園 SSO 登入成功即視為該校已驗證（需求→UniAuth，§7），這是名冊同步學校最自然的路徑。
5. 不增加學生使用的門檻：驗證**不是**使用 UniCou 的前提。

**非目標**

- 不以驗證限制加入課程、點名、作答、課表可見度（`timetable_visibility` 是好友範圍，與學校無關，SDD §22.13）。文件裡找不到「只有同校才能…」的需求，不新增。
- 不做教師審核：教師仍是 A-07 的自行轉換（`POST /me/become-teacher`），驗證只影響學校歸屬（§3 R2），不影響角色。
- 不在 UniCou 審核學生證。審核在 UniAuth 管理後台（UA-06 §7），UniCou 的 school_admin 沒有審核權（待決 Q4）。
- 不在 UniCou 保存學生證圖片、完整校園信箱、驗證用學號（§9）。
- 不處理 UniCou 的校園 SSO 設定搬到 UniAuth（00-concept §5.2）；那是另一項工作，本文件只依賴它的結果（§7）。
- 不做「第一次登入彈出選學校」的催促（UniBooks 的 `school_prompted_at` 是賣書流程的 UX）；UniCou 不使用 `promptedAt`（待決 Q8）。

## 2. UniCou 現況（本規格要改的起點）

| 事實 | 位置 |
| --- | --- |
| `users.school_id` 由使用者自己選（`PATCH /me {school_id}`）、校方管理員由 admin 指派（`PATCH /admin/users/{uid}`）、校園 SSO 首次登入且尚無學校時帶入 | `services/accounts/profile.ts`、`services/admin/users.ts`、`services/accounts/auth.ts` `applySchoolProfile` |
| 選學校會改變使用者個人課表採用的節次表（個人 → 學校 → 平台預設 → 內建）；若自己擁有的課程的節次超出新學校的節次表，改學校被拒（`schools.validation.unknown` 以外的 `fields.school_id` 錯誤）| `setUserSchool`、`services/periods/periods.ts` |
| school_admin 的所有範圍以 `users.school_id` 判斷：使用者列表／停權／改角色、課程列表（「課程依開課教師的學校歸校」）、總覽與學習預警統計 | 04-admin §2、`services/admin/*`、SDD §22.23 |
| 名冊同步建立的課程有 `courses.school_id`＋`external_key`，不經使用者的學校 | SDD §22.20 |
| `schools` 是 UniCou 自己的表（uuid id、`name`、`periods_json`），平台管理員手動建立 | `db/schema.ts`、`services/schools/schools.ts` |
| 學號是每門課的 `course_members.student_no`（D-12），另有個人預設 `users.default_student_no`（加入課程時帶入）| SDD §8.3 |
| UniAuth 已接：登入（密碼、Google、Apple）、`rebind`、`createInvite`、條款、`account.*` 事件；**沒有**任何學校 RPC，`school.*` 事件被忽略 | `lib/uniauth.ts`、`queues/uniauthEvents.ts` |
| App 是單一 Flutter 專案（iOS、Android、Web），登入走 UniCou API（`signInWithPassword` 等經 API 轉送），沒有 UniAuth 託管頁的內嵌流程 | `app/pubspec.yaml`、`app/lib/features/auth` |

從這些事實得出的問題：**任何人都能把自己設成任何學校**，而 school_admin 的使用者清單、課程清單與統計都信任這個欄位。對學生，這只影響節次表（無害）；對教師，這決定他的課程出現在哪一校的後台與統計裡（可被冒用或灌水）。這是本規格要解決的實際需求。

## 3. 需要「已驗證」的功能（只列文件與程式裡找得到的）

| ID | 功能 | 需要什麼 | 理由與出處 |
| --- | --- | --- | --- |
| R1 | 個人課表節次表、學校選單 | **宣告**即可，不需驗證 | 只影響自己的顯示；SDD §22.10 |
| R2 | 學校後台（school_admin）看到的「課程、教師、統計」歸屬 | 開課教師有**有效驗證**才歸入該校；只有宣告者歸入「未歸屬」，平台管理員仍看得到 | 04-admin §2「學校隔離」：課程依開課教師的學校歸校。防冒用與灌水統計（SDD §22.23 學習預警統計、C-AUTH-07 的導入成果） |
| R3 | school_admin 指派（`admin_scope='school'` ＋ `school_id`） | 平台管理員指派時，後台顯示對方是否已驗證該校；**不強制**（待決 Q3）| 04-admin §4.1；強制會擋掉剛被邀請、尚未驗證的校方人員 |
| R4 | 名冊同步建立的課程（`courses.school_id`）| 不依賴驗證 | 由學校管理員上傳，授權來自管理員身分（SDD §22.20）|
| R5 | 預填學號（**選用**，待決 Q15）| 驗證方式為學生證時，UniAuth 持有經驗證的學號；使用者按「使用已驗證學號」時，API **當下**呼叫 `getSchoolStatus` 讀出並寫入 `default_student_no`，不經授權碼、不另存（§15.2） | D-12：學號是獨立欄位、加入課程時綁定；預填省去手動輸入，不自動覆蓋 |
| R6 | 學校後台使用者列表上的徽章 | 顯示「已驗證／未驗證」 | 讓 school_admin 知道名單中誰經過證明 |

**不需要驗證的**：加入課程（加課碼、名冊邀請）、點名、作答、討論、好友、課表可見度、推播。這些維持現狀。

由此定義兩個層級：

- **宣告學校**（declared）：`users.school_id`，UniAuth 的 `user_schools`。
- **驗證學校**（verified，live）：UniAuth `school_verifications` 有效列（`active` 且未過 `expiresAt`）。UniCou 鏡像為 `users.verified_school_id` ＋ `users.verified_expires_at`，「有效」＝ `verified_school_id IS NOT NULL AND (verified_expires_at IS NULL OR verified_expires_at > now)`。**過期不會有事件**（UA-06 §2.2），所以判斷一律在查詢時比對 `verified_expires_at`，不靠事件、不需排程。

## 4. 使用的 UniAuth 能力

| 能力 | UniCou 用在哪 | RPC／事件 | 備註 |
| --- | --- | --- | --- |
| 學校主檔 | 平台管理員從主檔挑學校加入 UniCou；選單顯示名稱 | `listSchools({regionCode?, since?})`、`getSchool`、`matchSchoolByEmail`；事件 `school.changed` | 00-concept §5.3；`since` 增量，含停用 |
| 宣告學校 | 帳號頁「學校」 | `declareSchool({userId, regionCode, schoolId \| null})`（UniCou 不使用 `skip`）| 有有效驗證的地區不能改別校或清除（`school.errLockedByVerification`）|
| 校園信箱驗證 | 帳號頁「驗證我的學校」 | `startSchoolEmailVerification({userId, eduEmail?, regionCode?, locale})`；連結落在 UniAuth 託管頁 `cycleuni.com/account/verify-school-email`，由頁面呼叫 `confirmSchoolEmail`（UniCou 不呼叫）| 登入信箱即校園信箱且已確認時立即驗證，不寄信；省略 `eduEmail` ＋ `regionCode` ＝續期 |
| 校園 Google 帳號驗證 | 同上，App 已有 Google 登入 | `verifySchoolEmailWithGoogle({userId, credential, nonce})` | 需 UniAuth `clients.google_audiences` 含 UniCou 各平台的 audience（上線前核對）|
| 學生證驗證 | 該校開放時的第三種方式 | `submitStudentIdVerification`、`cancelStudentIdVerification`；結果由事件 `school.student_id_decided` 通知 | UniAuth **不知道**哪些學校開放：UniCou 先查自己的 `schools.allows_student_id_verification`（§6）|
| 解除綁定 | 帳號頁 | `unbindSchoolVerification({userId, regionCode})` | 宣告學校保留 |
| 查詢狀態 | 自己的畫面、鏡像刷新、R5 | `getSchoolStatus({userId, regionCode?})` | 回完整資料（含 `eduEmail`、`studentNumber`、學生證申請），**只在使用者操作時呼叫**（呼叫點與儲存規則見 §15）|
| 批次查詢 | **v1 不用**；日後名冊頁顯示成員徽章時才用 | `getSchoolStatuses`（≤200，只含有效驗證、不含信箱與學號）| 見 §9 隱私 |
| 校園 SSO 自動驗證 | 校園 SSO 登入者 | UniAuth 在 SSO 回呼時自行建立驗證，UniCou 只收到 `school.verified`（不從授權碼讀任何學號）| **尚未實作**，需求見 §7 |
| 事件 | 保持鏡像最新 | `school.verified`、`school.verification_revoked`、`school.declared`、`school.student_id_decided`、`school.changed` | §8 |

地區：UniAuth 的驗證以 `regionCode` 分開。UniCou 的學校 id 帶地區前綴（`TW-NTU`），v1 只支援部署設定 `SCHOOL_REGIONS`（預設 `TW`）列出的地區，鏡像只存其中符合 `schools` 表者（待決 Q9：香港）。

## 5. 資料歸屬

| 資料 | 擁有者 | UniCou 保存 |
| --- | --- | --- |
| 學校主檔（名稱、翻譯、網域、啟停用）| UniAuth | `schools.name` 為快取；只有 UniCou 啟用的學校才有列 |
| 宣告學校 | UniAuth `user_schools` | `users.school_id`（鏡像，仍是節次表與 school_admin 範圍的查詢欄位）|
| 驗證（學校、方式、到期）| UniAuth `school_verifications` | `users.verified_school_id`、`users.verified_expires_at`（鏡像）|
| 校園信箱、驗證用學號、學生證圖片、審核 | UniAuth | **不保存**（需要時當下以 `getSchoolStatus` 讀；唯一例外是使用者主動按 R5，寫進他自己的 `default_student_no`，見 §15.2）|
| 節次表 `periods_json`、學校的 roster 來源與同步紀錄、`courses.school_id`／`external_key`、`course_members.student_no`、`default_student_no`、學校後台權限 | UniCou | 留在 UniCou（00-concept §5.2「留在產品」）|
| 學生證驗證是否開放 | UniCou（產品政策，UA-06 §1）| `schools.allows_student_id_verification INTEGER NOT NULL DEFAULT 0` |

`users.school_id` 的寫入權移交：`AUTH_BACKEND=uniauth` 時，使用者的選擇一律先呼叫 `declareSchool`，成功後才寫鏡像（§6 的流程）；SSO 首次登入帶學校的路徑（`applySchoolProfile`）改為由 UniAuth 處理，UniCou 只讀鏡像。**校方管理員由 admin 指派的 `school_id` 仍是 UniCou 本地權限**（註：`UA_STANDING=mirror` 時校方管理員改由 UniAuth 的 `unicou_school_admin` 授權，見 [06-standing-mirror.md](06-standing-mirror.md) §5，這一句屆時要改）（它代表授權，不是身分宣告），不寫回 UniAuth；兩者不一致時以 admin 指派為 school_admin 範圍、以 UniAuth 宣告為節次表（見待決 Q3 的一致性處理）。

### 5.1 資料表變更（spec）

- `schools.id` 改為 UniAuth 主檔 id（`TW-NTU`），不再用 uuidv7；`users.school_id`、`courses.school_id`、`school_sso`、`school_roster_*` 的欄位型別（TEXT）不變。建立學校改為「從主檔挑」，不再手打名稱（`POST /admin/schools {auth_school_id}`；舊的自由建立在 uniauth 模式關閉）。`ux_schools_name` 保留。
- `users` 新增：`verified_school_id TEXT REFERENCES schools(id)`、`verified_expires_at INTEGER`；索引 `ix_users_verified_school (verified_school_id)`。
- `schools` 新增：`allows_student_id_verification INTEGER NOT NULL DEFAULT 0`。
- `platform_settings` 新增鍵 `school.master_version`（最後同步的主檔版本，供 `listSchools({since})`）。
- 不加 `users.school_prompted_at`。
- **migration**：資料庫目前沒有遠端資料（`api/` 的 `0001_init.sql` 是合併後的單一檔，尚未部署），所以直接改該檔並重建本機資料庫，不寫搬移腳本；若在改檔之前已有任何環境部署過，改為新增 `0003`（重建 `schools` 並以 `UPDATE … SET id` 對應）。

## 6. API（UniCou）

新增皆需登入，`AUTH_BACKEND=local` 時回 404（`common.errNotFound`）。限流沿用 `platformRateLimit`（每項 30/min；學生證上傳 5/min，UniAuth 另有 24 小時 5 次）。每個寫入記稽核（`school.declare`、`school.verify_start`、`school.verify_google`、`school.unbind`、`school.student_id_submit`、`school.student_id_cancel`），details 只放學校 id 與方式，**不放信箱或學號**。

| 方法 路徑 | 用途 | 對應 RPC |
| --- | --- | --- |
| `GET /me/school` | 本人完整學校狀態（見下）；順便刷新鏡像 | `getSchoolStatus` |
| `PUT /me/school {school_id \| null}` | 宣告／清除。取代 uniauth 模式下的 `PATCH /me {school_id}`（後者在該模式忽略 `school_id`，回 400 `common.errValidation` `fields.school_id`）| `declareSchool` |
| `POST /me/school/verification/email {edu_email}` | 寄驗證信，或登入信箱即校園信箱時直接驗證 | `startSchoolEmailVerification`（`locale` ＝ `users.locale`）|
| `POST /me/school/verification/renew` | 續期已綁地址 | 同上（省略 `eduEmail`）|
| `POST /me/school/verification/google {credential, nonce}` | 校園 Google 帳號驗證 | `verifySchoolEmailWithGoogle` |
| `DELETE /me/school/verification` | 解除 | `unbindSchoolVerification` |
| `POST /me/school/student-id`（multipart：`school_id`、`student_number`、`image`）| 送學生證審核；先檢查 `schools.allows_student_id_verification`（否則 403 `school.errStudentIdNotAllowed`，UniCou 自己的碼）、檔案 ≤ 5 MiB、類型 JPEG／PNG／WebP／GIF | `submitStudentIdVerification` |
| `DELETE /me/school/student-id` | 取消審核中的申請 | `cancelStudentIdVerification` |
| `POST /me/school/use-student-number`（選用，Q15）| 把已驗證學號寫入 `default_student_no`（R5；沒有已驗證學號 409 `school.errNotVerified`）。學號只在這個請求內存在記憶體，不進日誌與稽核 | 讀 `getSchoolStatus` |
| `GET /schools`（既有，公開）| 選單；回傳 `{id, name, allows_student_id_verification}` | 本地表 |
| `POST /admin/schools {auth_school_id}`、`PATCH /admin/schools/{id} {allows_student_id_verification}`（平台管理員）| 從主檔加入學校、開關學生證驗證 | `getSchool` |

`GET /me/school` 回應：

```
{ declared: {school_id, name} | null,
  verification: { school_id, name, method: 'email'|'google'|'student_id'|'sso'|'staff', expires_at: number|null, live: boolean } | null,
  student_id_request: { status, reject_reason, school_id, created_at } | null,   // 該地區最新一筆
  can_student_id: boolean,                                                        // 宣告或驗證的學校開放學生證
  verified_student_number: string | null }                                        // 只在本人畫面，且 method 為 student_id；RPC 穿透，不存（§15.2）
```

`PUT /me/school` 的順序：(1) 本地檢查節次表相容（沿用 `setUserSchool` 的檢查，失敗回 400 `fields.school_id` 且**不呼叫** UniAuth）；(2) `declareSchool`；(3) 以 `getSchoolStatus` 的結果寫鏡像（不是用請求值，這樣競態或 UniAuth 拒絕都不會留下分歧）；(4) 作廢課程快取（既有的 `refreshOwnedCourseCaches` 與節次表版本）。

### 6.1 鏡像刷新 `refreshSchoolMirror(userId)`

讀 `getSchoolStatus({userId, regionCode})`（對每個 `SCHOOL_REGIONS`，v1 一個）→ 一次 UPDATE 寫 `school_id`（宣告，且該學校存在於本地 `schools`；不存在則維持 NULL 並記一次警告日誌）、`verified_school_id`／`verified_expires_at`（取 `live` 的那筆）。觸發點：事件（§8）、`GET /me/school`、`PUT/POST/DELETE /me/school*` 成功後。**不在每次登入呼叫**（避免每個登入多一次 RPC；UniAuth 的 `ExchangeResult` 也不帶驗證資料）。登入後鏡像最壞情況落後到下一次事件或使用者開啟學校頁；R2／R3 的判斷都用鏡像，這個落差可接受，且事件是主要路徑。

### 6.2 R2 的實作要求

school_admin 的「課程、教師、統計」歸屬查詢（`services/admin/*`、`statsScope`、`services/alerts` 的學校統計）：條件由 `users.school_id = :school` 改為 `users.verified_school_id = :school AND (verified_expires_at IS NULL OR verified_expires_at > :now)`；`courses.school_id`（名冊同步課程）維持優先。使用者列表與停權（04-admin §2 的 school_admin 範圍）**不改**，仍用 `users.school_id`，列表加欄位 `school_verified: boolean`（R6）。待決 Q2 說明為何不一起改。

## 7. 需求→UniAuth

UniCou 需要而 UniAuth 目前沒有的項目。以下是需求，不是 UniAuth 的設計：

| 編號 | 需求 | 為何需要 |
| --- | --- | --- |
| U-1 | **校園 SSO 登入視為驗證**：SSO 回呼成功且該校 `school_sso` 啟用「IdP 證明在學」（新布林 `asserts_membership`，預設 0）時，在同一個批次 upsert `school_verifications`（新 `method='sso'`，`edu_email` 為 NULL，`student_number` 為 NULL（v0.2：UniCou 不需要；UniAuth 08 P1 已不經授權碼傳學號，IdP 的學號是否寫進驗證列由 UniAuth 決定，見 Q16），`expires_at` ＝ 現在＋2 年，每次 SSO 登入續期）、upsert `user_schools`，並發 `school.verified`＋`school.declared`。`method` 的 CHECK 與 `SchoolMethod` 型別加入 `'sso'`。| 名冊同步學校（C-AUTH-07）的學生與教師才能自動成為已驗證，R2 不會把整所導入學校擋在外面。UniCou 現行的 `applySchoolProfile` 是它**本地**校園 SSO 的路徑（讀本地 claims），與 UniAuth 的 `ExchangeResult.ctx` 無關；UniAuth 的託管登入只讀 `ctx.nonce`／`ctx.amr`，`ctx.schoolClaims` 目前只剩 `affiliation`（§15.4）|
| U-2 | **身分別一併回報**：`ctx.schoolClaims.affiliation`（UniAuth 08 P1 後唯一仍在授權碼 `ctx` 的學校欄位）規範為固定值（`student`／`staff`／`other`）；教師對應值（原 UniCou `teacher_values`）放在 UniAuth `school_sso` 設定，由 UniAuth 判斷後回 | 目前 UniCou 用 `isTeacher(claims, person)` 在本地的欄位對應設定判斷教師；SSO 搬到 UniAuth 後這份設定也跟著搬，UniCou 不該再解析 IdP 的原始 claims。見待決 Q5 |
| U-3 | **`getSchoolStatus` 對 UniCou entrypoint 開放並回 `method='sso'`**（UA-06 §3 已對兩個 entrypoint 開放，這裡只是確認型別）| 型別 |
| U-4 | **事件 `school.verified` 帶 `studentNumber`？不要**。維持只是訊號，UniCou 重讀 `getSchoolStatus` | 隱私：事件在 Queue 中流動，不夾帶學號 |
| U-5 | 上線前確認：UniCou 的 `clients` 列有 `google_audiences`（`verifySchoolEmailWithGoogle` 用）、R2 bucket `uniauth-student-ids` 與 migration `0009` 已套用、`uniauth-events-unicou` Queue 已建立並綁到 UniCou consumer | 部署前置（UA-06 §13、04-deployment）|

## 8. 事件消費

`queues/uniauthEvents.ts` 的 `UniAuthEvent` 型別補上 UA-06 §8 的四個事件；`apply()` 新增：

| 事件 | 處理 |
| --- | --- |
| `school.verified`、`school.verification_revoked`、`school.declared`、`school.student_id_decided` | 若 `userId` 在 UniCou 有列且未刪除 → `refreshSchoolMirror(userId)`；沒有列就略過（ack）。**不把事件當差量套用**（至少一次、無序、可重複；UA-06 §8）。`school.student_id_decided` 另外：不推播、不寄信（UniAuth 已寄信），見待決 Q7 |
| `school.changed {version}` | 與 `platform_settings['school.master_version']` 比；較新則 `listSchools({since})` 逐筆更新本地 `schools.name`（只更新已存在的列；停用的學校不刪除，只標記到下一次管理員處理，見待決 Q6）並寫回版本。KV 的學校清單快取以版本為鍵作廢 |
| `account.merged` 之後 UniAuth 重發的 `school.verified`／`school.declared` | 同上；UniCou 的 `mergeFromEvent` 不搬學校欄位（兩邊的鏡像都由重讀重建）|
| `school.pii_cleared {userId, clearedAt}` | **UniCou 不會收到**：UniAuth 只送給持有校園信箱／學號副本的產品（08 P3，目前只有 UniBooks），而本文件 UniCou 不保存這兩項（§15.3）。收到未知事件照現行規則 ack 略過。**若將來 UniCou 保存任何校園信箱或學號副本**（含 R5 以外的用途），必須先：①UniAuth 把 UniCou 加進該事件的收件者（`PII_MIRROR_PRODUCTS`）；②UniCou `UniAuthEvent` 型別、`apply()` 與測試加入消費者（清除副本，冪等）；③`check-contract.mjs` 的 UniCou `PENDING_EVENTS` 項目移除 |
| `account.deleted` | 既有行為（刪帳號）；鏡像欄位隨 `users` 列 |

已有的 `eventId` 去重（KV 2 天）沿用。處理失敗 `msg.retry()`（RPC 暫時不可用就重試）。

## 9. 隱私與安全

- **保存最小化**：UniCou D1 只有宣告學校 `school_id`、`verified_school_id` 與 `verified_expires_at`（§15.2）；不存信箱、學號（除非使用者按「使用已驗證學號」，寫入他自己的 `default_student_no`，等同手動輸入；`GET /me/school` 回給本人的 `verified_student_number`／信箱只是 RPC 的穿透，不寫 D1、KV、日誌）、圖片、審核理由。`student_id_request.reject_reason` 只在 `GET /me/school` 即時轉送給本人，不存。
- **學生證圖片**：只經過 `POST /me/school/student-id` 的 Worker 記憶體，直接轉給 UniAuth；不寫 R2、不寫 KV、不進日誌或稽核（日誌過濾 multipart 本體，錯誤訊息不含檔名）。上傳前檢查大小與副檔名／魔術位元組（UniAuth 會再驗），UniAuth 的 5 MiB 上限比 UniCou 其他圖片的 10 MB（D-15）小，App 端上傳前縮圖壓成 JPEG。HEIC 不被 UniAuth 接受，App 必須轉檔。
- **誰看得到驗證資料**：本人完整看到自己的；school_admin／admin 在使用者列表只看到「已驗證」布林與學校；其他同學、教師、助教一律看不到。名冊頁**不**顯示成員的驗證徽章（v1 不使用 `getSchoolStatuses`）。
- **日誌與稽核**：`audit_events` 的 `details` 不含信箱、學號。錯誤日誌不記 `edu_email`。
- **防列舉**：`school.errEmailTaken` 會告訴呼叫者「這個校園信箱已被使用」，這是 UniAuth 既有行為（UA-06 §4.1），UniCou 照轉；限流在 UniAuth 與 UniCou 各一層。
- **信任模型**：`userId` 由 UniCou 擔保（與 `acceptConsents`、`changePassword` 相同），所以所有路由必須用 `getAuth(c).userId`，**不接受 body／query 的 userId**。這組路由都不要求「近期登入」（`requireRecentSignIn`）：它們只改自己的學校標章，不涉及密碼或登入方式。
- **帳號刪除與合併**：UniAuth 刪除時連同驗證與學生證一併刪（UA-06 §5）；UniCou 刪帳號時鏡像欄位隨列消失，沒有殘留。合併由重發事件對齊（§8）。
- **圖片外洩風險**：UniAuth 不會把圖片回給任何產品，UniCou 這邊也不提供檢視；審核者在 UniAuth 後台看（需 passkey）。

## 10. App（Flutter，iOS／Android／Web 同一份）

沿用現有「帳號」頁的「學校」區塊（`AccountSection.school`、`features/schools/school_settings.dart`），擴充成下列畫面。新增檔案放 `app/lib/features/schools/`。

| 畫面 | 內容 | 進入點 |
| --- | --- | --- |
| S1 學校（既有，擴充）| 目前宣告的學校（點開選單）＋**狀態卡**：未驗證／驗證中（學生證審核中）／已驗證（學校、方式、到期日）／已過期；按鈕「驗證我的學校」「續期」「解除驗證」| 帳號頁 → 學校 |
| S2 選擇驗證方式 | 底部面板：「學校信箱」「學校 Google 帳號」「學生證」（僅 `can_student_id`）。尚未選學校時先提示選學校 | S1 |
| S3 學校信箱 | 輸入校園信箱 → 送出。結果：①「已寄出」提示頁（信箱、重寄冷卻 60 秒、「連結會開啟 CycleUni 頁面，完成後回到 UniCou」）；②登入信箱本身就是校園信箱：直接顯示已驗證。錯誤對照 §12 | S2 |
| S4 學校 Google 帳號 | 觸發 Google 登入（沿用既有 `google_sign_in`，nonce 由 API 簽發的方式與登入相同），成功顯示已驗證 | S2 |
| S5 學生證 | 學號輸入、選相片或拍照（`image_picker`，轉 JPEG、長邊 ≤ 2048、品質 85）、預覽、隱私說明（「只供審核，審核後立即刪除」）、送出 | S2 |
| S6 審核狀態 | `pending`：說明＋取消申請；`rejected`：顯示理由與「重新申請」；`approved` 即 S1 已驗證 | S1 狀態卡 |
| S7 解除驗證確認 | 對話框：說明宣告學校會保留 | S1 |
| S8 到期提醒橫幅 | 到期前 30 天在 S1 顯示「續期」（UniAuth 另寄提醒信）| S1 |
| A1 管理後台：使用者列表 | 加「學校」「已驗證」欄與篩選；school_admin 範圍不變 | `admin/` |
| A2 管理後台：學校設定 | 平台管理員：從主檔加入學校、開關「開放學生證驗證」 | `admin/` |

回到 App 的方式：信件連結在 UniAuth 頁面完成後，頁面的「回到產品」連結（UA-06 §6）指向 UniCou 站台；App 在前景恢復（`AppLifecycleState.resumed`）與 S1 的下拉重整時呼叫 `GET /me/school`。事件到達前，狀態可能晚一步；因此 S3「已寄出」頁有「我已完成驗證」按鈕直接重新讀取。深連結（`com.cycleuni.unicou:/school`）是否需要見待決 Q10。

資料層：`schools_repository.dart` 加 `SchoolStatus` 模型與上述 8 個呼叫；錯誤碼進 `error_messages.g.dart`（由 `api/error-codes.json` 產生）與 `l10n`（`app_zh.arb`、`app_en.arb`）。圖片轉檔在 `shared/` 的既有圖片工具（若無則新增）。

### 10.1 使用者流程

1. **新使用者，非校園 SSO**：登入 → 帳號 → 學校 → 選學校 → 「驗證我的學校」→ 學校信箱 → 收信按連結（在瀏覽器開 CycleUni 頁）→ 回 App，狀態卡變「已驗證」。
2. **登入信箱就是校園信箱且已確認**：S3 送出後立即已驗證，沒有信。
3. **校園 SSO 登入**（U-1 完成後）：登入即已驗證，S1 直接顯示已驗證；不需任何操作。U-1 完成前，SSO 登入者只有宣告。
4. **沒有校園信箱**（交換生、畢業校友、校外教師）：學生證（該校開放才有）→ 上傳 → 審核中 → 收到 UniAuth 的信與（事件後）狀態更新。
5. **教師**：同學生；驗證後其課程歸入該校的後台與統計（R2）。
6. **換學校**：有有效驗證時，S1 的選單鎖定並說明「請先解除驗證」（API 回 `school.errLockedByVerification`）。
7. **到期**：S8 橫幅 → 續期（寄信到已綁地址）。

## 11. 快取與副本策略

UniCou 目前沒有任何遠端資料，所以取最小方案：

- **只複製查詢需要的**：宣告學校與驗證學校／到期（§5）。學校名稱以本地 `schools.name` 為快取，不另建 KV（學校列表本來就在 D1）。
- **不快取 `getSchoolStatus`**：它只在使用者主動開學校頁與事件處理時呼叫，量小。
- **主檔**：`listSchools` 只在「平台管理員加入學校」與 `school.changed` 時呼叫；不做背景輪詢。
- **UniAuth 暫時不可用**：事件處理重試；`GET /me/school` 失敗時回 503 `common.errUnavailable` 並附上最後的鏡像值（`stale: true`，App 顯示「暫時無法更新」）；R2／R6 的判斷只讀鏡像，不受影響。
- **不做**：定期全量對帳（鏡像落差靠事件與使用者開啟學校頁修復；若觀察到落差，再加每日對帳，見 §13 的指標）。

## 12. 錯誤碼對照

`unwrapAuth` 目前把未知碼變成 `common.errUnavailable`（`RENAMED` 之外）。下列碼要加入 `api/src/lib/errors.ts` 的 `ERROR_CODES`、`api/error-codes.json`、`app` 的 `error_messages.g.dart` 與兩個語系的文字。HTTP 狀態沿用 UniAuth `Result.status`；UniCou 不改寫語意（UniAuth `docs/02-rpc-api.md` §2.1，下稱 UA-02）。

| UniAuth 碼 | UniCou 的處理 | App 文案（意思）|
| --- | --- | --- |
| `school.errNotSupported` | 原碼 | 這個信箱網域沒有對應的學校 |
| `school.errUnknownSchool` | 原碼 | 這所學校不存在或已停用 |
| `school.errEmailTaken` | 原碼 | 這個校園信箱已被其他帳號使用 |
| `school.errAlreadyVerified` | 原碼 | 你已經驗證過這個地區的學校 |
| `school.errNotVerified` | 原碼 | 目前沒有有效的驗證 |
| `school.errPending` | 原碼 | 已有一筆審核中的申請 |
| `school.errNoPending` | 原碼 | 沒有審核中的申請可取消 |
| `school.errInvalidStudentNumber` | 原碼 | 學號格式不正確（英數與連字號，4～20 字）|
| `school.errLockedByVerification` | 原碼 | 已驗證學校，換學校請先解除驗證 |
| `school.errNoEmailToRenew` | 原碼 | 沒有可續期的信箱 |
| `school.errImageType`、`school.errImageInvalid`、`school.errImageTooLarge`（413）| 原碼（UniCou 先擋大小與類型，通常不會走到）| 圖片格式不支援／無法讀取／超過 5 MB |
| `school.errGoogleDomain` | 原碼 | 這個 Google 帳號不是此學校的帳號 |
| `auth.errEmailUnverified`、`auth.errIdTokenInvalid` | 既有 `RENAMED`（Google）| 沿用 |
| `common.errThrottled` | 原碼 | 太頻繁，請稍後再試 |
| `common.errValidation`（`fields.eduEmail`）| 原碼 | 請輸入單一有效的信箱 |
| `common.errNotFound`（使用者不存在）| 原碼 | — |
| `common.errForbidden`（產品被停用）| 原碼 → 503 `common.errUnavailable` 並告警 | 暫時無法使用 |
| `auth.errTokenInvalid`、`school.errAlreadyDecided`、`school.errStudentNumberTaken` | 不會由本文件的 RPC 回傳（託管頁與後台用）| — |
| UniCou 自有：`school.errStudentIdNotAllowed` | 403（該校未開放學生證驗證）| 這所學校目前不開放學生證驗證 |

## 13. 測試、上線與遷移

### 13.1 遷移

無資料遷移：UniCou 沒有遠端資料，使用者的驗證都是新建立。唯一的結構變更見 §5.1。UniBooks 的遷移（UA-06 §10）與 UniCou 無關。

### 13.2 測試計畫

API（`api/test/`，沿用 `test/services/uniauthSignIn.test.ts` 的 fake `UNICOU_AUTH`）：

- 每條 `/me/school*` 路由：轉送的 RPC 與輸入（含 `userId` 取自登入者，不取自請求）、`locale` ＝ `users.locale`（`zh-TW`／`en`；與 UniAuth 的信件語言規則一致，見 UniAuth 文件的「語言」段）。
- `PUT /me/school` 順序：節次表不相容時不呼叫 `declareSchool`；`declareSchool` 被拒（`school.errLockedByVerification`）時鏡像不變；成功後鏡像取自 `getSchoolStatus` 而非請求。
- 鏡像：`live` 判斷的邊界（`expires_at` 剛好等於 now、NULL、過去）；學校不在本地表時 `school_id` 維持 NULL 不報錯。
- R2 查詢：只宣告的教師不出現在該校的課程與統計；有效驗證的出現；驗證過期後消失；名冊同步課程（`courses.school_id`）不受影響。
- 事件：四個 `school.*`、`school.changed`；重複投遞只處理一次；亂序（`revoked` 先於 `verified`）結果取決於重讀；使用者不存在時 ack；RPC 失敗時 retry、不寫去重標記。
- 錯誤碼：§12 每一列至少一個測試（UniAuth 回該碼 → UniCou 回對應狀態與碼）。
- 授權矩陣（`test/authz`）：新增路由各一列（未登入 401；`AUTH_BACKEND=local` 404）。
- 隱私：稽核 `details` 不含信箱／學號；學生證路由的錯誤與日誌不含檔名。
- 上傳：超過 5 MiB、副檔名與內容不符、HEIC，各自在呼叫 UniAuth 之前被擋；該校未開放時 403 且不呼叫 UniAuth。

App：每個畫面一個 widget test（`test/features/schools/`）：S1 狀態卡四種狀態、S3 的兩種結果與重寄冷卻、S5 的轉檔與預覽、S6 的三種狀態、鎖定學校時的選單。`flutter analyze`、`flutter test`。

整合：在 production 的 UniAuth 用測試帳號（UniAuth docs/04 §9.3）手動腳本一輪（信箱、Google、學生證核准、撤銷、續期、解除），確認事件到達後鏡像更新；`localhost` 的 `wrangler dev` 以兩個 Worker 的 service binding 驗證（UA-06 §12 第 7 點：5 MiB `Uint8Array` 經 service binding 的實測上限尚未驗證，**學生證上線前要先量**）。

### 13.3 上線順序

| 階段 | 內容 | 前置 |
| --- | --- | --- |
| 0 | UniAuth 部署前置（U-5）；UniCou 型別接縫補齊（`lib/uniauth.ts` 的學校 RPC 型別，清單見 §15.5；事件型別已有）| UniAuth migration 0009 |
| 1 | 學校主檔與 `schools.id` 對齊、鏡像欄位、`GET/PUT /me/school`、事件消費、S1 | 0 |
| 2 | 學校信箱與 Google 驗證（S2–S4、S7、S8）；管理後台徽章（A1）| 1 |
| 3 | 校園 SSO 自動驗證 | U-1、U-2，且 UniCou 的 SSO 已搬到 UniAuth |
| 4 | 學生證（S5、S6）；管理後台開關（A2）| 1；已量測 5 MiB 上傳；UniAuth 管理後台審核流程可用 |
| 5 | 啟用 R2（school_admin 歸屬改用驗證學校）| 2 與 3 完成，且觀察一段時間後驗證覆蓋率（見下）可接受 |

階段 5 是行為改變（現有「選了學校」的教師會從該校後台消失），所以放最後並用部署設定 `SCHOOL_SCOPE=verified|declared`（預設 `declared`，與現狀相同）切換，可隨時退回。上線前指標（可由 SQL 查）：各校教師中已驗證的比例、鏡像與 UniAuth 抽樣不一致的筆數。

## 14. 待決

1. **【仍待使用者】** **UniCou 是否只用單一地區？**（§4 `SCHOOL_REGIONS`）目前以 `TW` 為預設。
2. **【仍待使用者】** **R2 要不要連 school_admin 的使用者管理範圍一起改成驗證？** 本文件只改課程與統計的歸屬，使用者列表／停權仍用 `users.school_id`，因為名冊同步建立的待啟用帳號、剛邀請的校方人員在驗證前會從名單消失，school_admin 反而管不到。若認為冒用風險大於此困擾，可改為「列表兩者皆列、動作限驗證者」。
3. **【仍待使用者】** **school_admin 指派是否強制對方已驗證該校（R3）？** 目前只顯示徽章；強制會擋掉未驗證的新校方人員。另外：admin 指派的 `school_id` 與 UniAuth 宣告可能不同（宣告改別校、admin 指派的是原校）——是否要在 admin 指派時一併 `declareSchool`（UniAuth 現在沒有「代使用者宣告」的 admin 動作，只有 `userId` 擔保的 RPC，UniCou 呼叫即可，但等於替人宣告）？
4. **【建議關閉，待使用者確認】** **學生證審核權**：UniCou 的 school_admin 能不能審核自己學校的學生證？UniAuth 目前只有平台管理員（UA-06 §12 第 2 點），UniCou 沒有代理審核 RPC 的需求來源，所以不做；若校方要求，需 UniAuth 新增地區／學校範圍的審核角色。
5. **【仍待使用者；§15.4 縮小範圍】** **教師身分的對應放哪**（U-2）：UniAuth 判斷後回固定值（本文件提議），還是 UniCou 繼續持有 IdP 欄位對應？前者要改 UniAuth 的 SSO 設定；後者與「SSO 設定搬到 UniAuth」不一致。另外：SSO 判定為教師是否仍自動把學生升為教師（現行 `applySchoolProfile` 行為，A-07 為自願轉換）？
6. **【仍待使用者】** **學校被主檔停用時**：UniCou 的 `schools` 列、其使用者與課程怎麼處理？提議保留、顯示「已停用」，由平台管理員決定；`listSchools({since})` 會含停用資料。
7. **【仍待使用者】** **`school.student_id_decided` 要不要推播？** UniAuth 已寄信；UniCou 已有 FCM（`alert` 類）。預設不推播（D-18 的推播範圍很窄）。
8. **【建議關閉，待使用者確認】** **要不要首次登入提示選學校／驗證？** 本文件不做（非目標）；若需要，用 UniAuth 的 `promptedAt`（`declareSchool {skip:true}`）還是 UniCou 自己的旗標？
9. **【仍待使用者】** **香港（HK）學校**：`SCHOOL_REGIONS` 加 `HK` 時，鏡像只存一個驗證，要不要改成每地區一列？UniCou 的課表與節次表是否也要分地區？
10. **【仍待使用者】** **回到 App 的深連結**：UniAuth 託管頁的「回到產品」連到 UniCou 的哪個網址？原生 App 是否註冊 `com.cycleuni.unicou:/school`（目前只註冊 `/sso`）？
11. **【建議關閉：維持不做，待使用者確認】** **名冊頁是否顯示成員徽章（`getSchoolStatuses`）？** 本文件為保護隱私不做；教師若希望知道誰是真的學生，需明確決策與告知使用者。
12. **【實測，非決策；與本次修訂無關】** **UniAuth 的 5 MiB Workers RPC 單次訊息上限**（UA-06 §12 第 7 點）尚未實測；失敗時的備案是產品直接以 `ReadableStream` 傳。
13. **【仍待使用者】** **驗證到期後的寬限期**：到期當下教師立刻從學校後台消失是否太突然？是否在 R2 判斷加 30 天寬限（只放寬 UniCou 查詢，不改 UniAuth）？
14. **【仍待使用者】** **是否保留 `PATCH /me {school_id}` 在 uniauth 模式**作為相容入口（轉成 `declareSchool`），而不是回 400？舊版 App 還在使用時有影響。

v0.2 新增（學號改走 `getSchoolStatus` 後產生）：

15. **【待使用者】R5「使用已驗證學號」要不要做？** 建議**不做 v1**：UniCou 的學號本來就是使用者在加入課程時自填（D-12），R5 只省一次輸入，卻是 UniCou 唯一需要讀 `studentNumber` 的理由。不做則 UniCou 完全不接觸學號與校園信箱，隱私文字可直接寫「UniCou 不保存」；做則 `default_student_no` 成為一份**不會被 `school.pii_cleared` 清除**的學號副本（使用者自己的資料，可自行改刪，但文案要如實寫）。
16. **【待使用者／UniAuth】U-1 的 SSO 驗證列要不要帶學號？** UniCou 不需要（建議 NULL）。這是 UniAuth 一側的決定（08 P1 之後的學號只應在驗證列、只經 `getSchoolStatus` 出去）。
17. **【待使用者】`affiliation` 是否繼續由 UniAuth 授權碼送出？**（08 P1 的「使用者可推翻」）UniCou v1 不讀它（§15.4）；若 Q5 決定「SSO 判定為教師就自動升教師」才需要，此時只在登入當下讀、不存。
18. **【待使用者】鏡像改讀 standing 快照？** UniAuth 的 `getStanding`／登入結果／`school.*` 事件已帶 `school.declared` 與 `verifications`（無信箱、無學號，docs/11 §3.3）。UniCou 已收下但忽略（`school?: unknown`）。建議把 §6.1 的 `refreshSchoolMirror` 改為以快照為主（版本閘門、0 次額外 RPC），`getSchoolStatus` 只留給本人的學校頁與學生證申請，更貼近「請求路徑零 RPC、一次操作一次呼叫」。取捨：要在 `lib/uniauth.ts` 把 `school` 由 `unknown` 改成有型別，且 `applyStanding` 多寫鏡像欄位（見 06-standing-mirror）。本文 §6.1 仍以 `getSchoolStatus` 為準，直到使用者決定。

## 15. v0.2：學校資料只經 `getSchoolStatus`（取代 `schoolClaims.studentNo`）

背景：UniAuth `1cba440`（決定 08 P1）起，授權碼 `ctx.schoolClaims` 只剩 `affiliation`，`auth_sessions.student_no` 不再寫入也不再讀取。v0.1 提到 `schoolClaims.studentNo` 的地方（U-1、R5）都改成下列規則。

### 15.1 何時呼叫 `getSchoolStatus`（低負載規則：請求路徑 0 次 RPC，一個使用者操作最多一次讀取）

| 呼叫點 | 觸發 | 次數 |
| --- | --- | --- |
| `GET /me/school` | 使用者開學校頁、下拉重整、App 回前景（§10）| 1 |
| `PUT/POST/DELETE /me/school*` 成功後（`PUT` 的步驟 3、驗證／解除／續期）| 該操作本身 | 1（另有該操作自己的寫入 RPC）|
| `POST /me/school/use-student-number`（若做，Q15）| 使用者按鈕 | 1 |
| `school.verified／verification_revoked／declared／student_id_decided` 事件 → `refreshSchoolMirror` | Queue 消費者（**非請求路徑**）| 每則 1，使用者在 UniCou 無列則 0 |

**不呼叫**：登入、`loadAuthUser`／`standingGate`、任何管理後台列表與統計（R2、R6 只讀鏡像欄位）、名冊、`getSchoolStatuses`（v1 不用）、背景輪詢。**不快取**（§11 不變）。

### 15.2 UniCou 需要什麼、保存什麼（目的限制）

UniCou 本身**不需要學號，也不需要校園信箱**：R1–R4、R6 只用「宣告的學校」與「是否有效驗證某校」；課程成員的學號（D-12）由使用者自填或名冊匯入，與 UniAuth 的驗證學號是不同資料、不同用途。唯一可能讀到學號的是選用的 R5（Q15）。

**建議保存的最小集合**（全部已在 §5.1）：

- `users.school_id`（宣告）、`users.verified_school_id`、`users.verified_expires_at`。
- 不存 `method`（顯示用，要時從 `GET /me/school` 即時讀）、不存 `eduEmail`、`studentNumber`、學生證申請（`reject_reason` 等）、`promptedAt`。
- 「有效」一律以查詢時比對 `verified_expires_at`（§3）。過期後 UniAuth 於驗證失效滿 90 天清除信箱與學號，**驗證列本身保留**，所以不影響這三個欄位。
- `GET /me/school` 回給本人的 `eduEmail`（顯示綁定信箱用，可只回遮罩版）與 `verified_student_number` 是 RPC 穿透：不寫 D1／KV、不進稽核與日誌。

### 15.3 `school.pii_cleared`

UniCou 按 15.2 保存時**沒有任何會被該事件清除的個資**（驗證列的學校與到期時間不是個資清除的對象），所以 UniAuth 不送、UniCou 不消費、`check-contract.mjs` 的 `PENDING_EVENTS.UniCou` 維持「never sent」。若將來要保存信箱或學號副本，須先把 UniCou 加進該事件的收件者（UniAuth `PII_MIRROR_PRODUCTS`，08 P3）並寫消費者；步驟見 §8 表。選用的 R5 寫進 `default_student_no` 的值是使用者自己的資料，不在此事件範圍內（Q15）。

### 15.4 `affiliation`

UniCou v1 **不讀**：R2 以驗證學校判斷，不以身分別；教師仍是 A-07 的自願轉換。若 Q5 決定由 SSO 自動升教師，只在 `exchangeCode` 結果當下讀 `ctx.schoolClaims.affiliation`（0 次 RPC）、當作提示、**不存**；它是 IdP 自述，不得作為授權依據。UniAuth 若停送它（Q17），U-2 改由 UniAuth 在 SSO 回呼時以 `method='staff'` 驗證表達，UniCou 無需改。

### 15.5 `api/src/lib/uniauth.ts` 需要新增的型別（只列出，未實作）

目前只有 `school?: unknown`，且 `UniAuthRpc` 沒有任何學校方法。照 UniBooks `server/src/lib/uniauth.ts` 的同名宣告，需要：

- `UniAuthSchoolMethod = 'email' | 'google' | 'staff' | 'student_id'`（U-1 完成後加 `'sso'`）。
- `UniAuthVerificationView`（含 `eduEmail`、`studentNumber`、`verifiedAt`、`lastReverifiedAt`、`expiresAt`、`active`、`live`）、`UniAuthStudentIdRequestView`、`UniAuthSchoolStatus`、`UniAuthSchoolBrief`。
- `UniAuthRpc` 的方法：`getSchoolStatus`（本次修訂的核心），以及 §4 其餘：`declareSchool`、`startSchoolEmailVerification`、`verifySchoolEmailWithGoogle`、`unbindSchoolVerification`、`submitStudentIdVerification`、`cancelStudentIdVerification`、`listSchools`、`getSchool`；`getSchoolStatuses`／`confirmSchoolEmail` v1 不用，可不宣告。
- 若採 Q18：`UniAuthStanding.school` 由 `unknown` 改為 `{ promptedAt: number | null; declared: {regionCode; schoolId; updatedAt}[]; verifications: VerificationSnapshot[] }`（`VerificationSnapshot` 無 `eduEmail`、`studentNumber`）。
- 事件：`school.changed`（`UniAuthEventMessage` 的 `school.*` 型別目前只含四個 standing 事件）；`school.pii_cleared` **不加**（15.3）。

對 UniAuth `scripts/check-contract.mjs` 的影響：UniCou 的 `omitted`（「school data is carried as unknown」，`SCHOOL_KEYS`／`SCHOOL_LITERALS`）是在**不宣告**學校型別時才成立。宣告 `UniAuthSchoolStatus`、`UniAuthVerificationView` 等之後，腳本會逐一比對屬性與字面值，這時要**移除** UniCou 的 `omitted` 項目（或只保留 UniCou 刻意不鏡像的鍵，例如 `promptedAt`，並更新理由），否則「刻意略過」的通知會與實際不符。若只做 `getSchoolStatus` 而不採 Q18，`VerificationSnapshot` 仍可繼續省略。`PENDING_EVENTS.UniCou['school.pii_cleared']` 照舊。這些是 UniAuth repo 的改動，與 UniCou 型別同一批做，本次未動。
