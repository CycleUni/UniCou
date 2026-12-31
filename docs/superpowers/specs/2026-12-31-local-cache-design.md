# Local cache with refresh in the background

Status: the owner approved the direction and option A (refresh on open and on return) on 2026-12-31. The items under
"Found while writing this" are waiting for the owner's review.

## Why

Opening the App always starts with waiting, which is worst on a classroom's slow network just before class. The App keeps
page data in memory only, so every start reads everything again, and without a connection it shows an error.

A start waits three times in a row: for `GET /config` (up to 5 s to connect; at most 1.5 s on iOS), for the session check
(`GET /me` or a refresh), and for the page's own data. All three have to go, or a spinner remains.

## Goals

- From the second start on, the App opens straight on the last known content and replaces it in place once the server answers.
- Covered: Home, the course list, the timetable, and the frame of a course opened before (title, role, tabs).
- Without a connection the same content shows, marked 「上次更新：…」.

## Non-goals

- Updating while the App is closed (option B). Answering or checking in offline. Any API or database change.
- The contents of a course's tabs, which load as today.

## Anti-goals

- Showing something as open, due today or permitted because it was so yesterday.
- One person seeing another's data. A saved copy reaching code that acts on data (reminders, tickets, "done" marks, edits).

## Behaviour

| Moment | What happens |
| --- | --- |
| First use, just signed in, or a copy older than 14 days | Loading as today |
| Start with a copy | The page at once; session check, config and data in the background |
| The answer arrives | Replaced in place, scroll position kept. Home gains its "open now" section only then, which may push rows down |
| No connection, 502 / 503 / 504 | The copy stays, with 「上次更新：…」 above it; pull to refresh tries again |
| The session is over | The copy is removed; sign-in page with the usual notice |
| 403 / 404 on a course | Its copy is removed; the error shows, not the copy |
| Back to the App | Home, the timetable and the open course are read again when older than 5 minutes. The course list keeps its present rule (1 minute) |

**Never shown from a copy.** Attendance, questions and exams open now. "Today's classes" are worked out from the saved
timetable for the day it is now, never from the saved list.

**Never stored.** Grades, exams, answers, rosters, friends, study progress, socket tickets. What may be stored is a list of
allowed fields, so a field the API adds later stays out until someone decides otherwise.

**Never used.** For an exam-only session, inside an exam browser, when the App was opened with an exam sign-in code, when a
sign-out is still owed to the server, in the demo, or when the account has not accepted the current terms.

## Session check in the background

The saved account opens the App before the server has confirmed the session. Until it has, every other request waits for that
check. This matters beyond order: a phone's access token has usually expired by then, and two refreshes at once with the same
single-use refresh token could end the session.

- Confirmed: the waiting requests go out.
- No connection: they fail as a network error, and the next request starts the check again. Unsent answers stay queued.
- Signed out: they fail and the App goes to sign-in.
- Another account (someone else signed in on this browser): the requests made for the first account are dropped, never sent as
  the second; the first one's copy is removed.

## Storage

- `LocalStore`, session scope, with the user id in the name: every way out of a session already clears that scope.
- The JSON the server sent, cut to the allowed fields, with the time it was read. Unreadable or older than 14 days: removed.
- At most 12 courses (oldest go first) and 256 KB per entry, because a browser's storage is shared with exam drafts and
  unsent answers. Those must never fail for lack of space.
- Not encrypted, like the drafts today. `docs/security-privacy.md` says so.
- `GET /config` holds nothing personal and is kept in the global scope.

## Approaches

1. **A display layer beside the existing providers (chosen).** Pages read "the server's answer, else the copy"; the
   providers keep meaning "what the server said". Slightly more code, and nothing that acts on data can meet an old copy.
2. Put the copy into the providers themselves. Less code, but reminders, socket tickets and "done" marks read those too.
3. Cache every GET in the HTTP client. Covers all pages at once, and would also store grades, exams and answers.

A database (sqflite, Drift) was left out: a dozen small entries do not need one, and the web would need a second engine.

## Found while writing this

- SDD §16.8 says read-only data gets no persistent offline cache (A-18). This design reverses that; the SDD is updated.
- The wait for `GET /config` was not in the first proposal. The saved config is used the same way; a required update still
  blocks the App as soon as the fresh answer says so.
- On a shared browser where the session ended elsewhere, the last content can show for the moment the check takes. Signing
  out prevents it, as the privacy document already advises.

## Left to the builder

Names, file split and test layout, within the plan.
