# UniCou App

UniCou 的 Flutter 前端（iOS、Android、Web、macOS、Windows）。設計見 [`docs/02-SDD.md`](../docs/02-SDD.md) §16，待辦見 [`docs/backlog.md`](../docs/backlog.md)。

## 狀態

M0 完成 F01～F07：專案骨架（Riverpod、go_router、dio、gen-l10n、嚴格 lint）、adaptive layout 與共用元件（含三斷點 golden）、API client 與三種 TokenStore（cookie／記憶體（示範模式與測試）／原生）、錯誤碼翻譯與檢查工具、路由與守衛、App Worker（Static Assets）建置與部署設定、CI。

M1 完成 F01～F06：登入／註冊（教師申請）／驗證 email／啟用帳號（D-13）／改密碼、session bootstrap 與 refresh 失效登出、課程列表／建立／編輯／加課碼／學生加入（四態與三斷點 golden）、名單（cursor 捲動、搜尋、退選、單筆加入、CSV 匯入精靈）、章節管理、admin（教師審核、停權、稽核；平台管理已移到網頁後台 [`admin/`](../admin)，App 不再有管理頁面）。

M2 完成 F01～F05：`core/realtime`（LiveSocket：ticket＋子協定、hello／snapshot／依 `last_seq` 續傳、關閉碼、退避＋抖動、時鐘偏移、連續失敗 3 次改輪詢 `GET /live`；`LiveState` reducer；App 回前景／網路恢復立即重連）、教師點名控制台（快速／GPS／人工、即時計數與名單、疑似場外、人工覆寫與請假、投影點名碼）、學生簽到（定位授權引導、點名碼、Idempotency-Key 重試）、點名紀錄／出缺席統計／CSV 匯出、整合測試。

M3 完成 F01～F05：題庫與出題編輯器（單選／多選／問答、正解、記名／匿名、草稿、複製、刪除、`rev` 衝突時重新載入或覆蓋；expanded 以上 list-detail）、教師即時控制台（播放、倒數、延長、停止、公布正解、開放修改、投影顯示姓名、作答名單與票數圖、結算後保留結果並可再次開放、結束本堂課；large 斷點三欄）、投影模式與開放式回答牆（大字高對比、姓名預設隱藏）、學生作答（即時接收、倒數與已作答、修改、匿名提示、公布後看正解與分布、Idempotency-Key 重試）、整合測試 `integration_test/live_flow_test.dart`。票數圖以內建元件繪製，未引入 fl_chart。

M4 完成 F01～F04：統計分頁（成績總表、個人與章節作答、可排序、章節篩選、202 計算中輪詢）、匯出與下載紀錄（CSV／xlsx、狀態輪詢、7 天過期）、兩段式上傳元件（型別與大小前端檢查、進度、取消、重試）、作業（教師建立／發布／繳交清單，學生上傳與重傳、逾期鎖定）。

M5 完成 F01～F07：忘記／重設密碼、帳號語系同步、個人資料與推播偏好、助教管理；課程顯示與歷史開關、刪除課程、跨課程複製題目、貼上匯入、座號排序、分組與「我的組別」；快問快答、題組、分組作答、圖片作答與題目附圖、檢討頁、清除紀錄、單題匯出、抽點翻牌；計分考卷（出卷、作答與本機草稿、批改、測驗統計、成績與詳解）；同儕互評（評分項目、切換報告組別、學生評分、排名結果與投影）；排程點名、GPS 核對圖、學生出缺席與統計；公告（未讀、附件）與 FCM 推播。實作與 SDD 的差異見 [`docs/02-SDD.md`](../docs/02-SDD.md) §22。

推播需要 Firebase 設定才會啟用（沒有設定檔時本機建置照常運作、不推播；上架建置會直接停止，見下方「上架打包」）：Android 放 `android/app/google-services.json`（有這個檔案才套用 Google Services plugin）；iOS 放 `ios/Runner/GoogleService-Info.plist`（建置步驟「Copy Firebase Config」會複製進 App），開啟 Push Notifications 與 Background Modes › Remote notifications，並把 APNs 金鑰上傳到 Firebase；後端 `FCM_SERVICE_ACCOUNT` 要用同一個 Firebase 專案。步驟見 [`docs/runbook-push.md`](../docs/runbook-push.md)。

