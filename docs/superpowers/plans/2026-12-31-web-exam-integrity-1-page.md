# Web exam integrity, part 1 (the page): implementation plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** cover the paper on lost focus, watermark it, print it blank, record printing, dropped text, several screens and per-question
activity, and let a teacher lift these limits for one student or, for the cover, for everyone.

**Architecture:** two new exam settings beside `monitor`; the server sends each student their *effective* settings, so the App needs no
exemption logic. The cover is a second reason inside the existing full-screen cover. New records use the existing monitor endpoint.

**Tech Stack:** Cloudflare Worker (Hono, Zod, Drizzle, Postgres, Vitest); Flutter (Riverpod, `package:web`).

**Spec:** `docs/superpowers/specs/2026-12-31-web-exam-integrity-design.md`, delivery part 1 (section 2, "Students without limits", "Data").

**Not in this part:** entry code, network, `outside_network`, one device, paged paper, answer pairs, "skip the entry check".

## Global Constraints

- Nothing here takes off points, hands in, ends an exam or blocks saving. Time and drafts run on under the cover.
- An exam that stores none of the new settings behaves as today: missing reads as `false`. Existing exam tests pass unchanged.
- Settings are writable in `draft` / `ready` only; while `open`, `cover_on_blur` alone can go from `true` to `false`.
- Cover and watermark act only with `monitor` on. No cover in an exam-only session (SEB, Take a Test) or on phones' native Apps.
- Focus loss under **300 ms** never covers. UniCou's own picker is excused for 2 minutes (`ownPickerExcuses`).
- `print` is suspicious; a drop counts as a paste; `multi_screen`, `blur` and per-question activity are never suspicious.
- No Durable Object write per signal. Per-question activity is one row per student and device and does not count towards the 500 cap.
- Code, comments and docs in English; Chinese docs stay Chinese. Every string goes in `app_zh.arb` and `app_en.arb`; `app_zh_TW.arb` stays empty (it inherits).
- New switches have a title only, no subtitle.
- Run a single API test with `npx vitest run <file>` in `api/` (needs Postgres); a single App test with `flutter test <file>` in `app/`.

## Review Focus

1. A student returns by clicking on an option: the click only uncovers, the answer stays (Task 5).
2. The teacher turns the cover off, or lifts limits for a student, while that student is covered: the paper is back without a reload (Task 5).
3. Focus and full screen are both lost: one cover, with the full-screen button; regaining focus alone does not uncover (Task 5).
4. The time ends while covered: what was written is handed in (Task 5).
5. A reload in mid-exam: per-question totals go on from where they were, they do not restart (Task 8).

---

### Task 1: storage

**Files:**
- Create: `api/src/db/migrations/0041_exam_page_protection.sql`, `0042_exam_page_protection_validate.sql` (the next free numbers if these are gone)
- Modify: `api/src/db/schema.ts`; `api/src/jobs/{cleanup,purgeCourses,deletedData}.ts`; `api/src/services/accounts/{linking,mergeShared,deletion,dataExport}.ts`
- Test: `api/test/jobs/purgeCourses.test.ts`, `api/test/jobs/deletedData.test.ts`, `api/test/routes/mergeShared.test.ts`

**Interfaces — Produces:** Drizzle tables `examStudentRules`, `examItemActivity`; `MONITOR_SIGNAL_KINDS` with `print`, `multi_screen`;
`MONITOR_CLIPBOARD_ACTIONS` with `drop`.

- [ ] **Step 1: write the migration.** Expand only, by the rules in `docs/database.md` (types of new columns, wider CHECKs). `SET LOCAL lock_timeout = '5s';` first.

