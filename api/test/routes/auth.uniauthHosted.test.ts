/**
 * Sign-in on UniAuth's hosted page (docs/06-standing-mirror.md §13): GET /auth/uniauth/start and /callback with a fake UNICOU_AUTH
 * whose codes are single-use, like UniAuth's. AUTH_BACKEND=uniauth, UA_STANDING=mirror.
 */
import { env } from 'cloudflare:workers';
import { afterEach, describe, expect, it, vi } from 'vitest';
import type { UniAuthExchange, UniAuthRpc, UniAuthStandingResult, UniAuthUser } from '../../src/lib/uniauth';
import { applyStanding } from '../../src/services/accounts/standing';
import { CALLBACK_PATH, HOSTED_COOKIE, loginFor, safeNext } from '../../src/services/accounts/uniauthHosted';
import { API, call, cookieValue, setCookies, testEnv } from '../helpers/app';
import { createUser } from '../helpers/fixtures';

afterEach(() => vi.restoreAllMocks());

const au = (id: string, over: Partial<UniAuthUser> = {}): UniAuthUser => ({
  id,
  email: `${id}@example.com`,
  emailVerified: true,
  username: null,
  displayName: 'Hosted Person',
  givenName: null,
  familyName: null,
  avatarUrl: null,
  locale: 'en',
  tokenVersion: 0,
  profileVersion: 1,
  hasPassword: false,
  passkeyRequired: true,
  ...over,
});
const snap = (userId: string, over: Partial<UniAuthStandingResult> = {}): UniAuthStandingResult => ({
  userId,
  version: 1,
  readAt: Date.now(),
  status: 'ok',
  tokenVersion: 0,
  restriction: null,
  staff: { roles: [], permissions: {}, dormant: false },
  terms: {
    accepted: { cycleuni: '1', unicou: '1' },
    current: { cycleuni: { version: '1', publishedAt: 100 }, unicou: { version: '1', publishedAt: 100 } },
  },
  ...over,
});
const adminStaff = (): UniAuthStandingResult['staff'] => ({
  roles: [{ role: 'unicou_admin', scopeType: 'global', scopeValue: '' }],
  permissions: { 'unicou.admin': { global: true, regions: [], schools: [] } },
  dormant: false,
});

type Answer = (input: { code: string; codeVerifier: string; redirectUri: string }, nonce: string) => unknown;

/**
 * A UNICOU_AUTH whose codes work once (UniAuth's do) and whose answer echoes the nonce the browser sent, as UniAuth does. `calls`
 * records every RPC so a test can say "exactly one" or "none".
 */
function fakeAuth(answer: Answer) {
  const calls: { method: string; input: unknown }[] = [];
  const used = new Set<string>();
  const nonces = new Map<string, string>();
  const rpc = {
    exchangeCode: (input: { code: string; codeVerifier: string; redirectUri: string }) => {
      calls.push({ method: 'exchangeCode', input });
      if (used.has(input.code)) return Promise.resolve({ ok: false, code: 'auth.errInvalidCode' });
      used.add(input.code);
      return Promise.resolve(answer(input, nonces.get(input.code) ?? ''));
    },
  } as unknown as UniAuthRpc;
  return {
    calls,
    rpc,
    /** The nonce UniAuth would have stored for [code] (taken from the /authorize URL). */
    issue: (code: string, nonce: string) => nonces.set(code, nonce),
    env: (over: Record<string, string> = {}) => testEnv({ AUTH_BACKEND: 'uniauth', UA_STANDING: 'mirror', UNICOU_AUTH: rpc, ...over }),
  };
}
const exchange = (userId: string, nonce: string, over: Partial<UniAuthExchange> = {}): { ok: true; data: UniAuthExchange } => ({
  ok: true,
  data: {
    user: au(userId),
    standing: snap(userId),
    consentsRequired: [],
    ctx: { nonce, amr: ['passkey'] },
    ...over,
  },
});

