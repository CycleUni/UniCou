# UniCou 功能待辦與創新規劃

> 整理日期：2026-12-10（同日修訂：登入已改由 [CycleUni/UniAuth](https://github.com/CycleUni/UniAuth) 額外開發，相關項目已更新）
> 檢視基準：[CycleUni/UniCou](https://GitHub.com/CycleUni/UniCou) main（commit `ba2ebed`）、UniCou 分支 `feat/uniauth-integration`（`d170cf4`）、[CycleUni/UniAuth](https://github.com/CycleUni/UniAuth) main（`35685fb`）程式碼與文件
> 用途：開發追蹤文件。每項含現況證據、要做事項與驗收標準，可直接放入 repo 的 `docs/`，或逐項拆成 GitHub Issues。
> 使用方式：完成一項就勾選 `- [x]`；「狀態」欄可改為 進行中／完成／緩做。

---

## 0. 時間軸（所有優先序的依據）

| 日期 | 事件 | 對 UniCou 的意義 |
|---|---|---|
| 2027-01-22 | Zuvio 教師課程資料備份截止（多所大學公告） | 搬家工具必須在此之前能處理真實匯出檔；樣本收集要在 12 月完成 |
| 2027-01-31 | Zuvio 平台停止服務（學悅科技解散清算） | 原 Zuvio 教師被迫換工具 |
| 2027-02（開學） | 遷移窗口 | 系統必須能承接真實班級：名單、簽到、測驗、成績匯出不能出包 |

市場定位結論（2026-12-10 調查）：主要對手不是 Kahoot，而是學校已有的 LMS（如 TronClass，名單已與校務同步）。UniCou 的切入點是大班教師被迫遷移的窗口，武器是搬家工具、防代簽、正式計分測驗與成績匯出。

---

## 1. 已具備（不要重做）

依 SDD §22.1 與程式碼查證，M0–M5 已完成，包含：

- 帳號／課程／名單、教師申請審核（SDD §22.33）、校務 SSO 與選課同步（§22.20）
- 點名（快速／GPS 標記／手動）、動態點名碼（`code_required`）、QR 投影頁
- 即時題目、計分考卷（每人抽題、延時與補考窗口、作答監控）、Safe Exam Browser 支援（`docs/05-seb-api.md`）
- 同儕互評、作業評分、公告／討論／提問牆、學習預警
- 題目匯入（xlsx／UTF-8 CSV，含範本、預覽、冪等）、成績與出缺席匯出
- 推播程式（未實機驗證）、ICS 行事曆訂閱、上課提醒、英文化、帳號刪除與資料保留清除、訪客公開作答
- 測試資產：api 148 個測試檔、app 144 個測試檔；CI 含 gitleaks、actionlint

**登入已改由 UniAuth 額外開發**（CycleUni 帳號，UniBooks 與 UniCou 共用，`cycleuni.com/account`）。UniAuth 已實作並經本機驗證（`npm run check` 全過，133 個測試）：密碼／Google／Apple 登入與換綁、註冊與 Email 確認、忘記／重設密碼（Mailjet 寄信）、授權碼＋PKCE、Passkey（直接登入與第二步驗證）、校園 SSO（OIDC，含 school claims）、共用學校主檔（SchoolList 匯入、依信箱網域比對）、名冊邀請、帳號合併（事件＋產品 ack）、帳號中心與託管頁面（登入／註冊／重設／帳號中心）、管理 API、UniBooks 遷移工具。UniCou 分支 `feat/uniauth-integration` 已完成：`UNICOU_AUTH` service binding 與型別化 client、`AUTH_BACKEND=uniauth` 時密碼與 Google／Apple 登入走 UniAuth（鏡像使用者列、同 id）、rebind 走 UniAuth、邀請改由 `createInvite` 取 id、消費事件佇列（`account.deleted`／`account.locked`／`account.merged`，合併以既有 in-app 規則搬資料並 ack）。**尚未完成的是把切換做完**，見 P0-8。

結論：**功能廣度已足夠，缺的是遷移承接、穩定性驗證與差異化深度。**

---

## 2. P0：2 月遷移窗口前必須完成

### P0-0 修復 main 測試紅燈

- 狀態：完成（2026-12-10，commit `ba2ebed`）
- 原因：`ADMIN_PASSKEY_REQUIRED` 的正式環境預設值是 `"1"`，測試沒有自己指定而繼承了它；本機的 `.dev.vars` 剛好蓋成 `0`，所以有該檔的機器看不到。另有一項投影模式畫面測試沒跟著字級縮放規則更新。
- 做法：
  - [x] `api/vitest.config.ts` 固定 `ADMIN_PASSKEY_REQUIRED: '0'`（`passkeys.test.ts` 自行測 `"1"`）
  - [x] 投影畫面測試指定 1280×720
  - [x] 修正 runbook §6 的敘述
  - [x] CI 六個項目全部通過
- 注意：`feat/uniauth-integration` 的基底早於 `ba2ebed` 與同批依賴升級（Vitest 5、ESLint 10 等），合併後要重跑全部測試。
- 留給 P0-8：切換 UniAuth 後，UniCou admin 的第二道驗證由誰負責。

### P0-1 Zuvio 搬家匯入工具

- 狀態：待辦
- 現況證據：repo 有通用題目匯入（xlsx／CSV）與名單 CSV 匯入，但查無 Zuvio 匯出格式的匯入器。Zuvio 匯出為 xlsx：成績精靈（全班統計、總分、各題得分）、點名 Excel（準時／遲到／未到／請假統計）、互評 Excel、單題結果（見 repo 內 `docs/research/zuvio-features-raw.md`）。Zuvio 題庫是否有匯出格式，未驗證。
- 要做：
  - [ ] 12 月內向 3–5 位現任 Zuvio 教師取得真實匯出樣本（去識別化）：成績 xlsx、點名 xlsx、互評 xlsx、單題結果，並確認題庫能否匯出
  - [ ] 以樣本建立格式對照與解析器：名單重建（學號、姓名、信箱網域）、歷史成績與出缺席唯讀封存（可查、不可改，標示來源與匯入日期）
  - [ ] 匯入預覽與錯誤報告：欄位對照、重複學號、格式異常逐列提示，確認後才寫入
  - [ ] 若題庫無匯出格式：提供「題目截圖／PDF 轉錄」的人工輔助流程說明，至少讓教師能用既有通用範本快速重建
  - [ ] 冪等：同一檔案重複匯入不產生重複資料
- 驗收：以真實樣本檔完整跑通「上傳 → 預覽 → 建課與名單 → 歷史封存可查」；錯誤列有明確提示；重複匯入結果一致。2027-01-22 前上線。

### P0-2 邀請過期與開學時序

- 狀態：待辦
- 現況證據：兩層都是 14 天——UniCou `api/src/lib/policy.ts` 的 `INVITE_TTL = 14 * DAY`，UniAuth `api/src/services/invites.ts` 的 `INVITE_TTL` 亦為 14 天，兩邊 cleanup 都會刪除到期未啟用帳號。教師若在 1 月匯入名單、2 月下旬開學，邀請將全數過期。重新匯入可續期（UniCou `renewInvites`；UniAuth `createInvite` 對既有待啟用帳號會更新到期日），但教師無從得知。分支已處理「UniAuth 已知活躍者不被當邀請刪除」（`activateInvited`），但真正的新邀請仍受 14 天限制。
- 要做：
  - [ ] 邀請有效期延長至涵蓋開學（例如 90 天，或至課程首次活動後 14 天，取較晚者）；UniAuth 與 UniCou 兩層同步調整，避免一邊先刪
  - [ ] 名單頁顯示每位待啟用學生的邀請到期日與「重新寄送／續期」操作（續期需同時呼叫 UniAuth `createInvite` 與本地續期）
  - [ ] 課程有任何活動（開課、點名、發布活動）時，自動續期該課程待啟用邀請
  - [ ] 到期前提醒教師（站內通知即可）
- 驗收：1 月匯入的名單在 2 月下旬第一堂課仍可認領；到期日可見；自動續期有測試覆蓋；UniAuth 與 UniCou 兩邊到期日一致。

### P0-3 加課碼重複身分

- 狀態：待辦
- 現況證據：`api/src/services/courses/courses.ts` 的 `joinByCode` 在學號唯一衝突時以空學號加入（註解 "staff can fix it later"）。學生以個人信箱自註冊後用加課碼加入，會與名單上以學校信箱建立的待啟用邀請形成同一人兩個帳號，出缺席與成績分裂。UniAuth 已提供帳號合併（連結衝突回 409＋`mergeToken` → `account.merged` 事件 → 產品搬資料後 `ackMerge`），分支 `mergeFromEvent` 已實作 UniCou 端搬移；但合併第一版僅限「最多一個產品知道這兩個帳號」，且同課程／即時活動進行中會拒絕合併（UniAuth 保留兩帳號）。UniAuth 統一開放註冊後，自註冊學生變多，此問題更重要。
- 要做：
  - [ ] 加入流程要求填學號；若學號命中該課程待啟用邀請，引導學生改用學校信箱認領邀請，或走 UniAuth 帳號合併，不平行建立新成員
  - [ ] 名單頁標示「疑似重複」成員（同學號或同姓名＋空學號），提供教師發起合併的入口（導向 UniAuth 合併流程）
  - [ ] 合併被拒絕（同課程、活動進行中）時，教師端可見原因與建議處理時機
  - [ ] 驗證跨產品合併限制：同時用過 UniBooks 與 UniCou 的帳號合併情境，決定是否需 UniAuth 支援跨產品合併後才開放
- 驗收：以學校信箱邀請的學生用個人信箱加課時被正確引導；合併後歷史紀錄完整且只有一個成員；拒絕情境有明確提示。

### P0-4 密碼復原（UniAuth 已實作，缺 UniCou 入口接線）

- 狀態：待辦（核心已由 UniAuth 完成）
- 現況證據：UniCou 本體無忘記／重設密碼端點，admin 錯誤文案仍寫「請用『忘記密碼』設定」（失效文案）。UniAuth 已實作忘記／重設密碼（`POST /auth/password/forgot`、`/reset`，Mailjet 寄信、重設後撤銷全部 session）、託管重設頁（`web/account/forgot-password.html`、`reset-password.html`）與 RPC `requestPasswordReset`。但 UniCou 分支只在型別 seam 宣告 `register`／`requestPasswordReset`，**尚未接線**：UniCou API 與 Flutter App 都沒有忘記密碼或註冊入口，用戶從 UniCou 進不去重設流程。
- 要做：
  - [ ] App 與 Web 登入頁加「忘記密碼」入口：導向 UniAuth 託管頁，或經 UniCou API 代理 `requestPasswordReset`（二選一，前者較省工且與帳號中心一致）
  - [ ] 註冊入口：UniAuth 統一開放註冊，UniCou 需提供註冊入口並改寫原 `signup_enabled=false` 規格（UniAuth docs/02-rpc-api.md §10 已註明）；首次進入 UniCou 時的產品條款同意（見 P0-8）
  - [ ] `AUTH_BACKEND=uniauth` 時，UniCou 本地 `/me` 密碼／信箱／登入方式管理端點改為導向 UniAuth 帳號中心或停用，避免對鏡像列（`passwordHash=null`）操作
  - [ ] 修正 admin 失效文案，改為指向 UniAuth 重設流程
- 驗收：從 UniCou 登入頁出發，忘記密碼的用戶能在 5 分鐘內完成重設並登入；註冊新用戶能完成 Email 確認並進入 UniCou；本地密碼管理入口不再誤導。

### P0-5 學校建立與教師審核自動化

- 狀態：待辦
- 現況證據：UniCou 本體仍由平台管理員手動新增學校（`admin/src/pages/schools.astro`），教師申請逐筆審核（SDD §22.33）。UniAuth 已提供共用學校主檔（SchoolList 匯入、`listSchools`／`getSchool`／`matchSchoolByEmail` RPC、依信箱網域比對）與校園 SSO（OIDC，登入結果帶 `schoolId`／`schoolClaims`），但 UniCou 分支**尚未消費學校主檔 RPC**，鏡像建立時也未套用 school claims，本地學校表與本地校園 SSO（`services/schools/sso.ts`）仍在。2 月遷移潮下單人審核仍會成為瓶頸。
- 要做：
  - [ ] UniCou 改用 UniAuth 學校主檔：`listSchools` 增量同步＋KV 快取，本地 `schools` 只留 UniCou 擴充（節次表、roster 來源）；處理 `school.changed` 事件失效快取
  - [ ] 登入時套用學校身分：鏡像建立／更新時以 `matchSchoolByEmail` 或 SSO `schoolClaims` 設定 `school_id`；SSO 帶學號與身分別時一併記錄供名單比對
  - [ ] 教師自動核准：學校信箱網域符合、或 SSO 身分別為教師者，教師申請自動核准（或快速通道）；不符合者才進人工審核
  - [ ] 校園 SSO 設定遷至 UniAuth 管理（`PUT /admin/schools/{id}/sso`），本地 SSO 退場；若已向校方登記過 UniCou 的 redirect URI，改登記 `https://cycleuni.com/account/api/sso/callback`
  - [ ] 申請者可見審核狀態與預估時間；核准／駁回有通知；平台管理員待審佇列有 SLA 提示（例如超過 48 小時未審標示）
- 驗收：以學校信箱註冊或校園 SSO 登入的教師在 1 分鐘內自動取得教師身分並綁定正確學校；人工佇列只剩例外案件；學校清單不再需要逐筆手動建立。

### P0-6 上線 runbook 完成

- 狀態：待辦
- 現況證據：`docs/runbook-launch.md` 有 21 處待填／待確認；`api/wrangler.jsonc` 中 `TURNSTILE_SITE_KEY` 為 TODO、`SITE_ORIGIN` 與 `routes` 為空、`GOOGLE_CLIENT_ID`、`PRIVACY_URL`、`TERMS_URL` 為空。SDD §22.9 待辦含 staging smoke、k6 壓測、推播實機驗證。
- 要做：
  - [ ] 網域註冊與 routes 設定；`SITE_ORIGIN` 填入正式網址
  - [ ] Turnstile 正式金鑰、Google 登入 client 設定
  - [ ] 隱私政策與服務條款文件發布，`PRIVACY_URL`／`TERMS_URL` 填入（個資法告知事項：蒐集目的、GPS 保留 30 天等現行政策要寫明）
  - [ ] D1 還原演練實際執行一次並記錄；R2 備份策略決定並落地
  - [ ] 監控告警門檻與通知對象填入；事故應變角色與聯絡方式填入
  - [ ] SECRET_KEY 輪替演練；Durable Object 逐版回滾相容確認
  - [ ] staging smoke（M0-B12、M1-B03）通過
  - [ ] k6 300 人壓測對 staging／正式環境跑完（腳本已在 `api/loadtest/`），記錄 p95 與錯誤率
  - [ ] 推播實機驗證（Firebase 專案、`google-services.json`、`GoogleService-Info.plist`、APNs 金鑰、`FCM_SERVICE_ACCOUNT`）
- 驗收：runbook 無「待填」；壓測報告與還原演練紀錄留存；正式環境 smoke 全過。

### P0-7 真實課堂試用驗證

- 狀態：待辦
- 現況證據：repo 建立於 2026-11-28，功能廣度高，但查無真實班級試用紀錄；SDD 曾註明本機無法啟用第二位學生帳號測試組內互評。
- 要做：
  - [ ] 功能凍結至試用完成（P0 修復除外）
  - [ ] 招募 5–10 門真實課程試用（含至少 2 門 100 人以上大班、1 門理工科）
  - [ ] 每堂課量測：簽到成功率、簽到耗時（中位數）、作答失敗次數、教師主觀卡頓評分
  - [ ] 試用教師訪談：搬家流程、開課耗時、成績匯出是否能交校務、續用意願與付費意願
  - [ ] 問題分級：阻斷問題 48 小時內修復並回歸測試
- 驗收：簽到成功率 ≥98%；大班簽到中位耗時 ≤60 秒；至少 3 位教師表示下學期續用。未達標項目回流 P0/P1 清單。

### P0-8 完成 UniAuth 切換

- 狀態：待辦（分支已完成核心接線，差合併、部署與周邊接線）
- 現況證據：UniCou 分支 `feat/uniauth-integration`（`fd18083`）已完成 service binding、登入／rebind 走 UniAuth、邀請取 id、事件消費與合併搬移；`AUTH_BACKEND` 預設仍為 `local`，main 尚未合併。UniAuth 本體 133 個測試全過（2026-12-10 本機驗證）。以下為切換完成前仍缺的項目（查證自 UniAuth docs/02-rpc-api.md §11、§13 與分支程式碼）：
- 要做：
  - [ ] 分支合併至 main；部署順序固定 UniAuth 先、UniCou 後；正式環境 `AUTH_BACKEND=uniauth` 前先在 staging 以真實 UniAuth 跑完整登入／邀請認領／合併流程
  - [ ] UniAuth 正式設定：secrets（`SECRET_KEY`、`TURNSTILE_SECRET`、`MAILJET_API_KEY`、`MAILJET_SECRET_KEY`）、vars（`GOOGLE_CLIENT_IDS`、`APPLE_CLIENT_IDS`、`APPLE_SERVICES_ID`、`TURNSTILE_SITE_KEY`）、`clients` 表 UniCou 的 `redirect_uris` 與 audiences、Workers Route `cycleuni.com/account/*`、`cycleuni.com` 的 SPF／DKIM／DMARC（Mailjet）
  - [ ] refresh 時呼叫 `checkSession`：分支目前未呼叫，UniAuth 端改密碼／鎖定只靠事件傳播；依設計在 refresh 輪替時檢查，並決定 fail-open 期限（`CHECK_GRACE` 預設 6 小時待確認），UniAuth 故障時不把全站登出
  - [ ] 條款同意分層落地：接線已完成（分支 `d170cf4`：登入交換的 `consentsRequired` 為空時同步本地同意紀錄；`POST /me/terms` 在 uniauth 模式先向 UniAuth `acceptConsents` 再寫本地）。剩餘：UniAuth 正式環境發布 `unicou` 文件版本（與 P0-6 的 `PRIVACY_URL`／`TERMS_URL` 一併）、App 首次進入提示流程實機驗證、`consent.changed` 事件消費（版本更新後重新同意）
  - [ ] UniCou admin 第二道驗證歸屬決策：分支仍用本地 passkey middleware（`secondFactor.ts`），與 UniAuth 的 `passkey_required` 並存。決定 admin 第二道改認 UniAuth passkey（登入交換的 amr／第二步結果）或保留本地 passkey 僅供 admin，並讓 `ADMIN_PASSKEY_REQUIRED` 的語意只剩一處
  - [ ] App 帳號中心接線：個人資料、密碼、登入方式、裝置、刪除帳號改導向 UniAuth 託管帳號中心（deep link），或補 RPC；目前 Flutter App 未隨分支修改
  - [ ] UniAuth 管理後台畫面缺席的應對：學校 SSO 設定、使用者鎖定、學校匯入目前只有 API；2 月遷移期至少備好操作腳本或最小管理頁，避免臨場手改資料庫
  - [ ] 跨產品合併限制確認：合併第一版僅限單一產品已知的兩帳號；決定 UniBooks＋UniCou 雙產品帳號合併的處理方式與使用者提示
  - [ ] 刪除帳號的課程處置對齊：主授教師刪除 CycleUni 帳號時，UniCou 目前停用並登出（課程待處置）；需定出課程轉移／封存規則並寫入教師說明
  - [ ] 寄件地址 `account@cycleuni.com` 的回信處理（Reply-To 或客服信箱）決定
- 驗收：staging 以 `AUTH_BACKEND=uniauth` 完成註冊、Email 確認、忘記密碼、Google／Apple 登入、邀請認領、合併、鎖定傳播、條款同意全流程；UniAuth 暫停服務時已登入用戶在寬限期內不被登出；正式切換有回滾方案（切回 `local` 的條件與資料影響寫明）。

---

## 3. P1：創新功能（市場證據支持）

市場背景（2026-12-10 查核）：AI 出題已是基本配備——Kahoot、Wayground、Mentimeter、Nearpod、Socrative、ClassPoint、Wooclap 均已提供；TronClass 主打 AI 出題、AI 批改、AI 考題分析與 LTI。UniCou 已決策不接 LLM（`docs/research/2026-12-differentiation-review.md`，2026-12-04），以下創新以規則與統計達成同等價值，並把「學生資料不送第三方模型」作為對學校的賣點。

### P1-1 誘答選項迷思概念分析

- 狀態：待辦
- 市場證據：TronClass AI 考題分析主打「辨識常見錯誤與學習難點」；Wooclap Answer Organizer 將開放式答案分群呈現。
- 價值：教師為每個誘答選項標記對應的迷思概念（例如「混淆質量與重量」）；統計答錯學生選了哪個誘答，即可不用 LLM 指出全班卡住的概念，並產出「最需要重講的概念」排行。
- 要做：
  - [ ] 選項層級標籤：每個選項可填迷思概念標籤（沿用既有 `tags_json` 設計延伸）
  - [ ] 作答統計新增「迷思概念分布」：依標籤彙總答錯人數與比例
  - [ ] 課後報告自動列出前三名迷思概念與對應題目
  - [ ] 匯入範本支援選項標籤欄位
- 驗收：教師能在課後 1 分鐘內看出全班最常見的錯誤概念；統計有測試覆蓋。

### P1-2 同儕教學兩輪投票＋信心度

- 狀態：待辦（信心度已在功能清單 S-LIVE-11，v1.1）
- 市場證據：Wooclap Learning Consolidator 依學生作答自動生成追問題加深理解；同儕教學（peer instruction）有長期教學法證據。
- 價值：第一輪投票 → 同儕討論 → 第二輪投票，教師即時看到答對率與信心度的變化，決定要重講還是往下走。
- 要做：
  - [ ] 活動新增「兩輪模式」：第一輪作答後不公布答案，進入討論倒數，第二輪重新作答
  - [ ] 作答附信心度（有把握／不確定／用猜的），教師端呈現「答對率 × 信心度」對照（高信心答錯＝優先重講）
  - [ ] 兩輪變化圖：每位學生答案改變方向的彙總
- 驗收：單一活動可完成兩輪流程；教師端能區分「全班都懂」「討論後懂」「討論後仍不懂」三種狀態。

### P1-3 QTI 題庫互通

- 狀態：待辦
- 市場證據：Socrative AI 可把既有 Word／Excel 題目轉成活動；教師題庫資產在平台間搬移是遷移期最大痛點。
- 價值：QTI 3.0 是題庫交換標準，Moodle 等平台可匯出。支援 QTI 匯入讓教師把既有題庫搬進來；支援匯出降低學校「被綁死」的採購疑慮。
- 要做：
  - [ ] QTI 3.0 匯入：單選、多選、是非、填空、簡答（先涵蓋這五型），含圖片附件
  - [ ] 匯入預覽與不支援題型的明確提示（不靜默遺失）
  - [ ] QTI 匯出：題庫可整包匯出
  - [ ] 以 Moodle 實際匯出檔驗證
- 驗收：Moodle 匯出的 QTI 題庫可完整匯入且題型正確；匯出的 QTI 能被 Moodle 重新匯入。

### P1-4 錯題間隔複習

- 狀態：待辦
- 市場證據：Wayground 主打學生自定步調的課後練習；錯題複習是訂閱型學習工具的留存核心。
- 價值：把學生在課堂與測驗答錯的題目排入間隔複習佇列（例如 1 天、3 天、7 天），課後以推播提醒重練，答對後延長間隔。把課堂數據變成課後學習價值。
- 要做：
  - [ ] 錯題本：每位學生自動彙總答錯題目，含原始作答與正解
  - [ ] 間隔排程：依答對／答錯調整下次複習時間
  - [ ] 複習模式：只出到期錯題，作答後即時回饋
  - [ ] 教師端：全班錯題熱點（與 P1-1 迷思概念串連）
- 驗收：學生能在錯題本完成一次複習循環；排程邏輯有測試；推播不擾民（每日上限）。

### P1-5 圖片熱點題

- 狀態：待辦
- 市場證據：Wooclap Image Labeler 將圖片標籤做成互動回憶題；Nearpod 有 Draw It 繪圖作答。
- 價值：醫護（解剖圖）、地理（地圖）、工程（零件圖）等學科需要「在圖上指出位置」的題型，文字選項無法取代。
- 要做：
  - [ ] 教師上傳圖片並設定熱點區域（矩形或圓形）與正確區
  - [ ] 學生點選作答，系統判定落點是否在正確區（可設定容許誤差）
  - [ ] 統計呈現落點分布圖（看出全班誤判位置）
- 驗收：熱點題可建立、作答、計分、看分布；行動裝置觸控可用。

### P1-6 參數化數值題

- 狀態：待辦
- 市場證據：Moodle calculated questions 是理工科線上測驗的成熟做法；每人數字不同可降低抄襲。
- 價值：題目含變數（如 a、b），每位學生抽到不同數值，答案以公式計算並允許誤差範圍。理工科教師出題一次、全班不同卷。
- 要做：
  - [ ] 變數定義：範圍、步進、小數位數
  - [ ] 答案公式與容許誤差（絕對／相對）
  - [ ] 每位學生的數值在作答開始時固定並記錄（可稽核、可重現）
  - [ ] 預覽功能：教師可抽看三組範例數值與答案
- 驗收：同題不同學生數值不同；公式計算與誤差判定有測試；成績可重現驗證。

### P1-7 LaTeX 與化學式

- 狀態：待辦
- 市場證據：理工科教師的剛需；Zuvio 時期即有相關需求，競品普遍支援數學式呈現。
- 價值：沒有數學式，理工科教師無法出題，直接排除一個重要客群。
- 要做：
  - [ ] 題目與選項支援 LaTeX 呈現（行內與獨立公式）
  - [ ] 化學式支援（mhchem 類語法）
  - [ ] 編輯器即時預覽；匯入範本相容
  - [ ] 投影與學生端呈現一致，離線可讀（字型隨附）
- 驗收：含分數、根號、上下標、化學式的題目在三端呈現正確。

### P1-8 弱網暫存補送

- 狀態：待辦（差異化清單 C-SYS-06）
- 市場證據：Wooclap 功能表含 Offline Response Collection；教室 Wi-Fi 壅塞是 Zuvio 主要抱怨之一。
- 現況證據：簽到頁明示不支援離線簽到；考卷草稿有本機保存，但即時作答與簽到無暫存補送。
- 要做：
  - [ ] 簽到與即時作答先寫入本機佇列，連線恢復自動補送
  - [ ] 伺服器以接收時間與寬限規則判定（例如活動結束後 2 分鐘內的補送仍計入，並標示「補送」）
  - [ ] 學生端清楚顯示「已送出／待補送」狀態
  - [ ] 冪等鍵避免重複作答
- 驗收：斷網作答後恢復連線，作答正確計入且只計一次；狀態提示明確。

### P1-9 落地頁、範例課程與教師上手

- 狀態：待辦
- 現況證據：未登入者只看到 App 登入頁；查無範例課程、in-app 使用說明與客服聯絡管道。
- 要做：
  - [ ] 公開落地頁：說明 Zuvio 停服後的搬家路徑、功能、價格（或免費試用）、聯絡方式
  - [ ] 教師註冊後自動建立範例課程（含點名、題目、考卷範例），可一鍵刪除
  - [ ] 首次開課引導：匯入名單 → 開第一堂課 → 匯出成績，三步驟提示
  - [ ] 教師 FAQ 與客服聯絡管道（信箱或表單）
- 驗收：新教師從註冊到完成第一次簽到 ≤5 分鐘（試用時量測）。

### P1-10 校務匯出格式驗證

- 狀態：待辦
- 現況證據：已有成績與出缺席匯出（CSV／xlsx），但未以真實學校校務系統上傳格式驗證。
- 要做：
  - [ ] 向試用學校取得校務成績上傳格式（欄位、編碼、學號格式）
  - [ ] 匯出提供「校務格式」預設：欄位對照可設定並記住
  - [ ] 以真實格式檔案實際上傳測試（或由學校承辦確認可讀）
- 驗收：至少 2 所學校確認匯出檔可直接上傳校務系統，無需人工改欄位。

---

## 4. P2：驗證後再做

| 編號 | 功能 | 說明與市場依據 | 備註 |
|---|---|---|---|
| P2-1 | 影片內嵌題目 | Edpuzzle 模式：影片播放到指定時間跳出題目，服務翻轉教室與課前預習 | 需影片托管策略（YouTube 嵌入優先） |
| P2-2 | 校內共編題庫 | 同校教師共編、版本控管、權限分級；Kahoot 現成題庫證明題庫資產的價值 | 形成學校授權黏著點 |
| P2-3 | 無障礙朗讀與字級 | 題目 TTS 朗讀、大字級、高對比；TronClass 已有 AI 字幕翻譯，學校採購有合規門檻 | 先做朗讀與字級，成本低 |
| P2-4 | LTI 1.3 整合 | 嵌入 Moodle／TronClass，名單同步與成績回傳（C-AUTH-09）；TronClass 明確支援 LTI | 學校採購的關鍵門檻，依試用學校回饋排程 |
| P2-5 | 課後學習報告＋前後測 | 每堂課自動產出參與度、答對率、迷思概念排行；前後測比較學習增益 | 與 P1-1 共用統計地基 |
| P2-6 | 問答分群批改 | 開放式答案以字串相似度分群，教師整群給分；Wooclap Answer Organizer 的非 LLM 版 | 符合 no-LLM 決策 |
| P2-7 | 課堂節奏時間軸 | 一堂課的活動、參與率、答對率隨時間呈現，協助教師調整節奏 | 差異化清單既有項目 |
| P2-8 | 研究同意去識別化匯出 | 教師做教學研究（SoTL）需要去識別化資料與同意流程 | 大學教師的學術需求，競品少做 |
| P2-9 | 藍牙簽到 | 以藍牙鄰近作為在場證據，補強防代簽 | 需原生 App 權限與實機驗證，排在動態碼之後 |
| P2-10 | 收費機制 | 先做付費意願測試（預購／意向書），再做金流與方案限制 | repo 目前無 billing；研究假設：教師專業版 NT$1,800–2,400/年、學校 NT$80–150/生/年，皆待驗證 |
| P2-11 | 商標、網域與上架 | UniCou 商標檢索（智慧財產局）、unicou.tw 註冊、App Store／Play 正式上架（SDD A-19 目前僅內測） | 網域與 P0-6 一併處理 |
| P2-12 | SDD §22.9 小項 | 大型課程統計跨 colo 決策、平時成績背景計算、單筆匯出查詢等 | 依試用規模決定時機 |
| P2-13 | 好友共同空堂 | 選取好友後算出共同空堂，協助約讀書會與小組討論。屬協調工具而非社交雜訊；學生課表工具在台灣有成熟需求，且是 TronClass 等 LMS 沒有的學生端黏著點。既有好友與課表資料已具備（`friends.ts`、`timetable/personal.ts`），實作成本低至中 | 隱私優先設計（見下方）；2 月遷移窗口後再排，不與 P0/P1 搶工時 |

P2-13 設計約束（隱私優先，缺一不可）：

- [ ] 先完成課表預設改 `private`（見 §5）；共同空堂以「群組授權」開啟：成員逐一同意加入該群組的空堂計算，可隨時退出
- [ ] 只回傳共同空堂時段，不回傳任何人的課程名稱、教室或完整課表；伺服器端計算，前端拿不到他人原始課表
- [ ] 不含位置資訊、不推播通知（除非使用者自行開啟提醒）
- [ ] 好友關係為雙向接受才可邀請進群組；封鎖／移除好友立即失效
- 驗收：未授權者無法得知他人空堂；退出群組後其課表不再參與計算；以三位好友的真實課表驗算結果正確。

---

## 5. 明確緩做／不做

- **LLM 功能**：維持 2026-12-04 決策（不接任何 LLM）。對外敘事：學生資料不送第三方模型。若未來鬆動，建議最低成本切入為「教師自帶金鑰、只處理教師教材文字、不碰學生作答資料」的出題草稿，並需重新評估個資與學校審查。
- **社交雜訊型功能**（動態牆、按讚、公開貼文、推播互動）：不做。Zuvio 的抱怨包含廣告與社交雜訊，學生端維持零雜訊。但**協調型工具**（好友共同空堂）不屬此類，列 P2-13 以隱私優先設計評估。
- **課表可見範圍預設**：`timetable_visibility` 目前預設 `friends`，建議改 `private`。理由不是反對好友功能，而是課表會暴露上課地點與作息規律，預設公開給好友不符合個資最小化，也會增加學校審查疑慮。上線前改成本最低（尚無正式用戶）；好友功能改以明確授權開啟（見 P2-13）。
- **K12 專屬功能**：家長通知、班級經營等先不做；市場調查結論為大學大班先行，K12 採購週期長、決策鏈複雜。

---

## 6. 建議執行順序

| 期間 | 重點 | 對應編號 |
|---|---|---|
| 2026-12（立即） | 收集 Zuvio 匯出樣本；修邀請過期與密碼文案；UniAuth 分支合併與 staging 切換驗證 | P0-1（樣本）、P0-2、P0-4（文案）、P0-8 |
| 2026-12 ～ 2027-01 | 搬家匯入上線；UniAuth 正式切換（入口接線、學校主檔、條款同意）；審核自動化；runbook 逐項完成；招募試用教師 | P0-1、P0-3、P0-4、P0-5、P0-6、P0-7（招募）、P0-8 |
| 2027-01 | 真實課堂試用（寒假課程／研習班次）；壓測與還原演練；落地頁上線 | P0-6、P0-7、P1-9 |
| 2027-02（開學） | 遷移窗口全程支援：審核 SLA、問題 48 小時修復；迷思概念分析與兩輪投票上線 | P0 全部、P1-1、P1-2 |
| 2027-03 ～ 04 | QTI 互通、錯題間隔複習、熱點題與參數化數值題、LaTeX；付費意願測試 | P1-3 ～ P1-7、P2-10（驗證） |
| 2027-05 之後 | 依試用與付費數據排 P2：LTI、共編題庫、影片題目、無障礙 | P2 |

---

## 附錄 A：市場證據來源（2026-12-10 查核）

- Kahoot AI 題目生成與現成題庫、Wayground 與 Mentimeter 免費版 AI 生成：<https://www.serplark.com/blog/best-ai-classroom-tools/>、<https://sheelon.me/blog/kahoot-alternatives-2026>
- Wooclap 5 個 AI agents（Learning Consolidator、Idea Generator、Summarizer、Image Labeler、Answer Organizer）：<https://www.wooclap.com/en/blog/wooclap-5-ai-agents-built-with-educators/>
- Socrative AI（依目標出題、文件轉活動、交卷解析）：<https://outilstice.com/en/socrative-interrogez-votre-classe-autrement/>
- TronClass AI（出題、批改、考題分析、學伴、LTI）：<https://www.tronclass.com/platform.html>、<https://www.tronclass.com/en/solutions-higher-education.html>
- Zuvio 停服時程與市場調查：見《Zuvio 替代品調查報告》（2026-12-10）

價格與功能皆為查核當日之公開資訊，採購或對外引用前請以各官網為準。

## 附錄 B：檢視範圍與限制

- 本文件原以 UniCou main `4d88903`、分支 `feat/uniauth-integration` `fd18083` 撰寫，後依 `ba2ebed`／`d170cf4` 更新；另依據 UniAuth main `35685fb` 的程式碼與文件查證；GitHub Issues 未查到可用公開資訊，待辦基準以 SDD §22.9、UniAuth docs/02-rpc-api.md §13 與程式碼現況為準。
- 驗證（2026-12-10，`ba2ebed`）：CI 全部通過（api 148 個測試檔／3266 項、app、畫面比對、admin、bundle、機密掃描）。UniAuth `npm run check` 全過（19 檔、133 測試）。
- 未確認事項（需你提供）：團隊規模、試用教師名單、網域是否已註冊、正式環境部署狀態、定價偏好。本文件未假設這些答案。
