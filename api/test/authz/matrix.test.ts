import { d1 } from '../pg';
/** Permission matrix, part 1, and the checks over the whole route table. The table and its rules are in matrix.ts. */
import { describe, expect, it } from 'vitest';
import { app } from '../../src/app';
import { uuidv7 } from '../../src/lib/ids';
import { POLICY } from '../../src/lib/policy';
import { call, testEnv } from '../helpers/app';
import { accessToken } from '../helpers/fixtures';
import { ROUTES, fixture, peerFixture, permissionMatrix, qaQuestion, resolvePath, type Expect, type Fixture } from './matrix';

permissionMatrix(1);

describe('route table coverage', () => {
  it('every registered /api/v1 route has a row (and no stale rows)', () => {
    const registered = new Set(
      app.routes.filter((r) => r.method !== 'ALL' && r.path.startsWith('/api/v1')).map((r) => `${r.method} ${r.path}`),
    );
    const declared = new Set(ROUTES.map((r) => `${r.method} ${r.path}`));
    expect([...registered].filter((k) => !declared.has(k)).sort(), 'routes missing from the matrix').toEqual([]);
    expect([...declared].filter((k) => !registered.has(k)).sort(), 'matrix rows without a route').toEqual([]);
  });
});

/**
 * What a body holds, not only who gets a 200 (SDD §22.76): no GET hands a student a classmate's e-mail address or student number, and
 * nothing outside the public list may be kept by a shared cache. A new route joins by being in ROUTES.
 */
describe('student personal data sweep', () => {
  const gets = ROUTES.filter((r) => r.method === 'GET');
  const NO = 'SENTINEL-4242';
  /** Answers that are the same for everyone, so an intermediary may keep them. */
  const PUBLIC_CACHE = new Set(['config', 'error-codes', 'periods', 'schools', 'status'].map((p) => `/api/v1/${p}`));

  async function sweep(f: Fixture, headers: Record<string, string>): Promise<{ ok: number; leaks: string[] }> {
    let ok = 0;
    const leaks: string[] = [];
    const own = `${f.users.cstudent.id}@x.edu`;
    for (const row of gets) {
      const res = await call('GET', resolvePath(row, f), {
        headers: { ...(row.headers?.() ?? {}), ...headers },
        browser: false,
        env: testEnv(),
      });
      if (res.status >= 101 && res.status < 200) continue;
      const body = (await res.text()).replaceAll(own, '');
      if (res.ok) ok++;
      if (body.includes('@x.edu') || body.includes(NO)) leaks.push(`${row.path}: personal data`);
      const cc = res.headers.get('Cache-Control') ?? '';
      if (!/private|no-store/.test(cc) && !PUBLIC_CACHE.has(row.path)) leaks.push(`${row.path}: Cache-Control "${cc}"`);
    }
    return { ok, leaks };
  }

  async function marked(): Promise<Fixture> {
    const f = await fixture();
    Object.assign(f.ids, await peerFixture(f));
    f.ids.qid = await qaQuestion(f, f.ids.targetStudent);
    await d1.batch([
      d1.prepare(`UPDATE users SET default_student_no = ? WHERE id = ?`).bind(NO, f.ids.targetStudent),
      d1
        .prepare(`UPDATE course_members SET student_no = ?, student_no_state = 'confirmed' WHERE course_id = ? AND user_id = ?`)
        .bind(NO, f.ids.cid, f.ids.targetStudent),
    ]);
    return f;
  }

  it('a classmate’s address and number are in no answer to a student', async () => {
    const f = await marked();
    const headers = { Authorization: `Bearer ${await accessToken(f.users.cstudent)}` };
    const { ok, leaks } = await sweep(f, headers);
    expect(leaks).toEqual([]);
    expect(ok).toBeGreaterThan(40);
    // The markers are real: staff do see them.
    const staffView = await call('GET', `/courses/${f.ids.cid}/members`, {
      headers: { Authorization: `Bearer ${await accessToken(f.users.owner)}` },
      browser: false,
    });
    expect(await staffView.text()).toContain(NO);
  });

  it('nor is a number that was taken when the classmate joined; staff see it (SDD §22.69)', async () => {
    const f = await marked();
    await d1
      .prepare(
        `UPDATE course_members SET student_no = NULL, student_no_state = NULL, student_no_taken = ? WHERE course_id = ? AND user_id = ?`,
      )
      .bind(NO, f.ids.cid, f.ids.targetStudent)
      .run();
    const { ok, leaks } = await sweep(f, { Authorization: `Bearer ${await accessToken(f.users.cstudent)}` });
    expect(leaks).toEqual([]);
    expect(ok).toBeGreaterThan(40);
    const staffView = await call('GET', `/courses/${f.ids.cid}/members`, {
      headers: { Authorization: `Bearer ${await accessToken(f.users.owner)}` },
      browser: false,
    });
    expect(await staffView.text()).toContain(`"student_no_taken":"${NO}"`);
  });

  it('nor to a removed student, an outsider or a signed-out visitor; course content is closed to all three', async () => {
    const f = await marked();
    await d1
      .prepare(`UPDATE course_members SET status = 'removed', removed_at = 1 WHERE course_id = ? AND user_id = ?`)
      .bind(f.ids.cid, f.users.cstudent.id)
      .run();
    for (const who of [f.users.cstudent, null]) {
      const headers: Record<string, string> = who === null ? {} : { Authorization: `Bearer ${await accessToken(who)}` };
      expect((await sweep(f, headers)).leaks).toEqual([]);
      for (const row of gets.filter((r) => r.path.startsWith('/api/v1/courses/:cid') && r.expect !== 'pub')) {
        const res = await call('GET', resolvePath(row, f), { headers, browser: false, env: testEnv() });
        expect(res.status, row.path).toBe(who === null ? 401 : 404);
      }
    }
  });
});

