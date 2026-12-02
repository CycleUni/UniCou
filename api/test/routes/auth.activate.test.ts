import { env } from 'cloudflare:workers';
import { afterEach, describe, expect, it } from 'vitest';
import { POLICY } from '../../src/lib/policy';
import { issueOneTimeToken } from '../../src/services/accounts/oneTimeTokens';
import { API, call, errCode, fakeEmailQueue, testEnv } from '../helpers/app';
import { createUser } from '../helpers/fixtures';
import { turnstile } from '../helpers/outbound';

let restore: () => void = () => undefined;
afterEach(() => {
  restore();
});

const PW = 'my new password 1';

describe('POST /auth/activate (D-13)', () => {
  it('sets the password, activates, and signs in (native)', async () => {
    const u = await createUser({ activated: false });
    const token = await issueOneTimeToken(env, u.id, 'activate', 60_000);
    const res = await call('POST', '/auth/activate', { body: { token, password: PW, client: 'native' }, browser: false });
    expect(res.status).toBe(200);
    expect(await res.json()).toHaveProperty('access_token');
    const row = await env.UNICOU_DB.prepare(
      `SELECT password_hash IS NOT NULL AS has_pw, activated_at, email_verified_at FROM users WHERE id = ?`,
    )
      .bind(u.id)
      .first<Record<string, number>>();
    expect(row?.has_pw).toBe(1);
    expect(row?.activated_at).toBeGreaterThan(0);
    expect(row?.email_verified_at).toBeGreaterThan(0);
  });

  it('then the account can log in with the new password', async () => {
    const m = turnstile();
    restore = m.restore;
    const u = await createUser({ activated: false });
    const token = await issueOneTimeToken(env, u.id, 'activate', 60_000);
    await call('POST', '/auth/activate', { body: { token, password: PW, client: 'native' }, browser: false });
    const login = await call('POST', '/auth/login', {
      body: { email: u.email, password: PW, client: 'native', turnstile_token: 't' },
      browser: false,
    });
    expect(login.status).toBe(200);
  });

  it('tokens are single-use, expire, and only the latest issued link works', async () => {
    const u = await createUser({ activated: false });
    const old = await issueOneTimeToken(env, u.id, 'activate', 60_000);
    const latest = await issueOneTimeToken(env, u.id, 'activate', 60_000);
    expect(
      await errCode(await call('POST', '/auth/activate', { body: { token: old, password: PW, client: 'native' }, browser: false })),
    ).toBe('auth.errInvalidToken');
    expect((await call('POST', '/auth/activate', { body: { token: latest, password: PW, client: 'native' }, browser: false })).status).toBe(
      200,
    );
    expect(
      await errCode(await call('POST', '/auth/activate', { body: { token: latest, password: PW, client: 'native' }, browser: false })),
    ).toBe('auth.errInvalidToken');

    const v = await createUser({ activated: false });
    const expired = await issueOneTimeToken(env, v.id, 'activate', -1);
    expect(
      (await call('POST', '/auth/activate', { body: { token: expired, password: PW, client: 'native' }, browser: false })).status,
    ).toBe(400);
  });

  it('an activate token cannot be used as a verify-email token (purpose bound)', async () => {
    const u = await createUser({ activated: false });
    const token = await issueOneTimeToken(env, u.id, 'activate', 60_000);
    expect(await errCode(await call('POST', '/auth/verify-email', { body: { token } }))).toBe('auth.errInvalidToken');
  });

  it('client=web needs an allowed Origin', async () => {
    const u = await createUser({ activated: false });
    const token = await issueOneTimeToken(env, u.id, 'activate', 60_000);
    expect(await errCode(await call('POST', '/auth/activate', { body: { token, password: PW, client: 'web' }, browser: false }))).toBe(
      'auth.errClientMismatch',
    );
  });

  it('counts failed attempts per IP (100/h) and then refuses', async () => {
    const e = testEnv({ RATE_LIMIT_IN_TEST: '1', UNICOU_LIMIT_10_PER_MIN: { limit: () => Promise.resolve({ success: true }) } });
    const ip = `198.51.100.${Math.floor(Math.random() * 250)}`;
    const bad = { token: 'x'.repeat(43), password: PW, client: 'native' };
    for (let i = 0; i < POLICY.ACTIVATE_FAIL_LIMIT.limit; i++) {
      expect(
        (await call('POST', '/auth/activate', { body: bad, browser: false, env: e, headers: { 'CF-Connecting-IP': ip } })).status,
      ).toBe(400);
    }
    expect((await call('POST', '/auth/activate', { body: bad, browser: false, env: e, headers: { 'CF-Connecting-IP': ip } })).status).toBe(
      429,
    );
  });
});

describe('POST /auth/activation/resend', () => {
  it('queues a link for unactivated accounts only, and always answers 202', async () => {
    const m = turnstile();
    restore = m.restore;
    const q = fakeEmailQueue();
    const e = testEnv({ UNICOU_EMAIL_QUEUE: q.queue });
    const pending = await createUser({ activated: false });
    const active = await createUser();
    for (const email of [pending.email, active.email, 'nobody@example.edu']) {
      expect((await call('POST', '/auth/activation/resend', { body: { email, turnstile_token: 't' }, env: e })).status).toBe(202);
    }
    // Links point at the site the request came in on: no configured URL.
    expect(q.sent).toEqual([expect.objectContaining({ template: 'activate', to_user_id: pending.id, origin: API })]);
  });

  it('is limited to 3 per hour per e-mail and IP, silently (202, nothing sent)', async () => {
    const m = turnstile();
    restore = m.restore;
    const q = fakeEmailQueue();
    const e = testEnv({ UNICOU_EMAIL_QUEUE: q.queue, RATE_LIMIT_IN_TEST: '1' });
    const pending = await createUser({ activated: false });
    for (let i = 0; i < 3; i++)
      expect((await call('POST', '/auth/activation/resend', { body: { email: pending.email, turnstile_token: 't' }, env: e })).status).toBe(
        202,
      );
    const sentBefore = q.sent.length;
    expect((await call('POST', '/auth/activation/resend', { body: { email: pending.email, turnstile_token: 't' }, env: e })).status).toBe(
      202,
    );
    expect(q.sent.length).toBe(sentBefore);
  });
});
