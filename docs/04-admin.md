# UniCou 管理後台設計（Admin）

> 版本：v0.3（草案）｜日期：2026-12-03
> 範圍：新增 `admin/`（Astro 靜態站）與 `api/` 後端的 admin 擴充。
> 依據：SDD §6（認證）、§9.2（平台管理）、§22.10（節次表）、§22.11（封存課程）。
> v0.2 加入多校：新增 `schools`，節次表分「平台預設」與「各校」兩層（§4.3）。
> v0.3 school_admin 的使用者、課程、總覽一律限定自己的學校；沒有學校的 school_admin 不能使用後台（§2「學校隔離」）。
> v0.4（2026-12-09）恢復教師審核（A-07，SDD §22.33）：新增「教師審核」頁與 `/admin/teacher-applications`，總覽加 `pending_teachers`（§4.5）。
> 本文件改變 SDD 的一個前提：SDD §1 原本「admin 只負責平台維運、不是學校行政後台」。
> 現在新增「校方」管理者負責校務管理，`admin` 維持平台維運。校方以 `users.admin_scope = 'school'` 表示（見 §4.1）。

> 暫行：`TEACHER_REVIEW="0"`（`wrangler.jsonc`，目前線上值）時教師申請不經審核，學生在 App 勾選並送出就立即成為教師（`closed_via=self`、稽核 `teacher.self_service`）；改回 `"1"` 即恢復審核。此時「教師審核」頁只會有改設定前遺留的申請。

## 1. 目標與使用者

| 使用者 | 全域角色 | 要解決的事 |
|---|---|---|
| 超級管理員（網站擁有者） | `admin`＋`admin_scope=super` | 平台管理員的全部權限，另外獨有：授予或收回平台管理員與超級管理員、全站預設節次表（`/admin/settings/periods`）（migration 0002） |
| 平台維運 | `admin`＋`admin_scope=platform` | 帳號與權限、教師開通、停權、稽核查詢；可授予或收回 `school_admin`；不能授予、收回或修改平台／超級管理員，也不能改全站預設節次表 |
| 校方（教務、教發、資圖、電算） | `admin`＋`admin_scope=school`（下稱 school_admin），並綁定一間學校（`users.school_id`） | 看使用概況、審核申請自己學校的教師、管理課程（含封存）、維護**自己學校**的節次表、處理學生／教師帳號停用 |

不做（維持 SDD 排除項）：社群、點數、PPT 套件、題庫審閱。**admin 與 school_admin 都不自動取得課程內權限**，也看不到任何學生作答內容（匿名承諾，R-15）。

## 2. 權限矩陣

下表的 school_admin 指 `AUTH_BACKEND=local` 的校方帳號（本機開發與測試）。`AUTH_BACKEND=uniauth` 的校方管理者與三種職務見下一小節「校方職務」。

| 功能 | admin | school_admin | 說明 |
|---|---|---|---|
| 登入後台 | ✓ | ✓ | 其他角色一律 403，登入頁顯示「無後台權限」並登出 |
| 總覽統計 | ✓（全平台） | ✓（僅自己的學校） | 只有彙總數字，無個資 |
| 使用者列表／搜尋 | ✓ | ✓（僅自己學校的使用者） | 自己學校的 admin／school_admin 也會列出，但管理動作受限；帶他校 `school_id` 得 `admin.errForbiddenTarget` |
| 停權、停用（`is_banned`／`is_active`） | ✓ | ✓（僅自己學校的 student／ta／teacher） | 不可對 `admin`、`school_admin` 動手；他校或未指定學校的帳號一律 404 |
| 修改角色 | ✓（含 `school_admin`、`admin`） | ✓（僅自己學校的 student↔teacher） | 授予 `school_admin`／`admin` 只有 admin |
| 教師申請審核 | ✓（全部，含未選學校者） | ✓（僅申請自己學校者） | 核准即成為教師、退回須填理由（§4.5）；他校或未選學校的申請 404；只看「未選學校」（`no_school`）僅 admin |
| 修改自己 | ✗ | ✗ | 沿用 `admin.errSelfModify` |
| 課程列表／詳情 | ✓ | ✓（僅自己學校的課程） | 唯讀資訊：擁有者、人數、活動數、封存狀態；為某校匯入的課程歸該校，其他課程依開課教師的學校歸校，他校課程 404 |
| 封存／取消封存課程 | ✓ | ✓（僅自己學校的課程） | 稽核 `course.archive`／`course.unarchive` |
| 學校管理（新增／改名／學期制／刪除） | ✓ | ✗ | 平台層級；有成員的學校不能刪 |
| 學校節次表 | ✓（任一間學校） | ✓（僅自己的學校） | `/admin/schools/{id}/periods`；未綁學校的 school_admin 得 `admin.errNoSchool` |
| 平台預設節次表 | ✓（僅超級管理員） | ✗ | `/admin/settings/periods`；學校沒設自己的表時沿用它 |
| 指派使用者所屬學校 | ✓ | ✗ | 使用者也可自己在 App 選學校（`PATCH /me`）；已綁定學校帳號的人與 school_admin 不行（409 `users.errSchoolManaged`） |
| 稽核查詢 | ✓ | ✓（僅自己學校的紀錄，不含 IP／裝置） | `audit_events.school_id`（migration 0041） |

