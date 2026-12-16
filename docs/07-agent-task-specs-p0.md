# UniCou P0 代理任務規格

> 用途：把功能文件（`docs/06-feature-todo-and-innovation-plan.md`）的 P0 項目拆成可直接交給開發代理的任務。每張任務卡自包含：目標、證據、範圍、涉及檔案、實作要點、驗收與測試指令。代理完成後以驗收清單逐項回報。
> 基準（2026-12-10 查核）：UniCou main `ba2ebed`、分支 `feat/uniauth-integration` `d170cf4`、UniAuth main `35685fb`。**開工前先 fetch 最新 main，不要用舊基準判斷。**
> 時間背景：Zuvio 2027-01-31 停服，教師備份截止 2027-01-22；2027 年 2 月開學為遷移窗口。初期試用以致理科技大學教師為主。

## 代理守則（每張任務卡都適用）

1. 開工前 `git fetch` 並確認基準 commit；分支以最新 main 為底。
2. 不改 `AUTH_BACKEND` 的預設值（維持 `local`）；切換登入是部署決策，不是程式變更。
3. 產品決策約束：不整合 LLM；學生端零雜訊（無廣告、無動態牆）；學生資料不送第三方模型。任務卡未提及的新功能不要順手加。
4. 每張任務完成後跑該任務的測試指令並附輸出摘要；新邏輯需有測試覆蓋，沿用既有測試風格（api 為 vitest＋miniflare，app 為 flutter test）。
5. api 全套測試在 /tmp 空間受限的環境會因 miniflare 暫存爆滿出現 `SQLITE_FULL`／`SQLITE_CANTOPEN` 假失敗；遇到時先把 `TMPDIR` 指向真實磁碟重跑再下結論。CI 結果是最終仲裁。
6. 涉及個資的產出（匯入報告、封存）遵守：最小蒐集、短期保管、自動刪除、不用「完整性證明」「官方認證」字樣。
7. 遇到「需使用者決策」清單中的事項，停下來回報，不要自行選邊。

## 派工順序與平行化

| 順序 | 任務 | 可平行 | 說明 |
|---|---|---|---|
| 1 | T0 測試全綠與 CI | — | 所有任務的閘門，先確認 main 在 CI 綠燈 |
| 2 | T8a 分支合併（T8 的第一步） | T2、T3 可同時開工 | 合併越早越好；合併不等於切換登入 |
| 3 | T2 邀請 TTL、T3 加課碼重複身分 | 彼此可平行（檔案交集小：T2 在 roster/policy，T3 在 courses join） | 都不依賴合併，但 T2 需 UniAuth 端同步改 |
| 4 | T4 入口接線、T5 審核自動化 | 彼此可平行 | 依賴 T8a 合併完成 |
| 5 | T1 Zuvio 匯入器 | 解析器可先以文件格式開工；真實驗收依賴樣本 | 樣本徵集（人工）與解析器開發平行 |
| 6 | T6 上線 runbook | 設定類可平行分工 | 網域註冊由使用者執行；設定在網域定案後進行 |
| 7 | T7 致理試用準備 | 與 T6 後段平行 | 人工招募＋代理做量測與回饋工具 |
| 8 | T9 SEB 補強、T10 離線補交、T11 個資對齊、T12 設定防呆（2026-12-10 審查新增） | 四者彼此可平行，亦可與 T1–T8 平行 | T9/T10 阻擋對應功能宣稱與成績正確性，優先序與 T2/T3 同級；T11 阻擋隱私政策定稿；T12 與 T6a 互補 |

## 需使用者決策（代理不得自行決定）

- [ ] `CHECK_GRACE` fail-open 期限（UniAuth 設計預設 6 小時）→ 影響 T8
- [ ] UniCou admin 第二道驗證歸屬（認 UniAuth passkey 或保留本地 passkey）→ 影響 T0、T8
- [ ] 網域 unicou.app 註冊時機（使用者執行）→ 影響 T6
- [ ] 主授教師刪除帳號時的課程處置規則（轉移／封存）→ 影響 T8
- [ ] `account@cycleuni.com` 回信處理方式 → 影響 T8
- [ ] 跨產品（UniBooks＋UniCou）帳號合併的開放方式 → 影響 T3、T8

---

## T0（P0-0）測試全綠與 CI 確認

**目標**：main 在 CI 全綠，測試環境的假失敗有明確處置，runbook 敘述與事實一致。

