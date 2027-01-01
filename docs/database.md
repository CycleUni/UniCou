# 資料庫：Neon Postgres（經 Hyperdrive）

UniCou 的主資料庫是 **Neon Postgres**（資料庫 `unicou`），Worker 經 **Hyperdrive** 連線（綁定名稱 `UNICOU_DB`，`api/wrangler.jsonc` 的 `hyperdrive`，設定名 `unicou`，關閉快取，否則重複讀取會吃 60 秒的快取）。原本的 D1（SQLite）已移除。

| 檔案 | 內容 |
|---|---|
| `api/src/db/schema.ts` 與同目錄各檔 | Drizzle schema（`drizzle-orm/pg-core`）。每個 SQLite INTEGER 都是 `BIGINT`（毫秒時間、計數、0/1 旗標），讀回 JS number（`asNumber`）；0/1 旗標用 `integer(name, { mode: 'boolean' })`（`db/columns.ts`），布林運算式讀回 1／0（`asFlag`），與 SQLite 時期一致 |
| `api/src/db/migrations/0001_init.sql` | 基準 migration（Postgres）。由 `npm run migrate`（`scripts/migrate.mjs`，用 Neon 的**直連**字串，不要用 pooled 或 Hyperdrive）套用，每個檔案一次、各在一個交易內，記在 `schema_migrations`（連同檔案的 SHA-256；整個過程持有 `pg_advisory_xact_lock`，兩個 migrate 同時跑會輪流，已套用的檔案被改過會直接失敗） |
| `api/src/db/index.ts` | `createDb(binding)`、`withDb(ctx, fn)`（每個請求一組 client，結束後關閉）、`runBatch(db, statements)`（取代 D1 的 `batch`，一次來回：只有一句就單獨送；全是 select 就合成**一句**（每個 select 變成一欄 JSON，同一個快照）；有寫入才包 BEGIN…COMMIT。帶參數的語句以未定型別（OID 705）送出，每一句或每個交易只來回一趟；以前要先問型別，一句 2 趟、一個交易 6–9 趟）、`writtenRows`、`raw`、`rowsOf` |
| `api/src/lib/sql.ts` | JSON 輔助（`jsonRows`、`jsonCol`、`jsonField`、`inList`…，用 `jsonb`）。`jsonRows(json, alias, keys)` 的每個欄位依資料推型別；全是 null 或空陣列時依欄名猜，猜錯就寫 `'欄名:text'` |

不在範圍內：每門課 Durable Object 自己的 SQLite（`api/src/durable-objects/live/store.ts`，開放中的作答與簽到）。那是 DO 內建儲存。

## 寫程式時要記得

- **每個進入點都要在 `withDb` 裡**：Worker 的 fetch／scheduled／queue（`src/app.ts`、`src/index.ts`）與 `CourseLive` 的每個 RPC、alarm、fetch、WebSocket 訊息（檔尾的 `ENTRY_POINTS`）。背景工作（`waitUntil` 裡的非同步）要自己再包一層。
- **D1 時代靠「寫入序列化」的地方要自己加鎖**：輪替 refresh token 用 `SELECT … FOR UPDATE`；考試監控的裝置事件用 `pg_advisory_xact_lock`。座號、群組排序等 `MAX()+1` 在並發新增時可能撞唯一索引（由唯一索引擋下，不會寫壞）。
- **SQLite 寫法對照**：`INSERT OR IGNORE` → `ON CONFLICT DO NOTHING`；`UPDATE OR IGNORE` → `NOT EXISTS`；`IS`／`IS NOT`（比值）→ `IS [NOT] DISTINCT FROM`；`MIN(a, b)` → `LEAST`；`json_extract`／`json_each` → `jsonb`；`COLLATE NOCASE` → `lower()`；`rowid` → `ctid`／identity；`GROUP BY` 要列出所有非聚合欄位；`ROUND(x, n)` 要 `numeric`；`SUM(布林)` 要 `CASE`；bind 的數字在 `SELECT $1`／`LEAST` 這類位置要 `::bigint`。
- **Hyperdrive 每一句都算額度**（免費方案每天 100,000 句，BEGIN、COMMIT 也算，UTC 00:00 重算）。同一個請求要讀好幾樣東西時，放進同一個 `runBatch` 只算 1 句；分開 await 是一樣一句。`test/perf-budget.test.ts` 釘住 App 開啟、開課程與簽到每個請求送出的句數。
- **同一個請求的查詢一次一句**：`createDb` 給 drizzle 的 client 會讓查詢排隊，前一句結束才送下一句，所以 `Promise.all` 不會卡住（一起送出、又不在交易裡的查詢經 Hyperdrive 會一直等不到回應）。`runBatch` 整批佔一個順位。只有 `withDb` 開的 client（每個請求自己的）會排隊；測試裡 `withDb` 以外共用的那一個不排，因為它跨好幾個 I/O context（測試、Durable Object 的 alarm），一個 context 結束後，排在它後面的查詢會永遠等下去。
- **`insert().select(sql…)` 依欄位位置寫入**：drizzle 列出資料表的每一欄，SELECT 必須照 `schema.ts` 的順序給滿。替 `activity_items` 加欄位（例如 0026 的 `section`）時，新欄放在 schema 該表的最後，並一起改三處：`services/activities/activities.ts`（`itemStmts`）、`services/courses/copy.ts`、`services/activities/questionImport.ts`。
- **`question_sets.last_viewed_at` 會決定刪除**（SDD 22.97）：新增會用到題目集的功能時要記錄使用。寫入該列的 `UPDATE` 加上 `viewedNow()`，只讀取的呼叫 `recordView()`（`services/questionSets/views.ts`）；新的 `INSERT` 要給 `last_viewed_at`。
- **確認教師身分的新途徑要刪 `self_teachers` 的列**（SDD 22.108）：由學校或管理員讓人成為教師的寫入，同一批加上 `settleSelfTeacher()`（`services/accounts/selfTeachers.ts`），否則這個人 30 天沒開課會被改回學生。
- 唯一衝突用 `isUniqueViolation(e, needle?)`（SQLSTATE 23505；needle 是 `表名.`、欄名或限制名）。