```sql
CREATE TABLE exam_student_rules (
  activity_id TEXT NOT NULL REFERENCES activities (id) ON DELETE CASCADE,
  user_id     TEXT NOT NULL REFERENCES users (id) ON DELETE CASCADE,
  no_limits   BOOLEAN NOT NULL DEFAULT false,
  set_by      TEXT NOT NULL,
  set_at      TIMESTAMPTZ NOT NULL DEFAULT now(),
  PRIMARY KEY (activity_id, user_id)
);
CREATE TABLE exam_item_activity (
  activity_id   TEXT NOT NULL REFERENCES activities (id) ON DELETE CASCADE,
  run_no        BIGINT NOT NULL,
  user_id       TEXT NOT NULL REFERENCES users (id) ON DELETE CASCADE,
  device_id     TEXT NOT NULL,
  totals        JSONB NOT NULL,  -- {"<item id>": [active ms, changes]}
  total_ms      BIGINT NOT NULL CHECK (total_ms >= 0),
  total_changes BIGINT NOT NULL CHECK (total_changes >= 0),
  received_at   TIMESTAMPTZ NOT NULL,
  PRIMARY KEY (activity_id, run_no, user_id, device_id)
);
CREATE INDEX ix_exam_item_activity_user ON exam_item_activity (user_id);
CREATE INDEX ix_exam_student_rules_user ON exam_student_rules (user_id);
```

  Then drop and re-add `exam_monitor_signals_kind_check` and `exam_monitor_signals_action_check` with the new values added, both `NOT VALID`;
  0042 holds the two `VALIDATE CONSTRAINT` (pattern: 0024 and 0025).
- [ ] **Step 2: extend the three tests, see them fail.** Seed one row in each table beside the existing `exam_monitor_beats` rows. Assert:
  a purged course and a deleted exam leave neither; a deleted guest leaves no `exam_item_activity`; after a merge both belong to the kept account,
  and when both accounts have the same key, one row is left.
- [ ] **Step 3: handle both tables** in every listed file: `exam_item_activity` wherever `exam_monitor_beats` appears (merge key
  `(activity_id, run_no, user_id, device_id)`), `exam_student_rules` wherever `seb_exemptions` appears, `set_by` included. The student's data export gets
  `exam_item_activity` with the same closed-exam rule as `exam_monitor_signals`, and, with the same rule, their own `exam_student_rules` (`activity_id`, `no_limits`, `set_at`); times in ms as elsewhere in it.
- [ ] **Step 4:** the three tests and `npm run typecheck` pass.
- [ ] **Step 5: commit** `feat(api): storage for exam page protection`.

### Task 2: the two settings

**Files:**
- Modify: `api/src/schemas/{activities,seb}.ts`, `api/src/durable-objects/live/policies/exam.ts`, `api/src/services/activities/activities.ts`
  (`mergedExamSettings`), `api/src/services/seb/staff.ts`, `mcp-server/src/tools/contentActivities.ts`
- Test: `api/test/routes/exam.test.ts`, `api/test/routes/examMonitorSignals.test.ts` (its SEB page group)

**Interfaces — Produces:**
- `ExamSettings.cover_on_blur: boolean`, `ExamSettings.watermark: boolean`; input `z.boolean('exam.validation.monitor').optional()`.
- `MonitorJson = { enabled, fullscreen, cover_on_blur, watermark, locked, can_uncover }`, all boolean; `can_uncover` = status `open` and `cover_on_blur` stored.
- SEB settings input `monitor: { enabled, fullscreen, cover_on_blur?, watermark? }`.

- [ ] **Step 1: write failing tests.**
  - `'cover and watermark: off when missing, kept when an older App leaves them out'`: create with `{monitor: true}` → both `false`; save both `true`;
    save `{monitor: true}` again → still `true`.
  - `'the SEB page sets them with the monitor and keeps what it does not name'`: PUT with both `true` → GET activity shows both; PUT
    `{enabled: true, fullscreen: false}` → unchanged; PUT `{enabled: false, …}` → GET settings reports both `false`.
  - `'frozen once open'`: after opening, a PUT with `cover_on_blur: false` leaves it `true`; `locked` and `can_uncover` are `true`.
- [ ] **Step 2:** run both files; the new tests fail.
- [ ] **Step 3: implement.** `examSettingsOf` reads `raw.x === true`; `mergedExamSettings` falls back to `base` for both keys; `applyMonitor` compares and
  writes all four values in its one statement. MCP: same two optional booleans, described "With monitor: hide the questions while the window is not in
  use." and "With monitor: the student's number faintly over the paper."
- [ ] **Step 4:** both files and `mcp-server`'s `npm run check` pass.
- [ ] **Step 5: commit** `feat(api): exam settings for cover and watermark`.