語言：繁體中文（預設）與英文，可在登入畫面右上角或「個人設定」切換，預設跟隨裝置語言。新增文字一律寫進 `lib/l10n/app_zh.arb` 與 `app_en.arb`；`tool/check_error_codes.dart` 會在英文缺翻譯時失敗。

中文字型：依 SDD §7.1（Web 字型自帶、不連 gstatic），Web 版帶 `assets/fonts/NotoSansTC-Regular.otf`（Noto CJK 的 TC subset）與 `NotoSansTC-Bold.otf`（常用字子集），約 7 MB，SIL OFL，授權見同目錄。這兩個檔案在 `pubspec.yaml` 以 `platforms: [web]` 的 assets 宣告，Android 與 iOS 不打包，改用系統中文字型；Web 由 `lib/core/theme/web_fonts.dart` 在第一個畫面前載入，`web/index.html` 先 preload。標題字型 `NotoSerifTC-Bold.otf`（約 1.4 MB 子集）是品牌字型，所有平台都帶。

## 開發

需要 Flutter 3.50 以上與 Node 22 以上（wrangler）。

```bash
flutter pub get
flutter analyze && flutter test
```

| 命令 | 用途 |
|---|---|
| `dart run tool/defines.dart && flutter run -d chrome --dart-define-from-file=build/dart-defines.json` | 本機開發（API 在 `http://localhost:8787`）。設定來自 `api/wrangler.jsonc` 的 vars 加上 `api/.dev.vars`，見下方 |
| `tool/build_web.sh --mode root --env production` | Web 建置（`<base href="/">`，一律同源 `API_BASE=""`）；部署時由 `scripts/build-site.sh <env>` 呼叫 |
| `tool/build_demo.sh` | 說明中心「立刻體驗」的示範版（`lib/main_demo.dart`：真的 App 接上頁面裡的示範課程 `lib/demo/`，不連 API、不登入、不送分析，重新整理就重來）建到 `build/demo`，`<base href="/demo/">`；由 `scripts/build-site.sh` 放到 `unicou.app/demo/`。只開 `/demo/` 時先看到歡迎頁，選身分。網址參數：`?lang=en` 英文、`?as=teacher` 教師端、`?as=student` 學生端、`#/courses/...` 開到某一頁、`?banner=0` 不顯示上方「示範模式」橫條（橫條跟著 App 語言，中文「示範模式」、英文「Demo mode」） |
| `cd ../api && npm start` | 建置整站（App＋管理後台）並以同一個 Worker 在 `http://localhost:8787` 提供（含 SPA fallback 與 `_headers`） |
| `dart run tool/check_error_codes.dart --codes <error-codes.json> [--write]` | 檢查後端錯誤碼與欄位驗證 key 都有翻譯、英文沒有缺漏；`--write` 重新產生查表 |
| `tool/goldens.sh` / `tool/goldens.sh --update` | golden 圖的比對／重新產生（在 Docker 的 Ubuntu 裡，與 CI 相同；直接在 macOS 跑 `flutter test --tags golden` 只建畫面、不比對像素） |
| `flutter test integration_test/attendance_flow_test.dart -d flutter-tester` / `integration_test/live_flow_test.dart` | 對本機 API 的點名／即時題目整合測試（先在後端 `seed-local` 並 `npm run dev`；API 沒開會自動略過）。Flutter 不支援以 Web 裝置跑 integration test，因此不用 `-d chrome` |

本機端對端測試：後端 `node scripts/seed-local.mjs` 建立 admin／teacher／student@unicou.test（密碼預設 `unicou-local-dev`，僅限本機開發），`npm run dev` 啟動 API；這裡 `tool/build_web.sh --mode root --env local` 後 `npx wrangler dev --port 8080`，以 `http://localhost:8080` 開啟。

**建置設定（同 UniBooks）**：沒有 App 自己的設定檔。`dart run tool/defines.dart` 從 `api/wrangler.jsonc` 的 vars 讀公開值（本機再疊上 `api/.dev.vars`），寫成 `build/dart-defines.json`：
- `API_BASE`：Web 建置一律空字串（同源，Worker 自己提供 App）；原生 App 用 `SITE_ORIGIN`（手機沒有頁面 origin，必須知道伺服器網址）。正式的 `SITE_ORIGIN` 是 `https://unicou.app`；空著時原生正式建置會直接報錯提醒。

原生正式版一律用 `tool/build_native.sh android|ios|macos`，見下方「上架打包」。

