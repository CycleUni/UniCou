# UniCou 管理後台設計（Admin）

> 版本：v0.1（草案）｜日期：2026-11-25
> 範圍：新增 `UniCou-Admin`（Astro 靜態站）與 `UniCou` 後端的 admin 擴充。
> 依據：SDD §6（認證）、§9.2（平台管理）、§22.10（節次表）、§22.11（封存課程）。
> 本文件改變 SDD 的一個前提：SDD §1 原本「admin 只負責平台維運、不是學校行政後台」。
> 現在新增「校方」管理者負責校務管理，`admin` 維持平台維運。校方以 `users.admin_scope = 'school'` 表示（見 §4.1）。

## 1. 目標與使用者

| 使用者 | 全域角色 | 要解決的事 |
|---|---|---|
| 網站擁有者／平台維運 | `admin`＋`admin_scope=platform` | 帳號與權限、教師開通、停權、稽核查詢、系統設定；可授予或收回 `school_admin` |
| 校方（教務、教發、資圖、電算） | `admin`＋`admin_scope=school`（下稱 school_admin） | 看全校使用概況、審核教師身分、管理課程（含封存）、維護學校節次表、處理學生／教師帳號停用 |

不做（維持 SDD 排除項）：社群、點數、PPT 套件、題庫審閱。**admin 與 school_admin 都不自動取得課程內權限**，也看不到任何學生作答內容（匿名承諾，R-15）。

## 2. 權限矩陣

| 功能 | admin | school_admin | 說明 |
|---|---|---|---|
| 登入後台 | ✓ | ✓ | 其他角色一律 403，登入頁顯示「無後台權限」並登出 |
| 總覽統計 | ✓ | ✓ | 只有彙總數字，無個資 |
| 使用者列表／搜尋 | ✓ | ✓ | school_admin 看不到 admin／school_admin 以外的差別；兩者都列出，但管理動作受限 |
| 教師審核（approve／reject） | ✓ | ✓ | `teacher_status` 改 `approved`／`none` |
| 停權、停用（`is_banned`／`is_active`） | ✓ | ✓（僅 student／ta／teacher） | 不可對 `admin`、`school_admin` 動手 |
| 修改角色 | ✓（含 `school_admin`、`admin`） | ✓（僅 student↔teacher） | 授予 `school_admin`／`admin` 只有 admin |
| 修改自己 | ✗ | ✗ | 沿用 `admin.errSelfModify` |
| 課程列表／詳情 | ✓ | ✓ | 唯讀資訊：擁有者、人數、活動數、封存狀態 |
| 封存／取消封存課程 | ✓ | ✓ | 稽核 `course.archive`／`course.unarchive` |
| 學校節次表 | ✓ | ✓ | 既有 `/admin/settings/periods` |
| 稽核查詢 | ✓ | ✗ | 含 IP／裝置等維運資訊，只給平台管理者 |

所有寫入需要「近期登入」（`requireRecentSignIn`），超時後前端導向重新登入。

## 3. 頁面

網站基底路徑 `/admin`，全部為靜態頁，資料由瀏覽器向 `/api/v1` 取得。

| 路徑 | 頁面 | 內容 | 角色 |
|---|---|---|---|
| `/login/` | 登入 | Email、密碼、Turnstile；成功後依角色導向 `/` | 公開 |
| `/` | 總覽 | 使用者數（依角色）、待審教師、課程數（使用中／封存）、近 7 日開課活動與點名數、待辦卡片（待審教師） | A、SA |
| `/teachers/` | 教師審核 | 待審佇列：姓名、Email、申請時間；核准／退回；顯示審核歷程連結 | A、SA |
| `/users/` | 使用者 | 搜尋（姓名／Email）、角色／狀態篩選、游標分頁；列上動作：停用、停權、改角色 | A、SA |
| `/courses/` | 課程 | 搜尋、學期、封存篩選、分頁；欄位：標題、學期、擁有者、成員數、活動數、建立時間、狀態 | A、SA |
| `/courses/detail/?id=` | 課程詳情 | 基本資料、擁有者、成員數（student／ta）、活動／點名／作業數量、封存切換 | A、SA |
| `/settings/periods/` | 節次表 | 編輯學校預設節次、還原內建 | A、SA |
| `/audit/` | 稽核 | 依操作者、課程篩選，展開 details | A |

導覽列依角色顯示；伺服器端仍會再檢查（前端守衛只為體驗）。

### 3.1 線框（桌面）

```
┌ UniCou 管理後台 ────────────────────────── 王小明（校方） [登出] ┐
│ 總覽 │ 教師審核(3) │ 使用者 │ 課程 │ 節次表 │ 稽核(僅平台)        │
├──────────────────────────────────────────────────────────────┤
│ ┌使用者──┐ ┌待審教師┐ ┌課程────┐ ┌近7日活動┐                    │
│ │ 4,210  │ │   3    │ │ 186/12 │ │ 942     │                    │
│ └────────┘ └────────┘ └────────┘ └─────────┘                    │
│ 待辦：3 位教師等待審核 → [前往審核]                              │
└──────────────────────────────────────────────────────────────┘
```

行動裝置：導覽收進上方選單，表格轉為卡片列。

## 4. 後端

