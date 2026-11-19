# UniCou

UniCou 是課程即時互動平台，參考 Zuvio 的教學互動功能，分教師端與學生端。教師可以點名、出題、即時看作答結果、批改與匯出成績；學生可以簽到、作答、互評與繳交作業。社群、交友、點數等功能不在範圍內。

## 技術架構

| 部分 | 技術 | Repo |
|---|---|---|
| 後端（API Worker `unicou-api`） | Hono on Cloudflare Workers；D1、KV、R2、Durable Objects（即時互動）、Queues、Cron、Rate Limiting、Turnstile、Analytics Engine、Cache API；寄信經 Queue 呼叫外部交易信 API（預設 Mailjet） | `UniCou`（本 repo） |
| 前端（App Worker `unicou-app`） | Flutter，一份程式碼支援手機、平板與桌面 Web（adaptive layout）；Web 版部署為只有 Static Assets 的獨立 Worker | `UniCou-App` |

- 兩個 Worker 各自部署。API（REST 與 WebSocket）在任何階段都只在 `/api/v1/...`。
- 上線前（W 階段）：API 在 `unicou-api.<acct>.workers.dev/api/*`，App 在 `unicou-app.<acct>.workers.dev/`；兩者跨 origin、同 site，API 以 `APP_ORIGINS` 白名單開 CORS，Web 仍用 HttpOnly Cookie（same-site 假設在 M0 以 smoke test 驗證，不成立時改用記憶體 Bearer 後備）。
- 上線後（D 階段）：以 Workers Route 掛在同一網域，`<domain>/api/*` 給 API、`<domain>/app/*` 給 App；同源、CORS 關閉。原生 App 在兩個階段都用 Bearer token。
- 每門課一個 Durable Object，以 hibernation WebSocket 推送題目、統計與點名狀態。作答與簽到在開放期間只存 DO，結束後分批轉存 D1 並驗證筆數；成績統計以 Cache API 版本鍵快取。
- 安全與最佳化設計承襲 UniBooks 後端，並補上 secureHeaders、request ID、Idempotency-Key、cursor 分頁、ESLint 與全面 zod 驗證。

## 文件索引

| 文件 | 內容 |
|---|---|
| [docs/01-feature-list.md](docs/01-feature-list.md) | 功能清單：功能 ID（`T-`／`S-`／`C-<模組>-NN`）、優先級（MVP／v1.1／v2）、待決策 D-01～D-21 |
| [docs/02-SDD.md](docs/02-SDD.md) | 軟體設計文件：架構、Cloudflare 資源、認證授權、安全對照、資料模型、API 與 WebSocket 協定、即時互動、狀態機、政策值表、Flutter 架構、測試、CI/CD、待決策、風險 |
| [docs/03-dev-plan.md](docs/03-dev-plan.md) | 開發計劃：里程碑 M0～M6、任務拆分、依賴、建議模型、完成條件、可並行組 |
| [docs/research/zuvio-features-raw.md](docs/research/zuvio-features-raw.md) | 研究資料：Zuvio 功能原始整理 |
| [docs/research/unibooks-backend-inheritance.md](docs/research/unibooks-backend-inheritance.md) | 研究資料：UniBooks 後端可繼承的安全與最佳化設計 |

## 狀態

設計階段，尚未初始化程式碼。開發從 `docs/03-dev-plan.md` 的 M0 開始。
