# 瀏覽器自動化測試

用已安裝的 Google Chrome 操作完整的本機站台（App + API + 資料庫），所有外部服務（UniAuth、FCM、Sentry、分析）都關閉，瀏覽器對其他主機的請求一律擋下。

## 準備（一次）

需要：Google Chrome、本機 Postgres（`dev:dev@127.0.0.1:5432`）、`api/`、`admin/`、`site/` 已 `npm ci`、Flutter SDK。

```bash
npm i --prefix ~/unicou-e2e playwright          # 不是 App 的相依套件，不會下載瀏覽器
export E2E_PLAYWRIGHT_DIR=~/unicou-e2e
node scripts/e2e/prepare.mjs                    # 寫 api/.dev.vars、建資料庫 unicou_dev_qa、測試帳號（要先做，建置會讀 .dev.vars）
(cd api && npm run build:site:local)            # 約 1.5 分鐘；App 有改就要重做
scripts/e2e/serve.sh                            # http://localhost:8791，另開一個終端機放著
```

`prepare.mjs` 不會覆寫別人寫的 `api/.dev.vars`，也只接受名稱含 `qa` 或 `e2e` 的本機資料庫。帳號與隨機密碼在 `scripts/e2e/.accounts.json`（不進版控）。要從空的資料庫開始：先停掉 `serve.sh`，再執行 `prepare.mjs --reset`。

## 執行

| 指令 | 內容 | 時間 |
| --- | --- | --- |
| `node scripts/e2e/journeys.mjs --lang zh,en` | 一個上課日的完整流程（教師、助教、兩位學生），每步檢查結果 | 每個語言約 2.5 分鐘（`--only <正規表示式>` 可只跑部分步驟） |
| `node scripts/e2e/two-devices.mjs [--lang en]` | 別人改了公告或作業後，回到清單看得到新內容：即時連線正常、被切斷、看似連著但收不到訊息 | 約 3 分鐘 |
| `node scripts/e2e/screens.mjs` | 每個頁面 × 中英文 × 四種視窗的截圖 | 約 10 分鐘 |
| `node scripts/e2e/account.mjs [--js]` | 帳號頁各項目進出，找空白頁（`--js` 為不支援 WasmGC 的瀏覽器） | 約 1 分鐘 |
| `node scripts/e2e/retries.mjs` | 每頁閒置 15 秒的請求數：正常、API 回 500、離線 | 約 30 分鐘（`--only <正規表示式>` 可只跑部分頁面） |
| `cd app && flutter test test/layout` | 版面矩陣：頁面 × 中英文 × 320／390／768／1440 × 文字 1／1.5／2 倍 | 約 30 秒 |

- 結果與截圖在 `scripts/e2e/.out/`（`E2E_OUT` 可改）。有問題時結束碼為 1。
- 問題包含：主控台錯誤、4xx／5xx、連到其他主機；`retries.mjs` 另外算同一支 API 10 秒內超過 3 次（`journeys.mjs` 只列出，不算失敗）。
- 截圖併成一張看：`python3 scripts/e2e/contact-sheets.py <資料夾> [欄數] [每張頁數]`（需要 Pillow）。
- 看著它跑：`E2E_HEADED=1`。

## 新增頁面或流程

1. 頁面加進 `screens.mjs` 的清單，執行 `node scripts/e2e/screens.mjs --record`：除了截圖，也更新 `app/test/fixtures/layout/`，版面矩陣就會涵蓋它。
2. 流程加進 `journeys.mjs` 的一個 `step`。畫面文字用 `p.t('<ARB key>')`，兩種語言共用同一段。
3. Flutter 畫在 canvas 上，操作與檢查都透過無障礙樹（`flt-semantics`）。可選取文字（`SelectableText`）的內容不在樹裡，用 `see()` 會嘗試點開來讀，讀不到就查 API。

## 不能自動化的部分

相機掃描 QR code、推播、GPS 真實定位、Safe Exam Browser、CycleUni 帳號登入、iOS／Android App。