**學校隔離**：school_admin 在每個 `/admin/*` 路由都只限自己的學校——讀取強制過濾、單一使用者／課程在存取與寫入前檢查所屬學校（他校＝404，寫入的 SQL 也再比對一次學校）、帶他校的 `school_id`／`schoolId` 得 403 `admin.errForbiddenTarget`。沒有綁學校的 school_admin 在所有 `/admin/*` 一律 403 `admin.errNoSchool`。人依 `users.school_id` 歸校；課程先看 `courses.school_id`（為該校匯入的），沒有才依開課教師的學校（規則只寫在 `services/admin/courseScope.ts`）。沒有學校的人不屬於任何 school_admin，其課程除非是為某校匯入的也一樣。

### 校方職務（`AUTH_BACKEND=uniauth`）

- 平台與超級管理員照舊看 `users.role`／`admin_scope`，不呼叫 UniAuth。
- 校方管理者只來自 UniAuth 的授權：每個後台請求問一次 `getStaffScopes`，不快取；逾時或沒有回應 503 `common.errUnavailable`，授權休眠（沒有強驗證方式）403 `auth.errSecondFactorRequired`（`via: account_center`），沒有任何學校 403。`users.admin_scope='school'` 不再有任何效力。只考試的登入與 AI 工具永遠沒有校方管理權限。
- UniAuth 的學校代碼經 `schools.uniauth_id` 對到本站學校（`lib/cache.ts`，名稱空間 `school-links`），本站沒有的學校忽略；全域或區域範圍的 `unicou.*` 授權在這裡沒有作用。
- 針對哪一間學校：路徑的 `schoolId`，否則查詢參數 `school_id`（所有校方路由都接受，含寫入）。只管一間時可省略；管多間而省略 400 `admin.errSchoolRequired`；不是自己的學校 403 `admin.errForbiddenTarget`；路徑與查詢參數互相矛盾 400。平台管理員省略＝全部，`school_id` 只用來縮小列表。

| 權限（`unicou.school.*`） | 學校擁有者 | 資訊人員 | 教務人員 | 路由（`/admin` 之後） |
|---|---|---|---|---|
| `view` | ✓ | ✓ | ✓ | GET `overview`、`stats/{active-users,timeseries,engagement,retention,alerts}`、`courses`、`courses/{cid}`、`schools`、`schools/{id}/periods`、`trust-pack` |
| `sources` | ✓ | ✓ | | GET／PUT `schools/{id}/roster-source`、GET `schools/{id}/sso` |
| `import` | ✓ | ✓ | ✓ | GET `schools/{id}/roster-syncs`、POST `schools/{id}/roster-source/run`、`schools/{id}/imports*`（分段匯入，SDD 22.116）、GET／POST／PUT `schools/{id}/terms*`（SDD 22.117） |
| `teaching` | ✓ | | ✓ | GET `stats/alerts/export`、GET `users`、GET／PATCH `users/{uid}`、GET `teacher-applications`、GET `teacher-applications/{appId}`、POST `…/approve`、`…/reject`、PATCH `courses/{cid}`、POST `courses/{cid}/teacher`、PUT `schools/{id}/teacher-rules`、PUT／DELETE `schools/{id}/periods` |
| `audit` | ✓ | ✓ | | GET `audit` |

- 另有：GET `me`（任何管理者）。只限平台：`reports*`、`site-notice`、POST `schools`、`schools/registry-sync`、PUT `schools/{id}/uniauth`、PATCH／DELETE `schools/{id}`、PUT／DELETE `schools/{id}/sso`、POST `sso/discover`。只限超級管理員：`settings/periods`。
- 沒有 `teaching` 的人看課程時不回教師信箱，也不能用信箱搜尋。
- 校方指定無主課程的新教師：課程仍歸該校，新教師的信箱須屬於該校（與名單匯入同一個網域檢查，否則 400 `schools.validation.rosterStaffDomain`，不透露該信箱有沒有帳號）。
- 校方管理者不能變更任何管理某校或平台的帳號（寫入前另問一次該帳號的授權）。管理某校的教師照常教學，也可以改自己的學校。
- `uniauth` 下不能再授予 `admin_scope=school`（409 `admin.errRolesInUniauth`）；既有的可改回教師。
- MCP／AI 工具：經 UniAuth 授權的校方管理者沒有 admin 工具。

所有寫入需要「近期登入」（`requireRecentSignIn`；標記檢舉為已處理除外，它不改動內容或帳號；`POST /admin/sso/discover` 也除外，它只讀取、不儲存；`test/authz/adminRecentSignIn.test.ts` 逐一檢查 `/admin` 的寫入路由），超時後前端導向重新登入。

## 3. 頁面

網站基底路徑 `/admin`，全部為靜態頁，資料由瀏覽器向 `/api/v1` 取得。

