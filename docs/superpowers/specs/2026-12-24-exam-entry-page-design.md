# Exam entry page

Status: approved 2026-12-24.

## Why

A student who opens an exam, in a browser, Safe Exam Browser (SEB) or Take a Test, lands directly on the questions.
They should first see who they are signed in as and which exam this is, and start it themselves. This catches a wrong
account, a wrong exam and an accidental tap. It is not an anti-cheating measure.

## What the student sees

```
        Midterm (course name)
  Name            Lin
  Student number  S001
  Account         student@unicou.test
  Questions       20
  Ends at         15:30 (42 minutes left)

  [proctoring notice, only when the exam is monitored]

  [ Start ]
  Not you? Leave the exam
```

- Shown to every student, for every exam, after the SEB / Take a Test check and before any question is read.
- Shown only when the exam is open for this student and they have not started this run.
- Already started, handed in, over, or not open yet: the page is skipped and today's screens show.
- The deadline is the class's (or the student's own, with extra time or a make-up). **It keeps running on this page**,
  so the page shows the time left. It follows an extension, and gives way to the closed screen if the exam ends.
- A missing student number is shown as "not set" and does not block starting.
- "Leave the exam" does what the page's back button does. In an exam-only session, which has no back button, it signs out.

## Approaches

1. **Server provides the entry information (chosen).** A read-only request that never starts the paper. It gives the
   question count for SEB exams too, and a student who already started goes straight back in on any device. It needs a
   server and an App change.
2. App only. Smaller, but no question count for SEB exams, and the confirmation is remembered per device only.
3. Server refuses the questions until an explicit start. Rejected: Apps not yet updated could not take exams.

## Server

`GET /activities/{aid}/exam-entry`, course students only, `Cache-Control: private, no-store`.

| Field | Meaning |
| --- | --- |
| `state` | `ready` (show the page), `started`, `submitted`, `unavailable` (not open for this student), `not_exam` |
| `run_no` | The current run |
| `title`, `course_title` | The exam title follows the existing rule that hides a title taken from a question |
| `display_name`, `student_no`, `email` | The signed-in student; `student_no` may be null |
| `question_count` | Questions this student will get: undrawn questions plus the number drawn from each group |
| `ends_at` | This student's deadline, or null without one |
| `monitor`, `monitor_fullscreen` | Whether to show the proctoring notice and enter full screen |

- It reads with the existing `create: false` path: no submission, no start time, no question draw.
- It returns no question text, options or draw-group details. It therefore does not require SEB itself; the questions stay
  protected as they are now.
- Fields other than `state` are omitted for `not_exam`.
- The exam-only session's allowlist gains this one call.
- `GET /activities/{aid}` keeps starting the paper, so older Apps work unchanged.

## App

- One entry gate widget, used everywhere a student can reach a paper: the exam page, the exam-only session page
  and the single-activity page (the course's Live page only links to the exam page). It must sit above the shared answering view, because that view can read
  the paper, and so start it, before it knows the activity is an exam.
- Start opens the paper. For a monitored exam it also records the existing proctoring acceptance and enters full screen,
  so there is one tap instead of two.
- A student who already started but opens a monitored exam on a new device still gets today's proctoring notice there.
- The gate asks again when the exam opens, a make-up begins or a new run starts, so a student already waiting on the page
  is not dropped into the questions.
- If the request fails, show the error with a retry. Two exceptions go straight to the paper: the student already pressed
  Start for this run on this device (kept locally, so losing the network does not lock them out), and a server without
  this request (404).
- New text goes into every existing l10n language.

## Side effects

- Teachers' monitoring shows a student on this page as "not entered". Today, opening the page counts as entered.
- `started_at` becomes the time the student pressed Start, which makes the time-taken figures more accurate.

## Not included

Teacher settings for this page, a required checkbox, custom instructions, and changes to deadlines or scoring.

## Tests

- API: each `state`; the request creates no submission and draws nothing; extra time and make-up deadlines; question count
  with and without draw groups; hidden title; no question content in the answer; staff and other courses refused; an
  exam-only session may call it for its own exam only.
- App: no paper request before Start, from each of the three entrances; skipped states; proctoring in one tap; waiting page
  when the exam opens, is extended or closes; failure, offline and 404 behaviour; narrow screens and large text.
- By hand: a normal browser, SEB and Take a Test.

## Documents to update

`docs/01-feature-list.md`, `docs/02-SDD.md` (API table, 22.28, 22.30) and `docs/05-seb-api.md` §4.2. The last one also
gets the draft calls already added to the allowlist.