## Migration 要向下相容（expand / contract）

`npm run deploy` 先 `migrate:remote` 再 `wrangler deploy`：migration 套用完成到新程式碼上線之間，**舊版 Worker 仍在服務**，失敗或回滾時舊版還會繼續用新 schema。所以每個 migration 都必須讓「上一版程式碼」照常運作（這裡的相容只指上一版 Worker；舊版 App 不保留相容路徑，見 SDD §22.86）：

- **expand（先發）**：只加東西。新欄位要可為 NULL 或有 DEFAULT；新表、新索引（大表用 `CREATE INDEX CONCURRENTLY` 要單獨成檔，因為每檔在交易內，目前不支援，需要時另議）。程式碼同時相容新舊。
- **migrate data**：回填用小批次，不要長時間鎖表。
- **放寬 CHECK**：大表用 `DROP CONSTRAINT`＋`ADD CONSTRAINT … NOT VALID`，`VALIDATE CONSTRAINT` 放在**下一個檔案**。每個檔案是一個交易，鎖到交易結束才放；同一個檔案裡驗證，等於整段掃描都擋住讀寫。同一個檔案另外要建索引時寫在 `ALTER TABLE` 之前。範例：`0024_question_set_pictures.sql`、`0025_question_set_pictures_validate.sql`。
- **contract（下一個 release）**：確認舊程式碼已完全下線後，才在**之後的** migration 刪欄位／表、加 NOT NULL、改名。改名一律拆成：加新欄 → 雙寫 → 回填 → 讀新欄 → 刪舊欄（跨多個 release）。
- 已套用的檔案**不可修改**（checksum 不符會讓 migrate 失敗）；要改就加新檔。
- 一個檔案一個交易：失敗整檔回滾，可直接修正後重跑。

## 新欄位的型別（不要再沿用 SQLite 時期的寫法）

`BIGINT` 的 0/1 旗標、毫秒時間與 `TEXT` 裡存 JSON，是從 D1 搬過來的歷史包袱（見上表）。**之後新增的欄位照 Postgres 的型別寫**：

- 布林用 `BOOLEAN`，不要用 0/1 的 `BIGINT`。
- 時間用 `TIMESTAMPTZ`（drizzle：`timestamp(name, { withTimezone: true, mode: 'date' })`），不要再存毫秒整數。
- 結構化資料用 `JSONB`（drizzle：`jsonb(name)`），不要把 JSON 字串放進 `TEXT`；要查內容時才能用 `@>`、`->>` 與 GIN 索引。
- 沿用舊欄位（例如在既有表加一欄毫秒時間）時才維持舊型別，並在欄位註解寫明原因。
- 範例：`idempotency_keys`（migration 0010）用 `TIMESTAMPTZ`、`JSONB`、`SMALLINT`。

