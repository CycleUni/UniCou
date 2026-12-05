# 05 · UniCou Proctor 後端規格（草案，未實作）

> 狀態：**規格草案，待確認後才寫後端。** 搭配 `UniCou Proctor` repo 的 `docs/DESIGN.md`。
> 格式沿用 SDD §11 的 API 表；功能 ID 沿用 T-EXAM-09／S-EXAM-03（D-07），新增 T-EXAM-10～13（見 §7）。

## 1. 範圍與原則

- Proctor 只負責「考試環境」與「事件回報」，**考卷內容、作答、交卷、批改全沿用現有 `/activities/{aid}/…`**。
- 學生仍用瀏覽器登入網頁；Proctor 視窗載入同一個 Flutter Web，以 Agent 換得的憑證作答。
- 心跳與事件**不進 CourseLive DO 的熱路徑**（SDD §10.8 不喚醒 DO）；寫入走獨立 DO `ProctorGate`（每個考卷一個）或 D1，見 §5。
- 隱私：只回報命中黑名單的程序名，不上傳完整清單；不截圖、不錄音。

## 2. 待決策（會影響規格，請先確認）

| # | 問題 | 建議 | 影響 |
|---|---|---|---|
| P-01 | 與 D-07「只記錄不處置」的關係 | 考卷設定 `proctor.mode`：`off`（預設）／`record`（只記錄，同 D-07）／`enforce`（斷線鎖卷、須老師解鎖） | 鎖卷只在 `enforce` 生效 |
| P-02 | Proctor session 失效時的交卷 | 鎖卷後學生草稿保留，解鎖後可續答；倒數時間不暫停（以考卷 `close_at` 為準） | 避免以斷線換時間 |
| P-03 | 座位對應 | v1 只存 `machine_name` 原樣顯示；教室座位表另開功能 | 無新資料模型 |
| P-04 | 不用 Proctor 的學生 | `enforce` 下一律須用 Proctor；老師可對個別學生「豁免」（`exempt`，記稽核） | 補考／無障礙 |

## 3. 資料模型（migration `0003_proctor.sql`）

**考卷設定**（沿用 activities 的 JSON 設定欄，不新增欄位）：

```jsonc
"proctor": {
  "mode": "off|record|enforce",
  "single_monitor": true,          // 偵測多螢幕
  "block_vm": true,
  "blocked_processes": ["line.exe","discord.exe","teamviewer.exe"],  // 命中即擋進場，且考試中命中記事件
  "allowed_apps": ["Code.exe","EXCEL.EXE"],                          // 考試中允許取得焦點的程式（可為空）
  "heartbeat_grace_s": 15          // 超過此秒數沒心跳視為斷線（Agent 每 3 秒一次）
}
```

**`proctor_sessions`**

| 欄位 | 型別 | 說明 |
|---|---|---|
| id | TEXT PK | uuid |
| activity_id, user_id | TEXT | 唯一鍵 `(activity_id, user_id)`：同一人同一考卷同時只有一個有效 session |
| state | TEXT | `launching`→`preflight`→`active`→`locked`／`ended` |
| launch_hash | TEXT | 一次性 launch token 的 SHA-256；用過即清空 |
| launch_expires_at | INTEGER | 簽發後 60 秒 |
| cred_hash | TEXT | Agent 憑證的 SHA-256（憑證本身只回給 Agent 一次） |
| machine_name | TEXT | 電腦名稱 |
| agent_version | TEXT | Proctor 版本 |
| last_heartbeat_at | INTEGER | 毫秒 |
| locked_reason | TEXT | `heartbeat_lost`／`tamper`／`staff` |
| unlocked_by | TEXT | staff user id |
| exempt | INTEGER | 0/1 |
| created_at, updated_at | INTEGER | |

**`monitor_events`**（取代 v2 預留）：`id, activity_id, user_id, session_id NULL, kind, detail JSON, at, source`。
`kind`：`blur`｜`focus`｜`multi_monitor`｜`vm`｜`blocked_process`｜`window_switch`｜`heartbeat_lost`｜`heartbeat_back`｜`tamper`｜`unlock`。
`source`：`web`（瀏覽器偵測，D-07 原有）｜`agent`。依 D-07：`blur` 超過 5 秒才寫入事件；`focus` 消除「離開中」標記但事件保留。

## 4. API

| 方法 | 路徑 | 角色 | 限流 | 冪等 | 功能 ID |
|---|---|---|---|---|---|
| POST | `/activities/{aid}/proctor/launch` | 學生（成員；考卷已 open；mode≠off） | 10/min per user | — | T-EXAM-10 |
| POST | `/proctor/exchange` | Agent（以 launch token 認證，無 Bearer） | 20/min per IP＋token | — | T-EXAM-10 |
| POST | `/proctor/preflight` | Agent（session 憑證） | 30/min | — | T-EXAM-11 |
| POST | `/proctor/heartbeat` | Agent（session 憑證） | 平台層寬限，約 30/min per session | — | T-EXAM-12 |
| POST | `/proctor/events` | Agent（session 憑證） | 120/min | 每筆 `client_id` 去重 | T-EXAM-09 |
| POST | `/proctor/end` | Agent（session 憑證） | 10/min | — | T-EXAM-10 |
| GET | `/activities/{aid}/proctor/sessions` | STAFF | R | — | T-EXAM-13 |
| GET | `/activities/{aid}/monitor-events?cursor=&user=` | STAFF | R | — | T-EXAM-09 |
| POST | `/activities/{aid}/proctor/sessions/{sid}/unlock` | STAFF | 60/min | — | T-EXAM-13 |
| POST | `/activities/{aid}/proctor/exempt/{uid}` | STAFF | 60/min | — | P-04 |

