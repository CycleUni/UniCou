# School integration and the two administration consoles

Status: direction approved by the owner 2026-12-30 (two consoles, plan A). This document covers the whole programme and
the full design of phase 1. Phases 2 to 5 each get their own design and plan before they are built; what is fixed for
them here is the division of work, the data flow, the security rules and the budgets.

Items marked **(my call)** were settled by the author, not by the owner, and can be overruled.

## Why

UniCou should be ready to serve many schools and organisations. Today only a platform admin can configure a school, a
school's roster arrives in one fixed format, and a school admin sees little of how the platform is used. The source is
public, so a school's endpoints, field names and credentials must be data that somebody enters in a web page, never code
or environment variables.

## Goals

- A platform admin names a school's first administrator; that person appoints the rest.
- A school sets up sign-in, courses, rosters and class periods by itself in a web page.
- A new school or a new source system is a new configuration, not a new release.
- A school sees how each feature is used in its own courses.
- Platform admins and school admins see the same screens for the things both may see, with the school as the only
  difference.

## Non-goals

- Running a school's identity provider, or replacing its student information system.
- Writing grades or attendance back to a school system.
- Odd/even-week timetables and one table per campus **(my call: not in version 1)**.
- Billing and contracts.

## Anti-goals

- One school's admin reading or changing another school's data.
- A bad import silently emptying courses.
- A statistics page that ranks teachers or exposes one student.
- A console page that makes a Worker exceed the Free plan's 10 ms of CPU.

## Decisions by the owner

1. Two consoles stay. UniAuth: identity, sign-in, who is an administrator. UniCou: teaching data, imports, statistics.
   Each links to the other.
2. Once a person has bound a school account, they no longer choose their own school.
3. The learning-alert export keeps teachers' names.
4. Everything configurable is changed in a console, not in code or environment variables.
5. Low Worker CPU time, few database statements, and security are requirements for every endpoint below.

## Approaches

| | What it is | Trade-off |
| --- | --- | --- |
| **A. Two consoles, one source of roles (chosen)** | UniAuth holds roles and sign-in; UniCou asks it. Consoles link to each other | Two places to learn, but each has one purpose and secrets of one kind |
| B. One console in UniCou | UniCou edits UniAuth through RPC | UniAuth serves other products too; every new setting is built twice, and UniCou would handle identity secrets |
| C. A third, separate school console | A new Worker and site over both | Cleanest for schools, but a third deployment and session on the same Free account |

A was chosen because the owner wants the functions kept distinct. C stays possible later: both consoles call plain
HTTP routes that a third site could call.

## Who does what

### UniAuth console (`/account/admin`)

| Function | Platform admin | School owner | School IT |
| --- | --- | --- | --- |
| Appoint the first school owner; recover a school without one | yes | | |
| Invite and remove that school's administrators | yes | yes | |
| School registry: names, email domains, open or closed | yes | read | read |
| Sign-in settings: draft, test, rotate the secret | yes | yes | yes |
| Approve a change of issuer, endpoints, claims or domains | yes | | |
| Verifications and student-ID review for the school | yes | yes | |
| Audit log of the school | yes | yes | yes |
| Accounts of everybody, terms, registry import, mail limits | yes | | |

### UniCou console (`/admin`)

| Function | Platform admin | School owner | School IT | Academic affairs |
| --- | --- | --- | --- | --- |
| School home: usage, connection status, things to do | yes, any school | yes | yes | yes |
| Sources, field mapping, keys, schedule | yes | yes | yes | |
| Upload, preview and apply courses and rosters | yes | yes | yes | yes |
| Class periods | yes | yes | | yes |
| Teacher applications and staff rules | yes | yes | | yes |
| Course list, assign a new main teacher | yes | yes | | yes |
| Statistics and export | yes | yes | read | yes |
| Audit log of the school | yes | yes | yes | |
| Platform switches, default periods, notices, reports, all schools | yes | | | |

A later `analyst` role (statistics only) fits the same table.

## Architecture

```
            UniAuth                                   UniCou
 staff_roles, school_sso, registry   <-- RPC --   admin guard (per request, fails closed)
                                                       |
 school source --> fetch/upload --> mapping --> canonical rows --> staged run --> preview --> apply
                                                                                       |
                                                courses, meetings, members  --> nightly roll-up --> statistics
```

