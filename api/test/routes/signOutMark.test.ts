/**
 * After a web sign-out the browser is still signed in at CycleUni, so the next sign-in must not be answered by that session
 * (SDD §6.2): the browser keeps a mark, and a code from a CycleUni sign-in made before it opens nothing.
 */
import { describe, expect, it } from 'vitest';
import { signJwt } from '../../src/lib/jwt';
import { signedOutAt } from '../../src/lib/signedOut';
import type { UniAuthRpc } from '../../src/lib/uniauth';
import { call, cookieValue, errCode, setCookies, testEnv } from '../helpers/app';
import { bearer, createUser, type TestUser } from '../helpers/fixtures';

const MARK = 'uc_signed_out';
const ok = <T>(data: T) => Promise.resolve({ ok: true as const, data });

const uaUser = (u: TestUser) => ({
  id: u.id,
  email: u.email,
  emailVerified: true,
  username: null,
  displayName: 'Ua Person',
  givenName: null,
  familyName: null,
  avatarUrl: null,
  locale: 'en',
  tokenVersion: 0,
  profileVersion: 1,
  hasPassword: true,
  passkeyRequired: false,
});

const withAuth = (rpc: Record<string, unknown>) => testEnv({ AUTH_BACKEND: 'uniauth', UNICOU_AUTH: rpc as unknown as UniAuthRpc });

/** UniAuth at a refresh: the account still stands. */
const stands = (u: TestUser) =>
  withAuth({ checkSession: () => ok({ status: 'ok', tokenVersion: 0, consentsOutdated: false, user: uaUser(u) }) });

/** One browser at unicou.app: keeps the cookies it is given. */
class Browser {
  private readonly jar = new Map<string, string>();

  async send(method: string, path: string, e = testEnv(), body?: unknown): Promise<Response> {
    const Cookie = [...this.jar].map(([k, v]) => `${k}=${v}`).join('; ');
    const res = await call(method, path, { env: e, headers: Cookie === '' ? {} : { Cookie }, ...(body === undefined ? {} : { body }) });
    for (const [name, line] of setCookies(res)) {
      if (/Max-Age=0(;|$)/.test(line)) this.jar.delete(name);
      else this.jar.set(name, cookieValue(line));
    }
    return res;
  }

  /** Back from CycleUni with a code; [authTime]: when the person signed in there. */
  exchange(user: TestUser, authTime: number): Promise<Response> {
    const exchangeCode = () => ok({ user: uaUser(user), consentsRequired: [], ctx: { authTime, amr: ['pwd'] } });
    return this.send('POST', '/auth/uniauth/exchange', withAuth({ exchangeCode }), {
      code: 'one-time-code',
      code_verifier: 'v'.repeat(43),
      redirect_uri: 'http://localhost:8787/auth/callback',
      client: 'web',
    });
  }

  cookie = (name: string): string | undefined => this.jar.get(name);
  drop = (name: string): boolean => this.jar.delete(name);
}

