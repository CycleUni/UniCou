# Class Page Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** The teacher's class page (`/courses/{cid}/live`) explains every class tool where it is used, and keeps them reachable while a question is open.

**Architecture:** `_IdlePanel` in `live_console.dart` becomes a `ClassPage` of its own, built from small files (start actions, ready questions, tool rows). `LiveConsole` still chooses between that page and `ActivityConsole`; the same tool rows open in a sheet from the console. Tabs, routes, API and database do not change.

**Tech Stack:** Flutter 3.50.4, Riverpod, go_router, the app's own `shared/ui` components, `flutter gen-l10n`.

**Spec:** `docs/superpowers/specs/2026-12-30-teacher-course-navigation-design.md` ("The class page", "Names"; step 1 of "Order of work"). Grouping the tabs, their labels (即時 → 課堂互動), badges and the notice to existing teachers are step 2 and are not in this plan.

## Global Constraints

- Students' screens do not change. `StudentLivePage` is not touched.
- No route is added, removed or renamed; `test/core/routing/route_paths_test.dart` passes unmodified.
- At most one primary button on a screen (`docs/superpowers/specs/2026-12-27-grouped-actions-design.md`, rule 1).
- Every string goes in `lib/l10n/app_zh.arb` and `lib/l10n/app_en.arb`; run `flutter gen-l10n` and commit `lib/l10n/gen`.
- Descriptions are always visible: never collapsed, never hidden after use.
- An archived course offers no control that starts something.
- Keep existing widget keys unless a task names a new one. Tests may be updated for moved controls, never weakened or deleted.
- Run commands from `app/`. Code, comments and commits in English.

## Decisions where the spec leaves room

- 查看全部 opens the full lists in place, so no route is needed.
- On two panes the running strips stay above the console, which fills the height; on one pane they go below the question.
- The other-tools sheet leaves out 抽籤: the console's own 抽籤 beside it already knows the open question.

## Review Focus

- Text scale 1.3 at 320 px: descriptions wrap, no overflow, every button reachable (Task 1).
- Pressing a start button twice quickly creates one question or one sheet (Task 1).
- Another teacher stops the question this teacher is looking at: the console stays on it (Task 3).
- The close fails after returning to the class page: the row says so and offers a retry (Task 3).
- The tools sheet is open when the question ends or the course is archived: no crash, no stale start button (Task 4).

---

### Task 1: The class page with described tools

**Files:**
- Create: `lib/features/live/quick_question.dart`, `lib/features/live/ready_questions.dart`, `lib/features/live/class_tools.dart`, `lib/features/live/class_page.dart`
- Modify: `lib/features/live/live_console.dart` (remove `_IdlePanel`), `lib/features/attendance/attendance_shortcut.dart`, `lib/features/live/projector_remote_page.dart` (remove `RemoteEntry`), `lib/features/live/class_feedback.dart`, `lib/features/live/qa_wall.dart`, both `.arb` files
- Test: create `test/features/live/class_page_test.dart`; update `console_test.dart`, `console_ext_test.dart`, `class_feedback_test.dart`, `qa_wall_test.dart`, `pulse_test.dart`, `projector_remote_test.dart`, `test/features/attendance/attendance_shortcut_test.dart`, `test/features/slides/slides_test.dart`

**Interfaces — Produces:**
- `Future<String?> startQuickQuestion(BuildContext context, WidgetRef ref, String courseId)`: today's `_quick`; the new activity's id, null when cancelled; throws the API error.
- `Future<void> startAttendance(BuildContext context, WidgetRef ref, String courseId)`: today's `AttendanceShortcut._start`.
- `class ReadyQuestions extends ConsumerStatefulWidget { const ReadyQuestions({super.key, required this.courseId, this.onOpened}); final String courseId; final VoidCallback? onOpened; }`: a box widget holding the paging, play, save-and-play and error handling of `_IdlePanelState`. `onOpened` runs just before navigating to an opened question.
- `class ClassTools extends ConsumerWidget { const ClassTools({super.key, required this.courseId, this.draw = true, this.onLeave}); }`: the rows of section 4. `onLeave` runs before a row navigates.
- `class ClassStart extends ConsumerStatefulWidget { const ClassStart({super.key, required this.courseId, this.onLeave}); }`: the two start buttons and their error.
- `class ClassPage extends StatelessWidget { const ClassPage({super.key, required this.courseId, this.header = const []}); }`: sections in the spec's order in one scroll view; `header` is section 1.