**背景證據**：`ba2ebed` 已把 `ADMIN_PASSKEY_REQUIRED: '0'` 釘進 `api/vitest.config.ts`（原 149 個失敗的根因已修）。舊基準全套重跑：3262 通過、4 失敗——1 個 NAT 限流測試時序敏感（重跑通過），3 個 `test/do/settle.flush.test.ts` 在全檔執行時 `SQLITE_CANTOPEN`（單獨執行通過）。新基準（`ba2ebed`）全套重跑進行中，初步失敗經診斷為 VM 的 /tmp tmpfs 爆滿（`SQLITE_FULL`），屬環境問題。

**範圍**
- 做：確認 CI（`.github/workflows/ci.yml`）main 最新一次 run 結果；若 CI 紅，定位是真失敗或環境假失敗；修正 `docs/runbook-launch.md` §6「測試不受影響」的錯誤敘述；若 `settle.flush` 在 CI 也失敗，檢查該測試檔的 DO storage 清理（拆檔或重置 storage），不改產品 flush 邏輯，除非證據指向產品。
- 不做：不調整 `ADMIN_PASSKEY_REQUIRED` 生產值；不處理 admin 第二道驗證歸屬（等使用者決策）。

**涉及檔案**：`.github/workflows/ci.yml`、`api/vitest.config.ts`、`api/test/do/settle.flush.test.ts`、`docs/runbook-launch.md`

**驗收**
- [ ] CI main 最新 run 全綠（附 run 連結或截圖證據）
- [ ] runbook §6 敘述修正完成
- [ ] 若有環境假失敗，處置方式（TMPDIR／拆檔／storage 清理）寫入 PR 說明

**測試指令**：`cd api && npm run check`；admin：`cd admin && npm run check`
**依賴**：無（第一順位）。**工時**：0.5–1 人日（CI 若真紅另計）。

---

## T1（P0-1）Zuvio 搬家匯入器＋匯入差異報告

**目標**：教師上傳 Zuvio 匯出檔後，能預覽、建課與名單、封存歷史成績與出缺席，並拿到逐項對帳的匯入差異報告。2027-01-22 前上線。

**背景證據**：repo 有通用題目匯入（xlsx／CSV，含範本、預覽、冪等）與名單 CSV 匯入，但無 Zuvio 格式匯入器。Zuvio 匯出：成績精靈 xlsx（全班統計、總分、各題得分）、點名 Excel（準時／遲到／未到／請假）、互評 Excel、單題結果；題庫能否匯出未驗證（格式細節見 repo `docs/research/zuvio-features-raw.md`）。真實樣本徵集進行中（優先致理教師），解析器可先以文件格式開工，驗收以真實樣本為準。

**範圍**
- 做：Zuvio 格式解析器（成績、點名、互評、單題結果）；名單重建（學號、姓名、信箱網域）；歷史成績與出缺席唯讀封存（標示來源與匯入日期，不可改）；匯入預覽與逐列錯誤報告（欄位對照、重複學號、格式異常），確認後才寫入；冪等（同一檔案重複匯入不產生重複資料）；匯入差異報告（上傳備份與匯入結果逐項對帳：課程／題目／作答筆數、缺課、缺圖、重複作答；封存 ZIP 附 SHA-256 清單；PDF 列明比對基準、限制與免責；原始備份加密保管，產出後 7 天自動刪除並留刪除紀錄）。
- 不做：不宣稱「完整性證明」；不做校級批次查核後台；題庫若無匯出格式，只做人工轉錄流程說明頁，不做 OCR。

**涉及檔案**：新增 `api/src/services/import/`（解析與對帳）、匯入路由（沿用既有匯入路由風格）、`app/` 匯入上傳與預覽畫面、R2 封存與刪除排程（沿用既有 retention 清除機制）。

**實作要點**
- 解析器以欄位對照表驅動，樣本到手後只改對照表不改流程；未知欄位保留原始值進封存，不丟棄。
- 差異報告的比對基準必須寫明「上傳檔案內容 vs 匯入結果」，SHA-256 只證明封存後未竄改。
- 刪除排程需可稽核：刪除紀錄含檔案雜湊與刪除時間，不含個資內容。

**驗收**
- [ ] 以真實樣本完整跑通「上傳 → 預覽 → 建課與名單 → 歷史封存可查」；錯誤列有明確提示；重複匯入結果一致
- [ ] 差異報告：≥3 校 10 份真實匯出，課程／題目／作答筆數與人工核對一致率 100%；附件缺失偵測召回率 ≥95%
- [ ] 單一課程 5 分鐘內產出報告與封存 ZIP；SHA-256 以第三方工具驗證相符率 100%
- [ ] PDF 明示比對基準、限制與免責，全文無「完整性證明」「官方認證」字樣
- [ ] 原始備份與封存包於產出後 7 天自動刪除且紀錄可查

