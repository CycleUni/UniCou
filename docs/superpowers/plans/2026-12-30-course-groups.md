# Teacher Course Groups Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Staff see five groups in a course instead of nine tabs, the same on a phone and on a computer, with every page and URL kept.

**Architecture:** The go_router branches (`courseTabs`) stay as they are. A new pure model, `course_groups.dart`, says which branches a group holds, which one it opens and which are on its strip. `CourseShell` draws the groups as the destinations of `AdaptiveScaffold` for staff and the strip (`SectionStrip`) above the page; students keep today's code path. The staff `hub` becomes a described list used at every width.

**Tech Stack:** Flutter 3.50.4, Riverpod 3, go_router, the app's `shared/ui`, `flutter gen-l10n`.

**Spec:** `docs/superpowers/specs/2026-12-30-teacher-course-navigation-design.md` (order of work, step 2)

## Global Constraints

- Every existing URL works and selects the right group and entry; `test/core/routing/route_paths_test.dart` passes unchanged.
- No change to students' screens, the top-level bar, the API or the database.
- Group order: 上課, 作業與考試, 公告與討論, 學生與成績, 設定. Opens on: `live`, `assignments`, `announcements`, `hub`, `settings`. Pressing a group always opens that page.
- Staff name of `live`: 課堂互動; students keep 即時. Kept: 點名, 作業, 公告, 討論, 題目與考卷.
- English: In class (Live class, Attendance); Assignments & exams (Assignments, Questions & exams); News & discussion (Announcements, Discussion); Students & grades; Settings.
- The strip looks different from the segmented controls inside pages.
- 邀請學生 stays in the course header on every page.
- Opening 公告與討論 must not mark discussions as read.
- UI strings live in `app_zh.arb` and `app_en.arb`; no Chinese in Dart code. No new raw Material widgets (`test/architecture`).

## Review Focus

