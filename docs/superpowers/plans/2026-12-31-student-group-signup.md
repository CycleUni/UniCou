# Student Group Sign-up Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Staff open a sign-up period for a course and students pick their own group in it.

**Architecture:** One settings row per course; the existing `groups` / `group_members` hold the result, so group answers, draws and peer review
do not change. Every writer of group membership takes the course's advisory lock, and a join checks everything again after it. The app gets a
student page, a course banner and a staff dialog.

**Tech Stack:** Hono, Drizzle, Postgres 18, Vitest (`api/`); Flutter, Riverpod, go_router (`app/`).

**Spec:** `docs/superpowers/specs/2026-12-31-student-group-signup-design.md`

## Global Constraints

- `GET /courses/{cid}/groups` keeps its answer: installed apps read its first group as the student's own.
- Open = `is_open = 1`, `closes_at` NULL or later than now, course not archived. Computed at every read and write; no cron.
- Students get names only while open, never `student_no`, `seat_no` or a list of ungrouped classmates.
- `max_size` 1-1000; `group_count` 1-100 (`POLICY.GROUPS_MAX`). Times are epoch ms.
- New codes: 409 `group.errSignupClosed`, 409 `group.errFull`. Audit: `group.signup`, `group.join`, `group.leave`, `group.place`.
- Not built: student-made groups, renaming by students, leader, approval, invitations, several groupings, names/counts setting, push, home prompt, MCP rules.
- Code, comments and commits in English; app copy in both `app_zh.arb` and `app_en.arb`. SDD and the privacy document stay in Chinese.
- `api/`: run single tests with `npx vitest run <file>` (needs Postgres on 5432). `app/`: `flutter test <file>`. Before any push, all checks in `CLAUDE.md`.

## Review Focus

- A student taps two groups quickly: ends in exactly one, and the screen shows that one. (Task 3, Task 5)
- The deadline passes with the page open: buttons go away without a reload, and a late tap says sign-up is closed. (Task 5)
- A group already over the limit: a member can press their own group again without "full"; others cannot join. (Task 3)
- Staff reopen with a larger group count when some default names are taken by renamed groups: no name clash. (Task 3)
- Students were removed or added since the staff dialog was opened: the server decides, nobody ends in a hidden group. (Task 1)

## Files

| File | Responsibility |
| --- | --- |
| `api/src/services/roster/groups.ts` | Staff grouping: locks, live checks, closing the period |
| `api/src/services/roster/groupPlacing.ts` (new) | Place ungrouped students |
| `api/src/services/roster/groupSignup.ts` (new) | Settings, view, join, leave |
| `api/src/services/roster/capacity.ts` | New refusal markers |
| `api/src/routes/members.ts`, `api/src/schemas/roster.ts` | Routes and bodies |
| `app/lib/features/roster/group_signup_repository.dart` (new) | Models, calls, provider |
| `app/lib/features/roster/group_signup_page.dart` (new) | Student page and course banner |
| `app/lib/features/roster/group_signup_staff.dart` (new) | Staff dialogs and status card |

---

### Task 1: Every writer of group membership takes the course lock

Shippable alone.

**Files:**
- Modify: `api/src/services/roster/groups.ts`, `capacity.ts`, `roster.ts` (`markRemoved`), `api/src/services/accounts/invitations.ts`, `deletion.ts`, `api/src/services/roster/studentNo.ts`
- Test: `api/test/routes/groupRaces.test.ts` (new); existing `groups.test.ts`, `rosterConcurrency.test.ts`

**Interfaces:**
- Produces: `isCapacityExceeded(e, what)` also accepts `'group_gone' | 'group_closed' | 'group_full'`; `refusal(what: string): SQL` in `capacity.ts` (the marker as a text expression, for a `CASE`); `coursesOf(userId: string): SQL` in `studentNo.ts` (courses where the user is an active member, column `course_id`).

- [ ] **Step 1: Write the failing tests.** Each repeats its race 10 times with `Promise.all`, then asserts no orphan:

```ts
const orphans = async (cid: string) =>
  (await d1.prepare(`SELECT COUNT(*) AS n FROM group_members gm
      LEFT JOIN groups g ON g.id = gm.group_id AND g.deleted_at IS NULL
      LEFT JOIN course_members cm ON cm.course_id = gm.course_id AND cm.user_id = gm.user_id AND cm.status = 'active'
     WHERE gm.course_id = ? AND (g.id IS NULL OR cm.user_id IS NULL)`).bind(cid).first<{ n: number }>())?.n;

it('setting members while the group is deleted leaves nobody in a deleted group', ...)   // PUT members + DELETE group → orphans 0
it('setting members while all groups are disbanded leaves nobody behind', ...)           // PUT members + DELETE /groups → orphans 0
it('setting members while a student is removed leaves no seat for them', ...)            // PUT members + DELETE member → orphans 0
it('random groups while a student is removed leave no seat for them', ...)               // POST auto + DELETE member → orphans 0
it('setting members of a group deleted meanwhile answers 404', ...)                      // allowed statuses: 200 or 404, never 500
```

- [ ] **Step 2: Run** `npx vitest run test/routes/groupRaces.test.ts`. Expected: at least one orphan assertion fails. A race that happens to pass does not count as proof: confirm by reading that the writer has no lock today.
- [ ] **Step 3: Implement.**
  - `setGroupMembers`: `first: lockCourse(cid)`, and a check that raises `group_gone` when the group is not live; `writeGroups` maps it to 404 `common.errNotFound`.
  - `deleteGroup`, `disbandAll`: `first: lockCourse(cid)`.
  - `moveMembers` and `autoGroups`: join `course_members` (active students) inside the insert, as `setGroupLayout` does.
  - `markRemoved`: `first: lockCourse(cid)` on the path without a number conflict too.
  - `deleteExpiredInvitation` and account deletion: `lockRosters(coursesOf(userId))` instead of `coursesWithNumberOf`. Remove `coursesWithNumberOf` if nothing uses it.
  - Account linking stays: it moves a row between two accounts of one person, and `ux_gm_course_user` fails the batch on a clash.
- [ ] **Step 4: Run** the new file, `groups.test.ts`, `rosterConcurrency.test.ts`, `deleteAccount.test.ts`, `mergeShared.test.ts`, `test/jobs/invitations.test.ts` and `perf-budget.test.ts`. Expected: PASS. A lock is one more statement: raise a perf budget only by that one, with the reason beside it.
- [ ] **Step 5: Commit** `Lock the course for every write of group membership`.

### Task 2: Place ungrouped students

Shippable alone.

**Files:**
- Create: `api/src/services/roster/groupPlacing.ts`, `api/test/routes/groupPlacing.test.ts`
- Modify: `api/src/routes/members.ts`, `api/src/schemas/roster.ts`, `api/test/authz/matrix.ts`, `admin/src/lib/auditActions.ts`, `admin/src/lib/i18n-en.ts`, `docs/02-SDD.md` (endpoint table)
- Modify (app): `groups_repository.dart`, `groups_page.dart`, both `.arb`, `app/lib/demo/world/courses.dart`; Test: `app/test/features/roster/groups_test.dart`

**Interfaces:**
- Produces: `placeUngrouped(env, cid, actorId, input: { max_size: number }, meta): Promise<{ placed: number; unplaced: number }>`; `placeUngroupedBody`; route `POST /courses/:cid/groups/place-ungrouped`, `STAFF`, `requireActiveCourse()`, `platformRateLimit('groups-bulk', '10/min')`. App: `GroupsRepository.placeUngrouped(String cid, int maxSize) → Future<({int placed, int unplaced})>`.

- [ ] **Step 1: Write the failing API tests:**

```ts
it('fills the smallest groups first and moves nobody', ...)
// 7 students, groups of 2, 0, 0; max 3 → { placed: 5, unplaced: 0 }; sizes sorted [2, 2, 3]; the first two are still in their group
it('stops at the limit and says how many are left', ...)      // 5 students, 1 empty group, max 3 → { placed: 3, unplaced: 2 }
it('passes over a group that staff filled past the limit', ...) // group of 4, max 3 → { placed: 0, unplaced: 1 }
it('makes no groups', ...)                                     // no groups → { placed: 0, unplaced: n }, still no groups
it('refuses an archived course', ...)                          // 409 courses.errArchived
```

