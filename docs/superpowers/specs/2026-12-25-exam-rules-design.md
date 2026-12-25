# Exam rules: final hand-in, what is shown after, time from the start, score at once

Approved by the user on 2026-12-25. Applies to `kind = 'exam'` only; class questions, quizzes and peer review stay as they are.

## Why

A teacher expects an exam to behave like an exam on paper: what is handed in is final, the time is the student's own from
the moment they start, the teacher decides whether the questions leave the room, and a self-marking exam can say its score
at once.

## 1. A hand-in is final

- An exam never allows revising. `allow_revise` is accepted from older Apps on create, update, open and live-control calls
  and has no effect on an exam: it is stored and answered as `false`. Exams stored or live with `true` behave as `false`.
- Unchanged: an automatic hand-in from a draft at the end may still be completed by the same student's other device inside
  the grace period (`changed`, `from_draft`, `merged`; SDD 22.70). That is one hand-in, not a revision.
- The App drops the switch from the exam editor and the live console, and everything a student sees about revising an exam.

## 2. What a student sees after the exam: `exam.review`

`'full'` (default, also when missing) | `'paper'` | `'score'`. A teacher's choice, frozen once the exam is played like the
other exam settings, copied with the exam.

| | from the hand-in until results are published | after publishing |
| --- | --- | --- |
| `full` | questions and the student's own answers | plus score, key, explanations |
| `paper` | questions and the student's own answers | plus total and per-question score; no key, no explanation |
| `score` | receipt only | total score only |

- The server withholds; the App does not hide. With `score`, once a student handed in (or their time is over) no response to
  that student carries a prompt, option, media, key, explanation or their answers for that exam: the paper, `my-response`,
  live state and pushes, activity lists, review and learning features, exports a student can run, MCP tools and file
  downloads. With `paper`, the same for the key, the explanation and per-option correctness.
- Exception: the personal data export (a legal right) keeps the student's own answers, without the questions.
- Staff see everything as before. The answer key was never sent before publishing; that stays.
- Payloads say why something is missing: `exam.review` is in the student's exam object, and items are an empty list.

## 3. Time: `exam.timing`

`'personal'` | `'class'`. Missing reads as `'class'`, so stored exams and older Apps keep today's behaviour. The new App
sends `'personal'` for a new exam. Frozen once played. Without a `duration_sec` both mean: no countdown.

With `personal`:

- `duration_sec` counts from `started_at`, the moment the server first gives the student the paper (the press on "start").
  Reading the entry page never starts it. Reloading, another device, reopening and reconnecting never start it again.
- `exam.latest_end_at` (ms, null = none): the class end. It is optional, must lie in the future when the exam opens (or is
  scheduled to open), may be changed until then, and is cleared when an exam is copied or reset. It is refused with `class`.
- A student's deadline is the earlier of `started_at + duration + extra` and `latest_end_at + extra`, where `extra` is the
  individual extension (T-EXAM-14). A make-up window stays an absolute period: inside it the time also counts from the
  start and ends no later than the window.
- Nobody can start after `latest_end_at` (plus their own extra). Before it, a late starter gets what is left.
- At a student's own deadline their held draft is handed in for them, as at the class end today, with the same grace and
  merge rules, without waiting for the exam to close. A student who started and saved nothing is "time up, not handed in".
- The exam closes when the teacher ends it or at the class end (then the existing extension phase). It does not close
  because everyone present has finished. A safety cap that closes a forgotten exam must never cut off a student whose
  deadline is still ahead.
- The teacher's "add time" lengthens everybody's duration, and the class end by the same amount when there is one; it
  does not reopen a paper already handed in or collected.
- The single place that judges whether a student may write, and until when, stays `examAccess`. Every check uses the
  student's own deadline: draft, hand-in, monitoring and gaps, exam-only sessions (SEB / Take a Test), make-ups, result
  publishing (it needs every running deadline to be over), lists, home and live state.
