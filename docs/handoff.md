# 交接：目前進度與未完成項目

> 最後更新：2026-12-24。接手的人（或代理）先讀這份，再看下面列的文件。

## 現況

- 分支 `feat/backlog-2026-12-22`（worktree `.claude/worktrees/integ`）：**已合併（PR 75）並於 2026-12-23 部署**。內含 migration 0013（課程日期）、0014（題目集）、0015（檔案所屬課程）、0016（登入方式是否算兩步驟驗證）、0017（拍照作答圖片的保存期限）。
- 已併入 `origin/main` 到 PR 76（App 通行密鑰登入）；帳號頁白畫面修正（83d7ffad）已經在 `origin/main`。
- **合併到 `main` 就會由 Workers Builds 自動部署**，下面「部署順序與注意」要在合併前做完。
- **PR 78、79、70 已合併並部署（2026-12-23）**。PR 78 把 PR 75 之後剩下的分支收成一次部署（含 PR 77、73、61–65）。內容：
  - 其他畫面跟著 WebSocket 更新（名單、分組、題目、簽到、匯出、好友、統計；SDD §9.4.6），匯出不再每 3 秒查詢，改為等通知加每分鐘一次的保底讀取（最多 10 次）。
  - 網頁第一個畫面只等常用字型，少下載約 6 MB（§22.64）；完整字型載完前，姓名裡的罕用字（瑄、堃、鑫…）會暫時空白，載完自動補上（已在 Chrome 測過）；`app/tool/subset_cjk_font.py` 重建常用字型。
  - 題目列表與課堂畫面顯示「幾人作答」而不是答案筆數；課堂報告算入同儕互評的人。
  - 課表標題就是學期選單（§22.75）；CycleUni 登入按鈕使用 CycleUni 標誌。
  - MCP server（PR 73）的程式，見下面「MCP server」。
  - 管理員也能用加課碼以學生身分加入課程（§6.6）。
  - 首頁鈴鐺旁的掃碼按鈕，自動判斷點名、加入課程、好友（§22.81）。真手機與 iOS Safari 的相機還沒試。
  - `CLAUDE.md`。
- PR 70（`postgres` 3→4）：這個驅動程式在真的 Hyperdrive 上的行為本機驗不到，出現資料庫連線錯誤時先查它。
- CycleUni 首頁（PR 28）已合併上線；UniCou-About 的舊示範 App 已移除、刪除帳號說明頁已加入（PR 7、PR 1 已合併）。
- UniCou-About PR 9（MCP 說明）要等 MCP 上線才能合併。
- UniAuth PR 30 收了其餘 PR 與相依套件更新；PR 7（信件樣式）和 `main` 的現行版本重複，未收。

### 這批做了什麼

| 項目 | SDD |
|---|---|
| 課程日期（學期、自訂範圍、無限期；一年沒活動自動封存）、課表分學期 | §22.71、§22.75 |
| 題目頁：錯題複習、匯入練習、老師題目集加入課程 | §22.72、§22.74 |
| 人數與數量上限（每課教師含助教 20 人等） | §22.73 |
| 個資與資安 | §22.76 |
| 請求、資料庫、Durable Object 用量 | §22.77 |
| 自動重試上限、簽到頁自動開後鏡頭 | §22.78 |
| 網頁外框顏色、App 更新、示範站 `/demo/`（登出＝清除示範資料並重來） | §22.79 |
| 投影畫面：正確答案標示在選項上方；連續改變視窗大小不再斷線；提示列不蓋住內容 | — |
| 網頁啟動進度條會跑滿再淡出 | — |
| 後台「兩步驟驗證」：通行密鑰、Google、Apple、學校帳號都算（開關仍是 `ADMIN_PASSKEY_REQUIRED`，目前 `"0"`） | §22.16、§22.39 |
| 「確認身分」視窗與登入頁共用同一組按鈕；網頁版在小視窗開 CycleUni 登入頁 | §22.39 |
| 課表選到好友時，「＋」換成「⋯」選單（個人頁、新增、檢舉、移除、封鎖） | §22.13 |
| 個人資料頁的帳號中心入口與說明只出現一次 | — |

