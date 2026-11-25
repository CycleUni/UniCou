import { env } from 'cloudflare:workers';
import { afterEach, describe, expect, it } from 'vitest';
import { hashPassword } from '../../src/services/accounts/passwords';
import { issueOneTimeToken } from '../../src/services/accounts/oneTimeTokens';
import { nowSeconds } from '../../src/lib/time';
import { call, cookieValue, errCode, fakeEmailQueue, setCookies, testEnv } from '../helpers/app';
import { accessToken, bearer, createUser } from '../helpers/fixtures';
import { turnstile } from '../helpers/outbound';

let restore: () => void = () => undefined;
afterEach(() => {
  restore();
});
function passTurnstile(pass = true) {
  const m = turnstile(pass);
  restore = m.restore;
  return m;
}

const PW = 'correct horse battery';
async function userWithPassword(opts: Parameters<typeof createUser>[0] = {}) {
  const { hash, params } = await hashPassword(PW);
  const u = await createUser(opts);
  await env.DB.prepare(`UPDATE users SET password_hash = ?, password_params = ? WHERE id = ?`).bind(hash, params, u.id).run();
  return u;
}
const login = (email: string, client = 'web', extra: Record<string, unknown> = {}, opts: Parameters<typeof call>[2] = {}) =>
  call('POST', '/auth/login', { body: { email, password: PW, client, turnstile_token: 'tok', ...extra }, ...opts });

describe('POST /auth/register (S-AUTH-01, T-AUTH-01)', () => {
  it('creates an unverified account, queues a verification mail and answers 202', async () => {
    passTurnstile();
    const q = fakeEmailQueue();
    const email = `new-${crypto.randomUUID()}@Example.edu`;
    const res = await call('POST', '/auth/register', {
      body: { email, password: PW, display_name: '王小明', is_teacher: true, turnstile_token: 't' },
      env: testEnv({ EMAIL_QUEUE: q.queue }),
    });
    expect(res.status).toBe(202);
    const row = await env.DB.prepare(`SELECT role, teacher_status, activated_at FROM users WHERE email = ?`)
      .bind(email.toLowerCase())
      .first();
    expect(row).toEqual({ role: 'teacher', teacher_status: 'approved', activated_at: null }); // no admin approval
    expect(q.sent).toEqual([expect.objectContaining({ template: 'verify_email' })]);
    expect(JSON.stringify(q.sent)).not.toContain(email.toLowerCase()); // queue carries ids, not addresses
  });

  it('does not reveal existing accounts', async () => {
    passTurnstile();
    const q = fakeEmailQueue();
    const u = await userWithPassword();
    const res = await call('POST', '/auth/register', {
      body: { email: u.email, password: PW, display_name: 'x', turnstile_token: 't' },
      env: testEnv({ EMAIL_QUEUE: q.queue }),
    });
    expect(res.status).toBe(202);
    expect(q.sent).toEqual([]);
  });

  it('fails closed when Turnstile fails', async () => {
    passTurnstile(false);
    const res = await call('POST', '/auth/register', { body: { email: 'a@b.edu', password: PW, display_name: 'x', turnstile_token: 't' } });
    expect(res.status).toBe(400);
    expect(await errCode(res)).toBe('auth.errTurnstileFailed');
  });

  it('validates fields with i18n keys', async () => {
    const res = await call('POST', '/auth/register', {
      body: { email: 'nope', password: 'short', display_name: '', turnstile_token: 't' },
    });
    expect(res.status).toBe(400);
    expect((await res.json<{ error: { fields: Record<string, string> } }>()).error.fields).toMatchObject({
      email: 'common.validation.invalidEmail',
      password: 'auth.validation.passwordTooShort',
      display_name: 'auth.validation.displayNameRequired',
    });
  });
});

describe('POST /auth/verify-email', () => {
  it('activates the account once; the token cannot be reused', async () => {
    const u = await createUser({ activated: false });
    const token = await issueOneTimeToken(env, u.id, 'verify_email', 60_000);
    expect((await call('POST', '/auth/verify-email', { body: { token } })).status).toBe(200);
    const row = await env.DB.prepare(`SELECT activated_at, email_verified_at FROM users WHERE id = ?`)
      .bind(u.id)
      .first<{ activated_at: number; email_verified_at: number }>();
    expect(row?.activated_at).toBeGreaterThan(0);
    const again = await call('POST', '/auth/verify-email', { body: { token } });
    expect(await errCode(again)).toBe('auth.errInvalidToken');
  });

  it('rejects expired tokens', async () => {
    const u = await createUser({ activated: false });
    const token = await issueOneTimeToken(env, u.id, 'verify_email', -1);
    expect(await errCode(await call('POST', '/auth/verify-email', { body: { token } }))).toBe('auth.errInvalidToken');
  });
});