已知還留在文字 JSON 的查詢：`services/accounts/deletion.ts` 的 `forgetAddress` 用 `position(email IN lower(added_json || removed_json || missing_json))` 掃整張 `roster_diffs`，也以同樣方式掃 `school_roster_syncs.summary_json`（只留 90 天）。這是帳號刪除時才跑的少見路徑，要改成 `jsonb` 就得把這些 `TEXT` 欄位改型別（資料搬移，且舊版 Worker 還在讀），所以先不動；等到那些欄位要搬時一併改，並在 contract migration 加 `-- contract:` 標記。

校務資料匯入（SDD 22.116，migration 0046）的 `import_rows` 存 email、不存使用者 ID：帳號刪除時依 email 清空該列的個資（`ix_import_rows_email`）。檢查（`services/schools/imports/check.ts`）在單一交易內用 `ON COMMIT DROP` 的暫存表比對，只讀正式資料表、只鎖自己的 `import_runs` 列。migration 0047 加部分索引 `ix_import_rows_errors`（`action = 'error'` 的列），供匯出問題清單分頁讀取（SDD 22.117）。

## Migration 檢查

`npm run migrations:lint`（`api/scripts/check-migrations.mjs`，也在 `npm run check` 裡）：migration 含 `DROP COLUMN`、`DROP TABLE` 或 `RENAME` 時，檔案必須有一行 `-- contract: <為什麼舊版程式碼已經不再讀它>`，否則失敗。標記只在確認舊版已完全下線後才寫。

## 成本與免費方案

數字來自 2026-12 的官方文件與本機量測（`setQueryProbe` 數句數、Durable Object 的 `rowsWritten`）。正式環境的用量、CPU 時間與流出量**還沒有實測**，上線後以主控台為準。

### 額度

每日額度在 UTC 00:00（台北 08:00）重算。免費方案用完時不會收費，而是請求開始失敗。

| 服務 | 免費額度 | 付費 |
|---|---|---|
| Workers 請求 | 每天 100,000，每次 10 ms CPU、50 個外部子請求；靜態檔案不計 | 每月最低 $5，含 1,000 萬次，之後 $0.30／百萬 |
| Hyperdrive | 每天 100,000 句，**快取命中也算** | 不限 |
| Durable Objects | 每天 100,000 次請求（收到的 WebSocket 訊息 20 則算 1 次）、13,000 GB-s、讀取 500 萬列、寫入 100,000 列（刪除、索引、設 alarm 都算） | 含在 $5 內：每月 100 萬次、400,000 GB-s、讀取 250 億列、寫入 5,000 萬列；之後 $0.15／百萬次、$12.50／百萬 GB-s、$1／百萬列 |
| KV | 每天讀 100,000、寫 1,000 | 含在 $5 內 |
| Queues | 每天 10,000 次操作（一則訊息約 3 次） | 每月 100 萬次，之後 $0.40／百萬 |
| R2 | 10 GB、每月寫入類 100 萬次、讀取類 1,000 萬次；流出免費 | $0.0185／GB-月、$4.50／百萬、$0.36／百萬。**超過就計費，不會停用** |
| Neon | 每月 100 CU-h（0.25 CU 約 400 小時）、1 GB、流出 5 GB；閒置 5 分鐘休眠 | Launch 沒有月費下限：$0.106／CU-h、$0.35／GB-月、含流出 500 GB |

Neon 的運算時數或流出量用完時，資料庫會停到下個月或升級為止，影響比 Cloudflare 的每日額度大。

### 每個動作送出的句數

| 動作 | 之前 | 現在 |
|---|---|---|
| `GET /me`、`/me/timetable`、未讀數 | 4、5、2 | 1、1、1 |
| `GET /me/home` | 10 | 2 |
| 開啟課程（學生／教師） | 3／6 | 2／4 |
| 公告列表、單則、標為已讀 | 4、5、4 | 1、1、2（內文第一次讀各多 1 句；已讀過再標 1） |
| 登入（CycleUni 帳號，再次登入）、更新登入 | 9、7 | 3、2（教職員第一次從學校登入約 15–18） |
| 加入課程、建立課程 | 12、10 | 6、4 |
| 發公告、發作業 | 12、10 | 4、4 |
| 批改一題、整班一次批改、批改一份作業 | 11、10、8 | 7、8、2 |
| 進入課堂（票證＋連線＋快照） | 6 | 3 |
| 簽到、作答一題 | 3、4 | 1、1 |
| 開放一題、關閉一題（教師） | 13、5 | 4（當天第一次 5）、3 |
| 快速提問 | 22 | 7（當天第一次 8） |
| 沒有事的每小時排程 | 4–6 | 0 |
| 成績表（教師，每頁 100 人） | 13 | 2 |
| 學習預警頁、對一位學生做決定 | 13、17 | 3、4 |
| 作業列表（學生／教師） | 6／5 | 1／1 |
| 考試中監考頁（每次重讀）、學生開考卷、交卷（有監控） | 6、4、3 | 2、1、2 |
| 學生開一題、看自己的作答 | 2–3 | 1、1 |
| 名單、分組、點名單、簽到紀錄、點名排程（教師讀取） | 2 | 1 |
| 檔案連結、題目圖片連結 | 3、5 | 1、1 |
| 課堂報告、考卷統計、題目分析、課程統計 | 6、4、3、3 | 2、2、2、2 |
| 匯入 201 位新學生時對 UniAuth 的呼叫 | 201 | 2 |
| 開放、關閉後通知首頁（背景） | 3、2 | 1、1 |
| 每日清理：沒有積壓 | 52 | 52 |
| 每日清理：有積壓（壓力測試資料） | 1,248（24 輪都重跑每一步） | 76（只重跑有積壓的步驟） |
| 每日學習提醒（壓力測試：300 課、5.5 萬筆提醒，第二次執行） | 176,903（每筆提醒一句） | 3,301（每課 11；有新提醒時約 18，不隨提醒數增加） |