/**
 * School admins (docs/04-admin.md §2): every /admin/* row × a school admin of the fixture course's school (`same`),
 * of another school (`other`) and one without a school (`none`). The course owner and the user-edit target belong to
 * the `same` school; :schoolId points at it. Filtered reads are `allow` for `other` (they only see their own school;
 * test/routes/admin.isolation.test.ts checks the contents). Rows missing here fail the coverage test.
 */
const SCHOOL_ADMINS = ['same', 'other', 'none'] as const;
type SchoolAdmin = (typeof SCHOOL_ADMINS)[number];
const filtered = { same: 'allow', other: 'allow', none: 403 } as const;
const ownSchoolOnly = { same: 'allow', other: 404, none: 403 } as const;
const ownSchoolId = { same: 'allow', other: 403, none: 403 } as const;
const platformOnly = { same: 403, other: 403, none: 403 } as const;
const SCHOOL_ADMIN_EXPECT: Record<string, Record<SchoolAdmin, Expect>> = {
  'GET /api/v1/admin/me': filtered,
  'GET /api/v1/admin/overview': filtered,
  'GET /api/v1/admin/stats/active-users': filtered,
  'GET /api/v1/admin/stats/timeseries': filtered,
  'GET /api/v1/admin/stats/engagement': filtered,
  'GET /api/v1/admin/stats/retention': filtered,
  'GET /api/v1/admin/stats/alerts': filtered,
  'GET /api/v1/admin/stats/alerts/export': filtered,
  'GET /api/v1/admin/users': filtered,
  'GET /api/v1/admin/users/:uid': ownSchoolOnly,
  'PATCH /api/v1/admin/users/:uid': ownSchoolOnly,
  'GET /api/v1/admin/courses': filtered,
  'GET /api/v1/admin/courses/:cid': ownSchoolOnly,
  'PATCH /api/v1/admin/courses/:cid': ownSchoolOnly,
  // The course's teacher still has their account (409); test/routes/admin.uniauth.test.ts covers the assignment.
  'POST /api/v1/admin/courses/:cid/teacher': { same: 409, other: 404, none: 403 },
  'GET /api/v1/admin/reports': platformOnly,
  'GET /api/v1/admin/reports/:rid': platformOnly,
  'POST /api/v1/admin/reports/:rid/resolve': platformOnly,
  'DELETE /api/v1/admin/reports/:rid/share': platformOnly,
  'GET /api/v1/admin/audit': filtered,
  'GET /api/v1/admin/site-notice': platformOnly,
  'PUT /api/v1/admin/site-notice': platformOnly,
  'DELETE /api/v1/admin/site-notice': platformOnly,
  'GET /api/v1/admin/trust-pack': filtered,
  'GET /api/v1/admin/teacher-applications': filtered,
  'GET /api/v1/admin/teacher-applications/:appId': ownSchoolOnly,
  'POST /api/v1/admin/teacher-applications/:appId/approve': ownSchoolOnly,
  'POST /api/v1/admin/teacher-applications/:appId/reject': ownSchoolOnly,
  'GET /api/v1/admin/schools': filtered,
  'POST /api/v1/admin/schools': platformOnly,
  'PATCH /api/v1/admin/schools/:schoolId': platformOnly,
  'POST /api/v1/admin/schools/registry-sync': platformOnly,
  'PUT /api/v1/admin/schools/:schoolId/uniauth': platformOnly,
  // Teacher rules are the registry's: 404 with local accounts.
  'PUT /api/v1/admin/schools/:schoolId/teacher-rules': { same: 404, other: 403, none: 403 },
  'GET /api/v1/admin/schools/:schoolId/teacher-invites': ownSchoolId,
  'POST /api/v1/admin/schools/:schoolId/teacher-invites': ownSchoolId,
  'DELETE /api/v1/admin/schools/:schoolId/teacher-invites/:inviteId': ownSchoolId,
  'DELETE /api/v1/admin/schools/:schoolId': platformOnly,
  'GET /api/v1/admin/schools/:schoolId/sso': { same: 404, other: 403, none: 403 },
  'PUT /api/v1/admin/schools/:schoolId/sso': platformOnly,
  'DELETE /api/v1/admin/schools/:schoolId/sso': platformOnly,
  'POST /api/v1/admin/sso/discover': platformOnly,
  'GET /api/v1/admin/schools/:schoolId/roster-syncs': ownSchoolId,
  'PUT /api/v1/admin/schools/:schoolId/roster-source': ownSchoolId,
  'GET /api/v1/admin/schools/:schoolId/roster-source': { same: 404, other: 403, none: 403 },
  'POST /api/v1/admin/schools/:schoolId/roster-source/run': { same: 404, other: 403, none: 403 },
  'GET /api/v1/admin/schools/:schoolId/imports': ownSchoolId,
  'POST /api/v1/admin/schools/:schoolId/imports': ownSchoolId,
  'GET /api/v1/admin/schools/:schoolId/imports/:runId': { same: 404, other: 403, none: 403 },
  'GET /api/v1/admin/schools/:schoolId/imports/:runId/courses/:code': { same: 404, other: 403, none: 403 },
  'PUT /api/v1/admin/schools/:schoolId/imports/:runId/rows': { same: 404, other: 403, none: 403 },
  'POST /api/v1/admin/schools/:schoolId/imports/:runId/check': { same: 404, other: 403, none: 403 },
  'POST /api/v1/admin/schools/:schoolId/imports/:runId/apply': { same: 404, other: 403, none: 403 },
  'POST /api/v1/admin/schools/:schoolId/imports/:runId/cancel': { same: 404, other: 403, none: 403 },
  'GET /api/v1/admin/schools/:schoolId/imports/:runId/problems': { same: 400, other: 403, none: 403 },
  'GET /api/v1/admin/schools/:schoolId/terms': ownSchoolId,
  'POST /api/v1/admin/schools/:schoolId/terms': ownSchoolId,
  'PUT /api/v1/admin/schools/:schoolId/terms/:code': { same: 404, other: 403, none: 403 },
  'GET /api/v1/admin/schools/:schoolId/periods': ownSchoolId,
  'PUT /api/v1/admin/schools/:schoolId/periods': ownSchoolId,
  'DELETE /api/v1/admin/schools/:schoolId/periods': ownSchoolId,
  'GET /api/v1/admin/settings/periods': platformOnly,
  'PUT /api/v1/admin/settings/periods': platformOnly,
  'DELETE /api/v1/admin/settings/periods': platformOnly,
};

