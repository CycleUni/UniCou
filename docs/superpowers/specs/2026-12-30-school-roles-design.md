# School administrators: roles, invitations and scoped consoles (phase 2)

Phase 2 of [school integration](2026-12-30-school-integration-design.md); its goals, budgets and security rules apply.
Covers UniAuth (`uniauth`) and UniCou (`UniCou`). **(my call)** marks what the author settled.

## What people get

- A platform admin names a school's first owner: an existing account at once, any other address by invitation.
- An owner invites more administrators of that school, each with a job: owner, IT, academic affairs. Owners remove them.
- A teacher can be a school's administrator without giving up teaching: the job is no longer the account's role.
- One person can administer several schools and switches between them in the console.
- The school sets up its own sign-in and tests it before anybody else sees it. What decides whom to trust waits for a
  platform admin.
- Owners and IT read what was done in their school.
- Each console shows only what the person may use, and links to the other one.

## Roles

Stored in UniAuth `staff_roles`, scope type `school`. A role may carry permissions of UniAuth and of products.

| Permission | owner | IT | academic | Enforced by |
| --- | --- | --- | --- | --- |
| `schools.read`, `school_staff.read`, `audit.read` | x | x | | UniAuth |
| `schools.sso` | x | x | | UniAuth |
| `school_staff.manage` | x | | | UniAuth |
| `student_id.review`, `school_verification.read`, `school_verification.revoke` | x | | | UniAuth |
| `unicou.school.view` (home, courses, statistics) | x | x | x | UniCou |
| `unicou.school.sources` (sources, keys, schedule) | x | x | | UniCou |
| `unicou.school.import` (upload, preview, apply) | x | x | x | UniCou |
| `unicou.school.teaching` (periods, applications, staff rules, people, course archive and teacher) | x | | x | UniCou |
| `unicou.school.audit` | x | x | | UniCou |

- Names: `school_owner`, `school_it`, `school_academic`. `unicou_admin` keeps `unicou.admin`. `unicou_school_admin` goes
  away after its rows are moved to `school_owner`; until then the catalogue keeps it with the owner's UniCou permissions.
- IT may export nothing that names people; the only such export today, learning alerts, needs `unicou.school.teaching`.
- `product` of a role becomes the set of products its permissions name. `getStaffScopes` returns to a product only the
  roles that carry one of its permissions, with only those permissions. `staff.changed` goes to each product concerned.

## UniAuth

### Scoped routes fail closed

`requirePermission(p)` today passes anybody who holds `p` in any scope, and the route has to look at the scope. With school
grants that is dangerous: `schools.read` for one school would list all. From now on:

- `requirePermission(p)` alone demands a **global** grant.
- A route that handles narrower grants says which: `requirePermission(p, ['region'])`, `['school']` or both. A grant of a
  scope the route does not name does not count there.
- A test walks every admin route and calls it with a school-only grant of its permission: only the listed ones answer.
- `staff.manage` and `staff.read` stay platform-only. School staff have their own two permissions, because the code asks
  "holds `staff.manage`" to decide who may lock staff accounts.

Scoped to a school: the school list and record (read), sign-in settings, school staff, invitations, audit, student-ID
review, school verifications. A row of another school is 404. A region grant and a school grant of one person add up.

### School staff and invitations

- `GET /admin/schools/:id/staff`: administrators (name, address, role, since when, dormant or not) and open invitations.
- `POST /admin/schools/:id/staff {email, role}`: makes an invitation and sends it. When the caller is a platform admin and
  the address is the confirmed address of a live account, the role is granted at once and that person is told by mail.
  A school's owner always gets the same answer, so that nobody can find out who has an account.
- `DELETE /admin/schools/:id/staff/:grantId`, `PATCH … {role}`, `DELETE /admin/schools/:id/invitations/:inviteId`,
  `POST …/:inviteId/resend`.
- **The last owner**: a school's owner cannot remove or demote the last one, themselves included (409
  `admin.errLastSchoolOwner`); the condition is part of the statement. A platform admin can **(my call: a school may leave)**.
- Anyone may give up their own role, subject to that rule.
- Table `staff_invites`: id, email (normalised), role, school, token hash, invited by, created, expires (7 days), accepted
  at and by. One open invitation per address, school and role; sending again replaces the token and the time.
- `POST /staff-invites/accept {token}`: needs a session of an account whose **confirmed address is the invited one**, made
  with something other than a password alone, no older than the step-up limit. Works once: the row is claimed and the role
  granted in one transaction. Wrong, used, expired or another person's token: one and the same answer
  (`admin.errInviteInvalid`), except that a signed-in person with another address is told to use the invited one, because
  the page has shown it to them already **(my call)**.
- `GET /staff-invites/:token` for the page: school name, role, invited address with its middle hidden. Rate-limited.
- Mails use the existing queue, renderer, languages and caps. At most 20 open invitations per school and 30 sent a day.
- All writes need `requireRecentAuth` and leave an audit event with the school.

### Sign-in settings by a school

Fields fall in two groups:

- **Trust** — issuer, the four endpoints, scopes, claims, email domains, client ID. A change by a school is stored as a
  draft (`school_sso.draft_json`, its secret sealed inside) with who and when. It takes effect when a platform admin
  approves it. `enabled` can only be turned on for approved settings.
- **Own** — button label, turning the sign-in off or on again, and a new secret for the approved endpoints. At once.

A platform admin's save is approved by itself, as today. Approving compares the draft with the one that was shown (its
version); a newer draft is 409. The console shows approved and drafted values side by side only where they differ.

- `GET /admin/schools/:id/sso` → `{ sso, draft, canApprove }`; `PUT` saves (draft or live, by the rule above);
  `POST …/sso/draft/approve {version}`, `DELETE …/sso/draft`.