**Copy** (zh / en). Reuse existing keys for names: `liveQuickTitle`, `attStart`, `drawTitle`, `qaTitle`, `feedbackTitle`, `pulseButton`, `remoteEntry`, `slidesEntry`.

| Key | zh | en |
| --- | --- | --- |
| `classTools` | 課堂工具 | Class tools |
| `classQuickHint` | 口頭出題，學生用手機選 A–D 或打字回答 | Ask aloud; students pick A–D or type on their phones |
| `classAttendanceHint` | 學生用手機簽到，或由你逐一標記 | Students check in on their phones, or you mark them |
| `classDrawHint` | 隨機抽出學生或組別 | Pick students or groups at random |
| `classQaHint` | 學生匿名提問、互相按讚，可投影 | Students ask anonymously and upvote; can be projected |
| `classQaOpen` | 開放提問 | Open |
| `classFeedbackHint` | 學生隨時回報理解、不理解、太快或太慢 | Students say any time: got it, lost, too fast, too slow |
| `classFeedbackOpen` | 開始收集 | Start |
| `classPulseHint` | 限時 30 秒，快速了解全班狀況 | A 30-second check of the whole class |
| `classPulseStart` | 開始 | Start |
| `classRemoteHint` | 用手機控制教室電腦的投影畫面 | Control the classroom projector from your phone |
| `classRemoteOpen` | 開啟遙控 | Open remote |
| `classSlidesHint` | 投影 PDF 講義，在任一頁直接出題 | Project PDF slides and ask on any page |
| `classSlidesOpen` | 選擇講義 | Choose slides |
| `classReadyAll` | 查看全部 | Show all |
| `liveReadyToPlay` (change) | 已備好的題目 | Prepared questions |
| `liveNoReady` (change) | 尚無備好的題目。先新增，上課時即可直接開放。 | No prepared questions yet. Add one now and open it in class. |
| `actOpenConsole` (change) | 作答畫面 | Answer screen |

Button of 新增題目: the existing `actNew`. `liveNothingPlaying` is removed with its heading.

- [ ] **Step 1: Write the failing tests** in `class_page_test.dart`, with `staffApi` / `connectLive` as in `console_test.dart`:

```dart
testWidgets('every tool says what it does; start buttons first, then prepared questions, then tools', (tester) async {
  // 390x844, nothing running
  for (final t in ['口頭出題，學生用手機選 A–D 或打字回答', '學生用手機簽到，或由你逐一標記', '隨機抽出學生或組別',
      '學生匿名提問、互相按讚，可投影', '學生隨時回報理解、不理解、太快或太慢', '限時 30 秒，快速了解全班狀況',
      '用手機控制教室電腦的投影畫面']) {
    expect(find.text(t), findsOneWidget);
  }
  expect(top('quick-question'), lessThan(top('ready-q1')));   // top(key) = tester.getTopLeft(...).dy
  expect(top('ready-q1'), lessThan(top('draw-open')));
  expect(find.byKey(const ValueKey('tool-slides')), findsNothing); // slides switched off
});
testWidgets('three prepared questions, then all of them and the drafts on request', (tester) async {
  // 5 ready + 1 draft
  expect(find.byKey(const ValueKey('ready-q4')), findsNothing);
  expect(find.byKey(const ValueKey('draft-d1')), findsNothing);
  await tapKey(tester, 'ready-all');
  expect(find.byKey(const ValueKey('ready-q5')), findsOneWidget);
  expect(find.byKey(const ValueKey('draft-d1')), findsOneWidget);
});
testWidgets('only drafts: "show all" is still offered', ...);          // ready-all findsOneWidget
testWidgets('no question at all: one line and a way to add one', ...); // no-ready; tap no-ready-add → currentPath '/courses/c1/activities'
testWidgets('archived: nothing can be started', ...);
  // findsNothing: quick-question, live-start-attendance, play-q1, draw-open, tool-qa, tool-feedback, pulse-start, live-remote
testWidgets('two quick presses create one question', ...);             // one POST /courses/c1/quick
testWidgets('text scale 1.3 at 320 px: no overflow', ...);             // takeException() isNull after scrolling to the last tool
```