### 部署順序與注意

1. **UniCou → CycleUni 首頁 → UniCou-About**。首頁與 About 先上會連到還不存在的 `/demo/`。
2. migration 必須跑在 Hyperdrive 用的同一個 Neon 資料庫（`unicou`）。
3. 自動部署會先用 Workers Builds 的建置變數 `DATABASE_URL` 跑 migration，再部署程式；合併前確認它指向 `unicou`（README「遷移連到哪個資料庫」）。
4. **上線後不能退回舊版 Worker**：課堂作答在 Durable Object 裡的主鍵改了（§22.77），舊程式讀不了轉換後的資料。挑沒有課的時段部署，之後只往前修。
5. 外部監測改查 `/api/v1/config`，不要每分鐘查 `/health`（資料庫會無法休眠）。

### CI

- PR 與 `main` 上的紅燈原因已處理：lint、語系檢查、後台相依套件漏洞（`admin/package.json` 的 `overrides`，等 `svgo` 更新後可拿掉）、gitleaks 誤報、整合測試改用 `AUTH_BACKEND=local`。
- Golden 圖改成 Ubuntu 版，CI 不再需要 macOS 機器；本機用 `app/tool/goldens.sh` 比對，`--update` 重新產生（要 Docker）。
- 同一台機器同時跑多份 API 測試會用完 Postgres 的 100 個連線，出現 `too many clients already`；這種失敗要單獨重跑再判斷。

### 等專案擁有者決定（這批）

1. 隱私權政策（UniCou-About `docs/privacy.md`）與 Play 資料安全表單，補上「作業檔與拍照作答的圖片保存一年，老師可延長到兩年」（SDD §12.6、§12.7）。
2. `TEACHER_REVIEW="0"`：任何人都能自稱老師，並用 Email 查到姓名。給學校用之前建議開啟審核。
3. `ADMIN_PASSKEY_REQUIRED="0"`：所有管理員都有通行密鑰、Google、Apple 或學校帳號其中一種登入方式後改為 `"1"`（後台兩步驟驗證，不接受只用密碼）。
4. 學校使用時是否關閉 GA／Clarity；關懷訊息的推播是否改成不顯示內容。
5. UniCou-About 的隱私權政策有幾處與實作不符（清單在 `docs/security-privacy.md`）。
6. UniAuth 的錯誤日誌會記下 Email 與完整網址，要另外修。

### 這批還沒驗證

- Google Play 更新對話框、背景下載、更新後回到原頁：要在內部測試軌道放兩個版本。
- 真手機的後鏡頭掃碼（含 iOS Safari）、推播、真實 GPS、SEB。
- 網頁版「確認身分」的小視窗：在 Chrome 以假的 CycleUni 頁測過；真的 CycleUni、Safari、iPhone 主畫面 App 還沒試（失敗時仍可在同一視窗輸入密碼）。
- 正式環境的 CPU 時間與實際用量。

### 已知小問題

- 練習中途關掉分頁，該輪進度不保留。
- 從頭像開帳號頁時網址不變。
- 網頁上可選取的長文字（公告、留言）螢幕報讀軟體讀不到，研判是 Flutter 引擎限制。
- 網頁版開啟無障礙模式（螢幕閱讀器）時，點進輸入框約 0.2 秒內打的字，偶爾只留在瀏覽器的輸入框而沒進到 App：畫面看得到分數「10」，儲存成功，但伺服器收到的是空白（批改視窗約 30 次出現 1 次；間隔 0.5 秒未再出現）。屬 Flutter 引擎的無障礙輸入，尚未修。一般模式 20 次中 14 次正確儲存，6 次因測試程式留下的舊文字超過滿分而被擋下，沒有存錯分數。
- 課表同一時段課程很多時會擠成細條；英文日期格式不完全一致。

## 全功能試用與後端用量（2026-12-24，分支 `feat/trial-fixes`，接在 PR 82 之後，尚未合併）

以學生、教師、助教、管理員身分在本機走完主要流程（中、英文，手機與桌機寬度），找到的問題修正如下。**合併到 `main` 就會部署**；migration 0019 只刪除沒用到的索引，舊版 Worker 與舊版 App 都不受影響。

