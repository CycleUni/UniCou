# Store listing

What the App Store and Google Play pages of UniCou say, and how their pictures are made. For the App Store, change the text here first,
then in the console; Google Play's descriptions are kept in Play Console. Building and uploading the app itself is in `app/README.md` (上架打包).

| | App Store Connect | Play Console |
|---|---|---|
| App | Apple ID 6848711651, SKU `unicou-ios` | `com.cycleuni.unicou` |
| Name | UniCou - 課程即時互動系統 | zh-TW, zh-HK: the same; en-US: UniCou - Live Class Platform |
| Subtitle / short description | 點名、即時作答、課表 | zh-TW, zh-HK: 大學課堂點名、即時作答與課表，一個 App 搞定。 en-US: Attendance, live quizzes and timetables for college classes. |
| Category | Education | Education |
| Primary language | Chinese (Traditional) | English (en-US), with zh-TW and zh-HK translations |
| Support / website | https://unicou.app/about/ | https://unicou.app, support@unicou.app |
| Privacy policy | https://unicou.app/about/privacy | the same |
| Account deletion page | in the app | https://unicou.app/about/delete-account |
| Copyright | 2026 CycleUni | |

Limits (Apple and Google help pages, read 2026-12-25): App Store name and subtitle 30 characters, promotional text 170,
description 4000, keywords 100 bytes, review notes 4000 bytes. Play name 30, short description 80, full description 4000.

## Promotional text (App Store)

上課一個 App 就夠：按一下簽到，題目開放馬上作答，課表、作業與成績都在手機上。

## Keywords (App Store)

`點名,簽到,課堂互動,即時作答,課表,大學,出缺席,作業,考試,測驗,老師,學生`

## Description (App Store)

Google Play has its own full descriptions in en-US, zh-TW and zh-HK, kept in the console.

```text
UniCou 是給大專院校師生的課堂互動工具。老師開課、點名、出題，學生用手機簽到、作答，下課後的紀錄都留在同一個地方。

【學生】
• 簽到：老師開始點名後，按一下就完成，也能查看自己的出缺席
• 即時作答：老師開放題目，手機上馬上出現，支援單選、多選、問答與圖片作答
• 課表：加入的課程自動排進每週課表，也可以和好友互看
• 作業與考試：看期限、繳交檔案、查看老師公布的成績與回饋
• 複習：答錯的題目整理好，安排時間再練一次
• 通知：公告、作業與題目開放時提醒你

【老師】
• 點名：快速點名、驗證碼、GPS 範圍與手動登記，是否出席由你確認
• 提問：作答結果即時更新，可以投影、抽籤、分組與互評
• 考卷：選擇題自動批改，可打亂題序與選項，也能個別延時與補考
• 課務：公告、作業收件與評分、課程討論區
• 成績：出缺席、作答結果與成績匯出為 CSV 或 Excel

【隱私】
• 只有老師開啟 GPS 點名時，App 才會在你按下簽到的那一刻讀取一次位置，不在背景追蹤
• 可以檢舉不當內容、封鎖其他使用者
• 可以下載自己的資料，也可以隨時刪除帳號

使用 UniCou 需要 CycleUni 帳號，可以用 Apple、Google、Email 或通行密鑰登入。開設課程需要先申請教師身分。

使用說明：https://unicou.app/about/
隱私權聲明：https://unicou.app/about/privacy
聯絡我們：support@unicou.app
```

## Notes for App Review

The review accounts, a teacher and a student, are CycleUni accounts with a password and without two-step sign-in, in a
course with content. Their passwords are only in App Store Connect and Play Console (Sign in details), never here. App
Store Connect has fields for one account: the teacher's goes there, the student's at the end of the notes.

```text
UniCou is a classroom tool for universities in Taiwan. The interface is in Traditional Chinese and English (Profile > Language).

SIGN-IN: UniCou uses CycleUni accounts. On the sign-in page choose the CycleUni account button and enter the email and password above on the web page that opens. The account above is a teacher. A student account is at the end of these notes, to see the other side of a class.

ATTENDANCE WITH LOCATION: location is read once, only when a teacher has started a GPS roll call and the student taps Check in. The teacher sees where the check-in was made on a map; other students do not. A location far from the classroom does not block the check-in; it is only marked for the teacher to review.

CAMERA / PHOTOS: photo answers, assignment uploads, and scanning roll-call QR codes and friend passes.

USER CONTENT: posts in course discussions can be reported and their authors blocked from the menu on each post; blocked people are listed under Profile > Privacy. Teachers and platform staff handle the reports. Contact: support@unicou.app.

ACCOUNT DELETION: Profile > Sign-in & security > Delete account opens the deletion section of the account center. Please do not delete the review accounts.

There are no purchases, subscriptions or ads.

STUDENT ACCOUNT: review.student@unicou.app
Password: (only in App Store Connect)
```

## Pictures

The real app on the demo course (`lib/demo/`, made-up people, no network). `app/tool/store_shots/main.dart` opens it on
one page; `shoot_ios.sh` and `shoot_android.sh` say how to build it and take the pictures.

| Set | Device | Pixels |
|---|---|---|
| iPhone (required size) | iPhone 18 Pro simulator | 1206 x 2622 |
| iPhone, large (optional, Media Manager) | iPhone 18 Pro Max simulator | 1320 x 2868 |
| iPad | iPad Pro 13-inch simulator | 2064 x 2752 |
| iPhone Duo | simulator, closed (`DISPLAY_ID=1`) and open (`DISPLAY_ID=3`) | 1398 x 2034, 2853 x 2007 |
| Play phone | emulator at 1080x1920, 400 dpi | 1080 x 1920 |
| Play tablet | Pixel Tablet emulator at 2560x1440, 320 dpi | 2560 x 1440 |
| Play foldable, open 1:1 | Pixel 10 Pro Fold emulator at 2076x2076, 390 dpi | 2076 x 2076 |
| Play foldable, open 4:3 | the same at 2152x1614, 390 dpi | 2152 x 1614 |
| Play foldable, outer screen 10:16 | the same at 1080x1728, 420 dpi | 1080 x 1728 |

Pictures are uploaded for the default Play language only; the translations fall back to them. The same tablet set is
used for the 7-inch and the 10-inch slots. The icon and the 1024 x 500 feature graphic are already in the Play asset
library.
