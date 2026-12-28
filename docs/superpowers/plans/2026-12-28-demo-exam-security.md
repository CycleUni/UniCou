# Demo exam security Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Three demo exams that trigger real full screen, Take a Test and Safe Exam Browser.

**Architecture:** The demo's in-memory world gets three exams and answers their `seb/*` requests from what the page detected about its
browser. A single `?exam=` parameter starts the demo on one of them. The build writes one `.seb` file per language into `/demo/seb/`.

**Tech Stack:** Flutter 3.50.4 (Web), Riverpod, go_router; Dart build tools; bash.

**Spec:** docs/superpowers/specs/2026-12-28-demo-exam-security-design.md

## Global Constraints

- Nothing changes in the real App: hooks default to "none" and only `lib/demo/` and `lib/main_demo.dart` set them.
- The page requests nothing outside `/demo/`; `tool/check_demo.mjs` must still pass.
- Every demo text has Chinese and English (`t(zh, en)`); App strings go in `app_zh.arb` and `app_en.arb`, then `flutter gen-l10n`.
- Code and comments in English; `docs/02-SDD.md` and `docs/05-seb-api.md` stay in Chinese.
- Commit after each task; do not push.

## Review Focus

- Take a Test leaves `#enforceLockdown` in the address: the demo still opens the exam (Task 1).
- `?exam=` has an unknown value: the demo opens as if it were absent (Task 1).
- A reload on another page with `?exam=` still in the query: the visitor stays on that page (Task 1).
- The SEB exam opened inside Take a Test, or the other way round: still "use SEB / Take a Test" (Task 2).
- The site has two local origins: the file uses the first, and the build does not fail (Task 4).

---

### Task 1: Which exam the address asks for

**Files:**
- Create: `app/lib/demo/demo_exams.dart`
- Test: `app/test/demo/demo_exams_test.dart`

**Interfaces:**
- Produces:
  - `enum DemoExam { fullscreen, tat, seb }` with `String get id` (`demo-exam-fullscreen`, `demo-exam-tat`, `demo-exam-seb`), `String get path`
    (`/courses/<DemoBackend.courseId>/exam/<id>`), `String param({required bool english})` (`seb`, `seb-en`), `static DemoExam? byId(String id)`
  - `({DemoExam exam, bool english})? demoExamOf(Map<String, String> query)`
  - `String? demoStartPath(Uri page)`: where the demo must go first, or null to leave the address alone
  - `String demoSebFile({required bool english})` → `seb/exam-zh.seb` / `seb/exam-en.seb`
  - `Uri demoSebLink(Uri base, {required bool english})`, `String demoTatLink(Uri base, {required bool english})`

- [ ] **Step 1: Write the failing tests**

```dart
final base = Uri.parse('https://unicou.app/demo/');
test('the exam and language come from one parameter', () {
  expect(demoExamOf({'exam': 'tat-en'}), (exam: DemoExam.tat, english: true));
  expect(demoExamOf({'exam': 'seb'}), (exam: DemoExam.seb, english: false));
  for (final bad in ['', 'x', 'SEB', 'seb-fr']) expect(demoExamOf({'exam': bad}), isNull);
  expect(demoExamOf({}), isNull);
});
test('starts on the exam unless the address already has a page', () {
  expect(demoStartPath(Uri.parse('$base?exam=tat')), DemoExam.tat.path);
  expect(demoStartPath(Uri.parse('$base?exam=tat#enforceLockdown')), DemoExam.tat.path);
  expect(demoStartPath(Uri.parse('$base?exam=tat#/home')), isNull);
  expect(demoStartPath(Uri.parse('$base?quit=seb')), '/seb/quit');
  expect(demoStartPath(Uri.parse('$base?exam=nope')), isNull);
});
test('links open the real programs', () {
  expect('${demoSebLink(base, english: false)}', 'sebs://unicou.app/demo/seb/exam-zh.seb');
  expect('${demoSebLink(Uri.parse('http://localhost:8787/demo/'), english: true)}', 'seb://localhost:8787/demo/seb/exam-en.seb');
  expect(demoTatLink(base, english: true), 'ms-edu-secureassessment:https://unicou.app/demo/?exam=tat-en#enforceLockdown');
});
```

