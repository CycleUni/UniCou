# Exam integrity: closing the gaps in monitoring

Status: scope approved by the owner (2026-12-24): both groups below, and full screen is enforced by covering the paper.
The details are the lead's.

## Why

An audit found the server sound (time, keys, drawn items), but the monitoring record can look clean when it is not, some
ordinary actions are marked suspicious, and some words promise more than is done. Monitoring stays a record for the
teacher: nothing here acts on a student by itself, except that a paper that must be in full screen is covered while it is not.

Rules for everything below: a missing record is never called suspicious; words are neutral; the student is told what is
recorded before the paper starts; older Apps keep working and are never shown as cheating for what they cannot send.

## What changes

1. **No questions before Start.** Live frames and the live snapshot give a student an exam's items only once that student
   has a paper in this run (as for exams that draw). No other student response may carry them either.
2. **A gap is visible.** The App sends a heartbeat; the teacher sees "no monitoring data" or "data missing for n minutes",
   neutrally. The App gives up reporting only on the known final refusals.
3. **Leaving without coming back is kept.** The `away` report is stored at once as an open leave.
4. **A window out of focus has a length**, shown as such, not suspicious.
5. **Full screen is enforced on the web.** While the exam asks for it and the page is not in full screen, the questions
   are covered; time out of full screen is recorded.
6. **Fewer false accusations.** The file picker's own exit from full screen is not reported; pasting what was copied on the
   paper itself is not suspicious; every suspicious mark is explained with its innocent causes.
7. **Monitoring goes on after a hand-in while the paper can still be revised**, marked as after the hand-in and never
   suspicious; the notice says so.
8. **True words, and Windows capture.** Hints say what each platform can do. The Windows App excludes its window from
   capture (`SetWindowDisplayAffinity`) while a monitored paper is open, best effort; this also hides it from remote help.
9. **Question text is not selectable** on any route that shows the paper.
10. **Privacy words**: how long records stay; that SEB / Take a Test exams keep browser information.

## Shared format (`POST /activities/{aid}/monitor-events`; all additions optional)

| Item | Meaning |
| --- | --- |
| event `{id, kind:'beat', at}` | the monitor is running; about every 60 s while the paper can be answered. Not stored as an event |
| `blur` + `duration_ms` | total length of the folded blurs |
| kind `no_fullscreen` + `duration_ms` | time the paper was open but not in full screen (covered), over 5 s |
| kind `no_fullscreen` + `action:'unsupported'` | this browser has no full screen; sent once per paper; the paper is not covered |
| kind `picker` + `duration_ms` (required) + `count` | time in UniCou's own file or camera picker within its allowance; neutral, never suspicious |
| `clipboard`/`paste` + `internal:true` | what was pasted had been copied on this paper; compared on the device only, never sent |
| `after_submit:true` on `leave` and signals | happened after the hand-in; the server honours it only if the paper is handed in |

The body also takes an optional `run_no`: another run than the present one is 409 `exam.errStaleRun` and nothing is stored.
A report from a student without a paper in this run stores nothing and is 200 with `stored: 0`, not a refusal.

`away` keeps its shape. It is matched with its `leave` by device and time (`away.at == leave.left_at`), which older Apps
already send. An older App sends no `beat`, so it can only be "no data" if it never reported anything.

Teacher's view (`GET …/monitor`), per student, added: `data: 'none' | 'gaps' | 'ok' | 'unknown'` (`unknown`: an App
that sends no beats), `gap_ms`, `last_seen_at`, `blur_ms`, `no_fullscreen_ms`, `fullscreen_unsupported`. Per event, added:
`no_return`, `after_submit`, `internal`; `duration_ms` is also filled for signals.

`GET …/monitor?details=1` is what the new staff App sends. Without it the feed leaves out what an older App would name wrongly
or cannot show: the kinds `no_fullscreen` and `picker`, and leaves with a null length. The students' rows are the same either way.

Per student also `picker_ms` (before the hand-in; a `picker` is not in `signal_count`) and, always present,
`after_submit: {leave_count, away_ms, signal_count, no_fullscreen_ms}`: what was honoured as after the hand-in. Never suspicious,
in no other total; the exam CSV has the same four as its last columns.

`duration_ms` goes only with `blur`, `no_fullscreen` and `picker`; `no_fullscreen` has either it or `action:'unsupported'`; `internal` goes
only with a paste. A shape the server does not know is a 400 for the whole batch.

- `ok` is also a paper not started. `unknown` is also an exam without monitoring. For `none`, `gap_ms` is the time open.
- `none`: the paper has been open for over 2 minutes and nothing at all arrived.
- `gaps`: beats arrived, and at some time while the paper was open and not handed in none came for over 3 minutes.
- A leave with no return counts, once the paper is handed in or the exam is over, from the server's receipt of `away` to
  that moment, with the usual 5 s rule; while the paper is open it is the present "away now".
