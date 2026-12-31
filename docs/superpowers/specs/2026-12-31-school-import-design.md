# School import: sources, mapping, staged runs

Phase 3 of `2026-12-30-school-integration-design.md`, whose security rules and budgets apply unchanged. The owner approved the
direction there and asked for the phases to be built one after another; every decision below is the author's **(my call)**.

## What is there today, and what is wrong with it

`POST /admin/schools/{id}/roster-sync` takes whole courses from a browser that has parsed a CSV in one fixed format; a daily
job reads one API per school in one fixed JSON format. Both apply at once, course by course (`syncCourse`).

- Another format, another column name or an XLSX file needs an adapter written by the school.
- The browser drives an upload: a closed tab leaves it half applied, and the preview it showed is not what is applied.
- Every run touches every course, changed or not: a school with 3,000 courses would spend a day's database statements.
- A course that is missing from a file, or a file with half its rows, is not noticed.
- Class times cannot be imported.

## Approaches

| | What it is | Trade-off |
| --- | --- | --- |
| **A. Staged rows, SQL diff, the present per-course apply (chosen)** | Rows go to a staging table; one statement finds what changed; only those courses go through `syncCourse`, one per step | Keeps every tested rule of today's sync; cost follows the changes, not the school's size |
| B. Rewrite apply as set-based SQL over the whole school | Fewest statements | Re-implements invitations, freezes, numbers in conflict, staff limits and notifications a second time |
| C. Keep today's calls, add a mapping in the browser | Smallest | A closed tab, whole-school cost and unguarded removals stay |

## Data

- `import_sources`: id, school, name, kind (`file` | `api`), enabled, config, sealed secret, term, automatic apply, hour of
  the day (school time), last run, updated by and at. Several per school. `school_roster_sources` rows are copied in by the
  migration of step 3, the release that reads them from here; the old table is dropped one release later.
- `import_runs`: id, school, source (null for a one-time file), term, status, counts, cursor, lease, error, who and when.
- `import_rows`: run, number, course code and title, kind (`member` | `meeting`), role, email, name, student number, weekday, period
  from and to, place, and after the check: action and error. Deleted 14 days after the run ends.
- `import_courses`: run, code, title, the course it matches, counts of added, removed and changed, whether it is new, and
  its result. Kept with the run, without personal data.
- `school_terms`: school, code, name, first and last day. A course made by an import gets its term's dates.

## A run

```
collecting -> checking -> ready -> applying -> done
     |            |         | \-> cancelled
     +--> failed <+         +---> held (a guard tripped; a person decides)
```

- **collecting**: a browser posts mapped rows, at most 500 a request, each with its number so that a repeat changes nothing;
  or a step fetches one page of the school's API.
- **checking**: SQL only. Rows are compared with the live members and meetings of the courses with the same external key.
  Errors are the ones of today's preview, with the same keys. A course whose rows change nothing is marked so and never
  touched again.
- **ready**: the console shows it. A person applies or cancels. A schedule with automatic apply goes on unless a guard trips.
- **applying**: one changed course per step, through `syncCourse`, then its meetings. A course already done is skipped, so a
  repeated step or a second press changes nothing.
- One unfinished run per school. A run left in `collecting` or `ready` for 24 hours is cancelled.

Steps run in one Durable Object, `ImportRunner`, named by the run. Its alarm does one step under a lease and sets the next one.
No request and no cron waits for a run. The hourly job only starts what is due.

**Guards**: more than 20 % of a course's or 10 % of the school's imported students removed, a course of the term missing from
the rows, or no rows at all. A missing course is reported and left as it is; an import never deletes or archives a course.
The two shares can be changed per source. A course with fewer than 10 imported students is judged by the school's share only.

## Mapping

A source's configuration says where each canonical field comes from: a column name (file) or a dot path (API), and at most one
transform from a fixed list: `trim`, `lower`, `upper`, `prefix`, `suffix`, `split` (separator and part), `values` (a table from
the school's words to ours, for roles, weekdays and periods), `periods` (`3-4`, `3,4`, `D5`, against the school's period
table). `email` may be built from the student number and a domain. Path segments `__proto__`, `prototype` and `constructor` are refused.

The same module maps in the browser and in the Worker, and is tested once with the same cases.

A file's columns are matched by known names first (Chinese and English); a person corrects them once, and the source remembers.

An API's configuration: address, header or bearer secret, query parameters (`{term}`), where the rows are, and paging: none, next
cursor, page number, or offset. A page is at most 256 KB and 500 rows; a larger one ends the run with an error that says to
ask for smaller pages. The present contract is the preset `unicou`. All rules for outgoing requests of the parent design hold.

## Class times

A course's meetings are replaced by an import only while they are still what the last import wrote (a hash kept on the
course). Once a teacher has changed them, the import reports the difference and leaves them. A period that is not in the
school's table is an error of that row.

## Console

「校務系統串接」 becomes three tabs: 匯入, 來源, 學期.

- **匯入**: a button 「匯入檔案」, then the runs: when, source, term, result. A run opens on its own page.
- **A run's page**: four numbers (new courses, joining, leaving, problems), then the changed courses, each opening to
  its people; problems first. 「套用」 and 「取消」. While it works, a progress bar; the page can be closed.
- **匯入檔案**: choose the file (CSV in UTF-8 or Big5, XLSX, several sheets), the term, and check the matched columns beside the
  first three rows. One screen.
- **來源**: the list, and one form for each with 「測試」, which reads one page and shows the first three mapped rows without storing
  them.
- **學期**: code, name, first and last day.

Who may: files, runs and terms `unicou.school.import`; sources `unicou.school.sources`.

A failed or held run is shown on the school's home page and notifies, in the App, whoever last saved the source.

## Security

- Rows and secrets are never cached or logged. Errors carry row numbers and codes, not values.
- The source's school comes from the source; the run's from the run; a run of another school is a 404.
- Only a school's own domains may make teachers, as today; a scheduled run is never a platform admin's run.
- Applying needs a recent sign-in and leaves one audit entry for the run besides those of today's sync.
- An export of problems is guarded against formulas.

## Acceptance

- The same file twice: the second run changes 0 courses and applies nothing.
- 3,000 courses with 5 changed: at most 5 courses' statements in applying, and checking takes a fixed number.
- A closed tab, a repeated request, a dead step and two people pressing 「套用」 lead to the same result as one quiet run.
- A file with the second half missing is held, and nothing is removed.
- No request handles more than 256 KB or 500 rows; statement counts are asserted in `api/test/perf/`.
- Every new route is in the authorisation matrix; a person of another school gets 404.

## Order of work

1. Tables, mapping module, runs with file rows, check, apply, `ImportRunner`; the old upload route stays until step 2 is out.
2. Console: the three tabs, file import, a run's page, terms.
3. API sources: configuration, test, paging, schedule, guards, notices; the old source moves over.
4. Class times.

Push with a key and OneRoster 1.2 follow in phase 5: they end in the same rows.
