# School administrators implementation plan (phase 2)

> **For agentic workers:** one task per worker, in order. Steps are test-first. The lead reviews, runs the checks and commits.

**Goal:** school administrators with three jobs, invited and managed in UniAuth, enforced in both consoles.

**Architecture:** UniAuth's `staff_roles` holds school-scoped grants; its admin routes accept a school grant only where they
name it. UniCou asks for the caller's grants through the service binding on each admin request of anybody who is not a
platform admin, and passes one school id to its services.

**Tech stack:** Hono, drizzle, Postgres, zod, vitest; Astro consoles.

**Spec:** [`../specs/2026-12-30-school-roles-design.md`](../specs/2026-12-30-school-roles-design.md), and the budgets and security rules of
[`../specs/2026-12-30-school-integration-design.md`](../specs/2026-12-30-school-integration-design.md).

## Global constraints

- At most 2 statements per admin read and 3 per admin write, the session included; no statement per row.
- A row of another school is 404; a school that is not the caller's is 403 `admin.errForbiddenTarget`.
- Grants, secrets and drafts are never cached. A secret is write-only.
- Writes on roles, secrets, endpoints: `requireRecentAuth`, and an audit event with the school.
- Screens: no secondary labels or explanations; the layout explains. zh and en for every string.

## Review focus

1. A route forgotten in the scope list lets a school grant read every school (Task 1's walk over all routes).
2. An invitation opened by somebody signed in with another address, or twice in two tabs (Task 2).
3. A draft that changes the token endpoint while the stored secret stays: the test must not send the old secret to the new
   host (Task 3).
4. A person with one school whose console address still names a former school: 403, and the picker still works (Tasks 5, 6).
5. A platform admin who also has a school grant keeps the platform's reach (Task 5).

---

### Task 1: UniAuth, school roles and scopes that fail closed

**Files:** `api/src/services/staff.ts`, `api/src/middleware/admin.ts`, `api/src/routes/admin.ts`, `api/src/services/{schools,school-review,school-verification,audit,sso}.ts`,
`api/src/db/schema.ts` and a migration (`audit_events.school_id`, index), `docs/07-admin-roles.md`, `docs/01-schema.md`; tests.

**Interfaces:**
- Roles `school_owner`, `school_it`, `school_academic` (scope `school`) with the permissions of the design's table; new permissions
  `school_staff.read`, `school_staff.manage`, `unicou.school.{view,sources,import,teaching,audit}`.
- `productsOf(role: string): Product[]` replaces `RoleDef.product`; the role catalogue answers `products`.
- `requirePermission(p: Permission, scopes?: ('region' | 'school')[])`: without `scopes` only a global grant passes;
  `c.get('scope')` holds only the named kinds.
- `type Reach = { regions: string[]; schools: string[] } | null` (null = everything), `reachOf(scope)`; replaces `regionsOf` in the
  review and verification services.
- `audit(env, { …, schoolId? })`.

- [ ] Tests: walk of all `/admin` routes with a school-only grant of the route's own permission (listed ones answer, others 403); school
  list, record and sign-in settings of another school 404; audit shows only own rows and no IP hash; reviews by school, by region,
  and by both together; `getStaffScopes` for UniCou and UniBooks with a mixed role; `staff.changed` to each product concerned; a
  school owner may not lock a staff account.
- [ ] Implement, docs, checks: `npm run check` parts of `api/`, `npm run check:docs`.

### Task 2: UniAuth, administrators and invitations of a school

**Files:** create `api/src/services/school-staff.ts`, `api/src/routes/` entries as the design lists, mail template in every language, table
`staff_invites` with migration, purge of expired rows in the existing cleanup job; `docs/02-rpc-api.md`, `docs/07-admin-roles.md`; tests.

**Interfaces:** the routes and errors of the design (`admin.errLastSchoolOwner`, `admin.errInviteInvalid`).

- [ ] Tests: same answer for a known and an unknown address to an owner; direct grant by a platform admin; acceptance by the right, the
  wrong, an unconfirmed and a password-only session; twice at once → one grant; expired, withdrawn, resent (old token dead); last
  owner under two simultaneous removals; giving up one's own role; IT cannot invite; caps; account deletion and merge.
- [ ] Implement, docs, checks.

### Task 3: UniAuth, a school edits and tests its sign-in

**Files:** `api/src/services/sso.ts`, `api/src/lib/oidc.ts`, `api/src/routes/{admin,sso}.ts`, migration (`school_sso.draft_json`, `draft_version`,
`draft_by`, `draft_at`), docs 02 and 16; tests.

- [ ] Tests: trust fields by a school become a draft and live sign-in is unchanged; own fields apply at once; approval of an
  outdated version 409; approve, discard; secret inside the draft is never returned and only sent to the origin it was entered
  for; endpoint rules (http, port, user info, IP literal, own hosts); test sign-in makes no account, no session, no link, is readable
  once and only by its starter; discovery; an account for an address outside the domains starts unconfirmed and is sent the
  confirmation; inside stays confirmed; people already linked still sign in.
- [ ] Implement, docs, checks.

### Task 4: UniAuth console

**Files:** `admin/src/nav.ts`, `admin/src/pages/{schools,staff}.astro`, new pages for administrators and the invitation, `admin/src/scripts/*`, `admin/src/i18n/*`,
`docs/05-web-design.md`; tests.

- [ ] Menu by permission and scope; school picker for several; administrators; sign-in form with presets, discovery, test result,
  differences to approve; invitation page; link to UniCou.
- [ ] `npm run check` in `admin/`; the lead looks at it in a browser.

### Task 5: UniCou, access from UniAuth

**Files:** create `api/src/middleware/adminAccess.ts`; modify `api/src/routes/admin.ts`, `api/src/middleware/auth.ts`, `api/src/lib/uniauth.ts`, `api/src/lib/errors.ts`,
`api/src/services/admin/*`, `api/src/services/accounts/{users,profile}.ts`, `api/src/mcp/connections.ts`, `api/src/db/schema.ts` and a migration
(`audit_events.school_id`), `api/test/authz/matrix.ts`, `docs/04-admin.md`, `docs/02-SDD.md`; tests, App error fixtures.

**Interfaces:**
- `type AdminAccess = { platform: true; super: boolean } | { platform: false; schools: ReadonlyMap<string, ReadonlySet<SchoolPermission>> }`.
- `adminRoute(permission: SchoolPermission | 'platform' | 'super')`: a tagged middleware; `schoolOf(c): string | null`.
- Errors `admin.errSchoolRequired` (400), `admin.errRolesInUniauth` (409). `GET /admin/me`.

- [ ] Tests: the matrix for three jobs, two schools, no school; removal of a grant at the next request; UniAuth silent → 503 for school
  administrators, platform unaffected and never asking; `local` as before; statement numbers in `test/perf`; a teacher who
  administers a school keeps teaching and may change their own school; target of a write who administers something is refused.
- [ ] Implement, docs, checks.

### Task 6: UniCou console

**Files:** `admin/src/lib/{shell,api,users,errors,i18n-en}.ts`, the pages that ask `isPlatform` or `admin_scope`; `docs/04-admin.md`.

- [ ] Draw from `GET /admin/me`; picker; `school_id` in the address of every page and call; menu by permission; link to UniAuth.
- [ ] `npm run check` in `admin/`; the lead looks at it in a browser.

### Task 7: moving today's administrators, and the whole

- [ ] `uniauth/api/src/migrate/staff-roles.ts` as designed, with its test; the release steps in both repositories' deployment documents.
- [ ] The lead runs every check on the merged commits, uses both consoles end to end with screenshots, and pushes.
