# 資料庫：D1 現況與轉移到 Postgres 的準備

做法與 UniBooks 相同：**現在只跑 D1（SQLite），不同時支援兩種資料庫**，但把 SQLite 專有的寫法集中、列清楚，讓日後需要時能換到 Hyperdrive + Postgres。本文記錄何時該換、現在要遵守的規則，以及轉移時要改的每一處。

| 檔案 | 內容 |
|---|---|
| `api/src/db/schema.ts` | Drizzle schema（`drizzle-orm/sqlite-core`，60 張表；最新為 migration 0010 `teacher_applications`，教師申請，SDD §22.33；部分唯一索引 `WHERE status = 'pending'` 在 Postgres 照樣可用。0009 為 `exam_windows`、`exam_item_assignments`） |
| `api/src/db/migrations/` | D1 migration（SQLite SQL） |
| `api/src/lib/sql.ts` | **唯一**知道 SQLite JSON 寫法的地方（`jsonRows`、`jsonCol`、`jsonField`…）與 `inList`；換資料庫時改寫這個檔案 |
| `api/eslint.config.js` | 禁止在其他檔案的 SQL 直接寫 `json_each`／`json_extract` |

不在範圍內：每門課 Durable Object 自己的 SQLite（`api/src/durable-objects/live/store.ts`，開放中的作答與簽到）。那是 DO 內建儲存，不是 D1，換資料庫也不用動。

## 何時該換

D1 單一資料庫上限 10 GB（SDD R-04）。和 UniBooks 一樣，**主資料接近 6–7 GB 時改用 Hyperdrive + Postgres（例如 Neon）**，而不是把關聯資料分片到多個 D1 或 Durable Objects：統計、匯出、後台查詢都需要跨課程、跨表的關聯查詢。

成長主要來自結算後寫回 D1 的作答（`responses`）與簽到（`attendance_records`）。粗估（每列含索引約 300–400 bytes，實際以量測為準）：

| 情境 | 每堂課 | 每門課每學期（36 堂） | 500 門課每年（兩學期） |
|---|---|---|---|
| 60 位學生，1 次簽到＋5 題作答 | 約 360 列、130 KB | 約 4.7 MB | 約 4.7 GB |

也就是一所中型學校約一年半到兩年會到 6–7 GB；只有幾十門課時，好幾年都不需要換。其他會成長的表：稽核紀錄保留 365 天（`AUDIT_RETENTION_DAYS`），過期 token 與名單預覽每小時清理，已結案的教師申請保留 183 天（`TEACHER_APPLICATION_RETENTION`），檔案在 R2 不佔 D1。

量測方式（上線後每月看一次）：

```bash
cd api
npx wrangler d1 info UNICOU_DB                                   # 資料庫大小
npx wrangler d1 execute UNICOU_DB --remote --command "SELECT COUNT(*) FROM responses"
```

## 現在要遵守的規則

1. **資料存取一律透過 Drizzle**，不直接呼叫 `env.UNICOU_DB.prepare()`。
2. **SQLite 的 JSON 函式只能出現在 `api/src/lib/sql.ts`**（lint 會擋）：
   - 一個綁定的 JSON 陣列當成多列（`INSERT … SELECT`、對照表）：`FROM ${jsonRows(json)}`，欄位用 `jsonCol('j', 'id')`、元素本身用 `jsonValue()`、位置用 `jsonIndex()`。
   - JSON 文字欄位的某個欄位：`jsonField(col, 'path')`；陣列是否包含某值：`jsonArrayHas(col, 'path', v)`；某欄位是否為字串：`jsonIsText(col, 'path')`；以算出的 key 查 JSON 物件：`jsonLookup(json, keyExpr)`。
   - `IN` 清單：`inList(col, values)`／`notInList`。這同時避開 D1 每句 100 個參數的上限。
