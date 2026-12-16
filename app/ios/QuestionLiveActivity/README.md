# 鎖定畫面「題目開放中」：iOS Widget Extension（試做）

這個資料夾是 Live Activity 在鎖定畫面和動態島上的樣子。Widget Extension target 還沒加進
`Runner.xcodeproj`，所以目前不會被編譯，也不會被封進 App。要試做時，在 Xcode 裡手動加一次：

1. File › New › Target › **Widget Extension**，名稱 `QuestionLiveActivity`，勾選 **Include Live Activity**，
   不勾 Configuration Intent。Xcode 產生的範例 Swift 檔刪掉，改把這個資料夾的
   `QuestionLiveActivityWidget.swift` 和 `Info.plist` 指給這個 target。
2. 把 `Runner/QuestionActivityAttributes.swift` 的 Target Membership 也勾上 `QuestionLiveActivity`
   （App 和 extension 必須用同一個型別，ActivityKit 才對得上）。
3. Extension 的 Deployment Target 設 16.2（Runner 維持 15.0；Runner 端的程式都有 `#available` 判斷）。
4. Bundle ID 用 `<Runner 的 Bundle ID>.QuestionLiveActivity`，簽章跟 Runner 同一個 Team。
5. App ID 要開 Push Notifications（現在推播已經有開）。伺服器用 FCM HTTP v1 的
   `apns.live_activity_token` 結束 Live Activity，Firebase 專案的 APNs 金鑰要是 .p8 auth key。

App 端要用 `--dart-define=LOCK_SCREEN_QUESTION=true` 建置才會啟用；沒有這個旗標時，Runner 只多一個
不會被呼叫的 MethodChannel。
