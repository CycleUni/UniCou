# Teacher course navigation: five groups and a self-explaining class page

Status: approved by the owner 2026-12-30. Direction (approach A) chosen the same day.

## Why

The school's library and information office expects that teachers who are new to UniCou will not find its features or
understand what they are for. No teacher has reported a problem yet. The owner does not want a separate simple mode:
every feature stays, there is one interface, and only its arrangement changes.

## Goals

- A new teacher finds a feature by asking "am I teaching, preparing, telling, or looking at results?"
- Class tools say what they do, in the place where they are used.
- The same feature is in the same place on a phone and on a computer.
- Weekly users need no more taps for what they do during class.

## Non-goals

- Students' screens, the top-level bar (Home / Courses / Practice / Timetable), the API and the database.
- Tours, tooltips, customisable tabs, usage-based ordering, a dashboard.

## Anti-goals

- 學生與成績 becoming three levels of tabs. A question on screen hiding every other tool. Any old link breaking.

## Approaches

1. **A. Group by moment of teaching (chosen).** Nine tabs become five. Existing teachers relearn once.
2. B. Keep the tabs and add an overview page. Nobody relearns, but it is a tenth tab one must think to open.
3. C. Better names and descriptions only. Cheapest; nine equal tabs remain.

Building A: keep every existing branch and URL and draw the groups over them in the course frame. New branches or one
merged page per group were rejected: they change paths or merge scroll state and unread handling.

## The five groups

| Group | Second level | Opens on |
| --- | --- | --- |
| 上課 | 課堂互動 (`live`), 點名 (`attendance`) | 課堂互動 |
| 評量 | 作業 (`assignments`), 題庫 (`activities`) | 作業 |
| 公告 | 公告 (`announcements`), 討論 (`discussions`) | 公告 |
| 學生與成績 | a list of pages (staff `hub`) | the list |
| 設定 | none (`settings`) | settings |

- Pressing a group always opens the page in the last column, so the result is predictable.
- The second level is a strip under the group's name that looks different from the segmented controls inside pages.
- 學生與成績 is a described list, on every window size; back from an entry returns to the list:
  1. 學生名單 (`roster`): 加入、匯入學生，管理助教
  2. 分組 (`roster/groups`): 分組作答與同儕互評使用
  3. 出缺席統計 (`stats/attendance`): 每位學生的出席、遲到與缺席
  4. 平時成績 (the grades view of `stats`; the view needs an address): 設定權重，查看總分
  5. 作答統計 (`stats`): 答題率、答對率與課後報告
  6. 學習預警 (`stats/alerts`): 需要關懷的學生
  7. 匯出 (`stats/exports`): 下載 CSV 或 Excel
- The staff `hub` therefore loses 題庫 and 設定, which have their own groups. A student's hub is unchanged.
- 邀請學生 stays in the course header on every page.

## The class page (上課 › 課堂互動)

> Revised the same day (SDD §22.111 describes what is built). With every tool described at all times the page still read as
> a list of features. Now: 快問快答 as the largest button with 開始點名 and 抽籤 beside it (below it on a phone), then the prepared questions; the other tools stand
> behind one entry and are described there. 提問牆 and 課堂回饋, when on, show a name and one number;
> everything else about them is one press on. Cost: switching them on or off, and projecting them, takes one more press. The text below is the first version.

One page with sections in a fixed order. A section with nothing to show is left out.

1. **Running now.** Attendance as one compact card (time left, count, 投影點名碼; pressing it opens 點名), then the
   chips to switch between open questions, then the open question's controls as today. A question that was just stopped
   is a row: title, state, 看結果.
2. **Start.** Two buttons with a line each: 快問快答 (primary), 開始點名.
3. **已備好的題目.** The first three ready questions, then 查看全部 (which also holds the drafts with 儲存並開放).
   With none: one line and 新增題目.
4. **課堂工具.** Always described, never collapsed.

| Name | Line | Action |
| --- | --- | --- |
| 快問快答 | 口頭出題，學生用手機選 A–D 或打字回答 | 立即出題 |
| 點名 | 學生用手機簽到，或由你逐一標記 | 開始點名 |
| 抽籤 | 隨機抽出學生或組別 | 抽籤 |
| 提問牆 | 學生匿名提問、互相按讚，可投影 | 開放提問 |
| 課堂回饋 | 學生隨時回報理解、不理解、太快或太慢 | 開始收集 |
| 30 秒理解度調查 | 問全班一次，限時 30 秒 | 開始 |
| 手機遙控投影 | 用手機控制教室電腦的投影畫面 | 開啟遙控 |
| 投影片提問 | 投影 PDF 講義，在任一頁直接出題 | 選擇講義 |

The first two rows are the Start buttons of section 2. 投影片提問 shows only where slides are switched on.

- While a question is open, sections 2–4 move into one labelled 其他課堂工具 button beside the question's controls (on a
  phone, in 更多). Drawing from there keeps knowing the open question, so drawing by answer still works.
- 提問牆 and 課堂回饋, when on, are one-line rows below the question; feedback starts collapsed.
- Stopping a question stays on 上課 instead of jumping to the question list. Settling never blocks the page.
- The question chips also show on `/live/{aid}`; today they disappear there.
- Attendance history, 排程點名 and 出缺席統計 stay reachable on 點名 while a sheet is open.
- Archived course: no start controls at all, including play on ready questions (still enabled today).

## Names

Kept, because current teachers and the documents use them: 點名, 快問快答, 抽籤, 提問牆, 課堂回饋, 作業, 公告, 討論,
題庫. Changed for staff: 即時 → 課堂互動 (students keep 即時), 即時控制台 → 作答畫面,
可開放作答的題目 → 已備好的題目. English is written with each.

## Badges

- 公告: the sum on the group, each count on its strip entry. Opening the group must not mark discussions as read.
- 上課: a dot while attendance or a question is open and the teacher is on another group.
- 學生與成績: expiring invitations, repeated on 學生名單.

## Links and moving over

- Every existing URL works and selects the right group and entry: push, inbox, MCP links, the page restored after an
  update. The route path contract test passes unchanged.
- No notice about the change: the five names say what they hold (a dismissible line was built and taken out again).
- Copy that names a place is corrected in the same release: `liveNoReady`, `remoteNothing`, the onboarding hints, the
  teacher FAQ, `hwReleaseGradeHidden`, `emptyRosterHint`. The SDD (§16.4, §16.5 and naming) follows.
- Number-key shortcuts follow the new order.
- Released between semesters.

## Order of work

1. The class page, with its fixes. Useful alone, no navigation change.
2. The five groups, the list page, badges, the notice, copy and documents.

Before step 2 is released, two or three teachers who have never used UniCou try, unaided: start attendance, write an
exam, see who was absent. A group in which someone gets lost is renamed or rearranged first.

## Left to the builder

Look of the strip and cards within the existing components, keys, test layout, exact English copy.

## Checks

Widget tests for both roles at 360, 390 and 1280 px and with large text; student frames unchanged; every old path
selects the right group; combined states (attendance + question + wall + feedback), just stopped, several open,
archived, TA, sample course; then the full list in `CLAUDE.md` before any push.
