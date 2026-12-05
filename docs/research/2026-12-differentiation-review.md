# UniCou 差異化功能研究（2026-12-04）

> 依據：程式碼現況（`main`，12cce36）、`docs/01-feature-list.md`、`docs/research/2026-12-gap-and-ux-review.md`，以及同類產品公開資料（Zuvio、Slido、Mentimeter、Kahoot!、Wooclap、Poll Everywhere、iClicker、Top Hat、Nearpod、Gradescope、TronClass）。
> 決定：**UniCou 不接任何 LLM**（2026-12-04）。需要「智慧」的地方改用規則、統計或字串相似度。下列各項皆已確認值得做，已補進功能清單。
> 注意：競品功能多取自廠商頁面，未逐一實測；Zuvio 查不到 2025 年以後的新功能公告。

## 1. 先補完：已規劃但最該先做的 5 項

| 順序 | 項目 | 理由 |
|---|---|---|
| 1 | 作業評分（平時成績的「作業」改用得分率） | 目前作業沒有分數，平時成績只能用繳交率，期末一定被問 |
| 2 | 投影支援題組與考卷的每一題 | 目前只投影第一題（SDD §22.9），課堂上最容易看到的缺陷 |
| 3 | 單選「其他」與匯入題目（T-QST-13、T-QST-14） | 從 Zuvio 搬題的門檻；匯入時一併帶入題目標籤（T-QST-16） |
| 4 | 推播實機驗證、上課提醒、ICS 訂閱 | 程式多已具備，缺設定與驗證；學生每天的回訪入口 |
| 5 | 作答監控（T-EXAM-09、S-EXAM-03） | 考卷已上線，教師缺防弊依據；`activity_monitor.dart` 與預留 WS 事件可直接用 |

## 2. 新增功能（Zuvio 沒有）

| 功能 ID | 功能 | 競品 | 價值 | 成本 | 依賴的既有模組 |
|---|---|---|---|---|---|
| T-LIVE-18、S-LIVE-11 | 同儕教學兩輪投票＋信心度 | Peer Instruction；iClicker、Poll Everywhere 需手動兩次 | 高 | S | 單選／多選題、live DO |
| S-LIVE-12 | 錯題本與課後自主複習（不計分） | Kahoot 自學、Nearpod／Pear Deck 自主步調 | 中 | S–M | `responses.is_correct`、`explanation_file_id`、`services/stats/me.ts` |
| T-GRD-10、S-GRD-03 | 課後自動學習報告 | Top Hat、Slido 分析 | 中 | M | DO `session.ended`、`units/feedback.ts`、`units/qa.ts`、`queues/push.ts`；需先把 `live_feedback_trend` 存進 D1 |
| T-GRD-11 | 前後測成效報表 | Top Hat、Wooclap（無配對檢定） | 高 | S | 題組／考卷成績 |
| T-GRD-12、S-GRD-04 | 研究同意書與去識別化匯出 | 競品少見 | 高 | S | 匯出（`grades`、xlsx） |
| T-LIVE-19 | 課堂節奏時間軸（回饋、作答、提問同軸，「聽不懂」超標提示） | — | 中 | S | `live_console.dart`、`class_feedback.dart`、`units/feedback.ts` |
| T-QST-15 | LaTeX 數學式與程式碼區塊 | Mentimeter、Top Hat | 高 | S–M | 題目編輯器與作答顯示 |
| T-QST-16、T-GRD-13 | 題目標籤、核心能力對應與達成度報表 | Top Hat | 高 | M | 題庫、統計 |
| T-GRD-14 | 預警延伸補救練習（學生端以一般練習呈現） | — | 中 | M | `services/alerts/alerts.ts`、錯題本 |
| T-EXAM-10 | 問答題相似答案分群批改（字串相似度，不用 LLM） | Gradescope 答案分群 | 高 | M | `routes/exams.ts` 批改 |
| T-QST-17、S-LIVE-13 | 圖片熱點題與熱度圖 | Poll Everywhere、Wooclap | 中 | M | 題目附圖 |
| C-SYS-06 | 弱網作答佇列（本機暫存、恢復後補送，以伺服器時間判定） | Kahoot | 中 | M | 作答冪等鍵、`activity_monitor.dart` |
| T-ATT-11、S-ATT-04 | 藍牙近距簽到（不收 GPS 座標） | iClicker、TronClass 雷達點名 | 中 | M–L | 點名；Web 無法使用 |
| C-AUTH-09 | LTI 1.3 Advantage（嵌入 Moodle 等，成績回傳） | Wooclap、iClicker、Top Hat | 高（採購） | L | 校務 SSO、成績 |
| C-SYS-05 | 個資保存期限、自動清除與外洩通報流程 | 國際競品多為 GDPR 版 | 高（採購） | M | 管理後台；對應 2025-11 個資法修正 |

## 3. 不做

- **所有 LLM 功能**：AI 出題、開放題 AI 摘要分群、AI 批改建議、學生 AI 助理（已列入功能清單 §16）。
- **課中專注紀錄**（統計學生切出 App 的次數，類似 iClicker Focus）：價值低，有監控爭議。考卷期間的離開偵測仍由 T-EXAM-09 處理。

## 4. 建議順序

1. 第 1 節的 5 項。
2. S 級亮點：同儕教學兩輪投票、課堂節奏時間軸、前後測報表、研究同意與去識別化匯出。
3. 錯題本與課後報告（共用課後資料）。
4. 題目標籤與核心能力報表、分群批改、LaTeX。
5. 學校版：LTI 1.3、個資治理、藍牙簽到、弱網佇列、熱點題、預警補救。

## 主要來源

- Mentimeter 開放題摘要：https://help.mentimeter.com/en/articles/9546231-summarize-free-text-responses
- Wooclap Moodle（LTI 1.3）：https://www.wooclap.com/en/moodle/
- Top Hat Ace：https://tophat.com/features/ace-ai/
- iClicker 藍牙簽到：https://dts.ucla.edu/news/iclicker-enhancement-bluetooth-attendance-tracking
- Kahoot 自學：https://kahoot.com/blog/2025/09/19/new-ai-self-study-features/
- Gradescope 答案分群：https://guides.gradescope.com/hc/en-us/articles/24838908062093
- Poll Everywhere 圖片題：https://www.monash.edu/learning-teaching/teachhq/learning-technologies/poll-everywhere/how-to/use-poll-everywhere
- TronClass：https://apps.apple.com/tw/app/tronclass-%E6%9A%A2%E8%AA%B2/id973028199
- LTI 1.3 成績回傳：https://help.comptia.org/hc/en-us/articles/29155782118548-Moodle-LTI-Advantage-1-3-Grade-Score-Return
- 個資法修正重點：https://isms.thu.edu.tw/upload/isms/news_upload/個人資料保護法修正重點.pdf