| 情境 | Worker 請求 | 句數（之前 → 現在） | DO 寫入列數（之前 → 現在） |
|---|---|---|---|
| 學生一天：開 App、上一堂課、簽到、答 10 題、看一則公告 | 約 21（推算） | 約 89 → 24（推算） | 約 240 → 26（連日上課約 46，推算；含清除）；讀取約 10,500 → 330 |
| 教師一堂課（60 人、10 題） | 約 470 → 280（推算；同一視窗投影時約 180） | 約 300（推算，不含結算） | 已攤在學生的列數裡 |
| 分頁開著不動一小時 | 0 | 0 | 0（ping 由平台自動回應，不喚醒 DO） |

### 什麼會先用完

以上面的「學生一天」推算，每天可支援的活躍學生：

| 順序 | 限制 | 之前 | 現在 |
|---|---|---|---|
| 1 | Hyperdrive 句數（含教師分攤） | 約 1,070 人 | **約 3,400 人** |
| 2 | Worker 請求（含教師分攤） | 約 3,200 人 | 約 3,800 人 |
| 3 | DO 寫入列數 | 約 410 人 | 約 3,800 人（連日上課約 **2,200 人**，會最先用完） |
| 4 | DO 請求 | 約 2,500 人 | 約 5,900 人（App 還沒更新的人照舊，每人約 39 次） |
| 5 | DO 讀取列數 | 約 460 人 | 約 15,000 人 |

DO 請求以前寫約 7,000 人，漏算了首頁通知：每次開題、關題與點名，都對每位開著首頁頻道的學生各呼叫一次 `UserLive`，一天約 22 次。每人實際約 39 次，也就是約 2,500 人。已在課堂裡的人改從課程連線收到，每人約剩 17 次（SDD 22.105）。

DO 讀取列數以前沒有列入。2026-12-26 量測 60 人、10 題的一堂課：改動前每人約 10,500 列，換算約 460 人就會先用完，比寫入更早（當時文件寫的 1,070 人偏高）。現在即時統計與點名人數由記憶體計時器推送，每 0.5 秒最多一次，不寫入任何列；整班資料到期時一起以 DROP TABLE 清除。

不隨人數等比增加、要另外看的：

- **DO 時間**：課堂連續有互動時 DO 不會休眠，一小時約 460 GB-s，13,000 GB-s 約是每天 28 堂連續互動的一小時課。安靜時會休眠，實際會更多。1,000 人以上時要和上表一起看。
- **大型考試**：300 人、50 題（只算作答表，本機量測）寫入 15,000 列，24 小時後清除再 15,000 列，等於一天寫入額度的三成。結算讀取約 43 萬列。每次更新統計要讀全部作答，最多 15,000 列；如果 300 人分散交卷，最多約 225 萬列，接近每日讀取額度的一半（原本就如此）。免費方案一天最好只辦一場這種規模的考試。60 人的一般題目，一題約讀 2,000 列，不是問題。
- **Neon 運算時數**：400 小時等於每天約 13 小時醒著（只算上課日約 18 小時）。只要每 5 分鐘內有一個人使用就會一直醒著，所以取決於使用時段，不是人數。每小時排程從每天 24 次喚醒降到閒置日約 5 次，每月最多省約 12 CU-h。
- **Neon 流出量**：每天 1,000 人、每月 22 天時，平均每人每天只有約 230 KB。這項沒有實測，上線後優先看。

