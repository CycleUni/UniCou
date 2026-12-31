import { d1 } from '../pg';
/** Admin two-step verification, local accounts (SDD §22.16). WebAuthn verification is stubbed: it needs a real authenticator. */
import { afterEach, describe, expect, it } from 'vitest';
import { uuidv7 } from '../../src/lib/ids';
import { POLICY } from '../../src/lib/policy';
import { startProviderSession } from '../../src/services/accounts/auth';
import { hashPassword } from '../../src/services/accounts/passwords';
import { webauthn } from '../../src/services/accounts/passkeys';
import { findUserById } from '../../src/services/accounts/users';
import { call, errCode, testEnv } from '../helpers/app';
import { bearer, createUser, type TestUser } from '../helpers/fixtures';

const real = { ...webauthn };
afterEach(() => Object.assign(webauthn, real));

function stubVerifiers(credentialId: string) {
  webauthn.verifyRegistrationResponse = (() =>
    Promise.resolve({
      verified: true,
      registrationInfo: { credential: { id: credentialId, publicKey: new Uint8Array([1, 2, 3]), counter: 0, transports: ['internal'] } },
    })) as unknown as typeof webauthn.verifyRegistrationResponse;
  webauthn.verifyAuthenticationResponse = (() =>
    Promise.resolve({ verified: true, authenticationInfo: { newCounter: 1 } })) as unknown as typeof webauthn.verifyAuthenticationResponse;
}

async function register(h: Record<string, string>, credentialId: string) {
  const opts = await (await call('POST', '/me/passkeys/register/options', { headers: h })).json<{ challenge_id: string }>();
  return call('POST', '/me/passkeys/register/verify', {
    headers: h,
    body: { challenge_id: opts.challenge_id, response: { id: credentialId, response: {} }, name: '我的 MacBook' },
  });
}

async function passSecondFactor(h: Record<string, string>, credentialId: string) {
  const opts = await (await call('POST', '/me/second-factor/options', { headers: h })).json<{ challenge_id: string }>();
  return call('POST', '/me/second-factor/verify', {
    headers: h,
    body: { challenge_id: opts.challenge_id, response: { id: credentialId, response: {} } },
  });
}

describe('admin second factor', () => {
  it('an admin with a passkey passes it once per sign-in session', async () => {
    const admin = await createUser({ role: 'admin' });
    const fam = uuidv7();
    const h = await bearer(admin, { fam });
    expect((await call('GET', '/admin/overview', { headers: h })).status).toBe(200);
    const cred = `cred-${uuidv7()}`;
    stubVerifiers(cred);
    expect((await register(h, cred)).status).toBe(201);
    expect(
      (await (await call('GET', '/me/passkeys', { headers: h })).json<{ results: { name: string }[] }>()).results.map((p) => p.name),
    ).toEqual(['我的 MacBook']);

    expect(await errCode(await call('GET', '/admin/overview', { headers: h }))).toBe('auth.errSecondFactorRequired');
    expect((await passSecondFactor(h, cred)).status).toBe(200);
    expect((await call('GET', '/admin/overview', { headers: h })).status).toBe(200);
    // Another sign-in session asks again.
    expect(await errCode(await call('GET', '/admin/overview', { headers: await bearer(admin) }))).toBe('auth.errSecondFactorRequired');
  });

  it('a challenge answers once; a foreign credential is refused', async () => {
    const admin = await createUser({ role: 'admin' });
    const h = await bearer(admin);
    const cred = `cred-${uuidv7()}`;
    stubVerifiers(cred);
    await register(h, cred);
    const opts = await (await call('POST', '/me/second-factor/options', { headers: h })).json<{ challenge_id: string }>();
    const body = { challenge_id: opts.challenge_id, response: { id: cred, response: {} } };
    expect((await call('POST', '/me/second-factor/verify', { headers: h, body })).status).toBe(200);
    expect(await errCode(await call('POST', '/me/second-factor/verify', { headers: h, body }))).toBe('auth.errPasskeyChallenge');
    const again = await (await call('POST', '/me/second-factor/options', { headers: h })).json<{ challenge_id: string }>();
    expect(
      await errCode(
        await call('POST', '/me/second-factor/verify', {
          headers: h,
          body: { challenge_id: again.challenge_id, response: { id: 'someone-else', response: {} } },
        }),
      ),
    ).toBe('auth.errPasskeyInvalid');
  });

  it('ADMIN_PASSKEY_REQUIRED: a password-only admin adds a passkey first and keeps the last one', async () => {
    const e = testEnv({ ADMIN_PASSKEY_REQUIRED: '1' });
    const admin = await createUser({ role: 'admin' });
    const h = await bearer(admin);
    expect(await errCode(await call('GET', '/admin/overview', { headers: h, env: e }))).toBe('auth.errSecondFactorEnrolRequired');
    const cred = `cred-${uuidv7()}`;
    stubVerifiers(cred);
    await register(h, cred);
    expect(await errCode(await call('DELETE', `/me/passkeys/${cred}`, { headers: h, env: e }))).toBe('auth.errPasskeyLast');
    // Teachers are not asked.
    const teacher = await createUser({ role: 'teacher' });
    expect((await call('GET', '/me/passkeys', { headers: await bearer(teacher), env: e })).status).toBe(200);
  });
});

