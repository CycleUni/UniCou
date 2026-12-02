/** C-AUTH-04 forgot / reset password; S-AUTH-02 + C-AUTH-05 PATCH /me. */
import { env } from 'cloudflare:workers';
import { afterEach, describe, expect, it } from 'vitest';
import { issueOneTimeToken } from '../../src/services/accounts/oneTimeTokens';
import { hashPassword } from '../../src/services/accounts/passwords';
import { call, errCode, fakeEmailQueue, testEnv } from '../helpers/app';
import { bearer, createUser } from '../helpers/fixtures';
import { turnstile } from '../helpers/outbound';

let restore: () => void = () => undefined;
afterEach(() => {
  restore();
  restore = () => undefined;
});

const PW = 'brand new password';

function forgot(email: string, opts: { limits?: boolean } = {}) {
  const queue = fakeEmailQueue();
  return {
    queue,
    res: call('POST', '/auth/password/forgot', {
      body: { email, turnstile_token: 't' },
      browser: false,
      env: testEnv({ UNICOU_EMAIL_QUEUE: queue.queue, ...(opts.limits ? { RATE_LIMIT_IN_TEST: '1' } : {}) }),
    }),
  };
}

describe('POST /auth/password/forgot', () => {
  it('queues a reset mail for an activated account (no address or token in the message)', async () => {
    restore = turnstile().restore;
    const u = await createUser();
    const { res, queue } = forgot(u.email.toUpperCase());
    expect((await res).status).toBe(202);
    expect(await (await res).json()).toEqual({ status: 'sent_if_applicable' });
    expect(queue.sent).toHaveLength(1);
    expect(queue.sent[0]).toMatchObject({ template: 'reset_password', to_user_id: u.id });
    expect(JSON.stringify(queue.sent[0])).not.toContain(u.email);
  });

  it('looks identical for unknown e-mails, and sends an activation link to never-activated accounts', async () => {
    restore = turnstile().restore;
    const unknown = forgot(`nobody-${crypto.randomUUID()}@x.edu`);
    expect((await unknown.res).status).toBe(202);
    expect(unknown.queue.sent).toHaveLength(0);

    const pending = await createUser({ activated: false });
    const p = forgot(pending.email);
    expect((await p.res).status).toBe(202);
    expect(p.queue.sent[0]).toMatchObject({ template: 'activate', to_user_id: pending.id });

    const banned = await createUser({ banned: true });
    const b = forgot(banned.email);
    expect((await b.res).status).toBe(202);
    expect(b.queue.sent).toHaveLength(0);
  });

  it('requires Turnstile and is limited per e-mail and IP, silently (MAIL_SEND_LIMIT)', async () => {
    const m = turnstile(false);
    const u = await createUser();
    expect(await errCode(await forgot(u.email).res)).toBe('auth.errTurnstileFailed');
    m.restore();
    restore = turnstile().restore;
    for (let i = 0; i < 3; i++) expect((await forgot(u.email, { limits: true }).res).status).toBe(202);
    // Over the limit: the same 202, and no mail (a stranger learns nothing and floods nothing).
    const over = forgot(u.email, { limits: true });
    expect((await over.res).status).toBe(202);
    expect(over.queue.sent).toHaveLength(0);
  });
});