**外部監測**：`/health` 會查資料庫，探測間隔短於 5 分鐘會讓 Neon 整月醒著（約 180 CU-h，超過免費額度）。改探測 `/api/v1/config`（不查資料庫），`/health` 一天幾次即可。

### 何時升級

| 訊號 | 動作 | 約略費用 |
|---|---|---|
| 任一 Cloudflare 每日額度連續幾天超過 70%，或每天約 900 位學生作答 | Workers Paid | 每月 $5。每天 10,000 人時約 $5–30（假設每天約 170 堂連續互動的一小時課；主要是 DO 時間，每 100 萬 GB-s 進位計費） |
| Neon 當月運算時數或流出量超過 70%，或儲存接近 1 GB | Neon Launch | 0.25 CU 醒著 400 小時約 $11；1 CU 約 $42 |
| 出現 CPU 超過 10 ms 的錯誤 | Workers Paid | 每月 $5 |

兩者可以分開升級，程式不必改。

### 評估過的服務

| 服務 | 採用 | 原因 |
|---|---|---|
| Cache API | 是 | 沒有額度與費用。只放所有人看到都一樣的內容，授權仍查資料庫；命中仍算一次 Worker 請求。`workers.dev` 上無作用，正式網域才有 |
| 第二個 Hyperdrive 設定（開快取） | 否 | 快取命中仍算句數，又會讀到最多 60 秒前的資料。只省 Neon 運算，而登入檢查本來就會叫醒它 |
| 現有 Hyperdrive 設定開快取 | 否 | 撤銷登入、改角色最多會晚 60 秒生效。這是關閉快取的原因，不是 Neon 的限制 |
| Workers KV | 維持少量 | 每天只能寫 1,000 次，跨地區約 60 秒才一致。現用於 token 與遺失喚醒的記號 |
| D1 | 否 | 已搬離；要維護兩個資料庫，跨庫沒有交易 |
| Queues | 維持 | 只用於推播與匯出。作答不走佇列：10,000 次操作約 3,300 則，比 DO 更早用完 |
| Analytics Engine | 維持 | 只放可遺失的指標，不能當成績或稽核 |
| Workers Cache（Worker 前的快取） | 否 | 幾乎每個 API 都要先授權；公開的路由很少，已用 Cache API |
| ETag／304 | 否 | 仍要授權並讀資料才能比對，省不了請求或句數 |
| R2 公開網址 | 否 | 檔案要先授權，公開網址無法收回 |
| Rate Limiting binding | 已採用 | 不計 DO 請求；只有需要精確計數的少數路由用 RateLimiter DO |
| Neon 休眠 | 是 | 維持 5 分鐘。沒有事時不要有任何固定查詢 |

### 檔案容量（2026-12-23 決定）

- 配額維持每人每課 2 GB、每課 30 GB，用量變大就升級付費，不為了 10 GB 免費額度縮小。R2 超過免費額度是計費、不會停用（100 GB 一個月約 $1.7），請設帳單通知。
- 靠保存期限控制容量：學生繳交的作業檔在截止後一年由每日清理刪除，老師可「延長保存一年」（最多截止後兩年）；拍照作答的圖片在題目結束後一年刪除，一樣可延長。見 SDD §12.6、§12.7。
- 目前沒有期限、只隨課程刪除的檔案：老師的教材（題目圖片、公告與作業附件、投影片），因為隔年常會沿用。

### 待決定（未更動）

- **作答改走 WebSocket**：訊息 20 則算 1 次請求，而且不經過 Worker，學生一天的 Worker 請求可再少約 10 次。但現在先用完的是資料庫句數（連日上課時是 DO 寫入列數），這項不會改善它們，所以等 Worker 請求成為瓶頸再做，需要改 App。

## 本機與測試

- 開發：`docker run -d -p 5432:5432 -e POSTGRES_USER=dev -e POSTGRES_PASSWORD=dev -e POSTGRES_DB=unicou_dev postgres:18`，`npm run dev` 會先 `migrate`（`api/.dev.vars` 的 `DATABASE_URL`，預設 `unicou_dev`）。`node --env-file=.dev.vars scripts/seed-local.mjs` 建本機帳號。
- 測試：`npm test` 用本機 Postgres 的 `unicou_test`（`TEST_DATABASE_URL` 可改）。`test/global-setup.ts` 先跑 `test/setup-db.mjs`（重建資料庫、套 migration、做快照），每個測試檔開始前還原快照；Worker 經同一個 Hyperdrive 綁定（Miniflare 的 `hyperdrives`）連到它。
- 上線：`npm run deploy`（`migrate:remote` 用 `api/.dev.vars.neon` 的 `DATABASE_URL`＝Neon 直連字串，不進版控）。