- **考試**：教師結束考試時，學生畫面上的答案立刻交卷，寬限 5 秒（`EXAM_STOP_GRACE_MS`，§10.4、§22.70）；以前只剩最多 24 秒前的草稿，畫面卻顯示已交卷。結束考試一律先確認。
- **同一瀏覽器開兩個分頁**：課堂連線改用每個分頁自己的代號（`liveClientIdProvider`，§10.8）。以前第二個分頁會踢掉第一個且不重連：考卷會漏收最後寫的字，主控台與投影會停在舊畫面。沒寫過字的考卷頁不會蓋掉另一頁的答案。
- **瀏覽器上一頁**：開新頁的按鈕不再一直轉；表單有未儲存內容時，上一頁、重新整理、關閉分頁都會先問（`BrowserLeaveGuard`）。
- **學生**：課程頁的活動結果、一次選多個作業檔、題目關閉後顯示實際計分的答案、通知直接開到該項目、離開課程。
- **教師**：公布正解與姓名會更新投影、存檔失敗會捲到有問題的欄位、批改視窗按 Esc 會先問、課程設定頁的上課時間不會漏存。
- **點名**：排程點名不再把今天的點名單埋在底下；「點名」頁依開放時間排，尚未開放的列在「排程點名」頁（`GET /courses/{cid}/attendance?view=`）。
- **即時**：點圖、數值、排序題也能公布正確答案；補考時主控台倒數到補考結束。
- **後台**：使用者頁在手機寬度的欄位名稱不再錯位；自助成為教師標示為「自助核准」；查詢條件被拒絕時不再留著舊結果。
- **網頁版返回**：按瀏覽器的上一頁（含手機瀏覽器的滑動返回）時，下面那頁現在也會接著更新；以前只有 App 內的返回鍵會（`core/routing/finish_pushes.dart`，go_router 本身的缺口）。清單離開超過 1 分鐘，返回時一律重讀。`scripts/e2e/two-devices.mjs` 檢查連線正常、被切斷、看似連著但收不到三種情況。
- **即時主控台與手機遙控**：題目結束後由手機遙控或助教公布正解，教師畫面的正解、勾叉與統計都會同步。投影連上或離開時遙控器立刻知道（以前最久要等 30 秒，期間顯示「沒有偵測到投影畫面」）。
- **後端排程**：學習預警每日工作 176,903 → 3,301 句 SQL；清理工作有積壓時 1,248 → 76。
- **後端讀取**：以 5,000 人、300 門課的測試資料呼叫 238 個 GET，狀態碼全部與之前相同，成功的 144 個共 396 → 241 句，沒有任何一個變多；回應內容也逐一和優化前比對過，只有時間、一次性代碼不同。較慢的頁面：預警統計 537 → 87 ms、留存統計 340–470 → 約 65 ms、學習預警 102 → 69 ms、成績 74 → 44 ms、錯題熱點 67 → 25 ms。
- **後端寫入**（一次請求的句數）：開放題目 14 → 7、快速提問 22 → 10、建立題目集 16 → 3、更新登入 7 → 2、發公告 12 → 5、發作業 10 → 5、建立課程 10 → 4、加入課程 12 → 6、教師加學生 16 → 6、建立點名 11 → 3、批改作業 8 → 2、批改考試一題 11 → 9、學習預警決定 17 → 4。測試裡 215 種成功的寫入，句數中位數合計 1,637 → 986。CycleUni 帳號再次登入 9 → 3 句（教職員第一次從學校登入 15–18 句）；更正答案 24 句、匯入名單 22 句沒有再改，很少發生。做法見 SDD §22.77。
- **App**：回到沒有變動的清單不再重抓；進入課程各分頁、批改、名單頁各少 1–3 個請求。
- **順便修正**：用過期版本修改公告、作業或題目時會被拒絕，但附件或題目仍可能被換掉；現在完全不寫入。

還沒處理：

