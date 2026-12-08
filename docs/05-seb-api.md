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
| `PUT /activities/{aid}/seb/settings` | 教師 | `mode`、`verify`、`bek[]`、`options`（見 §5） |
| `PUT /activities/{aid}/seb/template` | 教師 | `{ file: <base64 的 .seb>, password? }` |
| `DELETE /activities/{aid}/seb/template` | 教師 | 移除範本 |
| `GET /activities/{aid}/seb/config` | 課程成員 | 下載 `.seb`（`application/seb`） |
| `POST /activities/{aid}/seb/launch` | 學生 | `{ launch_url: sebs://…, download_url, expires_in }` |
| `GET /seb/config/{token}` | 公開（權杖） | 用權杖下載 `.seb`，供 SEB 開啟 `sebs://` 時使用 |
| `GET /activities/{aid}/seb/status` | 課程成員 | 這個請求是否滿足 SEB |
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
- **網頁版在 SEB 內**：對 `/activities/*` 的每個請求，先呼叫 `SafeExamBrowser.security.updateKeys`（若有），再把 `configKey`、`browserExamKey` 與目前頁面網址放進 `X-UniCou-Seb-*` 標頭。
