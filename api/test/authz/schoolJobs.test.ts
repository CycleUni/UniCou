/**
 * AUTH_BACKEND=uniauth (docs/04-admin.md §2): every /admin/* row × the three jobs of a school's administrator, for the fixture
 * course's school, and the owner of another school. The course owner, the user-edit target and the teacher application belong
 * to the first school; :schoolId points at it.
 */
import { describe, expect, it } from 'vitest';
import { call } from '../helpers/app';
import { accessToken, createUser } from '../helpers/fixtures';
import { JOBS, linkedSchool, staffDirectory, type Job } from '../helpers/staff';
import { d1 } from '../pg';
import { ROUTES, fixture, resolvePath, type Expect, type Fixture } from './matrix';

type Need = 'view' | 'sources' | 'import' | 'teaching' | 'audit' | 'platform' | 'any';

/** docs/04-admin.md §2. */
const NEEDS: Record<string, Need> = {
  'GET me': 'any',
  'GET overview': 'view',
  'GET stats/active-users': 'view',
  'GET stats/timeseries': 'view',
  'GET stats/engagement': 'view',
  'GET stats/retention': 'view',
  'GET stats/alerts': 'view',
  'GET stats/alerts/export': 'teaching',
  'GET users': 'teaching',
  'GET users/:uid': 'teaching',
  'PATCH users/:uid': 'teaching',
  'GET courses': 'view',
  'GET courses/:cid': 'view',
  'PATCH courses/:cid': 'teaching',
  'POST courses/:cid/teacher': 'teaching',
  'GET reports': 'platform',
  'GET reports/:rid': 'platform',
  'POST reports/:rid/resolve': 'platform',
  'DELETE reports/:rid/share': 'platform',
  'GET audit': 'audit',
  'GET site-notice': 'platform',
  'PUT site-notice': 'platform',
  'DELETE site-notice': 'platform',
  'GET trust-pack': 'view',
  'GET teacher-applications': 'teaching',
  'GET teacher-applications/:appId': 'teaching',
  'POST teacher-applications/:appId/approve': 'teaching',
  'POST teacher-applications/:appId/reject': 'teaching',
  'GET schools': 'view',
  'POST schools': 'platform',
  'PATCH schools/:schoolId': 'platform',
  'POST schools/registry-sync': 'platform',
  'PUT schools/:schoolId/uniauth': 'platform',
  'PUT schools/:schoolId/teacher-rules': 'teaching',
  'GET schools/:schoolId/teacher-invites': 'teaching',
  'POST schools/:schoolId/teacher-invites': 'teaching',
  'DELETE schools/:schoolId/teacher-invites/:inviteId': 'teaching',
  'DELETE schools/:schoolId': 'platform',
  'GET schools/:schoolId/sso': 'sources',
  'PUT schools/:schoolId/sso': 'platform',
  'DELETE schools/:schoolId/sso': 'platform',
  'POST sso/discover': 'platform',
  'GET schools/:schoolId/roster-syncs': 'import',
  'PUT schools/:schoolId/roster-source': 'sources',
  'GET schools/:schoolId/roster-source': 'sources',
  'POST schools/:schoolId/roster-source/run': 'import',
  'GET schools/:schoolId/imports': 'import',
  'POST schools/:schoolId/imports': 'import',
  'GET schools/:schoolId/imports/:runId': 'import',
  'GET schools/:schoolId/imports/:runId/courses/:code': 'import',
  'PUT schools/:schoolId/imports/:runId/rows': 'import',
  'POST schools/:schoolId/imports/:runId/check': 'import',
  'POST schools/:schoolId/imports/:runId/apply': 'import',
  'POST schools/:schoolId/imports/:runId/cancel': 'import',
  'GET schools/:schoolId/imports/:runId/problems': 'import',
  'GET schools/:schoolId/terms': 'import',
  'POST schools/:schoolId/terms': 'import',
  'PUT schools/:schoolId/terms/:code': 'import',
  'GET schools/:schoolId/periods': 'view',
  'PUT schools/:schoolId/periods': 'teaching',
  'DELETE schools/:schoolId/periods': 'teaching',
  'GET settings/periods': 'platform',
  'PUT settings/periods': 'platform',
  'DELETE settings/periods': 'platform',
};