- 網頁版看不到 emoji、韓文、泰文等字：CSP 擋下 Google 字型。要自己放 Noto 字型檔（需下載，等擁有者同意），不要為此放寬 CSP。
- Neon 建議執行 `ALTER DATABASE unicou SET jit = off`（擁有者在 Neon 主控台操作）。
- 學生加入課程與教師封存同時發生時，「我的課程」清單可能短暫顯示舊狀態。
- 沒試到：相機掃碼、推播、真實 GPS、Safe Exam Browser、真的 CycleUni 登入、實機；到期的複習課、成績更正頁、互評投影畫面、後台核准教師的按鈕（本機 `TEACHER_REVIEW="0"`）、簡報（目前關閉）。
- `TEACHER_REVIEW="0"` 時，被退回的人重新申請會立刻成為教師。
- 補考學生交卷後，「待結時段」仍算到時段結束，期間不能公布成績（`isPending`，`services/exams/windows.ts`）。
- 同一份考卷在兩個分頁都寫了字：先交出的那份算數。
- 私訊只有即時提示，重新載入後不顯示未讀（伺服器不記錄已讀，§9.4.2）。
- 作業批改在英文試走時有一次只存到評語、沒存到分數；之後 10 次都正常，原因未確認（可能是測試工具打字太快）。
- 小問題：重複點名排程的預設結束日超出學期、審查資料包檔名用 UTC 日期、GPS 地圖兩種點同色、點名紀錄頁沒寫是哪一張、成績總表 CSV 的比率寫 1／0 而畫面是百分比、英文介面的撇號佔全形寬度、作業開放時網址不變；`Cannot read properties of undefined (reading 'update')` 在瀏覽器主控台出現過幾次，沒看到影響。

### macOS App 實測（2026-12-24）

以合併後的程式建置 release 版，實際操作過：登入頁、語言切換、示範資料的首頁、課程、題目、課表、設定、點名、統計、開放作答，選單切頁，視窗縮到最小，重開後保留視窗大小；`RunnerTests` 5 項通過。修正：深色模式的對話框遮罩變亮（所有平台）、課程內換頁時新舊兩頁透在一起（iOS、macOS）、Google 圖示過小（所有平台）、選單多出分頁項目、首格之前視窗全黑。

還沒驗證：真的用 CycleUni 登入（入口 `/auth/sso/account/start` 要等 PR 80 上線）、相機、定位、拖曳檔案、投影全螢幕、簽章與公證後的版本。

## 分享、檢舉與多平台（2026-12-23，分支 `feat/sharing-and-platforms`，尚未合併）

**合併到 `main` 就會部署**；含 migration 0018（只加欄位並放寬檢查條件，舊版 Worker 不受影響）。

| 項目 | SDD |
|---|---|
| 分享自己的題目集（連結與 QR code，拿到的人存成副本） | §22.82 |
| 後台檢舉畫面（列表、單筆、標記已處理、關閉題目集的分享連結） | §22.82、`docs/04-admin.md` |
| macOS 與 Windows 桌面 App | §22.83 |
| 摺疊機與平板 | §22.84 |
| 重新整理 `/@username` 時網址、標題、畫面不再跳動；放行 Cloudflare Web Analytics | §22.85 |

已用真實的本機 API 在 Chrome 走過：開啟分享、未登入開連結再登入、存副本、檢舉、後台關閉連結與標記已處理。

**要決定**

1. 監考中的 iOS「分割畫面」改成持續 1 秒才記錄（摺疊 iPhone Duo 的瞬間會被誤認）；不到 1 秒的不再記錄。
2. 後台只能關閉題目集的分享連結，不能刪除題目集、留言或提問；擁有者可以再次開啟分享。
3. 隱私權政策與 Play 資料安全表單要補上 Cloudflare Web Analytics（會收到頁面路徑，包含 `/@username`）。

**部署時**

- 桌面 App 登入用的 redirect URI `https://unicou.app/api/v1/auth/sso/callback` 已登記（UniAuth PR 44，2026-12-24 合併）。
- 部署移除人機驗證的版本之後，可以刪 `unicou` Worker 的 secret `TURNSTILE_SECRET`。**不要刪 Cloudflare 上的 Turnstile widget**：UniAuth 的登入頁用同一個 site key。
- 上線後在 Cloudflare 後台確認 Web Analytics 有資料；不要時把 `CF_WEB_ANALYTICS` 設為 `"0"`。