- [ ] **Step 2: Run** `flutter test test/features/live/class_page_test.dart`. Expected: FAIL (texts and keys not found).
- [ ] **Step 3: Move `_quick` and `_start`** into `startQuickQuestion` and `startAttendance`; callers own busy state and error display. `AttendanceShortcut` keeps only its running banner.
- [ ] **Step 4: Implement `ReadyQuestions`.** First three ready rows; key `ready-all` expands to every page plus drafts, shown when there are more than three ready questions, more pages, or any draft. Keep the first-page requests (one `ready`, one `draft`) and the refresh on return. Play is absent on archived courses. Paging while expanded: a `PagedListView`-style tail that loads the next page when built.
- [ ] **Step 5: Implement `ClassTools` and `ClassStart`.** A row is `URow(threeLine: true)` with icon, name, description and a secondary button; the button moves under the text where `uStacksActions(context)`. Button keys: `draw-open`, `tool-qa`, `tool-feedback`, `pulse-start`, `live-remote`, `live-slides`; row key for slides `tool-slides`. Move the open/start calls (with optimistic state and rollback) of `FeedbackStrip` and `QaStrip` into `Future<void> openFeedback(...)`, `startPulse(...)`, `openQa(...)` `(BuildContext, WidgetRef, String courseId)` in their own files, used by both. A tool already on shows its running strip and no row.
- [ ] **Step 6: Implement `ClassPage`**, use it in `LiveConsole` for the idle state and delete `_IdlePanel` and `RemoteEntry`. `FeedbackStrip` returns nothing unless `feedback.open || pulse.endsAt != null || pulse.results.isNotEmpty`; `QaStrip` nothing unless open or it has questions.
- [ ] **Step 7: Update the listed existing tests** to the new places: `feedback-switch` → `tool-feedback`, `qa-switch` (off) → `tool-qa`, `nothing-playing` → `class-page` (key of the page's scroll view), the phone no-ready hint → the new copy. In the 360 px width test compare the button's left edge with the 已備好的題目 heading.
- [ ] **Step 8: Run** `flutter gen-l10n && dart run tool/check_l10n.dart && flutter test test/features/live test/features/attendance test/features/slides`. Expected: PASS.
- [ ] **Step 9: Commit** `feat(app): the class page says what each tool does`.

### Task 2: What is running, in a fixed order

**Files:**
- Modify: `lib/features/live/live_console.dart`, `lib/features/peer/` (the `PeerConsole` file), `lib/features/live/class_feedback.dart`, `lib/features/attendance/attendance_shortcut.dart`
- Test: `test/features/live/class_page_test.dart`, `test/features/attendance/attendance_shortcut_test.dart`, `test/features/live/class_feedback_test.dart`

**Interfaces — Produces:**
- `class AttendanceRunningCard extends ConsumerWidget { const AttendanceRunningCard({super.key, required this.courseId}); }` replaces `AttendanceShortcut`; nothing when no sheet is open.
- `ActivityConsole` and `PeerConsole` gain `final List<Widget> scrollFooter;` (default `const []`), placed after their last section on one pane.

- [ ] **Step 1: Write the failing tests:**

```dart
testWidgets('attendance card: time left, count, code on the projector', (tester) async {
  // liveSheet(code: true, counts: {'on_time': 30, 'late': 2, 'leave': 0, 'absent': 28, 'out_of_range': 0, 'roster': 60})
  final card = find.byKey(const ValueKey('attendance-running'));
  expect(find.descendant(of: card, matching: find.text('32／60')), findsOneWidget);
  expect(find.descendant(of: card, matching: find.byType(Countdown)), findsOneWidget);
  await tapKey(tester, 'running-show-code');                 // → '/courses/c1/attendance/a1/code'
});
testWidgets('no code on the sheet: no code button', ...);
testWidgets('everything running on a phone: attendance, question, Q&A, feedback, in that order', (tester) async {
  expect(top('attendance-running'), lessThan(top('vote-bars')));
  expect(top('vote-bars'), lessThan(top('qa-strip')));
  expect(top('qa-strip'), lessThan(top('feedback-strip')));
  expect(find.byKey(const ValueKey('feedback-row-lost')), findsNothing); // collapsed
});
testWidgets('two open questions: the chips stay after picking one', ...);
  // at /courses/c1/live/q1 both pick-q1 (selected) and pick-q2 are found; tap pick-q2 → '/courses/c1/live/q2'
```

- [ ] **Step 2: Run** the two test files. Expected: FAIL.
- [ ] **Step 3: Implement.** Count is `on_time + late` over `roster`; without counts, only the time. Copy key `classCheckedIn`: `{n}／{total}` in both languages, semantics label `已簽到 {n} 人，共 {total} 人` / `{n} of {total} checked in`. The card keeps `go-attendance`. `_FeedbackStripState._expanded` starts `false`; `feedback-expand` still opens it. Drop the `activityId == null` condition on the chips. Header = connection banner, attendance card, chips; footer = Q&A, feedback; on two panes all of them stay above.
- [ ] **Step 4: Run** `flutter test test/features/live test/features/attendance test/features/peer`. Expected: PASS after `class_feedback_test.dart` taps `feedback-expand` before reading the rows.
- [ ] **Step 5: Commit** `feat(app): the class page keeps what is running in one order`.

### Task 3: Stopping a question stays on the class page

**Files:**
- Create: `lib/features/live/just_stopped.dart`
- Modify: `lib/features/live/live_console.dart` (`_stop`, `_LiveConsoleState.build`), `.arb` files
- Test: `test/features/live/class_page_test.dart`; update `console_test.dart` (controls), `test/features/exam/exam_windows_test.dart` (class period stop)

**Interfaces — Produces:**
- `final justStoppedProvider = NotifierProvider.family<JustStopped, ({String id, String title})?, String>(JustStopped.new);` by course id, with `void stopped(String id, String title)` and `void clear()`.
- `class JustStoppedRow extends ConsumerWidget { const JustStoppedRow({super.key, required this.courseId}); }` in section 1, key `just-stopped-<id>`.

- [ ] **Step 1: Write the failing tests:**

```dart
testWidgets('stop: back on the class page, with the way to its results and the other tools', (tester) async {
  // from /courses/c1/live/q1: live-stop, confirm-ok
  expect(currentPath(c), '/courses/c1/live');
  expect(find.byKey(const ValueKey('just-stopped-q1')), findsOneWidget);
  expect(find.text('結算中…'), findsWidgets);
  expect(find.byKey(const ValueKey('quick-question')), findsOneWidget);
  // push activity.closed, activity.settled
  expect(find.text('結算中…'), findsNothing);
  await tapKey(tester, 'stopped-results');
  expect(currentPath(c), '/courses/c1/live/q1');
});
testWidgets('stop fails: the row says so and retries', ...);   // close answers 500 → '結算失敗' copy of actStatusSettleFailed, tap stopped-retry → second POST close
testWidgets('another teacher stops it: the console stays on the question', ...); // only push activity.closed; live-bottom-bar stays, no just-stopped row
testWidgets('stopping one of two open questions goes on with the other', ...);   // q2's console shows
testWidgets('exam whose extensions still run: its console comes back', ...);     // event keeps phase open
```

- [ ] **Step 2: Run.** Expected: FAIL (path is `/courses/c1/activities`).
- [ ] **Step 3: Implement.** Both `router.go('.../activities')` calls in `_stop` become `justStopped.stopped(aid, title)` then `router.go('/courses/$courseId/live')`. In `LiveConsole.build`, read the value with `watch` (not `listen`: listeners pause behind another tab): when `_last` equals its id and that activity is not open, treat `_last` as null. The row shows `actStatusSettling`, or `actStatusSettleFailed` with `stopped-retry` calling `retrySettlement`, or `actStatusClosed`; and `stopped-results` 看結果 / See results (key `classSeeResults`). Clear the value when any question opens. The undo toast is unchanged.
- [ ] **Step 4: Run** `flutter test test/features/live test/features/exam`. Expected: PASS after the two listed tests expect the class page instead of the question list.
- [ ] **Step 5: Commit** `feat(app): stopping a question stays on the class page`.

### Task 4: Other tools while a question is on screen

**Files:**
- Modify: `lib/features/live/class_tools.dart`, `lib/features/live/live_console.dart` (`_controls`), the `PeerConsole` file, `.arb` files
- Test: `test/features/live/class_page_test.dart`

**Interfaces — Consumes:** `ClassStart`, `ReadyQuestions`, `ClassTools` (Task 1). **Produces:** `Future<void> showClassTools(BuildContext context, String courseId)`.

- [ ] **Step 1: Write the failing tests:**

```dart
testWidgets('phone, question open: 更多 → 其他課堂工具 → a prepared question opens', (tester) async {
  await tapKey(tester, 'live-more');
  await tapKey(tester, 'live-other-tools');
  expect(find.byKey(const ValueKey('class-tools-sheet')), findsOneWidget);
  expect(find.byKey(const ValueKey('quick-question')), findsOneWidget);
  expect(find.byKey(const ValueKey('draw-open')), findsNothing);
  await tapKey(tester, 'play-q2');
  expect(find.byKey(const ValueKey('class-tools-sheet')), findsNothing);
  expect(currentPath(c), '/courses/c1/live/q2');
});
testWidgets('computer: one press away, beside the console tools', ...);          // 1280x900, no live-more needed
testWidgets('attendance started from the sheet: sheet closes, card shows', ...);
testWidgets('the question ends while the sheet is open: no error', ...);          // push closed + settled; takeException isNull
testWidgets('course archived while the sheet is open: it closes', ...);           // push course.archived; class-tools-sheet findsNothing
```

- [ ] **Step 2: Run.** Expected: FAIL (`live-other-tools` not found).
- [ ] **Step 3: Implement.** `showUSheet` with the three widgets in one scroll view, `draw: false`, every `onLeave`/`onOpened` closing the sheet first. The sheet watches `courseArchivedProvider` and closes itself. The button goes last in the `live-group-tools` group, hidden on archived courses; copy key `classOtherTools`: 其他課堂工具 / Other class tools.
- [ ] **Step 4: Run** `flutter test test/features/live test/features/peer`. Expected: PASS.
- [ ] **Step 5: Commit** `feat(app): class tools stay in reach while a question is open`.

### Task 5: Past attendance while a sheet is open

**Files:**
- Modify: `lib/features/attendance/attendance_console.dart`, `.arb` files
- Test: `test/features/attendance/console_test.dart`

- [ ] **Step 1: Write the failing test:**

```dart
testWidgets('a sheet is open: schedules, summary and past sheets can still be reached', (tester) async {
  expect(find.byKey(const ValueKey('live-sheet')), findsOneWidget);
  expect(find.byKey(const ValueKey('attendance-schedules')), findsOneWidget);
  expect(find.byKey(const ValueKey('attendance-summary')), findsOneWidget);
  await tapKey(tester, 'attendance-view-history');
  expect(find.byKey(const ValueKey('live-sheet')), findsNothing);
  // the row of sheet 'old' (AttendanceSheetRow) is shown; tapping it opens '/courses/c1/attendance/old'
  await tapKey(tester, 'attendance-view-current');
  expect(find.byKey(const ValueKey('live-sheet')), findsOneWidget);
});
```

- [ ] **Step 2: Run** `flutter test test/features/attendance/console_test.dart`. Expected: FAIL.
- [ ] **Step 3: Implement.** The two secondary buttons always show; `attendance-schedules` and `attendance-summary` keep their behaviour. While a sheet is open a `USegmented` above the content switches 進行中 / Now (`attViewCurrent`) and 過去紀錄 / Past sheets (`attViewHistory`); a newly opened sheet selects 進行中. No start button while one is open.
- [ ] **Step 4: Run** `flutter test test/features/attendance`. Expected: PASS.
- [ ] **Step 5: Commit** `feat(app): past attendance stays in reach while a sheet is open`.

### Task 6: Documents and a look at every state

**Files:**
- Modify: `docs/02-SDD.md` (a new §22 entry; correct §22.107 and the class feedback, Q&A, remote and slides entries where they place the controls)

- [ ] **Step 1: Write the SDD entry** in Traditional Chinese: section order, tool rows, what replaces them while a question is open, where stopping leads, keys of the new strings.
- [ ] **Step 2: Look at it** in the demo build with Playwright, zh and en, at 360, 390 and 1280 px, light and dark: nothing running; no questions; attendance + question + Q&A + feedback; just stopped; archived. Fix overlaps, cut text and a start section that does not fit the first screen at 390x844.
- [ ] **Step 3: Run the `app/` group** of `CLAUDE.md` "Before pushing". Expected: every command exits 0. Regenerate no golden without looking at it.
- [ ] **Step 4: Commit** `docs: the class page in the SDD`.