- [ ] **Step 2: Run them.** Expected: FAIL with 404.
- [ ] **Step 3: Implement** as one `oneWriteRows` with `first: [lockCourse(cid), <count of ungrouped active students>]`; `unplaced` = that count minus the rows written. The rows to insert:

```sql
WITH have AS (
  SELECT g.id, g.sort, COUNT(cm.user_id) AS n
    FROM groups g
    LEFT JOIN group_members gm ON gm.group_id = g.id
    LEFT JOIN course_members cm ON cm.course_id = g.course_id AND cm.user_id = gm.user_id AND cm.status = 'active' AND cm.course_role = 'student'
   WHERE g.course_id = :cid AND g.deleted_at IS NULL GROUP BY g.id, g.sort),
places AS (
  SELECT id, ROW_NUMBER() OVER (ORDER BY lvl, sort, id) AS rn FROM have, generate_series(n + 1, :max) AS lvl),
waiting AS (
  SELECT cm.user_id, ROW_NUMBER() OVER (ORDER BY random()) AS rn FROM course_members cm
   WHERE cm.course_id = :cid AND cm.status = 'active' AND cm.course_role = 'student'
     AND NOT EXISTS (SELECT 1 FROM group_members gm WHERE gm.course_id = cm.course_id AND gm.user_id = cm.user_id))
SELECT p.id, w.user_id, :cid FROM waiting w JOIN places p USING (rn)
```

  Audit `group.place` with `{ placed }` only when something was placed (`auditWhen`), then `notifyGroupsChanged`.
- [ ] **Step 4: Run** the new file and `test/authz/matrix.test.ts` (new row: `expect: staff`, body `{ max_size: 5 }`). Expected: PASS.
- [ ] **Step 5: Write the failing app test** `'place the rest asks for the places per group, then says how many are left'`: tap `place-ungrouped`, type 3, confirm; body is `{'max_size': 3}`; with answer `{placed: 1, unplaced: 1}` the toast contains `1`. The button is absent when nobody is ungrouped or there is no group.
- [ ] **Step 6: Implement** the button in the groups page's secondary actions, `GroupsRepository.placeUngrouped`, and the demo route. zh copy: 「安排剩下的人」; hint 「隨機補進還有空位的組，已分組的學生不會移動。」; results 「已安排 {n} 人」 and 「已安排 {n} 人，還有 {m} 人沒有空位」.
- [ ] **Step 7: Run** `flutter test test/features/roster/groups_test.dart test/demo`, `dart run tool/check_l10n.dart`. Expected: PASS.
- [ ] **Step 8: Commit** `Let staff place ungrouped students into the groups there are`.

### Task 3: Sign-up settings, view, join and leave (API)

**Files:**
- Create: `api/src/db/migrations/0042_group_signup.sql`, `api/src/services/roster/groupSignup.ts`, `api/test/routes/groupSignup.test.ts`
- Modify: `api/src/db/schema.ts`, `api/src/jobs/purgeCourses.ts` (`byCourse('course_group_settings')`), `api/src/lib/errors.ts`, `api/error-codes.json` (generated), `api/src/schemas/roster.ts`, `api/src/routes/members.ts`, `api/test/authz/matrix.ts`, `admin/src/lib/auditActions.ts`, `admin/src/lib/i18n-en.ts`, both `.arb` and `error_messages.g.dart` (generated)

**Interfaces:**
- Consumes: Task 1's `refusal`, `isCapacityExceeded`.
- Produces:

```ts
export interface GroupSignupJson {
  open: boolean; max_size: number | null; closes_at: number | null; server_now: number; my_group_id: string | null;
  groups: { id: string; name: string; member_count: number; places_left: number | null;
            members: { user_id: string; display_name: string; pending: boolean }[] }[];
}
type Viewer = { userId: string; staff: boolean; locale: UiLocale };
groupSignup(env, cid, viewer: Viewer): Promise<GroupSignupJson>
setGroupSignup(env, cid, viewer: Viewer, input: SignupBody, meta): Promise<GroupSignupJson>
joinGroup(env, cid, viewer: Viewer, groupId: string, meta): Promise<GroupSignupJson>
leaveGroup(env, cid, viewer: Viewer, meta): Promise<GroupSignupJson>
closeSignup(db: Database, cid: string, t: number, when?: SQL): SQLWrapper   // UPDATE … SET is_open = 0 WHERE is_open = 1
```

  `SignupBody` = `{ open: false } | { open: true; max_size: number; closes_at: number | null; group_count?: number }`, strict. `places_left` is null without a settings row, else `max(0, max_size - member_count)`. `pending` = `users.activated_at IS NULL`. Staff always get the groups; a student only while open. `my_group_id` is sent either way, null for staff.

- [ ] **Step 1: Migration and schema.** Columns and checks:

```sql
CREATE TABLE course_group_settings (
  course_id  TEXT PRIMARY KEY NOT NULL REFERENCES courses (id),
  is_open    BIGINT NOT NULL DEFAULT 0 CHECK (is_open IN (0, 1)),
  max_size   BIGINT NOT NULL CHECK (max_size BETWEEN 1 AND 1000),
  closes_at  BIGINT,
  updated_by TEXT,
  updated_at BIGINT NOT NULL
);
```

  Run `npm run migrations:lint && npx vitest run test/jobs/purgeCourses.test.ts`. Expected: PASS.
- [ ] **Step 2: Write the failing tests:**

```ts
it('staff open it: empty groups are made up to the number, a repeat makes none', ...)       // group_count 3 twice → 3 groups
it('a larger number adds groups and skips names in use', ...)                               // rename one to 第 05 組, ask for 6 → 6 distinct names
it('a student joins, switches and leaves', ...)                                             // my_group_id follows; one group_members row at most
it('two students, one last place: one 200, one group.errFull', ...)                         // Promise.all, 10 rounds, count never above max
it('one student joining two groups at once is in exactly one', ...)
it('a failed switch keeps the old place', ...)
it('joining the own group again is 200, also when it is over the limit', ...)
it('staff may go over the limit; places_left is 0 and others are refused', ...)
it('closed, past the deadline or never opened: group.errSignupClosed, for join and leave', ...) // set closes_at to the past in the table
it('a group deleted meanwhile, or of another course: 404', ...)
it('a student sees names only while open, never student or seat numbers', ...)              // body text does not contain the student number
it('GET /groups is what it was, open or not', ...)                                          // toEqual of the answer before opening
it('refuses a deadline in the past', ...)                                                   // 400 fields.closes_at = 'group.validation.closesAt'
it('archived: all writes 409 courses.errArchived, GET says open: false', ...)
it('join races delete, disband and removal: no orphan', ...)                                // Task 1's query
```

- [ ] **Step 3: Run them.** Expected: FAIL with 404.
- [ ] **Step 4: Implement the service.**
  - Join: `oneWrite` with `first: lockCourse(cid)`, the existing upsert, `auditWhen(…, wrote(0))`, and ONE check, so that the first failing reason wins: `CAST((SELECT CASE WHEN <not open or archived> THEN refusal('group_closed') WHEN <caller not an active student, or group not live in this course> THEN refusal('group_gone') WHEN <active students in the group other than the caller> >= max_size THEN refusal('group_full') END) AS integer)`. A caller already in the group skips the last branch. Zero rows written is success.
  - Map: `group_closed` → `group.errSignupClosed`, `group_gone` → `common.errNotFound`, `group_full` → `group.errFull`.
  - Leave: the same lock and the `group_closed` check, then delete the caller's row.
  - Open: after the lock, upsert the settings and insert the missing groups in SQL. Pass 200 candidates `{id, n, zh, en}` through `jsonRows`, drop those whose number or either name is used by a live group, take `GREATEST(0, group_count - live)` in order of `n`, with `default_number = n` and `sort` after the highest.
  - Notify `groups` after every write that changed something, settings included.
