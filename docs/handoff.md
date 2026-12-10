# 交接：目前進度與未完成項目

> 最後更新：2026-12-10 23:15。接手的人（或代理）先讀這份，再看下面列的文件。

## 現況

- UniCou 分支 `feat/backlog-2026-12`：領先 `origin/main` 120 多個 commit，**尚未推送**。最後一次完整檢查全過（API 3931、App 1123 + 17 golden、後台、整站打包）。
- UniAuth 分支 `feat/unicou-integration-2026-12`：領先 `origin/main` 8 個 commit，**尚未推送**。必須比 UniCou 先部署。

## 該看哪些文件

| 要知道什麼 | 文件 |
|---|---|
| 全部功能項目、驗收條件（P0／P1／P2） | `docs/06-feature-todo-and-innovation-plan.md` |
| 開發順序與已完成清單 | `docs/development-order.md` |
| P0 各項任務細節（T0–T12） | `docs/07-agent-task-specs-p0.md` |
| 即時互動新功能任務細節（L1–L5） | `docs/08-agent-task-specs-live.md` |
| 系統設計；本次新增的在 §22.35–§22.54 | `docs/02-SDD.md` |
| SEB（考試鎖定） | `docs/05-seb-api.md` |
| 上線步驟（§10 是切換到 UniAuth） | `docs/runbook-launch.md` |
| UniAuth RPC 契約 | UniAuth repo `docs/02-rpc-api.md` |

`docs/06`～`08` 由另一個工具（Muse）撰寫與修改，它常改到舊版本；合併它的修改時用三方合併，不要直接覆蓋。06 裡的「狀態」欄沒有同步本分支進度，以 `docs/development-order.md` 和本檔為準。

## 做到一半（各自的分支，未併入）

| 分支 | 內容 | 狀態 |
|---|---|---|
| `agent/review` | P1-4 錯題複習、P2-18 交錯排程、P1-22 考試倒數、P2-5／P2-7 課後報告 | 四個功能已各自 commit；之後的修正停在 `wip` commit（`37cb3e1`），未驗證。SDD §22.52 |
| `agent/question-types` | P1-7 LaTeX（完成 `a7bef24`）、P1-5 熱點題（做到一半，`wip` `04442f3`）、P1-6 參數題（未開始） | `wip` 未驗證，也沒經過安全檢查，併入前要看過 diff。SDD §22.53 |
| `agent/clustering` | P1-15、P2-14、P2-20 開放題分群（不可用 LLM） | 尚未改任何檔案。SDD §22.54 |

**併入時注意**：`agent/review` 用了 migration `0131`、`0132_study_exams`，`agent/question-types` 也用了 `0132_question_types`，後併的要改號。下一個可用號碼 0134，SDD 下一節 §22.55。

## 尚未開始

| 項目 | 內容 | 參考 |
|---|---|---|
| P1-19 | 30 秒課堂脈衝與困惑警示（P1-8 弱網補送已由 P0-10 涵蓋大部分，需對照驗收） | 06 |
| P1-3、P2-23 | QTI 題庫匯入匯出、外部題目匯入檢核 | 06 |
| P1-21 | 作答異常與快速猜測偵測 | 06 |
| P1-23、P2-10 | 方案權益與用量（不含金流） | 06 |
| P1-30～P1-34 | 即時互動 L1–L5（排序題、概念地圖、關題決策卡、兩階段共識題、異質配對） | 06、08 |
| P1-24～P1-29 | 更正沙盒、教學證據包、回饋先行、入場門票、早期預警、先解後講 | 06 |
| P2-19、P2-21、P2-3、P2-8 | 知識點地圖、學習護照、朗讀與字級、研究匿名匯出 | 06 |
| P2-15、P2-13 | 小組時段投票、好友共同空堂 | 06 |
| P2-16、P2-22、P2-2、P2-1 | 訪客加入、活動版、校內共編題庫、影片內嵌題 | 06 |
| P2-12 | SDD §22.9 小項 | 06 |
| P2-24～P2-30 | 前面幾項的延伸（多數有前置條件） | 06 |

**已完成項目裡缺的部分**：P1-11 學生端投影片頁面預覽；P1-12 匯入 Zuvio 題庫時的健檢；P1-18／P1-10 用真實學校範本驗收。

**沒有排進任何項目、但切換 UniAuth 前必須做**：把 UniCou 現有帳號搬到 UniAuth 的工具。目前切換後舊帳號（含管理員）會登入失敗，只能在沒有真實使用者的資料庫上切換。

## 缺外部條件

| 項目 | 需要 |
|---|---|
| P0-1 Zuvio 匯入、P1-16 本機轉換器 | 老師的真實匯出檔（Zuvio 備份截止 **2027-01-22**） |
| P0-6 上線、P0-7 課堂試用 | 網域、金鑰、試用老師 |
| P2-4 LTI | 可測試的 Moodle／TronClass |
| P2-9 藍牙簽到 | 實機 |
| P2-11 商標、網域、上架 | 專案擁有者辦理 |
| 手機掃 QR 開 App | 正式網域、Apple／Android 簽章 |

## 等專案擁有者決定

1. 簽到 QR 現在帶輪替點名碼、掃了直接簽到（60 秒內轉傳仍有效）。要保留嗎？
2. 舊帳號的課表可見性要不要也改成只有自己看得到？
3. 要不要做「作答中草稿存伺服器、時間到自動收卷」，讓斷網超時的學生也能計分？
4. 刪除課程／活動目前只是隱藏，要不要有實體刪除與整校匯出？
5. 刪帳號後同意紀錄是否保留（目前保留）。
6. Clarity 現在幾乎錄不到畫面，要不要移除。
7. 課程關閉「學生可看紀錄」時，個資下載也不含該課出席，是否維持。

## 還沒實機驗證

SEB（要用真的 Safe Exam Browser 考一次含圖片的考卷）、原生 App 的學校登入、兩輪投票、離線補交的實際斷網、投影遙控／QR／PDF 上傳、後台對真實 UniAuth 的登入。

## 上線前設定

1. 先部署 UniAuth，再套 UniCou 的 D1 migrations，再部署 Worker 與 App（一起更新）。
2. `api/wrangler.jsonc`：`SITE_ORIGIN`、`TURNSTILE_SITE_KEY`、`PRIVACY_URL`、`TERMS_URL`、`ABOUT_BASE`（缺任一部署會中止）、`SUPPORT_EMAIL`、`PRICING_NOTE`、`ACCOUNT_CENTER_URL`、`JOIN_STUDENT_NO_MIN_APP_VERSION`；要開投影片功能設 `SLIDES_ENABLED="1"`。
3. UniAuth client `unicou` 的 redirect URI：`https://<站台>/admin/login/`、`https://<站台>/api/v1/auth/sso/callback`。
4. 各校 SSO 回呼網址改登記 `https://cycleuni.com/account/api/sso/callback`，欄位對應要含身分別與學號。
5. 第一次切換先設 `ADMIN_PASSKEY_REQUIRED="0"`（runbook §10）。

## 做事規則

- commit 不加 `Co-Authored-By`。
- 回覆用繁體中文。
- 同時最多三個子代理，各自獨立 worktree。
- 不接任何 LLM。帳號身分功能放在 UniAuth。不改 UniCou-App、UniCou-Admin、UniBooks。
- 合併後在乾淨的 worktree 跑 CI 同樣的檢查（本機 `.dev.vars` 會掩蓋問題）。
- 推送、部署前先問。