3. **新的 SQLite 專有功能先隔離再用**：例如要加全文搜尋（FTS5），比照 UniBooks 的 `text-match.ts` 放進單一檔案，並把 Postgres 的對應寫法補進下表。

## 轉移到 Postgres 時要改的地方

| 項目 | 數量／位置 | SQLite / D1（現在） | Postgres |
|---|---|---|---|
| JSON 陣列當成多列 | `jsonRows` 等，約 40 處，都在 `lib/sql.ts` | `json_each(?) AS j`、`json_extract(j.value, '$.id')`、`j.key`（從 0 起） | `jsonb_array_elements($1::jsonb) WITH ORDINALITY AS j(value, key)`、`(j.value->>'id')`；`key` 從 1 起，`jsonIndex` 要減 1；`->>` 回傳文字，數字、布林欄位要加型別轉換 |
| JSON 欄位 | `jsonField`、`jsonArrayHas`、`jsonIsText`、`jsonLookup` | `json_extract(col, '$.k')`、`json_type(col, '$.k') = 'text'` | `(col::jsonb->>'k')`、`col::jsonb->'k' ? v`、`jsonb_typeof(col::jsonb->'k') = 'string'`、`($1::jsonb->>key)`；也可把 `*_json` 欄位改成 `jsonb` |
| `IN` 清單 | `inList`／`notInList` | `IN (SELECT value FROM json_each(?))` | `= ANY($1)`／`<> ALL($1)`（Postgres 沒有 100 參數上限） |
| 多句一次送出 | `db.batch()`，83 處 | D1 batch（一次送出、全有或全無） | `db.transaction()`；Drizzle 的 batch 只支援 D1 等少數驅動，**這是最大的一塊** |
| 影響列數 | `.meta.changes`，26 處 | D1 回傳格式 | 驅動的 `rowCount`；建議先收成一個 `affected(res)` 輔助函式再換 |
| 清理批次刪除 | `jobs/cleanup.ts` 的 `rowid` | `DELETE … WHERE rowid IN (SELECT rowid … LIMIT n)` | 改用主鍵（`id`），Postgres 沒有 `rowid` |
| 不分大小寫排序 | `services/schools/schools.ts` | `COLLATE NOCASE` | `ORDER BY lower(name)` 或 ICU collation |
| Schema | `db/schema.ts` | `sqliteTable`；布林存 0/1 整數；時間存毫秒整數；JSON 存文字 | `pgTable`；可改 `boolean`；時間用 `bigint`（保留毫秒值，程式不用改）；JSON 可改 `jsonb` |
| Migration | `db/migrations/` | SQLite SQL | 以新 schema 重新產生 Postgres migration；資料以匯出／匯入搬移 |
| `onConflictDoNothing` 等 Drizzle API | 10 處 | — | 兩邊都支援，不用改 |
| `LIKE` 搜尋 | 後台搜尋 | 已先 `lower()`，`ESCAPE '\'` | 同樣可用；要走索引可加 `pg_trgm` |

### 步驟概要

1. 建立 Postgres（例如 Neon）與 Hyperdrive，在 `api/wrangler.jsonc` 加 `UNICOU_HYPERDRIVE` binding（沿用 `UNICOU_` 前綴）。
2. 以 `pg-core` 改寫 `db/schema.ts`、重新產生 migration；`db/index.ts` 改用 Postgres 驅動（`drizzle-orm/postgres-js` 或 `node-postgres`）。
3. 改寫 `lib/sql.ts` 的 JSON 與清單輔助函式（上表前三列），再處理 `db.batch()`、`.meta.changes`、`rowid`、`COLLATE NOCASE`。
4. 測試目前跑在 D1（`@cloudflare/vitest-plugin`），需要加一套對 Postgres 的測試環境，再用現有測試驗證語意一致。
5. 停機視窗內匯出 D1、匯入 Postgres、切換 binding 並部署。Durable Object 不受影響，但切換期間不要有開放中的點名或作答。
