import { d1 } from '../pg';
/** SDD §22.20: sign in with the school's account (OAuth 2.0 / OpenID Connect, authorization code + PKCE). */
import { afterEach, describe, expect, it } from 'vitest';
import { setQueryProbe } from '../../src/db';
import { sha256B64Url } from '../../src/lib/crypto';
import { _resetGoogleKeyCache } from '../../src/services/accounts/google';
import { API, call, cookieValue, errCode, setCookies } from '../helpers/app';
import { bearer, createSchool, createUser } from '../helpers/fixtures';
import { signIdToken, testJwks } from '../helpers/idTokens';
import { mockOutbound, type Recorded } from '../helpers/outbound';

const IDP = 'https://sso.example.edu';
const ISSUER = `${IDP}/oidc`;
const CLIENT = 'unicou-client';

let restore: (() => void) | null = null;
afterEach(() => {
  restore?.();
  restore = null;
  _resetGoogleKeyCache();
});

async function schoolWithSso(overrides: Record<string, unknown> = {}): Promise<string> {
  const schoolId = await createSchool();
  const admin = await createUser({ role: 'admin' });
  const res = await call('PUT', `/admin/schools/${schoolId}/sso`, {
    headers: await bearer(admin),
    body: {
      enabled: true,
      button_label: '校務系統',
      issuer: ISSUER,
      authorization_endpoint: `${IDP}/authorize`,
      token_endpoint: `${IDP}/token`,
      jwks_uri: `${IDP}/jwks`,
      client_id: CLIENT,
      client_secret: 's3cret',
      claims: { student_no: 'student_id', role: 'affiliation', teacher_values: ['faculty'] },
      email_domains: ['example.edu'],
      ...overrides,
    },
  });
  expect(res.status).toBe(200);
  return schoolId;
}

/** A browser navigation (top-level GET): no Origin, Sec-Fetch-Site none / cross-site. */
function navigate(path: string, cookie?: string) {
  return call('GET', path, { browser: false, headers: { 'Sec-Fetch-Site': 'cross-site', ...(cookie ? { Cookie: cookie } : {}) } });
}

async function start(schoolId: string, query = '') {
  const res = await navigate(`/auth/sso/${schoolId}/start${query}`);
  expect(res.status).toBe(302);
  const url = new URL(res.headers.get('Location') ?? '');
  const binding = cookieValue(setCookies(res).get('__Host-uc_sso'));
  return { url, binding, cookie: `__Host-uc_sso=${binding}` };
}

/** The school's provider: a token endpoint that answers an ID token for [claims], and its keys. */
async function idp(claims: Record<string, unknown> | ((req: Recorded) => Record<string, unknown>)) {
  const jwks = await testJwks();
  const m = mockOutbound({
    [`${IDP}/jwks`]: () => Response.json(jwks),
    [`${IDP}/token`]: async (req) => {
      const c = typeof claims === 'function' ? claims(req) : claims;
      return Response.json({ access_token: 'at', id_token: await signIdToken({ iss: ISSUER, aud: CLIENT, ...c }) });
    },
  });
  restore = m.restore;
  return m;
}