- Server time only.

Contract additions:

- `exam-entry`: `timing`, `duration_sec` (with this student's extra included, null = none) and `latest_end_at`.
  In state `ready` with `personal`, `ends_at` is null; the App shows the length, and the class end if there is one.
- Paper, live state and lists: `my_ends_at` is the student's own deadline; null until they start. Staff see `timing`,
  `latest_end_at`, and in the monitor each student's own deadline.
- `ends_at` of the activity itself is the class end (null = none), never one student's deadline.

## 4. Score at once: `exam.score_on_submit`

Boolean, default false, frozen once played. When on, a student who handed in gets `early_score`
`{score, max, pending_items}` with the hand-in's answer and with `my-response`: the total of what is marked so far and
how many answered questions still wait for the teacher. No per-question result and no key before publishing. It follows
later marking and corrections. An automatic hand-in counts as one. After publishing, the published score takes its place.
It never enters grades, statistics for students or notifications before publishing.

## Compatibility and rollout

- The settings live in `activities.settings_json`; no migration is expected. The server ships first; an older App ignores
  the new fields: it shows the server's `my_ends_at` and hands in at it.
- Old Apps that save an exam send the whole `exam` object without the new keys. That must not silently turn a `personal`
  exam into `class` or reset `review`: keys that are missing on an update keep what is stored.

## Not included

Changing these settings while an exam runs, per-question time limits, and showing per-question results before publishing.

## Rules added after the design review (2026-12-25)

They refine section 3 (`personal`) and section 2; where they differ from the text above, these hold.

1. **Scheduled close.** `scheduled_close_at` becomes the class end (the earlier one if `latest_end_at` is set too). It never
   changes `duration_sec`.
2. **Collecting one paper** settles and deletes that student's draft only.
3. **What wakes the alarm:** a student's deadline counts only while they have an uncollected draft. After one attempt the
   draft is gone or marked done, also when none of its answers can be used, so the alarm never re-arms for the same moment.
4. **When a paper is collected:** at the deadline plus the submit grace, not at the deadline, so the page's own hand-in comes
   first. A hand-in that still arrives later follows the merge rules, measured from the student's deadline.
5. **Make-up.** A start before the make-up began does not count: that student has until the end of the window. A start inside
   it has the exam's length (with their extra), and at most the end of the window.
6. **After the class end E** (also when the teacher ends the exam): the deadline is the earlier of `started_at + duration +
   extra` and `E + extra`. A student whose own deadline had passed before E gets nothing back, no grace either.
7. **The idle cap** never closes a `personal` exam before its class end plus the largest extra, nor while a running deadline
   is ahead. The 12-hour checks on extensions and added time do not refuse because the class end is far away. An exam with
   no class end may still be closed by the cap when nobody is writing.
8. **Who knows the deadlines.** While the exam is live, the Durable Object is asked (or its answer is made available) by
   lists, home, publishing and exam-only sessions. Publishing a `personal` exam is refused while a deadline is running.
9. **Telling the student.** Starting pushes `my_window` / `my_ends_at` to that student's devices. When their time is over,
   snapshots and pushes to them say `closed` with the reason `time_up`, whatever the class state. A null `my_ends_at` after
   the start always means "no limit", never "over".
10. **Added time** is kept for the run (`added_sec`), not written into the exam's `duration_sec`, so copies and resets do
    not inherit it. It never creates a class end where there is none. Every addition is announced. A collected paper counts
    as handed in, at its collection, for monitoring, so later added time makes no gap.
11. **Reopening** an exam whose class end has passed drops that class end unless the call gives a new one.
12. **More that `review` withholds.** `score`: student statistics (request and push), per-question marks and corrections in
    the personal export, and the questions' files after the hand-in. `paper`: option and correct counts in student
    statistics, per-question correctness in the export, and explanation files.
13. **`personal` without `duration_sec`** but with a class end: the student's deadline is the class end plus their extra.
