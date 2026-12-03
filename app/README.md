# UniCou App

UniCou 的 Flutter 前端（iOS、Android、Web）。設計見 [`docs/02-SDD.md`](../docs/02-SDD.md) §16，任務見 [`docs/03-dev-plan.md`](../docs/03-dev-plan.md)（M*-F*）。

## 狀態

M0 完成 F01～F07：專案骨架（Riverpod、go_router、dio、freezed、gen-l10n、嚴格 lint）、adaptive layout 與共用元件（含三斷點 golden）、API client 與三種 TokenStore（cookie／bearer 後備／原生）、錯誤碼翻譯與檢查工具、路由與守衛、App Worker（Static Assets）建置與部署設定、CI。

M1 完成 F01～F06：登入／註冊（教師申請）／驗證 email／啟用帳號（D-13）／改密碼、Turnstile（Web 以官方 script，App 以 WebView）、session bootstrap 與 refresh 失效登出、課程列表／建立／編輯／加課碼／學生加入（四態與三斷點 golden）、名單（cursor 捲動、搜尋、退選、單筆加入、CSV 匯入精靈）、章節管理、admin（教師審核、停權、稽核；平台管理已移到網頁後台 [`admin/`](../admin)，App 不再有管理頁面）。

M2 完成 F01～F05：`core/realtime`（LiveSocket：ticket＋子協定、hello／snapshot／依 `last_seq` 續傳、關閉碼、退避＋抖動、時鐘偏移、連續失敗 3 次改輪詢 `GET /live`；`LiveState` reducer；App 回前景／網路恢復立即重連）、教師點名控制台（快速／GPS／人工、即時計數與名單、疑似場外、人工覆寫與請假、投影點名碼）、學生簽到（定位授權引導、點名碼、Idempotency-Key 重試）、點名紀錄／出缺席統計／CSV 匯出、整合測試。

M3 完成 F01～F05：題庫與出題編輯器（單選／多選／問答、正解、記名／匿名、草稿、複製、刪除、`rev` 衝突時重新載入或覆蓋；expanded 以上 list-detail）、教師即時控制台（播放、倒數、延長、停止、公布正解、開放修改、投影顯示姓名、作答名單與票數圖、結算後保留結果並可再次開放、結束本堂課；large 斷點三欄）、投影模式與開放式回答牆（大字高對比、姓名預設隱藏）、學生作答（即時接收、倒數與已作答、修改、匿名提示、公布後看正解與分布、Idempotency-Key 重試）、整合測試 `integration_test/live_flow_test.dart`。票數圖以內建元件繪製，未引入 fl_chart。

M4 完成 F01～F04：統計分頁（成績總表、個人與章節作答、可排序、章節篩選、202 計算中輪詢）、匯出與下載紀錄（CSV／xlsx、狀態輪詢、7 天過期）、兩段式上傳元件（型別與大小前端檢查、進度、取消、重試）、作業（教師建立／發布／繳交清單，學生上傳與重傳、逾期鎖定）。

M5 完成 F01～F07：忘記／重設密碼、帳號語系同步、個人資料與推播偏好、助教管理；課程顯示與歷史開關、刪除課程、跨課程複製題目、貼上匯入、座號排序、分組與「我的組別」；快問快答、題組、分組作答、圖片作答與題目附圖、檢討頁、清除紀錄、單題匯出、抽點翻牌；計分考卷（出卷、作答與本機草稿、批改、測驗統計、成績與詳解）；同儕互評（評分項目、切換報告組別、學生評分、排名結果與投影）；排程點名、GPS 核對圖、學生出缺席與統計；公告（未讀、附件）與 FCM 推播。實作與 SDD 的差異見 [`docs/02-SDD.md`](../docs/02-SDD.md) §22。

推播需要 Firebase 設定才會啟用（沒有設定檔時 App 照常運作、不推播）：Android 放 `android/app/google-services.json` 並在 `android/settings.gradle.kts`、`android/app/build.gradle.kts` 加 Google Services plugin（minSdk ≥ 24）；iOS 把 `GoogleService-Info.plist` 加進 Runner target，開啟 Push Notifications 與 Background Modes › Remote notifications，並把 APNs 金鑰上傳到 Firebase；後端 `FCM_SERVICE_ACCOUNT` 要用同一個 Firebase 專案。

語言：繁體中文（預設）與英文，可在登入畫面右上角或「個人設定」切換，預設跟隨裝置語言。新增文字一律寫進 `lib/l10n/app_zh.arb` 與 `app_en.arb`；`tool/check_error_codes.dart` 會在英文缺翻譯時失敗。