### Roles

- UniAuth `staff_roles` is the only source of truth. New roles are named for the job, not the product: `school_owner`,
  `school_it`, `school_academic`, each scoped to one school. `unicou_school_admin` is migrated to `school_owner`.
- UniCou reads the caller's grants through the service binding, once per admin request. No answer means no access. The
  grants are never put in KV or the Cache API: a removed administrator must lose access at once.
- One person may administer several schools. The school being administered is in the URL, never taken from the
  person's own `school_id`.
- A school keeps at least one owner. The rule is part of the DELETE statement, not a read before it.
- An invitation is an email with a one-time token that expires in 7 days; accepting needs a passkey or a second factor.

### Import pipeline (phase 3)

1. **Source**: a file parsed in the browser, a school API fetched by the Worker, or a push from the school with a key.
2. **Mapping**: dot paths and a fixed list of transforms (trim, lower case, split, value table, date format). No
   expressions, no regular expressions entered by a user, and `__proto__`, `prototype` and `constructor` are refused.
3. **Canonical rows**: terms, courses, meetings, people, enrolments. Every connector ends here.
4. **Staged run**: rows are stored under a run; nothing live changes.
5. **Preview**: counts and lists of what would be added, changed and removed, computed by SQL.
6. **Apply**: explicit for a person; automatic for a schedule unless a guard trips. The guard stops a run that would
   remove more than 20 % of a course's or 10 % of the school's imported enrolments **(my call; adjustable per school)**.

The run is a state machine with a lease and a cursor. Applying the same run twice changes nothing.

### Connectors

| | Version 1 | Later |
| --- | --- | --- |
| Sign-in | OIDC, OAuth 2.0 with userinfo; presets for Google Workspace and Microsoft Entra | CAS, SAML 2.0, the Ministry of Education's OIDC, an LDAP bridge |
| Teaching data | CSV and XLSX (UTF-8 and Big5), JSON API | OneRoster 1.2, push with a key, Microsoft School Data Sync, LTI 1.3, Google Classroom, Moodle, Canvas, SCIM for companies |

A connector is code that turns its protocol into canonical rows. Everything a particular school needs is its
configuration.

### Settings and cache

- Settings live in Postgres. Reads go through `lib/cache.ts` (Cache API plus a version number), as the rest of UniCou.
- Workers KV is not used for them: the Free plan allows 1,000 writes a day and a change can take 60 seconds or more to
  be seen, while the existing cache is exact after a version bump.
- Secrets, authorisation answers and staged personal data are never cached. Secrets are sealed with AES-GCM and are
  write-only: an API says whether one is set, never what it is.

## Budgets

These are acceptance criteria of every phase.

| Resource | Limit of the plan | Budget here |
| --- | --- | --- |
| CPU per HTTP request | 10 ms | No request parses more than 256 KB or 500 rows; files are parsed in the browser |
| CPU of the scheduled job | 10 ms | The hourly job only finds what is due and wakes a Durable Object; a step handles one batch |
| Statements | Hyperdrive 100,000 a day | At most 2 per admin read and 3 per admin write, authorisation included; an import costs a number of statements per batch, never per row |
| Subrequests | 50 external | One page of a school's API per step |
| Queues | 10,000 operations a day | No message per row |

- Statement counts are asserted in `api/test/perf/`, like the existing ones: a route that sends more fails the test.
- Work over many rows is one set-based statement (`INSERT … SELECT`, `UPDATE … FROM`), not a loop.
- The CPU limit of Queue consumers and Durable Objects on the Free plan is not confirmed; steps are sized as if it were
  10 ms.

## Security rules

- Every school-scoped query carries the school in its WHERE clause; a row of another school is a 404.
- The authorisation matrix test (`api/test/authz/matrix.ts`) lists every new route.
- Writes that touch secrets, endpoints, roles or apply an import need a recent sign-in and leave an audit event.
- Outgoing requests to a school: https only, default port, no user info, no IP literal, none of our own hosts; redirects
  are not followed; the answer is read up to a limit; there is a timeout.
- A stored secret is only ever sent to the origin it was entered for. Changing the origin requires entering it again.
- Push keys are stored hashed; the school comes from the key, never from the body; a push can only stage a run.
- Exported CSV cells are guarded against formulas. New admin routes are not exposed as AI or MCP tools.
- Staged rows with personal data are deleted 14 days after the run ends **(my call)**.