describe('POST /auth/password/reset', () => {
  it('sets the password, signs out everywhere, and the link works once', async () => {
    restore = turnstile().restore;
    const old = await hashPassword('old password 123');
    const u = await createUser({ passwordHash: old.hash });
    await env.UNICOU_DB.prepare(`UPDATE users SET password_params = ? WHERE id = ?`).bind(old.params, u.id).run();
    const headers = await bearer(u);
    expect((await call('GET', '/me', { headers })).status).toBe(200);

    const token = await issueOneTimeToken(env, u.id, 'reset_password', 60_000);
    const res = await call('POST', '/auth/password/reset', { body: { token, password: PW }, browser: false });
    expect(res.status).toBe(204);

    // old access token: token_version bumped
    const me = await call('GET', '/me', { headers });
    expect(me.status).toBe(401);
    expect(await errCode(me)).toBe('auth.errSessionRevoked');
    // new password works, old does not
    const login = (password: string) =>
      call('POST', '/auth/login', { body: { email: u.email, password, client: 'native', turnstile_token: 't' }, browser: false });
    expect((await login(PW)).status).toBe(200);
    expect((await login('old password 123')).status).toBe(401);
    // single use
    const again = await call('POST', '/auth/password/reset', { body: { token, password: PW }, browser: false });
    expect(await errCode(again)).toBe('auth.errInvalidToken');
    const audit = await env.UNICOU_DB.prepare(
      `SELECT COUNT(*) AS n FROM audit_events WHERE action = 'auth.password_reset' AND target_id = ?`,
    )
      .bind(u.id)
      .first<{ n: number }>();
    expect(audit?.n).toBe(1);
  });

  it('rejects expired links, links of another purpose, and short passwords', async () => {
    const u = await createUser();
    const expired = await issueOneTimeToken(env, u.id, 'reset_password', -1);
    expect(await errCode(await call('POST', '/auth/password/reset', { body: { token: expired, password: PW }, browser: false }))).toBe(
      'auth.errInvalidToken',
    );
    const activation = await issueOneTimeToken(env, u.id, 'activate', 60_000);
    expect(await errCode(await call('POST', '/auth/password/reset', { body: { token: activation, password: PW }, browser: false }))).toBe(
      'auth.errInvalidToken',
    );
    const token = await issueOneTimeToken(env, u.id, 'reset_password', 60_000);
    const short = await call('POST', '/auth/password/reset', { body: { token, password: 'short' }, browser: false });
    expect(short.status).toBe(400);
    expect(await short.json()).toMatchObject({ error: { fields: { password: 'auth.validation.passwordTooShort' } } });
  });
});

describe('PATCH /me (S-AUTH-02, C-AUTH-05)', () => {
  it('GET /me exposes locale and default push preferences', async () => {
    const u = await createUser();
    const me = await (await call('GET', '/me', { headers: await bearer(u) })).json();
    expect(me).toMatchObject({ locale: 'zh-TW', notify_prefs: { announcement: true, activity_open: true } });
    expect((me as { notify_prefs: object }).notify_prefs).not.toHaveProperty('attendance_open');
  });

  it('updates profile fields, locale and merges push preferences', async () => {
    const u = await createUser();
    const headers = await bearer(u);
    const r1 = await call('PATCH', '/me', {
      headers,
      body: { display_name: '  新名字 ', locale: 'en', default_student_no: 'B1234', notify_prefs: { announcement: false } },
    });
    expect(r1.status).toBe(200);
    expect(await r1.json()).toMatchObject({
      display_name: '新名字',
      locale: 'en',
      default_student_no: 'B1234',
      notify_prefs: { announcement: false, activity_open: true },
    });
    const r2 = await call('PATCH', '/me', { headers, body: { notify_prefs: { activity_open: false }, default_student_no: null } });
    expect(await r2.json()).toMatchObject({
      display_name: '新名字',
      default_student_no: null,
      notify_prefs: { announcement: false, activity_open: false },
    });
    // The removed `attendance_open` switch (D-18) from an old client is ignored, not rejected.
    const r3 = await call('PATCH', '/me', { headers, body: { notify_prefs: { attendance_open: false } } });
    expect(r3.status).toBe(200);
    expect((await r3.json<{ notify_prefs: object }>()).notify_prefs).toEqual({ announcement: false, activity_open: false });
  });

  it('validates input', async () => {
    const headers = await bearer(await createUser());
    const empty = await call('PATCH', '/me', { headers, body: {} });
    expect(empty.status).toBe(400);
    const bad = await call('PATCH', '/me', { headers, body: { locale: 'fr' } });
    expect(await bad.json()).toMatchObject({
      error: { code: 'common.errValidation', fields: { locale: 'auth.validation.invalidLocale' } },
    });
    expect((await call('PATCH', '/me', { body: { locale: 'en' } })).status).toBe(401);
  });
});
