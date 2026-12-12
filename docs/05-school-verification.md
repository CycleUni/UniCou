# UniCou 學校驗證與學校身分（School verification via UniAuth）

> 版本：v0.3（學號的保存與核對已實作；學校驗證本身仍是規格）｜日期：2026-12-12。v0.3：使用者決定 Q15–Q20（§14）；**已實作**：學號狀態 `student_no_state`、冒用／撞號處理、帳號刪除清學號、學號保存期限（migration `0004`，§15.1）；學校驗證與鏡像改讀快照仍只是規格。v0.2：v0.2：UniAuth 已停送 SSO 學號（UniAuth `1cba440`，決定 08 P1），本文不再讀 `ctx.schoolClaims.studentNo`；並確認 **UniCou 目前沒有連接任何真實校務系統，學號是產品自有資料（教師匯入名冊＋學生自填），不是 UniAuth 驗證的學校資料**，所以現在不經 `getSchoolStatus` 取學號；`getSchoolStatus` 保留為驗證狀態來源，並為「將來取得已驗證學號」預留路徑（§16）。見 §15、§16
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
| R5 | ~~預填已驗證學號~~（v0.2 現在不做；預留，§16）| 現在 UniCou 的學號是產品自有資料（§15.1），不從 UniAuth 取得；預填仍是既有的 `users.default_student_no`（使用者自填）| D-12 |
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
| 查詢狀態 | 自己的畫面、鏡像刷新；將來的已驗證學號（§16）| `getSchoolStatus({userId, regionCode?})` | **現在**只取宣告學校、驗證學校／到期／方式、學生證申請狀態，**不取學號、不取校園信箱**（雖然回應含有）；**只在使用者操作時呼叫**（§15.2）|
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
| 校園信箱、UniAuth 驗證用學號、學生證圖片、審核 | UniAuth | **現在不保存、不讀取用於功能**（§15.2；將來見 §16）。UniCou 的學號（`course_members.student_no`、`users.default_student_no`）是另一份資料，產品自有（§15.1）|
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
| ~~`POST /me/school/use-student-number`~~（現在不做；預留，§16）| 不從 UniAuth 取學號 | — |
| `GET /schools`（既有，公開）| 選單；回傳 `{id, name, allows_student_id_verification}` | 本地表 |
| `POST /admin/schools {auth_school_id}`、`PATCH /admin/schools/{id} {allows_student_id_verification}`（平台管理員）| 從主檔加入學校、開關學生證驗證 | `getSchool` |

`GET /me/school` 回應：

```
{ declared: {school_id, name} | null,
  verification: { school_id, name, method: 'email'|'google'|'student_id'|'sso'|'staff', expires_at: number|null, live: boolean } | null,
  student_id_request: { status, reject_reason, school_id, created_at } | null,   // 該地區最新一筆
  can_student_id: boolean }                                                       // 宣告或驗證的學校開放學生證；現在不含學號與信箱（§15.2、§16）
```

`PUT /me/school` 的順序：(1) 本地檢查節次表相容（沿用 `setUserSchool` 的檢查，失敗回 400 `fields.school_id` 且**不呼叫** UniAuth）；(2) `declareSchool`；(3) 以 `getSchoolStatus` 的結果寫鏡像（不是用請求值，這樣競態或 UniAuth 拒絕都不會留下分歧）；(4) 作廢課程快取（既有的 `refreshOwnedCourseCaches` 與節次表版本）。

### 6.1 鏡像刷新 `refreshSchoolMirror(userId)`

讀 `getSchoolStatus({userId, regionCode})`（對每個 `SCHOOL_REGIONS`，v1 一個）→ 一次 UPDATE 寫 `school_id`（宣告，且該學校存在於本地 `schools`；不存在則維持 NULL 並記一次警告日誌）、`verified_school_id`／`verified_expires_at`（取 `live` 的那筆）。觸發點：事件（§8）、`GET /me/school`、`PUT/POST/DELETE /me/school*` 成功後。**不在每次登入呼叫**（避免每個登入多一次 RPC；UniAuth 的 `ExchangeResult` 也不帶驗證資料）。登入後鏡像最壞情況落後到下一次事件或使用者開啟學校頁；R2／R3 的判斷都用鏡像，這個落差可接受，且事件是主要路徑。

**Q19（2026-12-12 已決定：改讀快照，規格；見 §14 第 19 題）**：實作時 `refreshSchoolMirror` 以 standing 快照的 `school` 為主（0 次額外 RPC，沿用 `applyStanding` 的版本閘門與同一條 UPDATE），UniCou 只存推導出的 `school_id`／`verified_school_id`／`verified_expires_at`，不存快照本體；`getSchoolStatus` 只留給本人的學校頁與學生證申請。上面的 `getSchoolStatus` 流程是這個變更前的寫法，實作時改成快照。

### 6.2 R2 的實作要求

school_admin 的「課程、教師、統計」歸屬查詢（`services/admin/*`、`statsScope`、`services/alerts` 的學校統計）：條件由 `users.school_id = :school` 改為 `users.verified_school_id = :school AND (verified_expires_at IS NULL OR verified_expires_at > :now)`；`courses.school_id`（名冊同步課程）維持優先。使用者列表與停權（04-admin §2 的 school_admin 範圍）**不改**，仍用 `users.school_id`，列表加欄位 `school_verified: boolean`（R6）。待決 Q2 說明為何不一起改。