| 路徑 | 頁面 | 內容 | 角色 |
|---|---|---|---|
| `/login/` | 登入 | 「用 CycleUni 帳號登入」；本機開發另有 Email 與密碼表單；成功後依角色導向 `/` | 公開 |
| `/` | 總覽 | 使用者數（依角色）、待審教師申請數（點擊進教師審核）、課程數（使用中／封存）、近 7 日開課活動與點名數；SA 只算自己的學校 | A、SA |
| `/teachers/` | 教師審核 | 教師申請列表（預設待審），篩選狀態、學校（A；含「未選學校」）、搜尋申請人；每列：申請人、Email、目前角色與學校、申請學校、送出時間；動作：核准（確認）、退回（必填理由 1–500 字）；已結案顯示結果、理由、審核者與結案來源（§4.5）。共用 CycleUni 帳號時，頁首選定一間學校後另有「教師規則」（誰不經審核即成為教師；儲存需近期登入） | A、SA |
| `/alerts/` | 學習預警 | 依系所／課程彙總期間內的學習預警（預警學生、各規則次數、已關懷／已處理比例），匯出 CSV／Excel，對應高教深耕「學習預警與輔導」（SDD 22.23）；A 可選全平台或單一學校，SA 固定自己的學校 | A、SA |
| `/stats/` | 統計 | 活躍使用者（DAU／MAU／7・30 日活躍／黏著度）、使用趨勢、教學參與、學期留存（見 §4.4）；A 可選全平台或單一學校，SA 固定自己的學校 | A、SA |
| `/users/` | 使用者 | 搜尋（姓名／學校名稱／ID；超級管理員勾選顯示電子郵件後可搜 Email）、角色／學校篩選、游標分頁；列上動作：停用、停權、改角色。SA 只列自己學校，不顯示學校篩選與學校欄 | A、SA |
| `/courses/` | 課程 | 搜尋、學期、封存篩選、分頁；欄位：標題、學期、擁有者、成員數、活動數、建立時間、狀態。SA 只列自己學校 | A、SA |
| `/courses/detail/?id=` | 課程詳情 | 基本資料、擁有者、成員數（student／ta）、活動／點名／作業數量、封存切換 | A、SA |
| `/schools/` | 學校 | 學校清單（成員數、是否有自己的節次表、學期制）、新增／改名／設定學期制／刪除；共用 CycleUni 帳號時另有「主檔與教師規則」（學校代碼與教師審核頁的同一組教師規則） | A |
| `/settings/periods/` | 節次表 | 頂端選擇對象：A 可選任一學校（超級管理員另可選「平台預設」）；SA 固定為自己的學校。編輯節次、還原（學校 → 改用平台預設；平台預設 → 內建） | A、SA |
| `/reports/` | 檢舉 | 檢舉列表（預設未處理），篩選狀態與類型、分頁；不顯示檢舉人（SDD §22.63） | A |
| `/reports/detail/?id=` | 檢舉詳情 | 被檢舉的內容、理由、檢舉人、所屬帳號與課程；標記為已處理、關閉題目集的分享連結。每次打開寫稽核 | A |
| `/audit/` | 稽核 | 依操作者、課程篩選，展開 details | A |

「角色」欄的 A 是平台管理員，SA 是校方管理者（實際依下面的權限）。導覽與頁面依 `GET /admin/me` 顯示；伺服器端仍會再檢查（前端只是不提供會被拒絕的東西）。

### 3.0 主控台：權限與學校

- **入口**：每頁同時讀 `GET /me` 與 `GET /admin/me`，能否進後台只看後者（`users.role` 不算）：有校方授權的教師或一般使用者可以進入；403（`common.errForbidden`、`admin.errNoSchool`）登出並顯示「此帳號沒有後台權限」。授權休眠照舊導向帳號中心重新登入；503 顯示暫時無法使用。帳號頁在尚未新增第二要素時仍可開啟。判斷都在 `admin/src/lib/access.ts`。
- **學校**：學校頁的網址帶 `?school_id=`，後台內的連結都帶著它，對接受 `school_id` 且路徑沒有學校的 `/admin/*` 呼叫一併送出（`lib/api.ts`）。頁首的學校選單：平台管理員為「所有學校」加各校；管理多校者只列自己的學校、一定選著一間（本分頁上次用的，否則第一間）；只管一校者只顯示校名。換學校留在原頁，丟掉游標與紀錄代碼（詳情頁回列表）。平台專用頁不顯示選單，但連結保留原選擇。各頁不再另有學校篩選；教師審核只剩平台看全部學校時的「未選學校」。
- **需要一間學校的頁面**（節次表、校務系統串接）：平台管理員未選時只顯示「請選擇學校」；超級管理員在節次表未選學校即「平台預設」。
- **失效的網址**：學校不是自己的，改用自己的學校；呼叫得到 403 `admin.errForbiddenTarget` 或 400 `admin.errSchoolRequired` 且該校已不在 `/admin/me` 中，也一樣。
- **權限**（`unicou.school.*`，平台管理員全部可用）：

| 頁面 | 需要 | 校方看到的 |
|---|---|---|
| 總覽、課程、統計、學習預警、節次表、資料審查包 | `view` | 自己學校；學習預警匯出、課程封存與指派教師、節次表編輯另需 `teaching`（沒有就不顯示）；沒有 `teaching` 的課程列表沒有教師信箱 |
| 教師審核、使用者 | `teaching` | 自己學校 |
| 校務系統串接 | `import` | 「匯入」（檔案匯入、匯入紀錄與單筆頁）與「學期」分頁；`sources` 另有「來源」分頁：校務 API 與登入設定（`local` 後端唯讀；共用帳號時是一個通往帳號中心 `admin/school-sign-in?school=<uniauth id>` 的連結，學校未對應主檔時只顯示一行說明；平台管理員另看得到回呼網址） |
| 稽核 | `audit` | 自己學校的紀錄 |
| 學校、檢舉、全站公告 | 平台 | 不顯示 |