**還沒驗證**

- iOS、Android 真機上用系統瀏覽器視窗登入 CycleUni 帳號，以及 iOS 開啟登入頁時的通行密鑰視窗（需要正式站的端點與簽章）。
- iPad：沒有在模擬器上完整測試（未取得模擬器使用權），只有自動化版面測試涵蓋它的尺寸。
- Android 的分割畫面與自由視窗；摺疊機上的監考；課堂作答頁在半開時不會避開摺痕。
- Pixel Fold 模擬器曾在 Google Play 服務更新後被系統關閉 App 一次，未再重現。
- Windows App 只在 CI 編譯，沒有在實機執行過。macOS 需要人操作的項目、簽章、公證與上架見 `docs/runbook-launch.md` §13。
- iOS 的書寫工具在考試時關不掉（Flutter 沒有設定）；聽寫、翻譯等系統服務也一樣。正式考試請用 SEB。

## MCP server（2026-12-24 合併）

讓學生、教師、管理員用自己的 AI 工具（Claude、VS Code…）連接 UniCou，每個人都用同一個網址 `https://unicou.app/mcp`。程式在 `mcp-server/`，由 Worker `unicou` 載入並一起部署，API 端在 `api/src/mcp/`。設計 `docs/11-mcp-server.md`，部署步驟 `docs/runbook-launch.md` §12，使用說明在 UniCou-About PR #9，等 MCP 上線後再合併。

- PR 81 已於 2026-12-24 合併：由 `unicou` 直接提供，全部在 `unicou.app/mcp` 底下，沒有另外的 Worker 或子網域。
- 登入後回來的網址改成全站共用的 `/auth/callback`（PR 83，SDD §22.39），UniAuth 已登記（PR 43）。之後要做：舊版網頁不再使用時，從 UniAuth 的 `CLIENT_REDIRECT_URIS` 移除 `/login`、`/admin/login/`、`/mcp/callback`，並刪掉 `account_center_web.dart` 的 `_old…` 與 `admin/src/lib/accountCenter.ts` 裡對舊網址的處理。

尚未完成或未驗證：

- 正式環境的 `unicou.app/mcp`：本機測過，部署後照 runbook §12 第 3 步再確認
- 真實的 CycleUni 登入（端對端測試用假的 UniAuth）、真實的 AI 工具完整連接一次、Workers Free 的 CPU 時間
- Workers Free 的每日請求額度與上課共用，單一使用者的迴圈就可能用完（docs/11 §6）；大量開放前要決定是否升級方案
- 沒有「逐一中斷連線」的畫面；目前只能「登出所有裝置」
- 隱私權聲明沒有提到教師可以把學生資料送到自己的 AI 工具，要由負責人決定是否增列
- 管理員用 MCP 搜尋使用者時一律不回 Email（後台要另外按顯示，每次都記稽核，SDD §22.76）
- 含管理權限的 MCP 連線在 `ADMIN_PASSKEY_REQUIRED="1"` 時只收通行密鑰，比後台嚴格（後台也收 Google、Apple、學校登入）；要不要放寬由負責人決定

## App 的通行密鑰登入（2026-12-23）

- UniCou 分支 `feat/app-passkey-sign-in`；UniAuth 分支 `feat/unicou-app-passkeys`（**先部署**）。做法見 SDD §22.39「App 的通行密鑰登入」。
- **iOS 打包前**：Apple Developer 的 App ID 要開 Associated Domains，否則簽章失敗。
- **Android 還不會出現通行密鑰**：缺 Play 的應用程式簽署金鑰 SHA-256 指紋，要填到 UniAuth 兩處（UniAuth `docs/04-deployment.md` §10.2）。
- 未做：在 App 內新增通行密鑰（仍到帳號中心新增）；用通行密鑰「再次確認身分」。
- 要實機確認：iOS 的鍵盤建議、Android 的系統視窗（`app/README.md`「上傳後要在實機確認」）。

## 帳號修正與 FedCM（2026-12-22，已合併並部署）