## 7. 需求→UniAuth

UniCou 需要而 UniAuth 目前沒有的項目。以下是需求，不是 UniAuth 的設計：

| 編號 | 需求 | 為何需要 |
| --- | --- | --- |
| U-1 | **校園 SSO 登入視為驗證**：SSO 回呼成功且該校 `school_sso` 啟用「IdP 證明在學」（新布林 `asserts_membership`，預設 0）時，在同一個批次 upsert `school_verifications`（新 `method='sso'`，`edu_email` 為 NULL，`student_number` 為 NULL（v0.2：UniCou 現在不需要，也不會讀；UniAuth 08 P1 已不經授權碼傳學號，IdP 的學號是否寫進驗證列由 UniAuth 決定，將來見 §16），`expires_at` ＝ 現在＋2 年，每次 SSO 登入續期）、upsert `user_schools`，並發 `school.verified`＋`school.declared`。`method` 的 CHECK 與 `SchoolMethod` 型別加入 `'sso'`。| 名冊同步學校（C-AUTH-07）的學生與教師才能自動成為已驗證，R2 不會把整所導入學校擋在外面。UniCou 現行的 `applySchoolProfile` 是它**本地**校園 SSO 的路徑（讀本地 claims），與 UniAuth 的 `ExchangeResult.ctx` 無關；UniAuth 的託管登入只讀 `ctx.nonce`／`ctx.amr`，`ctx.schoolClaims` 目前只剩 `affiliation`（§15.4）|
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
| `school.pii_cleared {userId, clearedAt}` | **UniCou 不會收到**：UniAuth 只送給持有校園信箱／學號副本的產品（08 P3，目前只有 UniBooks），而本文件 UniCou 現在不保存 UniAuth 的這兩項（§15.3）。收到未知事件照現行規則 ack 略過。**若將來 UniCou 保存任何 UniAuth 的校園信箱或學號副本**（§16），必須先：①UniAuth 把 UniCou 加進該事件的收件者（`PII_MIRROR_PRODUCTS`）；②UniCou `UniAuthEvent` 型別、`apply()` 與測試加入消費者（清除副本，冪等）；③`check-contract.mjs` 的 UniCou `PENDING_EVENTS` 項目移除 |
| `account.deleted` | 既有行為（刪帳號）；鏡像欄位隨 `users` 列 |

已有的 `eventId` 去重（KV 2 天）沿用。處理失敗 `msg.retry()`（RPC 暫時不可用就重試）。

## 9. 隱私與安全

- **保存最小化**：UniCou D1 只有宣告學校 `school_id`、`verified_school_id` 與 `verified_expires_at`（§15.2）；不存、也不回傳 UniAuth 的校園信箱與驗證用學號（UniCou 的學號另屬產品資料，§15.1；將來讀已驗證學號的條件見 §16）、圖片、審核理由。`student_id_request.reject_reason` 只在 `GET /me/school` 即時轉送給本人，不存。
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