**測試指令**：`cd api && npm run check`（新增解析器與對帳測試，用去識別化樣本 fixture）；`cd app && flutter test`
**依賴**：真實樣本（人工徵集，解析器可先行）；無程式依賴。**工時**：解析器＋預覽 1.5 人週，差異報告 1 人週。

---

## T2（P0-2）邀請有效期與開學時序

**目標**：1 月匯入的名單在 2 月下旬第一堂課仍可認領，教師看得到到期日並能續期。

**背景證據**：UniCou `api/src/lib/policy.ts` 的 `INVITE_TTL = 14 * DAY`，UniAuth `api/src/services/invites.ts` 亦 14 天，兩邊 cleanup 都會刪到期未啟用帳號。續期機制已存在（UniCou `renewInvites`；UniAuth `createInvite` 對既有待啟用帳號更新到期日），分支 `activateInvited` 已保護已知活躍者不被誤刪。

**範圍**
- 做：兩層 TTL 延長至涵蓋開學（90 天，或至課程首次活動後 14 天，取較晚者）；名單頁顯示每位待啟用學生的到期日與「重新寄送／續期」操作（續期同時呼叫 UniAuth `createInvite` 與本地續期，兩邊到期日一致）；課程有活動（開課、點名、發布活動）時自動續期該課程待啟用邀請；到期前站內提醒教師。
- 不做：不改邀請的認領與啟用邏輯；不做 Email 提醒（站內即可）。

**涉及檔案**：UniCou `api/src/lib/policy.ts`、`api/src/services/roster/roster.ts`、名單頁（app）；UniAuth `api/src/services/invites.ts` 與其 cleanup 排程。

**驗收**
- [ ] 1 月匯入的名單在 2 月下旬仍可認領（以時間模擬測試證明）
- [ ] 名單頁到期日可見，續期操作後 UniAuth 與 UniCou 兩邊到期日一致（整合測試）
- [ ] 課程活動觸發自動續期有測試覆蓋

**測試指令**：`cd api && npm run check`（UniCou 與 UniAuth 兩 repo 各跑）；`cd app && flutter test`
**依賴**：無（可與 T8a 平行；UniAuth 端改動獨立）。**工時**：3–4 人日。

---

## T3（P0-3）加課碼重複身分防護

**目標**：同一學生不因自註冊＋加課碼與名單邀請並存而變成兩個帳號；已發生的重複能被教師看見並導向合併。

**背景證據**：`api/src/services/courses/courses.ts` 的 `joinByCode` 在學號唯一衝突時以空學號加入（註解 "staff can fix it later"）。UniAuth 已提供帳號合併（409＋`mergeToken` → `account.merged` 事件 → 產品 `ackMerge`），分支 `mergeFromEvent` 已實作搬移；合併 v1 僅限最多一個產品知道的兩帳號，同課程／活動進行中會拒絕。

**範圍**
- 做：加入流程要求填學號；學號命中該課程待啟用邀請時，引導改用學校信箱認領邀請或走 UniAuth 合併，不平行建立新成員；名單頁標示「疑似重複」成員（同學號，或同姓名＋空學號），提供教師發起合併入口（導向 UniAuth 合併流程）；合併被拒絕時教師端可見原因與建議處理時機。
- 不做：不用姓名／信箱相似度自動合併；跨產品合併的開放方式等使用者決策，本任務只做提示文案的預留。

**涉及檔案**：`api/src/services/courses/courses.ts`（`joinByCode`）、名單服務與名單頁、加入流程畫面（app）。

**驗收**
- [ ] 以學校信箱受邀的學生用個人信箱加課時被正確引導（認領或合併），不產生第二個成員
- [ ] 合併後歷史紀錄完整且只有一個成員（整合測試）
- [ ] 合併拒絕情境有明確提示（同課程、活動進行中）

**測試指令**：`cd api && npm run check`；`cd app && flutter test`
**依賴**：合併引導的完整體驗依賴 T8a 合併（分支已有 `mergeFromEvent`）；防護邏輯本身可先行。**工時**：4–5 人日。

---

## T4（P0-4）UniAuth 入口接線（忘記密碼與註冊）

