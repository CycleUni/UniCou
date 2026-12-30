# School Integration Phase 1: Foundations Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Close the unsafe and wrong parts of today's school features before schools get their own access.

**Architecture:** Five independent changes in existing files, no new route and no new screen. Task 1 is in the UniAuth
repository; tasks 2 to 5 are in UniCou. Checks live inside the statement that already writes, so statement counts stay.

**Tech Stack:** Cloudflare Workers, Hono, drizzle on Postgres 18, zod 4, vitest in workerd, Flutter.

**Spec:** `docs/superpowers/specs/2026-12-30-school-integration-design.md`, section "Phase 1: foundations".

## Global Constraints

- Worker CPU stays under 10 ms per request; no loop sends a statement per row.
- Numbers in `api/test/perf/` do not rise, except saving a period table that moves classes: one more.
- Every school-scoped query has the school in its WHERE clause.
- Code, comments and new documents in English; user-facing copy in both languages (`app_zh.arb`, `app_en.arb`, `admin/src/lib/errors.ts`).
- A new error code goes in `api/src/lib/errors.ts`, then `npm run error-codes` (api) and the App's generated files.
- Tests are not weakened. A test that asserts the old behaviour is changed only where the spec changes that behaviour, and the report names it.
- Workers do not commit, push, deploy, touch a remote database, or start agents.

## Review Focus

1. A teacher whose own courses do not fit the bound school's periods signs in through the school: sign-in works, nothing moves (Task 2).
2. A roster address with capitals or on a subdomain of the school's domain is still the school's (Task 3).
3. An empty or `null` table (back to the inherited one) moves classes by the same rules as a new table (Task 4).
4. A period split in two, or two merged, while a class spans them: the class keeps its first and last period, or the save is refused (Task 4).
5. A course imported by school A whose teacher has no school is counted once, for A only (Task 5).

---

### Task 1: UniAuth, a school's sign-in stays inside the school

**Files:** Modify `api/src/services/sso.ts`, `docs/` where school sign-in settings are described; Test `api/test/sso.test.ts`.

**Interfaces:** Produces `domainWithin(domain: string, allowed: readonly string[]): boolean` (equal to or a subdomain of one of them, on a dot boundary), exported from `services/sso.ts`.

- [ ] Write failing tests:
  - saving `emailDomains: ['gmail.com']` for a school without that domain → 400 `common.errValidation`, field `emailDomains`; `cs.<school domain>` is accepted; `evil<school domain>` is refused.
  - a configuration already stored with a foreign domain does not link that address to an existing account (`auth.errSchoolSsoFailed`), and neither does one whose domain was removed from `school_domains` after saving.
  - a person already linked by `sub` still signs in after the domain is gone.
  - changing the token endpoint's origin without `clientSecret` while one is stored → 400, field `clientSecret`; same origin with another path keeps it; `clientSecret: null` or a new value is accepted.
  - a redirect (302) from the token or the userinfo endpoint, and an answer over 256 KB, → `auth.errSchoolSsoFailed`, and the redirect target is never requested.
- [ ] Run `npx vitest run test/sso.test.ts`; the new tests fail.
- [ ] Implement. `putSso` reads the school's domains with the row it already loads (one statement, not two). `loadEnabled` loads configuration, school state and domains in one statement and hands `profileOf` only the domains still within the school's. Add `redirect: 'manual'` to every request to the school and treat 3xx as failure. Read bodies through one capped reader that stops the stream at the limit. JWKS requests in the ID-token check get the same two limits only when the caller is a school (do not change Google and Apple).
- [ ] The tests pass; `npm run lint`, `npm run typecheck`, `npm run format:check`, `npm run test:scripts`, `npm test` pass in `api/`, and `npm run check:docs` at the root.

### Task 2: UniCou, the bound school decides, and a school admin cannot move

**Files:** Modify `api/src/lib/errors.ts`, `api/src/services/schools/schools.ts` (`setUserSchool`), `api/src/services/accounts/{profile,schoolIdentity,users}.ts`, `api/src/services/admin/users.ts`, `app/lib/core/auth/auth_state.dart`, `app/lib/features/schools/school_settings.dart`, both `.arb` files, generated files, `docs/02-SDD.md` §22.42; Test `api/test/routes/schools.test.ts`, `api/test/services/uniauthSignIn.test.ts`, `api/test/routes/admin.test.ts`, the App's school settings test.

