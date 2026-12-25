# Exam entry page: implementation plan

**Goal:** every student sees who they are and which exam this is, and presses Start, before any question is read.

**Spec:** `docs/superpowers/specs/2026-12-24-exam-entry-page-design.md`

**Carried out by** the lead in one session, test first. Nothing is committed unless the user asks.

## Review focus

- The exam opens, or a make-up begins, while the student waits on the "not open yet" screen: the entry page must appear.
- The exam ends or is extended while the entry page shows.
- Offline after pressing Start and reloading: straight to the paper.
- Reading the entry information must never create a submission or draw questions.
- A second account on the same device must not inherit the first one's "already pressed Start".

## Task 1: server

- Create `api/src/services/exams/entry.ts`: `examEntry(env, id, { userId, studentHistory }): Promise<ExamEntry>`.
- Modify `api/src/services/exams/exams.ts`: export the read-only paper lookup.
- Modify `api/src/routes/activities.ts`: `GET /:aid/exam-entry`, students only, `private, no-store`.
- Modify `api/src/services/seb/examScope.ts`: allow the call for the session's own exam.
- Tests: `api/test/routes/examEntry.test.ts`, one case in `test/seb/examSession.test.ts`, one row in
  `test/authz/matrix.test.ts`, one line in `test/mcp/scope.test.ts`.

## Task 2: App

- Create `app/lib/features/exam/exam_entry.dart`: `ExamEntry` model, `ExamEntryStore` (start pressed: user and run),
  `ExamEntryGate({courseId, activityId, child, onLeave})` and the page itself.
- Modify `exam_repository.dart`: `Future<ExamEntry> entry(String aid)`.
- Wrap `StudentActivityView` in `ExamPage`, `ExamSessionPage` and `StudentActivityPage`, inside `SebGate`.
- Share the proctoring notice's text between the entry page and the existing notice.
- Strings in `app_zh.arb`, `app_zh_TW.arb` and `app_en.arb`.
- Test: `app/test/features/exam/exam_entry_test.dart`.

## Task 3: documents, then checks

- `docs/01-feature-list.md`, `docs/02-SDD.md`, `docs/05-seb-api.md` §4.2.
- API and App checks from `CLAUDE.md`; by hand in a browser, SEB and Take a Test.