describe('how the session was signed in (local accounts)', () => {
  const required = { ADMIN_PASSKEY_REQUIRED: '1', GOOGLE_CLIENT_ID: 'test.apps.googleusercontent.com' };
  const PASSWORD = 'correct horse battery';
  interface Tokens {
    access_token: string;
    refresh_token: string;
  }
  const header = (token: string) => ({ Authorization: `Bearer ${token}` });
  const overview = (token: string, on = true) =>
    call('GET', '/admin/overview', { headers: header(token), env: testEnv(on ? required : { ADMIN_PASSKEY_REQUIRED: '0' }) });

  async function admin(opts: { passkey?: boolean; linked?: 'google' | 'school' } = {}): Promise<TestUser> {
    const u = await createUser({ role: 'admin' });
    const { hash, params } = await hashPassword(PASSWORD);
    await d1.prepare('UPDATE users SET password_hash = ?, password_params = ? WHERE id = ?').bind(hash, params, u.id).run();
    if (opts.passkey)
      await d1
        .prepare("INSERT INTO user_passkeys (id, user_id, public_key, name, created_at) VALUES (?, ?, 'AA', 'Key', 1)")
        .bind(`pk-${u.id}`, u.id)
        .run();
    if (opts.linked)
      await d1
        .prepare('INSERT INTO user_identities (provider, subject, user_id, created_at) VALUES (?, ?, ?, 0)')
        .bind(opts.linked, `sub-${u.id}`, u.id)
        .run();
    return u;
  }
  async function withPassword(u: TestUser): Promise<Tokens> {
    const res = await call('POST', '/auth/login', { body: { email: u.email, password: PASSWORD, client: 'native' } });
    expect(res.status).toBe(200);
    return res.json<Tokens>();
  }
  /** What the Google, Apple and school routes do once the provider's proof is verified. */
  async function withProvider(u: TestUser, provider: 'google' | 'apple' | 'school'): Promise<Tokens> {
    const row = await findUserById(testEnv(), u.id);
    if (row === null) throw new Error('no user');
    const { session } = await startProviderSession(testEnv(), row, { provider, created: false, client: 'native' }, {});
    return { access_token: session.accessToken, refresh_token: session.refreshToken };
  }

  it.each(['google', 'apple', 'school'] as const)('required: %s opens the admin API, with or without a passkey', async (provider) => {
    for (const passkey of [false, true]) {
      const s = await withProvider(await admin({ passkey }), provider);
      expect((await overview(s.access_token)).status).toBe(200);
    }
  });

  it('required: a password alone does not; with a passkey, the passkey is asked for', async () => {
    expect(await errCode(await overview((await withPassword(await admin())).access_token))).toBe('auth.errSecondFactorEnrolRequired');
    const u = await admin({ passkey: true });
    const s = await withPassword(u);
    expect(await errCode(await overview(s.access_token))).toBe('auth.errSecondFactorRequired');
    stubVerifiers(`pk-${u.id}`);
    expect((await passSecondFactor(header(s.access_token), `pk-${u.id}`)).status).toBe(200);
    expect((await overview(s.access_token)).status).toBe(200);
  });

  it('not required: an admin with a passkey is asked for it after Google too, and can answer', async () => {
    const u = await admin({ passkey: true });
    const s = await withProvider(u, 'google');
    expect(await errCode(await overview(s.access_token, false))).toBe('auth.errSecondFactorRequired');
    stubVerifiers(`pk-${u.id}`);
    expect((await passSecondFactor(header(s.access_token), `pk-${u.id}`)).status).toBe(200);
    expect((await overview(s.access_token, false)).status).toBe(200);
    expect((await overview((await withPassword(await admin())).access_token, false)).status).toBe(200);
  });

  it('a refreshed session keeps it until the time limit', async () => {
    const u = await admin();
    const s = await withProvider(u, 'google');
    const res = await call('POST', '/auth/refresh', { body: { refresh_token: s.refresh_token } });
    const next = await res.json<Tokens>();
    expect((await overview(next.access_token)).status).toBe(200);
    await d1
      .prepare('UPDATE session_second_factors SET verified_at = ? WHERE user_id = ?')
      .bind(Date.now() - POLICY.SECOND_FACTOR_TTL - 60_000, u.id)
      .run();
    expect(await errCode(await overview(next.access_token))).toBe('auth.errSecondFactorEnrolRequired');
  });

  it('re-entering the password keeps how the session was opened, and adds nothing to a password session', async () => {
    const u = await admin();
    const reauth = async (s: Tokens) =>
      (
        await call('POST', '/auth/reauth', { body: { provider: 'sso', password: PASSWORD }, headers: header(s.access_token) })
      ).json<Tokens>();
    expect((await overview((await reauth(await withProvider(u, 'google'))).access_token)).status).toBe(200);
    expect(await errCode(await overview((await reauth(await withPassword(u))).access_token))).toBe('auth.errSecondFactorEnrolRequired');
  });

  it('the last passkey can go once Google is linked (and offered); not for a school link', async () => {
    const remove = async (u: TestUser, over = {}) =>
      call('DELETE', `/me/passkeys/pk-${u.id}`, { headers: await bearer(u), env: testEnv({ ...required, ...over }) });
    expect((await remove(await admin({ passkey: true, linked: 'google' }))).status).toBe(204);
    expect(await errCode(await remove(await admin({ passkey: true, linked: 'google' }), { GOOGLE_CLIENT_ID: '' }))).toBe(
      'auth.errPasskeyLast',
    );
    expect(await errCode(await remove(await admin({ passkey: true, linked: 'school' })))).toBe('auth.errPasskeyLast');
  });
});