/** Puts the course owner and the user-edit target into a fresh school and mints the three school admins. */
async function schoolAdminFixture(f: Fixture): Promise<Record<SchoolAdmin, { id: string }>> {
  const t = Date.now();
  const home = uuidv7();
  const away = uuidv7();
  const admins = { same: uuidv7(), other: uuidv7(), none: uuidv7() };
  const insAdmin = (id: string, school: string | null) =>
    d1
      .prepare(
        `INSERT INTO users (id, email, display_name, role, admin_scope, school_id, activated_at, email_verified_at, created_at, updated_at) VALUES (?, ?, 'SA', 'admin', 'school', ?, ?, ?, ?, ?)`,
      )
      .bind(id, `${id}@x.edu`, school, t, t, t, t);
  await d1.batch([
    d1
      .prepare(`INSERT INTO schools (id, name, created_at, updated_at) VALUES (?, ?, ?, ?), (?, ?, ?, ?)`)
      .bind(home, `Home ${home}`, t, t, away, `Away ${away}`, t, t),
    // school_id only: updated_at stays what the PATCH /admin/users row sends as expected_updated_at.
    d1.prepare(`UPDATE users SET school_id = ? WHERE id IN (?, ?)`).bind(home, f.users.owner.id, f.ids.adminTarget),
    d1.prepare(`UPDATE teacher_applications SET school_id = ? WHERE id = ?`).bind(home, f.ids.appId),
    d1.prepare(`UPDATE teacher_invites SET school_id = ? WHERE id = ?`).bind(home, f.ids.inviteId),
    insAdmin(admins.same, home),
    insAdmin(admins.other, away),
    insAdmin(admins.none, null),
    ...Object.values(admins).map((id) =>
      d1.prepare(`INSERT INTO user_consents (user_id, version, accepted_at) VALUES (?, ?, ?)`).bind(id, POLICY.TERMS_VERSION, t),
    ),
  ]);
  f.ids.schoolId = home;
  return { same: { id: admins.same }, other: { id: admins.other }, none: { id: admins.none } };
}