中文字型：依 SDD §7.1（字型自帶、不連 gstatic），`assets/fonts/NotoSansTC-Regular.otf`（Noto CJK 的 TC subset，SIL OFL，授權見同目錄）作為所有平台的 CJK fallback；只帶 Regular（約 5.7 MB），粗體由引擎合成。

## 開發

需要 Flutter 3.50 以上與 Node 22 以上（wrangler）。

```bash
flutter pub get
dart run build_runner build --delete-conflicting-outputs
flutter analyze && flutter test
```

| 命令 | 用途 |
|---|---|
| `dart run tool/defines.dart && flutter run -d chrome --dart-define-from-file=build/dart-defines.json` | 本機開發（API 在 `http://localhost:8787`）。設定來自 `api/wrangler.jsonc` 的 vars 加上 `api/.dev.vars`，見下方 |
| `tool/build_web.sh --mode root --env production` | Web 建置（`<base href="/">`，一律同源 `API_BASE=""`）；部署時由 `scripts/build-site.sh <env>` 呼叫 |
| `cd ../api && npm start` | 建置整站（App＋管理後台）並以同一個 Worker 在 `http://localhost:8787` 提供（含 SPA fallback 與 `_headers`） |
| `dart run tool/check_error_codes.dart --codes <error-codes.json> [--write]` | 檢查後端錯誤碼與欄位驗證 key 都有翻譯、英文沒有缺漏；`--write` 重新產生查表 |
| `flutter test --tags golden` / `--update-goldens` | golden 圖（在 macOS 產生與比對） |
| `flutter test integration_test/attendance_flow_test.dart -d flutter-tester` / `integration_test/live_flow_test.dart` | 對本機 API 的點名／即時題目整合測試（先在後端 `seed-local` 並 `npm run dev`；API 沒開會自動略過）。Flutter 不支援以 Web 裝置跑 integration test，因此不用 `-d chrome` |

本機端對端測試：後端 `node scripts/seed-local.mjs` 建立 admin／teacher／student@unicou.test（密碼預設 `unicou-local-dev`，僅限本機開發；登入頁的 Cloudflare 驗證元件在本機是測試金鑰，會自動通過），`npm run dev` 啟動 API；這裡 `tool/build_web.sh --mode root --env local` 後 `npx wrangler dev --port 8080`，以 `http://localhost:8080` 開啟。

**建置設定（同 UniBooks）**：沒有 App 自己的設定檔。`dart run tool/defines.dart` 從 `api/wrangler.jsonc` 的 vars 讀公開值（本機再疊上 `api/.dev.vars`），寫成 `build/dart-defines.json`：
- `API_BASE`：Web 建置一律空字串（同源，Worker 自己提供 App）；原生 App 用 `SITE_ORIGIN`（手機沒有頁面 origin，必須知道伺服器網址）。正式的 `SITE_ORIGIN` 還沒填，原生正式建置會直接報錯提醒。
- `TURNSTILE_SITE_KEY`：與 Worker 同一個值。

原生正式版：`dart run tool/defines.dart --production && flutter build appbundle --dart-define-from-file=build/dart-defines.json`（iOS 用 `flutter build ipa`）。

用瀏覽器直接跑開發版（`flutter run -d web-server --web-port 8080 --dart-define-from-file=build/dart-defines.json`，先跑 `dart run tool/defines.dart`）時請固定使用 8080：本機 API 的 `APP_ORIGINS` 只允許 `http://localhost:8080`，其他 port 會因 CORS 顯示「離線」。

本機測 Google 登入（跨域錯誤的常見原因）：

- Web 開發伺服器一定要固定在 `http://localhost:8080`（IDE 用「Flutter (Web 8080)」執行設定）。隨機 port 不在 `APP_ORIGINS` 裡，登入請求會被擋成 CORS／`common.errForbiddenOrigin`。
- `api/.dev.vars` 設 `GOOGLE_CLIENT_ID`（Web 用戶端 ID），並在 Google Cloud Console 該用戶端的「已授權的 JavaScript 來源」加入 `http://localhost`、`http://localhost:8080`、`http://localhost:8787`。少了這一步，Google 按鈕會顯示「The given origin is not allowed」並出現跨域錯誤。
- 改完 `.dev.vars` 要重新 `npm start`（整站建置會把 client ID 寫進 CSP 與前端設定）。