describe('confirming identity with a local passkey', () => {
  const answer = (challenge_id: string, id: string) => ({
    provider: 'passkey',
    challenge_id,
    response: { id, response: { clientDataJSON: 'x', authenticatorData: 'y', signature: 'z' } },
  });
  const challenge = async (h: Record<string, string>) =>
    (await (await call('POST', '/auth/reauth/passkey/options', { headers: h })).json<{ challenge_id: string }>()).challenge_id;

  it('opens a fresh session that has passed the second step, once per challenge', async () => {
    const admin = await createUser({ role: 'admin' });
    const h = await bearer(admin);
    const cred = `cred-${uuidv7()}`;
    stubVerifiers(cred);
    await register(h, cred);
    const id = await challenge(h);
    const res = await call('POST', '/auth/reauth', { headers: h, body: answer(id, cred) });
    expect(res.status).toBe(200);
    const fresh = { Authorization: `Bearer ${(await res.json<{ access_token: string }>()).access_token}` };
    expect((await call('GET', '/admin/overview', { headers: fresh })).status).toBe(200);
    const again = { ...(await bearer(admin)) };
    expect(await errCode(await call('POST', '/auth/reauth', { headers: again, body: answer(id, cred) }))).toBe('auth.errPasskeyChallenge');
  });

  it('is only the account’s own: another’s passkey is refused and none is offered without one', async () => {
    const [me, other] = [await createUser(), await createUser()];
    const mine = `cred-${uuidv7()}`;
    stubVerifiers(mine);
    await register(await bearer(me), mine);
    const theirs = `cred-${uuidv7()}`;
    stubVerifiers(theirs);
    await register(await bearer(other), theirs);
    const h = await bearer(me);
    const res = await call('POST', '/auth/reauth', { headers: h, body: answer(await challenge(h), theirs) });
    expect(await errCode(res)).toBe('auth.errPasskeyInvalid');
    expect(await errCode(await call('POST', '/auth/reauth/passkey/options', { headers: await bearer(await createUser()) }))).toBe(
      'auth.errSecondFactorEnrolRequired',
    );
  });
});
