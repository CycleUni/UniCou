/**
 * docs/04-admin.md §4.3: every write under /admin asks for a recent sign-in. The routes come from the app itself, so a new
 * one has to ask too, or be put in EXCEPTIONS with its reason.
 */
import { describe, expect, it } from 'vitest';
import { app } from '../../src/app';
import { uuidv7 } from '../../src/lib/ids';
import { nowSeconds } from '../../src/lib/time';
import type { UniAuthRpc } from '../../src/lib/uniauth';
import { call, errCode, testEnv } from '../helpers/app';
import { bearer, createSchool, createUser } from '../helpers/fixtures';

const EXCEPTIONS: readonly string[] = [
  // Marking a report as handled changes no content and no account.
  'POST /admin/reports/:rid/resolve',
  // Reads a sign-in provider's public settings for the form and stores nothing; saving them (PUT …/sso) asks.
  'POST /admin/sso/discover',
];

const WRITES = new Set(['POST', 'PUT', 'PATCH', 'DELETE']);
const writes = [
  ...new Set(
    app.routes
      .filter((r) => WRITES.has(r.method) && r.path.startsWith('/api/v1/admin/'))
      .map((r) => `${r.method} ${r.path.slice('/api/v1'.length)}`),
  ),
].sort();

/** Some routes work only with shared accounts and some only without: they say so (OTHER_SITE) before looking at the sign-in. */
const envs = {
  local: () => testEnv({ AUTH_BACKEND: 'local' }),
  uniauth: () => testEnv({ AUTH_BACKEND: 'uniauth', UNICOU_AUTH: {} as unknown as UniAuthRpc }),
};

/** What an administrator of everything gets who signed in an hour ago. */
async function answers(route: string): Promise<string[]> {
  const [method = '', path = ''] = route.split(' ');
  const admin = await createUser({ role: 'admin', adminScope: 'super' });
  const headers = await bearer(admin, { authTime: nowSeconds() - 3600 });
  const school = await createSchool();
  // A term's code is shorter than an id, and one that cannot be a code is not found before the sign-in is looked at.
  const url = path.replace(/:(\w+)/g, (_, name: string) => (name === 'schoolId' ? school : name === 'code' ? '1151' : uuidv7()));
  const got: string[] = [];
  for (const env of Object.values(envs)) {
    const res = await call(method, url, { headers, env: env(), body: {} });
    got.push(res.status < 400 ? String(res.status) : `${res.status} ${await errCode(res)}`);
  }
  return got;
}

const REFUSED = '401 auth.errRecentSignInRequired';
const OTHER_SITE: readonly string[] = ['404 common.errNotFound', '409 auth.errManagedByAccountCenter'];

describe('writes under /admin with an old sign-in', () => {
  it('finds the routes, and the exceptions are among them', () => {
    expect(writes.length).toBeGreaterThan(20);
    expect(EXCEPTIONS.filter((e) => !writes.includes(e))).toEqual([]);
  });

  it.each(writes.filter((r) => !EXCEPTIONS.includes(r)))('%s is refused', async (route) => {
    const got = await answers(route);
    expect(got).toContain(REFUSED);
    expect(got.filter((a) => a !== REFUSED && !OTHER_SITE.includes(a))).toEqual([]);
  });

  it.each(EXCEPTIONS)('%s does not ask, so it belongs in the list', async (route) => {
    expect(await answers(route)).not.toContain(REFUSED);
  });
});
