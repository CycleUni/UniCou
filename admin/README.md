# UniCou Admin

UniCou 管理後台：Astro 靜態站，部署在 `/admin`，直接呼叫 `UniCou` 後端的 `/api/v1/admin/*`。
設計與權限矩陣見 [`../UniCou/docs/04-admin.md`](../UniCou/docs/04-admin.md)。

| 使用者 | 帳號型態 | 能做什麼 |
| --- | --- | --- |
| 網站擁有者 | `role=admin`、`admin_scope=platform` | 全部：使用者與角色、教師審核、課程、節次表、稽核 |
| 校方 | `role=admin`、`admin_scope=school` | 總覽、教師審核、停用／停權一般帳號、課程（含封存）、節次表；不能改管理員、不能看稽核 |

## 開發

```bash
npm install
cp .env.example .env     # PUBLIC_API_BASE 指向本機 API
npm run dev              # http://localhost:4321/admin/login/
```

本機 API（`../UniCou`）：

```bash
npx wrangler d1 migrations apply DB --local
node scripts/seed-local.mjs   # admin@ / school@ / teacher@ / pending@ / student@unicou.test，密碼 unicou-local-dev
npm run dev
```

測試帳號（密碼皆為 `unicou-local-dev`，僅限本機）：`admin@unicou.test`（平台管理員）、`school@unicou.test`（校方）。完整清單見 `../UniCou/README.md` 的「本機測試帳號」。

`wrangler.jsonc` 的開發 `APP_ORIGINS` 已包含 `http://localhost:4321`。若 8787 被占用，把 `.env` 的 `PUBLIC_API_BASE` 改成實際埠。

## 檢查與部署

```bash
npm run check    # astro check + build
npm run deploy -- --env staging
```

- 同網域（D 階段）：`unicou.example/admin`，`PUBLIC_API_BASE=/api/v1`，沿用 `__Host-` cookie。
- W 階段：admin Worker 的 origin 要在 API 的 `APP_ORIGINS`（已預先加入 `unicou-admin[-staging].acct.workers.dev`，記得替換 `acct`）。
- 所有伺服器資料只以 `textContent` 顯示；CSP 見 `edge/_headers`（build 時複製到 `dist/_headers`，Worker 只認資產目錄根的這個檔）。