- 選單只列得開的頁面，空的組不顯示。直接以網址開沒有權限的頁面，只顯示一行「你沒有權限執行此操作。」。
- **校園登入與管理員**：`uniauth` 下，所選學校有 `uniauth_id`，且是平台管理員或有 `sources`（擁有者、資訊人員）時，選單連到帳號中心的 `admin/school-staff?school=<uniauth_id>`（位址取自 `GET /config` 的 `account_center_url`）。使用者頁的角色表單在 `uniauth` 下不提供「校方」，既有的校方帳號仍可改回。

### 3.1 線框（桌面）

```
┌ UniCou ADMIN ───────────────────────────────────────── 王小明 ┐
├───────────────┬──────────────────────────────────────────────┤
│ 總覽          │ 總覽                                         │
│ 審核          │ ┌使用者──┐ ┌課程────┐ ┌近7日活動┐            │
│  教師審核 (3) │ │ 4,210  │ │ 186/12 │ │ 942     │            │
│  檢舉         │ └────────┘ └────────┘ └─────────┘            │
│ 人員與課程    │                                              │
│  使用者 …     │                                              │
└───────────────┴──────────────────────────────────────────────┘
```

**選單分組**（`admin/src/layouts/Layout.astro` 的 `navGroups`；新頁面要歸入一組，不另外平鋪，並在 `lib/access.ts` 的 `PAGES` 宣告權限）：總覽｜審核（教師審核、檢舉）｜人員與課程（使用者、課程、學校）｜數據（統計、學習預警）｜設定（節次表、校務系統串接、校園登入與管理員、全站公告）｜紀錄與文件（稽核、資料審查包）。寬螢幕時選單在品牌、學校與帳號下方自成一列。

**按鈕排列**：篩選條件靠左，對篩選結果的動作（匯出）在同一列靠右（`.filters .tools`）；表單的「儲存」在右端，移除設定、立即同步等其他動作在左端（`.apart-start`）；列表每列的刪除排最後、紅色。欄位多的表單依用途分段加小標，寬度足夠時一列兩欄。

行動裝置（寬度 760px 以下）：選單收進右上「選單」按鈕，展開後仍依組顯示，有待處理件數時按鈕上有紅點；表格轉為卡片列。

## 4. 後端

不另開 admin API Worker：既有 `/api/v1/admin/*` 已在同一個 Worker，只需擴充。理由：認證、稽核、D1 同一份；admin 流量極低，不值得多一個 Worker 與一組綁定。

### 4.1 角色

- `users.role` 維持四值；新增欄位 `users.admin_scope`（`super`｜`platform`｜`school`，預設 `platform`，migration 0001、0002 加 `super`），只在 `role='admin'` 時有意義。`super` 以上的層級不存在；`super`、`platform` 都看得到所有學校（程式碼用 `adminScope !== 'school'`）。
- 只有 `super` 能授予、收回或修改 `platform`／`super` 管理員（`updateUser`：平台管理員要把某人升成 admin 時必須明確給 `admin_scope=school`，否則 403 `admin.errForbiddenTarget`）；`/admin/settings/periods` 宣告 `adminRoute('super')`。第一位超級管理員用 SQL 設定（runbook-launch §10）。
- 為什麼不是新的 `role` 值：改 CHECK 要重建 `users` 表，`DROP TABLE users` 的隱含 DELETE 會觸發子表的 `ON DELETE CASCADE`，有資料遺失風險。欄位新增則零風險，既有 admin 自動是 platform。
- `/me` 回傳新增 `admin_scope`；前端只把它當文字顯示，導覽與權限取自 `GET /admin/me`（§3.0）。
- `/admin/*` 的每條路由以 `adminRoute(權限 | 'platform' | 'super')` 宣告需要什麼（`middleware/adminAccess.ts`；`test/authz/adminRoutes.test.ts` 檢查沒有漏掉）；服務層只收到限定的學校 `schoolOf(c)`（平台管理員為 `null`＝全部）。
- school_admin 不可：修改任何 `admin` 帳號（含同為校方者）、授予 `admin` 角色、設定 `admin_scope`；違者 403 `admin.errForbiddenTarget`。也碰不到他校的資料（§2「學校隔離」）；沒有學校的 school_admin 一律 403 `admin.errNoSchool`。授予校方身分（`local`）＝platform admin 對一般帳號送 `{role:'admin', admin_scope:'school'}`。

### 4.3 多校與節次表

