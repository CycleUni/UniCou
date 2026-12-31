# 鎖定畫面「題目開放中」：iOS Widget Extension（試做）

這個資料夾是 Live Activity 在鎖定畫面和動態島上的樣子。`Runner.xcodeproj` 的 `QuestionLiveActivity` target 會編譯它，並封進
`Runner.app/PlugIns/`。

- `Runner/QuestionActivityAttributes.swift` 同時屬於 Runner 和這個 target（App 和 extension 必須用同一個型別，ActivityKit 才對得上）。
- Extension 的 Deployment Target 是 16.2（Runner 維持 15.0；Runner 端的程式都有 `#available` 判斷）。
- 版本號跟 Runner 一樣取自 `pubspec.yaml`（`FLUTTER_BUILD_NAME`、`FLUTTER_BUILD_NUMBER`）；兩者應保持一致。
- Bundle ID 是 `com.cycleuni.unicou.QuestionLiveActivity`，簽章跟 Runner 同一個 Team。上架用的描述檔由 Xcode 自動簽章產生
  （`-allowProvisioningUpdates`），第一次發佈前要確認這個 App ID 建得出來。
- 伺服器用 FCM HTTP v1 的 `apns.live_activity_token` 結束 Live Activity，Firebase 專案的 APNs 金鑰要是 .p8 auth key。

App 端要用 `--dart-define=LOCK_SCREEN_QUESTION=true` 建置才會啟用；沒有這個旗標時，extension 仍在 App 裡，但不會有 Live
Activity 開始。

在模擬器上試：以上面的旗標建置，學生開「課堂」分頁看到一題開放中的題目後回到主畫面。動態島要用有動態島的機型；`simctl io screenshot`
的截圖不含動態島，要看模擬器視窗本身。