- [ ] **Step 5: Routes.** `GET` and `PUT /:cid/group-signup` (`MEMBER`; `STAFF` with `platformRateLimit('group-signup-set', '10/min')`), `PUT` and `DELETE /:cid/group-signup/membership` (`requireCourseRole(['student'])`, `platformRateLimit('group-signup', '30/min')`). Writes add `requireActiveCourse()`; GET sends `Cache-Control: private, no-store`. Matrix rows: `member`, `staff`, and `{ ...member, ta: 403, owner: 403 }` for membership with a body and state that succeed.
- [ ] **Step 6: Codes.** `npm run error-codes`, then in `app/` `dart run tool/check_error_codes.dart --codes ../api/error-codes.json --write`. zh: 「這一組已額滿，請選擇其他組別」, 「目前沒有開放選擇組別」, 「截止時間必須在現在之後」.
- [ ] **Step 7: Run** the new file, `test/authz/matrix.test.ts`, `npm run check:static`, `npm run error-codes:check`. Expected: PASS.
- [ ] **Step 8: Commit** `Add the group sign-up API`.

### Task 4: Course events close the period

**Files:**
- Modify: `api/src/services/roster/groups.ts` (`disbandAll`, `autoGroups`), `api/src/services/courses/lifecycle.ts` (`setCourseArchived`), `docs/02-SDD.md` (new §22.114, table list, endpoint table, 9.4.4), `docs/database.md`, `docs/01-feature-list.md` (new `T-ROS-14`, `S-ROS-02`, and its counts)
- Test: `api/test/routes/groupSignup.test.ts`

**Interfaces:** Consumes `closeSignup`.

- [ ] **Step 1: Write the failing tests:** `'disband all closes it'`, `'random groups close it'`, `'unarchiving does not open it again'` (open, archive, unarchive → `open: false`), `'a layout put back, an import and a member edit leave it open'`, `'a copied course has no period'`.
- [ ] **Step 2: Run them.** Expected: the first three FAIL.
- [ ] **Step 3: Implement** by adding `closeSignup` to the same `oneWrite`; on unarchive only `when: wrote(0)`.
- [ ] **Step 4: Run** the file and the archive tests (`grep -l unarchive test/routes/*.test.ts`). Expected: PASS.
- [ ] **Step 5: Write the documents**, then **commit** `Close group sign-up when groups are replaced or a course comes back`.

### Task 5: Student page and course banner (app)

Unseen until a period opens.

**Files:**
- Create: `app/lib/features/roster/group_signup_repository.dart`, `group_signup_page.dart`; Test: `app/test/features/roster/group_signup_test.dart`
- Modify: `app/lib/features/courses/courses_routes.dart` (`my-group` under `:cid`, above the course frame), `course_shell.dart`, `groups_page.dart` (`MyGroupButton`), `app/lib/demo/world/courses.dart`, both `.arb`, `app/test/helpers/course_fixtures.dart` (default closed answer), `app/test/core/routing/route_paths_test.dart`

**Interfaces:**
- Produces: `GroupSignup.fromJson`, `SignupGroup`, `SignupMember`; `GroupSignupRepository` with `get(cid)`, `open(cid, {required int maxSize, int? closesAt, int? groupCount})`, `close(cid)`, `join(cid, gid)`, `leave(cid)`, each returning `Future<GroupSignup>`; `groupSignupProvider` (`family` by course id) which can take an answer: `apply(GroupSignup)`; `GroupSignupPage({required String courseId})`; `GroupSignupBanner({required String courseId})`.

- [ ] **Step 1: Write the failing widget tests:**

```dart
testWidgets('the banner asks a student without a group to choose, and opens the page', ...);
testWidgets('the banner is quiet for a student with a group, and absent when closed', ...);
testWidgets('names, places and one button per group: join, full, leave', ...);
testWidgets('joining shows the answer without another read', ...);              // no second GET /group-signup
testWidgets('while a tap is on its way no other button works', ...);
testWidgets('a full group says so and the list is read again', ...);            // 409 group.errFull → toast + second GET
testWidgets('at the deadline the buttons go away without a reload', ...);       // clockProvider, device clock 1 h off server_now
testWidgets('my group opens the page while open and the dialog otherwise', ...);
testWidgets('GET /group-signup is asked once per course opened, and never by staff on the course frame', ...);
testWidgets('an error of the read shows no banner', ...);                       // the course page is unaffected
```