1. **【已決定 2026-12-12：目前只有台灣（`TW`）】** 原問題：**UniCou 是否只用單一地區？**（§4 `SCHOOL_REGIONS`）目前以 `TW` 為預設。
2. **【已決定 2026-12-12：同意改成以驗證為準；具體做法採下文的「列表兩者皆列、動作限驗證者」（Claude 的解讀，使用者可更正）；尚未實作】** 原問題：**R2 要不要連 school_admin 的使用者管理範圍一起改成驗證？** 本文件只改課程與統計的歸屬，使用者列表／停權仍用 `users.school_id`，因為名冊同步建立的待啟用帳號、剛邀請的校方人員在驗證前會從名單消失，school_admin 反而管不到。若認為冒用風險大於此困擾，可改為「列表兩者皆列、動作限驗證者」。
3. **【已決定 2026-12-12：不強制，也不代宣告；維持只顯示徽章】** 原問題：**school_admin 指派是否強制對方已驗證該校（R3）？** 目前只顯示徽章；強制會擋掉未驗證的新校方人員。另外：admin 指派的 `school_id` 與 UniAuth 宣告可能不同（宣告改別校、admin 指派的是原校）——是否要在 admin 指派時一併 `declareSchool`（UniAuth 現在沒有「代使用者宣告」的 admin 動作，只有 `userId` 擔保的 RPC，UniCou 呼叫即可，但等於替人宣告）？
4. **【已決定 2026-12-12：關閉，UniCou 不做】** **學生證審核權**：UniCou 的 school_admin 能不能審核自己學校的學生證？UniAuth 目前只有平台管理員（UA-06 §12 第 2 點），UniCou 沒有代理審核 RPC 的需求來源，所以不做；若校方要求，需 UniAuth 新增地區／學校範圍的審核角色。
5. **【已決定 2026-12-12：放 UniAuth（UniAuth 判斷後回固定值）；SSO 只預留，見 Q18】** **教師身分的對應放哪**（U-2）：UniAuth 判斷後回固定值（本文件提議），還是 UniCou 繼續持有 IdP 欄位對應？前者要改 UniAuth 的 SSO 設定；後者與「SSO 設定搬到 UniAuth」不一致。另外：SSO 判定為教師是否仍自動把學生升為教師（現行 `applySchoolProfile` 行為，A-07 為自願轉換）？
6. **【已決定 2026-12-12：保留並顯示「已停用」】** **學校被主檔停用時**：UniCou 的 `schools` 列、其使用者與課程怎麼處理？提議保留、顯示「已停用」，由平台管理員決定；`listSchools({since})` 會含停用資料。
7. **【已決定 2026-12-12：UniCou 不做（UniCou 沒有學生證驗證）；UniBooks 可推播，屬 UniBooks 自己的決定】** **`school.student_id_decided` 要不要推播？** UniAuth 已寄信；UniCou 已有 FCM（`alert` 類）。預設不推播（D-18 的推播範圍很窄）。
8. **【已決定 2026-12-12：關閉，不做】** **要不要首次登入提示選學校／驗證？** 本文件不做（非目標）；若需要，用 UniAuth 的 `promptedAt`（`declareSchool {skip:true}`）還是 UniCou 自己的旗標？
9. **【已決定 2026-12-12：分地區的能力保留，但 UniCou 先不加入其他地區】** **香港（HK）學校**：`SCHOOL_REGIONS` 加 `HK` 時，鏡像只存一個驗證，要不要改成每地區一列？UniCou 的課表與節次表是否也要分地區？
10. **【討論中 2026-12-12：使用者說明 App 封裝裡已寫入的網址不改，伺服器網址是 unicou.app；由代理提出做法】** **回到 App 的深連結**：UniAuth 託管頁的「回到產品」連到 UniCou 的哪個網址？原生 App 是否註冊 `com.cycleuni.unicou:/school`（目前只註冊 `/sso`）？
11. **【已決定 2026-12-12：維持不做】** **名冊頁是否顯示成員徽章（`getSchoolStatuses`）？** 本文件為保護隱私不做；教師若希望知道誰是真的學生，需明確決策與告知使用者。
12. **【2026-12-12：UniCou 不適用】** UniCou 沒有學生證影像，不會經 RPC 傳大檔；此限制只影響 UniBooks 與 UniAuth（學生證上傳）。**UniAuth 的 5 MiB Workers RPC 單次訊息上限**（UA-06 §12 第 7 點）的實測屬那兩邊。原文： **UniAuth 的 5 MiB Workers RPC 單次訊息上限**（UA-06 §12 第 7 點）尚未實測；失敗時的備案是產品直接以 `ReadableStream` 傳。
13. **【已決定 2026-12-12：加 30 天寬限（只放寬 UniCou 查詢，不改 UniAuth）】** **驗證到期後的寬限期**：到期當下教師立刻從學校後台消失是否太突然？是否在 R2 判斷加 30 天寬限（只放寬 UniCou 查詢，不改 UniAuth）？
14. **【仍待使用者】** **是否保留 `PATCH /me {school_id}` 在 uniauth 模式**作為相容入口（轉成 `declareSchool`），而不是回 400？舊版 App 還在使用時有影響。

v0.2 新增：

