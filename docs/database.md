# 資料庫：Neon Postgres（經 Hyperdrive）

UniCou 的主資料庫是 **Neon Postgres**（資料庫 `unicou`），Worker 經 **Hyperdrive** 連線（綁定名稱 `UNICOU_DB`，`api/wrangler.jsonc` 的 `hyperdrive`，設定名 `unicou`，關閉快取，否則重複讀取會吃 60 秒的快取）。原本的 D1（SQLite）已移除。

| 檔案 | 內容 |
|---|---|
| `api/src/db/schema.ts` 與同目錄各檔 | Drizzle schema（`drizzle-orm/pg-core`）。每個 SQLite INTEGER 都是 `BIGINT`（毫秒時間、計數、0/1 旗標），讀回 JS number（`asNumber`）；0/1 旗標用 `integer(name, { mode: 'boolean' })`（`db/columns.ts`），布林運算式讀回 1／0（`asFlag`），與 SQLite 時期一致 |
| `api/src/db/migrations/0001_init.sql` | 基準 migration（Postgres）。由 `npm run migrate`（`scripts/migrate.mjs`，用 Neon 的**直連**字串，不要用 pooled 或 Hyperdrive）套用，每個檔案一次、各在一個交易內，記在 `schema_migrations`（連同檔案的 SHA-256；整個過程持有 `pg_advisory_xact_lock`，兩個 migrate 同時跑會輪流，已套用的檔案被改過會直接失敗） |
| `api/src/db/index.ts` | `createDb(binding)`、`withDb(ctx, fn)`（每個請求一組 client，結束後關閉）、`runBatch(db, statements)`（取代 D1 的 `batch`，一次來回：只有一句就單獨送；全是 select 就合成**一句**（每個 select 變成一欄 JSON，同一個快照）；有寫入才包 BEGIN…COMMIT）、`writtenRows`、`raw`、`rowsOf` |
| `api/src/lib/sql.ts` | JSON 輔助（`jsonRows`、`jsonCol`、`jsonField`、`inList`…，用 `jsonb`）。`jsonRows(json, alias, keys)` 的每個欄位依資料推型別；全是 null 或空陣列時依欄名猜，猜錯就寫 `'欄名:text'` |

不在範圍內：每門課 Durable Object 自己的 SQLite（`api/src/durable-objects/live/store.ts`，開放中的作答與簽到）。那是 DO 內建儲存。

## 寫程式時要記得

- **每個進入點都要在 `withDb` 裡**：Worker 的 fetch／scheduled／queue（`src/app.ts`、`src/index.ts`）與 `CourseLive` 的每個 RPC、alarm、fetch、WebSocket 訊息（檔尾的 `ENTRY_POINTS`）。背景工作（`waitUntil` 裡的非同步）要自己再包一層。
- **D1 時代靠「寫入序列化」的地方要自己加鎖**：輪替 refresh token 用 `SELECT … FOR UPDATE`；考試監控的裝置事件用 `pg_advisory_xact_lock`。座號、群組排序等 `MAX()+1` 在並發新增時可能撞唯一索引（由唯一索引擋下，不會寫壞）。
- **SQLite 寫法對照**：`INSERT OR IGNORE` → `ON CONFLICT DO NOTHING`；`UPDATE OR IGNORE` → `NOT EXISTS`；`IS`／`IS NOT`（比值）→ `IS [NOT] DISTINCT FROM`；`MIN(a, b)` → `LEAST`；`json_extract`／`json_each` → `jsonb`；`COLLATE NOCASE` → `lower()`；`rowid` → `ctid`／identity；`GROUP BY` 要列出所有非聚合欄位；`ROUND(x, n)` 要 `numeric`；`SUM(布林)` 要 `CASE`；bind 的數字在 `SELECT $1`／`LEAST` 這類位置要 `::bigint`。
- **Hyperdrive 每一句都算額度**（免費方案每天 100,000 句，BEGIN、COMMIT 也算，UTC 00:00 重算）。同一個請求要讀好幾樣東西時，放進同一個 `runBatch` 只算 1 句；分開 await 是一樣一句。`test/perf-budget.test.ts` 釘住 App 開啟、開課程與簽到每個請求送出的句數。
- **同一個請求的查詢一次一句**：`createDb` 給 drizzle 的 client 會讓查詢排隊，前一句結束才送下一句，所以 `Promise.all` 不會卡住（一起送出、又不在交易裡的查詢經 Hyperdrive 會一直等不到回應）。`runBatch` 整批佔一個順位。只有 `withDb` 開的 client（每個請求自己的）會排隊；測試裡 `withDb` 以外共用的那一個不排，因為它跨好幾個 I/O context（測試、Durable Object 的 alarm），一個 context 結束後，排在它後面的查詢會永遠等下去。
- 唯一衝突用 `isUniqueViolation(e, needle?)`（SQLSTATE 23505；needle 是 `表名.`、欄名或限制名）。

## Migration 要向下相容（expand / contract）

`npm run deploy` 先 `migrate:remote` 再 `wrangler deploy`：migration 套用完成到新程式碼上線之間，**舊版 Worker 仍在服務**，失敗或回滾時舊版還會繼續用新 schema。所以每個 migration 都必須讓「上一版程式碼」照常運作：

- **expand（先發）**：只加東西。新欄位要可為 NULL 或有 DEFAULT；新表、新索引（大表用 `CREATE INDEX CONCURRENTLY` 要單獨成檔，因為每檔在交易內，目前不支援，需要時另議）。程式碼同時相容新舊。
- **migrate data**：回填用小批次，不要長時間鎖表。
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

已知還留在文字 JSON 的查詢：`services/accounts/deletion.ts` 的 `forgetInRosterDiffs` 用 `position(email IN lower(added_json || removed_json || missing_json))` 掃整張 `roster_diffs`。這是帳號刪除時才跑的少見路徑，要改成 `jsonb` 就得把三個 `TEXT` 欄位改型別（資料搬移，且舊版 Worker 還在讀），所以先不動；等到那三欄要搬時一併改，並在 contract migration 加 `-- contract:` 標記。

## Migration 檢查

`npm run migrations:lint`（`api/scripts/check-migrations.mjs`，也在 `npm run check` 裡）：migration 含 `DROP COLUMN`、`DROP TABLE` 或 `RENAME` 時，檔案必須有一行 `-- contract: <為什麼舊版程式碼已經不再讀它>`，否則失敗。標記只在確認舊版已完全下線後才寫。

## 本機與測試

- 開發：`docker run -d -p 5432:5432 -e POSTGRES_USER=dev -e POSTGRES_PASSWORD=dev -e POSTGRES_DB=unicou_dev postgres:17`，`npm run dev` 會先 `migrate`（`api/.dev.vars` 的 `DATABASE_URL`，預設 `unicou_dev`）。`node --env-file=.dev.vars scripts/seed-local.mjs` 建本機帳號。
- 測試：`npm test` 用本機 Postgres 的 `unicou_test`（`TEST_DATABASE_URL` 可改）。`test/global-setup.ts` 先跑 `test/setup-db.mjs`（重建資料庫、套 migration、做快照），每個測試檔開始前還原快照；Worker 經同一個 Hyperdrive 綁定（Miniflare 的 `hyperdrives`）連到它。
- 上線：`npm run deploy`（`migrate:remote` 用 `api/.dev.vars.neon` 的 `DATABASE_URL`＝Neon 直連字串，不進版控）。
