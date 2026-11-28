# MVP 上線前檢查（M4-B07）

可用程式驗證的項目已寫成測試（`test/security/`、`test/authz/matrix.test.ts`、`scripts/check-wrangler-envs.mjs`），CI 每次都跑。以下是**需要實際 Cloudflare 帳號**、無法在本機自動驗證的步驟。全部打勾後才能上線。

## 1. 佔位值與資源（A-08）

- [ ] `wrangler.jsonc` 換成真實的 workers.dev 子網域、網域、D1／KV ID
- [ ] `node scripts/check-wrangler-envs.mjs --strict` 通過
- [ ] 建立 R2 bucket（`unicou-files*`、`unicou-exports*`）；`unicou-exports*` 設 lifecycle：7 天刪除（`EXPORT_RETENTION_DAYS` 的後備）
- [ ] 建立 Queues 與 DLQ：`unicou-email*`、`unicou-export*`、`unicou-push*`（各含 `-dlq`）

## 2. Secrets（每個 env 各一次；`<stage>` 與 `<stage>-domain` 是同一個 Worker）

```bash
npx wrangler secret put SECRET_KEY --env production
```

- [ ] `SECRET_KEY`（≥ 32 字元，staging 與 production 不同）
- [ ] `TURNSTILE_SECRET`（production 用正式 key；staging 用測試 key）
- [ ] `EMAIL_API_KEY`、`EMAIL_API_SECRET`；寄件網域完成 SPF／DKIM／DMARC
- [ ] `SENTRY_DSN`
- [ ] production 的 `TURNSTILE_SITE_KEY` var 已換掉 `TODO_TURNSTILE_SITE_KEY`

## 3. WAF 與限流（SDD §10.9、R-01）

- [ ] Cloudflare WAF 規則：`/api/v1/activities/*/responses`、`/api/v1/attendance/*/check-in` 豁免 IP 層的速率規則（校園 NAT 下 300 人共用一個 IP），改由 per-user 的第 2 層控管
- [ ] `apiThrottle` 額度（讀 3000／寫 1500 每 60 秒 per IP）與 `test/security/launch.test.ts` 一致

## 4. 備份與回滾演練

- [ ] D1：確認 Time Travel 可用，演練 `npx wrangler d1 time-travel restore DB --env staging --timestamp <ISO>` 到 staging
- [ ] API Worker：部署一版後 `npx wrangler rollback --env staging`，確認 `/api/v1/health` 的 `version` 回到前一版
- [ ] 前端（App、管理後台）與 API 同一個 Worker，rollback 會一起回到前一版
- [ ] migration 一律向後相容（先 migrate 再 deploy），所以回滾 Worker 不需要回滾 D1

## 5. 部署後驗證

- [ ] `curl -fsS $API_URL/api/v1/health` 回 `status: ok`
- [ ] M0-B12：`npx playwright test smoke/cross-origin.spec.ts`（W 階段 same-site 假設；失敗即改 `WEB_AUTH_MODE=bearer`，A-20）
- [ ] M1-B03：`npx playwright test smoke/auth-refresh.spec.ts`
- [ ] M3-B07：`node loadtest/seed.mjs --env staging`，再跑 `loadtest/login-300.js`（單一 IP、不可關限流）、`answer-300.js`、`checkin-300.js`、`settle-burst.js`，記錄 p95／p99 與 `settle_ms`

## 備註

- `*.workers.dev` 主機上 Cache API 不生效（W 階段統計與 `/config` 每次都會重算）；正式網域（D 階段）才有 Edge 快取效果。
- `SMOKE_ENABLED=1` 只能出現在 staging；production 啟動檢查會讓所有請求回 503。