不另開 admin API Worker：既有 `/api/v1/admin/*` 已在 `unicou-api`，只需擴充。理由：認證、稽核、D1 同一份；admin 流量極低，不值得多一個 Worker 與一組綁定。

### 4.1 角色

- `users.role` 維持四值；新增欄位 `users.admin_scope`（`platform`｜`school`，預設 `platform`，migration 0020），只在 `role='admin'` 時有意義。
- 為什麼不是新的 `role` 值：改 CHECK 要重建 `users` 表，`DROP TABLE users` 的隱含 DELETE 會觸發子表的 `ON DELETE CASCADE`，有資料遺失風險。欄位新增則零風險，既有 admin 自動是 platform。
- `/me` 回傳新增 `admin_scope`；前端以 `role==='admin'` 且 `admin_scope` 決定導覽。
- `/admin/*` 以 `requireGlobalRole('admin')` 把關（兩種 scope 都進得來）；僅平台層的路由（稽核）再掛 `requirePlatformAdmin()`。
- school_admin 不可：修改任何 `admin` 帳號（含同為校方者）、授予 `admin` 角色、設定 `admin_scope`；違者 403 `admin.errForbiddenTarget`。授予校方身分＝platform admin 對一般帳號送 `{role:'admin', admin_scope:'school'}`。

### 4.2 端點

| 方法 | 路徑 | 角色 | 說明 |
|---|---|---|---|
| GET | `/admin/overview` | A、SA | 彙總統計（見 4.3），`private, no-store` |
| GET | `/admin/users` | A、SA | 既有；新增 `admin_scope` 篩選與欄位 |
| PATCH | `/admin/users/{uid}` | A、SA（受限）＋近期登入 | 既有；加目標與角色限制 |
| GET | `/admin/courses?q=&archived=&cursor=` | A、SA | 課程列表（含擁有者、成員數） |
| GET | `/admin/courses/{cid}` | A、SA | 課程詳情與計數 |
| PATCH | `/admin/courses/{cid}` | A、SA＋近期登入 | body `{archived: boolean}`；稽核 `course.archive`／`course.unarchive` |
| GET | `/admin/audit` | A | 既有，改為僅 admin |
| GET/PUT/DELETE | `/admin/settings/periods` | A、SA | 既有 |

### 4.3 `/admin/overview` 回應

```json
{
  "users": { "total": 0, "student": 0, "ta": 0, "teacher": 0, "school_admin": 0, "admin": 0, "banned": 0 },
  "pending_teachers": 0,
  "courses": { "active": 0, "archived": 0 },
  "last_7d": { "activities": 0, "attendance_sessions": 0, "new_users": 0 },
  "generated_at": 0
}
```

全部以單次 `db.batch` 的 COUNT 完成，不碰個別作答資料。

## 5. 前端（UniCou-Admin）

- **Astro 5 靜態輸出**，TypeScript；不引入 UI 框架。每頁一支 `src/scripts/*.ts`，共用 `lib/api.ts`、`lib/auth.ts`、`lib/ui.ts`。
- **登入**：`POST /auth/login`（`client: "web"`，cookie 模式，`credentials: "include"`）。Turnstile site key 取自 `GET /config`。
- **Session**：access 過期（`auth.errTokenExpired`）→ 自動 `POST /auth/refresh` 一次後重試；refresh 失敗導向登入。需要近期登入（`auth.errRecentSignInRequired`）→ 導向登入並帶 `?reauth=1`。
- **守衛**：每頁載入先 `GET /me`，角色不是 admin／school_admin 就登出並顯示無權限；導覽依角色渲染。
- **錯誤**：以後端 `error-codes.json` 的代碼對應中文訊息（前端 `lib/errors.ts` 維護對照表）。
- **安全**：不使用 `innerHTML` 插入任何伺服器資料（一律 `textContent`）；CSP 以 `_headers` 限制 script／connect 來源；無 localStorage 存憑證。
- **設計**：淺色／深色跟隨系統，CSS 變數；表格、篩選列、對話框、Toast 皆自製。

### 5.1 部署

- 獨立 Static Assets Worker `unicou-admin`（與 `unicou-app` 同模式）。
- D 階段路由 `unicou.example/admin`、`unicou.example/admin/*`，與 API 同網域，沿用 `__Host-` cookie，無需 CORS。
- W 階段（workers.dev 不同主機）：把 admin Worker 的 origin 加入 API 的 `APP_ORIGINS`。
- 建置時以 `PUBLIC_API_BASE` 指定 API 位置（預設 `/api/v1`，本機開發 `http://localhost:8787/api/v1`）。

## 6. 稽核

封存／取消封存沿用 `course.archive`／`course.unarchive`（actor 為管理者，與擁有者操作同一個服務函式，行為一致）；既有 `admin.user_update`、`settings.periods` 不變。`details` 不放 Email、密碼、權杖。

## 7. 之後再做（不在第一版）

全站公告、系統狀態頁（佇列積壓、DLQ、Cron 最近執行）、匯出報表（CSV）、校方多單位（學院／系所）權限切分、帳號批次匯入。

## 8. 驗收

- 後端：`npm run check`（含 admin 權限矩陣、overview、courses 測試）。
- 前端：`npm run build` 與 `npm run check`（`astro check`）通過；以本機 API 實際登入走一遍：審核教師、停用使用者、封存課程、改節次表。