15. **【已決定 2026-12-12，已實作；使用者可推翻】名冊學號被冒用／填錯怎麼辦？** 採「自填學號＝宣稱，教職員確認」：`student_no_state`（`claimed`／`confirmed`／`conflict`／`verified`），匯入撞到宣稱時回報衝突而非 `duplicateStudentNo`，教職員用 `PATCH …/student-no` 確認或改派。詳見 §15.1。不做教師「核准每一個學號」的流程（選項 c），也不是維持現況（選項 a）。尚未做：Flutter 的衝突清單與狀態徽章。
16. **【已決定 2026-12-12，已實作】學號的保存期限與刪除規則**（G1–G3）：帳號刪除清除所有課程的學號；退出滿 30 天清除；課程刪除後 30 天、封存後 365 天清除；從未封存也未刪除的課程不自動清除（見 §15.1 與 `POLICY.STUDENT_NO_*`）。**仍開放**：是否加「課程閒置 N 天（沒有點名、活動、作業）視同結束」的自動規則？目前不做，因為閒置判斷會誤傷學期間的暫停；教師封存是唯一的結束訊號。
17. **【已決定 2026-12-12：現在不在 UniCou 做學校驗證本身；使用者可推翻】UniAuth 學校驗證現在要不要做？** UniAuth 已有學校信箱、學生證、宣告學校的驗證，UniBooks 已經以 RPC＋鏡像使用；UniCou 暫不新增（沒有學校管理員的實際使用者，§1 的非目標也不依賴它）。對照 UniBooks（唯讀檢視其 `feat/uniauth-integration`）**尚未移到 UniAuth、仍在 UniBooks 的部分**：①`AUTH_BACKEND=local` 模式的整套本地驗證仍在程式裡（`services/accounts/edu.ts` 的 `upsertVerification`／`upsertStudentIdVerification`、`POST /auth/verify`、兩段式學生證上傳、到期提醒信 `runVerificationExpiryReminder`、30 天清理 `purgeExpiredStudentIdVerifications`；後兩者與 `/auth/verify` 在 uniauth 模式已關閉或回 404）；②**舊資料表 `student_id_verifications` 還在**（UniBooks `docs/uniauth-school-data.md`：三張舊表不刪；uniauth 模式唯讀、不寫，本地模式仍是它的主表），`region_verifications`／`user_schools`／`users.school_prompted_at` 則是**刻意保留的鏡像**（SQL 不能呼叫 RPC，用於徽章、學校篩選與統計），不是待搬資料；③管理後台的學生證審核畫面（`routes/admin/studentIdVerifications.ts`）在 uniauth 模式只顯示提示與連到 UniAuth 後台的連結，其餘路由回 409 `admin.errManagedAtUniauth`，審核本身只在 UniAuth 的 admin API（`/admin/student-id-requests`；UniBooks 文件記載 UniAuth 的網頁版審核畫面尚未上線，且區域範圍的 UniBooks 管理員不能在 UniAuth 審核，UniAuth 只有平台管理員）；④學校**政策**欄位（`requires_verification`、`allows_student_id_verification`、`student_email_domain`、`school_requests`、`assertMayTrade`）本來就屬產品，不搬；⑤書籍捐贈的學號（`drive_claims.student_number`、`organization_members.student_number`）是 UniBooks 自有資料，不屬驗證遷移。UniAuth 側的 `getSchoolStatus`、`school_verifications`、`student_id_requests` 照常保留（§16.4）。UniCou 要做時照 §4–§12；UniBooks 的 Cutover 步驟與 `school.pii_cleared` 消費者可當範本。
18. **【已決定 2026-12-12：只預留，不實作】** 目前沒有真實的校務系統窗口，U-1／U-2 標為「有學校接入時才做」；本文規格保留，程式、欄位與 `'sso'` 方式都不建。原問題：U-1／U-2 現在要不要做？ 兩項為「校園 SSO 自動驗證」而設；目前沒有校務系統接入，建議標為「有學校接入時才做」。`affiliation` 是否繼續由 UniAuth 送出（08 P1 的「使用者可推翻」）與 Q5 一併決定；UniCou v1 不讀。
19. **【已決定 2026-12-12：採快照；本批只定規格與契約，不實作；使用者可推翻】鏡像改讀 standing 快照。** 快照（`UniAuthStanding.school`＝`{promptedAt, declared[], verifications[]}`，無信箱、無學號；UniAuth `api/src/rpc/types.ts` 已有 `VerificationSnapshot`）**由 UniAuth 在 `getStanding` 當下以同一個 `db.batch` 組出（不存快照 blob），並隨登入結果與 `school.*`／`standing.changed` 事件推給 UniCou**；UniCou **只把推導出的最小值寫進自己 D1 的 `users` 列**，不存原始快照：`school_id`（宣告，限 `SCHOOL_REGIONS` 的那個地區）、`verified_school_id`、`verified_expires_at`（取該地區 `live` 的那筆；沒有則兩者 NULL），寫入走既有 `applyStanding` 的版本閘門 UPDATE（與 `ua_*` 同一條語句，migration 照 `0003` 的寫法加欄位；`school` 欄位未出現〔舊版 UniAuth〕時不動這些欄位）。過期仍以查詢時比對 `verified_expires_at` 為準。**為何本批不實作**（判斷：不是 `applyStanding` 的小改動）：①`users` 目前**沒有** `verified_school_id`／`verified_expires_at`（§5.1 的欄位本身尚未建）；②`commitImport` 的 `INSERT INTO users … SELECT` 逐欄寫死（含八個 `ua_*` NULL），新增欄位要同步；③`users.school_id` 有 FK 到 `schools(id)`，而 `schools.id` 現在是 uuidv7、不是 UniAuth 的 `TW-NTU`（§5.1 的 id 遷移還沒做），宣告學校無法直接對應；④`UniAuthStanding.school` 要改成有型別，**UniAuth `scripts/check-contract.mjs` 要同批改**：移除 UniCou 的 `omitted`（`SCHOOL_KEYS`／`SCHOOL_LITERALS`，目前註明 school 以 `unknown` 帶過），`NOT_MIRRORED` 的 `VerificationSnapshot` 視 UniCou 是否同名宣告而調整；`PENDING_EVENTS.UniCou`（`school.pii_cleared`）不變。這些屬 UniAuth repo，本次未動。實作學校驗證（Q17）時一併做；`getSchoolStatus` 只留給本人的學校頁與學生證申請。
20. **【已決定（Claude 提案，2026-12-12），使用者可推翻】將來「已驗證學號」的觸發條件與衝突規則**：見 §16.2（現在不啟用，這是屆時的規則）。

## 15. v0.2：學號是產品自有資料；UniAuth 學校驗證是另一個選用訊號

背景：UniAuth `1cba440`（08 P1）起授權碼 `ctx.schoolClaims` 只剩 `affiliation`，不再有學號。使用者進一步確認 UniCou **目前沒有連接真實校務系統**。