**目標**：用戶能從 UniCou 登入頁完成忘記密碼重設與註冊，本地密碼管理入口不再誤導。

**背景證據**：UniAuth 已實作忘記／重設密碼（Mailjet 寄信、重設後撤銷全部 session）、託管頁面（`web/account/forgot-password.html`、`reset-password.html`）與 RPC `requestPasswordReset`。UniCou 分支只在型別 seam 宣告 `register`／`requestPasswordReset`，未接線；admin 錯誤文案仍寫「請用『忘記密碼』設定」（失效文案）。

**範圍**
- 做：App 與 Web 登入頁加「忘記密碼」入口，導向 UniAuth 託管頁（與帳號中心一致，較省工）；註冊入口導向 UniAuth 統一註冊，並改寫原 `signup_enabled=false` 規格敘述；`AUTH_BACKEND=uniauth` 時 UniCou 本地 `/me` 密碼／信箱／登入方式管理端點改為導向帳號中心或停用（鏡像列 `passwordHash=null` 不可操作）；修正 admin 失效文案。
- 不做：不在 UniCou 本體實作密碼重設；不改 UniAuth 的重設流程。

**涉及檔案**：`app/` 登入與註冊畫面、Web 登入頁、`api/` 的 `/me` 相關路由、`admin/` 文案、`docs/02-SDD.md` 的 signup 規格段落。

**驗收**
- [ ] 從 UniCou 登入頁出發，忘記密碼用戶 5 分鐘內完成重設並登入（staging 實測）
- [ ] 新用戶完成註冊與 Email 確認後能進入 UniCou
- [ ] `AUTH_BACKEND=uniauth` 時本地密碼管理入口不再出現或正確導向帳號中心
- [ ] admin 無失效文案

**測試指令**：`cd api && npm run check`；`cd app && flutter test`；`cd admin && npm run check`
**依賴**：T8a 合併。**工時**：3–4 人日。

---

## T5（P0-5）學校主檔消費與教師自動核准

**目標**：教師以學校信箱或校園 SSO 登入後 1 分鐘內自動取得教師身分並綁定正確學校；人工審核只剩例外。

**背景證據**：UniAuth 已提供共用學校主檔（SchoolList 匯入、`listSchools`／`getSchool`／`matchSchoolByEmail` RPC）與校園 SSO（OIDC，登入結果帶 `schoolId`／`schoolClaims`）。UniCou 分支未消費學校主檔 RPC，鏡像建立未套用 school claims；本地學校表與本地 SSO（`services/schools/sso.ts`）仍在，學校建立靠平台管理員手動（`admin/src/pages/schools.astro`），教師申請逐筆審核（SDD §22.33）。

**範圍**
- 做：`listSchools` 增量同步＋KV 快取，本地 `schools` 只留 UniCou 擴充（節次表、roster 來源）；消費 `school.changed` 事件失效快取；鏡像建立／更新時以 `matchSchoolByEmail` 或 SSO `schoolClaims` 設定 `school_id`，SSO 帶學號與身分別時一併記錄；教師自動核准（學校信箱網域符合或 SSO 身分別為教師），不符合才進人工佇列；校園 SSO 設定遷至 UniAuth（`PUT /admin/schools/{id}/sso`），本地 SSO 退場（若已向校方登記 UniCou redirect URI，改登記 `https://cycleuni.com/account/api/sso/callback`）；申請者可見審核狀態，核准／駁回有通知，待審超過 48 小時在管理佇列標示。
- 不做：不改 UniAuth 學校主檔的匯入邏輯；不做校務 roster 同步（既有功能不在本任務範圍）。

**涉及檔案**：`api/src/lib/uniauth.ts`（seam 擴充）、鏡像建立路徑、教師申請服務、`admin/src/pages/schools.astro` 與審核頁、`api/src/services/schools/sso.ts`（退場）。

**驗收**
- [ ] 學校信箱註冊或校園 SSO 登入的教師 1 分鐘內自動核准並綁定正確學校（整合測試＋staging 實測）
- [ ] 人工佇列只剩例外案件；學校清單不需逐筆手動建立
- [ ] `school.changed` 事件後快取正確失效

**測試指令**：`cd api && npm run check`；`cd admin && npm run check`
**依賴**：T8a 合併。**工時**：1–1.5 人週。

---

## T6（P0-6）上線 runbook 完成

**目標**：`docs/runbook-launch.md` 無「待填」，正式環境可上線且經過壓測與還原演練。

