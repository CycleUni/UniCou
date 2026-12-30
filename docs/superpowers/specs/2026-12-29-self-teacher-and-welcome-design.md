# Unused self-service teachers, and the welcome page

Status: approved 2026-12-29.

## Why

With `TEACHER_REVIEW="0"` anyone becomes a teacher with one tap, and stays one. A teacher can look people up by email, so
an account that never teaches should not keep the role. The first sign-in asks the question in a small dialog that also
takes effect at one tick, explains nothing about the App, and on phones comes after the system's notification prompt.

## A. Self-service teachers who open no course

**Who.** Only accounts that made themselves teachers (`approveBySelf`). Never: school sign-in (SSO), the school's roster,
the staff mail domain, a reviewer's approval, an admin setting the role. An account that made itself a teacher and is
later confirmed by any of these is exempt from then on.

**Rule.**
- 23 days or more after becoming a teacher, with no course: one notice (inbox and push).
- 30 days or more after becoming a teacher, and 7 days or more after the notice, still no course: back to student.
- Existing self-service teachers get the notice at the first run, so nobody loses the role without 7 days' warning.
- "Has a course" = owner or co-teacher of a non-sample course, archived and deleted ones included. Seen once, the account
  is exempt for good, also when that course is purged later. A teaching assistant is not demoted while they are one.
- Going back changes the role only: no data is deleted, no sign-out. The person is told, and may become a teacher again
  (a new 30 days).

**State.** A table of its own, `self_teachers (user_id PK → users ON DELETE CASCADE, since BIGINT, notified_at BIGINT NULL)`,
because the roster import inserts `users` rows by column position. A row means "made themselves a teacher, not proven yet";
whatever proves it deletes the row. The migration fills it from teachers whose latest application was approved with
`closed_via = 'self'`.

**Job.** Daily with the 07:00 Taipei group, since it pushes. Same guarantees as `jobs/questionSetExpiry.ts`: the notice's
time is written in one statement with its inbox row, and the demotion checks every condition again on the row it changes.
Each demotion is audited.

### Approaches

1. **A table for unproven self-service teachers (chosen).** Explicit, and each trusted path has one thing to do.
2. Work it out from `teacher_applications`. No migration, but closed applications are deleted after 183 days, and an
   admin's later confirmation leaves no trace there.
3. A column on `users`. Clashes with the inserts by position.

## B. Welcome page

A full-screen page in place of the dialog, for the same accounts as today: a brand-new student account's first sign-in.
A new account that is already a teacher (school sign-in) is not asked, as today.

1. **What UniCou is**: a few short points.
2. **Notifications**: what they are for, then "turn on" or "not now". Only the button opens the system's prompt; the
   automatic prompt after sign-in waits until this page is done. "Not now" is respected for that launch. Skipped when push
   is not available on the device or is already allowed.
3. **Student or teacher**: two cards. Student finishes at once. Teacher needs two confirmations: a tick on "I really am a
   teacher" under the consequences (others see a teacher; back to student after 30 days without a course), then a
   confirmation dialog.

"Become a teacher" on the account page uses the same two confirmations. Nothing is sent before the second one.

## C. Course storage

Limits exist and stay as they are (30 GB per course, 2 GB and 5,000 files per person in a course). One fix: when the
course is full, `max_bytes` reports the person's own remainder; it must be the smaller of the two remainders.

## Not included

Showing the days left on the account page, changing `TEACHER_REVIEW`, changing any storage limit.

## Update 2026-12-30: scenes

The first version was plain text and buttons. Each step now has a scene made of the app's own cards with sample content, on a
plain pale blue (no logo behind it): above the text on phones and upright tablets, on the left of wide windows. The four-line
feature list is gone; the first scene shows the same things. The two roles are side by side with a picture each. What the steps
do, and the two confirmations, did not change. See SDD §22.109.