describe('POST /auth/login (C-AUTH-01)', () => {
  it('web: sets the four cookies with SDD §6.4 attributes and returns no token in the body', async () => {
    passTurnstile();
    const u = await userWithPassword();
    const res = await login(u.email);
    expect(res.status).toBe(200);
    const body = await res.json<Record<string, unknown>>();
    expect(body).not.toHaveProperty('access_token');
    expect(body).not.toHaveProperty('refresh_token');
    expect(body.access_expires_at).toBeGreaterThan(Date.now());
    expect(body.user).toMatchObject({ id: u.id, email: u.email, role: 'student' });

    const ck = setCookies(res);
    expect(ck.get('__Host-uc_at')).toMatch(/HttpOnly/);
    expect(ck.get('__Host-uc_at')).toMatch(/Secure/);
    expect(ck.get('__Host-uc_at')).toMatch(/SameSite=Lax/);
    expect(ck.get('__Host-uc_at')).toMatch(/Path=\/(;|$)/);
    expect(ck.get('__Host-uc_at')).not.toMatch(/Domain=/i);
    expect(ck.get('__Secure-uc_rt')).toMatch(/SameSite=Strict/);
    expect(ck.get('__Secure-uc_rt')).toMatch(/Path=\/api\/v1\/auth\//);
    expect(ck.get('__Secure-uc_rt')).toMatch(/HttpOnly/);
    expect(ck.get('uc_session')).not.toMatch(/HttpOnly/);
    expect(cookieValue(ck.get('uc_session'))).toBe('1');
    expect(ck.has('uc_access')).toBe(true);

    const me = await call('GET', '/me', { headers: { Cookie: `__Host-uc_at=${cookieValue(ck.get('__Host-uc_at'))}` } });
    expect(await me.json()).toMatchObject({ id: u.id });
  });

  it('native: tokens in the body, no cookies', async () => {
    passTurnstile();
    const u = await userWithPassword();
    const res = await login(u.email, 'native', { device_label: 'iPhone' }, { browser: false });
    expect(res.headers.getSetCookie()).toEqual([]);
    const body = await res.json<{ access_token: string; refresh_token: string; expires_in: number }>();
    expect(body.expires_in).toBe(900);
    const me = await call('GET', '/me', { headers: { Authorization: `Bearer ${body.access_token}` }, browser: false });
    expect(me.status).toBe(200);
  });

  it('client=web without an allowed Origin is auth.errClientMismatch', async () => {
    passTurnstile();
    const u = await userWithPassword();
    expect(await errCode(await login(u.email, 'web', {}, { browser: false }))).toBe('auth.errClientMismatch');
  });

  it('client=web_bearer only in WEB_AUTH_MODE=bearer', async () => {
    passTurnstile();
    const u = await userWithPassword();
    expect(await errCode(await login(u.email, 'web_bearer'))).toBe('auth.errClientMismatch');
    const res = await login(u.email, 'web_bearer', {}, { env: testEnv({ WEB_AUTH_MODE: 'bearer' }) });
    expect(res.status).toBe(200);
    expect(res.headers.getSetCookie()).toEqual([]);
    expect(await res.json()).toHaveProperty('refresh_token');
  });

  it('unknown e-mail, wrong password and unactivated account are indistinguishable', async () => {
    passTurnstile();
    const u = await userWithPassword();
    const unactivated = await userWithPassword({ activated: false });
    const wrong = await call('POST', '/auth/login', {
      body: { email: u.email, password: 'wrong-password', client: 'web', turnstile_token: 't' },
    });
    const unknown = await login('nobody@example.edu');
    const pending = await login(unactivated.email);
    for (const r of [wrong, unknown, pending]) {
      expect(r.status).toBe(401);
      expect(await errCode(r)).toBe('auth.errInvalidCredentials');
    }
  });

  it('banned accounts get auth.errAccountDisabled only after a correct password', async () => {
    passTurnstile();
    const u = await userWithPassword({ banned: true });
    expect(await errCode(await login(u.email))).toBe('auth.errAccountDisabled');
  });

  it('locks an e-mail after 5 failures in 15 minutes (outcomeLimit)', async () => {
    passTurnstile();
    const u = await userWithPassword();
    const e = testEnv({ RATE_LIMIT_IN_TEST: '1', LIMIT_10_PER_MIN: { limit: () => Promise.resolve({ success: true }) } });
    for (let i = 0; i < 5; i++) {
      const r = await call('POST', '/auth/login', {
        body: { email: u.email, password: 'nope', client: 'web', turnstile_token: 't' },
        env: e,
      });
      expect(r.status).toBe(401);
    }
    const blocked = await login(u.email, 'web', {}, { env: e });
    expect(blocked.status).toBe(429);
    expect(blocked.headers.get('Retry-After')).not.toBeNull();
  });
});

describe('logout / logout-all / password change', () => {
  async function nativeSession() {
    passTurnstile();
    const u = await userWithPassword();
    const res = await login(u.email, 'native', {}, { browser: false });
    return { u, ...(await res.json<{ access_token: string; refresh_token: string }>()) };
  }

  it('logout revokes the family so its refresh token stops working', async () => {
    const s = await nativeSession();
    const out = await call('POST', '/auth/logout', { headers: { Authorization: `Bearer ${s.access_token}` }, browser: false });
    expect(out.status).toBe(204);
    const r = await call('POST', '/auth/refresh', { body: { refresh_token: s.refresh_token }, browser: false });
    expect(await errCode(r)).toBe('auth.errSessionRevoked');
  });

  it('web logout clears the cookies', async () => {
    passTurnstile();
    const u = await userWithPassword();
    const res = await login(u.email);
    const at = cookieValue(setCookies(res).get('__Host-uc_at'));
    const out = await call('POST', '/auth/logout', { headers: { Cookie: `__Host-uc_at=${at}` } });
    expect(out.status).toBe(204);
    expect(setCookies(out).get('__Host-uc_at')).toMatch(/Max-Age=0/);
  });

  it('logout-all needs a recent sign-in and invalidates every existing access token', async () => {
    const s = await nativeSession();
    const stale = await call('POST', '/auth/logout-all', { headers: await bearer(s.u, { authTime: nowSeconds() - 3600 }), browser: false });
    expect(await errCode(stale)).toBe('auth.errRecentSignInRequired');
    expect(
      (await call('POST', '/auth/logout-all', { headers: { Authorization: `Bearer ${s.access_token}` }, browser: false })).status,
    ).toBe(204);
    expect(await errCode(await call('GET', '/me', { headers: { Authorization: `Bearer ${s.access_token}` }, browser: false }))).toBe(
      'auth.errSessionRevoked',
    );
    expect((await call('POST', '/auth/refresh', { body: { refresh_token: s.refresh_token }, browser: false })).status).toBe(401);
  });

  it('password change verifies the current password, revokes old sessions and keeps this device signed in', async () => {
    const s = await nativeSession();
    const auth = { Authorization: `Bearer ${s.access_token}` };
    const wrong = await call('POST', '/auth/password/change', {
      body: { current_password: 'nope', new_password: 'another long pass' },
      headers: auth,
      browser: false,
    });
    expect(await errCode(wrong)).toBe('auth.errInvalidCredentials');

    const ok = await call('POST', '/auth/password/change', {
      body: { current_password: PW, new_password: 'another long pass' },
      headers: auth,
      browser: false,
    });
    expect(ok.status).toBe(200);
    const fresh = await ok.json<{ access_token: string }>();
    expect((await call('GET', '/me', { headers: auth, browser: false })).status).toBe(401);
    expect((await call('GET', '/me', { headers: { Authorization: `Bearer ${fresh.access_token}` }, browser: false })).status).toBe(200);
  });
});

describe('GET /me', () => {
  it('returns the profile with private, no-store', async () => {
    const u = await createUser({ role: 'teacher' });
    const res = await call('GET', '/me', { headers: { Authorization: `Bearer ${await accessToken(u)}` } });
    expect(res.headers.get('Cache-Control')).toBe('private, no-store');
    expect(await res.json()).toMatchObject({ id: u.id, role: 'teacher', teacher_status: 'approved' });
  });
});

describe('POST /me/become-teacher', () => {
  it('turns a student into a teacher, is idempotent, and no new token is needed', async () => {
    const u = await createUser({ role: 'student', teacherStatus: 'none' });
    const headers = { Authorization: `Bearer ${await accessToken(u)}` };
    const res = await call('POST', '/me/become-teacher', { headers });
    expect(res.status).toBe(200);
    expect(await res.json()).toMatchObject({ id: u.id, role: 'teacher', teacher_status: 'approved' });
    expect((await call('POST', '/me/become-teacher', { headers })).status).toBe(200);
    const audit = await env.DB.prepare(`SELECT COUNT(*) AS n FROM audit_events WHERE actor_id = ? AND action = 'user.become_teacher'`)
      .bind(u.id)
      .first<{ n: number }>();
    expect(audit?.n).toBe(1);
  });

  it('refuses global ta / admin accounts', async () => {
    for (const role of ['ta', 'admin'] as const) {
      const u = await createUser({ role });
      const res = await call('POST', '/me/become-teacher', { headers: { Authorization: `Bearer ${await accessToken(u)}` } });
      expect(res.status).toBe(403);
    }
  });
});

describe('campus NAT: many students behind one IP', () => {
  it('a classroom sharing one IP can all log in (no 10/min per-IP cap)', async () => {
    passTurnstile();
    const e = testEnv({ RATE_LIMIT_IN_TEST: '1' });
    const ip = `203.0.113.${Math.floor(Math.random() * 250)}`;
    const students = await Promise.all(Array.from({ length: 25 }, () => userWithPassword()));
    for (const u of students) {
      const res = await login(u.email, 'web', {}, { env: e, headers: { 'CF-Connecting-IP': ip } });
      expect(res.status, u.email).toBe(200);
    }
  });

  it('one account is still limited to 10 logins a minute', async () => {
    passTurnstile();
    const e = testEnv({ RATE_LIMIT_IN_TEST: '1' });
    const u = await userWithPassword();
    const ip = `203.0.113.${Math.floor(Math.random() * 250)}`;
    for (let i = 0; i < 10; i++)
      expect((await login(u.email, 'web', {}, { env: e, headers: { 'CF-Connecting-IP': ip } })).status).toBe(200);
    const blocked = await login(u.email, 'web', {}, { env: e, headers: { 'CF-Connecting-IP': ip } });
    expect(blocked.status).toBe(429);
  });
});