**背景證據**：runbook 有 21 處待填／待確認；`api/wrangler.jsonc` 中 `TURNSTILE_SITE_KEY` 為 TODO、`SITE_ORIGIN` 與 `routes` 為空、`GOOGLE_CLIENT_ID`、`PRIVACY_URL`、`TERMS_URL` 為空（第 22 行註解預留 unicou.tw route，需改 unicou.app）。使用者已定案註冊 unicou.app，註冊時機由使用者決定。隱私政策與服務條款草稿已備（待填營運者資訊與法務審閱）。

**範圍（分三組，可平行分工）**
- T6a 設定組：網域 routes 與 `SITE_ORIGIN`（網域註冊後）；Turnstile 正式金鑰；Google 登入 client；`PRIVACY_URL`／`TERMS_URL` 填入正式文件網址；監控告警門檻與通知對象、事故應變角色填入 runbook。
- T6b 演練組：D1 還原演練實作一次並記錄；R2 備份策略決定並落地；SECRET_KEY 輪替演練；Durable Object 逐版回滾相容確認；staging smoke（M0-B12、M1-B03）通過。
- T6c 驗證組：k6 300 人壓測對 staging／正式環境跑完（腳本在 `api/loadtest/`），記錄 p95 與錯誤率；推播實機驗證（Firebase 專案、`google-services.json`、`GoogleService-Info.plist`、APNs 金鑰、`FCM_SERVICE_ACCOUNT`）。
- 不做：不註冊網域（使用者執行）；不撰寫法律文件內容（草稿已備，只負責發布與填入網址）；法務審閱不在代理範圍。

**涉及檔案**：`docs/runbook-launch.md`、`api/wrangler.jsonc`、`api/loadtest/`、推播設定檔。

**驗收**
- [ ] runbook 無「待填／待確認」
- [ ] 壓測報告（p95、錯誤率）與還原演練紀錄留存於 repo
- [ ] 正式環境 smoke 全過；推播在 iOS 與 Android 實機各收到一次

**測試指令**：`cd api && npm run check`；壓測與 smoke 依 runbook 既有腳本執行並附輸出
**依賴**：T6a 依賴網域註冊；T6b／T6c 可先行。**工時**：T6a 2 人日、T6b 2 人日、T6c 2 人日。

---

## T7（P0-7）致理試用準備與量測

**目標**：2027 年 2 月開學第一週，致理 5–10 門真實課程（含至少 2 門 100 人以上大班、1 門理工科）實際使用 UniCou 授課，量測數據能回答「簽到與作答是否可靠、教師是否續用」。

**背景證據**：repo 查無真實班級試用紀錄。致理為既有 Zuvio 使用校，教師評鑑對 IRS 互動教學每門課程加 2 分（最多 6 分）；招募在 1/22 前完成可讓試用教師的 Zuvio 匯出同時成為 T1 樣本。招募本身是人工工作，本任務是代理可做的準備與量測部分。

**範圍**
- 做：試用期間功能凍結的執行清單（P0 修復除外）與凍結分支策略；每堂課量測的埋點與報表（簽到成功率、簽到耗時中位數、作答失敗次數），以既有日誌與統計為基礎，不新增學生端蒐集；教師回饋表單（搬家流程、開課耗時、成績匯出是否能交校務、續用與付費意願）；問題分級與 48 小時修復的回歸測試流程文件；試用教師的一頁上手說明（開課、匯入名單、第一次點名、匯出成績）。
- 不做：不招募（人工）；不新增功能；量測不蒐集超出既有政策的個資。

**涉及檔案**：`docs/` 新增試用手冊與量測說明；量測報表沿用既有統計服務。

**驗收**
- [ ] 試用手冊與回饋表單就緒，量測報表能產出每堂課的簽到成功率與耗時中位數
- [ ] 試用後判定：簽到成功率 ≥98%；大班簽到中位耗時 ≤60 秒；至少 3 位教師表示下學期續用
- [ ] 未達標項目回流功能文件 P0／P1 清單

**測試指令**：`cd api && npm run check`（量測邏輯測試）；手冊與表單以人工檢視驗收
**依賴**：T1（搬家）、T6（正式環境）完成後試用；準備工作可先行。**工時**：3 人日（準備）＋試用期間支援。

---

## T8（P0-8）UniAuth 切換

**目標**：`feat/uniauth-integration` 合併進 main，staging 以 `AUTH_BACKEND=uniauth` 跑通全流程，正式切換有回滾方案。

