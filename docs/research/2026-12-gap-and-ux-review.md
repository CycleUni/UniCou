# UniCou 功能缺口、UI/UX、Flutter 實踐與原生能力檢視（2026-12）

> 依據：程式碼現況（`feat/classroom-feedback-batch1` 分支）、iOS 模擬器實測（iPhone 18 Pro）、同類產品公開資料（Zuvio、Slido、Mentimeter、Kahoot、ClassPoint），以及 `docs/research/zuvio-features-raw.md`。
> 優先序：**P1** 課堂上馬上會被問到、**P2** 一學期內會需要、**P3** 加分項目。

## 1. 課堂即時互動：還缺什麼

UniCou 已經有：
- 互動題型：單選、多選、問答、圖片題、題組。
- 測驗與活動：計分考卷、快問快答、同儕互評、分組作答、抽籤、投影模式、訪客免登入作答。
- 點名：快速、GPS、點名碼、排程點名。
- 課務：作業、公告、統計與匯出、自訂課表、好友課表。

同類產品常見、但 UniCou 還沒有的功能：

| 優先 | 功能 | 為什麼需要 | 參考 |
| --- | --- | --- | --- |
| 已完成 | **匿名提問牆**：學生隨時提問，可以按讚排序，老師可以標記已回答或隱藏（SDD §22.21） | 大班課最常用的互動。Slido、Mentimeter 的核心功能 | Slido Q&A |
| P1 | **即時課堂回饋**：一鍵送出「聽不懂／太快／太慢／OK」，老師端顯示即時比例（已實作：聽懂了／聽不懂／太快／太慢，SDD §22.18） | Zuvio 的「學生回饋四種意見」。成本低，老師最有感 | Zuvio TD 版 |
| 已完成 | **平時成績彙整**：依權重合併點名、作答、作業、考卷、互評，可匯出（SDD §22.19） | 目前只有分項統計，期末還得自己用 Excel 加總 | Zuvio 成績統計 |
| 已完成 | **文字雲**：問答題的作答即時聚合成文字雲（投影模式，SDD §22.22） | 開放題的投影效果，比逐筆列出好讀 | Mentimeter、Slido |
| P2 | **搶答與排行榜**：答對加分、依作答速度排名，課後公布 | 提高參與度。可以做成選用，避免變成競爭壓力 | Kahoot |
| P2 | **學生請假申請**：學生附上理由與證明，老師核准後自動標成請假 | 目前請假只能由老師手動標記 | 各校請假系統 |
| P2 | **課程教材區**：放講義、投影片，依章節整理 | 學生不必再到其他平台找教材 | Google Classroom |
| 已完成 | **課表匯出到行事曆（ICS 訂閱）**、上課前提醒（App 本地通知，不經推播；SDD §22.29） | 「課表」功能的延伸，學生使用頻率高 | — |
| P3 | **簡報整合**：在 PowerPoint／Google 簡報內嵌入題目或一鍵播放 | 老師不必切換視窗 | ClassPoint、Zuvio PPT 套件 |
| 已完成 | **學習預警**：連續缺席、連續答錯時提醒老師（SDD §22.23） | 資料已經有了，缺規則與通知 | — |

另外，首頁的「今天的課」原本沒把自行新增的課算進去：課表看得到，首頁卻說「今天沒有課」。已修正，點一下會打開課表。

## 2. UI/UX 最佳化（模擬器實測後的建議）

已經修好的：
- 兩條返回列：課程子頁面改成全螢幕開在課程框架之上。
- 按鈕換行參差不齊：手機上主要按鈕整排、次要按鈕平分一列。
- 出缺席表格被裁切：手機上縮小欄距。
- 簽到頁改版。
- 課表配色與今天的標示。
- 空狀態不能下拉更新。

還建議處理的：

1. **登入頁在鍵盤彈出時整頁上下跳動。** 表單置中，鍵盤出現後版面重新置中，容易點錯欄位。建議改成靠上排列，並讓欄位自動捲動到可見處。
2. **模擬器把鍵盤切成「硬體鍵盤」時沒有游標提示**，實測時容易把文字輸入到錯的欄位。Email 欄位建議加 `textInputAction: next`，按 return 跳到密碼欄。
3. **課程內第五個分頁的名稱，老師端是「管理」、學生端是「紀錄」**，但兩邊的圖示相同，容易混淆。建議學生端換成圖表類的圖示。
4. **「自行新增課程」的編輯器**：選定的節次只顯示「第1節」、沒有時間。建議下拉選單收合時也顯示時間，並提供「整個上午／下午」等快速範圍。
5. **好友課表**：建議在兩人課表的同一欄標出彼此都空堂的時段，方便約討論。這也是好友功能最常見的用途。
6. **深色模式**：課表的區塊加深底色只做了淺色模式，深色模式建議一併檢查對比。
7. **無障礙**：目前約 17 個元件有 `Semantics`。投影倒數、簽到碼輸入格、抽籤翻牌動畫建議補上語意標籤，並尊重系統的「減少動態效果」設定（抽籤動畫）。

