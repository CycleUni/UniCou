# 推播通知上線與實機驗證（C-FBK-01）

推播的程式已完成，並有自動測試（API：`api/test/queues/push.test.ts`、`api/test/routes/announcements.test.ts`；App：`app/test/core/push/push_service_test.dart`）。這份文件列出**需要 Firebase、Apple 帳號與實機**、無法自動驗證的部分。全部打勾後才算推播可上線。設計見 SDD §14.2、§14.3、§22.8、§22.29；觸發範圍見決策 D-18（新公告、題目開放才推播；點名不推播）。

> 不要把任何金鑰或設定檔提交到 git。`google-services.json`、`GoogleService-Info.plist`、`lib/firebase_options.dart` 已列在 `app/.gitignore`；服務帳戶 JSON 只放在 Wrangler secret。

上課前提醒（C-FBK-02）是 App 在裝置上排程的本地通知，**不需要** Firebase；但同樣要實機驗證，步驟在第 6 節。

## 整條路徑

```
App 登入 → 要通知權限 → (iOS) 等 APNs token → FCM getToken()
      → PUT /api/v1/me/push-tokens/{token} {platform}     ← token 輪替時：PUT 新的、DELETE 舊的
      → 資料庫 device_tokens（每人最多 10 個；同一 token 換帳號時轉給新帳號）
老師發公告／開放題目 → UNICOU_PUSH_QUEUE fanout → 收件人（有效學生、有裝置、偏好允許、非作者；題目開放排除在線者）
      → deliver（每則佇列訊息最多 20 位收件人）→ 送出前再查一次封鎖、停用與偏好
      → FCM HTTP v1 messages:send（服務帳戶 → OAuth access token，記憶體＋KV 快取 50 分鐘）
      → FCM 回 UNREGISTERED／SENDER_ID_MISMATCH／指向 token 的 INVALID_ARGUMENT → 刪除該 token
      → 429／5xx／逾時 → 只重送沒送到的裝置，指數退避 30 秒、2、10、30 分鐘（遵守 Retry-After），
        第 5 次或超過該類通知的有效時間就放棄（push.gave_up）
      → 佇列層例外 → 退避後重試，用完進 unicou-push-dlq（有消費者，記錄 push.dead_letter 後丟棄）
登出／刪除帳號 → DELETE /api/v1/me/push-tokens/{token}（在 session 失效前）→ 本機 deleteToken()
點通知 → data.route（/courses/{cid}/announcements 或 /courses/{cid}/live）→ App 開啟該頁
```

沒有設定 `FCM_SERVICE_ACCOUNT` 時 API 完全不入列推播；App 沒有 Firebase 設定檔時推播自動關閉，其餘功能照常。

## 1. Firebase 專案