- `schools(id, name, periods_json NULL, created_at, updated_at, updated_by)`，名稱不分大小寫唯一（migration 0001）。`users.school_id`（可空、`ON DELETE RESTRICT`）表示所屬學校。
- 使用者可在 App 自己選學校（或不選）；管理員也能指派。日後若綁學校 SSO，才由網域決定學校（不影響本設計）。
- **節次表解析**：課程自訂／個人自訂 →「學校層」→ 內建。學校層 ＝ 所屬學校自己的表，沒有就用平台預設（`platform_settings.school.periods`），再沒有就是內建。課程用**開課教師所屬學校**的表，個人用自己所屬學校的表。回應的 `source` 語意不變（學校層一律 `school`，只有內建是 `default`），App 不用改；管理端另有 `own` 區分是不是該層自己設的。
- **一致性**：現有課堂時段只存節次序號，所以改某校的表或平台預設時，時段跟著原本的節次移動（比對規則見 SDD §22.10）；有時段的第一節或最後一節會消失就拒絕（400 `fields.periods = courses.validation.periodsMeetingOutOfRange`，附 `course_count`），讀取之後表已被別人改過回 409 `common.errConflict`。使用者換學校不移動時段，超出新表長度即拒絕（`fields.school_id`）。只計入「沒有自訂表、實際會用到該層」的課程。
- **快取**：沿用單一版本號 `school-periods`（資料庫 `cache_versions`），任何學校層變更（任一校的表、平台預設、成員換校、刪校）都遞增，所有課程快取鍵一起換。
- 公開的 `GET /periods` 不帶參數時仍只回平台預設（登入前沒有學校脈絡）；帶 `school_id` 則回該校的學校層表。
- 稽核：`school.create`／`school.update`／`school.delete`、`school.periods`（`details.count` 或 `cleared`）；平台預設仍是 `settings.periods`。

### 4.2 端點

| 方法 | 路徑 | 角色 | 說明 |
|---|---|---|---|
| GET | `/admin/overview` | A、SA | 彙總統計（見 4.3），`private, no-store`；SA 只算自己的學校 |
| GET | `/admin/stats/active-users?days=&school_id=` | A、SA | 活躍使用者（§4.4）；未設定 Analytics Engine 讀取時回 `{available:false}` |
| GET | `/admin/stats/timeseries?days=&school_id=` | A、SA | 每日（`days=1` 為每小時）新帳號、新課程、開始的活動、作答、點名、簽到 |
| GET | `/admin/stats/engagement?days=&school_id=` | A、SA | 期間內的課程使用率、參與學生、出席率、作答率與作答時間中位數、作業準時率 |
| GET | `/admin/stats/retention?terms=&role=&school_id=` | A、SA | 學期留存（`role` = `student`｜`teacher`，`terms` 1–8） |
| GET | `/admin/stats/alerts?days=&school_id=` | A、SA | 學習預警依系所／課程彙總（SDD 22.20），`days` 1–400，預設 180 |
| GET | `/admin/stats/alerts/export?days=&school_id=&format=csv\|xlsx` | A、SA | 同上，每門課一列的檔案 |
| GET | `/admin/users` | A、SA | 既有；新增 `admin_scope`、`school_id` 篩選，回應含 `admin_scope`、`school:{id,name}\|null`；SA 固定為自己的學校，帶他校 `school_id` 得 403 |
| PATCH | `/admin/users/{uid}` | A、SA（受限）＋近期登入 | 既有；加目標與角色限制；`school_id` 只有 A 能改（SA 送出得 `admin.errForbiddenTarget`）；SA 對他校帳號得 404 |
| GET | `/admin/teacher-applications?status=&school_id=&no_school=&q=&cursor=&limit=` | A、SA | 教師申請（§4.5）；SA 只列申請自己學校者 |
| POST | `/admin/teacher-applications/{appId}/approve` | A、SA＋近期登入 | 核准；student 改為 teacher（回 `promoted`）；已結案 409 `admin.errApplicationClosed`；SA 對他校申請 404 |
| POST | `/admin/teacher-applications/{appId}/reject` | A、SA＋近期登入 | body `{reason}`（必填 1–500 字，申請人看得到）；其餘同上 |
| GET | `/admin/courses?q=&archived=&cursor=` | A、SA | 課程列表（含擁有者、成員數）；SA 只列自己學校的課程 |
| GET | `/admin/courses/{cid}` | A、SA | 課程詳情與計數；SA 對他校課程得 404 |
| PATCH | `/admin/courses/{cid}` | A、SA＋近期登入 | body `{archived: boolean}`；稽核 `course.archive`／`course.unarchive`；SA 對他校課程得 404 |
| GET | `/admin/reports?status=&kind=&cursor=&limit=` | A | 檢舉列表（SDD §22.63） |
| GET | `/admin/reports/{rid}` | A | 單筆檢舉全文與檢舉人；寫稽核 `admin.report_view` |
| POST | `/admin/reports/{rid}/resolve` | A | 標記為已處理（同一內容的一起） |
| DELETE | `/admin/reports/{rid}/share` | A＋近期登入 | 關閉被檢舉題目集的分享連結；稽核 `admin.question_set_unshare` |
| GET | `/admin/me` | 任何管理者 | `{platform, super, schools:[{id,name,uniauth_id,permissions}]}`（平台管理員 `schools` 為空） |
| GET | `/admin/audit?actor=&course=&school_id=` | A、SA（`audit`） | 校方只看自己學校的紀錄，不含 IP 與瀏覽器；平台看全部，可用 `school_id` 篩選 |
| POST | `/admin/schools/{schoolId}/imports` | A、校方（`import`）＋近期登入 | 開始一次檔案匯入 `{term, file_name, rows}`（201）；本校已有未完成的匯入 409 `admin.errImportRunExists`（SDD 22.116） |
| PUT | `/admin/schools/{schoolId}/imports/{runId}/rows` | 同上，僅開始者 | 每次至多 500 列、256 KB，各帶列號 `n`；重送不重複 |
| POST | `…/imports/{runId}/check` | 同上，僅開始者 | 列數不足 409 `admin.errImportIncomplete`；之後由 `ImportRunner` 檢查 |
| GET | `…/imports`、`…/imports/{runId}?cursor=`、`…/imports/{runId}/courses/{code}?cursor=` | A、校方（`import`） | 列表、結果（計數與課程，每頁 50）、一門課的加入、移除與問題（每頁 200） |
| POST | `…/imports/{runId}/apply`、`…/cancel` | 同上＋近期登入 | 套用 `{accept_held?}`（被攔下而未接受 409 `admin.errImportHeld`；平台管理員檢查的只能由平台管理員套用 403 `admin.errImportPlatformOnly`）；套用開始後不能取消 |
| GET | `…/imports/{runId}/problems?part=courses｜people&cursor=` | A、校方（`import`） | 問題清單，每頁 500，供 CSV 匯出（SDD 22.117） |
| GET／POST | `/admin/schools/{schoolId}/terms` | 同上；POST＋近期登入 | 學期清單 `{results:[{code,name,first_day,last_day,current}]}`；新增（201）：代碼重複 409 `admin.errTermExists`、日期重疊 409 `admin.errTermOverlap`、超過上限 409 `common.errLimitReached` |
| PUT | `/admin/schools/{schoolId}/terms/{code}` | 同上＋近期登入 | 修改一個學期，回同樣的清單；沒有該學期 404 |
| GET | `/admin/schools` | A、SA | A 回全部（含成員數）；SA 只回自己的學校（沒有學校得 `admin.errNoSchool`） |
| POST／PATCH／DELETE | `/admin/schools`、`/admin/schools/{schoolId}` | A＋近期登入 | 建立（201）、改名或設定學期制（PATCH 的 `name`、`term_region`，至少一個；學期制見 SDD §22.62）、刪除（204；有成員 409 `admin.errSchoolInUse`；名稱重複 409 `admin.errSchoolNameTaken`） |
| GET/PUT/DELETE | `/admin/schools/{schoolId}/periods` | A、SA（僅自己的學校）；PUT、DELETE＋近期登入 | 回 `{periods, source, own, updated_at, updated_by}`；`own=false` 表示沿用平台預設；DELETE＝改用平台預設 |
| GET/PUT/DELETE | `/admin/settings/periods` | A（僅超級管理員）；PUT、DELETE＋近期登入 | 平台預設節次表 |
| GET | `/periods?school_id=` | 公開 | 不帶參數＝平台預設；帶 `school_id`＝該校的學校層表（自己的 → 平台預設 → 內建），未知學校 404、格式錯 400。App 的「從學校帶入」使用 |
| GET | `/schools` | 公開 | 選學校用，`{results:[{id,name}]}`，`public, max-age=60` |
| PATCH | `/me` | 本人 | 新增 `school_id`（uuid 或 `null`） |

