# Safe Exam Browser（SEB）支援 — 後端規格

UniCou 以 [Safe Exam Browser](https://safeexambrowser.org) 作為考試鎖定瀏覽器，取代原本自建的 Proctor。本文件是後端行為的規格；實作在 `api/src/services/seb/`、`api/src/routes/seb.ts`，migration 為 `0110_seb.sql`（另有 `0111_seb_logins.sql`、`0145_seb_proctor_password.sql`）。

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
| 題目的其他讀取途徑（即時頁、題目圖片、公開作答）同樣要求 SEB（§3） | 完成 |
| 被擋下的嘗試記錄、老師查看 | 完成 |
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

伺服器擋不到的另外幾件事：

- **已簽章的圖片網址**：`GET /files/{fid}?t=…` 是 5 分鐘內有效的持有者連結，圖片載入不帶 SEB 金鑰，所以只在發放網址時檢查。在 SEB 裡取得的網址，5 分鐘內在別處打得開（帶著另一位使用者的登入憑證則會被拒）。
- **已經送出的內容收不回來**：考試開放後才打開 SEB 要求時，學生裝置上已經收到的題目還在。請在開放考試前設定好。
- **考試結束後的圖片**：圖片檢查只在考試進行中（含補考開放中）。結束後，知道檔案 id 的課程學生可以下載；題目頁（`GET /activities/{aid}`）仍然要求 SEB。
- **標題**：活動標題在清單、首頁與即時頁一律看得到。建立時沒有填標題的活動，標題是第一題題目的前 50 個字，所以考試請自己命名。

## 3. 保護範圍

只擋「學生」角色；老師、助教不受限。豁免名單內的學生不受限。「要求 SEB」指 SEB 或 Take a Test 任一設為 `required`。判斷集中在 `api/src/services/seb/access.ts`，下列途徑都用它。

| 途徑 | 要求 SEB 時，非 SEB 的學生 | 檢查時機 |
| --- | --- | --- |
| `GET /activities/{aid}`（題目內容） | 403 | 任何狀態 |
| `POST /activities/{aid}/responses`、`/submission` | 403 | 任何狀態 |
| `GET /activities/{aid}/my-response` | 403 | 任何狀態 |
| `GET /courses/{cid}/live`（即時快照） | 該活動 `items: []`、`seb_locked: true` | 進行中 |
| WebSocket：`activity.opened`、`activity.updated`、`snapshot`、補送的舊事件 | 同上，不含題目、選項、圖片 id 與答案 | 進行中 |
| `POST /uploads/{fid}/download-url`（題目、選項、詳解圖片） | 403 | 使用該檔案的活動進行中 |
| `GET /public/activities/{aid}`（公開作答的訪客） | 403（訪客沒有豁免，也不驗證金鑰） | 任何狀態 |

403 的 `error.code` 為 `common.errForbidden`，`extra.reason` 為 `seb.required`（完全沒帶 SEB 金鑰）或 `seb.invalid`（金鑰不符；Take a Test 為 `tat.required`／`tat.insecure`）。`record` 模式一律放行，REST 途徑（含 download-url）留下記錄；即時頻道不記錄。

**即時頻道不分是否在 SEB 內，一律不送題目給需要 SEB 的學生。** WebSocket 無法帶 SEB 的標頭，伺服器在連線上分不出來。App 看到 `seb_locked` 就改用 `GET /activities/{aid}` 讀題目（那裡驗證 SEB）；考試頁本來就是這樣讀。豁免學生照常從即時頻道收到題目。CourseLive 在 DO 儲存裡保存「是否要求、誰豁免」的副本，開放活動時載入，教師改設定或豁免名單時更新（`syncSeb`），送訊息時不查 D1；副本不存在或載入失敗時視為要求 SEB。

**圖片**：一個檔案被多個進行中的 SEB 活動使用時，請求通過其中任何一個即可（SEB 只有啟動它的那份考試的金鑰）；同一檔案也被不需要 SEB 的活動使用，不會因此放行。沒有任何進行中的 SEB 活動使用的檔案照原本的課程權限。

不含題目內容、因此沒有檢查的途徑：活動清單、`/me/home`、`/courses/{cid}/me/stats`、`/activities/{aid}/stats`（考試進行中學生一律拿不到；只含選項 id 與人數）、`/activities/{aid}/seb/*`。review、responses、匯出、題目健檢、監考畫面限教職員。

## 4. 端點（皆在 `/api/v1` 下）

| 方法與路徑 | 對象 | 說明 |
| --- | --- | --- |
| `GET /activities/{aid}/seb/settings` | 教師 | 設定、衍生的 CK、啟動網址、範本摘要、豁免名單（含姓名） |
| `PUT /activities/{aid}/seb/settings` | 教師 | `mode`、`verify`、`bek[]`、`options`（見 §5）、`take_a_test`（見 §8）、`quit_password`、`proctor_password`（§5.2；兩者皆為不帶＝不變、`null`＝移除） |
| `PUT /activities/{aid}/seb/template` | 教師 | `{ file: <base64 的 .seb>, password? }` |
| `DELETE /activities/{aid}/seb/template` | 教師 | 移除範本 |
| `GET /activities/{aid}/seb/config` | 課程成員 | 下載 `.seb`（`application/seb`） |
| `POST /activities/{aid}/seb/launch` | 學生 | `{ launch_url: sebs://…, download_url, expires_in }` |
| `GET /seb/config/{token}` | 公開（權杖） | 用權杖下載 `.seb`，供 SEB 開啟 `sebs://` 時使用 |
| `POST /seb/login` | 公開（一次性代碼） | `{ code, client }` → 與一般登入相同的回應（web 設 Cookie，native／web_bearer 回權杖）；見 §4.1 |
| `POST /activities/{aid}/take-a-test/launch` | 學生 | `{ launch_url: ms-edu-secureassessment:… }` |
| `POST /activities/{aid}/seb/browser-events` | 學生 | 考試頁回報瀏覽器行為（`{ kind }`），回 `{ recorded }`；只在教師開啟該項時記錄 |
| `GET /activities/{aid}/seb/status` | 課程成員 | 這個請求是否滿足設定，以及有哪些方式（`methods.seb`、`methods.take_a_test`）；`open_book`（§7.1） |
| `GET /activities/{aid}/seb/events` | 教師 | 被擋下的嘗試（新到舊，游標分頁，含姓名） |
| `PUT /activities/{aid}/seb/exempt/{uid}` | 教師 | `{ exempt: boolean }` |

### 4.1 免重新登入（一次性登入代碼）

SEB 與 Take a Test 都從空的 Cookie 開始。為了不讓學生在考試瀏覽器裡再輸入一次密碼：

1. 學生按「用 SEB 開啟」（`POST …/seb/launch`）或「用 Take a Test 開啟」時，伺服器新增一列 `seb_logins`（migration `0111_seb_logins.sql`），代碼為 `el1.<列 id>.<HMAC>`，由列 id 推導、不儲存。
2. 考試頁網址加上 `?exam_login=<代碼>`：SEB 寫在下載權杖（`sc2.<活動>.<學生>.<登入列>.<到期>.<mac>`）取得的設定檔 `startURL` 裡；Take a Test 直接寫在連結裡。同一權杖重複下載得到相同檔案。
3. App 在啟動時（路由改寫網址之前）讀出代碼，呼叫 `POST /seb/login` 換成一般 session，並且不把代碼留在網址與路由紀錄裡。
4. 代碼只能用一次，15 分鐘內有效；學生需仍是該課程學生、帳號可用、考試仍開著 SEB 或 Take a Test。換到的 session 視為「很久以前登入」：改密碼等需要近期登入的操作仍會要求重新驗證。每次換取寫一筆稽核 `auth.exam_login`。代碼用過或過期（例如 SEB 重新載入起始頁）時，App 照一般流程啟動，不顯示錯誤。

**Config Key 隨代碼而不同。** `startURL` 是 SEB 設定的一部分，所以每位學生的設定檔有自己的 Config Key。伺服器在提供檔案時把該檔的 CK 記在那一列，閘門先比對考試共用的 CK，不符時再比對**這位學生**近期的 CK（只限目前的設定版本 `settings_at = updated_at`；教師改設定後舊的作廢）。別的學生的 CK 不被接受。

**不帶代碼的情況**（維持全班共用的檔案與 CK，學生要自己登入）：`use_template_as_is` 且有範本（起始頁由範本決定），或 `verify` 為 `browser_exam_key`／`both`（教師的 BEK 清單是用固定檔案算出來的）。

**風險**：`sebs://` 連結在有效期間內等同該學生的登入憑證，所以連結只回給本人、代碼只能用一次且很快過期、不給近期登入權限。SEB 的 `startURLAppendQueryParameter`（把連結的查詢字串接到起始頁）目前只有 iOS 版支援，因此沒有採用。

## 5. 設定檔選項

產生的設定檔固定包含：`startURL`（考試頁）、`quitURL`、`sendBrowserExamKey=true`、網址過濾（允許本站網域與 `options.allowed_hosts`）。選項（全為選填，未設定就不寫入，沿用範本或 SEB 預設）：

`quit_password`（只寫入、以 SHA256 存成 `hashedQuitPassword`）、`allow_quit`、`allowed_hosts[]`（例如單一登入的 `accounts.google.com`）、`allow_spellcheck`、`allow_back_forward`、`allow_reload`、`show_taskbar`、`audio_control`、`view_mode`（`window`｜`fullscreen`）、`clear_cookies`、`use_template_as_is`、`open_book`（§7.1）、`narrow_url_filter`（§5.3）。後兩項不是 SEB 的設定鍵，預設關閉；`open_book` 不改變設定檔內容（只在開了 `narrow_url_filter` 時多放行課程公告）。

**結束密碼不是秘密**：`hashedQuitPassword`（以及老師範本裡的 `hashedAdminPassword`）是 SEB 規定的未加鹽 SHA-256，拿到設定檔的人可以離線猜。設定頁提醒老師不要用真正在用的密碼。

SEB 啟動時 Cookie 是空的；學生從 UniCou 按「用 SEB 開啟」時，設定檔的 `startURL` 帶一次性登入代碼（§4.1），不必在 SEB 內再登入。用「下載設定檔」取得的是全班共用的檔案，沒有代碼，仍要登入。

### 5.1 範本的加密

老師上傳密碼加密的範本時，伺服器用老師給的密碼解開、只存明文設定，**範本的密碼不保留**。沒有設定監考密碼時，發給學生的檔案是未加密的 `plnd`；設定頁在範本區塊註明這一點。

### 5.2 監考密碼（設定檔加密，每場考試選用，預設關閉）

`proctor_password`：設定後，這場考試發出的每份 `.seb`（全班共用的 `GET …/seb/config`、學生個人的 `GET /seb/config/{token}`，包括用了範本或 `use_template_as_is` 的）都改用 `pswd` 格式加密，學生的 SEB 開檔時要求輸入，由監考人員在現場輸入。只有現場有人把關時才有意義：密碼外流就等於沒加密。

- **格式**（SEB 官方檔案格式頁與 SEB for Windows `PasswordEncryption.cs`）：`gzip( "pswd" + RNCryptor 資料 )`，RNCryptor 資料為版本 `0x02`、選項 `0x01`（密碼）、8 位元組加密 salt、8 位元組 HMAC salt、16 位元組 IV、AES-256-CBC（PKCS#7）密文、32 位元組 HMAC-SHA256；兩把金鑰皆為 PBKDF2-HMAC-SHA1、10 000 次、32 位元組；HMAC 涵蓋前面所有位元組；明文是 `gzip(plist)`。讀取時也接受只對密文算 HMAC 的版本 1。實作：`services/seb/file.ts` 的 `encryptPassword`、`writeSebFile(settings, password)`。
- **只收可列印 ASCII、4～100 字元**：RNCryptor 版本 2 以字元數而非位元組數處理密碼，非 ASCII 在 macOS 版可能打不開。
- **儲存**：`seb_settings.proctor_password_sealed`（migration 0145），以 `sealSecret`（AES-256-GCM，金鑰由 `SECRET_KEY` 衍生，info `seb-proctor-password-v1`）封存；不記錄、不回傳，設定回應只有 `has_proctor_password`。`SECRET_KEY` 輪替時由每日清理工作重新封存（`schools/reseal.ts`）。封存值打不開（輪替時沒有保留舊金鑰）時，下載回 409 `seb.proctorPassword`，**不會**改發未加密的檔案。
- **Config Key 不變**：CK 由設定內容計算，與檔案是否加密無關。

### 5.3 收窄網址白名單（每場考試選用，預設關閉）

預設寫入 `${origin}/*`（整個網站）。`narrow_url_filter` 打開時改為只放行（SEB 非正規表示式規則：路徑整段比對、`*` 可配任何字元、沒寫查詢字串＝任何查詢字串；只寫網域或 `/` 會放行全部路徑，所以不寫）：

- 考試頁 `${origin}/courses/{cid}/exam/{aid}`、`/login`、`/consent`、結束網址 `/seb/quit`；
- `/api/v1/*`（登入、學校 SSO 回呼、考試的 API、檔案下載）；
- App 本身的檔案：`/main.dart*`、`/flutter*`、`/assets/*`、`/canvaskit/*`、`/icons/*`、`/manifest.json`、`/favicon.png`、`/version.json`、`/splash.js`；
- `open_book` 時加上 `/courses/{cid}/announcements` 與其下所有頁面；
- 以及 `allowed_hosts`。

產生的設定檔 `URLFilterEnableContentFilter = false`，SEB 只過濾「頁面載入」（起始頁、重新整理、輸入或點擊的連結、登入轉址、開啟的檔案），不過濾頁面內的 fetch／XHR；App 內換頁不會載入頁面，所以白名單本身擋不住 App 內的瀏覽，靠的是 §7.1 的路由鎖定。白名單只補上「重新整理或輸入網址到別頁」這條路。

**上線前要在實機 SEB（Windows 與 macOS 各一次）確認**：用「用 SEB 開啟」進考試並自動登入；學校 SSO 登入（含回呼）；重新整理考試頁；作答與交卷；題目圖片與附件下載；開書考打開公告與附件 PDF；按返回或結束按鈕時 SEB 依結束網址結束；在網址列（若有）輸入 `/home` 被擋。任何一項被擋，關閉這個選項即可回到全站放行。

## 6. 錯誤

不新增錯誤碼：使用 `common.*` 加 `extra.reason`（`seb.required`、`seb.invalid`、`seb.off`、`seb.exempt`、`seb.template`、`seb.password`、`seb.unsupported`、`seb.needKey`、`seb.needTitle`、`seb.proctorPassword`）。`seb.proctorPassword`：409，監考密碼的封存值打不開，不發檔案（§5.2）。`seb.needTitle`：設成必須使用（SEB 或 Take a Test）時，活動標題仍是從題目自動截取的（SDD §22.48）。

## 7. 前端

- **老師**：考試編輯頁與考試主控台各有「SEB 設定」按鈕，進入 `/courses/{cid}/activities/{aid}/seb`：使用與否（不使用／只記錄／必須）、驗證方式與瀏覽器考試金鑰、各項 SEB 功能（每項三態：預設／開／關，「預設」表示不寫入、沿用範本或 SEB 預設）、允許的其他網站、結束密碼、範本上傳（含密碼加密的檔案）、下載 `.seb`、豁免名單、被擋下的紀錄。
- **學生**：考試頁在需要 SEB 且本次請求不是來自 SEB 時，改顯示「用 SEB 開啟」（`seb://` 連結）、下載設定檔、下載 SEB、重新檢查。檢查失敗不會擋住頁面，因為伺服器自己會拒絕內容。
- **依裝置顯示方式**：學生的「需要考場安全環境」畫面只列出這台裝置能用的方式：SEB 限 Windows、macOS、iOS（含 iOS App 轉開 SEB），Take a Test 限 Windows 瀏覽器；Android、ChromeOS、Linux 兩者皆不能用，改提示「請改用 Windows 或 Mac 電腦」。
- **老師可選「SEB 或 Take a Test」**：同時把兩者設為 `required`，學生任選其一通過即可；嚴格等級的額外限制只寫入 SEB 設定檔。**強度等同 Take a Test**：一般瀏覽器加上 `X-UniCou-Tat: secure` 一個標頭就能通過（§8），設定頁照實說明。
- **按需載入**：老師的設定頁、學生的「需要 SEB」畫面與瀏覽器行為監看（`BrowserWatch`）都以 Dart `deferred as` 載入（`shared/widgets/deferred_part.dart`），等待中顯示「正在載入考試防護…」動畫；原生 App 立即完成。`seb_headers_web.dart`（每個 `/activities/*` 請求都會用到，而且很小）維持一般載入。
  - **JS 版**（不支援 WasmGC 的瀏覽器）：真的切成 `main.dart.js_N.part.js`，進入 App 不下載，考試需要時才抓（已實測）。
  - **Wasm 版**（目前多數 Chromium、Firefox、新版 Safari）：程式仍在 `main.dart.wasm` 裡（約占壓縮後 1.7 MB 中的 40 KB），只是用到才初始化，不會另外下載。`flutter build web --enable-wasm-deferred-loading` 可以切成多個 `.wasm` 模組，但實測主檔壓縮後反而多約 86 KB，換來延後約 39 KB，得不償失，所以 `tool/build_web.sh` 沒有開。
- **考卷頁只放一行**：作答時只顯示「考試防護：標準／完整」與問號按鈕，按下才用對話框列出會記錄的項目（`seb/exam_protection.dart`，狀態由 `SebGate` 經 `ExamProtectionScope` 傳下）。手機等無法使用 SEB／Take a Test 的裝置不提產品名稱，只說要改用哪種電腦。
- **考試獨立一頁**：學生的考試在 `/courses/{cid}/exam/{aid}`（`ExamPage`），全螢幕、不帶課程側欄，包在 `SebGate` 裡；SEB 的 `startURL` 與 Take a Test 連結也指向這裡。「即時」頁不再嵌入考卷，改列「今天的考試」：今天開啟過的考試各一張卡片（開放中的顯示剩餘時間與「進入考試」，已結束的可「查看」），同時開多份考試或考試中再出小題都不會互相蓋掉；其餘考試在學生的「測驗」課程分頁（`/courses/{cid}/exams`，寬螢幕在左側、手機在頂端分頁列，位於「作業」之後；教職員沒有這個分頁，考試在「題目」建立與開放），「題目」列表不再列考試。只有進入某份考試才是全螢幕頁，返回回到原本的分頁（即時或測驗）。首頁與補考推播直接開到該份考試的頁面；一般「活動已開放」推播仍開「即時」頁，因為可能同時有多份考試，由學生在列表中選擇。改網址後考試共用的 Config Key 會跟著變（自動重算，教師不必動作）。
- **即時頁的 SEB 活動**：即時資料帶 `seb_locked` 時沒有題目，作答畫面改用 `GET /activities/{aid}` 讀取；不在 SEB 內時顯示「用 SEB 開啟」。
- **設定頁的「考場與設定檔」區塊**：開書考、只允許考試需要的網址、監考密碼（只寫入；已設定時可勾選移除）。結束密碼欄位下註明未加鹽 SHA-256 可離線猜；範本區塊在沒有監考密碼時註明範本的加密不會保留。「SEB 或 Take a Test」的說明寫明整體強度等同 Take a Test。
- **網頁版在 SEB 內**：對 `/activities/*` 與 `/uploads/{fid}/download-url` 的每個請求，先呼叫 `SafeExamBrowser.security.updateKeys`（若有），再把 `configKey`、`browserExamKey` 與目前頁面網址放進 `X-UniCou-Seb-*` 標頭。

### 7.1 App 在 SEB 內只停在考試頁

Flutter 換頁不載入頁面，SEB 的網址過濾看不到，所以由 App 的路由守衛處理（`app/lib/features/seb/seb_lock.dart`，掛在 `router.dart` 的 `redirect`，先於登入規則）：

- **判斷在 SEB 內**（只有網頁版）：有 SEB 的 JavaScript API（`SafeExamBrowser`）或 User-Agent 含 `SEB/<版本>`。頁面可以偽造，所以這只決定 App 顯示什麼，伺服器照常檢查。
- **鎖定哪份考試**：App 啟動時的網址是考試頁（SEB 的 `startURL`）就鎖那一份，並記在分頁的 `sessionStorage`；在其他允許的頁面重新整理時讀回。都沒有時允許任何考試頁，其餘導向離開頁。
- **允許的路徑**：該考試頁（含查詢字串）、`/`（啟動）、`/login`、`/consent`、`/seb/quit`；開書考（`GET …/seb/status` 的 `open_book`）另加 `/courses/{cid}/announcements` 與其下頁面。其他一律回到考試頁。
- **返回鍵**：考試頁的返回鍵改為確認「離開 Safe Exam Browser？」，確認後整頁載入 `/seb/quit`（產生的設定檔的 `quitURL`），SEB 依此結束。若 SEB 沒有攔下（例如直接使用老師範本、結束網址不同），App 顯示「請直接關閉 SEB，如需結束密碼請問監考人員」與「回到考試」。
- **開書考**：考試頁上方多一個「課程教材」按鈕，開啟課程公告；公告頁的其他分頁與返回都會回到考試頁。
- Take a Test 不在此範圍（只處理 SEB）。

## 8. Windows Take a Test

Take a Test 是 Windows 的鎖定考試應用程式，用 `ms-edu-secureassessment:<網址>#enforceLockdown` 開啟。它**沒有伺服器能驗證的金鑰或標頭**；網頁只能在裡面呼叫 `SecureBrowser.security.isEnvironmentSecure` 得知環境是否鎖定。因此：

- 網頁版在偵測到全域 `SecureBrowser` 物件時，對 `/activities/*` 與圖片下載網址的每個請求先呼叫 `isEnvironmentSecure`，把結果放進標頭 `X-UniCou-Tat: secure`（鎖定）或 `insecure`（未鎖定）。
- 伺服器把它當作**用戶端自行回報**：`required` 模式會擋下沒有回報 `secure` 的學生，`record` 模式只記錄。知道這個標頭的學生可以在一般瀏覽器自己送出，所以它是嚇阻與紀錄，**不是鎖**。要真正的伺服器端驗證請用 SEB。
- 同一份考試可同時開 SEB 與 Take a Test：任何一種通過就放行；嚴格度取兩者中較嚴的。豁免名單兩者通用。
- 設定（`take_a_test`）：`mode`（`off`｜`record`｜`required`）、`enforce_lockdown`（預設 true；關閉時是寬鬆模式，下列選項不寫入連結）、`text_suggestions`、`printing`、`screen_capture`（對應連結的 `&enableTextSuggestions`、`&requirePrinting`、`&enableScreenCapture`）。
- 連結：`ms-edu-secureassessment:` + 考試頁網址（含一次性登入代碼，見 §4.1）+ `#enforceLockdown` 與所選選項（以 `&` 相接）。學生在 Take a Test 內不必再登入。
- 記錄的原因：`tat.required`（沒有回報）、`tat.insecure`（回報未鎖定）。

Microsoft 文件沒有說明的部分：網址的百分比編碼、鎖定期間允許哪些網站（例如單一登入的外部網站）、學生以 Ctrl+Alt+Delete 離開時是否通知網站。微軟在 2026 年 10 月結束支援的是 **Windows 11 SE**（教育版作業系統），不是 Take a Test；Take a Test 文件沒有任何淘汰或停止支援的說明，一般 Windows 10／11 仍可使用。學校若還在用 Windows 11 SE 的裝置，問題在作業系統本身不再更新。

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