### 4.1 `POST /activities/{aid}/proctor/launch`
回應：`{ launch_url: "unicou-proctor://start?token=<t>&api=<origin>", expires_in: 60 }`。
`token` 為 32 bytes 隨機（base64url），只存雜湊。重複呼叫會作廢上一個尚未使用的 token。已有 `active` session 時回 409 `PROCTOR_SESSION_ACTIVE`（需先由老師解鎖／結束，避免一個帳號兩台電腦）。

### 4.2 `POST /proctor/exchange`
請求：`{ token, machine_name, agent_version, os }`。
成功回應：`{ session_id, credential, activity_id, config(proctor 設定), app_url, server_time }`。
token 一次有效、過期或已使用回 401 `PROCTOR_TOKEN_INVALID`。`credential` 只回這一次；之後 Agent 以 `Authorization: Proctor <credential>` 呼叫。`app_url` 是 Proctor 視窗應載入的考場頁（附一次性登入交換參數，作用同現有 Bearer，限定該 activity）。

### 4.3 `POST /proctor/preflight`
請求：`{ monitors: n, is_vm: bool, blocked_found: ["line.exe"], agent_version }`。
伺服器依考卷設定判定：全過 → state=`active`、回 `{ ok: true }`；否則 `{ ok: false, violations: [...] }`，state 維持 `preflight`，可重試。判定在伺服器，Agent 不自行決定放行。

### 4.4 `POST /proctor/heartbeat`
請求：`{ seq, focused: bool, foreground_app: "Code.exe"|null }`。回應：`{ state, locked: bool, server_time }`。
`state=locked` 時 Agent 通知視窗顯示鎖定畫面。伺服器端 `last_heartbeat_at` 更新**不寫 D1 每次**：寫入 `ProctorGate` DO 記憶體，每 30 秒或狀態變化才落地。

### 4.5 斷線判定與鎖卷
由排程（沿用 `jobs/liveSweeper.ts` 的模式）或 DO alarm 掃描：`mode=enforce` 且 `now - last_heartbeat_at > heartbeat_grace_s` → state=`locked`、寫 `heartbeat_lost` 事件。恢復心跳**不會**自動解鎖（須 STAFF `unlock`）。`mode=record` 只寫事件，不鎖。
鎖定狀態下：`/activities/{aid}/responses`、`/submission` 對該學生回 423 `PROCTOR_LOCKED`（草稿不受影響）。`enforce` 下沒有 `active` session 也回 423 `PROCTOR_REQUIRED`（`exempt` 者除外）。

### 4.6 錯誤碼（加入 `api/error-codes.json`，前後端共用）
`PROCTOR_TOKEN_INVALID`(401)、`PROCTOR_CREDENTIAL_INVALID`(401)、`PROCTOR_SESSION_ACTIVE`(409)、`PROCTOR_PREFLIGHT_FAILED`(422)、`PROCTOR_LOCKED`(423)、`PROCTOR_REQUIRED`(423)。

## 5. 效能與費用

- 1 位學生 3 秒一次心跳；200 人同考 ≈ 67 req/s。直接寫 D1 不可行 → 心跳進 `ProctorGate` DO（每考卷一個，記憶體 + 30 秒落地），或 Analytics Engine 記錄加 DO 判斷。`/proctor/heartbeat` 需從一般 `platformRateLimit` 走單獨規則。
- 事件為低頻（可疑才送），直接 D1 批次寫入。
- 需在 `loadtest/` 加 200 人心跳情境後才可上線。

## 6. 安全

- launch token：60 秒、一次有效、只存雜湊；綁定 `(activity, user)`。
- Agent 憑證：只存雜湊；綁定 session，不能用在 `/proctor/*` 以外，除了經 `app_url` 換成限定該 activity 的作答憑證。
- 憑證無法防止「在別台電腦以同一 token 啟動」→ 靠 token 一次有效 + `PROCTOR_SESSION_ACTIVE`。
- 本規格不宣稱 Agent 不可被竄改：使用者管理員權限可偽造請求。Agent 簽章與完整性檢查只提高門檻，詳見 Proctor `docs/DESIGN.md` §2。
- STAFF 的 unlock、exempt 一律寫稽核紀錄（沿用現有 audit 機制）。

## 7. 新增功能 ID（待併入 01-feature-list）

T-EXAM-10 Proctor 啟動與一次性憑證、T-EXAM-11 開考前環境檢查、T-EXAM-12 心跳與斷線鎖卷、T-EXAM-13 老師端監考清單與解鎖。S-EXAM-03 擴充為含 Agent 事件。

## 8. 實作順序（確認規格後）

1. migration + schema + `error-codes.json`
2. launch / exchange / preflight（含測試）
3. `ProctorGate` DO + heartbeat + sweep 鎖卷
4. events / sessions / unlock / exempt
5. `responses`／`submission` 加 423 檢查
6. Flutter：考場模式入口、老師端監考頁（另案）
