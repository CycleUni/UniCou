# UniCou App

UniCou 的 Flutter 前端（iOS、Android、Web）。設計見後端 repo 的 `docs/02-SDD.md` §16，任務見 `docs/03-dev-plan.md`（M*-F*）。

## 狀態

M0 完成 F01～F07：專案骨架（Riverpod、go_router、dio、freezed、gen-l10n、嚴格 lint）、adaptive layout 與共用元件（含三斷點 golden）、API client 與三種 TokenStore（cookie／bearer 後備／原生）、錯誤碼翻譯與檢查工具、路由與守衛、App Worker（Static Assets）建置與部署設定、CI。

M1 完成 F01～F06：登入／註冊（教師申請）／驗證 email／啟用帳號（D-13）／改密碼、Turnstile（Web 以官方 script，App 以 WebView）、session bootstrap 與 refresh 失效登出、課程列表／建立／編輯／加課碼／學生加入（四態與三斷點 golden）、名單（cursor 捲動、搜尋、退選、單筆加入、CSV 匯入精靈）、章節管理、admin（教師審核、停權、稽核）。

M2 完成 F01～F05：`core/realtime`（LiveSocket：ticket＋子協定、hello／snapshot／依 `last_seq` 續傳、關閉碼、退避＋抖動、時鐘偏移、連續失敗 3 次改輪詢 `GET /live`；`LiveState` reducer；App 回前景／網路恢復立即重連）、教師點名控制台（快速／GPS／人工、即時計數與名單、疑似場外、人工覆寫與請假、投影點名碼）、學生簽到（定位授權引導、點名碼、Idempotency-Key 重試）、點名紀錄／出缺席統計／CSV 匯出、整合測試。

M3 完成 F01～F05：題庫與出題編輯器（單選／多選／問答、正解、記名／匿名、草稿、複製、刪除、`rev` 衝突時重新載入或覆蓋；expanded 以上 list-detail）、教師即時控制台（播放、倒數、延長、停止、公布正解、開放修改、投影顯示姓名、作答名單與票數圖、結算後保留結果並可再次開放、結束本堂課；large 斷點三欄）、投影模式與開放式回答牆（大字高對比、姓名預設隱藏）、學生作答（即時接收、倒數與已作答、修改、匿名提示、公布後看正解與分布、Idempotency-Key 重試）、整合測試 `integration_test/live_flow_test.dart`。票數圖以內建元件繪製，未引入 fl_chart。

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
| `flutter run -d chrome --dart-define-from-file=env/local.json` | 本機開發（API 在 `http://localhost:8787`） |
| `tool/build_web.sh --mode root --env staging` | W 階段建置（`<base href="/">`） |
| `tool/build_web.sh --mode route --prefix /app --env staging-domain` | D 階段建置（資產在 `/app/`） |
| `npx wrangler dev --port 8080` | 以 App Worker 在本機提供 `build/site`（含 SPA fallback 與 `_headers`） |
| `dart run tool/check_error_codes.dart --codes <error-codes.json> [--write]` | 檢查後端錯誤碼與欄位驗證 key 都有翻譯、英文沒有缺漏；`--write` 重新產生查表 |
| `flutter test --tags golden` / `--update-goldens` | golden 圖（在 macOS 產生與比對） |
| `flutter test integration_test/attendance_flow_test.dart -d flutter-tester` / `integration_test/live_flow_test.dart` | 對本機 API 的點名／即時題目整合測試（先在後端 `seed-local` 並 `npm run dev`；API 沒開會自動略過）。Flutter 不支援以 Web 裝置跑 integration test，因此不用 `-d chrome` |

本機端對端測試：後端 `node scripts/seed-local.mjs` 建立 admin／teacher／student@unicou.test，`npm run dev` 啟動 API；這裡 `tool/build_web.sh --mode root --env local` 後 `npx wrangler dev --port 8080`，以 `http://localhost:8080` 開啟。

`env/*.json` 的 `acct`、`unicou.example`、`TODO_TURNSTILE_SITE_KEY` 是佔位值，正式部署前要換成真實值（A-08）。