- [ ] **Step 2: Run them.** Expected: FAIL (files missing).
- [ ] **Step 3: Implement.** Offset = `server_now` minus the device clock at the answer; a timer ends the period on screen and is cancelled on dispose. Listen to the `groups` hint with `minInterval: Duration(seconds: 5)`; a refusal reads at once. Banner is a `UNotice(atPageTop: true)` below `MyStudentNoBanner`, for students in courses that are not archived. Copy (zh): title 「選擇組別」; 「同學會看到你的姓名」; 「{time} 截止」; 「加入」「退出」「已額滿」; 「請選擇組別」 with 「{time} 前」; pending member 「尚未登入」; closed 「目前沒有開放選擇組別」. Leaving asks first only when the group is full, as the place may be lost.
- [ ] **Step 4: Demo.** The four `group-signup` routes in `courses.dart`, with the same rules as the server; the main demo course starts closed.
- [ ] **Step 5: Run** the new file, `flutter test test/core/routing test/demo test/features/request_count_test.dart test/a11y test/layout`, `flutter analyze`, `dart run tool/check_l10n.dart`. Expected: PASS.
- [ ] **Step 6: Commit** `Add the page where students choose their group`.

### Task 6: Staff switch, warnings and privacy text

This turns the feature on.

**Files:**
- Create: `app/lib/features/roster/group_signup_staff.dart`; Test: `app/test/features/roster/group_signup_staff_test.dart`
- Modify: `groups_page.dart`, `app/lib/features/exam/exam_open.dart` (`openActivityAsking`), both `.arb`, `docs/security-privacy.md` line 12, SDD §22.114

**Interfaces:** Consumes Task 5's repository and provider. Produces `showGroupSignupDialog(BuildContext, WidgetRef, {required String courseId, required GroupsView view, GroupSignup? current})`, `GroupSignupCard({required String courseId, required GroupsView view})`.

- [ ] **Step 1: Write the failing widget tests:**

```dart
testWidgets('the number of groups is prefilled as students / places, rounded up, until it is typed over', ...); // 32 students, 5 → 7
testWidgets('too few places are pointed out and can still be saved', ...);
testWidgets('opening sends max_size, closes_at and group_count, then offers an announcement', ...);
testWidgets('while open: deadline, how many have no group, edit and close', ...);
testWidgets('random groups and disband say that sign-up closes, only while it is open', ...);
testWidgets('starting a group activity or a peer review while open asks first; an individual one does not', ...);
testWidgets('an archived course has no switch', ...);
```

- [ ] **Step 2: Run them.** Expected: FAIL.
- [ ] **Step 3: Implement.** Dialog copy (zh): 「讓學生自行分組」; 「每組人數」「組數」「截止時間（選填）」; 「開放期間，學生會看到各組成員的姓名。使用舊版 App 的學生需要更新。」; 「名額不足：{places} 個名額，{students} 位學生」. Lowering the number of groups deletes none, so the field says 「不會刪除現有的組別」. The announcement offer pushes `/courses/{cid}/announcements/new`. In `openActivityAsking`, for `isGroup` or peer activities only, read the sign-up once; if open, confirm 「學生仍可更換組別，這次會使用目前的分組。」; a failed read does not block starting.
- [ ] **Step 4: Privacy.** In the 姓名 row: 「同學在討論區、自己的小組、老師開放學生自行分組期間的分組名單、互為好友時看得到」. Search `site/` and the app's privacy copy for the same promise and change it in both languages if it is there.
- [ ] **Step 5: Run** the new file, `groups_test.dart`, the exam and live console tests, `flutter analyze`, `dart run tool/check_l10n.dart`. Expected: PASS.
- [ ] **Step 6: Try it** on a local API with one teacher and two students: open, take the last place from both at once, let the deadline pass, place the rest. Then run every check in `CLAUDE.md`.
- [ ] **Step 7: Commit** `Let staff open group sign-up`.