**背景證據**：分支 `d170cf4` 已完成 service binding、登入／rebind 走 UniAuth、邀請取 id、事件消費與合併搬移、條款同意接線（登入同步 `consentsRequired`、`POST /me/terms` 先寫 UniAuth 再寫本地）。2026-12-10 試合併驗證：與 main `ba2ebed` 零文字衝突，合併樹 tsc 通過、分支相關 38 測試全過。`AUTH_BACKEND` 預設仍 `local`；合併不等於切換登入。

**範圍（分四步）**
- T8a 合併：分支合併至 main，合併後以 CI 全套為準（依賴 T0 綠燈）。部署順序固定 UniAuth 先、UniCou 後。
- T8b UniAuth 正式設定：secrets（`SECRET_KEY`、`TURNSTILE_SECRET`、`MAILJET_API_KEY`、`MAILJET_SECRET_KEY`）、vars（`GOOGLE_CLIENT_IDS`、`APPLE_CLIENT_IDS`、`APPLE_SERVICES_ID`、`TURNSTILE_SITE_KEY`）、`clients` 表 UniCou 的 `redirect_uris` 與 audiences、Workers Route `cycleuni.com/account/*`、`cycleuni.com` 的 SPF／DKIM／DMARC。
- T8c 周邊接線：refresh 時呼叫 `checkSession`（`CHECK_GRACE` 期限等使用者決策，決策前以設計預設 6 小時實作並標註待確認）；UniAuth 正式環境發布 `unicou` 條款版本、App 首次進入同意提示實機驗證、`consent.changed` 事件消費；App 帳號中心 deep link（個人資料、密碼、登入方式、裝置、刪除帳號導向 UniAuth 託管頁）；UniAuth 管理操作腳本（學校 SSO 設定、使用者鎖定、學校匯入的最小腳本或管理頁，避免臨場手改資料庫）。
- T8d 切換驗證：staging 以 `AUTH_BACKEND=uniauth` 跑通註冊、Email 確認、忘記密碼、Google／Apple 登入、邀請認領、合併、鎖定傳播、條款同意；UniAuth 暫停時已登入用戶在寬限期內不被登出；回滾方案文件（切回 `local` 的條件與資料影響）。
- 不做：admin 第二道驗證歸屬等使用者決策（決策前維持本地 passkey 路徑）；主授教師刪帳號的課程處置規則等使用者決策；跨產品合併開放方式等使用者決策。

**涉及檔案**：UniCou `api/src/lib/uniauth.ts`、refresh 路徑、事件消費、`app/` 帳號中心連結；UniAuth 部署設定與管理腳本。

**驗收**
- [ ] T8a：main 含分支全部提交，CI 全綠，`AUTH_BACKEND` 預設仍 `local`
- [ ] T8b：UniAuth 正式環境寄信（SPF／DKIM／DMARC 驗證通過）、Google／Apple 登入可用
- [ ] T8c：`checkSession` 在 refresh 被呼叫且有測試；條款版本發布後 App 首次進入正確提示；帳號中心 deep link 可用
- [ ] T8d：staging 全流程通過紀錄留存；回滾方案文件完成

**測試指令**：`cd api && npm run check`（兩 repo）；`cd app && flutter test`；staging 流程以檢查清單實測並附紀錄
**依賴**：T8a 依賴 T0；T4、T5 依賴 T8a；T8b 與 T6a 的網域設定互有關聯（`SITE_ORIGIN`、redirect URI）。**工時**：T8a 0.5 人日、T8b 1 人日、T8c 3–4 人日、T8d 2 人日。

---

## T9（P0-9）SEB 保護範圍補強

**目標**：SEB 活動進行中，學生無法經任何非 SEB 通道讀到考題內容。

**背景證據**：2026-12-10 程式碼審查（基準 ba2ebed）：SEB 閘門僅守 `/activities/*` 四條路由（`api/src/middleware/sebGate.ts`、`api/src/app.ts`）；live snapshot／WebSocket（`api/src/routes/live.ts`、`CourseLive.snapshot`）與題目圖片下載（`api/src/services/files/uploads.ts` 的 `createDownloadUrl`）未納入保護，非抽題的 SEB 考卷任何課程學生可在一般瀏覽器先讀全部題目再進 SEB 交卷。