用瀏覽器直接跑開發版（`flutter run -d web-server --web-port 8080 --dart-define-from-file=build/dart-defines.json`，先跑 `dart run tool/defines.dart`）時請固定使用 8080：本機 API 的 `APP_ORIGINS` 只允許 `http://localhost:8080`，其他 port 會因 CORS 顯示「離線」。

本機測 Google 登入（跨域錯誤的常見原因）：

- Web 開發伺服器一定要固定在 `http://localhost:8080`（IDE 用「Flutter (Web 8080)」執行設定）。隨機 port 不在 `APP_ORIGINS` 裡，登入請求會被擋成 CORS／`common.errForbiddenOrigin`。
- `api/.dev.vars` 設 `GOOGLE_CLIENT_ID`（Web 用戶端 ID），並在 Google Cloud Console 該用戶端的「已授權的 JavaScript 來源」加入 `http://localhost`、`http://localhost:8080`、`http://localhost:8787`。少了這一步，Google 按鈕會顯示「The given origin is not allowed」並出現跨域錯誤。
- 改完 `.dev.vars` 要重新 `npm start`（整站建置會把 client ID 寫進 CSP 與前端設定）。

## 上架打包（原生正式版）

```bash
tool/build_native.sh android   # build/app/outputs/bundle/release/app-release.aab，上傳 Play Console
tool/build_native.sh ios       # build/ios/ipa/*.ipa，上傳 App Store Connect（要在 Mac 上、有 Xcode 與簽章團隊）
tool/build_native.sh macos     # build/macos/pkg/*.pkg，上傳 App Store Connect（同上）
```

腳本做的事：

- 讀 `api/wrangler.jsonc` 的正式 vars（`dart run tool/defines.dart --production`），原生 App 的 `API_BASE` 是 `SITE_ORIGIN`。`SITE_ORIGIN`、`ABOUT_BASE`、`PRIVACY_URL`、`TERMS_URL` 沒填會直接失敗。
- `--release --obfuscate --split-debug-info --tree-shake-icons`：Dart 程式混淆，除錯符號不放進安裝檔，改存到 `symbols/<平台>/<版本>/`（已在 `.gitignore`，`flutter clean` 不會刪）。**每個上傳過的版本都要保留這個資料夾**，日後要看那個版本的當機堆疊只能用 `flutter symbolize -d <檔案>.symbols -i <堆疊>`。圖示字型只留程式用到的字。
- 設 `UNICOU_STORE_BUILD=1`：Android 少了上傳金鑰或 `google-services.json` 會停止；iOS 的 Release 建置少了 `GoogleService-Info.plist` 也會停止（不會默默做出沒有推播的版本）。
- iOS 加上 `FIREBASE_ANALYTICS_WITHOUT_ADID=true`：Firebase Analytics 改用不含廣告識別碼（IDFA）的版本。和下一項一樣，只在命令列建置時生效，打包後會檢查 archive 裡沒有 `ASIdentifierManager`。
- iOS 加上 `BYPASS_PERMISSION_LOCATION_ALWAYS=1`：geolocator 不帶「永遠允許定位」的程式，否則 Apple 會因缺少對應說明退件（ITMS-90683）。這個變數只在命令列建置時生效，**不要直接在 Xcode 按 Archive**；腳本打包後會檢查 archive 裡沒有 `requestAlwaysAuthorization`，有的話請 `flutter clean` 後重跑。
- macOS 先封存，再向 Apple 取得憑證與描述檔、匯出簽好的 `.pkg`，最後由 `tool/check_macos_pkg.sh` 檢查：安裝檔有簽章、團隊正確、App Sandbox 開啟、不能被除錯、含描述檔、同時支援 Intel 與 Apple 晶片。同樣用不含廣告識別碼的 Firebase Analytics（桌面 App 不會啟動 Firebase）。
- Android 另外產生 R8 的 `build/app/outputs/mapping/release/mapping.txt`，請和 aab 一起上傳到 Play Console（App bundle explorer › Downloads），外掛的 Java／Kotlin 堆疊才看得懂。

### 桌面 App（macOS、Windows）