/** What a permitted request answers where it is not a 2xx: nothing is set up, or the course still has its teacher. */
const PERMITTED: Record<string, Expect> = {
  'GET schools/:schoolId/sso': 404,
  'GET schools/:schoolId/roster-source': 404,
  'POST schools/:schoolId/roster-source/run': 404,
  'GET schools/:schoolId/imports/:runId': 404,
  'GET schools/:schoolId/imports/:runId/courses/:code': 404,
  'PUT schools/:schoolId/imports/:runId/rows': 404,
  'POST schools/:schoolId/imports/:runId/check': 404,
  'POST schools/:schoolId/imports/:runId/apply': 404,
  'POST schools/:schoolId/imports/:runId/cancel': 404,
  // Without ?part= it gets past authorisation and is refused by validation.
  'GET schools/:schoolId/imports/:runId/problems': 400,
  'PUT schools/:schoolId/terms/:code': 404,
  'POST courses/:cid/teacher': 409,
  // The fixture's link is another school's: in this one there is no such link.
  'DELETE schools/:schoolId/teacher-invites/:inviteId': 404,
};

const rows = ROUTES.filter((r) => r.path.startsWith('/api/v1/admin/'));
const keyOf = (r: { method: string; path: string }) => `${r.method} ${r.path.slice('/api/v1/admin/'.length)}`;
const has = (job: Job, need: Need) => need === 'any' || (need !== 'platform' && JOBS[job].some((p) => p.endsWith(`.${need}`)));

function expected(route: string, job: Job, elsewhere: boolean): Expect {
  const need = NEEDS[route] ?? 'platform';
  if (!has(job, need)) return 403;
  if (need === 'any') return 'allow';
  if (elsewhere) {
    // Another school in the path is refused; another school's user, course or application is not there at all.
    if (route.includes(':schoolId')) return 403;
    if (/:(uid|cid|appId)/.test(route)) return 404;
  }
  return PERMITTED[route] ?? 'allow';
}

async function world(f: Fixture, job: Job, elsewhere: boolean) {
  const home = await linkedSchool();
  const away = await linkedSchool();
  await d1.batch([
    d1.prepare(`UPDATE users SET school_id = ? WHERE id IN (?, ?)`).bind(home, f.users.owner.id, f.ids.adminTarget),
    d1.prepare(`UPDATE teacher_applications SET school_id = ? WHERE id = ?`).bind(home, f.ids.appId),
  ]);
  f.ids.schoolId = home;
  // The account's own role says nothing about what it administers.
  const who = await createUser({ role: 'teacher' });
  const staff = staffDirectory();
  staff.grant(who, elsewhere ? away : home, job);
  return { who, staff };
}

it('every /admin row has its need (and no stale ones)', () => {
  expect(Object.keys(NEEDS).sort()).toEqual(rows.map(keyOf).sort());
});

const PERSONAS = [
  ['school_owner', false],
  ['school_it', false],
  ['school_academic', false],
  ['school_owner', true],
] as const;

describe('school jobs matrix (uniauth)', () => {
  const cells = rows.flatMap((row) =>
    PERSONAS.map(
      ([job, elsewhere]) =>
        [keyOf(row), elsewhere ? `${job} of another school` : job, expected(keyOf(row), job, elsewhere), row, job, elsewhere] as const,
    ),
  );
  it.each(cells)('%s as %s → %s', async (_route, _persona, want, row, job, elsewhere) => {
    const f = await fixture();
    const { who, staff } = await world(f, job, elsewhere);
    const res = await call(row.method, resolvePath(row, f), {
      headers: { ...(row.headers?.() ?? {}), Authorization: `Bearer ${await accessToken(who)}` },
      browser: false,
      env: staff.env,
      ...(row.body ? { body: await row.body(f) } : {}),
    });
    if (want === 'allow') {
      expect(res.status, await res.clone().text()).toBeGreaterThanOrEqual(200);
      expect(res.status, await res.clone().text()).toBeLessThan(300);
    } else {
      expect(res.status, await res.clone().text()).toBe(want);
    }
  });
});