- Endpoints follow the rules for outgoing requests in the umbrella design (https, default port, no user info, no IP
  literal, none of our hosts), for platform admins as well.
- **Test**: `POST …/sso/test` returns the address to open. The callback, seeing a test state, signs nobody in and
  makes no account: it keeps for 10 minutes what the school sent (claims, at most 4 KB), what the mapping made of it and the
  first problem, readable once by the person who started it. Test uses the draft if there is one.
- **Presets** for Google Workspace and Microsoft Entra fill the form in the browser. Discovery from the issuer's
  `/.well-known/openid-configuration` is fetched by the Worker under the same outgoing rules.

**`email_verified` from a school no longer confirms a stranger's address.** An account made for an address outside the
school's domains starts unconfirmed; UniAuth confirms it itself by the mail it uses for password accounts. An address
inside the domains stays confirmed by the school. Existing accounts are unchanged.

### Audit

`audit_events.school_id` (nullable, index `(school_id, at)`), set by every action on a school, its settings, staff or
invitations. `GET /admin/audit` with a school grant returns only those schools' rows, without the IP hash.

### Console

- With only school grants the menu has: school (if several, a picker), sign-in, administrators, reviews, log. The
  platform's pages do not appear.
- **Administrators** page: list, invite (address and role), change role, remove, open invitations.
- Platform's school page gains the same administrators list, a mark on schools without an owner, and drafts to approve.
- An `invite` page for the link in the mail: school, role, accept.
- A link to UniCou's console for people with a UniCou permission.

## UniCou

### Who is an administrator

- Platform and super admins stay as they are, in UniCou's own `users.role` **(my call: their loss would lock the console,
  and they are few)**. No call to UniAuth is made for them.
- `AUTH_BACKEND=uniauth`: a school's administrators come only from `getStaffScopes`, asked once per admin request, never
  cached. No answer in time is 503 `common.errUnavailable`; an answer without a school is 403. `users.admin_scope='school'`
  counts for nothing any more.
- `AUTH_BACKEND=local`: as today, `admin_scope='school'` is an owner of `users.school_id`.
- One middleware turns this into `AdminAccess`: `{ platform: true, super }` or `{ schools: Map<UniCou school id,
  Set<permission>> }`. Services get a school id or null, never the auth context's `schoolId`.
- UniAuth names schools by its own ids; the map to UniCou's ids is read through `lib/cache.ts` (it is not an authorisation:
  a grant for an unknown school is dropped) with a version bumped when a link changes.
- The two statements an admin read may cost stay: one for the session, one for the page. The RPC is not a statement.

### Which school

- Routes under `/admin/schools/:schoolId/…` take it from the path; the others from `?school_id=`.
- Without it, a person who administers one school means that one; with several it is 400 `admin.errSchoolRequired`. A platform
  admin without it means all schools, as today. A school that is not theirs is 403 `admin.errForbiddenTarget`.
- Every admin route declares the permission it needs; platform-only routes say so. A test walks the routes and fails on
  one that declares nothing. The authorisation matrix gains the three jobs and "administrator of another school".

### Other effects

- `GET /admin/me` → `{ platform, super, schools: [{ id, name, uniauth_id, permissions }] }`: what the console draws from.
- Second factor: UniAuth answers `dormant` for people without a strong method; UniCou shows the existing "sign in again
  at the account centre" page for it. `ADMIN_PASSKEY_REQUIRED` applies to school administrators as well.
- A school's administrator cannot change the account of anybody who administers a school or the platform. UniCou cannot see
  UniAuth's grants of others in one statement; it asks `getStaffScopes` for the target of a write **(my call)**.
- The rule "a school admin may not change their own school" (phase 1) stays for `local`. With UniAuth the school of
  the person says nothing about their reach, so a teacher who administers a school is treated like any teacher.
- Granting `admin_scope='school'` in UniCou is refused with `uniauth` (`admin.errRolesInUniauth`); the console links to
  UniAuth's page. Existing ones can be turned back into a teacher there.
- `audit_events.school_id` as in UniAuth: set for actions on a school, its courses and people by an admin; `GET /admin/audit`
  with `unicou.school.audit` returns that school's rows, without address and browser. Backfill: rows whose target is a school.
- MCP and AI tools: no admin tool for people who are administrators through UniAuth.

### Console

- A school picker in the header for platform admins and people with several schools; the choice is in the page's address.
- The menu follows the permissions. The two pages for one school's settings and the platform's list stay separate.
- A link to UniAuth's console for sign-in and administrators.

## Moving today's administrators

`uniauth/api/src/migrate/staff-roles.ts` already turns an export of UniCou's admins into `staff_roles`. It is changed to write
`school_owner`, skip a pair that exists, and list whom it could not map. Order of release: UniAuth (new roles known, old
ones still valid) → run the script → UniCou. In UniCou nothing changes until it is released, but in
UniAuth the people are staff (second factor, its school console) as soon as the script's SQL is applied, so they are told
before. They keep `role='admin'`, `admin_scope='school'` in UniCou, which no longer means anything there; the console lists them so that a
platform admin can make them teachers.

## Not in this phase

Moving platform admins to UniAuth; an analyst role; approval by two people; a school editing its own domains or names.

## Acceptance

- Removing a grant ends access at the next request in both consoles.
- For each job: every route it may use answers, every other one is refused, and all of another school's are 403 or 404.
- UniAuth not answering: school administrators get 503, platform admins work.
- An invitation works once, for the invited address only, within 7 days.
- A school's change of an endpoint does not affect anybody's sign-in before approval, and its test creates no account.
- Two owners removing each other at once leave one.
- The lead uses both consoles end to end in a browser against local Workers, with screenshots.
