# Local Cache Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** From its second start on, the App opens on the last known content and refreshes it in the background.

**Architecture:** `PageCache` holds trimmed server JSON in memory and in `LocalStore`. The session restores the saved account at once and confirms it behind a gate that holds every other request. Pages read display providers ("server's answer, else the copy"); existing data providers keep their meaning.

**Tech Stack:** Flutter 3.50.4, Riverpod 3, Dio 5, shared_preferences. No new dependency.

**Spec:** `docs/superpowers/specs/2026-12-31-local-cache-design.md`

## Global Constraints

- A copy lives 14 days; at most 12 courses; at most 256 KB per entry. Return to the App refreshes after 5 minutes.
- Session scope, user id in the name: `StoreKey.session('page_cache.<userId>.<entry>')`.
- Allowed fields only; never grades, exams, answers, rosters, friends, study progress or socket tickets.
- `homeProvider`, `coursesProvider`, `personalTimetableProvider`, `courseProvider`: their `value` and `future` never hold a copy.
- No API change. Code and comments in English; copy in both `.arb` files.
- All commands run in `app/`. Existing tests are not weakened.

## Review Focus

- Slow storage or malformed JSON at start: the App starts as if there were no copy (Task 1).
- Signing out while an answer is on its way: nothing is written afterwards (Task 1).
- Signing out while the background check runs: the person is not signed back in (Task 2).
- Another account signed in on this browser: no request of the first goes out as the second (Task 2).
- Opened after midnight or on another weekday: today's classes are today's (Task 4).

---

### Task 1: The store

**Files:**
- Create: `lib/core/storage/page_cache.dart`
- Test: `test/core/storage/page_cache_test.dart`

**Interfaces:**
- Consumes: `LocalStore`, `StoreKey`, `clockProvider`
- Produces:
  - `typedef CachedPage = ({Map<String, dynamic> data, DateTime savedAt})`
  - `class PageCache { PageCache(LocalStore store, DateTime Function() clock, {bool enabled = true}); Future<void> load(String userId); CachedPage? read(String userId, String entry); Future<void> write(String userId, String entry, Map<String, dynamic> data); Future<void> remove(String userId, String entry); Future<void> clear(); }`; `read` is synchronous, from memory
  - `final pageCacheProvider = Provider<PageCache>`
  - `abstract final class CacheEntry { static const account = 'account', home = 'home', courses = 'courses', timetable = 'timetable'; static String course(String cid) => 'course.$cid'; }`
  - `Map<String, dynamic> cacheable(String entry, Map<String, dynamic> json)`, called by `write`

Allowed fields: `home`: `server_now, todo, announcements, unread_count, course_unread, friend_requests, has_unread`. `timetable`: `entries, has_history`. `courses`: `results`. `course.*`: the keys `CourseDetail.fromJson` reads, without `live_ticket`, `exams_today`, `my_student_no`, `my_student_no_state`. `account`: the keys `SignedIn.fromJson` reads, without `exam_session`.

- [ ] **Step 1: Write the failing tests**
  - `what was written is there after a restart` — a second `PageCache` after `load('u1')` reads the same data and time
  - `only allowed fields are kept` — home JSON with `live`, `today`, `study`, `live_ticket`, `grades` keeps none of them
  - `older than 14 days reads as null and is removed`; a `savedAt` in the future counts as too old
  - `malformed JSON, a list, or storage that throws reads as null`
  - `the 13th course drops the one saved longest ago`
  - `an entry over 256 KB is not kept, and the older copy of it goes`
  - `another user reads nothing`
  - `clear() during a write leaves nothing in memory or storage` (use a generation counter)
  - `LocalStore.clearSession removes every entry`
- [ ] **Step 2: Run** `flutter test test/core/storage/page_cache_test.dart` — Expected: FAIL
- [ ] **Step 3: Implement**
- [ ] **Step 4: Run** the same — Expected: PASS
- [ ] **Step 5: Commit** `feat(app): a store for the last known pages`

### Task 2: Start from the saved account, confirm it in the background

**Files:**
- Create: `lib/core/network/interceptors/session_gate.dart`
- Modify: `lib/core/network/api_client.dart`, `lib/core/network/providers.dart`, `lib/core/auth/session.dart`, `lib/features/auth/splash_page.dart`, `lib/main_demo.dart` (`PageCache(enabled: false)`)
- Test: `test/core/network/session_gate_test.dart`, `test/features/auth/session_restore_test.dart`