## Phases

1. **Foundations** (below): close what is unsafe or wrong before schools get access.
2. **Roles**: school roles, invitations, scoped UniAuth routes, UniCou's guard through RPC, a school switcher, migration
   of today's school admins, an audit log with a school column.
3. **Import**: mapping, runs, preview, apply, schedules, notices of failure.
4. **Statistics**: a nightly roll-up and the school home page.
5. **System settings and further connectors**, then the public guides on the about sites: a school administrator's
   guide, sign-in and import set-up, file formats, definitions of the statistics, and the privacy policy's additions.

### Settings that move from the environment to the console (phase 5)

| Moves | Stays in the deployment |
| --- | --- |
| UniCou: slides, ordering and decision-card switches; teacher review (with an override per school); minimum App versions; MCP on or off; support address, privacy and terms addresses | Secrets, `SITE_ORIGIN`, client allow-lists, sign-in audiences, staff-session rules, Firebase and analytics values built into the pages |
| UniAuth: support address, about pages, mail limits | An emergency off switch for each feature above |

What stays decides who is trusted; a console account must not be able to change it.

### Statistics (phase 4)

- A nightly job stores numerators and denominators per school, day and measure, with the version of the definition.
  The last 14 days are recomputed; a finished term is frozen.
- School home: monthly active people, teachers and students taking part, share of courses in use, coverage, response
  rate, attendance rate, on-time rate of assignments, share of alerts handled, connection status. Filters: term,
  department, period.
- Per feature: live activities, attendance, assignments, exams, question wall, class feedback, materials, practice,
  announcements, groups, alerts, AI tools. For each: courses using it, teachers, students taking part, trend.
- A group of fewer than 10 people is not shown, and neither is a second group from which it could be worked out. No page
  names a student or ranks teachers.

## Phase 1: foundations

Five independent changes. None needs a new role or a new screen.

### 1.1 UniAuth: a school's sign-in cannot reach beyond the school

Today `ssoInput.emailDomains` is free text. An address on any listed domain is linked to an existing account, and the
stored client secret stays when the token endpoint moves to another host. Only platform admins can edit this now; it has
to be closed before schools can.

- Saving refuses an email domain that is neither one of the school's domains in `school_domains` nor a subdomain of one.
- Sign-in applies the same rule again, in the statement that loads the configuration. A domain taken from the school later
  stops linking at once, and so does one saved before this rule. Such a sign-in behaves like any address outside the
  domains; people already linked by `sub` are not affected.
- When the origin of the token endpoint changes and a secret is stored, saving requires the secret again (or its removal).
- Requests to the school (token, userinfo, keys) do not follow redirects, and answers are read up to 256 KB. Either
  problem is `auth.errSchoolSsoFailed`.
- Kept for now: a new account may be made for an address outside the domains when the school says `email_verified`. A
  school that runs its own provider could claim a stranger's address that way, so phase 2 must close it before a school
  can edit its sign-in: such an account starts with an unconfirmed address, which UniAuth confirms itself.

### 1.2 UniCou: a bound school account decides the school

**An existing hole, fixed first.** A school admin's reach is their own `users.school_id`, and `PATCH /me` lets them set
that field to any school. They could so administer every school in turn. From now on nobody whose role is `admin` with the
scope `school` changes their own school (409 `users.errSchoolManaged`); a platform admin does it for them.

A person is bound when `user_school_identities.uniauth_school_id` names a school that UniCou has.

- `PATCH /me {school_id}` for a bound person accepts only that school. Anything else is 409 `users.errSchoolManaged`.
  Sending the current value stays a no-op.
- A school sign-in moves the person to that school even when they had picked another one. Administrators are exempt, as
  today. If a teacher's own courses do not fit that school's periods, nothing moves and the person can still choose
  that school later, with the explanation shown today.
- A platform admin who sets a bound person's school to another one, or to none, ends the binding
  (`uniauth_school_id = NULL`), so a graduate or a transfer is free again. The next sign-in through a school binds anew.
- `GET /me` carries `school_managed: true` when the person is bound and is in that school. The App then shows the school
  without the picker. `school_managed` is also true for a school admin. An App that does not know the field shows its
  general error message with the code.
- The check is part of the statement that reads the person before the change; no extra statement.