async function start(e: ReturnType<typeof testEnv>, query = '') {
  const res = await call('GET', `/auth/uniauth/start${query}`, { env: e, browser: false });
  const loc = new URL(res.headers.get('Location') ?? 'http://no-redirect.invalid/');
  const raw = setCookies(res).get(HOSTED_COOKIE);
  return {
    res,
    loc,
    raw,
    cookie: cookieValue(raw),
    state: loc.searchParams.get('state') ?? '',
    nonce: loc.searchParams.get('nonce') ?? '',
  };
}
const callback = (e: ReturnType<typeof testEnv>, cookie: string, q: Record<string, string>) =>
  call('GET', `/auth/uniauth/callback?${new URLSearchParams(q).toString()}`, {
    env: e,
    browser: false,
    headers: cookie === '' ? {} : { Cookie: `${HOSTED_COOKIE}=${cookie}` },
  });
const where = (res: Response) => res.headers.get('Location');
const families = async (userId: string) =>
  (
    await env.UNICOU_DB.prepare('SELECT COUNT(DISTINCT family_id) AS n FROM refresh_tokens WHERE user_id = ?')
      .bind(userId)
      .first<{ n: number }>()
  )?.n;
const userRows = async (id: string) =>
  (await env.UNICOU_DB.prepare('SELECT COUNT(*) AS n FROM users WHERE id = ?').bind(id).first<{ n: number }>())?.n;
const FAILED = '?sso_error=auth.errUniauthSignInFailed';

/** start, then the callback for a code UniAuth issued for that browser. */
async function signIn(f: ReturnType<typeof fakeAuth>, query = '?next=/admin/&require=passkey', code = 'code-1') {
  const e = f.env();
  const s = await start(e, query);
  f.issue(code, s.nonce);
  const res = await callback(e, s.cookie, { code, state: s.state });
  return { e, s, res };
}

describe('safeNext / loginFor', () => {
  it.each([
    ['/admin/', '/admin/'],
    ['/books/1?x=2#h', '/books/1?x=2#h'],
    ['//evil.example', '/'],
    ['https://evil.example/', '/'],
    ['/\\evil.example', '/'],
    ['/a\\b', '/'],
    ['/a\nb', '/'],
    ['', '/'],
    ['javascript:alert(1)', '/'],
    ['/' + 'a'.repeat(600), '/'],
    [undefined, '/'],
  ])('safeNext %j -> %j', (raw, want) => {
    expect(safeNext(raw)).toBe(want);
  });

  it('failures go back to the admin console login when the sign-in started there', () => {
    expect(loginFor('/admin/')).toBe('/admin/login/');
    expect(loginFor('/admin/users/?q=1')).toBe('/admin/login/');
    expect(loginFor('/administrator')).toBe('/login');
    expect(loginFor('/')).toBe('/login');
    expect(loginFor(null)).toBe('/login');
  });
});

