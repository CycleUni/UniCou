# Safe Exam Browser（SEB）支援 — 後端規格

UniCou 以 [Safe Exam Browser](https://safeexambrowser.org) 作為考試鎖定瀏覽器，取代原本自建的 Proctor。本文件是後端行為的規格；實作在 `api/src/services/seb/`、`api/src/routes/seb.ts`，migration 為 `0110_seb.sql`。

## 1. 範圍

| 項目 | 狀態 |
| --- | --- |
| 每份活動（通常是考試）的 SEB 設定：關閉／只記錄／必須 | 完成 |
| 驗證請求：Config Key（CK）、Browser Exam Key（BEK）、兩者皆要或任一 | 完成 |
| 伺服器產生 `.seb` 設定檔（可加上傳的範本與選項）並自行算出 CK | 完成 |
| 上傳 SEB Config Tool 匯出的 `.seb` 當範本（未加密、密碼加密） | 完成 |
| `sebs://` 啟動連結（一次性、10 分鐘內有效的下載權杖） | 完成 |
| Windows「Take a Test」：啟動連結、由網頁回報的環境檢查（見 §8，**無法在伺服器端驗證**） | 完成 |
| 學生豁免（補考、無法安裝 SEB） | 完成 |
| 被擋下的嘗試記錄、老師查看 | 完成 |
| Flutter 介面：老師的設定頁（`app/lib/features/seb/seb_settings_page.dart`）、學生的「用 SEB 開啟」畫面（`seb_gate.dart`）、網頁版從 SEB 的 JavaScript API 送出金鑰（`core/network/seb_headers_web.dart`） | 完成 |
| 輸出加密的 `.seb`、憑證加密（pkhs/phsk） | 不做 |
| SEB Server（監考伺服器）整合 | 不做 |

## 2. 驗證模型

SEB 在請求上帶兩種雜湊，皆為 `SHA256( 請求網址（去掉 # 之後） + 金鑰的十六進位字串 )` 的小寫十六進位：

- `X-SafeExamBrowser-ConfigKeyHash`：金鑰為 Config Key。
- `X-SafeExamBrowser-RequestHash`：金鑰為 Browser Exam Key。

兩條取得途徑，伺服器都接受：

1. **標頭**：傳統 WebView（Windows 與舊版）會在每個 HTTP 請求自動加上；網址即請求網址。
2. **JavaScript API**：macOS／iOS 的 WKWebView 不送標頭，只提供 `SafeExamBrowser.security.configKey` 與 `.browserExamKey`（已用「頁面網址」雜湊）。網頁版要自己讀出並放進 `X-UniCou-Seb-Config-Key`、`X-UniCou-Seb-Browser-Key`，同時以 `X-UniCou-Seb-Page` 帶上頁面網址。伺服器要求該網址與請求同源，再照上式驗證。

### 2.1 Config Key

由伺服器產生的設定檔算出（演算法見 SEB 官方文件「Config Key」）：

- 移除頂層 `originatorVersion`；移除空的 dict；
- 所有 dict 的鍵依字串順序遞迴排序；
- 輸出 JSON 無空白、不跳脫字元；`<data>` 轉 Base64、`<date>` 轉 ISO 8601、`<real>` 以最短十進位表示；
- 取 UTF-8 的 SHA256，小寫十六進位。

SEB 用戶端只雜湊檔案中實際出現的鍵，所以伺服器只要把「產生的檔案」照此雜湊，就會和 SEB 算出的一致；老師不必貼 CK。啟動網址含網站網域，所以 CK 以「目前請求的 origin」計算（算出的結果依 origin 與設定版本快取）。

### 2.2 Browser Exam Key

BEK 隨 SEB 的建置版本與設定而變，伺服器算不出來；老師從 SEB Config Tool 複製貼上，可貼多個（Windows、macOS、不同版本各一）。

### 2.3 驗證規則

`verify` 設定：`config_key`（預設）｜`browser_exam_key`｜`either`｜`both`。`browser_exam_key`／`either`／`both` 需要至少一個 BEK。

### 2.4 限制（要老實說）

雜湊對同一網址是固定值：從 SEB 取得過一次的人可以在一般瀏覽器重放。這是 SEB 的模型（Moodle 等亦同）。它能擋的是「學生在普通瀏覽器開考試」，擋不了惡意改造 SEB 或截取流量的人。要更高保證，需搭配場地（機房網路限制、監考）。

## 3. 保護範圍

只擋「學生」角色；老師、助教預覽不受限。受保護的路由（`mode` 為 `required` 時）：

- `GET /activities/{aid}`（題目內容）
- `POST /activities/{aid}/responses`
- `POST /activities/{aid}/submission`
- `GET /activities/{aid}/my-response`

不通過回 **403**，`error.code` 為 `common.errForbidden`，`extra.reason` 為 `seb.required`（完全沒帶 SEB 金鑰）或 `seb.invalid`（金鑰不符）。`mode` 為 `record` 時放行，只記錄。即時（WebSocket）活動不在保護範圍內。

## 4. 端點（皆在 `/api/v1` 下）

| 方法與路徑 | 對象 | 說明 |
| --- | --- | --- |
| `GET /activities/{aid}/seb/settings` | 教師 | 設定、衍生的 CK、啟動網址、範本摘要、豁免名單（含姓名） |
| `PUT /activities/{aid}/seb/settings` | 教師 | `mode`、`verify`、`bek[]`、`options`（見 §5）、`take_a_test`（見 §8） |
| `PUT /activities/{aid}/seb/template` | 教師 | `{ file: <base64 的 .seb>, password? }` |
| `DELETE /activities/{aid}/seb/template` | 教師 | 移除範本 |
| `GET /activities/{aid}/seb/config` | 課程成員 | 下載 `.seb`（`application/seb`） |
| `POST /activities/{aid}/seb/launch` | 學生 | `{ launch_url: sebs://…, download_url, expires_in }` |
| `GET /seb/config/{token}` | 公開（權杖） | 用權杖下載 `.seb`，供 SEB 開啟 `sebs://` 時使用 |
| `POST /activities/{aid}/take-a-test/launch` | 學生 | `{ launch_url: ms-edu-secureassessment:… }` |
| `POST /activities/{aid}/seb/browser-events` | 學生 | 考試頁回報瀏覽器行為（`{ kind }`），回 `{ recorded }`；只在教師開啟該項時記錄 |
| `GET /activities/{aid}/seb/status` | 課程成員 | 這個請求是否滿足設定，以及有哪些方式（`methods.seb`、`methods.take_a_test`） |
| `GET /activities/{aid}/seb/events` | 教師 | 被擋下的嘗試（新到舊，游標分頁，含姓名） |
| `PUT /activities/{aid}/seb/exempt/{uid}` | 教師 | `{ exempt: boolean }` |

## 5. 設定檔選項

產生的設定檔固定包含：`startURL`（考試頁）、`quitURL`、`sendBrowserExamKey=true`、網址過濾（允許本站網域與 `options.allowed_hosts`）。選項（全為選填，未設定就不寫入，沿用範本或 SEB 預設）：

`quit_password`（只寫入、以 SHA256 存成 `hashedQuitPassword`）、`allow_quit`、`allowed_hosts[]`（例如單一登入的 `accounts.google.com`）、`allow_spellcheck`、`allow_back_forward`、`allow_reload`、`show_taskbar`、`audio_control`、`view_mode`（`window`｜`fullscreen`）、`clear_cookies`、`use_template_as_is`。

SEB 啟動時 Cookie 是空的，學生要在 SEB 內再登入一次。

## 6. 錯誤

不新增錯誤碼：使用 `common.*` 加 `extra.reason`（`seb.required`、`seb.invalid`、`seb.off`、`seb.exempt`、`seb.template`、`seb.password`、`seb.unsupported`、`seb.needKey`）。

## 7. 前端

- **老師**：考試編輯頁與考試主控台各有「SEB 設定」按鈕，進入 `/courses/{cid}/activities/{aid}/seb`：使用與否（不使用／只記錄／必須）、驗證方式與瀏覽器考試金鑰、各項 SEB 功能（每項三態：預設／開／關，「預設」表示不寫入、沿用範本或 SEB 預設）、允許的其他網站、結束密碼、範本上傳（含密碼加密的檔案）、下載 `.seb`、豁免名單、被擋下的紀錄。
- **學生**：考試頁在需要 SEB 且本次請求不是來自 SEB 時，改顯示「用 SEB 開啟」（`seb://` 連結）、下載設定檔、下載 SEB、重新檢查。檢查失敗不會擋住頁面，因為伺服器自己會拒絕內容。
- **依裝置顯示方式**：學生的「需要考場安全環境」畫面只列出這台裝置能用的方式：SEB 限 Windows、macOS、iOS（含 iOS App 轉開 SEB），Take a Test 限 Windows 瀏覽器；Android、ChromeOS、Linux 兩者皆不能用，改提示「請改用 Windows 或 Mac 電腦」。
- **老師可選「SEB 或 Take a Test」**：同時把兩者設為 `required`，學生任選其一通過即可；嚴格等級的額外限制只寫入 SEB 設定檔。
- **按需載入**：老師的設定頁、學生的「需要 SEB」畫面與瀏覽器行為監看（`BrowserWatch`）都以 Dart `deferred as` 載入（`shared/widgets/deferred_part.dart`），等待中顯示「正在載入考試防護…」動畫；原生 App 立即完成。`seb_headers_web.dart`（每個 `/activities/*` 請求都會用到，而且很小）維持一般載入。
  - **JS 版**（不支援 WasmGC 的瀏覽器）：真的切成 `main.dart.js_N.part.js`，進入 App 不下載，考試需要時才抓（已實測）。
  - **Wasm 版**（目前多數 Chromium、Firefox、新版 Safari）：程式仍在 `main.dart.wasm` 裡（約占壓縮後 1.7 MB 中的 40 KB），只是用到才初始化，不會另外下載。`flutter build web --enable-wasm-deferred-loading` 可以切成多個 `.wasm` 模組，但實測主檔壓縮後反而多約 86 KB，換來延後約 39 KB，得不償失，所以 `tool/build_web.sh` 沒有開。
- **Live 頁也經過關卡**：學生從「即時」頁看到的考試同樣包在 `SebGate` 裡（之前只有從活動列表進入才有）。
- **網頁版在 SEB 內**：對 `/activities/*` 的每個請求，先呼叫 `SafeExamBrowser.security.updateKeys`（若有），再把 `configKey`、`browserExamKey` 與目前頁面網址放進 `X-UniCou-Seb-*` 標頭。

## 8. Windows Take a Test

Take a Test 是 Windows 的鎖定考試應用程式，用 `ms-edu-secureassessment:<網址>#enforceLockdown` 開啟。它**沒有伺服器能驗證的金鑰或標頭**；網頁只能在裡面呼叫 `SecureBrowser.security.isEnvironmentSecure` 得知環境是否鎖定。因此：

- 網頁版在偵測到全域 `SecureBrowser` 物件時，對 `/activities/*` 的每個請求先呼叫 `isEnvironmentSecure`，把結果放進標頭 `X-UniCou-Tat: secure`（鎖定）或 `insecure`（未鎖定）。
- 伺服器把它當作**用戶端自行回報**：`required` 模式會擋下沒有回報 `secure` 的學生，`record` 模式只記錄。知道這個標頭的學生可以在一般瀏覽器自己送出，所以它是嚇阻與紀錄，**不是鎖**。要真正的伺服器端驗證請用 SEB。
- 同一份考試可同時開 SEB 與 Take a Test：任何一種通過就放行；嚴格度取兩者中較嚴的。豁免名單兩者通用。
- 設定（`take_a_test`）：`mode`（`off`｜`record`｜`required`）、`enforce_lockdown`（預設 true；關閉時是寬鬆模式，下列選項不寫入連結）、`text_suggestions`、`printing`、`screen_capture`（對應連結的 `&enableTextSuggestions`、`&requirePrinting`、`&enableScreenCapture`）。
- 連結：`ms-edu-secureassessment:` + 考試頁網址 + `#enforceLockdown` 與所選選項（以 `&` 相接）。學生在 Take a Test 內要再登入一次。
- 記錄的原因：`tat.required`（沒有回報）、`tat.insecure`（回報未鎖定）。

Microsoft 文件沒有說明的部分：網址的百分比編碼、鎖定期間允許哪些網站（例如單一登入的外部網站）、學生以 Ctrl+Alt+Delete 離開時是否通知網站。Take a Test 與 Windows 11 SE 綁在一起，微軟宣布其支援在 2026 年 10 月結束。

## 9. 一般瀏覽器的行為記錄（標準等級）

不需安裝任何程式。教師在設定中開啟 `browser_checks`（`enabled`，以及 `tab_switch`、`fullscreen`、`clipboard`、`context_menu` 四項）後，考試頁會監看並回報：

- 切換分頁或視窗：Web 的 `visibilitychange` 與視窗 `blur`；App 的生命週期進入 hidden / paused。
- 離開全螢幕（`fullscreenchange`，且 `fullscreenElement` 為空）、複製／剪下／貼上、右鍵選單：僅 Web 有。

回報送到 `POST /activities/{aid}/seb/browser-events`，伺服器寫入 `seb_events`，原因為 `browser.<kind>`、`enforced = 0`，同一學生同一原因 10 秒內只記一筆；豁免名單內的學生不記。`GET /activities/{aid}/seb/status` 回 `browser_checks`，頁面依此決定要監看什麼。

限制：這些回報來自學生自己的瀏覽器，學生可以不送、少送或偽造，所以只是供教師參考的紀錄，不阻擋作答，也不構成證明。複製貼上與右鍵只是記錄，頁面並未阻止；瀏覽器開發者工具、第二台裝置與螢幕分享無法偵測。

### 安全等級（App 的預設組合，伺服器不儲存等級）

| 等級 | 內容 |
|---|---|
| 關閉 | 不限制 |
| 標準 | 只開瀏覽器行為記錄 |
| 完整 | 必須使用 SEB 或 Take a Test，保留瀏覽器行為記錄；SEB 停用拼字檢查，Take a Test 停用文字建議 |
| 嚴格 | 完整之上，SEB 再停用結束、上一頁／下一頁、重新整理，每次啟動清除 Cookie、全螢幕，並記錄離開全螢幕；Take a Test 沒有更多可加的限制，不提供此級 |

應用程式黑名單／白名單：`options.prohibited_processes`、`options.permitted_processes`（各最多 50 個名稱）。產生設定檔時寫入 SEB 的 `prohibitedProcesses`、`permittedProcesses`，並與範本原有的清單合併（同一程式不重複加入）。名稱規則：以 `.exe` 結尾視為 Windows 執行檔（`os` 1，填 `executable`）；形如 `com.example.App` 視為 macOS 程式識別碼（`os` 0，填 `identifier`）；其他視為 macOS 程序名稱（`os` 0，填 `executable`）。黑名單項目 `strongKill` 為真、白名單項目為假。尚未對照真實的 SEB 驗證，這些項目的實際比對行為以 SEB 為準；Take a Test 沒有這類設定。