- **合併到 `main` 就會由 Workers Builds 自動部署，UniAuth 還會先跑遷移**，所以下面「部署前」的事要在合併前做完，而且先合併 UniAuth。
- UniCou 分支 `fix/account-names-and-deletion`；UniAuth 分支 `feat/account-center-names`。**UniAuth 先部署**，UniCou 靠它的 `deletion` 欄位與 FedCM 端點。
- 內容：Apple 的姓與名分開傳；在 UniAuth 刪除帳號時 UniCou 一定同步刪除（事件遺失時由下次 refresh 補做，SDD §22.39）；登入頁用瀏覽器視窗顯示 CycleUni 登入狀態（SDD §22.39、UniAuth `docs/02-rpc-api.md` §4.5）。
- UniAuth 的第 5 個 migration（顯示名稱改由姓與名組成）會用姓與名覆寫舊的顯示名稱，不留備份：部署前先在 Neon 建還原點。
- UniAuth 的第 6 個 migration 只加使用者清單的索引。
- **部署前**：正式環境的管理員帳號要先綁 Google、Apple 或學校帳號，或建立通行密鑰。只有密碼的管理員部署後進不了 UniAuth 後台。UniCou 後台要 `ADMIN_PASSKEY_REQUIRED` 設為 `"1"` 才會擋密碼，目前是 `"0"`。
- UniAuth 的登入頁、帳號設定頁與後台重新設計過（UniAuth `docs/05-web-design.md`）；平台管理員能看到所有使用者。
- 部署後要實機確認：Google／Apple／學校／通行密鑰登入，含後台「再次確認身分」的彈出視窗、UniAuth 登入頁上 Google 的 FedCM 按鈕（本機網域不在 Google 允許清單，沒辦法測）、`curl https://cycleuni.com/.well-known/web-identity`。
- 未做：UniBooks 的 `SessionCheck` 型別還沒有 `deletion`（選填，不影響功能，但 UniAuth 的 `check:contract` 會回報）；UniBooks 也只收到 Apple 的全名。
- 已知限制：刪除事件遺失、而那個人在 UniCou 又沒有任何還有效的登入時，要手動處理。

## 該看哪些文件

| 要知道什麼 | 文件 |
|---|---|
| 全部功能項目、驗收條件（P0／P1／P2） | `docs/06-feature-todo-and-innovation-plan.md` |
| 開發順序與已完成清單 | `docs/development-order.md` |
| P0 各項任務細節（T0–T12） | `docs/07-agent-task-specs-p0.md` |
| 即時互動新功能任務細節（L1–L5） | `docs/08-agent-task-specs-live.md` |
| 系統設計；2026-12-22 這批在 §22.71–§22.79，分享與多平台在 §22.82–§22.85，移除人機驗證與密碼登入在 §22.86 | `docs/02-SDD.md` |
| SEB（考試鎖定） | `docs/05-seb-api.md` |
| 上線步驟（§10 是切換到 UniAuth） | `docs/runbook-launch.md` |
| 用量、額度、何時升級付費 | `docs/database.md`「成本與免費方案」 |
| 個資與資安（給老師與學校看的依據、待辦） | `docs/security-privacy.md` |
| 瀏覽器自動化測試怎麼跑 | `scripts/e2e/README.md` |
| UniAuth RPC 契約 | UniAuth repo `docs/02-rpc-api.md` |

`docs/06`～`08` 由另一個工具（Muse）撰寫與修改，它常改到舊版本；合併它的修改時用三方合併，不要直接覆蓋。06 裡的「狀態」欄沒有同步本分支進度，以 `docs/development-order.md` 和本檔為準。

> 以下是 2026-12-11 的清單，之後沒有逐項更新；做之前先對照 `docs/development-order.md` 與程式碼。

## 尚未開始

| 項目 | 內容 | 參考 |
|---|---|---|
| P1-23、P2-10 | 方案權益與用量（不含金流） | 06 |
| P1-30～P1-34 | 即時互動 L1–L5（排序題、概念地圖、關題決策卡、兩階段共識題、異質配對） | 06、08 |
| P1-24～P1-29 | 更正沙盒、教學證據包、回饋先行、入場門票、早期預警、先解後講 | 06 |
| P2-19、P2-21、P2-3、P2-8 | 知識點地圖、學習護照、朗讀與字級、研究匿名匯出 | 06 |
| P2-15、P2-13 | 小組時段投票、好友共同空堂 | 06 |
| P2-16、P2-22、P2-2、P2-1 | 訪客加入、活動版、校內共編題庫、影片內嵌題 | 06 |
| P2-12 | SDD §22.9 小項 | 06 |
| P2-24～P2-30 | 前面幾項的延伸（多數有前置條件） | 06 |

