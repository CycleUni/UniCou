import { d1 } from '../pg';
/** With AUTH_BACKEND=uniauth the account (password, e-mail, sign-in methods, deletion) belongs to UniAuth. */
import { describe, expect, it, vi } from 'vitest';
import type { UniAuthRpc } from '../../src/lib/uniauth';
import { configDocument } from '../../src/routes/system';
import { call, errCode, testEnv } from '../helpers/app';
import { bearer, createUser } from '../helpers/fixtures';

const CENTER = 'https://cycleuni.com/account/';
const uniauth = (over: Parameters<typeof testEnv>[0] = {}) => testEnv({ AUTH_BACKEND: 'uniauth', ACCOUNT_CENTER_URL: CENTER, ...over });

describe('GET /config: sign-up and password reset pages', () => {
  it.each([CENTER, 'https://cycleuni.com/account', ' https://cycleuni.com/account// '])('derives them from %j', (url) => {
    expect(configDocument(uniauth({ ACCOUNT_CENTER_URL: url }))).toMatchObject({
      signup_enabled: true,
      register_url: 'https://cycleuni.com/account/register',
    });
  });

  it.each([
    ['local accounts', { AUTH_BACKEND: 'local', ACCOUNT_CENTER_URL: CENTER }],
    ['no account centre configured', { AUTH_BACKEND: 'uniauth', ACCOUNT_CENTER_URL: '' }],
  ])('offers neither with %s', (_name, over) => {
    expect(configDocument(testEnv(over))).toMatchObject({ signup_enabled: false, register_url: '' });
  });
});

const REFUSED: [string, string, unknown?][] = [
  ['DELETE', '/me'],
  // The admin second step is not UniCou's with UniAuth accounts (the CycleUni sign-in carries the passkey); the passkeys
  // themselves are listed, renamed, removed and added through UniCou (test/routes/uniauthPasskeys.test.ts).
  ['POST', '/me/second-factor/options'],
  ['POST', '/me/second-factor/verify', { challenge_id: 'c', response: {} }],
];

describe.each(REFUSED)('%s %s', (method, path, body) => {
  const send = (headers: Record<string, string>, e = uniauth()) =>
    call(method, path, { headers, env: e, ...(body === undefined ? {} : { body }) });

  it('is refused with UniAuth accounts, without asking for a fresh sign-in first, and changes nothing', async () => {
    const user = await createUser();
    // An old sign-in: the local flow would answer errRecentSignInRequired, which a UniAuth account cannot satisfy here.
    const res = await send(await bearer(user, { authTime: Math.floor(Date.now() / 1000) - 86_400 }));
    expect(res.status).toBe(409);
    expect(await errCode(res)).toBe('auth.errManagedByAccountCenter');
    const row = await d1.prepare('SELECT deleted_at FROM users WHERE id = ?').bind(user.id).first();
    expect(row).toEqual({ deleted_at: null });
  });

  it('still needs a signed-in caller', async () => {
    expect((await send({})).status).toBe(401);
  });

  it('is not refused with local accounts', async () => {
    const res = await send(await bearer(await createUser()), testEnv());
    const text = await res.text();
    expect(text).not.toContain('auth.errManagedByAccountCenter');
  });
});

describe('what stays UniCou’s with UniAuth accounts', () => {
  it('reading the sign-in methods (from UniAuth) and signing out of every UniCou session', async () => {
    const user = await createUser();
    const headers = await bearer(user);
    const getAuthState = vi.fn().mockResolvedValue({
      ok: true,
      data: { user: { id: user.id, hasPassword: true }, identities: [{ provider: 'google', email: 'g@example.com', createdAt: 5 }] },
    });
    const e = uniauth({ UNICOU_AUTH: { getAuthState } as unknown as UniAuthRpc });
    const res = await call('GET', '/me/identities', { headers, env: e });
    expect(await res.json()).toEqual({ identities: [{ provider: 'google', email: 'g@example.com', created_at: 5 }], has_password: true });
    expect(getAuthState).toHaveBeenCalledWith({ userId: user.id });
    expect((await call('POST', '/auth/logout-all', { headers, env: e })).status).toBe(204);
  });

  it('names the school account whose password confirms a person with no CycleUni password, and takes that password', async () => {
    const user = await createUser();
    const headers = await bearer(user);
    const school = { provider: 'sso', email: 's1@school.edu', createdAt: 5, schoolPassword: true };
    const answer = (hasPassword: boolean, identity: object) =>
      vi.fn().mockResolvedValue({ ok: true, data: { user: { id: user.id, hasPassword }, identities: [identity] } });
    const get = async (getAuthState: ReturnType<typeof answer>) =>
      (await call('GET', '/me/identities', { headers, env: uniauth({ UNICOU_AUTH: { getAuthState } as unknown as UniAuthRpc }) })).json();
    expect(await get(answer(false, school))).toMatchObject({ has_password: false, school_password: { email: 's1@school.edu' } });
    // Their own CycleUni password comes first, and a school that signs in on its own page offers no field here.
    expect(await get(answer(true, school))).not.toHaveProperty('school_password');
    expect(await get(answer(false, { ...school, schoolPassword: undefined }))).not.toHaveProperty('school_password');

    for (const [code, status] of [
      ['auth.errSchoolUnreachable', 503],
      ['common.errThrottled', 429],
    ] as const) {
      const reauthProof = vi.fn().mockResolvedValue({ ok: false, code, status });
      const res = await call('POST', '/auth/reauth', {
        headers,
        env: uniauth({ UNICOU_AUTH: { reauthProof } as unknown as UniAuthRpc }),
        body: { provider: 'sso', password: 'school-password' },
      });
      expect(res.status).toBe(status);
      expect(await res.json()).toMatchObject({ error: { code } });
      expect(reauthProof).toHaveBeenCalledWith({ userId: user.id, proof: { type: 'password', password: 'school-password' } });
    }
  });

  it('an account UniAuth does not have (a school sign-in) has no methods to offer', async () => {
    const getAuthState = vi.fn().mockResolvedValue({ ok: false, code: 'common.errNotFound', status: 404 });
    const res = await call('GET', '/me/identities', {
      headers: await bearer(await createUser()),
      env: uniauth({ UNICOU_AUTH: { getAuthState } as unknown as UniAuthRpc }),
    });
    expect(await res.json()).toEqual({ identities: [], has_password: false });
  });
});