### 15.1 學號在 UniCou：自有資料（不屬 UniAuth 驗證）

| 項目 | 事實（讀自 `api/src`，2026-12-12；G1–G3 與 Q15 已於同日修正，見各列）|
| --- | --- |
| 來源 | ①教師匯入名冊（CSV／貼上，`services/roster/roster.ts`、`importParse.ts`）或單筆新增：未知 email 建「待啟用」帳號（邀請，14 天），學號寫入 `course_members.student_no` 與該待啟用帳號的 `users.default_student_no`；②學生自填 `users.default_student_no`（`PATCH /me`），用加課碼加入時（`courses.ts` 的 join）帶入 `course_members.student_no`。UniCou 不檢查學號是否真實，**UniAuth 也不知道這個學號**（00-concept §5.2、UniAuth docs/14：產品自有）|
| 唯一性 | 同一課程內 active 成員的學號唯一（`ux_cm_course_student_no`）；加入時撞號 → 不帶學號加入（教師事後修）；匯入撞號：被確認／舊資料列持有 → 該列 `duplicateStudentNo`；被自填宣稱持有 → 匯入並標 `conflict`（見下）。唯一索引現為 `ux_cm_course_student_no (course_id, student_no) WHERE status='active' AND student_no IS NOT NULL AND student_no_state IS NOT 'conflict'` |
| 誰看得到 | 教職員（名冊、點名統計與匯出、成績匯出、作業、學習預警、訊息與討論的作者資訊 `viewer.staff`）；學生之間不顯示。**未逐一驗證每條路由的授權**，以授權矩陣測試（`test/authz`）為依據 |
| 帳號刪除（G1，**已修**）| `deleteAccount` 在同一個 `db.batch` 內：清 `users.default_student_no`，並把該使用者**所有** `course_members` 列（含已退出的）的 `student_no`、`student_no_state` 設為 NULL，且對這些課程 `stats_rev + 1`（統計與匯出快取的鍵，避免舊值再被讀到）。整批 set-based，無逐列迴圈。`account.deleted` 事件走同一函式；**例外**：事件對仍擁有課程的人不刪帳號（只停用並登出，`uniauthEvents.ts`），該帳號連同其學號保留到課程處理完、帳號真正刪除為止（擁有課程者通常是教師，沒有學生學號，但曾以學生身分加入的課程裡的學號會留著）。教職員之後的名冊、點名／成績／測驗匯出、學習預警都不再含該學號（`test/routes/studentNo.test.ts`）。**仍存在、但有上限的副本**：已產生的匯出檔（R2，`EXPORT_RETENTION_DAYS` 7 天內過期）與名冊匯入預覽暫存（`roster_imports.rows_json`，預覽 1 小時＋`ROSTER_IMPORT_RETENTION` 1 天）；文案與隱私說明要寫「最長約 7 天」 |
| 退選／移出（G2，**已修**）| `removeMember`／`leaveCourse` 仍標 `removed`、保留學號（歷史，SDD T-ROS-04）；**之後 `STUDENT_NO_REMOVED_RETENTION_DAYS`＝30 天**，清理排程把該列的學號與狀態設為 NULL（列、座號、成績與點名紀錄保留）。30 天內重新加入（加課碼、匯入）仍沿用原學號，且學號沒變時保留原狀態（確認過的不會退回宣稱）。唯一索引只管 active，學號可被他人重用 |
| 課程刪除／封存（G3，**已修**）| 課程沒有「學期結束日」欄位，所以以教師的動作為界：**軟刪除後 `STUDENT_NO_DELETED_COURSE_RETENTION_DAYS`＝30 天**、**封存後 `STUDENT_NO_ARCHIVED_COURSE_RETENTION_DAYS`＝365 天**（與稽核保存同長；封存後教師還可能處理成績申訴，偏保守），該課程所有成員的學號與狀態設為 NULL。**從未封存也未刪除的課程不會自動清除**（教師仍在使用；是否要「閒置 N 天」自動結束見 Q16）。三條規則在每小時的 `cleanup`（`17 * * * *`，`jobs/cleanup.ts` 的 `purgeStudentNumbers`）執行，各自 `CRON_BATCH_LIMIT`（200）列為一批，`backlog` 旗標回報；先 `stats_rev + 1` 再清，同一個 `db.batch` |
| 匯入預覽暫存 | `roster_imports.rows_json`（含 email、學號）過期後再保留 `ROSTER_IMPORT_RETENTION`（1 天），由清理刪除；可接受，文案要寫 |
| 過期邀請 | 待啟用帳號過期（14 天）時連同其選課列一併刪除（`accounts/invitations.ts`），學號隨之刪除 |
| 與 UniAuth 學校驗證的關係 | 現在無：學號不用來驗證、也不從驗證取得；驗證只表示「這個帳號證明屬於某校」 |

**冒用與填錯風險（Q15，2026-12-12 已決定並實作）**：以前是先到先得：匯入前任何人可自填別人的學號加入並佔號，之後該課匯入報 `duplicateStudentNo`。現在 `course_members.student_no_state`（migration `0004`，`NULL`＝沒有學號或舊資料無法判斷）有四個值：