本機試跑 macOS：`flutter run -d macos --dart-define-from-file=build/dart-defines.json`（先 `dart run tool/defines.dart`），或不需要後端的示範資料 `flutter run -d macos -t lib/main_demo.dart`。要直接在 Xcode 按執行（`macos/Runner.xcworkspace`），先跑 `flutter build macos --debug --config-only`，並帶上同樣的 `--dart-define-from-file=…` 或 `-t lib/main_demo.dart`：Xcode 沿用上一次的設定，沒帶時會連到 `localhost:8787`，那裡沒有伺服器就無法登入。Windows 由 GitHub Actions 的 `windows-app` 建置。正式建置、簽章與上架步驟見 [`docs/runbook-launch.md`](../docs/runbook-launch.md) §13，各平台支援的功能見 `docs/02-SDD.md` §22.83。

### 通行密鑰

登入頁由系統提供 CycleUni 的通行密鑰（`docs/02-SDD.md` §22.39）。系統要先在 `cycleuni.com` 上看到這個 App，沒設定好時只是不出現，其他登入方式照常。

- **iOS**：Apple Developer › Identifiers › `com.cycleuni.unicou` 開啟 **Associated Domains**，否則簽章會失敗（`Runner.entitlements` 有 `webcredentials:cycleuni.com`）。`https://cycleuni.com/.well-known/apple-app-site-association` 由 UniAuth 提供。
- **Android**：把 Play Console › 應用程式完整性 › 應用程式簽署金鑰的 **SHA-256 指紋**填到 UniAuth 的兩處（UniAuth `docs/04-deployment.md` §10.2）。不是上傳金鑰的指紋；自己裝的測試版用另一把金鑰，要另外加一筆。

### 用連結開啟 App

掃 QR 或點連結時直接開 App（`docs/02-SDD.md` §22.98）。系統會先到 `https://unicou.app/.well-known/` 確認網站承認這個 App。

- **iOS**：`site/well-known/apple-app-site-association` 裡的 `B77T3HT7Y9` 是 Apple Developer 的 Team ID，和 `.github/workflows/release-native.yml` 的 `APPLE_TEAM_ID` 相同。`Runner.entitlements` 有 `applinks:unicou.app`，同樣需要上面的 Associated Domains。
- **Android（尚未啟用）**：需要 Play Console 的應用程式簽署金鑰 **SHA-256 指紋**，和通行密鑰用的是同一個。啟用後，用其他金鑰簽署的版本（例如自己裝的測試版）仍會開瀏覽器。

### 雲端打包（GitHub Actions）

**發布 GitHub Release 就會打包並上傳三個平台**（`.github/workflows/release-native.yml`）：Android 進 Play 的內部測試，iOS 與 macOS 進 TestFlight。三個平台各自執行，一個失敗不影響其他。macOS 第一次上傳前要先在 App Store Connect 加上 macOS 平台（[`docs/runbook-launch.md`](../docs/runbook-launch.md) §13）。不會自動送審，也不會公開：之後在 Play Console 把版本推到封閉測試或正式版，在 App Store Connect 選建置版本送審。

1. 要發布的內容先合併到 `main`。**不用改版本號的檔案。**
2. GitHub › Releases › Draft a new release，標籤填新版本（例如 `v1.0.1`），Target 選 `main`，按 Publish release。App 的版本就是標籤，建置編號是這個 workflow 的執行次數，會自動增加。標籤格式不對，或 commit 不在 `main`，會在打包前就停止。草稿和勾了 pre-release 的不會觸發。
3. 失敗時在那次執行按 **Re-run failed jobs**，已經上傳成功的平台不會重做。不要按 Re-run all jobs：建置編號不變，商店不收重複的編號。

`pubspec.yaml` 的 `version` 只決定**網頁版**（合併到 `main` 就部署，當時還沒有 Release）和本機建置的版本。平常不用跟著改；只有把 `api/wrangler.jsonc` 的 `MIN_APP_VERSION` 或 `JOIN_STUDENT_NO_MIN_APP_VERSION` 調高時，要一起改到至少一樣高，否則網頁版會被當成舊版擋下。忘了改時正式網頁建置會失敗並提醒。

也可以手動只跑一個平台：Actions 頁籤 › `release-native` › Run workflow，可以從標籤或分支執行，選 `android`（只產出 `.aab`，不上傳）、`ios` 或 `macos`（後兩者會上傳 TestFlight）。產物：`android-release`（`.aab`、`mapping.txt`、Dart 符號）、`ios-release`（`.ipa`、Dart 符號）、`macos-release`（`.pkg`、Dart 符號）。需要的 secrets（Settings › Secrets and variables › Actions；都不進版控）：