### 4.3 `/admin/overview` 回應

```json
{
  "users": { "total": 0, "student": 0, "ta": 0, "teacher": 0, "school_admin": 0, "admin": 0, "banned": 0 },
  "pending_teachers": 0,
  "open_reports": 0,
  "courses": { "active": 0, "archived": 0 },
  "last_7d": { "activities": 0, "attendance_sessions": 0, "new_users": 0 },
  "generated_at": 0,
  "import_run": { "id": "…", "status": "held" }
}
```

`import_run` 是所選學校最近一筆匯入在 `held` 或 `failed` 時的 `{id, status}`，否則 `null`（需要 `unicou.school.import`，SDD 22.117）。全部以單次 `db.batch` 的 COUNT 完成，不碰個別作答資料。SA 的數字只算自己的學校（人依 `users.school_id`，課程與其活動、點名依課程的學校），與 §4.4 統計同一套歸校與計數規則；`pending_teachers` 是待審教師申請數，SA 只算申請自己學校的（依申請選的學校，不是申請人的學校）。`open_reports` 是未處理的檢舉數，SA 為 `null`。

### 4.4 統計（參照 UniBooks 的後台統計）

只回彙總數字，不回個別使用者或作答。SA 一律只看自己的學校（帶別校 `school_id` 得 403 `admin.errForbiddenTarget`，沒有學校得 `admin.errNoSchool`）；A 不帶 `school_id` 為全平台。人依 `users.school_id` 歸校，課程依 §2 的規則歸校。公開作答的訪客不算人；範例課程不算課程，裡面的活動也不算；已刪除的課程、活動、點名、作業及其中的作答、簽到、繳交都不算（學期留存例外：事後刪除不影響「當時有活動」）。「一天」是台北時間的一天。