- [ ] **Step 2:** `cd app && flutter test test/demo/demo_exams_test.dart`. Expected: FAIL, file missing.
- [ ] **Step 3:** Implement the interface. Links drop the base's own query and fragment.
- [ ] **Step 4:** Same command. Expected: PASS.
- [ ] **Step 5:** Commit `feat(demo): an address opens one of three exams`.

### Task 2: The three exams and their security answers

**Files:**
- Create: `app/lib/demo/world/exams.dart` (part of `demo_world.dart`)
- Modify: `app/lib/demo/demo_world.dart` (seed after `_buildActivities()`; routes; `refused`), `app/lib/demo/demo_backend.dart`
- Test: `app/test/demo/demo_exams_test.dart`

**Interfaces:**
- Consumes: Task 1.
- Produces: `DemoBackend({..., Uri? page, bool inSeb = false, bool inTakeATest = false})`, passed on to `DemoWorld`; `page` defaults to
  `https://demo.invalid/demo/`.

Values: titles 全螢幕考試／Full-screen exam, Take a Test 考試／Take a Test exam, Safe Exam Browser 考試／Safe Exam Browser exam. Three questions
each (single, multi, single), 10 points each. Exam settings: `monitor: true`, `monitor_fullscreen` only for `fullscreen`, `score_on_submit: true`,
`timing: class`, `duration_sec: null`, `ends_at: null`. Student: `status: open`, `opened_at: _t0`. Teacher: `status: ready`.

- [ ] **Step 1: Write the failing tests** (`ask` as in `demo_live_test.dart`)
  - `a student may start each exam; a teacher finds them ready`: `exam-entry` state is `ready` for the student; `GET /activities/:id` `status` is `open` / `ready`; `monitor_fullscreen` is true for `fullscreen` alone.
  - `only its own browser opens a locked exam`: `seb/status` `satisfied` for each of {neither, inSeb, inTakeATest} × {seb, tat, fullscreen}: `fullscreen` always, `seb` only with `inSeb`, `tat` only with `inTakeATest`; `methods` names the one way in; `reason` is null.
  - `the buttons get links to the real programs`: `POST …/seb/launch` gives `launch_url` `sebs://…/demo/seb/exam-zh.seb` and `download_url` `https://demo.invalid/seb/exam-zh.seb`; `POST …/take-a-test/launch` gives `demoTatLink`; for `DemoBackend.examId` both answer 403 `client.errDemoReadOnly`.
  - `the teacher's security page matches`: `seb/settings` parsed by `SebSettings.fromJson`: `seb` has `mode` required and `tat.mode` off; `tat` the reverse; `fullscreen` both off and `monitor.fullscreen` true.
  - `a paper is handed in and scored`: `GET` then `POST …/submission` answers 200/201 and `exam-entry` says `submitted`.
- [ ] **Step 2:** `flutter test test/demo/demo_exams_test.dart`. Expected: FAIL.
- [ ] **Step 3:** Implement; move the two launch routes from `refused` to `routes`.
- [ ] **Step 4:** `flutter test test/demo`. Expected: PASS, `demo_endpoints_test.dart` included.
- [ ] **Step 5:** Commit `feat(demo): exams with full screen, Take a Test and SEB`.

### Task 3: Start-up, leaving SEB and the teacher's button

**Files:**
- Create: `app/lib/features/exam/try_exam.dart`, `app/lib/demo/demo_page_web.dart`, `app/lib/demo/demo_page_native.dart`
- Modify: `app/lib/main_demo.dart`, `app/lib/demo/demo_app.dart`, `app/lib/demo/demo_backend.dart` (`DemoAdapter` serves `/seb/` as static files),
  `app/lib/features/activities/question_bank_page.dart` (row `trailing` when there is no count), `app/lib/l10n/app_{zh,en}.arb`
- Test: `app/test/demo/demo_exams_app_test.dart`, `app/test/demo/pages.json`