**已完成項目裡缺的部分**：P1-24 的版本快照、學生證據包、結構化申訴；P1-3 用真實 Moodle 匯出檔驗收（填空題的標準答案也不會匯入）；P1-11 學生端投影片頁面預覽；P1-12 匯入 Zuvio 題庫時的健檢；P1-18／P1-10 用真實學校範本驗收。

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

## 等專案擁有者決定（12-11 之前）

1. 錯題複習的每日提醒目前預設關閉，要不要改成預設開啟？
2. 舊帳號的課表可見性要不要也改成只有自己看得到？
3. 要不要做「作答中草稿存伺服器、時間到自動收卷」，讓斷網超時的學生也能計分？
4. 刪除課程／活動目前只是隱藏，要不要有實體刪除與整校匯出？
5. 刪帳號後同意紀錄是否保留（目前保留）。
6. Clarity 現在幾乎錄不到畫面，要不要移除。
7. 課程關閉「學生可看紀錄」時，個資下載也不含該課出席，是否維持。
8. 考試倒數的日期目前靠學生自己輸入；要不要讓學生看到老師排程的考試時間並自動帶入。
9. 分群批改放在考試批改頁（草稿，老師按儲存才生效）；規格原本寫「首版只用在非正式作業」，但目前只有考試能替簡答題打分。要保留嗎？
10. 決策卡的做法與規格不同：老師按「收答，看建議」後停止收件但不結束題目（否則沒辦法再開第二輪討論）。可以嗎？

已決定：簽到 QR 保留掃碼直接簽到，點名碼改為每 15 秒輪換（最多 30 秒有效）。

## 還沒實機驗證

SEB（要用真的 Safe Exam Browser 考一次含圖片的考卷）、原生 App 的學校登入、兩輪投票、離線補交的實際斷網、投影遙控／QR／PDF 上傳、後台對真實 UniAuth 的登入。

## 上線前設定

1. 先部署 UniAuth，再套 UniCou 的 D1 migrations，再部署 Worker 與 App（一起更新）。
2. `api/wrangler.jsonc`：`SITE_ORIGIN`、`PRIVACY_URL`、`TERMS_URL`、`ABOUT_BASE`（缺任一部署會中止）、`SUPPORT_EMAIL`、`PRICING_NOTE`、`ACCOUNT_CENTER_URL`、`JOIN_STUDENT_NO_MIN_APP_VERSION`；要開投影片功能設 `SLIDES_ENABLED="1"`、決策卡設 `DECISION_CARD_ENABLED="1"`。
3. UniAuth client `unicou` 的 redirect URI：`https://<站台>/auth/callback`（App、後台、MCP 共用）、`https://<站台>/api/v1/auth/sso/callback`。
4. 各校 SSO 回呼網址改登記 `https://cycleuni.com/account/api/sso/callback`，欄位對應要含身分別與學號。
5. 第一次切換先設 `ADMIN_PASSKEY_REQUIRED="0"`（runbook §10）。設成 `"1"` 後後台不接受只用密碼的登入，通行密鑰、Google、Apple、學校帳號都可以（目前是 `"0"`，密碼仍可登入）。

## 做事規則

- commit 不加 `Co-Authored-By`。
- 回覆用繁體中文。
- 同時最多三個子代理，各自獨立 worktree。
- 專案本身不呼叫任何 AI API；作業系統內建的功能（含 Apple Intelligence）可以支援，考試作答時關閉。帳號身分功能放在 UniAuth。不改 UniCou-App、UniCou-Admin、UniBooks。
- 合併後在乾淨的 worktree 跑 CI 同樣的檢查（本機 `.dev.vars` 會掩蓋問題）。
- 推送、部署前先問。