- **期間** `days`：`1`（今天，從台北午夜起，圖表每小時一點）、`7`、`30`、`90`、`365`、`0`（全部；圖表只畫最近一年）。
- **活躍使用者**（`services/admin/activity.ts`）：登入後的每個 API 請求，由 auth middleware 寫一筆到 Analytics Engine 資料集 `unicou_activity`（同一 isolate 每人每 5 分鐘最多一筆；管理後台、背景 refresh、即時連線的重連不算）。欄位：index＝使用者 id、blob1＝學校 id、blob2＝使用者 id、blob3＝角色。讀取用 Analytics Engine SQL API（`COUNT(DISTINCT blob2)`），需要 vars `CF_ACCOUNT_ID` 與 secret `CF_ANALYTICS_TOKEN`（Account Analytics: Read）；任一沒設或查詢失敗就回 `{available:false}`。結果在 Cache API 快取 10 分鐘；Analytics Engine 約保留 90 天，所以 `days` 上限 90。
- **使用趨勢**：在 D1 依時間區間計數（一次查詢回每區間一列）。
- **教學參與**：課程使用率＝期間內有活動／點名／作業的課程 ÷ 使用中的課程；作答率＝期間內已結束的個人作答活動，作答人數 ÷ 開始當下的課程學生數；作答時間＝活動開始到交卷（最多取最近 5000 筆）；出席率＝（準時＋遲到）÷ 已結束點名的全部紀錄。
- **學期留存**：依第一次在 UniCou 有活動的學期分組（上學期 8–1 月、下學期 2–7 月，以民國學年標示），看之後每學期仍有活動的比例。學生的活動＝作答、簽到、繳交作業；教師的活動＝在自己的課程開始活動或點名。

### 4.5 教師審核（A-07，SDD §22.33）

- **誰要審**：只有自行申請（App 首次登入的歡迎頁選「我是教師」，或學生在設定中申請）。學校帳號登入帶教師身分、校方選課名單列為授課教師、管理員在使用者頁改角色都直接成為教師，並自動關閉該人的待審申請（結案來源 `sso`／`roster`／`admin`），不會出現在待審列表。
- **邀請連結**（SDD §22.114）：選定一間學校後，頁首「邀請連結」可建立（連結只顯示一次）、查看使用人數與結束該校的連結。經連結送出的申請標「受邀」並列出連結建立者與時間，可勾「只看受邀」（`invited=true`），照常一鍵核准；連結本身不授予身分，`TEACHER_REVIEW="0"` 時受邀申請也待審。
- **誰審**：申請時選的學校的 SA，以及 A；申請選「不在清單」（`school_id = null`）或學校被刪除者只有 A 審。與申請人帳號上的學校無關；核准也不改帳號的學校（沒有學校的仍沒有）。
- **列表**：`GET /admin/teacher-applications`，`status`（`pending` 預設｜`approved`｜`rejected`｜`withdrawn`｜`all`）、`school_id`（A）、`no_school=true`（A，只看未選學校）、`q`（申請人 Email／姓名）、游標分頁，新到舊。每筆：`id`、`school`（申請選的學校或 null）、`status`、`reject_reason`、`closed_via`、`created_at`、`reviewed_at`、`updated_at`、`user {id, email, display_name, role, school}`、`reviewed_by {id, display_name} | null`。
- **核准**：申請人若是 student 就改為 teacher（同一筆交易），App 下一個請求即可開課，不用重新登入；回應含 `promoted`。**退回**：理由必填，申請人在 App 看得到，可修改後重新申請。兩者都要近期登入，與使用者編輯共用 30/min 限流，結果以推播通知申請人（可在 App 關閉）；不寄信。
- **衝突**：同一筆被別人先處理、或申請人已撤回／被停權（停權、停用會自動關閉申請）→ 409 `admin.errApplicationClosed`，前端提示後重新整理列表。
- **稽核**：`teacher_application.approve`／`.reject`（`details {user_id, school_id}`，不放理由文字）；申請人的 `teacher_application.submit`／`.withdraw` 與自動關閉 `teacher_application.close` 也在稽核頁可查（A）。
- **保存期限**：已結案的申請（核准、退回、撤回、自動結案）在結案滿 183 天（`TEACHER_APPLICATION_RETENTION`）後由每日清理刪除，列表「已核准／已退回／已撤回／全部」只看得到近半年結案的；待審不刪。審核決定仍留在稽核紀錄（保存 365 天，`AUDIT_RETENTION_DAYS`），但不含申請內容與退回理由（SDD §22.33「資料保存」）。
- **前端（已實作）**：`admin/src/pages/teachers.astro`。篩選：狀態（預設待審）、申請學校（僅 A：全部／未選學校 → `no_school=true`／各校）、搜尋；欄位：姓名（下方附目前角色與帳號學校）、Email、申請學校、申請時間、狀態（已結案附結案方式、審核者與時間、退回理由）。核准先確認；退回開對話框填理由（必填、1–500 字，申請人會看到）。409／404 時提示並重新整理列表與待審數。導覽列「教師審核」旁的待審數取自總覽 `pending_teachers`（快取 5 分鐘，核准／退回後立即重讀）；總覽有「待審教師申請」卡與「前往審核」待辦。
- **本機測試帳號**：`pending@unicou.test`（待審，申請示範大學），可用 `school@unicou.test`（示範大學 SA）或 `admin@unicou.test` 審核（`api/scripts/seed-local.mjs`）。

## 5. 前端（admin/）

