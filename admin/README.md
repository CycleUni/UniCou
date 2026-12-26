# UniCou Admin

UniCou 管理後台：Astro 靜態站，部署在 `/admin`，直接呼叫 `api/` 後端的 `/api/v1/admin/*`。
設計與權限矩陣見 [`docs/04-admin.md`](../docs/04-admin.md)。

| 使用者 | 帳號型態 | 能做什麼 |
| --- | --- | --- |
| 網站擁有者 | `role=admin`、`admin_scope=super` | 平台管理員的全部，另可授予或收回平台管理員、改全站預設節次表 |
| 平台管理員 | `role=admin`、`admin_scope=platform` | 使用者與角色、教師審核（含未選學校的申請）、課程、各校節次表、稽核 |
| 校方 | `role=admin`、`admin_scope=school` | 總覽、教師審核（申請自己學校者）、停用／停權一般帳號、課程（含封存）、節次表；不能改管理員、不能看稽核 |

## 開發

```bash
npm install
cp .env.example .env     # PUBLIC_API_BASE 指向本機 API
npm run dev              # http://localhost:4321/admin/login/
```

本機 API（在 `../api` 執行）：

```bash
node --env-file=.dev.vars scripts/migrate.mjs
node --env-file=.dev.vars scripts/seed-local.mjs   # admin@ / school@ / teacher@ / pending@ / student@unicou.test，密碼 unicou-local-dev
npm run dev
```

測試帳號（密碼皆為 `unicou-local-dev`，僅限本機）：`admin@unicou.test`（平台管理員）、`school@unicou.test`（校方）。完整清單見 [`api/README.md`](../api/README.md) 的「本機測試帳號」。

`api/wrangler.jsonc` 的開發 `APP_ORIGINS` 已包含 `http://localhost:4321`。若 8787 被占用，把 `.env` 的 `PUBLIC_API_BASE` 改成實際埠。

## 檢查與部署

```bash
npm run check    # astro check + build
```

- 不單獨部署：`scripts/build-site.sh` 把 `dist/admin` 放進整站的 Static Assets（`/admin/`），由 `api/wrangler.jsonc` 的 Worker 提供，與 API 同源（`PUBLIC_API_BASE=/api/v1`，沿用 `__Host-` cookie）。部署見根目錄 README。
- 所有伺服器資料只以 `textContent` 顯示；CSP 見 `edge/_headers`，由 `scripts/build-site.sh` 合併進整站的 `_headers`（`/admin/*` 取代 App 的標頭）。