describe('school admin matrix', () => {
  const adminRows = ROUTES.filter((r) => r.path.startsWith('/api/v1/admin/'));

  it('every /admin route has school-admin expectations (and no stale ones)', () => {
    const declared = adminRows.map((r) => `${r.method} ${r.path}`).sort();
    expect(Object.keys(SCHOOL_ADMIN_EXPECT).sort()).toEqual(declared);
  });

  const cells = adminRows.flatMap((row) => SCHOOL_ADMINS.map((p) => [row, p] as const));
  it.each(
    cells.map(
      ([row, p]) => [`${row.method} ${row.path}`, p, SCHOOL_ADMIN_EXPECT[`${row.method} ${row.path}`]?.[p] ?? 'allow', row] as const,
    ),
  )('%s as %s-school admin → %s', async (_name, persona, expected, row) => {
    const f = await fixture();
    const admins = await schoolAdminFixture(f);
    const res = await call(row.method, resolvePath(row, f), {
      headers: { ...(row.headers?.() ?? {}), Authorization: `Bearer ${await accessToken(admins[persona])}` },
      browser: false,
      env: testEnv(),
      ...(row.body ? { body: await row.body(f) } : {}),
    });
    if (expected === 'allow') {
      expect(res.status, await res.clone().text()).toBeGreaterThanOrEqual(200);
      expect(res.status, await res.clone().text()).toBeLessThan(300);
    } else {
      expect(res.status, await res.clone().text()).toBe(expected);
    }
  });
});

/**
 * M5-B04: who may answer / read a group activity and its image answers (T-QST-09, S-LIVE-07/08, SDD §13.3).
 * The route rows above cover course roles; these cells cover the group snapshot and file ownership.
 */