| 狀態 | 意義 | 何時寫入 |
| --- | --- | --- |
| `claimed` | 學生自填、沒有被名冊列對上的**宣稱** | 加課碼加入時帶入 `default_student_no`（migration 把既有的 `joined_via='join_code'` 且有學號的列補成 `claimed`）|
| `confirmed` | 教師的名冊或教職員確認 | 匯入、手動新增、教職員 `PATCH …/student-no`；既有的非 `join_code` 列補成 `confirmed`；匯入列的學號與該成員自己的宣稱相同（同一 email）時，宣稱升為 `confirmed` |
| `conflict` | 教師匯入的列要用一個已被自填宣稱佔住的學號 | 匯入提交時：宣稱列與新列**都**標 `conflict`（兩列都保留該學號，唯一索引 `ux_cm_course_student_no` 跳過 `conflict` 列），不再 `duplicateStudentNo` |
| `verified`、`mismatch` | **保留**給將來的已驗證學號（§16.2）| 現在沒有任何程式寫入（CHECK 已允許）|

規則與處理：
- **預覽**：學號被 `confirmed`／舊資料列持有 → 仍 `duplicateStudentNo`；被 `claimed`（或已 `conflict`）持有 → 該列可匯入，列上帶 `claim_conflict {user_id, display_name}`，摘要多 `claim_conflicts` 數量。`status` 的列舉不變（App 不受影響）。
- **加課碼**：學號已被任何 active 成員持有（含 `conflict`）→ 不帶學號加入（與以前撞號的行為相同）。
- **教職員處理**：`PATCH /courses/{cid}/members/{uid}/student-no`（教職員），body `{}`＝確認該成員目前持有的學號（其他持同號的 `claimed`／`conflict` 成員被清掉學號，結果是最終的）；`{student_no: "X"}`＝改成 X 並確認（X 已被持有 → `roster.validation.studentNoTaken`）；`{student_no: null}`＝清除。要「改派」給名冊列：對該名冊列的成員送 `{}`。稽核 `roster.student_no`，details 只有狀態，不含學號。
- **看得到**：`GET /courses/{cid}/members` 每列帶 `student_no_state`，可用 `?student_no_state=claimed|conflict` 只列需要處理的。**沒有新增 Flutter 介面**（本批只做 API；名冊頁顯示狀態、衝突清單是之後的 App 工作）。
- 已知邊界：同一份檔案內，已在班上的人的列與另一列用同一個學號時，提交可能回 `roster.errImportConflict`（整批回滾，安全）。匯入列對已在班上的人只會把「相同學號的宣稱」升為確認；已在班上但學號為空或不同者不被名冊覆蓋（教師用 `PATCH` 處理）。
- 邀請認領本身安全：待啟用帳號只能由持有同一已驗證 email 的 Google／Apple 登入認領。

### 15.2 現在何時用 `getSchoolStatus`（選用、最小、隨需）

只用於：**已驗證學校與到期**（R2、R6）與本人學校頁的狀態卡（含學生證申請狀態）。**現在不用於取得學號**，也不取校園信箱。

| 呼叫點 | 觸發 | 次數 |
| --- | --- | --- |
| `GET /me/school` | 使用者開學校頁、下拉重整、App 回前景 | 1 |
| `PUT/POST/DELETE /me/school*` 成功後 | 該操作本身 | 1（另有該操作自己的寫入 RPC）|
| `school.verified／verification_revoked／declared／student_id_decided` 事件 → `refreshSchoolMirror`（**非請求路徑**）| Queue 消費者 | 每則 1；使用者在 UniCou 無列則 0 |

請求路徑 0 次 RPC：登入、`standingGate`、管理後台列表與統計、名冊都只讀本地欄位。不快取、不輪詢、不用 `getSchoolStatuses`。

**UniCou 現在保存的最小集合**（全在 §5.1）：`users.school_id`（宣告）、`users.verified_school_id`、`users.verified_expires_at`。不存 `method`、`eduEmail`、`studentNumber`、申請理由；API 回應也不轉送信箱與學號。過期以查詢時比對 `verified_expires_at`。

### 15.3 `school.pii_cleared`（現在）

UniCou 現在不保存 UniAuth 的信箱或學號，所以不在收件者內，也不消費。`check-contract.mjs` 的 `PENDING_EVENTS.UniCou['school.pii_cleared']` 維持「never sent」。UniCou 自己的學號（§15.1）不在該事件範圍，由 UniCou 自己的保存規則處理（Q16）。

### 15.4 `affiliation`

UniCou v1 不讀：R2 以驗證學校判斷，不以身分別；教師仍是 A-07 的自願轉換。若 Q5 決定由 SSO 自動升教師，才在 `exchangeCode` 結果當下讀 `ctx.schoolClaims.affiliation`（0 次 RPC）、只當提示、不存；它是 IdP 自述，不可作為授權依據。

### 15.5 `api/src/lib/uniauth.ts` 的型別（現在）

