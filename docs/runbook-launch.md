# MVP 上線前檢查（M4-B07）

可用程式驗證的項目已寫成測試（`test/security/`、`test/authz/matrix.test.ts`），CI 每次都跑。以下是**需要實際 Cloudflare 帳號**、無法在本機自動驗證的步驟。全部打勾後才能上線。

## 1. 佔位值與資源（A-08）

- [ ] `api/wrangler.jsonc`：`TURNSTILE_SITE_KEY`、`EMAIL_FROM` 換掉 `TODO_`；有網域時在 `routes` 加 Custom Domain
- [ ] `api/wrangler.jsonc`：填 `SITE_ORIGIN`（原生 App 呼叫的網址：workers.dev 或 Custom Domain）
- [ ] `npm run deploy:first`（依名稱建立 D1、KV、R2、Queue 與 DLQ）
- [ ] `unicou-exports` 設 lifecycle：7 天刪除（`EXPORT_RETENTION_DAYS` 的後備）

## 2. Secrets

```bash
npx wrangler secret put SECRET_KEY
```

- [ ] `SECRET_KEY`（≥ 32 字元）
- [ ] `TURNSTILE_SECRET`（正式 key）
- [ ] `EMAIL_API_KEY`、`EMAIL_API_SECRET`；寄件網域完成 SPF／DKIM／DMARC
- [ ] `SENTRY_DSN`

## 3. WAF 與限流（SDD §10.9、R-01）

- [ ] Cloudflare WAF 規則：`/api/v1/activities/*/responses`、`/api/v1/attendance/*/check-in` 豁免 IP 層的速率規則（校園 NAT 下 300 人共用一個 IP），改由 per-user 的第 2 層控管
- [ ] `apiThrottle` 額度（讀 3000／寫 1500 每 60 秒 per IP）與 `test/security/launch.test.ts` 一致

## 4. 備份與回滾演練

- [ ] D1：確認 Time Travel 可用（`npx wrangler d1 time-travel info UNICOU_DB`；還原用 `restore UNICOU_DB --timestamp <ISO>`）
- [ ] Worker：部署一版後 `npx wrangler rollback`，確認 `/api/v1/health` 的 `version` 回到前一版
- [ ] 前端（App、管理後台）與 API 同一個 Worker，rollback 會一起回到前一版
- [ ] migration 一律向後相容（先 migrate 再 deploy），所以回滾 Worker 不需要回滾 D1

## 5. 部署後驗證

- [ ] `curl -fsS $API_URL/api/v1/health` 回 `status: ok`
- [ ] M1-B03：`npx playwright test smoke/auth-refresh.spec.ts`
- [ ] M3-B07（上線前、還沒有真實使用者時）：`node loadtest/seed.mjs --remote`，暫時把 `TURNSTILE_SECRET` 換成測試 secret（見 `loadtest/lib.js`），再跑 `loadtest/login-300.js`（單一 IP、不可關限流）、`answer-300.js`、`checkin-300.js`、`settle-burst.js`，記錄 p95／p99 與 `settle_ms`；結束後 `node loadtest/seed.mjs --remote --cleanup` 並換回正式 `TURNSTILE_SECRET`

## 備註

- `*.workers.dev` 主機上 Cache API 不生效（W 階段統計與 `/config` 每次都會重算）；正式網域（D 階段）才有 Edge 快取效果。
- `SMOKE_ENABLED=1` 只能出現在本機（`.dev.vars`）；production 啟動檢查會讓所有請求回 503。