describe('the next sign-in after a web sign-out', () => {
  it('is not answered by the CycleUni session of the person who signed out', async () => {
    const b = new Browser();
    const first = await createUser();
    const signedInThere = Date.now() - 60_000;
    expect((await b.exchange(first, signedInThere)).status).toBe(200);
    expect((await b.send('POST', '/auth/logout')).status).toBe(204);

    // The next person at this computer: CycleUni still answers for the first one, also in a new tab or by another way there.
    for (let i = 0; i < 2; i++) {
      const res = await b.exchange(first, signedInThere);
      expect(res.status).toBe(400);
      expect(await errCode(res)).toBe('auth.errSignInCodeInvalid');
    }
    expect((await b.send('GET', '/me')).status).toBe(401);

    // Their own sign-in, made after the sign-out, is as any other, and the browser forgets the mark.
    const next = await createUser();
    expect((await b.exchange(next, Date.now() + 1)).status).toBe(200);
    expect(b.cookie(MARK)).toBeUndefined();
    expect(await (await b.send('GET', '/me')).json()).toMatchObject({ id: next.id });
  });

  it('the mark is a time and nothing else, readable by the App, for as long as a CycleUni sign-in can live', async () => {
    const b = new Browser();
    await b.exchange(await createUser(), Date.now());
    const before = Date.now();
    const line = setCookies(await b.send('POST', '/auth/logout')).get(MARK) ?? '';
    expect(Number(cookieValue(line))).toBeGreaterThanOrEqual(before);
    expect(line).toMatch(/^uc_signed_out=\d+; Max-Age=2592000; Path=\/; Secure; SameSite=Lax$/);
  });

  it('a session that ended already is marked too: the person did sign out', async () => {
    const b = new Browser();
    const u = await createUser();
    await b.exchange(u, Date.now() - 1000);
    b.drop('__Host-uc_at'); // the access cookie went after its 15 minutes
    expect((await b.send('POST', '/auth/logout')).status).toBe(401);
    expect(b.cookie(MARK)).toBeDefined();
    // The App refreshes and sends it again.
    expect((await b.send('POST', '/auth/refresh', stands(u))).status).toBe(200);
    expect((await b.send('POST', '/auth/logout')).status).toBe(204);
    expect(await errCode(await b.exchange(u, Date.now() - 1000))).toBe('auth.errSignInCodeInvalid');
  });

  it('"sign out everywhere" holds for this browser and for the one left signed in elsewhere', async () => {
    const [here, lab] = [new Browser(), new Browser()];
    const u = await createUser();
    const at = Date.now() - 1000;
    await here.exchange(u, at);
    await lab.exchange(u, at);
    expect((await here.send('POST', '/auth/logout-all')).status).toBe(204);
    expect(await errCode(await here.exchange(u, at))).toBe('auth.errSignInCodeInvalid');

    expect(await errCode(await lab.send('POST', '/auth/refresh', stands(u)))).toBe('auth.errSessionRevoked');
    expect(await errCode(await lab.exchange(u, at))).toBe('auth.errSignInCodeInvalid');
  });
});

describe('without a sign-out, nothing changes', () => {
  it('the CycleUni session of long ago still signs in at once: a first visit, or a session that ran out', async () => {
    const b = new Browser();
    const u = await createUser();
    const longAgo = Date.now() - 20 * 24 * 3_600_000;
    expect((await b.exchange(u, longAgo)).status).toBe(200);
    // Time ran out: the browser dropped the cookies, and a refresh token past its end is refused as expired, not as ended.
    for (const name of ['__Host-uc_at', '__Secure-uc_rt', 'uc_session', 'uc_access']) b.drop(name);
    await b.send('POST', '/auth/refresh', stands(u), {});
    expect(b.cookie(MARK)).toBeUndefined();
    expect((await b.exchange(u, longAgo)).status).toBe(200);
  });

  it('an expired refresh token leaves no mark', async () => {
    const u = await createUser();
    const past = Math.floor(Date.now() / 1000) - 60;
    const token = await signJwt(testEnv().SECRET_KEY, 'refresh', u.id, { fam: 'f', ck: 'web', fst: 1, at: 1 }, { exp: past });
    const res = await call('POST', '/auth/refresh', { headers: { Cookie: `__Secure-uc_rt=${token}` } });
    expect(await errCode(res)).toBe('auth.errSessionExpired');
    expect(setCookies(res).has(MARK)).toBe(false);
  });

  it('an app signing out marks no browser', async () => {
    const res = await call('POST', '/auth/logout', { headers: await bearer(await createUser()), browser: false });
    expect(res.status).toBe(204);
    expect(setCookies(res).has(MARK)).toBe(false);
  });
});

describe('signedOutAt', () => {
  it.each([
    [undefined, undefined],
    ['a=1', undefined],
    ['uc_signed_out=', undefined],
    ['uc_signed_out=soon', undefined],
    ['uc_signed_out=1001', undefined], // still to come: it would refuse every sign-in
    ['a=1; uc_signed_out=900', 900],
    ['uc_signed_out=5; uc_signed_out=900; uc_signed_out=1001', 900],
  ])('%j → %j', (header, at) => {
    expect(signedOutAt(header, 1000)).toBe(at);
  });
});