describe('GET /auth/uniauth/start', () => {
  it('redirects to the hosted page with PKCE, a nonce and require=passkey, and keeps the secrets only in a signed HttpOnly cookie; no RPC', async () => {
    const f = fakeAuth(() => ({ ok: false, code: 'x' }));
    const { res, loc, raw } = await start(f.env(), '?next=/admin/&require=passkey');
    expect(res.status).toBe(302);
    expect(`${loc.origin}${loc.pathname}`).toBe('https://cycleuni.com/account/authorize');
    expect(loc.searchParams.get('client_id')).toBe('unicou');
    expect(loc.searchParams.get('redirect_uri')).toBe(`${API}${CALLBACK_PATH}`);
    expect(loc.searchParams.get('code_challenge_method')).toBe('S256');
    expect(loc.searchParams.get('code_challenge')).toMatch(/^[A-Za-z0-9_-]{43}$/);
    expect(loc.searchParams.get('state')).toBeTruthy();
    expect(loc.searchParams.get('nonce')).toBeTruthy();
    expect(loc.searchParams.get('require')).toBe('passkey');
    expect(loc.toString()).not.toContain('verifier');
    expect(raw).toMatch(/HttpOnly/i);
    expect(raw).toMatch(/Secure/i);
    expect(raw).toMatch(/SameSite=Lax/i);
    expect(raw).toMatch(/Path=\//);
    expect(raw).not.toMatch(/Domain=/i);
    expect(raw).toMatch(/Max-Age=600/);
    expect(res.headers.get('Cache-Control')).toBe('no-store');
    expect(f.calls).toHaveLength(0);
  });

  it('require is sent only when asked for (and only the value "passkey")', async () => {
    const f = fakeAuth(() => ({ ok: false, code: 'x' }));
    expect((await start(f.env())).loc.searchParams.has('require')).toBe(false);
    expect((await start(f.env(), '?require=other')).loc.searchParams.has('require')).toBe(false);
  });

  it('UNIAUTH_AUTHORIZE_URL overrides the page; a non-https one is refused', async () => {
    const f = fakeAuth(() => ({ ok: false, code: 'x' }));
    expect((await start(f.env({ UNIAUTH_AUTHORIZE_URL: 'https://staging.cycleuni.test/account/authorize' }))).loc.host).toBe(
      'staging.cycleuni.test',
    );
    const bad = await start(f.env({ UNIAUTH_AUTHORIZE_URL: 'http://evil.example/authorize' }));
    expect(bad.res.status).toBe(503);
    expect(bad.raw).toBeUndefined();
  });

  it('is not there without AUTH_BACKEND=uniauth', async () => {
    const e = testEnv({ AUTH_BACKEND: 'local' });
    expect((await call('GET', '/auth/uniauth/start', { env: e, browser: false })).status).toBe(404);
    expect((await call('GET', '/auth/uniauth/callback?code=x&state=y', { env: e, browser: false })).status).toBe(404);
  });
});

describe('GET /auth/uniauth/callback', () => {
  it('signs in: ONE exchangeCode with the verifier, the mirror written, web session cookies set, the state cookie cleared, redirect to next', async () => {
    const id = 'hosted-admin-1';
    const f = fakeAuth((_i, nonce) => exchange(id, nonce, { standing: snap(id, { version: 5, staff: adminStaff() }) }));
    const { res } = await signIn(f);
    expect(res.status).toBe(302);
    expect(where(res)).toBe('/admin/');
    expect(f.calls).toHaveLength(1);
    expect(f.calls[0]?.input).toMatchObject({ code: 'code-1', redirectUri: `${API}${CALLBACK_PATH}` });
    expect((f.calls[0]?.input as { codeVerifier: string }).codeVerifier.length).toBeGreaterThanOrEqual(32);
    const cookies = setCookies(res);
    expect(cookies.get('__Host-uc_at')).toMatch(/HttpOnly/i);
    expect(cookies.get('__Secure-uc_rt')).toMatch(/HttpOnly/i);
    expect(cookies.get(HOSTED_COOKIE)).toMatch(/Max-Age=0|Expires=Thu, 01 Jan 1970/i);
    expect(await env.UNICOU_DB.prepare('SELECT ua_version FROM users WHERE id = ?').bind(id).first()).toEqual({ ua_version: 5 });
    expect(await families(id)).toBe(1);
    // The session is a real one and carries the UniAuth role (UA_STANDING=mirror): no further UniAuth call to know it.
    const me = await call('GET', '/me', {
      env: f.env(),
      headers: { Cookie: `__Host-uc_at=${cookieValue(cookies.get('__Host-uc_at'))}` },
    });
    expect(me.status).toBe(200);
    expect(await me.json()).toMatchObject({ id, role: 'admin' });
    expect(f.calls).toHaveLength(1);
  });

  it('an existing local account of the same id is signed in as itself', async () => {
    const u = await createUser({ email: 'existing-hosted@example.com' });
    const f = fakeAuth((_i, nonce) => exchange(u.id, nonce, { user: au(u.id, { email: u.email }) }));
    const { res } = await signIn(f, '?next=/');
    expect(where(res)).toBe('/');
    expect(await families(u.id)).toBe(1);
  });

  it('a replayed callback (same cookie, same code) fails: the code is single-use at UniAuth; no second session', async () => {
    const id = 'hosted-replay';
    const f = fakeAuth((_i, nonce) => exchange(id, nonce));
    const { e, s } = await signIn(f);
    const again = await callback(e, s.cookie, { code: 'code-1', state: s.state });
    expect(where(again)).toBe(`/admin/login/${FAILED}`);
    expect(setCookies(again).has('__Host-uc_at')).toBe(false);
    expect(f.calls).toHaveLength(2); // the cookie is stateless: UniAuth is what refuses
    expect(await families(id)).toBe(1);
  });

  it('no cookie, a wrong state, a forged or edited cookie: refused, UniAuth is not called, nobody is created', async () => {
    const f = fakeAuth((_i, nonce) => exchange('hosted-bad', nonce));
    const e = f.env();
    const s = await start(e, '?next=/admin/');
    const [body = '', mac = ''] = s.cookie.split('.');
    // The same payload with another `next` (the open-redirect an attacker would want), and a payload signed by nobody.
    const edited = JSON.parse(atob(body.replace(/-/g, '+').replace(/_/g, '/'))) as Record<string, unknown>;
    edited.x = 'https://evil.example/';
    const editedBody = btoa(JSON.stringify(edited)).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
    const cases: [string, string, string][] = [
      ['no cookie', '', s.state],
      ['wrong state', s.cookie, 'other'],
      ['empty state', s.cookie, ''],
      ['bad mac', `${body}.${mac.slice(0, -2)}AA`, s.state],
      ['edited next', `${editedBody}.${mac}`, s.state],
      ['no mac', body, s.state],
      ['three parts', `${s.cookie}.x`, s.state],
    ];
    for (const [name, cookie, state] of cases) {
      const res = await callback(e, cookie, { code: 'c', state });
      expect(where(res), name).toMatch(/^\/(admin\/)?login\/?\?sso_error=auth\.errUniauthSignInFailed$/);
      expect(setCookies(res).has('__Host-uc_at'), name).toBe(false);
    }
    expect(f.calls).toHaveLength(0);
    expect(await userRows('hosted-bad')).toBe(0);
  });

  it('an expired cookie (10 minutes) is refused', async () => {
    const f = fakeAuth((_i, nonce) => exchange('hosted-exp', nonce));
    const e = f.env();
    const s = await start(e);
    f.issue('c', s.nonce);
    vi.spyOn(Date, 'now').mockReturnValue(Date.now() + 10 * 60_000 + 1000);
    const res = await callback(e, s.cookie, { code: 'c', state: s.state });
    expect(where(res)).toBe(`/login${FAILED}`);
    expect(f.calls).toHaveLength(0);
  });

  it('a nonce that does not come back as sent: refused, and nothing is created', async () => {
    const f = fakeAuth(() => exchange('hosted-nonce', 'someone-elses'));
    const { res } = await signIn(f);
    expect(where(res)).toBe(`/admin/login/${FAILED}`);
    expect(setCookies(res).has('__Host-uc_at')).toBe(false);
    expect(await userRows('hosted-nonce')).toBe(0);
  });

  it('a result without ctx is refused', async () => {
    const f = fakeAuth(() => ({ ok: true, data: { user: au('hosted-noctx'), standing: snap('hosted-noctx') } }));
    const { res } = await signIn(f);
    expect(where(res)).toBe(`/admin/login/${FAILED}`);
    expect(await userRows('hosted-noctx')).toBe(0);
  });

  it('open redirect: `next` of any other shape lands on "/", and a `next` in the callback URL is ignored', async () => {
    const f = fakeAuth((_i, nonce) => exchange('hosted-open', nonce));
    let n = 0;
    for (const evil of ['//evil.example', 'https://evil.example/', '/\\evil.example', 'javascript:alert(1)']) {
      const { res } = await signIn(f, `?next=${encodeURIComponent(evil)}`, `open-${n++}`);
      expect(where(res), evil).toBe('/');
    }
    const e = f.env();
    const s = await start(e, '?next=/admin/users/');
    f.issue('open-x', s.nonce);
    const res = await callback(e, s.cookie, { code: 'open-x', state: s.state, next: 'https://evil.example/' });
    expect(where(res)).toBe('/admin/users/');
  });

  it('the person denied it at UniAuth (error=…): refused without an exchange', async () => {
    const f = fakeAuth((_i, nonce) => exchange('hosted-den', nonce));
    const e = f.env();
    const s = await start(e, '?next=/admin/');
    f.issue('den-code', s.nonce);
    const res = await callback(e, s.cookie, { error: 'access_denied', code: 'den-code', state: s.state });
    expect(where(res)).toBe(`/admin/login/${FAILED}`);
    expect(f.calls).toHaveLength(0);
  });

  it('a restricted account: auth.errAccountRestricted, and nothing about the restriction is in the URL', async () => {
    const f = fakeAuth(() => ({
      ok: false,
      code: 'auth.errAccountRestricted',
      extra: {
        kind: 'ban',
        reasonCode: 'abuse',
        publicNote: 'secret-note-text',
        expiresAt: 1790000000000,
        appealUrl: 'https://appeal.test/x',
      },
    }));
    const { res } = await signIn(f);
    expect(where(res)).toBe('/admin/login/?sso_error=auth.errAccountRestricted');
    expect(where(res)).not.toMatch(/secret-note|abuse|appeal/);
    expect(setCookies(res).has('__Host-uc_at')).toBe(false);
  });

  it('passkey rules: UniAuth saying a passkey is needed / kept is passed on; a result without a passkey in amr is no entry for require=passkey', async () => {
    for (const code of ['auth.errSecondFactorRequired', 'auth.errStaffPasskeyRequired']) {
      const f = fakeAuth(() => ({ ok: false, code }));
      expect(where((await signIn(f)).res), code).toBe(`/admin/login/?sso_error=${code}`);
    }
    const weak = fakeAuth((_i, nonce) => exchange('hosted-weak', nonce, { ctx: { nonce, amr: ['pwd'] } }));
    const r = await signIn(weak);
    expect(where(r.res)).toBe('/admin/login/?sso_error=auth.errSecondFactorRequired');
    expect(await userRows('hosted-weak')).toBe(0);
    expect(setCookies(r.res).has('__Host-uc_at')).toBe(false);
    // Without require=passkey the same answer signs in (it is the caller's choice; UniAuth still holds the account's own rule).
    const open = fakeAuth((_i, nonce) => exchange('hosted-weak-2', nonce, { ctx: { nonce, amr: ['pwd'] } }));
    expect(where((await signIn(open, '?next=/')).res)).toBe('/');
  });

  it('a mirror that already holds a lock refuses, whatever older snapshot UniAuth answers with', async () => {
    const u = await createUser({ email: 'locked-hosted@example.com' });
    await applyStanding(
      env,
      snap(u.id, {
        version: 9,
        status: 'locked',
        tokenVersion: 1,
        restriction: { kind: 'ban', reasonCode: 'abuse', publicNote: null, expiresAt: null, appealUrl: null },
      }),
      'rpc',
    );
    const f = fakeAuth((_i, nonce) => exchange(u.id, nonce, { user: au(u.id, { email: u.email }), standing: snap(u.id, { version: 3 }) }));
    const { res } = await signIn(f);
    expect(where(res)).toBe('/admin/login/?sso_error=auth.errAccountRestricted');
    expect(await families(u.id)).toBe(0);
    expect(setCookies(res).has('__Host-uc_at')).toBe(false);
  });

  it('a person banned here is refused after UniAuth accepted them', async () => {
    const u = await createUser({ email: 'banned-hosted@example.com', banned: true });
    const f = fakeAuth((_i, nonce) => exchange(u.id, nonce, { user: au(u.id, { email: u.email }) }));
    const { res } = await signIn(f);
    expect(where(res)).toBe('/admin/login/?sso_error=auth.errAccountDisabled');
    expect(await families(u.id)).toBe(0);
  });

  it('anything UniAuth or the mirror says that is not on the short list shows as the generic failure', async () => {
    const odd = fakeAuth(() => ({ ok: false, code: 'something.errNew', extra: { x: 1 } }));
    expect(where((await signIn(odd)).res)).toBe(`/admin/login/${FAILED}`);
    const boom = fakeAuth(() => {
      throw new Error('binding down');
    });
    vi.spyOn(console, 'error').mockImplementation(() => undefined);
    expect(where((await signIn(boom)).res)).toBe(`/admin/login/${FAILED}`);
    // A local row that has this address under another id cannot be mirrored: generic, not common.errConflict.
    const other = await createUser({ email: 'taken-hosted@example.com' });
    const clash = fakeAuth((_i, nonce) => exchange('hosted-clash', nonce, { user: au('hosted-clash', { email: other.email }) }));
    expect(where((await signIn(clash)).res)).toBe(`/admin/login/${FAILED}`);
  });
});