describe('group and image answer matrix (M5-B04)', () => {
  type Who = 'sender' | 'teammate' | 'otherGroup' | 'ungrouped' | 'ta' | 'owner' | 'outsider';
  const PNG = new Uint8Array([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a, 0, 0, 0, 0x0d, 0x49, 0x48, 0x44, 0x52]);

  async function groupFixture() {
    const { liveCourse, createQuestion, playQuestion, uploadFile } = await import('../helpers/live');
    const { addMember, bearer: b, createUser } = await import('../helpers/fixtures');
    const lc = await liveCourse(4);
    const [sender, teammate, otherGroup, ungrouped] = lc.students.map((u) => ({ id: u.id })) as [
      { id: string },
      { id: string },
      { id: string },
      { id: string },
    ];
    const ta = await createUser();
    await addMember(lc.cid, ta, 'ta');
    const outsider = await createUser();
    await call('POST', `/courses/${lc.cid}/groups`, { body: { user_ids: [sender.id, teammate.id] }, headers: lc.staffHeaders });
    await call('POST', `/courses/${lc.cid}/groups`, { body: { user_ids: [otherGroup.id] }, headers: lc.staffHeaders });
    const q = await createQuestion(lc, { answer_mode: 'group' }, { type: 'image', prompt: 'photo', options: [] });
    await playQuestion(lc, q);
    const img = await uploadFile(lc, sender, 'answer_image', PNG, 'image/png', 'a.png');
    const who: Record<Who, { id: string }> = { sender, teammate, otherGroup, ungrouped, ta, owner: lc.teacher, outsider };
    return { lc, q, img, who, uploadFile, h: async (w: Who) => b(who[w]) };
  }

  it('answering a group activity: snapshot members only, own image only', async () => {
    const f = await groupFixture();
    const post = async (w: Who, fileId: string) =>
      call('POST', `/activities/${f.q.id}/responses`, {
        body: { item_id: f.q.items[0]?.id, answer: { file_id: fileId } },
        headers: { ...(await f.h(w)), 'Idempotency-Key': crypto.randomUUID() },
      });
    // Everyone tries the sender's image (sender last): only the sender may use it (imageNotUsable / no group / role).
    const expected: Record<Who, number> = {
      teammate: 400,
      otherGroup: 400,
      ungrouped: 409,
      ta: 403,
      owner: 403,
      outsider: 404,
      sender: 200,
    };
    for (const w of Object.keys(expected) as Who[]) expect((await post(w, f.img)).status, w).toBe(expected[w]);
    // Then the teammate is refused because the group already answered.
    const own = await f.uploadFile(f.lc, f.who.teammate, 'answer_image', PNG, 'image/png', 'b.png');
    expect((await post('teammate', own)).status).toBe(409);
  });

  it('reading the group answer and its image', async () => {
    const f = await groupFixture();
    await call('POST', `/activities/${f.q.id}/responses`, {
      body: { item_id: f.q.items[0]?.id, answer: { file_id: f.img } },
      headers: { ...(await f.h('sender')), 'Idempotency-Key': crypto.randomUUID() },
    });
    const sees: Record<Who, number | 'none'> = {
      sender: 1,
      teammate: 1,
      otherGroup: 0,
      ungrouped: 0,
      ta: 'none',
      owner: 'none',
      outsider: 'none',
    };
    for (const w of Object.keys(sees) as Who[]) {
      const res = await call('GET', `/activities/${f.q.id}/my-response`, { headers: await f.h(w) });
      if (sees[w] === 'none') {
        expect(res.status, w).toBe(w === 'outsider' ? 404 : 403);
        continue;
      }
      const body = await res.json<{ results: { answer: { file_url?: string } }[] }>();
      expect(body.results.length, w).toBe(sees[w]);
      if (body.results[0]?.answer.file_url)
        expect((await call('GET', body.results[0].answer.file_url.replace('/api/v1', ''))).status, w).toBe(200);
    }
    // Direct download tokens for an answer image: owner and staff only (SDD §13.3).
    const direct: Record<Who, number> = { sender: 200, teammate: 404, otherGroup: 404, ungrouped: 404, ta: 200, owner: 200, outsider: 404 };
    for (const w of Object.keys(direct) as Who[])
      expect((await call('POST', `/uploads/${f.img}/download-url`, { headers: await f.h(w) })).status, w).toBe(direct[w]);
  });
});