## 3. Flutter 最佳實踐檢核

| 項目 | 狀態 | 說明 |
| --- | --- | --- |
| 嚴格分析 | 已達成 | `strict-casts`、`strict-inference`、`strict-raw-types`、`unawaited_futures` 設為 error |
| 狀態管理 | 已達成 | Riverpod 3。即時狀態用 Notifier，列表用 FutureProvider；使用者切換時會重建 |
| 路由 | 已達成 | go_router 加 StatefulShellRoute；子頁面放在 root navigator 上 |
| 國際化 | 已達成 | ARB 加上 gen-l10n；錯誤碼與驗證訊息由 `check_error_codes.dart` 檢查翻譯是否齊全 |
| 響應式版面 | 已達成 | `WindowSize`、`ListDetail`、`AdaptiveScaffold`；手機、平板、桌面三種寬度都有 golden 測試 |
| 測試 | 已達成 | 593 個 widget 測試、golden 測試，以及 3 個 integration_test 流程 |
| 程式碼生成 | 已達成 | 未使用的 freezed、json_serializable、riverpod_generator 已從 `pubspec.yaml` 移除 |
| 資料模型 | 可改進 | `fromJson` 全部手寫、沒有 `==`／`hashCode`，Riverpod 的 `select` 只能比對 identity。建議重要模型改用 freezed 或手寫 equality |
| 效能 | 大致良好 | 列表使用 builder 與分頁。課表格線的 `CustomPainter` 有 `shouldRepaint`。建議在投影模式與題組作答頁用 DevTools 量一次重建次數 |
| 套件版本 | 建議 | CI 已經有 npm audit；Flutter 端建議定期跑 `flutter pub outdated`，並在 CI 加 `dart pub audit`（等 Flutter 版本支援後） |

## 4. 原生 API 支援度

| 能力 | 現況 | 建議 |
| --- | --- | --- |
| 推播（FCM／APNs） | 已有程式碼，需要 Firebase 設定檔才會啟用 | 上線前補齊設定，並在模擬器以外的實機驗證 |
| 定位（GPS 點名） | geolocator，已有權限說明 | 補上「精確位置」關閉時的提示（iOS 14+ 的大概位置） |
| 相機／相簿 | image_picker，用於圖片題與作業 | 已足夠 |
| 檔案 | file_picker、自製 file_saver | 已足夠 |
| 安全儲存 | flutter_secure_storage（原生），Web 使用 cookie 或記憶體 | 已達成 |
| **Universal Links／App Links** | **沒有** | 啟用信、重設密碼、加課連結目前都在瀏覽器打開。建議設定 `apple-app-site-association` 與 `assetlinks.json` |
| **分享面板** | **沒有** | 加課碼、好友碼建議用系統分享（share_plus），比複製貼上方便 |
| **觸覺回饋** | **沒有** | 簽到成功、作答送出、抽中時加上 `HapticFeedback`，不需要新套件 |
| Sign in with Apple | 已接上：iOS 原生、Web（Apple JS），Android 不提供；登入、重新驗證、帳號綁定／解除都支援 | 待 Apple 開發者後台設定 App ID capability、Services ID，並填入 `APPLE_CLIENT_IDS`／`APPLE_SERVICES_ID` |
| 本地通知、桌面小工具 | 沒有 | 上課提醒、今日課表小工具（P3） |
| 生物辨識 | 沒有 | 不是必要。管理員改用 passkey（見下一節） |

## 5. 安全：對照 UniBooks 後尚未完成的項目

已完成的項目：
- 登入失敗鎖定改以「Email＋IP」計算。
- 重設信靜默限流。
- 密碼強度規則。
- 連結在寫入成功後才作廢。
- 刪除帳號。
- App 與管理後台的 HSTS／COOP。
- 管理後台 CSP 改用 hash，拿掉 `'unsafe-inline'`。
- CI 加上相依套件弱點掃描。
- 手機 Turnstile WebView 只允許連到 Cloudflare 與自家 API。

尚未完成：

| 優先 | 項目 |
| --- | --- |
| 已完成 | 管理員第二道驗證（passkey，SDD §22.16）。正式環境的 `ADMIN_PASSKEY_REQUIRED` 預設 0，管理員都註冊後改為 1 |
| 中 | App 端請求迴圈保護：同一端點短時間大量重送時暫停，並遵守 `Retry-After` |
| 已完成 | Apple／Google 登入驗證 nonce（Apple 必填；Google 在 token 帶 nonce 時比對） |
| 低 | 登出單一裝置後，該裝置的 access token 最多還有 15 分鐘有效（refresh family 撤銷未反映到 access token） |
