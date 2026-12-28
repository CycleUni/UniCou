# UniCou MCP server

讓學生、教師與管理員用自己的 AI 工具（Claude、VS Code 等 MCP client）查詢與準備 UniCou 的資料。由 Worker `unicou`（[`api/`](../api)）載入，跟著它一起部署。每個人都用同一個網址 `https://unicou.app/mcp`，登入後由系統依身分列出可以給的權限。

設計、工具清單與安全考量在 [docs/11-mcp-server.md](../docs/11-mcp-server.md)。UniCou 本身不接任何 LLM：這裡只提供資料與動作，模型在使用者自己的工具裡。

| 網址                                                          | 給誰    | 內容                                                            |
| ------------------------------------------------------------- | ------- | --------------------------------------------------------------- |
| `https://unicou.app/mcp`                                      | AI 工具 | MCP server，也是唯一的 OAuth resource。用瀏覽器打開會到使用說明 |
| `https://unicou.app/.well-known/oauth-protected-resource/mcp` | AI 工具 | 指向授權伺服器 `https://unicou.app`                             |
| `https://unicou.app/mcp/authorize`、`/mcp/callback`           | 瀏覽器  | 登入與同意頁                                                    |
| `https://unicou.app/.well-known/oauth-authorization-server`   | AI 工具 | 授權伺服器的說明                                                |
| `https://unicou.app/mcp/oauth/token`                          | AI 工具 | 換發 token                                                      |

## 目錄

| 檔案                      | 內容                                                                                                                                         |
| ------------------------- | -------------------------------------------------------------------------------------------------------------------------------------------- |
| `src/index.ts`            | 路由、安全標頭                                                                                                                               |
| `src/oauth.ts`            | 授權伺服器、resource server、token 期限與換發                                                                                                |
| `src/authorize.ts`        | CycleUni 登入 → 同意頁 →（管理權限再登入一次）→ `open()` → 回到 AI 工具                                                                      |
| `src/pages.ts`、`i18n.ts` | 同意頁與錯誤頁（zh-TW、en）                                                                                                                  |
| `src/mcp.ts`              | Origin 檢查、scope 不足的 403、每個請求一個 `McpServer`                                                                                      |
| `src/tools/`              | 工具表。`courses.ts`（兩種身分共用）、`student.ts`、`teacher.ts`、`admin.ts` 等，`pictures.ts` 發題目圖片的上傳憑證，`shape.ts` 管輸出與分頁 |

與 API 的介面只有 [`api/src/mcp/contract.ts`](../api/src/mcp/contract.ts)。權限由 API 判斷，這裡不重寫。哪些請求會到這裡、拿得到哪些東西，在 [`api/src/mcp/site.ts`](../api/src/mcp/site.ts)：沒有資料庫，也沒有金鑰（docs/11 §2.3）。

套件列在 `api/package.json`。`node_modules` 是指向 `../api/node_modules` 的連結，**不要在這裡執行 `npm install`**，會動到 API 的套件。

## 本機開發

```sh
cd api && npm ci
npm run dev                         # http://localhost:8787，MCP 的網址是 http://localhost:8787/mcp
cd ../mcp-server && npm run check   # lint、typecheck、format、測試
```

- 要真的登入，`api/.dev.vars` 要設 `AUTH_BACKEND=uniauth`、接得到 UniAuth，而且 `ACCOUNT_CENTER_URL` 指到的 UniAuth 要在 client `unicou` 登記 `http://localhost:8787/auth/callback`（全站共用，再轉到 `/mcp/callback`）。
- 用 Chrome 或 Firefox 測試。OAuth 的 cookie 是 `__Host-` 開頭且帶 `Secure`，Safari 在 `http://localhost` 不接受。
- 可以用 MCP Inspector 連。`.dev.vars.example` 開了動態註冊（`MCP_DCR_ENABLED=1`），正式環境是關的。

測試在 workerd 裡執行，API 由 `test/helpers/unicou-stub.mjs` 代替，不需要資料庫。和真的 API 接在一起的測試在 `api/test/mcp/`。

## 新增工具

1. 先改 docs/11 §4 的表格，並在 API 的白名單加上同樣的 scope、方法與路徑。
2. 在 `src/tools/` 對應的檔案加一個 `defineTool`。`input` 是函式（`() => z.object({ … })`）：schema 在用到時才建，冷啟動的請求不必替所有工具付 CPU。輸出用 `pick()` 逐欄列出，API 之後新增的欄位才不會自己流出去。
   要讀好幾個位址、彼此不相依時，用 `together()`（`src/tools/many.ts`）一起送，不要一個一個 `await`。
3. 內容若有學生或其他人寫的文字，加上 `untrusted: true`。
4. `test/tools.test.ts` 會拿工具表和 docs/11 逐列比對。

## 部署

跟著 `unicou` 一起部署，沒有另外的步驟。登入用全站共用的 `https://unicou.app/auth/callback`，UniAuth 要有登記（docs/11 §7）。

要關閉所有連線，把 API 的 `MCP_ENABLED` 設為 `"0"`：已發出的 token 下一個請求就會失效。

記錄只有工具名稱、狀態與耗時。invocation logs 是關的，因為 `/mcp/callback` 的網址帶有登入 code。