- A teacher follows a link to `/exams` (a students' tab): the group 作業與考試 is selected, nothing crashes, no strip entry is marked.
- A teacher opens 平時成績 from the list, goes back and opens 作答統計: the summary shows, not the grades again; reloading `?view=grades` shows the grades.
- Going from one course to another keeps no group, strip or view of the first.
- English at 360 px and text at 200 %: the strip and the list neither overflow nor cut a name.
- An archived course: no invitation count; the list and strips still work.

---

### Task 1: The groups in the course frame

**Files:**
- Create: `app/lib/features/courses/course_groups.dart`, `app/lib/core/layout/section_strip.dart`
- Modify: `app/lib/features/courses/course_shell.dart`, `app/lib/core/layout/adaptive_scaffold.dart` (rail label on two lines), both `.arb` files
- Test: create `app/test/features/courses/course_groups_test.dart`; update `course_hub_test.dart` and tests that name staff tabs

**Interfaces:**
- Produces: `class CourseGroup { String key; IconData icon; String Function(AppLocalizations) label; String opens; List<String> strip; Set<String> tabs; }`, `final courseGroups = <CourseGroup>[…]`, `int courseGroupOf(String tabPath)`
- Produces: `class SectionStrip extends StatelessWidget { SectionStrip({required List<AdaptiveDestination> destinations, required int? selectedIndex, required ValueChanged<int> onSelected, required String label}) }`, entries keyed `strip-<label>`
- l10n: `groupTeach`, `groupWork`, `groupNews`, `groupStudents`, `tabLiveStaff`

- [ ] **Step 1: Write the failing tests** (`course_groups_test.dart`), for 390, 800 and 1280 px wide:
  - `staff see five groups in order` — labels are `['上課','作業與考試','公告與討論','學生與成績','設定']`
  - `every tab selects its group and its strip entry` — table: live→0/課堂互動, attendance→0/點名, assignments→1/作業, activities→1/題目與考卷, exams→1/none, announcements→2/公告, discussions→2/討論, hub, roster, stats→3/no strip, settings→4/no strip
  - `pressing a group opens its first page, whatever was open in it` — on `/attendance`, press 上課 → `/courses/c1/live`; from `/discussions`, 作業與考試 → `/assignments`
  - `the strip switches the page` — on `/live`, 點名 → `/attendance`
  - `back from the roster and the statistics returns to the list at every width`; from every other tab it returns to `/courses`
  - `a student's frame is as before` — labels at 390 and 1280 as in `course_hub_test.dart`, no `SectionStrip`
- [ ] **Step 2: Run** `flutter test --no-pub test/features/courses/course_groups_test.dart` — Expected: FAIL (no `SectionStrip`)
- [ ] **Step 3: Implement** the model, the strip (icon beside label, the selected one on a rounded accent-soft ground, no frame and no underline, 44 px targets, sideways scroll when it does not fit, text clamped at 1.3 like `UContents`) and the shell. `behindHub` for staff is `{roster, stats}` at every width, for students as today.
- [ ] **Step 4: Run** `flutter test --no-pub test/features/courses test/core test/a11y test/architecture` — Expected: PASS after the staff expectations of `course_hub_test.dart` follow the new groups
- [ ] **Step 5: Commit** `feat(app): five groups in a teacher's course`

### Task 2: The list 學生與成績, and an address for the grades

**Files:**
- Modify: `app/lib/features/courses/course_hub_page.dart`, `app/lib/features/courses/courses_routes.dart`, `app/lib/features/stats/stats_tab.dart`, `app/lib/features/ai_changes/ai_change_pages.dart`, both `.arb` files
- Test: `course_hub_test.dart`, `stats_test.dart`, `ai_change_text_test.dart`

**Interfaces:**
- Produces: `StatsTab({courseId, heading, String? view})`; the address is `/courses/{cid}/stats?view=grades`. The path contract holds because only a query is added.
- `HubEntry` gains `hint` (`String Function(AppLocalizations)?`) and `icon`; staff entry keys: `roster`, `groups`, `attendance`, `grades`, `stats`, `alerts`, `exports`

- [ ] **Step 1: Write the failing tests**
  - `the list says what each page is for` — at 390 and 1280: seven entries in the order of the spec with its lines; no `hub-activities`, no `hub-settings`
  - `each entry opens its page and back returns to the list` — at 390 and 1280, all seven, with the addresses of the spec
  - `stats: ?view=grades opens the grades; without it the summary` — including going from one to the other while the tab stays alive, and that choosing the segment 平時成績 and another one moves the address
  - `aiPagesOfCourseTab('hub', staff: true)` is `{roster, stats}`
- [ ] **Step 2: Run** the three test files — Expected: FAIL on the missing entries
- [ ] **Step 3: Implement.** The title of the page is the entry's name: 學生名單, 平時成績 for `view=grades`, 作答統計 otherwise. The student's hub keeps its look.
- [ ] **Step 4: Run** `flutter test --no-pub test/features/courses test/features/stats test/features/ai_changes test/features/grades test/core/routing` — Expected: PASS
- [ ] **Step 5: Commit** `feat(app): students and grades is one described list`

### Task 3: Badges on groups and strips

**Files:**
- Modify: `app/lib/features/courses/course_shell.dart`
- Test: `course_badges_test.dart`, `invite_reminder_test.dart`

- [ ] **Step 1: Write the failing tests**
  - `news and discussion: the sum on the group, each count on the strip` — unread 2, discussions 3 → group 5, 公告 2, 討論 3; opening the group sends no `PUT …/discussions/seen`; opening 討論 does
  - `in class has a dot while attendance or a question is open and the teacher is elsewhere` — none on 上課 itself, none for an open exam
  - `expiring invitations count once` — on 學生與成績 and on 學生名單; none on an archived course
- [ ] **Step 2: Run** both files — Expected: FAIL
- [ ] **Step 3: Implement** a group's count as the sum over its strip, and `roster` for 學生與成績
- [ ] **Step 4: Run** `flutter test --no-pub test/features/courses` — Expected: PASS
- [ ] **Step 5: Commit** `feat(app): the groups carry the counts of their pages`

### Task 4: One line for teachers who know the old menu

> Taken out again before release: the line explained the change, not what to do. The steps are kept as a record.

**Files:**
- Create: `app/lib/features/courses/course_menu_notice.dart`
- Modify: `course_shell.dart`, both `.arb` files
- Test: create `app/test/features/courses/course_menu_notice_test.dart`

**Interfaces:**
- Produces: `CourseMenuNotice` (a `ConsumerWidget`, `SizedBox.shrink` when there is nothing to say), hint key `course_menu_groups` for `PATCH /me {dismiss_hint}`

- [ ] **Step 1: Write the failing tests**
  - `an existing teacher sees it on 上課 only` — text 「課程選單重新整理了：點名在「上課」，名單與統計在「學生與成績」。」
  - `closing it sends dismiss_hint once and it stays away` — also after another course is opened, and when the request fails
  - `not for a student, a new teacher, or an account that closed it`
- [ ] **Step 2: Run** — Expected: FAIL
- [ ] **Step 3: Implement.** The account does not say when it was created, and the API stays as it is, so "existing" is: a teacher account whose getting-started card is gone (closed on the account, or a second course of their own).
- [ ] **Step 4: Run** — Expected: PASS
- [ ] **Step 5: Commit** `feat(app): tell teachers once that the course menu moved`

### Task 5: Copy and documents

**Files:**
- Modify: both `.arb` files (`remoteUpNext`, `remoteNothing`, `onboardingStepRosterHint`, `onboardingStepClassHint`, `onboardingStepExportHint`, `faqJoinA`, `faqZuvioA`, `faqExportA`, `hwReleaseGradeHidden`, `emptyRosterHint`), `docs/02-SDD.md` (§16.4, §16.5, naming, new §22.112)
- Test: whichever tests quote these strings

- [ ] **Step 1:** Name the place as the menu does: 「學生與成績」的「學生名單」 / 「匯出」 / 「平時成績」, 「作業與考試」的「題目與考卷」, 「上課」的「點名」; 可開放作答的題目 → 已備好的題目
- [ ] **Step 2: Run** `dart run tool/check_l10n.dart` and `flutter test --no-pub test/features/onboarding test/features/live test/features/roster test/features/assignments` — Expected: PASS
- [ ] **Step 3:** SDD in Chinese (its language): the table of groups, the back rule, badges, the notice and the `view=grades` address
- [ ] **Step 4: Commit** `docs: the course groups in copy and in the SDD`

### Task 6: Look at it, then review

- [ ] Screenshots of the demo for a teacher at 360, 390, 800 and 1280, Chinese and English, light and dark, and a student at 390 and 1280; compare the student's with the ones before
- [ ] `flutter test --no-pub test/layout` — Expected: PASS
- [ ] One reviewer over the whole branch; fix Critical and Important findings test first
- [ ] The full list of `CLAUDE.md` on the final commit, then push