- [ ] 在 [Firebase console](https://console.firebase.google.com/) 建立專案（或使用既有的 GCP 專案），記下 **Project ID**
- [ ] 確認專案已啟用 **Firebase Cloud Messaging API (V1)**（專案設定 › Cloud Messaging）；舊版 Legacy API 不需要
- [ ] 手機 App 的 GA4：專案設定 › 整合 › **Google Analytics** 啟用，並連結到與網頁版 `GA_MEASUREMENT_ID` 相同的 GA4 資源（會自動建立 iOS 與 Android 資料串流）。沒有連結時 App 送出的數據不會出現在任何報表。連結後重新下載下面兩個設定檔，並更新 GitHub secrets
- [ ] 新增 **Android 應用程式**：套件名稱 `com.cycleuni.unicou`（`app/android/app/build.gradle.kts` 的 `applicationId`），下載 `google-services.json`
- [ ] 新增 **iOS 應用程式**：Bundle ID 與 Xcode `Runner` target 的 `PRODUCT_BUNDLE_IDENTIFIER` 相同，下載 `GoogleService-Info.plist`
- [ ] 專案設定 › 服務帳戶 › 產生新的私密金鑰，下載**服務帳戶 JSON**（給 API 用，只放 secret，用完刪除本機檔案）
  - 服務帳戶需要 `Firebase Cloud Messaging API Admin`（或 `firebase.messaging` 範圍的等效角色）；Firebase 預設產生的 `firebase-adminsdk-…` 帳戶已具備

## 2. Apple：APNs 金鑰（iOS 必要）

FCM 透過 APNs 送到 iPhone，沒有 APNs 金鑰 iOS 一定收不到。

- [ ] Apple Developer › Certificates, Identifiers & Profiles › Identifiers：App ID 勾選 **Push Notifications** capability（`ios/Runner/Runner.entitlements` 已有 `aps-environment`；App ID 沒開會簽章失敗）
- [ ] Keys › 建立金鑰，勾選 **Apple Push Notifications service (APNs)**，下載 `.p8`（只能下載一次），記下 **Key ID** 與 **Team ID**
- [ ] Firebase console › 專案設定 › Cloud Messaging › Apple 應用程式設定：上傳 `.p8`、填 Key ID、Team ID（一把金鑰同時適用開發與正式環境）
- [ ] 重新產生（或讓 Xcode 自動管理）包含 Push Notifications 的 provisioning profile
- [ ] App ID 另外勾選 **Time Sensitive Notifications** capability（`Runner.entitlements` 已有 `com.apple.developer.usernotifications.time-sensitive`，只用在「題目開放中」，讓專注模式下也會跳出；App ID 沒開會簽章失敗）
- [ ] `aps-environment` 在專案中是 `development`；Archive 後以 App Store／TestFlight 方式匯出時 Xcode 會換成 `production`，不用手改

## 3. 放置 App 設定檔（不提交）

- [ ] `google-services.json` → `app/android/app/google-services.json`
  - `app/android/app/build.gradle.kts` 只在這個檔案存在時套用 `com.google.gms.google-services` plugin；沒有檔案也能建置（推播關閉）
- [ ] `GoogleService-Info.plist` → `app/ios/Runner/GoogleService-Info.plist`
  - 不需要在 Xcode 裡加入專案：`Runner` 的建置步驟「Copy Firebase Config」會在檔案存在時複製進 App bundle；建置記錄沒有出現 `GoogleService-Info.plist not found` 即表示已帶入
- [ ] `git status` 確認兩個檔案沒有出現在待提交清單（已被 `.gitignore` 排除）
- [ ] Android 建置環境安裝 **Android SDK Platform 37**（`flutter_local_notifications` 23 以 compileSdk 37 編譯；`compileSdk = maxOf(flutter.compileSdkVersion, 37)`）
- [ ] CI／發版機器上以 secret 或安全儲存提供這兩個檔案，在建置前寫到上述位置

## 4. API（Cloudflare Worker）

```bash
cd api
npx wrangler secret put FCM_SERVICE_ACCOUNT < /path/to/service-account.json   # 整份 JSON
```

- [ ] secret **`FCM_SERVICE_ACCOUNT`**：服務帳戶 JSON 全文（需含 `client_email`、`private_key`，`project_id` 建議保留）
- [ ] var **`FCM_PROJECT_ID`**（`api/wrangler.jsonc`）：可留空，留空時取服務帳戶 JSON 的 `project_id`；兩者不一致時以 `FCM_PROJECT_ID` 為準
- [ ] `wrangler.jsonc` 的 `queues`：producer `UNICOU_PUSH_QUEUE` → `unicou-push`，consumer `unicou-push`（`max_batch_size 1`、`max_retries 5`、DLQ `unicou-push-dlq`）已存在，部署後在 Cloudflare dashboard › Queues 確認三者都已建立
- [ ] 部署：`npm run deploy`
- [ ] 刪除本機的服務帳戶 JSON 檔

本機開發要測推播時，把 JSON 壓成一行放進 `api/.dev.vars` 的 `FCM_SERVICE_ACCOUNT=`（`.dev.vars` 不進版控）。

## 5. 實機驗證清單

用 `flutter run --release`（或 TestFlight／內部測試軌）安裝在**實體手機**：iOS 模擬器無法取得 APNs token；Android 模擬器需含 Google Play 服務。準備一個教師帳號與一個學生帳號、一門學生已加入且「對學生顯示」的課程。每支手機（iOS、Android 各一）都做一次：

**註冊**

- [ ] 1. 學生登入 App，系統跳出通知權限 → 允許
- [ ] 2. 資料庫出現該學生的 token：`psql "$DATABASE_URL" -c "SELECT user_id, platform, app_version, updated_at FROM device_tokens WHERE user_id = '<學生 id>'"`（`DATABASE_URL` 用 Neon 直連字串；不要把 token 本身貼到任何地方）
- [ ] 3. iOS：第一次安裝、剛允許權限時若沒有出現，切到背景再回到 App，應在幾秒內出現（App 回到前景會重試註冊）

**送達（App 在背景或已關閉）**

- [ ] 4. 學生把 App 切到背景；教師發布一則新公告 → 學生手機在約 10 秒內收到「課程名稱／新公告：標題」
- [ ] 5. 點通知 → App 開啟該課程的公告頁
- [ ] 6. 完全關閉 App（滑掉）後再發一則公告 → 收到；點通知冷啟動 App，登入完成後停在公告頁
- [ ] 7. 教師開放一題（學生**不在**該課程頁面）→ 收到「題目開放作答：…」，點擊進入即時作答頁
- [ ] 8. 學生停在該課程即時頁時開放另一題 → **不會**收到推播（在線排除），頁面直接顯示題目

**前景與偏好**

- [ ] 8a. Android：系統設定 › 應用程式 › UniCou › 通知，應有「課程通知」與「上課提醒」兩個類別（英文介面為 Course notifications／Class reminders；App 語言切換後重新開啟 App，名稱跟著改）。背景收到的公告／題目開放推播落在「課程通知」（後端 payload 帶 `android.notification.channel_id: course_updates`，`AndroidManifest.xml` 也把它設為 FCM 預設類別），不是「其他」
- [ ] 8b. Android：只關閉「課程通知」類別 → 再發公告不會出現通知，上課提醒照常；重新打開後恢復

- [ ] 9. App 在前景時發公告 → 不出現系統通知，App 內出現提示條，「開啟」可進入公告頁
- [ ] 10. 帳號 › 通知 關閉「新公告」→ 再發公告 → 不會收到；重新開啟後恢復
- [ ] 11. 教師開始點名 → 學生**不會**收到推播（D-18）

**失效與登出**

- [ ] 12. 學生登出 → `device_tokens` 中該 token 消失；再發公告 → 該手機不會收到
- [ ] 13. 換另一個學生帳號在同一支手機登入 → token 轉到新帳號（舊帳號查不到這個 token）
- [ ] 13a. 在後台撤銷該學生的 session（或讓 refresh token 過期）後開啟 App → 回到登入頁；之後教師發公告，這支手機**不會**收到（App 已在裝置上刪除 token；資料庫的舊列在 FCM 回報 `UNREGISTERED` 後消失）
- [ ] 14. 解除安裝 App 後發公告 → Worker 記錄出現 `push.token_removed`（reason `UNREGISTERED`），資料庫中該 token 被刪除（FCM 有時要數小時才回報失效，可隔天再查）
- [ ] 15. `npx wrangler tail` 觀察：正常送出為 `push.sent`；沒有 `push.oauth_failed`、`push.rejected`、`push.not_configured`

**錯誤設定（選做，確認不會誤刪 token）**

- [ ] 16. 暫時把 `FCM_PROJECT_ID` 設成錯的專案 → 記錄為 `push.retry`／`push.rejected`，`device_tokens` **不會**被清空；改回正確值後恢復
- [ ] 17. Cloudflare dashboard › Queues › `unicou-push-dlq` 沒有累積訊息（有的話依記錄的 `http_status` 排查）

## 6. 上課前提醒（C-FBK-02，本地通知）實機驗證

不需要 Firebase。學生帳號在某門課有一節「今天、約 20 分鐘後」開始的課（可用自行新增的課）。

- [ ] 1. 帳號 › 通知 › 上課前提醒 打開 → 系統詢問通知權限 → 允許；提前時間選 10 分鐘
- [ ] 2. 上課前 10 分鐘收到「課名／10 分鐘後上課（HH:MM，教室）」；App 在背景、已關閉都要收到
- [ ] 3. 點通知 → 開啟該課程（自行新增的課開啟課表）；App 已完全關閉時點通知，冷啟動登入完成後也停在該頁
- [ ] 3a. 開飛航模式後完全關閉再開啟 App → 下一堂課仍會提醒（離線冷啟動不會清掉既有提醒）
- [ ] 4. 改成 15 分鐘 → 下一堂課改在 15 分鐘前提醒
- [ ] 5. 刪除或修改該節課後，在這台 App 進入課表（或重新啟動 App）→ 舊時間不再提醒（只從背景切回不會重新讀取課表）
- [ ] 6. 登出 → 不再收到任何上課提醒；換另一個帳號登入 → 只提醒新帳號的課，且上課前提醒的開關與提前時間是新帳號自己的（從未開過則為關閉），不沿用前一個帳號的設定
- [ ] 6a. 再登回原帳號 → 原帳號的開關與提前時間還在，提醒自動重排
- [ ] 6b. 從舊版升級：升級前已開啟提醒，升級後（同一個帳號登入中）設定維持開啟；之後換其他帳號登入不會接手這個設定
- [ ] 6c. 從舊版升級時是登出狀態：升級後開啟 App（未登入），再用任一帳號登入，上課提醒是關閉的（舊設定已丟棄）
- [ ] 7. Android：重新開機後（不開 App）下一堂課仍會提醒；省電模式下延遲幾分鐘屬正常（不精確鬧鐘）
- [ ] 8. 手機時區改成其他國家 → 仍依台灣時間的課表提醒
- [ ] 9. 權限被拒時開關維持關閉並提示到系統設定允許；Web 版設定頁只顯示「網頁版不支援」說明
- [ ] 10. 提醒開著時到系統設定關閉 UniCou 的通知 → 回到 App 的 帳號 › 通知，上課前提醒下方出現「通知已在系統設定關閉…」與「前往系統設定」；按下開啟 UniCou 的系統通知設定頁，重新允許後回到 App，提示自動消失（iOS、Android 各做一次）

## 7. 送達規則與資料清理

免費方案的限制決定了下面的數字：Queues 每天 10,000 次操作（每則訊息約 3 次）、每次執行最多 50 個對外請求、6 條同時連線。

| 通知 | 有效時間 | 優先度 | iOS 中斷等級 |
|---|---|---|---|
| 題目開放中（activity） | 15 分鐘 | 高 | time-sensitive |
| 補考（makeup） | 6 小時 | 高 | active |
| 公告、關懷（announcement、care） | 3 天 | 高 | active |
| 成績更正、回饋（regrade、feedback） | 3 天 | 一般 | active |
| 教師申請（teacher_application） | 7 天 | 一般 | active |
| 作業檔、作答圖片即將到期（hwfiles、answerimages，只通知老師與助教） | 7 天 | 一般 | passive |
| 早期預警（alert） | 1 天 | 一般 | passive |
| 讀書提醒（study） | 12 小時 | 一般 | passive |
| 通知中心的其他通知（inbox） | 3 天 | 高 | active |

- 每次佇列執行最多送 40 個裝置（`PUSH_SENDS_PER_INVOCATION`），剩下的立刻以續送訊息排入；推播佇列 `max_batch_size` 為 1。
- 同一門課的通知在 iOS 以 `thread-id` 分組；同一事件重送時以 `apns-collapse-id`／Android `tag` 取代，不會重複跳出。
- 每則訊息帶 `analytics_label`（通知種類），可在 Firebase console › Messaging 報表看送達與開啟。
- 去重：每則佇列訊息寫一筆 `queue_dedupe`，不是每位收件人或每個裝置一筆。
- App 一週內已登記過同一帳號、同一 token 就不再 PUT；使用者在系統設定關閉通知時，App 下次開啟會刪除 token。

裝置 token 會在這些時候刪除：

- FCM 回報 token 無效（送出時）
- 登出所有裝置、UniAuth 鎖定帳號、管理員封鎖或停用、解除密碼綁定、刪除帳號（立即）
- 每日清理：超過 60 天沒有重新登記的裝置（`PUSH_TOKEN_STALE`）

## 8. 網頁推播（FCM web）

網頁版與已安裝的 PWA 也能收到公告與「題目開放」。沒有填 `FCM_WEB_VAPID_KEY` 時網頁推播整個關閉（設定頁不顯示按鈕），其餘不受影響。

- [ ] Firebase console › 專案設定 › 一般 › 你的應用程式：新增 **Web 應用程式**，記下 `apiKey` 與 `appId`
- [ ] Firebase console › 專案設定 › Cloud Messaging › **網路推送憑證**：產生金鑰組，複製**公開金鑰**（VAPID key）
- [ ] 填進 `api/wrangler.jsonc` 的 `vars`：`FCM_WEB_API_KEY`、`FCM_WEB_APP_ID`、`FCM_WEB_VAPID_KEY`（`FCM_WEB_SENDER_ID` 是專案編號，已填；`FCM_PROJECT_ID` 沿用）。這些都是公開值，不是 secret
- [ ] 重新建置 Web（`tool/build_web.sh`）並部署：`_headers` 的 CSP 會自動多出 `fcmregistrations.googleapis.com` 與 `firebaseinstallations.googleapis.com`（只在 VAPID key 有值時）
- [ ] 跑 migration `0003_push_web.sql`（`device_tokens.platform` 多一個 `web`），再部署 API；順序反了的話 web 登記會被資料庫拒絕
- [ ] 實機驗證：Chrome（桌面與 Android）、Firefox、Safari（macOS）按「開啟通知」→ 老師發公告 → 頁面在背景時跳系統通知，點下去開到該課程頁；頁面在前景時是 App 內提示。iPhone 要先「加入主畫面」，Safari 分頁沒有通知功能（設定頁不會顯示按鈕）
- [ ] 登出後 `device_tokens` 的該列消失；在瀏覽器網站設定關掉通知後，下次開啟 App 該列也會被移除

自行託管的 Firebase JS SDK 在 `app/web/firebase/`（版本與修改見該資料夾的 README）。**`firebase_core_web` 升版時要同步換這兩個檔案**，否則版本不一致。路徑假設 service worker 與 `firebase/` 在 `<base href>` 底下，`--mode root` 與 `--mode route` 都適用。

## 9. 上線後

- [ ] 鎖定畫面「題目開放中」試做（`LOCK_SCREEN_QUESTION`）開啟後：題目關閉約 10 秒後應看到 `push.live_end`（`devices` 為結束的裝置數）；`push.live_end_rejected` 表示 FCM 拒收這則結束訊息（列照樣刪除）

- [ ] 每週看一次 `push.dead_letter`、`push.gave_up`、`push.rejected`、`push.oauth_failed` 記錄；`push.sent` 的 `retry` 數量長期偏高表示 FCM 限流
- [ ] 每日清理報告的 `staleDeviceTokens` 若突然暴增，檢查 App 是否還在重新登記
- [ ] APNs `.p8` 金鑰不會過期，但撤銷 Apple 金鑰或更換 Team 時要重新上傳到 Firebase
- [ ] 更換服務帳戶金鑰：產生新金鑰 → `wrangler secret put FCM_SERVICE_ACCOUNT` → 確認 `push.sent` → 在 GCP 停用舊金鑰（KV 中快取的 access token 最多 50 分鐘後失效）