現在不經 `getSchoolStatus` 取學號，**沒有因學號而新增的 RPC 型別**。只有實作學校驗證本身（§4）時才需要：`UniAuthSchoolMethod`、`UniAuthVerificationView`、`UniAuthStudentIdRequestView`、`UniAuthSchoolStatus`、`UniAuthSchoolBrief`，以及 `UniAuthRpc` 的 `getSchoolStatus`、`declareSchool`、`startSchoolEmailVerification`、`verifySchoolEmailWithGoogle`、`unbindSchoolVerification`、`submitStudentIdVerification`、`cancelStudentIdVerification`、`listSchools`、`getSchool`，事件加 `school.changed`（照 UniBooks `server/src/lib/uniauth.ts`）。`UniAuthVerificationView` 可宣告 `studentNumber`／`eduEmail` 但現在不讀。Q19 已決定採快照（§14 第 19 題）：`UniAuthStanding.school` 改為快照型別（無信箱、無學號），**UniAuth 的 `check-contract.mjs` 要同批移除 UniCou 的 `omitted`**。

對 UniAuth `scripts/check-contract.mjs`：UniCou **仍不宣告學校型別時沒有任何改動**（「school left out on purpose」通知與 `PENDING_EVENTS` 維持正確）。實作學校驗證、宣告上述型別時，才要移除或收窄 UniCou 的 `omitted`（`SCHOOL_KEYS`／`SCHOOL_LITERALS`）；屬 UniAuth repo 的同批改動，本次未動。

## 16. 預留：將來取得「已驗證學號」（不屬現在的範圍）

**觸發**：UniCou 日後接上真實校務系統（C-AUTH-07 由 UniAuth 託管，或名冊同步學校），或 UniAuth 的學生證／SSO 驗證對某校提供經驗證的學號，而 UniCou 要用它核對名冊（Q20）。**在此之前本節全部不啟用**，現在的行為只看 §15。

**現況補充（2026-12-12，使用者指出）**：目前真正會呼叫 `getSchoolStatus` 的只有 UniBooks，因為它有學生證與學校信箱兩條驗證管道；UniCou 沒有這兩條，所以不呼叫。UniCou 這邊只是保留這條路徑，等到上面的觸發條件成立才用。

### 16.1 讀取方式

唯一管道是 `getSchoolStatus`（`verifications[].studentNumber`，只有本人、`live`、方式為 `student_id`／將來的 `sso` 才有值），**不**走授權碼 `ctx`、事件、快照或 `getSchoolStatuses`（UniAuth 08 P1 與 docs/14）。規則：

- **隨需、使用者發起**：例如「核對我的學號」按鈕或加入課程時的一次呼叫；一個使用者操作最多一次；**請求路徑 0 次 RPC**（不在登入、不在 middleware、不在名冊列表讀）。
- **最小保存**：不新增存放 UniAuth 學號的欄位。優先做法：比對時在記憶體內與 `course_members.student_no` 比較，只寫入比對結果（見 16.2）；只有在產品確實需要「已驗證學號」本身時才存，且存放處只能是一個欄位，不進日誌、稽核、KV。
- **加入 `school.pii_cleared` 收件者**（只有「複製」UniAuth 的學號或信箱時才需要；§16.2 的提案是只寫旗標、不複製，所以不需要）：一旦存放任何 UniAuth 的學號或校園信箱，須同批①UniAuth 把 UniCou 加進 `PII_MIRROR_PRODUCTS`（08 P3，並調整 `check-contract.mjs` 的 `PENDING_EVENTS`）；②UniCou `UniAuthEvent`／`StandingEventType` 加 `school.pii_cleared`，`apply()` 以冪等方式清掉該 `userId` 的副本（只清失效或過期的驗證對應列，有效列保留，與 UniBooks `d7b6c8a` 相同）；③測試：重複投遞、使用者不存在、部署前的補清 SQL。

### 16.2 從現況遷移與衝突規則（Q20：Claude 的提案，2026-12-12，使用者可推翻；現在不啟用）

現況（已實作，§15.1）：`course_members.student_no_state` 為 `claimed`／`confirmed`／`conflict`；`verified` 與 `mismatch` 已列在 CHECK 內但沒有程式寫入（CHECK 之後要改就得重建資料表，所以 migration `0004` 先放進去）。既有的學號原樣保留，語意是「宣稱」（自填）或「名冊」（教師）。以下是將來取得已驗證學號後的規則。

**1. 觸發（誰、何時、哪些課）**
- **只由使用者主動發起**：App 的「核對我的學號」按鈕（或加入課程時使用者明確勾選），一次操作最多 1 次 `getSchoolStatus`（§16.1）；**不在**登入、middleware、名冊讀取、背景排程執行。
- **只在三個條件同時成立時**：①該學校已在 UniCou 的 `schools` 開啟「接受已驗證學號」（新旗標 `allows_verified_student_no`，預設 0，由平台管理員開，因為不是每所學校的驗證都帶學號）；②UniAuth 回傳該使用者在該校**有效（live）**、方式為 `student_id` 或將來的 `sso`、且 `studentNumber` 不為空；③課程的 `courses.school_id` 等於該驗證的學校。對符合的 active 課程**一次 `db.batch`** 比對（`json_each` 帶入單一值），沒有逐課迴圈。
- 啟動前提：UniCou 已實作 §4–§12 的學校驗證（Q17）。在那之前本節整個不執行。

