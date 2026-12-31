# Attendance completeness, batch 1

## Why

The API is mostly complete but the app does not reach all of it: scheduled sheets cannot be started, live rows go stale, proxy
check-in warnings are invisible, and a teacher cannot see the whole class over the whole term without exporting a file.

## Goals

1. A scheduled sheet can be started by hand (SDD 22.17 already says so); its page never says "the roster is empty".
2. The live list is right after any push, reload or time spent under another page, and the first override succeeds.
3. `needs_review` / `review_reasons` (`shared_device`, `mock_location`) are shown and can be confirmed.
4. "Mark the rest on time" on closed and manual sheets, with undo.
5. The records list filters by status and searches name / student number; its page names the sheet.
6. The history list shows on-time / late / absent / leave counts instead of "N rows".
7. A complete table, students x closed sheets, in the app; the exported file has the same rows, columns and words.
8. A live override cannot create a record for somebody who is not in the class.

## Not in this batch

Attendance-rate rule (done next: SDD 10.6), per-student page, single-sheet export, adding late joiners to closed sheets, extending an open sheet, date range.
Coordinates, device ids and review flags never go into the table or a file.

## Approaches

- Live rows: add `rev`, `checked_in_at`, `leave_type` to the event and merge by highest rev (chosen); refetch on every check-in
  (rejected: a full list read per burst); re-read rev at submit (rejected: defeats the conflict check between co-teachers).
- Bulk mark: one conditional statement on the server (chosen); N PATCH calls (rejected: rate limit, N audits, N hints). Live sheets are
  excluded, because a staff row turns the student's later check-in into a no-op and its location and device evidence is lost.
- Table: a JSON endpoint built by the same function as the file (chosen, so they cannot differ); parsing the CSV in the app (rejected).

## API contract

- `attendance.updated` `changed`: `{user_id, status, gps_flag, rev, checked_in_at, leave_type}`, also on reconnect. Old apps ignore the new
  fields; an app that gets no `rev` keeps the one it has.
- `POST /attendance/{atid}/records:bulk` `{status: "on_time"}`, staff. Only `closed` sheets (manual ones are closed), else
  `attendance.errNotStarted` / `attendance.errSettling`, and `attendance.errSettling` while `open`. Changes rows with `source = 'system' AND
  status = 'absent'` of active students. Answers `{changed: [{user_id, rev}]}` with the new revs. One audit row, one stats_rev bump and one hint; none when nothing changed.
- `POST /attendance/{atid}/records:bulk-undo` `{records: [{user_id, rev}]}`: rows still at that rev, `source = 'staff'`, `status = 'on_time'`
  go back to `absent` / `system`, `checked_in_at` NULL, rev + 1. Answers `{reverted: n}`.
- `GET /courses/{cid}/attendance` items gain `counts: {on_time, late, absent, leave} | null` (null unless `closed`), over the sheet's rows.
- `GET /courses/{cid}/attendance/matrix`, staff: `{in_progress: bool, sheets: [{id, title, mode, opened_at}], students: [{user_id,
  display_name, student_no, seat_no, marks: [status | null], on_time, late, absent, leave}]}`. Sheets oldest first, `marks` in the same order,
  null = no record (not on the roster then). Same students as the summary and the file.
- File (both paths): an empty cell becomes `不在名單` / `Not on roster`; the direct CSV carries the same in-progress note as the export job.
- `record_count` = rows with rev >= 1, kept true by every write to a closed sheet, manual ones included.
- Correcting a closed quick / GPS sheet no longer invents a `checked_in_at`; manual sheets keep the time of marking.
- PATCH of a record: 404 `common.errNotFound` when the person has no record on the sheet and is not an active student of the course.

## App

- Scheduled sheet page: when it will open, "Start now" (hidden when archived), delete. More than 30 minutes early asks first. After success:
  the console. `attendance.errAnotherOpen` and `errNotOpenable` are shown. GPS uses the schedule's centre. The schedule dialog says
  that sheets nobody starts are cancelled. A cancelled sheet says it never opened.
- Records list: filter chips with counts (all, absent, late, leave, to review), search, and the warnings on the row and in the override sheet.
- Table page `attendance/table`, from the console and the summary page: name column and header stay in view, a cell opens that sheet, totals
  at the end; actions for CSV and for the Excel export page with attendance preselected.