**Interfaces:**
- Consumes: `PageCache`, `CacheEntry.account`
- Produces:
  - `class SessionGate { void hold(Future<void> Function() confirm); void open(); void drop(); Future<void> pass(); }`: open at first. While held, `pass()` runs `confirm` once for all callers; a network failure throws `client.errNetwork` and leaves it held, so the next caller tries again. `drop()` fails everyone waiting with `client.errNetwork` and opens
  - `class SessionGateInterceptor extends Interceptor`, first in `dio.interceptors`; a request with `extra['session'] == true` passes
  - `final sessionGateProvider = Provider<SessionGate>`; `ApiClient(..., SessionGate? gate)`

Order in `_bootstrap`: exam login, owed sign-out, `mayHaveSession`, **restore**, server. Restore only when none of these hold: `examLoginCodeProvider` set, `inSafeExamBrowser()` (through a provider, for tests), no saved account, `termsAccepted` false. It loads the cache, holds the gate, sets `SignedIn` and returns; `confirm` is the present server part. The account JSON has no user id outside itself, so `StoreKey.session('page_cache.owner')` names whose copy to load. Save the account wherever a `GET /me`, `PATCH /me`, refresh or sign-in answer sets `SignedIn`, never with an `exam_session`. Every sign-out path calls `PageCache.clear()`.

- [ ] **Step 1: Write the failing gate tests**
  - `ten requests at once make one check, then all go out`
  - `no connection: they fail with client.errNetwork, and the next request checks again`
  - `drop() fails the waiting ones; none reaches the adapter`
- [ ] **Step 2: Write the failing session tests**
  - `a saved account is signed in before GET /me is answered`
  - `phone with an expired access token: exactly one POST /auth/refresh, though Home asks at once`
  - `no connection: still signed in; the check runs again with the next request`
  - `401 and a refused refresh: signed out, SessionNotice.ended, no entry left`
  - `another account answers: signed in as u2, u1's entries gone, u1's waiting POST never sent`
  - `signing out during the check stays signed out`
  - `not restored: owed sign-out, exam code, exam browser, exam session, terms not accepted` (one test each)
  - `changed terms in the answer lead to /consent`
- [ ] **Step 3: Run** `flutter test test/core/network/session_gate_test.dart test/features/auth/session_restore_test.dart` — Expected: FAIL
- [ ] **Step 4: Implement.** `SplashPage` also holds the launch screen on phones, for at most 300 ms there, so its spinner does not flash while storage is read (`FirstPage.holdLaunchScreen({Duration longest})`).
- [ ] **Step 5: Run** the same, then `flutter test test/features/auth test/core/network test/core/push test/features/outbox` — Expected: PASS
- [ ] **Step 6: Commit** `feat(app): open with the saved account and confirm it in the background`

### Task 3: Start with the saved config

**Files:**
- Modify: `lib/core/config/app_config.dart`, `lib/main.dart`
- Test: `test/core/config/config_for_start_test.dart`

**Interfaces:**
- Produces: `configForStart(Future<AppConfig> pending, {required bool ios, AppConfig? saved})`; `AppConfig.saved` (bool, default false); `loadAppConfig` stores a reached answer under `StoreKey.global('app_config')`

- [ ] **Step 1: Write the failing tests**
  - `with a saved config the start does not wait, and pending comes as the late answer`
  - `the late answer replaces a saved config` (today only an unreached one is replaced)
  - `a saved config with an unreachable server keeps the saved values`
  - `a late min_app_version above this build shows the required-update page`
  - `malformed saved config: waits as today`
- [ ] **Step 2: Run** `flutter test test/core/config` — Expected: FAIL
- [ ] **Step 3: Implement**
- [ ] **Step 4: Run** the same — Expected: PASS
- [ ] **Step 5: Commit** `feat(app): start with the saved config`

### Task 4: Home, the course list and the timetable from the copy

**Files:**
- Create: `lib/shared/widgets/saved_copy.dart`, `lib/features/home/shown_home.dart`, `lib/features/courses/shown_courses.dart`, `lib/features/timetable/shown_timetable.dart`
- Modify: `home_repository.dart`, `courses_repository.dart`, `personal_timetable.dart` (write after a good answer, when `ref.mounted` and the user is still the same), `home_page.dart`, `home_today.dart`, `home_header.dart` if it reads `homeProvider`, `course_list_page.dart`, `timetable_page.dart`, both `.arb` files
- Test: `test/shared/saved_copy_test.dart`, `test/features/home/home_saved_test.dart`, `test/features/courses/course_list_saved_test.dart`, `test/features/timetable/timetable_saved_test.dart`

**Interfaces:**
- Consumes: `PageCache.read/write`, `isTransient`
- Produces:
  - `typedef Shown<T> = ({AsyncValue<T> value, DateTime? savedAt, bool offline})`; `savedAt` is null for the server's answer
  - `Shown<T> shownOf<T>(AsyncValue<T> server, CachedPage? copy, T Function(Map<String, dynamic>) parse)`: the server's value if it has one; else the copy while loading or after a transient error (`offline` true); else the server's error. A copy that does not parse counts as none
  - `shownHomeProvider`, `shownCoursesProvider`, `shownTimetableProvider`
  - `SavedCopyNote(savedAt)`; l10n `savedCopyAt`: 「上次更新：{time}」 / "Last updated: {time}", with the date when it is not today

