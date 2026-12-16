import { env } from 'cloudflare:workers';
import { afterEach, describe, expect, it } from 'vitest';
import { hashPassword } from '../../src/services/accounts/passwords';
import { nowSeconds } from '../../src/lib/time';
import { call, cookieValue, errCode, setCookies, testEnv } from '../helpers/app';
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
  await env.UNICOU_DB.prepare(`UPDATE users SET password_hash = ?, password_params = ? WHERE id = ?`).bind(hash, params, u.id).run();
  return u;
}
const login = (email: string, client = 'web', extra: Record<string, unknown> = {}, opts: Parameters<typeof call>[2] = {}) =>
  call('POST', '/auth/login', { body: { email, password: PW, client, turnstile_token: 'tok', ...extra }, ...opts });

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
    expect(body.expires_in).toBe(3600); // the App keeps its access token on the device: an hour, not the web's 15 minutes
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

  it('unknown e-mail, wrong password and unactivated account (pending invitation) are indistinguishable', async () => {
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
    const e = testEnv({ RATE_LIMIT_IN_TEST: '1', UNICOU_LIMIT_10_PER_MIN: { limit: () => Promise.resolve({ success: true }) } });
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

  it('the failure lock is per e-mail: one locked account does not block another account from the same IP (no per-IP failure cap; Turnstile is the spray defence)', async () => {
    passTurnstile();
    const victim = await userWithPassword();
    const other = await userWithPassword();
    const e = testEnv({ RATE_LIMIT_IN_TEST: '1', UNICOU_LIMIT_10_PER_MIN: { limit: () => Promise.resolve({ success: true }) } });
    const ip = { 'CF-Connecting-IP': '203.0.113.77' };
    for (let i = 0; i < 5; i++)
      await call('POST', '/auth/login', {
        body: { email: victim.email, password: 'nope', client: 'web', turnstile_token: 't' },
        headers: ip,
        env: e,
      });
    expect((await login(victim.email, 'web', {}, { env: e, headers: ip })).status).toBe(429);
    expect((await login(other.email, 'web', {}, { env: e, headers: ip })).status).toBe(200);
    // Spraying one wrong password over many accounts from one IP never trips a lock of its own.
    for (let i = 0; i < 8; i++) {
      const target = await userWithPassword();
      const r = await call('POST', '/auth/login', {
        body: { email: target.email, password: 'spray-1', client: 'web', turnstile_token: 't' },
        headers: ip,
        env: e,
      });
      expect(r.status).toBe(401);
    }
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

  it('logout-all needs a recent sign-in, invalidates every existing access token and forgets the devices', async () => {
    const s = await nativeSession();
    await env.UNICOU_DB.prepare(`INSERT INTO device_tokens (token, user_id, platform, created_at, updated_at) VALUES (?, ?, 'ios', 1, 1)`)
      .bind(`dev-${s.u.id}`, s.u.id)
      .run();
    const stale = await call('POST', '/auth/logout-all', { headers: await bearer(s.u, { authTime: nowSeconds() - 3600 }), browser: false });
    expect(await errCode(stale)).toBe('auth.errRecentSignInRequired');
    expect(
      (await call('POST', '/auth/logout-all', { headers: { Authorization: `Bearer ${s.access_token}` }, browser: false })).status,
    ).toBe(204);
    expect(await errCode(await call('GET', '/me', { headers: { Authorization: `Bearer ${s.access_token}` }, browser: false }))).toBe(
      'auth.errSessionRevoked',
    );
    expect((await call('POST', '/auth/refresh', { body: { refresh_token: s.refresh_token }, browser: false })).status).toBe(401);
    expect(await env.UNICOU_DB.prepare(`SELECT 1 FROM device_tokens WHERE user_id = ?`).bind(s.u.id).first()).toBeNull();
  });

  it('reauth with the school password replaces the session with a recent one; a wrong password changes nothing', async () => {
    const s = await nativeSession();
    const auth = { Authorization: `Bearer ${s.access_token}` };
    const wrong = await call('POST', '/auth/reauth', { body: { provider: 'sso', password: 'nope' }, headers: auth, browser: false });
    expect(await errCode(wrong)).toBe('auth.errInvalidCredentials');
    expect((await call('GET', '/me', { headers: auth, browser: false })).status).toBe(200);

    const ok = await call('POST', '/auth/reauth', { body: { provider: 'sso', password: PW }, headers: auth, browser: false });
    expect(ok.status).toBe(200);
    const fresh = await ok.json<{ access_token: string; refresh_token: string }>();
    // The old family is gone (its refresh token stops working); the new tokens pass requireRecentSignIn.
    expect(await errCode(await call('POST', '/auth/refresh', { body: { refresh_token: s.refresh_token }, browser: false }))).toBe(
      'auth.errSessionRevoked',
    );
    const recent = { Authorization: `Bearer ${fresh.access_token}` };
    expect((await call('POST', '/auth/logout-all', { headers: recent, browser: false })).status).toBe(204);
  });

  it('reauth answers 401 without a session', async () => {
    const res = await call('POST', '/auth/reauth', { body: { provider: 'sso', password: PW }, browser: false });
    expect(res.status).toBe(401);
  });
});

describe('GET /me', () => {
  it('returns the profile with private, no-store', async () => {
    const u = await createUser({ role: 'teacher' });
    const res = await call('GET', '/me', { headers: { Authorization: `Bearer ${await accessToken(u)}` } });
    expect(res.headers.get('Cache-Control')).toBe('private, no-store');
    expect(await res.json()).toMatchObject({ id: u.id, role: 'teacher' });
  });
});

describe('POST /me/become-teacher', () => {
  it('no longer switches a student (SDD §22.33: apply instead); a teacher gets its account back unchanged', async () => {
    const u = await createUser({ role: 'student' });
    const res = await call('POST', '/me/become-teacher', { headers: { Authorization: `Bearer ${await accessToken(u)}` } });
    expect(res.status).toBe(409);
    expect(await errCode(res)).toBe('users.errTeacherApplicationRequired');
    const row = await env.UNICOU_DB.prepare(`SELECT role FROM users WHERE id = ?`).bind(u.id).first<{ role: string }>();
    expect(row?.role).toBe('student');
    const t = await createUser({ role: 'teacher' });
    const ok = await call('POST', '/me/become-teacher', { headers: { Authorization: `Bearer ${await accessToken(t)}` } });
    expect(ok.status).toBe(200);
    expect(await ok.json()).toMatchObject({ id: t.id, role: 'teacher' });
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

describe('removed e-mail flows (no e-mail is sent)', () => {
  it.each([
    '/auth/register',
    '/auth/verify-email',
    '/auth/activate',
    '/auth/activation/resend',
    '/auth/password/forgot',
    '/auth/password/reset',
  ])('POST %s is gone', async (path) => {
    const res = await call('POST', path, { body: { email: 'a@b.edu', token: 'x'.repeat(40), password: PW, turnstile_token: 't' } });
    expect(res.status).toBe(404);
  });
});
