# UniCou MCP server

讓學生、教師與管理員用自己的 AI 工具（Claude、VS Code 等 MCP client）查詢與準備 UniCou 的資料。獨立的 Worker `unicou-mcp`。每個人都用同一個網址 `https://unicou.app/mcp`，登入後由系統依身分列出可以給的權限。

設計、工具清單與安全考量在 [docs/11-mcp-server.md](../docs/11-mcp-server.md)。UniCou 本身不接任何 LLM：這裡只提供資料與動作，模型在使用者自己的工具裡。

| 網址                                                          | 給誰    | 內容                                                            |
| ------------------------------------------------------------- | ------- | --------------------------------------------------------------- |
| `https://unicou.app/mcp`                                      | AI 工具 | MCP server，也是唯一的 OAuth resource。用瀏覽器打開會到使用說明 |
| `https://unicou.app/.well-known/oauth-protected-resource/mcp` | AI 工具 | 指向下面的授權伺服器                                            |
| `https://mcp.unicou.app/authorize`、`/callback`               | 瀏覽器  | 登入與同意頁                                                    |
| `https://mcp.unicou.app/oauth/token`                          | AI 工具 | 換發 token                                                      |
| `https://mcp.unicou.app/`、`/health`                          |         | 使用說明、健康檢查                                              |

## 目錄

| 檔案                      | 內容                                                                                                  |
| ------------------------- | ----------------------------------------------------------------------------------------------------- |
| `src/index.ts`            | 路由、安全標頭                                                                                        |
| `src/oauth.ts`            | 授權伺服器、resource server、token 期限與換發                                                         |
| `src/authorize.ts`        | CycleUni 登入 → 同意頁 →（管理權限再登入一次）→ `open()` → 回到 AI 工具                               |
| `src/pages.ts`、`i18n.ts` | 同意頁與錯誤頁（zh-TW、en）                                                                           |
| `src/mcp.ts`              | Origin 檢查、scope 不足的 403、每個請求一個 `McpServer`                                               |
| `src/tools/`              | 工具表。`courses.ts`（兩種身分共用）、`student.ts`、`teacher.ts`、`admin.ts`，`shape.ts` 管輸出與分頁 |

與 API 的介面只有 [`api/src/mcp/contract.ts`](../api/src/mcp/contract.ts)，兩邊共用同一份。權限由 API 判斷，這裡不重寫。

## 本機開發

```sh
npm ci
npm run dev      # http://localhost:8788，第一次會從 .dev.vars.example 建立 .dev.vars
npm run check    # lint、typecheck、format、測試
```

- 要真的登入與呼叫工具，另開一個終端機在 `api/` 執行 `npm run dev`：兩個 `wrangler dev` 會自己接上 service binding。沒有 API 時，同意頁會顯示「暫時無法使用」。
- `ACCOUNT_AUTHORIZE_URL` 指到哪個 UniAuth，那裡的 client `unicou` 就要登記 `http://localhost:8788/callback`。
- 用 Chrome 或 Firefox 測試。OAuth 的 cookie 是 `__Host-` 開頭且帶 `Secure`，Safari 在 `http://localhost` 不接受。
- 可以用 MCP Inspector 連 `http://localhost:8788/mcp`。本機的 `.dev.vars` 開了動態註冊（`DCR_ENABLED=1`），正式環境是關的。

測試在 workerd 裡執行，API 由 `test/helpers/unicou-stub.mjs` 代替，不需要資料庫。

## 新增工具

1. 先改 docs/11 §4 的表格，並在 API 的白名單加上同樣的 scope、方法與路徑。
2. 在 `src/tools/` 對應的檔案加一個 `defineTool`。輸出用 `pick()` 逐欄列出，API 之後新增的欄位才不會自己流出去。
3. 內容若有學生或其他人寫的文字，加上 `untrusted: true`。
4. `test/tools.test.ts` 會拿工具表和 docs/11 逐列比對。

## 部署

順序見 docs/11 §7。第一次：

1. 先部署 `unicou`，`McpGateway` 必須已經存在。
2. 在 UniAuth 管理後台，把 `https://mcp.unicou.app/callback` 加進 client `unicou` 的 redirect URI。
3. `npm run deploy`。OAuth 的儲存（Durable Object `OAuthStore`）、網域與 `unicou.app/mcp` 的 route 會跟著建立，不必另外設定。

要關閉所有連線，把 API 的 `MCP_ENABLED` 設為 `"0"`：已發出的 token 下一個請求就會失效。

記錄只有工具名稱、狀態與耗時。invocation logs 是關的，因為 `/callback` 的網址帶有登入 code。
