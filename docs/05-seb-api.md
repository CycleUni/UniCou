# Safe Exam Browser（SEB）支援 — 後端規格

UniCou 以 [Safe Exam Browser](https://safeexambrowser.org) 作為考試鎖定瀏覽器，取代原本自建的 Proctor。本文件是後端行為的規格；實作在 `api/src/services/seb/`、`api/src/routes/seb.ts`，migration 為 `0001_init.sql`。

**定位**：SEB 與 Take a Test 是「提高作弊成本、留下紀錄」，不是保證。金鑰是用戶端自己算的固定值，有能力的學生可以偽造（§2.4）；真正的保證只能靠現場監考、教室網路與監考密碼（§5.2）。給老師的說明文字照這個口徑寫。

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
| 免重新登入的一次性代碼換成**考試專用 session**（只能用於該場考試、考完即失效）；`both` 模式改用短碼登入（§4.1–§4.3） | 完成 |
| 題目的其他讀取途徑（即時頁、題目圖片、公開作答）同樣要求 SEB（§3） | 完成 |
| 被擋下的嘗試記錄、老師查看 | 完成 |
| 每位學生自己的金鑰（§2.5）、HEAD 與 Take a Test 只記錄的修正、首次通過方式與可疑 User-Agent 紀錄、status 的失敗額度（§2.6） | 完成 |
| 短效 nonce（`strict_nonce`，§2.7，無狀態、不寫資料庫）、教室網路 IP 限制（`ip_allow`，§2.8）：每場考試選用，預設關閉（理由見 §2.10） | 完成，**需用真的 SEB 確認**（§2.9） |
| Flutter 介面：老師的設定頁（`app/lib/features/seb/seb_settings_page.dart`）、學生的「用 SEB 開啟」畫面（`seb_gate.dart`）、網頁版從 SEB 的 JavaScript API 送出金鑰（`core/network/seb_headers_web.dart`） | 完成 |
| 輸出密碼加密的 `.seb`（每場考試選用的監考密碼，§5.2） | 完成 |
| App 在 SEB 內只停在考試頁（開書考可另看課程公告，§7.1） | 完成 |
| 收窄設定檔的網址白名單（每場考試選用，§5.3） | 完成，**未在實機 SEB 驗證** |
| 憑證加密（pkhs/phsk） | 不做 |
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
- 所有 dict 的鍵遞迴排序，順序同 SEB 的 `StringComparer.InvariantCulture`：先不分大小寫比字母，只差大小寫時小寫在前（不是字元碼順序）；
- 輸出 JSON 無空白、不跳脫字元；`<data>` 轉 Base64、`<date>` 轉 ISO 8601、`<real>` 以最短十進位表示；
- 取 UTF-8 的 SHA256，小寫十六進位。

SEB 用戶端只雜湊檔案中實際出現的鍵，所以伺服器只要把「產生的檔案」照此雜湊，就會和 SEB 算出的一致；老師不必貼 CK。啟動網址含網站網域，所以 CK 以「目前請求的 origin」計算（算出的結果依 origin 與設定版本快取）。

### 2.2 Browser Exam Key

BEK 隨 SEB 的建置版本與設定而變，伺服器算不出來；老師從 SEB Config Tool 複製貼上，可貼多個（Windows、macOS、不同版本各一）。

### 2.3 驗證規則

`verify` 設定：`config_key`（預設）｜`browser_exam_key`｜`either`｜`both`。`browser_exam_key`／`either`／`both` 需要至少一個 BEK。

### 2.4 限制（要老實說）

SEB 是**提高作弊成本、留下紀錄**，不是保證。Config Key 與 Browser Exam Key 都是用戶端自己算的固定值，沒有挑戰或認證；SEB 也是開源的。雜湊對同一網址是固定值：從 SEB 取得過一次的人可以在一般瀏覽器重放（`strict_nonce` 擋重放，§2.7）。學生拿得到自己的設定檔，就算得出自己的 Config Key。它能擋的是「學生在普通瀏覽器開考試」，擋不了惡意改造 SEB、自己算雜湊或截取流量的人，也管不到第二台裝置。要更高保證，需搭配場地（教室網路限制 §2.8、監考）。

### 2.5 每位學生自己的金鑰

學生的請求**只接受他自己最近一次啟動所拿到的設定檔的 Config Key**；全班共用的 Config Key 對學生不再有效。

- 每次「用 SEB 開啟」（`POST …/seb/launch`）新增一列 `seb_logins`，設定檔的 `startURL` 帶這一列的一次性登入代碼（§4.1），所以每個檔案、每次啟動的 Config Key 都不同。SEB 下載檔案時伺服器把該檔的 CK、該檔設定內容的指紋（`settings_key`）與下載時間（`fetched_at`）記在那一列（只存 CK，不存設定檔）。
- 閘門只比對這位學生、這份考試、目前設定內容（`settings_key` 等於現在設定的指紋）**最新一列**的 CK。老師按儲存但內容沒變時不寫資料庫，學生已下載的檔案照樣有效；內容改了才作廢舊檔。重新啟動並下載新檔後，舊檔的 CK 失效；別的學生的 CK 不被接受。每個 isolate 快取最新的 CK 最多 30 秒，不符時立即重讀。
- 全班共用的檔案（`GET …/seb/config`）只給教職員預覽、試考；教職員本來就不受閘門限制，`GET …/seb/status` 對教職員以全班 CK 判斷。學生「需要 SEB」畫面的「下載設定檔」改成自己的啟動連結（`download_url`）。
- **各驗證模式的意義**：

| `verify` | 學生的設定檔 | 學生要證明 |
| --- | --- | --- |
| `config_key`（預設） | 自己的（帶登入代碼） | 自己最新一次啟動的 CK |
| `either` | 自己的 | 自己最新的 CK，**或**老師貼上的任一 BEK |
| `browser_exam_key` | 全班共用（BEK 是用固定檔案算的） | 老師貼上的任一 BEK；CK 不檢查 |
| `both` | 全班共用 | 全班 CK **且** BEK |

  BEK 隨設定檔內容而變，老師只能從一個固定檔案取得，所以 BEK 模式的檔案沒辦法每人不同；這兩種模式的強度在 BEK（它也是全班共用、可被重現的值）。`use_template_as_is` 且有範本時，起始頁由範本決定、無法帶代碼，檔案與 CK 也是全班共用。`either` 的 BEK 一樣是全班共用，強度等同 BEK。

### 2.6 閘門的其他規則

- **HEAD 與 GET 相同**：`HEAD /activities/{aid}` 等由 GET 處理器回應，所以一樣經過閘門。
- **只算 `required` 的方式**：SEB 與 Take a Test 任一設為 `required` 時，只有設為 `required` 的方式能讓學生通過；只記錄（`record`）的方式不算。例如 SEB 必須、Take a Test 只記錄時，`X-UniCou-Tat: secure` 不能代替 SEB。`status` 的 `methods` 也只列算數的方式。
- **首次通過方式**：學生第一次通過時在 `seb_events` 寫一筆 `reason = pass.<方式>`（`config_key`、`browser_exam_key`、`both`、`take_a_test`），`enforced = 0`。這一列的 id 固定（由 `pass:<活動>:<學生>` 的雜湊做成 UUID 格式，因為紀錄列表的游標只收 UUID），以 `INSERT OR IGNORE` 寫入，每個 isolate 記得已寫過，所以之後的請求不再寫、也不再查；教師在設定頁的紀錄列表看得到每位學生用什麼方式進來。
- **可疑 User-Agent**：金鑰通過、但 `User-Agent` 沒有 SEB 標記（`SEB` 或 `SafeExamBrowser`）時，記一筆 `seb.userAgent`（`enforced = 0`，id 同樣由 `ua:<活動>:<學生>` 的雜湊固定，每位學生每份考試最多一筆），不擋。SEB 預設在 User-Agent 後加上 `SEB/<版本>`；教師改過 User-Agent 設定或學生偽造標頭時這個提示不準。
- **status 不是免費的驗證器**：`GET …/seb/status` 對學生和受保護請求走同一個判斷（同樣的金鑰、IP 範圍），失敗一樣寫進 `seb_events`，並共用失敗額度：每位學生每份考試 10 分鐘內 30 次「帶了 SEB 金鑰但不對」（`seb.invalid`、`seb.nonce`，`POLICY.SEB_CHECK_FAIL_LIMIT`），超過後兩者都回 429。
  - **先判斷、後扣額度**：金鑰正確的請求一律放行，不查也不寫額度（沒有 Durable Object 呼叫），所以額度用完的學生重新啟動、拿到正確的檔案後立刻能進。
  - **只有 `required` 才計**：`record` 模式只記錄，不計額度、**永遠不回 429**（與 §3 一致）。完全沒帶 SEB 金鑰的請求（一般瀏覽器）、`seb.required`、`seb.network` 不計。
  - status 不要求 nonce，回 `reason`（失敗原因）與 `strict_nonce`；`strict_nonce` 考試的 status 回應也帶目前的 nonce（§2.7）。

### 2.7 短效 nonce（`strict_nonce`，選用，預設關）

固定的雜湊標頭可以整場考試重放（例如用改標頭的瀏覽器擴充套件）。開啟後，學生每個受保護請求（§3 的活動路由與圖片 download-url）都要在 SEB 雜湊涵蓋的網址裡帶一個**最近的 nonce**：

1. **無狀態**：nonce 是 `n1.<時段（36 進位）>.<HMAC>`，HMAC 為 `HMAC(SECRET_KEY 衍生金鑰, 活動 | 學生 | 30 秒時段)` 的前 18 個位元組（base64url，`services/seb/nonce.ts`）。伺服器接受目前與前一個時段，所以一個 nonce 約 30～60 秒內有效。**不建表、不寫資料庫、沒有取 nonce 的端點。**
2. **怎麼拿到**：學生的受保護請求的回應（包括 403 拒絕）與 `GET …/seb/status` 都帶回應標頭 `X-UniCou-Seb-Nonce: <目前的 nonce>`（CORS 已公開這個標頭）。App 記下每份考試最新的值，下一個請求直接帶上，不必另外呼叫。
3. nonce 必須放在 **SEB 雜湊涵蓋的網址**裡，查詢參數 `seb_nonce`：
   - SEB 自己的標頭（`X-SafeExamBrowser-*`）：雜湊的是「請求網址（去掉 # 之後）」，所以 App 把 `?seb_nonce=…` 加在 API 請求網址上。
   - JavaScript API（macOS／iOS）：`SafeExamBrowser.security.configKey`／`browserExamKey` 是用「頁面網址」雜湊的，所以 App 在讀金鑰前用 `history.replaceState` 暫時把 `?seb_nonce=…` 加到頁面網址、呼叫 `updateKeys`、讀出金鑰與 `location.href`（放進 `X-UniCou-Seb-Page`），再把網址改回來；同時間只做一個。
4. 伺服器在金鑰驗證通過後，從**比對成功的那個網址**取出 `seb_nonce` 檢查（`both` 模式兩個網址的 nonce 要相同）。沒有、過期或別人的 → `seb.nonce`（`required` 擋 403，`record` 只記錄）。只出現在網址、卻不在雜湊涵蓋範圍的 nonce 不算。
5. 學生閒置超過約 60 秒後，手上的 nonce 已過期：第一個請求被 `seb.nonce` 擋下，但拒絕的回應帶著新的 nonce，App 用它自動重送一次。過期但確實是這位學生這份考試的 nonce（時段在 nonce 裡，HMAC 對得上）**不寫 `seb_events`、不扣失敗額度**：閒置的學生看起來就是這樣，記下來只是雜訊。沒有、偽造或別人的 nonce 照常記錄並扣額度（§2.6）。

**成本**：每個請求多一次 HMAC（同一 isolate 內金鑰已衍生），沒有資料庫或 Durable Object 讀寫；閒置約 60 秒後的第一個請求多一次重送（一個付費請求）。

**取捨**：nonce 不是一次性的。約 60 秒內，同一個 nonce（以及抄下來的整組標頭）可以重用；超過就失效。nonce 綁學生與考試，別人的不能用。Take a Test 沒有雜湊可以綁，通過 Take a Test 的請求不要求 nonce（設定頁在 Take a Test 算數時把這個選項關掉並說明）。nonce 擋的是固定與長時間重送的標頭；知道自己 Config Key 的學生仍可以替每個新網址自己算雜湊，伺服器擋不了。

### 2.8 教室網路限制（`ip_allow`，選用，預設關）

教師填入 CIDR 範圍（IPv4、IPv6，最多 50 個；schema 驗證格式，存成小寫）。學生的受保護請求（含圖片 download-url，以及 status 的判斷）來源 IP（Cloudflare 的 `CF-Connecting-IP`）不在範圍內 → `seb.network`（`required` 擋 403，`record` 只記錄）。沒有這個標頭視為範圍外。IPv4 對映的 IPv6（`::ffff:a.b.c.d`）視為該 IPv4。**IP 只在請求當下比對，不儲存、不記錄**；事件只寫「不在範圍內」。教職員與豁免學生不受限。學生的「需要 SEB」畫面在 `status.reason = seb.network` 時說明要連上教室網路。

### 2.9 需要用真的 SEB 確認

伺服器與 App 的單元測試只模擬 SEB 的雜湊。正式使用前要用真的 SEB（Windows、macOS、iOS 各一）確認：

- Windows SEB 的 `X-SafeExamBrowser-*` 標頭是否也加在 App 的 XHR 請求上，且雜湊的網址包含查詢字串（`?seb_nonce=…`）。
- macOS／iOS：`history.replaceState` 改了頁面網址後，`updateKeys` 與 `configKey`／`browserExamKey` 是否照新網址重算；改網址是否觸發 SEB 的網址過濾或重新載入。
- 各平台 SEB 的 User-Agent 是否含 `SEB`（§2.6 的可疑紀錄）。
- 每位學生不同的 `startURL` 在各平台算出的 Config Key 與伺服器一致（原本 §4.1 已採用，仍建議一併確認）。

伺服器擋不到的另外幾件事：

- **已簽章的圖片網址**：`GET /files/{fid}?t=…` 是 5 分鐘內有效的持有者連結，圖片載入不帶 SEB 金鑰，所以只在發放網址時檢查。在 SEB 裡取得的網址，5 分鐘內在別處打得開（帶著另一位使用者的登入憑證則會被拒）。
- **已經送出的內容收不回來**：考試開放後才打開 SEB 要求時，學生裝置上已經收到的題目還在。請在開放考試前設定好。
- **考試結束後的圖片**：圖片檢查只在考試進行中（含補考開放中）。結束後，知道檔案 id 的課程學生可以下載；題目頁（`GET /activities/{aid}`）仍然要求 SEB。
- **標題**：活動標題在清單、首頁與即時頁一律看得到。建立時沒有填標題的活動，標題是第一題題目的前 50 個字，所以考試請自己命名。

### 2.10 各項保護的預設與成本

預設開或關只看三件事：會不會多寫資料庫或 Durable Object、會不會多付費請求、會不會讓某個支援的平台用不了。

| 保護 | 預設 | 理由與成本 |
| --- | --- | --- |
| 每位學生自己的金鑰（§2.5）、考試專用 session（§4.2）、失敗額度（§2.6）、首次通過與可疑 User-Agent 紀錄（§2.6） | 一律開，不是選項 | 每位學生每份考試最多兩筆固定 id 的紀錄；正確的請求不碰額度 |
| `verify`（§2.5） | `config_key` | BEK 要老師從固定檔案貼上，且隨 SEB 版本與平台不同；`both`／`browser_exam_key` 的檔案不能帶登入代碼，學生要改輸入短碼 |
| `strict_nonce`（§2.7） | 關 | 閒置約 60 秒後的第一個請求要多一次重送（每位學生每次閒置一個付費請求）；Take a Test 帶不了；macOS／iOS 的 JavaScript API 做法還沒在實機確認（§2.9） |
| `ip_allow`（§2.8） | 空（不限） | 只有老師知道考場的網路範圍；比對不讀寫資料庫 |
| `proctor_password`（§5.2） | 無 | 要老師訂、由監考人員在現場輸入；有密碼時每個 isolate 多兩次 PBKDF2，不多寫 |
| `narrow_url_filter`（§5.3） | 關 | 不多讀寫、不多請求，但還沒在實機 SEB 走過 §5.3 的檢查清單；走過、都沒被擋之後可改成預設開 |
| `open_book`（§7.1） | 關 | 這是放寬（多開放課程公告），不是保護 |
| 作答監控（`monitor`，§9；考卷的 `settings_json.monitor`） | 關；設定頁選了安全等級就開 | 學生要先看到告知卡；App 把訊號依種類合併 5 分鐘才送（每位學生每 5 分鐘最多 8 則、一個請求，訊號不推播、不寫 Durable Object），離開事件回來時才送一則（SDD §22.28／§22.68） |
| 網頁全螢幕（`monitor.fullscreen`，§9） | 關；嚴格等級開 | 不多讀寫；iPhone 的 Safari 沒有全螢幕，要求了也只是記不到；學生在告知卡按開始時才能進入 |

## 3. 保護範圍

只擋「學生」角色；老師、助教不受限。豁免名單內的學生不需使用 SEB 或 Take a Test，但作答監控、全螢幕、遮住題目與浮水印照常（§9）。「要求 SEB」指 SEB 或 Take a Test 任一設為 `required`。判斷集中在 `api/src/services/seb/access.ts`，下列途徑都用它。

| 途徑 | 要求 SEB 時，非 SEB 的學生 | 檢查時機 |
| --- | --- | --- |
| `GET /activities/{aid}`（題目內容） | 403 | 任何狀態 |
| `POST /activities/{aid}/responses`、`/submission` | 403 | 任何狀態 |
| `GET /activities/{aid}/my-response` | 403 | 任何狀態 |
| `GET`／`PUT /activities/{aid}/draft` | 403 | 任何狀態（儲存草稿也會開卷） |
| `GET /activities/{aid}/exam-entry`（考前確認頁，SDD §22.92） | 可讀：只有考試名稱、題數與學生自己的資料，不含題目 | — |
| `GET /courses/{cid}/live`（即時快照） | 該活動 `items: []`、`seb_locked: true` | 進行中 |
| WebSocket：`activity.opened`、`activity.updated`、`snapshot`、補送的舊事件 | 同上，不含題目、選項、圖片 id 與答案 | 進行中 |
| `POST /uploads/{fid}/download-url`（題目、選項、詳解圖片） | 403 | 使用該檔案的活動進行中 |
| `GET /public/activities/{aid}`（公開作答的訪客） | 403（訪客沒有豁免，也不驗證金鑰） | 任何狀態 |

403 的 `error.code` 為 `common.errForbidden`，`extra.reason` 為 `seb.required`（完全沒帶 SEB 金鑰）、`seb.invalid`（金鑰不符；Take a Test 為 `tat.required`／`tat.insecure`）、`seb.network`（不在教室網路，§2.8）或 `seb.nonce`（缺少、過期或別人的 nonce，§2.7）。`record` 模式一律放行、不計失敗額度、不回 429（§2.6），REST 途徑（含 download-url）留下記錄（每位學生每種原因一分鐘最多一筆）；即時頻道不記錄。

**即時頻道不分是否在 SEB 內，一律不送題目給需要 SEB 的學生。** WebSocket 無法帶 SEB 的標頭，伺服器在連線上分不出來。App 看到 `seb_locked` 就改用 `GET /activities/{aid}` 讀題目（那裡驗證 SEB）；考試頁本來就是這樣讀。豁免學生照常從即時頻道收到題目。CourseLive 在 DO 儲存裡保存「是否要求、誰豁免」的副本，開放活動時載入，教師改設定或豁免名單時更新（`syncSeb`），送訊息時不查 D1；副本不存在或載入失敗時視為要求 SEB。`syncSeb` 讀取失敗時**刪掉舊副本**（不保留可能過時的「不需要」），回錯誤；API 重試一次後回 503 `seb.liveSync`，下一次快照前再重新讀取。

**圖片**：一個檔案被多個進行中的 SEB 活動使用時，請求通過其中任何一個即可（SEB 只有啟動它的那份考試的金鑰）；同一檔案也被不需要 SEB 的活動使用，不會因此放行。沒有任何進行中的 SEB 活動使用的檔案照原本的課程權限。

不含題目內容、因此沒有檢查的途徑：活動清單、`/me/home`、`/courses/{cid}/me/stats`、`/activities/{aid}/stats`（考試進行中學生一律拿不到；只含選項 id 與人數）、`/activities/{aid}/seb/*`。review、responses、匯出、題目健檢、監考畫面限教職員。

## 4. 端點（皆在 `/api/v1` 下）

| 方法與路徑 | 對象 | 說明 |
| --- | --- | --- |
| `GET /activities/{aid}/seb/settings` | 教師、助教 | 設定、衍生的 CK、啟動網址、範本摘要、豁免名單（含姓名）、`monitor` 與 `student_rules`（§9） |
| `PUT /activities/{aid}/seb/settings` | 教師、助教 | 內容與目前相同時不寫資料庫、不記稽核（只重新同步即時頻道）。`mode`、`verify`、`bek[]`、`options`（見 §5）、`take_a_test`（見 §8）、`strict_nonce`（§2.7）、`ip_allow[]`（§2.8）、`monitor`（標準等級＝考卷的作答監控，不帶＝不變，§9）、`quit_password`、`proctor_password`（§5.2；兩者皆為不帶＝不變、`null`＝移除）。即時頻道沒收到新設定時回 503 `seb.liveSync`（§3） |
| `PUT /activities/{aid}/seb/template` | 教師、助教 | `{ file: <base64 的 .seb>, password? }` |
| `DELETE /activities/{aid}/seb/template` | 教師、助教 | 移除範本 |
| `GET /activities/{aid}/seb/config` | 教師、助教 | 下載全班共用的 `.seb`（`application/seb`），供預覽、試考；學生用自己的啟動連結（§2.5） |
| `POST /activities/{aid}/seb/launch` | 學生 | `{ launch_url: sebs://…, download_url, expires_in }` |
| `GET /seb/config/{token}` | 公開（權杖） | 用權杖下載 `.seb`，供 SEB 開啟 `sebs://` 時使用 |
| `POST /seb/login` | 公開（一次性代碼） | `{ code, client }` → 與一般登入相同格式的回應（web 設 Cookie，native 回權杖），但換到的是**考試專用 session**（§4.2）；見 §4.1 |
| `POST /activities/{aid}/seb/short-code` | 學生（一般 session） | `{ code: "ABCD-EFGH", expires_in }`：在考試瀏覽器裡輸入的短碼（§4.3） |
| `POST /seb/short-login` | 公開（短碼） | `{ activity_id, code, client }` → 同 `/seb/login`，換到考試專用 session |
| `POST /activities/{aid}/take-a-test/launch` | 學生 | `{ launch_url: ms-edu-secureassessment:… }` |
| `GET /activities/{aid}/seb/status` | 課程成員 | 這個請求是否滿足設定（`satisfied`、失敗時的 `reason`）、有哪些方式（`methods.seb`、`methods.take_a_test`）、`strict_nonce`、`open_book`（§7.1）；對學生計入失敗紀錄與額度（§2.6），`strict_nonce` 考試另帶 `X-UniCou-Seb-Nonce` 標頭（§2.7） |
| `GET /activities/{aid}/seb/events` | 教師、助教 | 被擋下的嘗試（新到舊，游標分頁，含姓名） |
| `PUT /activities/{aid}/seb/exempt/{uid}` | 教師、助教 | `{ exempt: boolean }` |
| `PUT /activities/{aid}/exam-students/{uid}` | 教師、助教 | `{ no_limits: boolean }`：解除或恢復一位學生的頁面限制（§9）。考卷任何狀態都可以；不是課程有效學生回 404，不是考卷回 409 `exam.errNotExam` |
| `PATCH /activities/{aid}/exam-limits` | 教師、助教 | 只收 `{ cover_on_blur: false }`：考試中為全班關閉「失去焦點時遮住題目」，不能再開啟（§9）。考卷不在 `open` 回 409 `common.errConflict`（`reason: exam.notOpen`） |

### 4.1 免重新登入（一次性登入代碼）

SEB 與 Take a Test 都從空的 Cookie 開始。為了不讓學生在考試瀏覽器裡再輸入一次密碼：

1. 學生按「用 SEB 開啟」（`POST …/seb/launch`）或「用 Take a Test 開啟」時，伺服器新增一列 `seb_logins`（migration `0001_init.sql`），代碼為 `el1.<列 id>.<HMAC>`，由列 id 推導、不儲存。
2. 考試頁網址加上 `?exam_login=<代碼>`：SEB 寫在下載權杖（`sc2.<活動>.<學生>.<登入列>.<到期>.<mac>`）取得的設定檔 `startURL` 裡；Take a Test 直接寫在連結裡。同一權杖重複下載得到相同檔案。
3. App 在啟動時（路由改寫網址之前）讀出代碼，呼叫 `POST /seb/login` 換成**考試專用 session**（§4.2），並且不把代碼留在網址與路由紀錄裡。
4. 代碼只能用一次（單一條件式 UPDATE，同時送兩次只有一次成功），**5 分鐘**內有效（`POLICY.SEB_LOGIN_TTL`；從 SEB 下載設定檔的時間起算，還沒下載則從產生時起算，因為 SEB 可能在下載後先要求輸入監考密碼）；同一學生同一份考試再產生新代碼（再按一次「用 SEB 開啟」、Take a Test 或短碼）時，舊的未用代碼一律作廢。學生需仍是該課程學生、帳號可用、考試仍開著 SEB 或 Take a Test、而且還沒結束。每次換取寫一筆稽核 `auth.exam_login`。代碼用過或過期（例如 SEB 重新載入起始頁）時，App 不顯示錯誤，改顯示輸入短碼的畫面（§4.3）。不記錄、也不比對 IP。

**Config Key 隨代碼而不同。** `startURL` 是 SEB 設定的一部分，所以每位學生的設定檔有自己的 Config Key。伺服器在提供檔案時把該檔的 CK 與設定內容指紋記在那一列，閘門只比對**這位學生最新一次啟動**的 CK（只限設定內容沒變的檔案；教師改了設定內容後舊的作廢，只按儲存不算），不接受全班共用的 CK（§2.5）。別的學生的 CK 不被接受。

**不帶代碼的情況**（維持全班共用的檔案與 CK）：`use_template_as_is` 且有範本（起始頁由範本決定），或 `verify` 為 `browser_exam_key`／`both`。BEK 是 SEB 用整份設定（含 `startURL`）和自己的程式算出來的，每人不同的起始頁會讓每人的 BEK 都不同，教師貼上的那一組就對不上；所以這兩種模式的檔案不能帶代碼。學生在 SEB 裡改用短碼登入（§4.3）。

**風險**：`sebs://` 連結與設定檔在有效期間內可以換到該學生的考試專用 session，所以連結只回給本人、代碼只能用一次且 5 分鐘就過期、新代碼會作廢舊的，而且換到的 session 只能做這場考試的事、考試結束就失效（§4.2）。SEB 的 `startURLAppendQueryParameter`（把連結的查詢字串接到起始頁）目前只有 iOS 版支援，因此沒有採用。

### 4.2 考試專用 session

用一次性代碼或短碼換到的 session 不是一般登入（原本是 14 天、略過密碼與第二道驗證的一般 session）：

- **範圍**：refresh token 家族記下活動（`refresh_tokens.exam_activity_id`，migration `0001_init.sql`），access token 帶 `exam: { a: 活動, c: 課程, u: 結束時間 }`。驗證時（`middleware/auth.ts`）只放行下列呼叫，其餘一律 403 `auth.errExamSessionScope`：`GET /me`、`POST /me/terms`、`POST /auth/logout`、`GET /courses/{該課程}`、`GET /courses/{該課程}/live`、`POST /courses/{該課程}/live/ticket`、`GET /activities/{該考試}`、`GET …/exam-entry`、`GET`／`PUT …/draft`、`GET …/my-response`、`POST …/responses`、`POST …/submission`、`POST …/monitor-events`、`GET …/seb/status`、`GET /courses/{該課程}/announcements` 與開書考的 `GET /announcements/{id}`（只限該課程的公告；開書考的教材，閉書考由 App 鎖定擋住）、`POST /uploads`、`POST /uploads/{fid}/download-url`（只限該課程的檔案；清單在 `services/seb/examScope.ts`，課程比對在各路由用它們本來就讀的資料做，不多查）。`HEAD` 視同 `GET`。不能再產生 SEB 啟動連結或短碼、不能重新驗證、不能登出所有裝置、不能看其他課程或活動。`GET /me` 與登入回應的 `user` 多一個 `exam_session: { activity_id, course_id, ends_at }`。
- **期限**：學生在這份考試的作答時間結束（含個別延時與補考，用 `windowStateOf` 判斷；個人計時的考卷進行中向 DO 詢問該生自己的截止時間，SDD §22.94；教師提早結束則以結束時間為準）再加 `POLICY.EXAM_SESSION_GRACE`（2 分鐘）交卷緩衝；考試尚未開始、沒有倒數，或個人計時的學生還沒按開始時只受上限限制；上限是代碼換取後 `POLICY.EXAM_SESSION_MAX`（6 小時）。access token 的到期時間不超過考試結束時間；refresh token 只以上限（第一次換取後 6 小時）為期，所以老師在學生最後一次 refresh 之後才延長考試，學生仍能 refresh、拿到依新結束時間計算的 access token。
- **refresh**：`POST /auth/refresh` 換到的仍是同一場考試的專用 session（複製 `exam_activity_id`，重新判斷結束時間）。考試已結束時撤銷整個家族並回 401 `auth.errExamSessionEnded`；refresh token 本身過期時也回這個代碼（refresh token 帶 `ex: 1`）。沒有任何途徑能把它換成一般 session。
- **仍視為很久以前登入**：`auth_time = 1`。

### 4.3 短碼登入（`both` 模式與代碼過期時）

`both`／`browser_exam_key` 模式的設定檔不能帶代碼，學校單一登入（SSO）又會轉到學校或 CycleUni 的網域，被 SEB 的網址過濾擋下（只允許本站與 `allowed_hosts`），所以以前在這兩種模式下用學校帳號的學生在 SEB 裡登不進去。現在改成：

1. 學生在自己已登入的裝置上（另一台裝置，或開 SEB 之前的「需要 SEB」畫面）按「取得考試登入碼」：`POST /activities/{aid}/seb/short-code` 回 8 碼短碼（`ABCD-EFGH`，字母數字去掉容易混淆的 0／O、1／I／L）。伺服器只存它的 HMAC（`seb_logins.short_hash`，以活動 id 為範圍）。
2. 學生在 SEB 的考試頁輸入短碼，App 呼叫 `POST /seb/short-login { activity_id, code }`（大小寫、空白與連字號不計），換到考試專用 session（§4.2）。
3. 短碼與一次性代碼共用規則：5 分鐘、只能用一次、新碼作廢舊碼、只給該考試的學生（不含豁免學生）、考試要開著 SEB 或 Take a Test。換取端點與一般登入共用每 IP 的速率限制，另外每份考試 10 分鐘內最多 300 次錯誤短碼（`POLICY.SEB_SHORT_LOGIN_FAIL_LIMIT`，全考場共用，擋分散在多個 IP 的猜測；只有錯誤時寫額度，每次換取先讀一次）。短碼以拒絕取樣從亂數產生，每個字元機率相同。

`config_key` 是預設模式（§2.10）；`both` 在設定頁標示為「高風險考試」選項（學生需要另一台已登入的裝置或事先取得短碼）。

## 5. 設定檔選項

產生的設定檔固定包含：`startURL`（考試頁）、`quitURL`、`sendBrowserExamKey=true`、`browserViewMode=1`（固定全螢幕，見下）、網址過濾（允許本站網域與 `options.allowed_hosts`）。選項（全為選填，未設定就不寫入，沿用範本或 SEB 預設）：

`quit_password`（只寫入、以 SHA256 存成 `hashedQuitPassword`）、`allow_quit`、`allowed_hosts[]`（例如單一登入的 `accounts.google.com`）、`allow_spellcheck`、`allow_back_forward`、`allow_reload`、`show_taskbar`、`audio_control`、`clear_cookies`、`use_template_as_is`、`open_book`（§7.1）、`narrow_url_filter`（§5.3）。後兩項不是 SEB 的設定鍵，預設關閉；`open_book` 不改變設定檔內容（只在開了 `narrow_url_filter` 時多放行課程公告）。

**固定全螢幕**：SEB 自己的預設是可以縮小、改變大小的視窗，所以設定檔一律寫入全螢幕，範本設成視窗也會被蓋過；只有 `use_template_as_is` 照用老師的檔案。

**結束密碼不是秘密**：`hashedQuitPassword`（以及老師範本裡的 `hashedAdminPassword`）是 SEB 規定的未加鹽 SHA-256，拿到設定檔的人可以離線猜。設定頁提醒老師不要用真正在用的密碼。

SEB 啟動時 Cookie 是空的；學生從 UniCou 按「用 SEB 開啟」或「下載設定檔」時，拿到的都是自己的檔案，`startURL` 帶一次性登入代碼（§4.1），不必在 SEB 內再登入。全班共用的檔案只有教職員能下載（§2.5）。代碼過期（§4.1）或沒有代碼時，在 SEB 裡輸入短碼登入（§4.3）。

### 5.1 範本的加密

老師上傳密碼加密的範本時，伺服器用老師給的密碼解開、只存明文設定，**範本的密碼不保留**。沒有設定監考密碼時，發給學生的檔案是未加密的 `plnd`；設定頁在範本區塊註明這一點。

### 5.2 監考密碼（設定檔加密，每場考試選用，預設關閉）

`proctor_password`：設定後，這場考試發出的每份 `.seb`（全班共用的 `GET …/seb/config`、學生個人的 `GET /seb/config/{token}`，包括用了範本或 `use_template_as_is` 的）都改用 `pswd` 格式加密，學生的 SEB 開檔時要求輸入，由監考人員在現場輸入。只有現場有人把關時才有意義：密碼外流就等於沒加密。

- **格式**（SEB 官方檔案格式頁與 SEB for Windows `PasswordEncryption.cs`）：`gzip( "pswd" + RNCryptor 資料 )`，RNCryptor 資料為版本 `0x02`、選項 `0x01`（密碼）、8 位元組加密 salt、8 位元組 HMAC salt、16 位元組 IV、AES-256-CBC（PKCS#7）密文、32 位元組 HMAC-SHA256；兩把金鑰皆為 PBKDF2-HMAC-SHA1、10 000 次、32 位元組；HMAC 涵蓋前面所有位元組；明文是 `gzip(plist)`。讀取（老師上傳的範本）時同樣要求 HMAC 涵蓋標頭（版本 2、3，現行 SEB 寫出的格式）；SEB 官方頁面描述、只對密文算 HMAC 的版本 1 現行 SEB 不寫也打不開，所以不接受。實作：`services/seb/file.ts` 的 `encryptPassword`、`writeSebFile(settings, password)`。
- **只收可列印 ASCII、4～100 字元**：RNCryptor 版本 2 以字元數而非位元組數處理密碼，非 ASCII 在 macOS 版可能打不開。
- **儲存**：`seb_settings.proctor_password_sealed`（migration 0001_init.sql），以 `sealSecret`（AES-256-GCM，金鑰由 `SECRET_KEY` 衍生，info `seb-proctor-password-v1`）封存；不記錄、不回傳，設定回應只有 `has_proctor_password`。`SECRET_KEY` 輪替時由每日清理工作重新封存（`schools/reseal.ts`）。封存值打不開（輪替時沒有保留舊金鑰）時，下載回 409 `seb.proctorPassword`，**不會**改發未加密的檔案。
- **固定 salt、快取金鑰**：PBKDF2 一萬次很花 CPU，所以兩個 salt 由 `SECRET_KEY` 衍生（`HMAC(活動 | 設定內容指紋)`，info `seb-proctor-salt-v1`），同一份考試、同一份設定與密碼得到相同的金鑰，每個 isolate 只算一次；每份檔案的 IV 仍是隨機的。設定內容改了 salt 就跟著變；換密碼則金鑰不同（快取以密碼的封存值區分）。
- **Config Key 不變**：CK 由設定內容計算，與檔案是否加密無關。

### 5.3 收窄網址白名單（每場考試選用，預設關閉）

預設寫入 `${origin}/*`（整個網站）。`narrow_url_filter` 打開時改為只放行（SEB 非正規表示式規則：路徑整段比對、`*` 可配任何字元、沒寫查詢字串＝任何查詢字串；只寫網域或 `/` 會放行全部路徑，所以不寫）：

- 考試頁 `${origin}/courses/{cid}/exam/{aid}`、`/login`、`/consent`、考試專用 session 的頁面 `/exam-session`、`/exam-ended`、`/exam-code`（§4.2、§4.3；SEB 重新整理時會載入它們）、結束網址 `/seb/quit`；
- `/api/v1/*`（登入、學校 SSO 回呼、考試的 API、檔案下載）；
- App 本身的檔案：`/main.dart*`、`/flutter*`、`/assets/*`、`/canvaskit/*`、`/icons/*`、`/manifest.json`、`/favicon.png`、`/version.json`、`/splash.js`；
- `open_book` 時加上 `/courses/{cid}/announcements` 與其下所有頁面；
- 以及 `allowed_hosts`。

產生的設定檔 `URLFilterEnableContentFilter = false`，SEB 只過濾「頁面載入」（起始頁、重新整理、輸入或點擊的連結、登入轉址、開啟的檔案），不過濾頁面內的 fetch／XHR；App 內換頁不會載入頁面，所以白名單本身擋不住 App 內的瀏覽，靠的是 §7.1 的路由鎖定。白名單只補上「重新整理或輸入網址到別頁」這條路。

**上線前要在實機 SEB（Windows 與 macOS 各一次）確認**：用「用 SEB 開啟」進考試並自動登入；學校 SSO 登入（含回呼）；重新整理考試頁；作答與交卷；題目圖片與附件下載；開書考打開公告與附件 PDF；按返回或結束按鈕時 SEB 依結束網址結束；在網址列（若有）輸入 `/home` 被擋。任何一項被擋，關閉這個選項即可回到全站放行。

## 6. 錯誤

考試專用 session（§4.2）用兩個 `auth.*` 錯誤碼：`auth.errExamSessionScope`（403，呼叫不在考試範圍內）與 `auth.errExamSessionEnded`（401，考試已結束或達上限，不能再 refresh）。其餘維持下段：

不新增錯誤碼：使用 `common.*` 加 `extra.reason`（`seb.required`、`seb.invalid`、`seb.network`、`seb.nonce`、`seb.liveSync`、`seb.off`、`seb.exempt`、`seb.template`、`seb.password`、`seb.unsupported`、`seb.needKey`、`seb.needTitle`、`seb.proctorPassword`）。`seb.proctorPassword`：409，監考密碼的封存值打不開，不發檔案（§5.2）。`seb.liveSync`：`common.errUnavailable`（503），設定已存但即時頻道沒讀到（重試一次後），頻道在重新讀到前不送題目，請教師再儲存一次。`seb_events` 另有只記錄的原因：`seb.userAgent`、`pass.*`（§2.6）。`seb.needTitle`：設成必須使用（SEB 或 Take a Test）時，活動標題仍是從題目自動截取的（SDD §22.48）。

## 7. 前端

- **老師**：考試編輯頁與考試主控台各有「SEB 設定」按鈕，進入 `/courses/{cid}/activities/{aid}/seb`：使用與否（不使用／只記錄／必須）、驗證方式與瀏覽器考試金鑰、各項 SEB 功能（每項三態：預設／開／關，「預設」表示不寫入、沿用範本或 SEB 預設）、允許的其他網站、結束密碼、範本上傳（含密碼加密的檔案）、下載 `.seb`、豁免名單、被擋下的紀錄。
- **學生**：考試頁在需要 SEB 且本次請求不是來自 SEB 時，改顯示「用 SEB 開啟」（`seb://` 連結）、下載設定檔（自己的啟動連結，§2.5）、下載 SEB、重新檢查；不在教室網路時多一行說明（§2.8）。檢查失敗不會擋住頁面，因為伺服器自己會拒絕內容。
- **老師的額外限制**：設定頁的「額外限制（選用）」：教室網路範圍（一行一個 CIDR）與「每個請求都要短效驗證值」（只在使用 SEB 時出現；Take a Test 也算數時關閉並說明原因，§2.7）。紀錄列表同時列出首次通過方式（`pass.*`）。
- **依裝置顯示方式**：學生的「需要考場安全環境」畫面只列出這台裝置能用的方式：SEB 限 Windows、macOS、iOS（含 iOS App 轉開 SEB），Take a Test 限 Windows 瀏覽器；Android、ChromeOS、Linux 兩者皆不能用，改提示「請改用 Windows 或 Mac 電腦」。
- **老師可選「SEB 或 Take a Test」**：同時把兩者設為 `required`，學生任選其一通過即可；嚴格等級的額外限制只寫入 SEB 設定檔。**強度等同 Take a Test**：一般瀏覽器加上 `X-UniCou-Tat: secure` 一個標頭就能通過（§8），設定頁照實說明。
- **按需載入**：老師的設定頁與學生的「需要 SEB」畫面都以 Dart `deferred as` 載入（`shared/widgets/deferred_part.dart`），等待中顯示「正在載入考試防護…」動畫；原生 App 立即完成。`seb_headers_web.dart`（每個 `/activities/*` 請求都會用到，而且很小）維持一般載入。
  - **JS 版**（不支援 WasmGC 的瀏覽器）：真的切成 `main.dart.js_N.part.js`，進入 App 不下載，考試需要時才抓（已實測）。
  - **Wasm 版**（目前多數 Chromium、Firefox、新版 Safari）：程式仍在 `main.dart.wasm` 裡（約占壓縮後 1.7 MB 中的 40 KB），只是用到才初始化，不會另外下載。`flutter build web --enable-wasm-deferred-loading` 可以切成多個 `.wasm` 模組，但實測主檔壓縮後反而多約 86 KB，換來延後約 39 KB，得不償失，所以 `tool/build_web.sh` 沒有開。
- **放在考試標題旁**：作答時在考場的標題列、考試名稱旁顯示「考試防護：標準／完整」與問號按鈕（寬度不足 800 時只剩一個盾牌按鈕，名稱相同），不佔題目畫面；按下才用對話框列出會記錄的項目（`seb/exam_protection.dart`，狀態由 `SebGate` 經 `ExamProtectionScope` 傳下）。手機等無法使用 SEB／Take a Test 的裝置不提產品名稱，只說要改用哪種電腦。
- **考試獨立一頁**：學生的考試在 `/courses/{cid}/exam/{aid}`（`ExamPage`），全螢幕、不帶課程側欄，包在 `SebGate` 裡；SEB 的 `startURL` 與 Take a Test 連結也指向這裡。「即時」頁不再嵌入考卷，改列「今天的考試」：今天開啟過的考試各一張卡片（開放中的顯示剩餘時間與「進入考試」，已結束的可「查看」），同時開多份考試或考試中再出小題都不會互相蓋掉；其餘考試在學生的「測驗」課程分頁（`/courses/{cid}/exams`，寬螢幕在左側、手機在頂端分頁列，位於「作業」之後；教職員沒有這個分頁，考試在「題目」建立與開放），「題目」列表不再列考試。只有進入某份考試才是全螢幕頁，返回回到原本的分頁（即時或測驗）。首頁與補考推播直接開到該份考試的頁面；一般「活動已開放」推播仍開「即時」頁，因為可能同時有多份考試，由學生在列表中選擇。改網址後考試共用的 Config Key 會跟著變（自動重算，教師不必動作）。
- **即時頁的 SEB 活動**：即時資料帶 `seb_locked` 時沒有題目，作答畫面改用 `GET /activities/{aid}` 讀取；不在 SEB 內時顯示「用 SEB 開啟」。
- **考試專用 session（§4.2、§4.3）**：`GET /me`／登入回應帶 `exam_session` 時，App 只開 `/exam-session`（該份考試，沒有返回鍵、不建立課程與首頁框架；開書考多一個「課程教材」按鈕，可開該課程的公告列表與單則公告），其他網址一律導回這裡；到了 `ends_at` 會重讀一次帳號，已結束時 refresh 失敗，App 改顯示 `/exam-ended`「考試已結束，請離開 SEB」與「離開 SEB」按鈕（開啟 `quitURL`），不顯示一般登入或首頁。在 SEB／Take a Test 內（使用者代理含 `SEB/`，或有 `SafeExamBrowser`／`SecureBrowser` 物件；「離開 SEB」與這裡用同一個判斷）未登入地打開考試頁時，顯示 `/exam-code` 輸入短碼，也可改用帳號登入。學生的「需要 SEB」畫面在任何裝置（含手機）都有「取得考試登入碼」。
- **「考場與設定檔」併入「額外限制（選用）」區塊**：開書考、只允許考試需要的網址、監考密碼（只寫入；已設定時可勾選移除）。「直接使用範本」且範本的起始網址不是這份考試的網址時，設定頁警告 SEB 會開到範本的網址。結束密碼欄位下註明未加鹽 SHA-256 可離線猜；範本區塊在沒有監考密碼時註明範本的加密不會保留。「SEB 或 Take a Test」的說明寫明整體強度等同 Take a Test。
- **網頁版在 SEB 內**：對 `/activities/*` 與 `/uploads/{fid}/download-url` 的每個請求，先呼叫 `SafeExamBrowser.security.updateKeys`（若有），再把 `configKey`、`browserExamKey` 與目前頁面網址放進 `X-UniCou-Seb-*` 標頭。

### 7.1 App 在 SEB 內只停在考試頁

Flutter 換頁不載入頁面，SEB 的網址過濾看不到，所以由 App 的路由守衛處理（`app/lib/features/seb/seb_lock.dart`，掛在 `router.dart` 的 `redirect`，先於登入規則）：

- **判斷在 SEB 內**（只有網頁版）：有 SEB 的 JavaScript API（`SafeExamBrowser`）或 User-Agent 含 `SEB/<版本>`。頁面可以偽造，所以這只決定 App 顯示什麼，伺服器照常檢查。
- **鎖定哪份考試**：App 啟動時的網址是考試頁（SEB 的 `startURL`）就鎖那一份，並記在分頁的 `sessionStorage`；在其他允許的頁面重新整理時讀回。都沒有時（例如直接使用範本、起始網址不是考試頁）允許任何考試頁，以及從課程列表選考試的頁面（`/courses`、`/courses/{cid}`、即時與測驗分頁），其餘回到課程列表。
- **允許的路徑**：該考試頁（含查詢字串）、`/`（啟動）、`/login`、`/consent`、`/seb/quit`；開書考（`GET …/seb/status` 的 `open_book`）另加 `/courses/{cid}/announcements` 與其下頁面。其他一律回到考試頁。
- **返回鍵**：考試頁的返回鍵改為確認「離開 Safe Exam Browser？」，確認後整頁載入 `/seb/quit`（產生的設定檔的 `quitURL`），SEB 依此結束。若 SEB 沒有攔下（例如直接使用老師範本、結束網址不同），App 顯示「請直接關閉 SEB，如需結束密碼請問監考人員」與「回到考試」。
- **開書考**：考試頁上方多一個「課程教材」按鈕，開啟課程公告；公告頁的其他分頁與返回都會回到考試頁。
- Take a Test 不在此範圍（只處理 SEB）。

### 7.2 示範站的試考

示範站（`/demo/`，`docs/02-SDD.md` §22.79）的三份考試（全螢幕、Take a Test、SEB）可用 `?exam=fullscreen|tat|seb`（加 `-en` 為英文）直接開啟。是否在 SEB／Take a Test 內只由頁面判斷，沒有金鑰與伺服器驗證；Take a Test 要回報已鎖定電腦才算通過，否則與正式 App 一樣顯示 §8.1 的說明。SEB 設定檔是建置時產生的靜態檔 `/demo/seb/exam-{zh,en}.seb`（`plnd`，沒有結束密碼，網址過濾只允許 `<origin>/demo` 與 `<origin>/demo/*`），離開考試會開 `/demo/?quit=seb[-en]`。考試登入碼、儲存安全設定與 SEB 範本在示範站一律拒絕。

## 8. Windows Take a Test

Take a Test 是 Windows 的鎖定考試應用程式，用 `ms-edu-secureassessment:<網址>#enforceLockdown` 開啟。它**沒有伺服器能驗證的金鑰或標頭**；網頁只能在裡面呼叫 `SecureBrowser.security.isEnvironmentSecure` 得知環境是否鎖定。因此：

- 網頁版在偵測到全域 `SecureBrowser` 物件時，對 `/activities/*` 與圖片下載網址的每個請求先呼叫 `isEnvironmentSecure`，把結果放進標頭 `X-UniCou-Tat: secure`（鎖定）或 `insecure`（未鎖定）。回傳的 `secure` 可能是布林值或文字 `"true"`／`"false"`，兩者都接受；2 秒內沒有回答就不帶標頭。
- 伺服器把它當作**用戶端自行回報**：`required` 模式會擋下沒有回報 `secure` 的學生，`record` 模式只記錄。知道這個標頭的學生可以在一般瀏覽器自己送出，所以它是嚇阻與紀錄，**不是鎖**。要真正的伺服器端驗證請用 SEB。
- 同一份考試可同時開 SEB 與 Take a Test：任何一種通過就放行；嚴格度取兩者中較嚴的。其中一種只記錄、另一種必須時，只記錄的那種**不能**讓學生通過（§2.6）。豁免名單兩者通用。
- 設定（`take_a_test`）：`mode`（`off`｜`record`｜`required`）、`text_suggestions`、`printing`、`screen_capture`（對應連結的 `&enableTextSuggestions`、`&requirePrinting`、`&enableScreenCapture`）。
- 連結：`ms-edu-secureassessment:` + 考試頁網址（含一次性登入代碼，見 §4.1）+ `#enforceLockdown` 與所選選項（以 `&` 相接）。學生在 Take a Test 內不必再登入。
- 記錄的原因：`tat.required`（沒有回報）、`tat.insecure`（回報未鎖定）。

### 8.1 Take a Test 開了但沒有鎖定電腦

**現象**：Windows 只進到鎖定畫面，重新登入後 Take a Test 是一般的小視窗。

**原因**（[Microsoft 技術參考](https://learn.microsoft.com/en-us/education/windows/take-a-test-app-technical)）：鎖定是全有或全無，任何一步失敗，Take a Test 就不會顯示在鎖定畫面上方，也不套用任何限制。以下群組原則不可設定：

| 群組原則 | 位置 |
| --- | --- |
| Interactive logon: Don't require CTRL+ALT+DEL | Computer Configuration\Windows Settings\Security Settings\Local Policies\Security Options |
| Turn off app notifications on the lock screen | Computer Configuration\Administrative Templates\System\Logon |
| Do not display the lock screen | Computer Configuration\Administrative Templates\Control Panel\Personalization |
| User Account Control: Run all administrators in Admin Approval Mode（不可停用 UAC） | Computer Configuration\Windows Settings\Security Settings\Local Policies\Security Options |
| Remove Lock Computer | User Configuration\Administrative Templates\System\Ctrl+Alt+Del Options |

**查原因**：事件檢視器 > 應用程式及服務記錄檔 > Microsoft > Windows > Management-SecureAssessment > Operational（要先啟用記錄）。學校電腦上實際是哪一項造成的尚未確認，要由資訊人員看這份記錄。

**App 的行為**（網頁改不了電腦的設定，只能發現並說明；`app/lib/features/seb/take_a_test_unlocked_view.dart`，API 呼叫集中在 `app/lib/core/network/take_a_test.dart`）：

- 頁面在 Take a Test 內、考試可用 Take a Test、但伺服器回報未通過時，不再顯示「以 Take a Test 開啟」。先等候 6 秒（鎖定可能比頁面晚一點完成），仍未鎖定才顯示「Take a Test 未鎖定電腦」與處理方式；群組原則與記錄檔位置收在「給資訊人員」。
- 這個畫面顯示期間約每 2 秒呼叫一次 `isEnvironmentSecure`，變成已鎖定就重新向伺服器確認並進入考試，伺服器仍未同意時約每 10 秒再問一次；其他畫面不輪詢。
- 「重新鎖定」呼叫 `lockDown(true)`，失敗時在原處說明。它回報成功不代表真的鎖定（在受限的遠端虛擬機器上實測：回報成功，Take a Test 仍是一般視窗，`isEnvironmentSecure` 仍是未鎖定），所以不看它的回覆，之後一律以 `isEnvironmentSecure` 為準。
- 原因是教室網路（`seb.network`）時仍顯示一般的「需要考試防護」畫面，但不再提供開啟 Take a Test 的按鈕。
- 一般瀏覽器中，「以 Take a Test 開啟」下方先說明螢幕會鎖定、考試顯示在鎖定畫面上方，以及只看到鎖定畫面時怎麼做。

Microsoft 文件沒有說明的部分：網址的百分比編碼、鎖定期間允許哪些網站（例如單一登入的外部網站）、學生以 Ctrl+Alt+Delete 離開時是否通知網站。微軟在 2026 年 10 月結束支援的是 **Windows 11 SE**（教育版作業系統），不是 Take a Test；Take a Test 文件沒有任何淘汰或停止支援的說明，一般 Windows 10／11 仍可使用。學校若還在用 Windows 11 SE 的裝置，問題在作業系統本身不再更新。

## 9. 標準等級＝作答監控（migration 0001_init.sql）

標準等級不再有 SEB 頁自己的「瀏覽器行為記錄」：它就是 UniCou 的作答監控（SDD §22.28／§22.30／§22.68），網頁、Android 與 iOS App 都適用，不需安裝任何程式，與考試編輯頁的「作答監控」是同一個開關、同一張告知卡、同一個儀表板與匯出欄位。原本的 `browser_checks`、`seb_settings.browser_json`、`POST /activities/{aid}/seb/browser-events` 與 `seb_events` 的 `browser.*` 原因都已移除（尚未部署，不保留相容）；伺服器不讀也不存 User-Agent 作為監控資料。必須使用 SEB 或 Take a Test 的考試例外：擋下與放行的紀錄（`seb_events.user_agent`）保留瀏覽器字串，供老師查明為何被擋；它不是監控資料，但保存期限相同，都留到考卷或課程被刪除後的下一次每日清理。

- **設定**：`PUT /activities/{aid}/seb/settings` 的 `monitor: { enabled, fullscreen, cover_on_blur?, watermark? }`（整個選填；沒給就不動）寫入考卷的 `settings_json.monitor`、`monitor_fullscreen`、`cover_on_blur`（失去焦點時遮住題目）與 `watermark`（浮水印）。`fullscreen` 只在 `enabled` 時為真；後兩者沒給就保留原值，關閉監控時也保留，但不生效。只在考卷 `draft`／`ready` 時寫入（與考試編輯頁相同的鎖定）；考卷開放後不改監控，SEB 的其他設定照常儲存。寫入時考卷 `rev + 1`，考試編輯頁下次儲存會看到新版本。`GET …/seb/settings` 回 `monitor: { enabled, fullscreen, cover_on_blur, watermark, locked, can_uncover }`（不是考卷時為 `null`；前四項在監控關閉時都是 `false`；`can_uncover` 為考試中、監控開啟且遮住題目開啟，也就是現在可以為全班關閉）。`GET …/seb/status` 不再帶監控資訊，考卷頁從考卷本身的 `exam.monitor`／`exam.monitor_fullscreen` 得知。
- **記錄什麼**：見 SDD §22.68（離開作答畫面、多裝置、裝置類型；網頁的貼上／複製／剪下、視窗失焦與不在全螢幕的時間、離開全螢幕；監控資料是否完整；App 的分割畫面、截圖、螢幕錄影或投放），以及 SDD §22.114（網頁的列印、拖放文字、多個螢幕；每題大約的作答時間與修改次數）。豁免名單只影響 SEB 的金鑰檢查，不影響作答監控。
- **不受限制的學生**：`GET …/seb/settings` 的 `student_rules: [{ user_id, display_name, no_limits }]` 只列目前已解除限制的課程有效學生，以 `PUT /activities/{aid}/exam-students/{uid}` 加入或移除。解除全螢幕、遮住題目與浮水印；紀錄與空白列印照常。與 SEB 的豁免名單各自獨立。
- **App 設定頁**：等級選「標準」以上時顯示「作答監控」一節（說明，以及「網頁作答時要求全螢幕」「失去焦點時遮住題目」「浮水印」三個開關）與「不受限制的學生」；考卷已開放時開關停用並說明，只有「失去焦點時遮住題目」還可以關閉（立即生效，不需儲存）。等級是 App 的預設組合（見下），由 `monitor.enabled` 與 SEB／Take a Test 的模式推回。

限制：所有紀錄來自學生自己的裝置，修改過的用戶端可以不送、少送或偽造，遮住題目、浮水印與空白列印也一樣可以移除，所以紀錄只供教師參考，不構成證明，也不會自動扣分或交卷；截圖（網頁與電腦版 App）、第二台裝置、用手機拍螢幕、旁邊有人都偵測不到。

### 安全等級（App 的預設組合，伺服器不儲存等級）

預設組合只在老師選取等級時套用；已儲存的考卷保持原本的設定。例外：要求 SEB 或 Take a Test 而作答監控仍關閉的考卷，下次在設定頁儲存時會開啟監控與這兩項。

| 等級 | 內容 |
|---|---|
| 關閉 | 不限制 |
| 標準 | 只開作答監控（§9），選取時一併開啟「失去焦點時遮住題目」與「浮水印」，可各自關閉 |
| 完整 | 必須使用 SEB 或 Take a Test，保留作答監控與上述兩項（在 SEB 與 Take a Test 內不遮住題目，浮水印照常）；SEB 停用拼字檢查，Take a Test 停用文字建議 |
| 嚴格 | 完整之上，SEB 再停用結束、上一頁／下一頁、重新整理，每次啟動清除 Cookie，並開啟作答監控的「網頁作答時要求全螢幕」；Take a Test 沒有更多可加的限制，不提供此級 |

應用程式黑名單／白名單：`options.prohibited_processes`、`options.permitted_processes`（各最多 50 個名稱）。產生設定檔時寫入 SEB 的 `prohibitedProcesses`、`permittedProcesses`，並與範本原有的清單合併（同一程式不重複加入）。名稱規則：以 `.exe` 結尾視為 Windows 執行檔（`os` 1，填 `executable`）；形如 `com.example.App` 視為 macOS 程式識別碼（`os` 0，填 `identifier`）；其他視為 macOS 程序名稱（`os` 0，填 `executable`）。黑名單項目 `strongKill` 為真、白名單項目為假。尚未對照真實的 SEB 驗證，這些項目的實際比對行為以 SEB 為準；Take a Test 沒有這類設定。