### Task 3: limits lifted for one student, cover lifted for all

**Files:**
- Create: `api/src/services/exams/limits.ts`, `api/test/routes/examLimits.test.ts`
- Modify: `api/src/routes/exams.ts`, `api/src/services/activities/activities.ts` (`viewedRead` and the student's `exam`), `api/src/services/exams/{entry,monitor}.ts`,
  `api/src/services/seb/staff.ts`, `api/src/durable-objects/live/protocol.ts` (scope), `app/lib/core/realtime/live/changed.dart`, `api/test/authz/matrix.test.ts`, `api/test/mcp/scope.test.ts`

**Interfaces — Produces:**
- `effectiveExamSettings(s: ExamSettings, noLimits: boolean): ExamSettings`: with `monitor` off or `noLimits`, `cover_on_blur`, `watermark` and
  `monitor_fullscreen` are `false`; nothing else changes.
- `PUT /activities/{aid}/exam-students/{uid}` `{no_limits: boolean}` → `{no_limits}`; staff; any status; student of the course, else 404; audited `exam.student_rule`; `60/min`.
- `PATCH /activities/{aid}/exam-limits` `{cover_on_blur: false}` → `{cover_on_blur: false}`; staff; only while `open`, else 409 `common.errConflict` with
  `reason: 'exam.notOpen'`; repeating it is fine; audited `exam.limits`; raises `rev`.
- `course.changed` scope `exam_limits` with `id: aid`: to `user:<uid>` for the first route, `students` for the second.
- `exam-entry` answers `cover_on_blur` and `watermark` (effective). SEB settings answer `student_rules: {user_id, display_name, no_limits}[]`.
  Each student in the monitor view has `no_limits: boolean`.

- [ ] **Step 1: write failing tests** in `examLimits.test.ts`, on an open exam with `monitor`, `monitor_fullscreen`, `cover_on_blur` and `watermark` on:
  - `'one student without limits'`: after the PUT, that student's `GET /activities/{aid}` and `exam-entry` say `monitor: true` and the other three `false`; a
    classmate's say `true`; the monitor view marks only the first; `no_limits: false` restores all.
  - `'the change reaches the student at once'`: the student's socket gets `course.changed` `{scope: 'exam_limits', id}`; a classmate's does not.
  - `'the cover can be lifted while open and never put on'`: PATCH `false` → 200, and every student reads `false`; PATCH `true` → 400; on a `ready` or
    `closed` exam → 409; after the exam settles it is still `false`.
  - `'students may do neither'`: 403 for both.
- [ ] **Step 2:** run the file; it fails with 404s.
- [ ] **Step 3: implement.** The student's rule rides in the existing batched reads (`viewedRead`, `examEntryRead`): no extra round trip. Add the scope to the
  protocol's list and to the App's `courseChangedScopes` (`app/lib/core/realtime/live/changed.dart`; a test keeps them equal). Add matrix and scope rows.
- [ ] **Step 4:** `examLimits`, `examEntry`, `examMonitor`, `matrix` and `scope` tests pass.
- [ ] **Step 5: commit** `feat(api): lift exam limits for a student or the cover for all`.

### Task 4: new records on the server

**Files:**
- Create: `api/src/services/exams/itemActivity.ts`
- Modify: `api/src/schemas/monitor.ts`, `api/src/services/exams/monitor.ts`, `api/src/services/activities/live.ts` (`activityResponses`),
  `api/src/services/exports/generators.ts`
- Test: `api/test/routes/examMonitorSignals.test.ts`

**Interfaces — Produces:**
- Event `{id, kind: 'items', at, items: [{item_id, ms, changes}]}`: 1 to `ITEMS_PER_ACTIVITY_MAX` entries, `ms` 0..86 400 000, `changes` 0..100 000, no repeated id.
- `storeItemActivity(db, key: {activityId, runNo, userId, deviceId}, items, receivedAt): Statement`; `itemActivityOf(db, activityId, runNo, userId?): Promise<Map<string, {active_ms, changes}>>` keyed `<user id>:<item id>`, summed over devices.
- `GET /activities/{aid}/responses` entries gain `active_ms: number | null`, `changes: number | null` (null: nothing recorded, or an anonymous activity).

- [ ] **Step 1: write failing tests.**
  - `'print and a drop are suspicious; several screens and an own drop are not'`: send `print`, `clipboard/drop`, `clipboard/drop` with `internal: true`,
    `multi_screen` → suspicious `true, true, false, false`; `print` with a `duration_ms` → 400.
  - `'per-question activity keeps the highest total of a device'`: send totals `i1: [5000, 2]`, then `[3000, 1]`, then `[9000, 3]` from `dev-a` and `[1000, 1]`
    from `dev-b` → staff responses for `i1` say `active_ms: 10000, changes: 4`; the monitor feed and `signal_count` do not change.
  - `'activity does not count towards the cap'`: with 500 rows stored, an `items` event is still stored.
  - `'an unknown question id is left out'`: 200, and nothing of it in the answer.
- [ ] **Step 2:** run the file; the new tests fail.
- [ ] **Step 3: implement.** Upsert only when `(excluded.total_ms, excluded.total_changes) > (stored)` as a row comparison. `items` goes through the same window
  check as other events. `signalSuspicious`: `clipboard` with `paste` or `drop` and not `internal`; add `multi_screen` to `NEUTRAL_KINDS`. `internal` is allowed
  for `paste` and `drop`. `SIGNAL_ORDER` and the export labels gain: `clipboard:drop` 拖放文字 / Dropped text, `clipboard:drop:internal` 拖放本考卷的文字 / Dropped text
  of this paper, `print` 列印 / Printing, `multi_screen` 多個螢幕 / Several screens.
- [ ] **Step 4:** the file, `examIntegrity.test.ts` and `examMonitor.test.ts` pass.
- [ ] **Step 5: commit** `feat(api): record printing, drops, screens and per-question activity`.

### Task 5: cover on lost focus (App)

**Files:**
- Create: `app/lib/features/exam/exam_focus.dart`, `app/test/features/exam/exam_focus_test.dart`
- Modify: `app/lib/features/exam/exam_fullscreen.dart`, `exam_answer_view.dart`, `app/lib/features/activities/activity_models.dart`
- Test: also `app/test/features/exam/exam_integrity_view_test.dart`

**Interfaces — Produces:**
- `ExamSettings.coverOnBlur`, `ExamSettings.watermark` (JSON `cover_on_blur`, `watermark`; default `false`; in `copyWith`, `toJson`, `==`).
- `class ExamFocusControl extends ChangeNotifier { ExamFocusControl({required bool windowed, bool Function() focused = browserPageFocused, bool listen = true}); bool asked; bool get covered; void onLifecycle(AppLifecycleState s); void onFocus(); }`
- `const examBlurDelay = Duration(milliseconds: 300)`, `const examBlurSettle = Duration(milliseconds: 200)`.
- `examFocusProvider = Provider<ExamFocusControl Function()>`, so tests pass a control of their own.
- `ExamFullscreenCover({required control, ExamFocusControl? focus, notice, required child})`; its paper is hidden when either says covered.

- [ ] **Step 1: write failing unit tests** (fake time) in `exam_focus_test.dart`:
  - `inactive` for 299 ms then `resumed` → never covered; for 300 ms → covered.
  - `hidden` covers at once; `resumed` without the focus keeps it; `onFocus` ends it after `examBlurSettle`, not before.
  - `asked = false` or `windowed: false` → never covered; setting `asked = false` while covered uncovers.
  - `whileOwnPicker` open → not covered; still without the focus after `ownPickerAllowance` → covered.
- [ ] **Step 2:** run it; it fails to compile. Then implement `ExamFocusControl`.
- [ ] **Step 3: write failing widget tests** in `exam_integrity_view_test.dart` (exam asks `cover_on_blur`, not full screen):
  - `'without the focus the paper is covered, its list and its bar too'`: `question` not found, `exam-focus-cover` found, no semantics node with the question's text.
  - `'the click that comes back answers nothing'`: covered; tap where an option was, call `onFocus` between pointer down and up; after settling the paper shows
    and no draft with an answer was sent. Repeat with `onFocus` just before the pointer goes down.
  - `'both reasons: one cover with the full-screen button; the focus alone does not lift it'`.
  - `'lifted by the teacher while covered'`: the `exam_limits` hint, and a paper read with `cover_on_blur: false` → the question shows.
  - `'time runs out while covered: what was written is handed in'`.
  - `'not covered: exam-only session, phone App, handed-in paper'`.
- [ ] **Step 4: implement.** `windowed` is the reporter's rule (`web`, or a macOS / Windows App). `asked` = monitor and `coverOnBlur` and `canEdit` and acknowledged and not
  `examOnlySessionProvider`. Reuse the cover's hiding, `_closeAbove` and focus restoring. Text `examFocusCovered`: 「回到這個視窗以繼續作答」 / "Return to this window to continue";
  with full screen also lost, only the full-screen text and button. The cover stays until `examBlurSettle` has passed **and** no pointer is down on it. The page listens to
  `changedRevision['exam_limits']` for its own id and calls `_load()`.
- [ ] **Step 5:** both files and `exam_fullscreen_test.dart` pass.
- [ ] **Step 6: commit** `feat(app): cover the paper while its window is not in use`.

### Task 6: watermark (App)

**Files:**
- Create: `app/lib/features/activities/paper_watermark.dart`, `app/test/features/activities/paper_watermark_test.dart`
- Modify: `app/lib/features/exam/exam_answer_view.dart`, `app/lib/features/activities/media_viewer.dart`

**Interfaces:**
- Consumes: `ExamSettings.watermark` (Task 5).
- Produces: `PaperWatermark({required String? text, required Widget child})` (null or empty text: `child` alone); `PaperWatermark.textOf(BuildContext): String?`.

- [ ] **Step 1: write failing tests.**
  - Text is painted at least twice in 600 × 800, rotated −30°; a tap reaches the child; no semantics node carries the text.
  - `'text keeps AA contrast'`: for the light and dark theme, ink and `inkSoft` against the ground blended with the mark's colour are ≥ 4.5.
  - An enlarged picture opened under a `PaperWatermark` shows the mark; one opened elsewhere does not.
  - In the exam: student number when there is one, else the display name; shown while the exam is open, after the hand-in too; not without `watermark`, not when closed.
- [ ] **Step 2: implement** with one `CustomPainter` inside `IgnorePointer` and `ExcludeSemantics`: ink at 6 % opacity, 16 px text; over the enlarged picture white at 14 % with a
  black 14 % shadow. `Zoomable` reads `textOf(context)` when it opens, since its route is outside the page.
- [ ] **Step 3:** the test and `exam_paper_layout_test.dart` pass. If goldens of a monitored paper change, look at each before updating it.
- [ ] **Step 4: commit** `feat(app): student number over a monitored paper`.

### Task 7: print, drop, several screens (App)

**Files:**
- Modify: `app/lib/features/exam/monitor_signals.dart`, `monitor_browser_{web,stub}.dart`, `exam_answer_view.dart`, `exam_monitor_page.dart`
- Test: `app/test/features/exam/exam_monitor_reporter_test.dart`, `exam_integrity_view_test.dart`, `exam_monitor_page_test.dart`

**Interfaces — Produces:** `MonitorSignal.drop`, `.dropInternal`, `.print`, `.multiScreen`; `void Function() blankPrint(String text)` in `monitor_browser.dart` (returns what ends it;
stub: nothing); `examPrintProvider = Provider<void Function() Function(String)>`.

- [ ] **Step 1: write failing tests.** Each new signal is sent with its `kind`, `action` and `internal`. `blankPrint` starts when a monitored paper of an open exam shows its
  questions, stays after the hand-in, and ends when the page goes or the exam closes; an exam without the monitor never calls it. The monitor page shows the labels and reasons below.
- [ ] **Step 2: implement.** In `listenBrowserSignals`: `beforeprint` on `window` → `print`; `dragstart` → `copied.copied(_selected(e))`; `drop` with `text/plain` data and an input or
  textarea as its target → `dropInternal` or `drop`, by `copied.holds`; `screen.isExtended` (absent: nothing) once at the start when `true`, and on the screen's `change` from `false` to `true`.
  `blankPrint` adds one `<style>`: inside `@media print`, every child of `body` is hidden and `body::before` shows the text, escaped as a CSS string, in black on white.
- [ ] **Step 3: copy** (zh / en):

| Key | Text |
| --- | --- |
| `examPrintBlank` | 考試頁面無法列印 / Exam pages cannot be printed |
| `examMonitorSignalDrop` | 拖放文字 / Dropped text |
| `examMonitorSignalDropInternal` | 拖放本考卷的文字 / Dropped text of this paper |
| `examMonitorSignalPrint` | 列印 / Printing |
| `examMonitorSignalMultiScreen` | 使用多個螢幕 / Several screens |
| `examMonitorWhyPrint` | 曾在作答時開啟列印。也可能是誤按 Ctrl+P。 / Printing was opened during the exam. It may also be an accidental Ctrl+P. |

  A suspicious drop uses `examMonitorWhyPaste`.
- [ ] **Step 4:** the three test files pass and `flutter build web` succeeds.
- [ ] **Step 5: commit** `feat(app): blank print, and record printing, drops and several screens`.

### Task 8: time and changes per question (App)

**Files:**
- Create: `app/lib/features/exam/exam_item_activity.dart`, `app/test/features/exam/exam_item_activity_test.dart`
- Modify: `exam_monitor.dart`, `exam_answer_view.dart`, `exam_models.dart` (`GradeEntry.activeMs`, `.changes`), `app/lib/features/grading/grading_page.dart`
- Test: also `exam_monitor_reporter_test.dart`, `app/test/features/grading/grading_test.dart`

**Interfaces — Produces:**
- `class ExamItemActivity { ExamItemActivity({int Function()? elapsed}); void active(String? itemId); void changed(String itemId); set running(bool on); List<Map<String, Object?>> totals(); Map<String, Object?> toJson(); void restore(Map<String, dynamic> j); }`
- `ExamMonitorStore.loadItems / saveItems(activityId, userId, runNo, …)`: a key of its own, `exam_items.<activity id>`; another user's or run's value is ignored.
- `ExamMonitorReporter.items: List<Map<String, Object?>> Function()?`.

- [ ] **Step 1: write failing tests** for the tracker: 30 s on a question → 30 000; nothing while `running` is false; no more than 60 s after the last `active` or `changed`;
  time goes to the new question from the moment it is active; `changed` makes its question active; `restore` then 5 s adds to the old total.
- [ ] **Step 2: write failing reporter tests**: an `items` event every 5 minutes and at `stop`, always with the newest totals and never two in one request; none when nothing changed since
  the last one; kept for the next request after a failure; a 400 for it drops only it; after a reload the totals go on.
- [ ] **Step 3: implement.** The reporter treats `items` like the beat (a due flag, built when sending), not as a queued event. In the exam page: with one question on a page that one is active,
  else the last one touched or jumped to. Change = one per burst of typing (2 s pause ends a burst) or one per choice. `running` = monitoring, not covered, page visible.
- [ ] **Step 4: show it to staff**, only in the grading page's by-student view, under the answer: `gradeItemActivity`: 「約 {duration}，修改 {count} 次」 / "About {duration}, {count} changes".
  Nothing when `activeMs` is null; no sorting by it. Test both.
- [ ] **Step 5:** all four files pass.
- [ ] **Step 6: commit** `feat: time and changes per question for a monitored exam`.

### Task 9: teacher settings and the student's notice (App)

**Files:**
- Modify: `app/lib/features/seb/{seb_repository,seb_settings_page,exam_protection}.dart`, `app/lib/features/exam/{exam_editor_fields,exam_entry,exam_monitor,exam_monitor_page,exam_repository,exam_answer_view}.dart`
- Test: `app/test/features/seb/seb_settings_page_test.dart`, `app/test/features/exam/{exam_builder,exam_entry,exam_monitor_page}_test.dart`

**Interfaces — Consumes:** `MonitorJson` (Task 2), the two routes, `student_rules` and `no_limits` (Task 3).

- [ ] **Step 1: write failing tests.**
  - Picking Standard, Full or Strict turns both on; opening a stored Standard exam with both off shows and saves them off.
  - The exam editor's monitor switch turns both on with it, and shows no switch for them.
  - Locked and open: the cover switch can only be turned off. It asks first (「關閉後，考試期間無法再開啟。」 / "It cannot be turned on again during this exam."), then calls the PATCH at once. The watermark switch is disabled.
  - Students without limits: add (the same picker as the SEB exemptions) and remove call the PUT; the list shows for every level but Off.
  - The monitor page marks such a student 「不受限制」 / "No limits".
  - The notice lists cover and watermark only when on; print, several screens (web only) and per-question activity always; nothing of cover, watermark or full screen for a student without limits.
- [ ] **Step 2: implement**, with `examMonitorLines(l10n, {required fullscreen, required cover, required watermark, …})`. Switches, in this order after full screen: 「失去焦點時遮住題目」 / "Hide questions when the
  window is not in use", 「浮水印」 / "Watermark". List heading: 「不受限制的學生」 / "Students without limits".
- [ ] **Step 3: notice copy.**

| Key | Text |
| --- | --- |
| `examMonitorGateCover` | 視窗失去焦點時題目會被遮住，計時與儲存照常進行 / Questions are hidden while the window is not in use; time and saving go on |
| `examMonitorGateWatermark` | 考卷上會顯示學號 / Your student number is shown over the paper |
| `examMonitorGatePrint` | 列印與拖放文字；列印只會印出空白頁 / Printing and dropped text; prints come out blank |
| `examMonitorGateScreens` | 是否使用多個螢幕（限 Chrome、Edge） / Whether several screens are in use (Chrome and Edge only) |
| `examMonitorGateItems` | 每題大約的作答時間與修改次數 / Roughly how long you spend on each question and how often you change it |

  In `examMonitorRecordOnly` and `sebMonitorHelp`, "record only, nothing automatic" becomes 「不會自動扣分或交卷」 / "It never takes off points or hands in".
- [ ] **Step 4:** the four files and `dart run tool/check_l10n.dart` pass.
- [ ] **Step 5: commit** `feat(app): settings and notice for exam page protection`.

### Task 10: demo, documents, real browsers

**Files:**
- Modify: `app/lib/demo/world/{exams,live}.dart`, `app/lib/demo/demo_world.dart`, `app/test/demo/{demo_exams,demo_endpoints}_test.dart`; `docs/01-feature-list.md`, `docs/02-SDD.md`, `docs/05-seb-api.md`,
  `docs/security-privacy.md`, `api/src/services/admin/trustPack.ts`

- [ ] **Step 1: demo, test first.** `demo-exam-fullscreen` has both settings on; the demo answers `items`, `print`, `multi_screen` and `drop`; its two new write routes are listed like `seb/exempt`.
- [ ] **Step 2: documents.** T-EXAM-09, T-EXAM-11, T-EXAM-12, S-EXAM-03 and D-07 (its new rule as in the spec); a new SDD section (22.113 or the next free one) and links from 22.28 and 22.30; `05-seb-api.md` §9 levels; both new
  tables and the new records in `security-privacy.md` and the review pack.
- [ ] **Step 3: check in real browsers** against a local API and `flutter build web`, and write the results into the SDD section. Chromium can be scripted with Playwright (`page.pdf()` of an open paper: only the
  blank text); the rest is by hand:

| Check | Chrome | Edge | Firefox | Safari | iPad Safari |
| --- | --- | --- | --- | --- | --- |
| Zhuyin and Pinyin input for a minute: never covered | | | | | |
| Address bar, side panel, other window, second screen: covered; back by clicking an option: not answered | | | | | |
| Split View: covered while the other app is in use | – | – | – | – | |
| Print and save as PDF: blank and recorded; the result page prints normally | | | | | |
| Text dragged into an answer: inserted or not, and recorded | | | | | |
| Second display: recorded | | | – | – | – |

  A browser that covers during ordinary typing gets no cover (`windowed: false` for that family in `examFocusProvider`), and the settings page says so. **Do not release before this table is filled.**
- [ ] **Step 4:** every check in `CLAUDE.md` "Before pushing" passes. Raise `MIN_APP_VERSION` with the release, not in this branch.
- [ ] **Step 5: commit** `docs: exam page protection`.

## Order

1 → 2 → 3 → 4 on the server, then 5 → 6 → 7 → 8 → 9 → 10. Tasks 5 to 9 share `exam_answer_view.dart`, so they do not run side by side.