**Interfaces:**
- Produces error `users.errSchoolManaged` (409): zh `你的學校由學校帳號決定，無法自行變更`, en `Your school is set by your school account and can't be changed here`.
- Produces `school_managed: boolean` in `GET /me`; Dart `SignedIn.schoolManaged` (missing → false).
- `setUserSchool(env, userId, schoolId, opts: { touch: boolean; by: 'self' | 'school' | 'admin' })`.

- [ ] Write failing tests:
  - a school admin's `PATCH /me {school_id: other}` and `{school_id: null}` → 409 `users.errSchoolManaged`, the row is unchanged, and `/admin/schools/<other>/periods` stays 403; their current value is a no-op 200.
  - a bound person: another school or null → 409; the bound school → 200; an unbound person picks freely as today.
  - a school sign-in moves a person who picked another school; an admin is not moved; a teacher whose courses do not fit signs in and stays, and `school_managed` is false until they are in that school.
  - `GET /me` → `school_managed` true for a bound person in that school and for a school admin, false otherwise.
  - a platform admin sets a bound person's school to another one → `uniauth_school_id` is NULL and the person may pick again.
  - App: with `school_managed` true the tile has no chevron and a tap opens nothing; with false the picker opens.
- [ ] See them fail.
- [ ] Implement. For `by: 'self'` the read that starts `setUserSchool` also returns role, scope and the bound UniCou school; the UPDATE repeats the condition, so a binding that arrives in between wins. `school_managed` comes from the statements `GET /me` already sends. `by: 'admin'` clears `uniauth_school_id` in the same statement or batch.
- [ ] Tests pass, with `test/perf/account.test.ts`; `npm run error-codes:check`; App: `dart format`, `flutter analyze`, `dart run tool/check_error_codes.dart --codes ../api/error-codes.json`, `dart run tool/check_l10n.dart`, the changed tests.

### Task 3: UniCou, a roster makes teachers only of the school's people

**Files:** Modify `api/src/services/schools/{rosterSync,rosterSource,staffRules}.ts`, `api/src/routes/admin.ts` (the roster-sync route only), `admin/src/lib/errors.ts` and its English counterpart, `docs/02-SDD.md` §22.20; Test `api/test/routes/admin.rosterSync.test.ts`.