describe('school sign-in', () => {
  it('the stored client secret never follows the token endpoint to another host (SDD §22.76)', async () => {
    const schoolId = await schoolWithSso();
    const h = await bearer(await createUser({ role: 'admin' }));
    const save = (token_endpoint: string, extra: Record<string, unknown> = {}) =>
      call('PUT', `/admin/schools/${schoolId}/sso`, {
        headers: h,
        body: {
          enabled: true,
          authorization_endpoint: `${IDP}/authorize`,
          token_endpoint,
          client_id: CLIENT,
          issuer: ISSUER,
          jwks_uri: `${IDP}/jwks`,
          ...extra,
        },
      });
    expect((await save(`${IDP}/token2`)).status).toBe(200);
    const moved = await save('https://elsewhere.example.net/token');
    expect(moved.status).toBe(400);
    expect(await moved.json()).toMatchObject({ error: { fields: { client_secret: 'schools.validation.secretAgain' } } });
    expect((await save('https://elsewhere.example.net/token', { client_secret: 'new' })).status).toBe(200);
  });

  it('lists enabled schools, and start redirects to the provider with state, nonce and PKCE', async () => {
    const schoolId = await schoolWithSso();
    const list = await (await call('GET', '/status')).json<{ sso_schools: { id: string; button_label: string }[] }>();
    expect(list.sso_schools).toContainEqual(expect.objectContaining({ id: schoolId, button_label: '校務系統' }));

    const { url, binding } = await start(schoolId, '?return_to=/courses');
    expect(url.origin + url.pathname).toBe(`${IDP}/authorize`);
    expect(url.searchParams.get('client_id')).toBe(CLIENT);
    expect(url.searchParams.get('redirect_uri')).toBe(`${API}/api/v1/auth/sso/callback`);
    expect(url.searchParams.get('code_challenge_method')).toBe('S256');
    expect(url.searchParams.get('nonce')).toBeTruthy();
    expect(url.searchParams.get('state')).toBeTruthy();
    expect(binding).not.toBe('');
  });

  it('web: callback verifies the ID token, creates a teacher account with the school and student number, and sets the session', async () => {
    const schoolId = await schoolWithSso();
    const { url, cookie } = await start(schoolId, '?return_to=/courses');
    const nonce = url.searchParams.get('nonce');
    const m = await idp({ sub: 'u-1001', email: 'Prof@Example.edu', name: '王老師', affiliation: ['faculty'], student_id: 'T001', nonce });

    const res = await navigate(`/auth/sso/callback?state=${url.searchParams.get('state') ?? ''}&code=abc`, cookie);
    expect(res.status).toBe(302);
    expect(res.headers.get('Location')).toBe('/courses');
    expect(setCookies(res).has('__Host-uc_at')).toBe(true);

    // PKCE verifier and the client secret went to the token endpoint.
    const form = m.calls.find((c) => c.url === `${IDP}/token`)?.init?.body as URLSearchParams;
    expect(await sha256B64Url(form.get('code_verifier') ?? '')).toBe(url.searchParams.get('code_challenge'));
    expect(form.get('client_secret')).toBe('s3cret');

    const user = await d1.prepare(`SELECT role, school_id, default_student_no FROM users WHERE email = 'prof@example.edu'`).first();
    expect(user).toEqual({ role: 'teacher', school_id: schoolId, default_student_no: 'T001' });
    const ids = await d1.prepare(`SELECT subject FROM user_identities WHERE provider = 'school'`).all<{ subject: string }>();
    expect(ids.results.map((r) => r.subject)).toContain(`${schoolId}:u-1001`);
  });

  it('refuses a callback from another browser, a replayed state, and a wrong nonce', async () => {
    const schoolId = await schoolWithSso();
    const a = await start(schoolId);
    const b = await start(schoolId);
    await idp({ sub: 'u-2', email: 's2@example.edu', nonce: a.url.searchParams.get('nonce') });

    // State a with browser b's cookie: login CSRF.
    const csrf = await navigate(`/auth/sso/callback?state=${a.url.searchParams.get('state') ?? ''}&code=x`, b.cookie);
    expect(csrf.headers.get('Location')).toBe('/login?sso_error=auth.errSchoolSsoFailed');
    // State a was consumed by that attempt: replay with the right cookie fails too.
    const replay = await navigate(`/auth/sso/callback?state=${a.url.searchParams.get('state') ?? ''}&code=x`, a.cookie);
    expect(replay.headers.get('Location')).toBe('/login?sso_error=auth.errSchoolSsoFailed');
    // Flow b with a token bound to a's nonce.
    const nonce = await navigate(`/auth/sso/callback?state=${b.url.searchParams.get('state') ?? ''}&code=x`, b.cookie);
    expect(nonce.headers.get('Location')).toBe('/login?sso_error=auth.errSchoolSsoFailed');
  });

  it('matches an existing account by e-mail only for the school domains, and never an admin', async () => {
    const schoolId = await schoolWithSso();
    const outsider = await createUser({ email: 'someone@gmail.com' });
    await createUser({ email: 'boss@example.edu', role: 'admin' });
    const pending = await createUser({ email: 'student9@example.edu', activated: false });

    for (const [email, expected] of [
      ['someone@gmail.com', '/login?sso_error=auth.errSchoolEmailTaken'],
      ['boss@example.edu', '/login?sso_error=auth.errSchoolEmailTaken'],
      ['student9@example.edu', '/'],
    ] as const) {
      const f = await start(schoolId);
      await idp({ sub: `sub-${email}`, email, nonce: f.url.searchParams.get('nonce') });
      const res = await navigate(`/auth/sso/callback?state=${f.url.searchParams.get('state') ?? ''}&code=x`, f.cookie);
      expect(res.headers.get('Location')).toBe(expected);
      restore?.();
      restore = null;
    }
    expect(await d1.prepare(`SELECT activated_at IS NOT NULL AS a FROM users WHERE id = ?`).bind(pending.id).first()).toEqual({
      a: 1,
    });
    expect(await d1.prepare(`SELECT COUNT(*) AS n FROM user_identities WHERE user_id = ?`).bind(outsider.id).first()).toEqual({
      n: 0,
    });
  });

  it('native: callback hands off a one-time code, exchanged only with the app verifier', async () => {
    const schoolId = await schoolWithSso();
    const verifier = 'v'.repeat(64);
    const challenge = await sha256B64Url(verifier);
    const { url } = await start(schoolId, `?client=native&code_challenge=${challenge}`);
    await idp({ sub: 'u-3', email: 'native@example.edu', nonce: url.searchParams.get('nonce') });

    const cb = await navigate(`/auth/sso/callback?state=${url.searchParams.get('state') ?? ''}&code=x`);
    const loc = new URL(cb.headers.get('Location') ?? '');
    expect(`${loc.protocol}${loc.pathname}`).toBe('com.cycleuni.unicou:/sso');
    const code = loc.searchParams.get('code') ?? '';

    const wrong = await call('POST', '/auth/sso/exchange', { browser: false, body: { code, code_verifier: 'w'.repeat(64) } });
    expect(await errCode(wrong)).toBe('auth.errSchoolHandoffInvalid');
    // The failed attempt used the code up.
    const again = await call('POST', '/auth/sso/exchange', { browser: false, body: { code, code_verifier: verifier } });
    expect(await errCode(again)).toBe('auth.errSchoolHandoffInvalid');
  });

  it('native on Windows: the answer goes to the port the app listens on; no CycleUni page with local accounts', async () => {
    const schoolId = await schoolWithSso();
    const challenge = await sha256B64Url('p'.repeat(64));
    const { url } = await start(schoolId, `?client=native&code_challenge=${challenge}&port=50200`);
    const cb = await navigate(`/auth/sso/callback?state=${url.searchParams.get('state') ?? ''}&error=access_denied`);
    expect(cb.headers.get('Location')).toBe('http://127.0.0.1:50200/sso?sso_error=auth.errSchoolSsoFailed');
    const none = await call('GET', `/auth/sso/account/start?code_challenge=${challenge}`, { browser: false });
    expect(await errCode(none)).toBe('auth.errSchoolSsoUnavailable');
  });

  it('native: the right verifier gets tokens', async () => {
    const schoolId = await schoolWithSso();
    const verifier = 'q'.repeat(64);
    const { url } = await start(schoolId, `?client=native&code_challenge=${await sha256B64Url(verifier)}`);
    await idp({ sub: 'u-4', email: 'native4@example.edu', nonce: url.searchParams.get('nonce') });
    const cb = await navigate(`/auth/sso/callback?state=${url.searchParams.get('state') ?? ''}&code=x`);
    const code = new URL(cb.headers.get('Location') ?? '').searchParams.get('code') ?? '';
    const sent: string[] = [];
    setQueryProbe({ query: () => undefined, batch: () => undefined, sent: (q) => sent.push(q) });
    const res = await call('POST', '/auth/sso/exchange', { browser: false, body: { code, code_verifier: verifier } });
    setQueryProbe(undefined);
    expect(res.status).toBe(201);
    // Two round trips: spending the code with the account and its profile (one transaction), then the session.
    expect([sent.indexOf('BEGIN'), sent.indexOf('COMMIT'), sent.length], sent.join('\n')).toEqual([0, 5, 7]);
    const tokens = await res.json<{ access_token?: string; refresh_token?: string; user: object }>();
    const me = await call('GET', '/me', { headers: { Authorization: `Bearer ${tokens.access_token ?? ''}` } });
    expect(await me.json()).toEqual({ ...tokens.user, site_notice: null });
    expect(typeof tokens.access_token).toBe('string');
    expect(typeof tokens.refresh_token).toBe('string');
  });

  it('plain OAuth 2.0 schools: the person comes from userinfo, with nested claims', async () => {
    const schoolId = await schoolWithSso({
      issuer: null,
      jwks_uri: null,
      userinfo_endpoint: `${IDP}/me`,
      scopes: 'profile',
      claims: { subject: 'data.id', email: 'data.mail', name: 'data.cname' },
    });
    const f = await start(schoolId);
    expect(f.url.searchParams.get('nonce')).toBeNull();
    const m = mockOutbound({
      [`${IDP}/token`]: () => Response.json({ access_token: 'opaque' }),
      [`${IDP}/me`]: () => Response.json({ data: { id: 'B11', mail: 'b11@example.edu', cname: '林同學' } }),
    });
    restore = m.restore;
    const res = await navigate(`/auth/sso/callback?state=${f.url.searchParams.get('state') ?? ''}&code=x`, f.cookie);
    expect(res.headers.get('Location')).toBe('/');
    expect(m.calls.find((c) => c.url === `${IDP}/me`)?.init?.headers).toMatchObject({ Authorization: 'Bearer opaque' });
    expect(await d1.prepare(`SELECT display_name, role FROM users WHERE email = 'b11@example.edu'`).first()).toEqual({
      display_name: '林同學',
      role: 'student',
    });
  });

  it('the provider error, a disabled school, and settings that are only a platform admin’s', async () => {
    const schoolId = await schoolWithSso();
    const f = await start(schoolId);
    const denied = await navigate(`/auth/sso/callback?state=${f.url.searchParams.get('state') ?? ''}&error=access_denied`, f.cookie);
    expect(denied.headers.get('Location')).toBe('/login?sso_error=auth.errSchoolSsoFailed');

    const schoolAdmin = await createUser({ role: 'admin', adminScope: 'school', schoolId });
    const read = await call('GET', `/admin/schools/${schoolId}/sso`, { headers: await bearer(schoolAdmin) });
    expect(read.status).toBe(200);
    const body = await read.json<Record<string, unknown>>();
    expect(body.has_client_secret).toBe(true);
    expect(JSON.stringify(body)).not.toContain('s3cret');
    const put = await call('PUT', `/admin/schools/${schoolId}/sso`, { headers: await bearer(schoolAdmin), body: { enabled: false } });
    expect(put.status).toBe(403);

    const admin = await createUser({ role: 'admin' });
    expect((await call('DELETE', `/admin/schools/${schoolId}/sso`, { headers: await bearer(admin) })).status).toBe(204);
    expect((await navigate(`/auth/sso/${schoolId}/start`)).status).toBe(404);
  });

  it('only https endpoints are accepted', async () => {
    const schoolId = await createSchool();
    const admin = await createUser({ role: 'admin' });
    const res = await call('PUT', `/admin/schools/${schoolId}/sso`, {
      headers: await bearer(admin),
      body: { enabled: true, authorization_endpoint: 'http://sso.example.edu/a', token_endpoint: `${IDP}/token`, client_id: 'x' },
    });
    expect(res.status).toBe(400);
  });
});