### 1.3 UniCou: a roster only makes teachers of the school's own people

Today a roster row makes any email address a teacher, on any domain.

- A row with the role teacher may create an account, or make a student or TA a teacher, only when its address is on one of
  the school's domains (or a subdomain). TA rows stay as they are: a teacher can already add any address as a TA, and it
  gives no right outside the course.
- "The school's domains" are all of the registry's, the students' included: many teachers of a course are also graduate
  students, and the school may speak for its own people. What the rule stops is reaching outside.
- An existing teacher is added whatever their address. From outside the domains this does not confirm a teacher who made
  themselves one (`self_teachers` stays).
- Any other row is reported with `schools.validation.rosterStaffDomain`, and the rest of the course still syncs. A new
  course uses the first acceptable teacher as its main teacher; with none, the existing `rosterNoTeacher` applies.
- A run started by a platform admin keeps today's behaviour, because a platform admin may already make anybody a teacher.
  A scheduled run and a school admin's run follow the rule.
- A school without domains in the registry accepts existing teachers only. With `AUTH_BACKEND=local` there is no registry
  and the rule does not apply; production uses `uniauth`.

### 1.4 UniCou: changing a period table keeps classes at their period

Meetings store the position of a period. Inserting a period in front moves every later class by one, silently.

- A period may have a `code`: 1 to 16 characters, unique in the table, stable while the label or the times change. Without
  one, its label is its code. Imports refer to the code. A table saved without a code for a period whose label is unchanged
  keeps the stored code, because today's App and console do not know the field.
- Saving a school's table, the platform default or a course's own table compares the old and the new table:
  1. periods with the same code are the same period;
  2. of the rest, periods with the same start and end are the same period;
  3. of the rest, when both tables have the same length, those at the same position are the same period, renamed;
  4. any other old period is gone.
- When not one period matches, the table is a replacement, not an edit: positions are kept and must fit, as today.
- Meetings move with their period in one `UPDATE … FROM` over the courses that use the table, in the same transaction as
  the table. When nothing moves, that statement is not sent.
- A table that drops a period with classes is refused with the error used today, `periodsMeetingOutOfRange` and
  `course_count`. The first and last period of a class are what must survive; its length may change when a period is
  inserted in the middle.
- Concurrent edits: the statement writes only if the stored table is still the one the mapping was computed from;
  otherwise 409 `common.errConflict`. Saving a course's classes likewise requires, inside its own statement, that the table
  it was checked against is still in force. Two transactions that overlap within milliseconds can still miss each other;
  a lock on every save of a class is not worth its statement **(my call)**.
- Personal timetable entries that rest on the school's table move too when all their periods survive; one that does not
  survive keeps its position if that is still inside the table, and is otherwise moved to the last period **(my call: a
  school's change must not be refused because of a private entry)**.
- `code` is optional in requests and answers, so today's App and console keep working. The console keeps codes when it
  edits a table; it shows no extra field.

### 1.5 UniCou: statistics count the school's real teaching

- A course belongs to `COALESCE(courses.school_id, owner.school_id)`: a course imported for a school stays that school's
  when its teacher belongs elsewhere. Overview, time series, engagement, the alert statistics and export, and the course
  list with everything a school admin can do from it use the same rule. So the admin of the importing school manages an
  imported course, and the admin of the teacher's school does not.
- Cohorts (`retention`) and active users are about people and keep following the person's school.
- Class periods keep following the owner's school in this phase; phase 3 decides it together with imported classes.
- Sample courses are never counted, and neither is activity in a deleted course, activity, attendance session or
  assignment.
- The rule is one shared SQL fragment, so that the screens cannot disagree. No statement is added.
- `docs/04-admin.md` gains the definitions. Numbers shown today change; the release note says so.

### Acceptance

- Each rule above has a test that fails before the change, including the refusals and a concurrent edit for 1.4.
- `api/test/perf/` numbers do not rise, except saving a table that really moves classes (one more statement).
- The checks in `CLAUDE.md` pass for UniCou, and `npm run check` for UniAuth.
- Deployment order: UniAuth and UniCou are independent in this phase; either may go first.

## Left to the builder

Names of internal helpers, the shape of the shared SQL fragments, how the period mapping is passed to SQL, test layout,
and the wording of new messages in the house style.