**範圍**
- 做：盤點所有能取得考題內容的路徑（REST 讀取、live snapshot、WS 訂閱與事件 payload、圖片與附件下載、投影相關端點）；SEB 活動 open 期間，學生身分的非 SEB 請求一律拒絕或回傳去除題內容的版本；圖片簽章 URL 發放前做 SEB 檢查且效期與活動綁定；修正 `docs/05-seb-api.md` §3 描述。
- 不做：SEB 設定格式變更、新的監考功能、教師端流程變更（staff 放行維持）。

**涉及檔案**：`api/src/middleware/sebGate.ts`、`api/src/app.ts`、`api/src/routes/live.ts`、`api/src/durable-objects/live/CourseLive.ts`（snapshot 與 WS 事件過濾）、`api/src/services/files/uploads.ts`、`api/src/services/seb/`、`docs/05-seb-api.md`、相關測試。

**實作要點**：以「活動是否 SEB 保護中」為唯一判斷點（集中函數），所有內容路徑共用；WS 事件在 SEB 活動期間對未通過 SEB 檢查的學生連線不送題內容欄位；豁免名單（exempt）與 record 模式語意維持不變。

**驗收**
- [ ] 繞過測試進 CI：一般瀏覽器身分經 snapshot／WS／圖片下載讀 SEB 考題，全部被擋
- [ ] SEB 內正常作答、交卷、圖片顯示不受影響（既有 SEB 測試全過）
- [ ] staff 與豁免學生行為不變；record 模式維持只記錄
- [ ] `docs/05-seb-api.md` §3 與實作一致

**測試指令**：`cd api && npm run check`
**依賴**：無（可與 T1–T8 平行）。**工時**：2–3 人日。

## T10（P0-10）考試離線補交與作答待送佇列

**目標**：網路中斷不造成交卷或作答永久遺失；所有送出意圖持久化、恢復後自動補送且只計一次。

**背景證據**：2026-12-10 UX 審查：考試時間到自動交卷若當下離線，重試用完後網路恢復不會補交（`app/lib/features/exam/exam_answer_view.dart` 的 `_autoTried` 只嘗試一次）；即時作答與簽到無待送佇列、重試窗口約 7 秒；即時作答輸入無本機草稿。監控事件已有持久化佇列模式可沿用（`exam_monitor.dart` 的 MonitorBacklog）。

**範圍**
- 做：交卷意圖（答案快照＋Idempotency-Key＋交卷時間）隨草稿存入 `ExamDraftStore`；網路恢復或 App 重啟後在伺服器寬限期內自動補送；畫面常駐「答案已保存在本機，連線後自動交卷」狀態。即時作答與簽到改「先記錄意圖」：本機存答案＋Idempotency-Key＋按下時伺服器時間，背景退避重送至 endsAt，顯示送出中／待送／已送出三態；即時作答輸入即時存本機草稿；有題目 open 時輪詢不進入 stalled。
- 不做：離線作答（SDD §16.8 明定不支援，定位不變）；伺服器端計分規則變更。文案須明說逾時待送不保證計分。

**涉及檔案**：`app/lib/features/exam/exam_answer_view.dart`、`app/lib/features/exam/exam_draft_store.dart`、`app/lib/features/activities/student_answer.dart`、`app/lib/features/attendance/check_in_page.dart`、`app/lib/core/live/`（live_socket／live_controller）、對應測試。

**實作要點**：冪等鍵在記錄意圖時產生並持久化，重送沿用同鍵；伺服器時間以既有 clock offset 校正計算按下時刻；補送成功後清除佇列並更新三態；寬限期外補送被拒時顯示明確結果（不假裝成功）。

**驗收**
- [ ] 情境測試：時間到瞬間斷網、30 秒後恢復，交卷自動補送成功且只計一次
- [ ] App 重啟後待送交卷仍在寬限期內自動補送
- [ ] 即時作答斷網重連後待送答案自動送達；三態顯示正確
- [ ] 逾時待送被拒時學生看到明確訊息（非假成功）
- [ ] 新增測試進 CI，`flutter test` 全過

**測試指令**：`cd app && flutter test`；情境以 widget/integration 測試模擬斷網
**依賴**：無。**工時**：3–4 人日。

## T11（P0-11）個資語意對齊

**目標**：隱私政策每一句保存期限敘述都有對應實作與測試；個資最小化落差清零。

**背景證據**：2026-12-10 程式碼審查：GPS 清除為「課程最後一次點名後 30 天」（`api/src/services/attendance/attendance.ts` 的 `purgeAttendanceCoords`），進行中課程舊座標保留超過 30 天；考試監控事件無保留期限；課表預設 `friends`；帳號刪除未清 `user_passkeys`；`SECRET_KEY` 無雙金鑰過渡。