- **Astro 5 靜態輸出**，TypeScript；不引入 UI 框架。每頁一支 `src/scripts/*.ts`，共用 `lib/api.ts`、`lib/auth.ts`、`lib/ui.ts`。
- **登入**：`POST /auth/uniauth/exchange`（CycleUni 帳號；cookie 模式，`credentials: "include"`）。`GET /config` 的 `password_sign_in` 為 true（只有本機開發）才顯示密碼表單，走 `POST /auth/login`。
- **Session**：access 過期（`auth.errTokenExpired`，或瀏覽器已在 Max-Age 到時丟掉 access cookie 而回 `common.errUnauthorized`、且 `uc_session` 提示還在）→ 同一頁共用一次 `POST /auth/refresh` 後重試，所以後台開著超過 15 分鐘也不用重新登入；refresh 回 400／401／403 才導向登入，5xx 或連不上只顯示暫時無法使用。需要近期登入（`auth.errRecentSignInRequired`）→ 導向登入並帶 `?reauth=1`。每個請求都有時限（含讀取內容，`lib/api.ts`）：GET、refresh 與登出 30 秒，變更、上傳與檔案下載 120 秒。逾時視同連不上，顯示暫時無法使用；refresh 逾時不會登出，登出逾時仍算尚欠，變更逾時不會自動重送（伺服器可能已經完成）。
- **守衛**：每頁載入先送出欠的登出（02-SDD §6.2），沒有欠才取 `GET /me`（頁面開著時，其他分頁或 App 登出也會立即清除畫面並回登入頁），同時取 `GET /admin/me`（§3.0），被拒就登出並顯示無權限；導覽依權限渲染。
- **減少請求**（比照 UniBooks 的 AuthStore：資料取一次，過期才重取）：後台每頁都是整頁載入，所以 `GET /me`、`GET /admin/me`、各校的 `GET /admin/overview` 與 `GET /admin/schools` 存在分頁的 sessionStorage 60 秒（`cachedGet`，`lib/api.ts`），換頁不再重問。登入回應的 user 直接當作 `/me` 存起來；任何成功的變更請求（POST／PUT／PATCH／DELETE）、401／403、登出、進登入頁都會清空。學校頁一律重新取（它會改學校）並更新快取。統計頁只重抓請求網址真的變了的區塊（改期間不重抓留存；超過 90 天的期間是同一個活躍使用者請求）。這只是畫面上的捷徑，每個 `/admin/*` 請求伺服器仍會檢查權限。
- **錯誤**：以後端 `error-codes.json` 的代碼對應訊息（`admin/src/lib/errors.ts` 維護對照表）。
- **語言**：繁體中文／English，與 App 共用設定（C-AUTH-05）。同源，偏好存在 App `shared_preferences` 在網頁上用的同一個 localStorage 項目 `flutter.uc_language`（JSON 字串 `"system"`／`"zhTw"`／`"en"`）；跟隨系統時取瀏覽器第一個中文或英文語言，其他一律繁中。登入後規則同網頁版 App 的 `locale_sync.dart`（手機 App 只跟隨系統語言，不套用帳號的 `locale`）：跟隨系統就改用帳號的 `locale`，自己選過就以 `PATCH /me` 寫回帳號。字串以中文原文為鍵（`t('…')`），英文對照在 `admin/src/lib/i18n-en.ts`，缺鍵會是型別錯誤；靜態標記在載入時依原文翻譯，中英對不上一詞多譯的用 `原文#情境` 鍵與 `data-i18n`。切換語言在「帳號」頁與登入頁。
- **安全**：不使用 `innerHTML` 插入任何伺服器資料（一律 `textContent`）；CSP 以 `_headers` 限制 script／connect 來源；無 localStorage 存憑證。
- **設計**：淺色／深色跟隨系統，CSS 變數；表格、篩選列、對話框、Toast 皆自製。

### 5.1 部署

- 與 App、API 同一個 Worker（SDD §4.2）：`scripts/build-site.sh` 把建置結果放在整站 Static Assets 的 `/admin/`，W、D 兩階段都與 API 同源，沿用 `__Host-` cookie，無需 CORS。
- 建置時以 `PUBLIC_API_BASE` 指定 API 位置（整站建置固定 `/api/v1`；本機 `astro dev` 用 `http://localhost:8787/api/v1`）。
- `/admin/*` 的 `_headers` 會先移除 App 的標頭再設定自己的 CSP。

## 6. 稽核

封存／取消封存沿用 `course.archive`／`course.unarchive`（actor 為管理者，與擁有者操作同一個服務函式，行為一致）；既有 `admin.user_update`、`settings.periods` 不變；教師審核見 §4.5。`details` 不放 Email、密碼、權杖。

學期的新增與修改記 `school.term_add`、`school.term_update`。校務資料匯入記 `school.import_start`、`school.import_apply`、`school.import_cancel`、`school.import_finished`、`school.import_failed`（目標 `import_run`，只有計數與代碼，SDD 22.116）。

管理者對某校、其課程與其人員的操作另記 `audit_events.school_id`（migration 0041；目標是學校的舊紀錄已回填），校方的稽核頁只讀這些。

## 7. 之後再做（不在第一版）

學校綁定網域與 SSO 自動歸屬、App 端學校選擇器（後端 `GET /schools`＋`PATCH /me` 已備）、全站公告、系統狀態頁（佇列積壓、DLQ、Cron 最近執行）、匯出報表（CSV）、校方多單位（學院／系所）權限切分、帳號批次匯入。

## 8. 驗收

- 後端：`npm run check`（含 admin 權限矩陣——每條 `/admin/*` 路由另有同校／他校／無學校 school_admin 三種身分——以及 overview、courses、`admin.isolation` 測試）。
- 前端：`npm run build` 與 `npm run check`（`astro check`）通過；以本機 API 實際登入走一遍：停用使用者、封存課程、改節次表、以 `school@unicou.test` 核准或退回 `pending@unicou.test` 的教師申請。