**Interfaces:**
- Produces:
  - `final tryExamProvider = Provider<VoidCallback? Function(String activityId)>((_) => (_) => null);`
  - `demo_page_*`: `void startAt(String path)` (replaces the address's hash; native: nothing), `void openDemo(String query)` (loads the demo with that query)
  - `demoBackendFor(Map<String, String> query, {Uri? page, bool inSeb, bool inTakeATest})`: a valid `?exam=` or `?quit=seb` means student; `-en` means English
  - l10n `examTryAsStudent`: 以學生身分試考 / Try as a student

- [ ] **Step 1: Write the failing widget tests**
  - `the teacher tries an exam as a student`: in the course's activities, each of the three rows has the `try-exam-<id>` button, no other row does; tapping the SEB one calls the opener with `?exam=seb` (`?exam=seb-en` in English), and keeps `banner=0` when it was there.
  - `full screen is asked for on start, and the paper is covered outside it`: with a fake `ExamBrowser`, starting the exam calls `enter()` once; setting `full` to false shows `exam-fullscreen-cover`.
  - `a locked exam asks for its program, and opens inside it`: `seb-required` shows without `inSeb`; with `inSeb` the entry page shows, and Back then `seb-leave-confirm` calls the leave function.
- [ ] **Step 2:** `flutter test test/demo/demo_exams_app_test.dart`. Expected: FAIL.
- [ ] **Step 3:** Implement. `main_demo.dart` calls `startAt` before `runApp`; `demo_app.dart` overrides `tryExamProvider`, `sebLeaveProvider` (loads `?quit=seb`) and, only when `inSeb`, `sebLockAtStartProvider`.
- [ ] **Step 4:** Add the three exam pages to `pages.json` (`student`) and their `/activities/<id>/seb` pages (`teacher`). `flutter test test/demo test/features/activities test/features/seb`. Expected: PASS.
- [ ] **Step 5:** Commit `feat(demo): teachers can try an exam as a student`.

### Task 4: The SEB file in the site build

**Files:**
- Create: `app/tool/gen_demo_seb.dart`
- Modify: `scripts/build-site.sh` (after `build_demo.sh`, with the first origin), `app/tool/gen_headers.dart` (`/demo/seb/*`: `Content-Type: application/seb`, `Cache-Control: no-cache`), `app/tool/check_demo.mjs`
- Modify: `docs/02-SDD.md` §22.79, `docs/05-seb-api.md` §7
- Test: `app/test/tool/gen_demo_seb_test.dart`, `app/test/tool/gen_headers_test.dart`

**Interfaces:**
- Consumes: `DemoExam.param`, `demoSebFile`. If `demo_exams.dart` cannot be imported by a plain Dart script, keep it free of Flutter imports.
- Produces: `List<int> demoSebBytes({required String origin, required bool english})`; `dart run tool/gen_demo_seb.dart --out <demo dir> --origin <origin>`

File: gzip(`plnd` + gzip(plist XML)). Keys: `originatorVersion` UniCou, `startURL` `<origin>/demo/?exam=seb[-en]`, `quitURL` `<origin>/demo/?quit=seb`,
`allowQuit` true, `sendBrowserExamKey` true, `URLFilterEnable` true, `URLFilterEnableContentFilter` false, `urlFilterRules` one allow rule
`<origin>/demo/*`, `examSessionClearCookiesOnStart` true, `browserViewMode` 1. No `hashedQuitPassword`.

- [ ] **Step 1: Write the failing tests:** unpack `demoSebBytes` and expect the prefix, each key above and no `hashedQuitPassword`; expect the two header lines in `demoHeadersFor`.
- [ ] **Step 2:** `flutter test test/tool`. Expected: FAIL.
- [ ] **Step 3:** Implement; update both documents.
- [ ] **Step 4:** `flutter test test/tool`. Expected: PASS. Then read a generated file with the API's own reader (`readSebFile`, `api/src/services/seb/file.ts`): same keys.
- [ ] **Step 5:** Commit `feat(demo): build the SEB file with the site`.

### Task 5: In a real browser

- [ ] **Step 1:** `scripts/build-site.sh local`, then `node app/tool/check_demo.mjs`. Expected: `nothing left /demo/`.
- [ ] **Step 2:** With Playwright on the built demo: start the full-screen exam and check `document.fullscreenElement`, leave it, see the cover; as Windows, read the link behind each open button; with a `SafeExamBrowser` object, and with a `SecureBrowser` object, see the exam's entry page; open `?exam=tat#enforceLockdown`. Keep screenshots.
- [ ] **Step 3:** Run the `app/` checks of CLAUDE.md "Before pushing". Expected: all pass.
- [ ] **Step 4:** Give the user the two manual checks: SEB and Take a Test on Windows.