**2. 比對只做「旗標」，UniCou 不複製已驗證學號（最小保存）**
比對在記憶體內做，**只寫入結果狀態，不把 UniAuth 的學號寫進 UniCou**（§16.1「優先做法」）。因此**不需要**把 UniCou 加入 `school.pii_cleared` 收件者，也沒有 UniAuth 學號的副本要清除。

| 該成員目前的學號 | 已驗證學號（記憶體內）| 結果 |
| --- | --- | --- |
| 與已驗證學號相同（任何狀態：`claimed`／`confirmed`／`conflict`）| — | 狀態改為 `verified`，值不變。若原為 `conflict`，**不自動剝奪**同號的其他持有者（兩者都留，教師處理），只是這一列是已驗證的 |
| 沒有學號 | — | **不自動填入**（那會複製 UniAuth 的學號）。App 提示使用者自己填，下次核對即升為 `verified`。 |
| 與已驗證學號不同，狀態 `claimed` | — | 狀態改為 `mismatch`，並**回報使用者「與已驗證學號不符」**（使用者自己的資料：App 同時顯示兩者）；已在班上的人重新加入不會改學號，所以**請教師處理**（教師 `PATCH`），使用者可同時修正自己的 `default_student_no` 供下一門課使用 |
| 與已驗證學號不同，狀態 `confirmed`／`conflict`（教師的名冊）| — | **不覆蓋**，狀態改為 `mismatch`，教師在名冊看到（第 4 點）|

`mismatch`（CHECK 已允許，現在沒有程式寫入）：值保留，只表示「這個人的已驗證學號與名冊不同」；不存已驗證學號本身。

**3. 誰解決**
- **教師（教職員）有最終決定權**：對 `mismatch` 或 `conflict` 的成員用現有 `PATCH …/student-no`（確認或改成別的值）處理；教職員確認後狀態為 `confirmed`，並把決定時間記入稽核。
- **使用者**只能核對自己、看到不符，不能直接改課程的名冊值（名冊是教師的）。
- 已被教職員處理過的列，**不會被下一次「核對」再標成 `mismatch`**，除非 UniAuth 的驗證在該次決定**之後**才更新（比較快照的 `verifiedAt`／`lastReverifiedAt` 與稽核時間）；否則使用者每按一次都會把教師的決定翻掉。
- 兩位成員互相衝突時（`conflict`），**已驗證的那位**勝出的意思只是「他是 `verified`、教師有證據」；系統不替教師刪任何人的學號。

**4. 教師看到什麼、稽核**
- 名冊與 `GET members`：每位學生的 `student_no_state`（已驗證／已確認／未核對／衝突／不符），可依狀態篩選與計數；**教師看不到 UniAuth 的學號本身**，只看到名冊值與狀態（`mismatch` 時看不到「驗證學號是多少」，要教師向學生確認）。
- 不推播（D-18 的推播範圍很窄）；教師開名冊／衝突清單時看到。
- 稽核（`audit_events`，details 只放課程 id 與狀態，**不放學號**）：`student_no.verified`、`student_no.mismatch`（actor＝該使用者），教職員處理沿用 `roster.student_no`。

**5. 失效與降級**
- UniAuth 驗證被撤銷或解除（`school.verification_revoked` 事件）時，該使用者所有 `verified` 的列降回 `confirmed`（一條 UPDATE；值本來就是名冊的，沒有副本）。**到期不自動降級**（沿用 §3 的「查詢時比對」：驗證仍屬於這個人，只是需要續期）；使用者再次核對時才重新判斷。
- 帳號刪除與保存期限：與其他學號相同（§15.1 G1–G3），`verified` 沒有特別保存。

**6. 暫不處理**：同一人有多個有效驗證（一個地區一個，沒有此情形）；學校改學號（畢業後的新學號）—使用者重新驗證、教師處理 `mismatch`。

### 16.3 屆時 `api/src/lib/uniauth.ts` 的型別增補（現在不做）

除 §15.5 的清單外：`UniAuthVerificationView` 的 `studentNumber: string | null` 要實際使用；方式字面值加 `'sso'`（U-1）；`UniAuthEvent` 加 `{ type: 'school.pii_cleared'; userId: string; clearedAt: number }`；`UniAuthRpc.getSchoolStatus` 已在 §15.5。`check-contract.mjs`：UniCou 宣告型別後移除 `omitted`，並刪掉 `PENDING_EVENTS.UniCou` 的 `school.pii_cleared`（改由實際列出該型別滿足）。

### 16.4 在此之前 UniAuth 必須保持不動

`getSchoolStatus`（含 `studentNumber`、`eduEmail`、`studentIdRequests` 欄位與「只有本人操作」的限制）、`school_verifications`（含 `student_number`、`method`、`expires_at`）、`student_id_requests`（含學生證審核與 R2 圖片流程），以及 `school.pii_cleared` 的清除規則與 `PII_MIRROR_PRODUCTS`。UniCou 現在雖不讀學號，這些是預留路徑的前提；UniAuth 不應因「UniCou 沒用」而移除或改成不回學號。