| Secret | 內容 |
|---|---|
| `ANDROID_KEYSTORE_BASE64` / `ANDROID_KEYSTORE_PASSWORD` / `ANDROID_KEY_ALIAS` / `ANDROID_KEY_PASSWORD` | 上傳金鑰（`base64 -i upload-keystore.jks`）與它的密碼、別名 |
| `GOOGLE_SERVICES_JSON_BASE64` | `android/app/google-services.json` 的 base64 |
| `GOOGLE_SERVICE_INFO_PLIST_BASE64` | `ios/Runner/GoogleService-Info.plist` 的 base64 |
| `ASC_KEY_ID` / `ASC_ISSUER_ID` / `ASC_KEY_P8_BASE64` | iOS 與 macOS 共用：App Store Connect › 使用者與存取 › 整合 › 金鑰 建立的 API 金鑰（角色要 Admin，App Manager 不能雲端簽章），`.p8` 的 base64 |
| `PLAY_SERVICE_ACCOUNT_JSON` | 只有發布 Release 時需要：Google Cloud 服務帳戶的 JSON 金鑰全文（不用轉 base64）。該專案要啟用 Google Play Android Developer API，並在 Play Console › 使用者與權限 邀請這個服務帳戶，只給 UniCou 的「將應用程式發布到測試群組」權限 |

每次上傳的版本，記得把 artifact 裡的符號資料夾下載留存（GitHub 預設 90 天後刪除）。

### 你要準備的東西（都不進版控）

| 項目 | 放在哪裡 | 說明 |
|---|---|---|
| Android 上傳金鑰（keystore） | 自己選位置，例如 `android/app/upload-keystore.jks`（`*.jks` 已在 `.gitignore`） | 第一次自己產生：`keytool -genkey -v -keystore android/app/upload-keystore.jks -keyalg RSA -keysize 2048 -validity 10000 -alias upload`。Play Console 開啟「Play 應用程式簽署」，這把只是上傳金鑰；遺失時可向 Google 申請重設，但要另外備份好（不要放雲端共享資料夾或 git） |
| `android/key.properties` | `app/android/key.properties`（已在 `.gitignore`） | 四行：`storeFile=upload-keystore.jks`（相對於 `android/app/`，也可寫絕對路徑）、`storePassword=…`、`keyAlias=upload`、`keyPassword=…`。缺任何一行建置會報錯並指出缺哪一個 |
| `google-services.json` | `app/android/app/google-services.json` | Firebase 專案的 Android App（套件名稱 `com.cycleuni.unicou`），見 `docs/runbook-push.md` |
| `GoogleService-Info.plist` | `app/ios/Runner/GoogleService-Info.plist` | Firebase 專案的 iOS App（Bundle ID 同 Xcode Runner target），見 `docs/runbook-push.md` |
| iOS 簽章 | Xcode › Runner › Signing & Capabilities | 選你的 Team；App ID 要開 Push Notifications 與 Sign in with Apple |

### Play 正式版前的封閉測試（個人開發者帳號）

Play Console 是**個人**開發者帳號（2023-11-13 之後建立），Google 規定申請正式版（production）存取權之前，要先跑**封閉測試**（closed testing）：至少 **12 位測試人員**、**連續 14 天**都保持加入（opt-in）。內部測試（internal testing）不算；中途退出的人那 14 天要重算。期滿後在 Play Console 的資訊主頁「申請正式版存取權」，回答測試過程與正式版準備的問題，Google 審核後才開放 production 軌道。依 Play Console 說明〈App testing requirements for new personal developer accounts〉（answer 14151465，2026-12-16 查核）；Google 會改規則，申請前請再看一次。所以上架時程要預留至少兩週的封閉測試加審核時間，並先找好 12 位以上願意連續兩週保持加入的測試人員（例如試點班的學生或助教，用 Google 帳號的 email 清單或 Google 群組加入）。

### 上傳後要在實機確認

- 通行密鑰：登出後開啟登入頁，iOS 點 Email 欄位時鍵盤上方有建議，Android 會跳出系統視窗，選了能登入。
- Android：安裝 Play 測試版（內部或封閉測試），確認推播、Google 登入、掃描好友條碼（第一次使用會從 Play 服務下載掃描模型，沒有 Play 服務的手機不能掃）、中文字顯示（系統字型）。
- iOS：TestFlight 版確認定位授權只問「使用 App 期間」、推播、Google／Apple 登入、中文字顯示（系統字型）、App Store Connect 沒有 ITMS-90683 警告。