- An `open` from the same device after the `away` (`open.at >= away.at`) is a return too: the App was killed and started again. A
  `leave` that arrives later still corrects the length. If the device left again later without either, the earlier leave has no
  length and is not suspicious.
- An `open` or a `beat` from another device of the student ends it too, with the length up to that moment: the student went on
  there. Not a beat from a device that is away itself. A later `leave` of the first device can only shorten it.
- One leave per student, device and `left_at`: a second report of it, with whatever id, keeps the longer length.
- What is honoured as `after_submit` is in the feed but in no total. It is not honoured for a leave whose `away` came before
  the hand-in, or whose length reaches back before it.

## Full screen on the web

- Covered means: the questions are neither visible nor readable by a screen reader nor reachable by the keyboard, but keep
  their state. The time left, a one-line reason and 「進入全螢幕」 stay. Time runs, drafts save and the paper hands itself
  in as always.
- Not covered: a browser without full screen (an iPhone's Safari), an exam-only session (Safe Exam Browser, Take a Test), the
  review of a handed-in paper, the native Apps.
- Browsers enter full screen only from a tap. If the browser refuses twice, the paper opens and the time is recorded, so
  no one is locked out of an exam.
- A picture upload may drop full screen: that is no exit. The page is covered again after the picker closes; the time starts then.

## Not solved by any of this

A second phone, a photo of the screen, someone nearby, a changed client. For those: Safe Exam Browser or Take a Test and a
person in the room.

## Drafts from two devices

Every addition is optional. An App that sends none of them gets today's behaviour.

`PUT /activities/{aid}/draft` `{seq, answers, base?, run_no?}`

- `base` (integer or null): the `seq` of the server's draft this device last knew; null = it knew of none.
- Stored: 200 `{seq, saved_at, saved, rejected}` as today. **Use the returned `seq` as the next `base`**: it is
  `max(held + 1, seq)`, so it can be higher than the one sent. Send a `seq` above `base` all the same.
- Another device has saved since (the held `seq` is not `base`): nothing is stored, 200
  `{stale: true, seq, saved_at, saved, rejected: [], draft: {seq, saved_at, answers: [{item_id, answer}]}}`. `draft` is the held one
  in the shape of `GET`; `stale` is absent otherwise. Merge, then send again with `base` = that `seq`.
- A retry of what is held (same `seq`, same answers) answers as stored. The same `seq` with other answers is `stale`: two
  devices can choose the same number.
- No draft held: it is stored, whatever `base` says.
- `run_no`: another run than the present one is 409 `exam.errStaleRun`, nothing stored.

`POST /activities/{aid}/submission` `{answers, from_draft?: true}` or `{answers, changed?: [item_id, …]}`

- `from_draft: true` is for an automatic hand-in from a page with nothing the server lacks. The held draft becomes the paper,
  whatever the time; with no draft held it is `answers` as sent, so still send them.
- The response has `from_draft: true` when the paper is the held draft (also for the blank paper at the end, as today); it is
  absent when the paper is what was sent. `answers` lists the items taken. Read the paper back to show it.
- On a paper already handed in, `from_draft` is refused with 409 `live.errAlreadyAnswered`, also with revising on: the draft is
  older than the hand-in.
- A paper taken from the draft on a `from_draft` request can be replaced once, also with revising off, by a hand-in with
  answers and without `from_draft`, within 10 seconds of it and inside the time and grace of any hand-in. The second paper is
  then the whole paper: an item it leaves out is unanswered. The response is an ordinary one with a higher `rev`, and
  `submission.accepted` tells the other device, which should read the paper back. Any other second hand-in is refused as today.
- The same `Idempotency-Key` with and without `from_draft` is a mismatch.
- `changed` is for an automatic hand-in from a page with something the server lacks: the items this device changed since the
  server draft it knew, with `answers` as always. For those items `answers` counts (missing there = emptied); every other item is
  what the held draft has or, when this hand-in replaces a `from_draft` paper, what that paper has. With no draft held and no
  paper handed in either, the paper is `answers` as sent. An answer of the draft that no longer fits is left out.
- The response has `merged: true` whenever the server's side was used for the rest, and `answers` lists all items taken: read
  the paper back.
- `changed` may be empty: then nothing here is new. It replaces no paper, and one item in it does, also when it was emptied.
- On a paper already handed in that may be revised, only the items in `changed` are touched: every other item keeps what the
  paper has, never what this page sent or the draft holds, also with no draft held. A changed item without an answer keeps its
  earlier answer, as in any revision.
- An id in `changed` that is not in this paper is refused like one in `answers`; together with `from_draft` it is a 400. The same
  `Idempotency-Key` with another `changed` is a mismatch. A paper handed in with `changed` cannot itself be replaced.
- A pressed hand-in never sends `changed`: it is what the page shows.