Home from the course answer that rides along (`courses=1`) writes the `courses` entry too. The Home copy has no live rows and `offsetMs` 0; its `today` is `todayOnOwnClock(savedCourses, savedEntries, now)`.

- [ ] **Step 1: Write the failing tests**
  - `shownOf`: one test per case above, and `403 shows the error, not the copy`
  - `Home shows the copy on the first frame, no HomeSkeleton, then the server's rows`
  - `Home saved on Monday and opened on Tuesday lists Tuesday's classes`
  - `an attendance sheet open when the copy was made is not shown until the server answers`
  - `no connection: the note shows the time, and pull to refresh reads again`
  - `the scroll position stays when the answer replaces the copy`
  - `course list and timetable show the copy, then the answer`
  - `class reminders are not planned from a copy` (`coursesProvider.future` still waits)
  - `an empty saved course list shows loading, not "no courses yet"`
  - `an answer landing after sign-out is not written`
- [ ] **Step 2: Run** the four files — Expected: FAIL
- [ ] **Step 3: Implement**
- [ ] **Step 4: Run** `flutter test test/shared test/features/home test/features/courses test/features/timetable` — Expected: PASS
- [ ] **Step 5: Commit** `feat(app): Home, courses and the timetable open on the last known content`

### Task 5: The course frame from the copy

**Files:**
- Create: `lib/features/courses/shown_course.dart`
- Modify: `courses_repository.dart` (`courseProvider` writes `CacheEntry.course(cid)`, removes it on 403 / 404), `course_shell.dart`, `course_role_gate.dart`, `meetings_editor.dart` (`MeetingTimesButton`)
- Test: `test/features/courses/course_shell_saved_test.dart`

**Interfaces:**
- Consumes: `Shown`, `shownOf`
- Produces: `shownCourseProvider(String cid)`

Editing needs the server's `rev`: settings, setup and the banners' buttons keep reading `courseProvider`.

- [ ] **Step 1: Write the failing tests**
  - `a course opened before shows title and tabs on the first frame, no course-tabs-skeleton`
  - `a role that changed since (ta to student) changes the tabs with the answer`
  - `403 removes the copy and shows the error`
  - `settings wait for the server's answer`
- [ ] **Step 2: Run** the file — Expected: FAIL
- [ ] **Step 3: Implement**
- [ ] **Step 4: Run** `flutter test test/features/courses test/features/live` — Expected: PASS
- [ ] **Step 5: Commit** `feat(app): a course opened before shows its frame at once`

### Task 6: Refresh on return

**Files:**
- Modify: `home_live.dart`, `personal_timetable.dart`, `course_shell.dart`
- Test: `test/features/home/home_live_test.dart`, `test/features/timetable/timetable_saved_test.dart`, `test/features/courses/course_shell_saved_test.dart`

**Interfaces:**
- Produces: `const pageResumeMaxAge = Duration(minutes: 5)` in `page_cache.dart`

- [ ] **Step 1: Write the failing tests**
  - `back after 4 minutes: no request; after 6: one GET /me/home`
  - `back after 6 minutes with the socket reconnecting: still one GET /me/home` (both go through `HomeLive._refresh`, whose debounce joins them)
  - `the timetable and the open course: the same 4 and 6 minutes`
  - `the page stays on screen meanwhile, no skeleton`
- [ ] **Step 2: Run** the three files — Expected: FAIL
- [ ] **Step 3: Implement**
- [ ] **Step 4: Run** the same — Expected: PASS
- [ ] **Step 5: Commit** `feat(app): refresh pages older than five minutes on return`

### Task 7: Documents and the full check

**Files:**
- Modify: `docs/02-SDD.md` (§16.6, §16.8, a new §22.114 or the next free number, in Chinese), `docs/security-privacy.md` (what the App keeps on the device, shared computers, in Chinese)

- [ ] **Step 1:** §16.8 replaces 「不做持久化離線快取」 with the rules of the spec; the new section describes the behaviour, the gate and the limits; the privacy document lists what is kept, for how long, unencrypted, and when it goes
- [ ] **Step 2: Run** every `app/` command under "Before pushing" in `CLAUDE.md` — Expected: PASS
- [ ] **Step 3:** In Chromium with the network throttled, open the App twice: the second start shows Home with no spinner; offline shows the note
- [ ] **Step 4: Commit** `docs: the local cache in the SDD and the privacy document`