**範圍**
- 做：GPS 改逐筆 30 天清除（以簽到時間計）並補測試；考試監控事件定保留期限（預設課程結束後 180 天，寫成政策常數）並實作清除排程；課表預設可見性改 `private`（migration＋測試）；帳號刪除補清 `user_passkeys` 與殘留列並補測試；`SECRET_KEY` 雙金鑰過渡（新舊並行解密、背景重加密）或在 runbook 寫明輪替程序與影響——先實作雙金鑰，工時不足才退回文件方案並回報。
- 不做：隱私政策文案定稿（法務審查另行）；已清除資料的復原。

**涉及檔案**：`api/src/services/attendance/attendance.ts`、`api/src/jobs/cleanup.ts`、`api/src/lib/policy.ts`、`api/src/db/migrations/`（課表預設）、`api/src/services/accounts/deletion.ts`、加密相關模組、`docs/runbook-launch.md`、隱私政策草稿對照表。

**實作要點**：保留期限集中於 `policy.ts` 常數，清除排程與政策文案共用同一常數來源（避免再次漂移）；逐筆清除以簽到紀錄時間為準，批次執行不阻塞點名熱路徑。

**驗收**
- [ ] 政策草稿逐句對照表：每句期限敘述對應實作檔案與測試
- [ ] 逐筆 GPS 清除、監控保留、課表預設 private、刪除補清皆有測試進 CI
- [ ] 雙金鑰過渡有測試（舊金鑰加密資料在輪替後仍可讀）或 runbook 輪替程序完成並經回報確認

**測試指令**：`cd api && npm run check`
**依賴**：政策常數決策（監控保留 180 天）如需調整回報使用者。**工時**：2–3 人日（雙金鑰另計 1–2 人日）。

## T12（P0-12）上線設定防呆與法務連結修正

**目標**：正式環境不可能在法務連結失效或關鍵設定缺失下部署；同意流程永不死路。

**背景證據**：2026-12-10 程式碼審查：正式管線法務連結指向 `http://localhost:5173/about`（`app/lib/core/config/env.dart`、`app/tool/defines.dart` 未含 `ABOUT_BASE`）；`TURNSTILE_SITE_KEY` 為 TODO、關鍵 vars 為空時部署仍可進行；passkey RP ID 綁 workers.dev 的換網域失效風險。

**範圍**
- 做：`defines.dart` 補法務 URL 注入（`ABOUT_BASE` 或直接 `PRIVACY_URL`／`TERMS_URL`），正式建置缺法務 URL 時建置失敗；deploy:check 擴充為正式部署缺 `SITE_ORIGIN`／`TURNSTILE_SITE_KEY`／`PRIVACY_URL`／`TERMS_URL` 任一即中止並明示缺項；同意流程在法務頁面不可達時顯示可理解錯誤與聯絡方式；passkey RP ID 策略寫入 runbook（正式網域確定前不開放正式 passkey 註冊，或註冊時提示）。
- 不做：實際填寫正式設定值（屬 T6a 與使用者註冊網域後）；法務文案內容。

**涉及檔案**：`app/tool/defines.dart`、`app/lib/core/config/env.dart`、`app/lib/shared/legal/legal_links.dart`、`api/` 的 deploy:check 腳本與 `api/src/lib/envCheck.ts`、`docs/runbook-launch.md`、相關測試。

**實作要點**：防呆只擋正式（production）管線，本機開發維持可跑（localhost 僅限本機模式）；錯誤訊息明示缺哪一項與去哪填。

**驗收**
- [ ] 空法務 URL 跑正式建置會失敗且訊息明確
- [ ] deploy:check 對四項缺項逐一中止，有測試進 CI
- [ ] 同意流程實機走通：連結可開、同意後可正常使用；法務頁面不可達時顯示錯誤與聯絡方式而非死路
- [ ] runbook 載明 passkey RP ID 策略

**測試指令**：`cd api && npm run check`；`cd app && flutter test`；正式建置以缺值情境實測
**依賴**：與 T6a（設定填寫）互補，可平行。**工時**：1–2 人日。

---

## 完成回報格式（每張任務卡）

代理完成任務後回報：基準 commit、變更檔案清單、驗收清單逐項結果（附證據：測試輸出、CI 連結、實測紀錄）、未完成事項與原因、是否觸及「需使用者決策」清單。未附驗證證據的「完成」視為未完成。