**Interfaces:**
- Produces `onSchoolDomain(email: string, school: SchoolRow): boolean` in `staffRules.ts` (any registry domain, the students' included, or a subdomain; ignores case).
- Produces row error `schools.validation.rosterStaffDomain`: zh `這位教師的信箱不屬於本校網域，且尚未是教師，未加入。`, en `This teacher's address is not on the school's domains and they are not a teacher yet, so they were not added.`
- `syncRoster` and `previewRosterSync` take `anyTeacher: boolean` (true only for a platform admin's run).

- [ ] Write failing tests with `AUTH_BACKEND: 'uniauth'`:
  - a school admin's run with a teacher row on a foreign domain: no account is made, an existing student stays a student, the row is reported, the other rows sync.
  - an existing teacher on a foreign domain is added; their `self_teachers` row stays; on the school's domain it goes.
  - `Prof@CS.School.edu` counts for `school.edu`; `prof@notschool.edu` does not.
  - a new course whose first teacher is refused is owned by the second; with none left → `schools.validation.rosterNoTeacher`.
  - a scheduled run follows the rule; a platform admin's does not; `AUTH_BACKEND: 'local'` is as today.
  - the dry run reports exactly the errors of the real run.
- [ ] See them fail.
- [ ] Implement the decision in one function used by the sync, the preview and `systemActor`. The school row is read once per run.
- [ ] Tests pass, with `test/perf/account.test.ts` and `test/routes/deleteAccount.test.ts`; `npm run check` in `admin/`.

### Task 4: UniCou, classes keep their period when a table changes

**Files:** Create `api/src/services/periods/remap.ts`; Modify `api/src/schemas/periods.ts`, `api/src/services/periods/periods.ts`, `api/src/services/courses/courses.ts` (`setCoursePeriods`, `replaceMeetings`), `docs/02-SDD.md` §22.10; Test create `api/test/services/periodRemap.test.ts`, modify `api/test/routes/periods.test.ts`, `api/test/routes/schools.test.ts`.

**Interfaces:**
- `Period` gains `code?: string`: trimmed, 1 to 16 characters, unique among the table's codes after defaulting (`code ?? label`), else `periods.validation.codeDuplicate` / `periods.validation.codeFormat`. `parsePeriods` keeps it.
- `keepCodes(next: Period[], stored: Period[] | null): Period[]`: a period without a code takes the stored code of the period with its label, unless the new table already uses it.
- `remapPeriods(old: readonly Period[], next: readonly Period[]): PeriodMap`, `type PeriodMap = { to: (number | null)[]; replaced: boolean }`; `to[i]` is the new index of old period `i`, null when it is gone. Match in order: code, same start and end, same position when the lengths are equal and both are unmatched. A match never crosses another one (order is kept); a crossing pair counts as unmatched. When nothing matches, `replaced` is true and `to[i] = i` for `i < next.length`, else null.

- [ ] Write failing unit tests: insert in front `[0,1] → [1,2]`; insert in the middle; remove last; rename one with equal length; times moved with labels kept; swap of two labels; total replacement; `keepCodes` for a body without codes.
- [ ] Write failing route tests:
  - inserting a period in front of a school's table moves a class from periods 1-2 to 2-3 and leaves its label and times for the student; a course with its own table is untouched; so is another school's.
  - removing a period that a class starts or ends on → 400 `periodsMeetingOutOfRange` with `course_count`, and neither table nor classes change.
  - `DELETE` of a school's table follows the same rules against the inherited one.
  - a course's own table: the same insert and removal; with `meetings` in the body those are stored as sent.
  - the table changed between the read and the write → 409 `common.errConflict`, nothing written.
  - `PUT /courses/{cid}/meetings` checked against a table that changed before its write → 409, nothing written.
  - a personal timetable entry resting on the school's table moves; one whose period is gone keeps its place, or the last period when that is outside; one resting on a personal table is untouched. Entries never end up overlapping: if moving would make two of one person's entries overlap, both still move (the page shows them side by side).
- [ ] See them fail.
- [ ] Implement. One transaction: the guarded write of the table (compare the stored JSON with the one read; no class on a lost period), then one `UPDATE course_meetings … FROM (VALUES old, new)` over the courses in scope, skipped when the map changes nothing. Both ends are mapped by the same map. The scope conditions are the ones in `periods.ts`. The platform default's map also applies to schools without a table of their own.
- [ ] Tests pass, with `test/routes/courseMeetings.test.ts`, `test/routes/personalTimetable.test.ts` and `test/perf/*`. Add a perf case for saving a school's table: unchanged map → today's number, moved classes → one more.

### Task 5: UniCou, statistics count the school's real teaching

**Files:** Create `api/src/services/admin/courseScope.ts`; Modify `api/src/services/admin/{platformStats,overview,courses}.ts`, `api/src/services/alerts/alerts.ts` (`alertStats` only), `docs/04-admin.md` §4.2 to §4.4; Test `api/test/routes/admin.isolation.test.ts`, the statistics tests.

**Interfaces:** Produces `courseOfSchool(course: SQL, schoolId: string | null): SQL`, where `course` is the table alias or name: true for every course when `schoolId` is null, else `COALESCE(<course>.school_id, <owner's school_id>) = schoolId`; and `countedCourse(course: SQL, schoolId): SQL`, which adds `is_sample` false and `deleted_at IS NULL`.

- [ ] Write failing tests:
  - a course with `school_id = A` and an owner of school B: listed, opened, archived and counted for A's admin; 404 and not counted for B's. An owner without a school: counted for A.
  - a sample course and its activity appear in no number of overview, time series, engagement or alerts, for a school and for the platform.
  - answers and check-ins of a deleted activity, session, assignment or course are not counted.
- [ ] See them fail.
- [ ] Implement; the course list still shows sample courses to a platform admin (it is a list, not a statistic). `alertStats` shows the school's name by the same rule.
- [ ] Tests pass, with `test/perf/account.test.ts` unchanged.

### Task 6: Integration

- [ ] The lead reviews each diff, merges the worktrees, and runs every check of `CLAUDE.md` for UniCou and `npm run check` for UniAuth on the merged commit.
- [ ] A fresh reviewer reads the whole branch; findings are fixed test-first.
