/** Admin second factor with passkeys (SDD §22.16). WebAuthn verification is stubbed: it needs a real authenticator. */
import { afterEach, describe, expect, it } from 'vitest';
import { uuidv7 } from '../../src/lib/ids';
import { webauthn } from '../../src/services/accounts/passkeys';
import { call, errCode, testEnv } from '../helpers/app';
import { bearer, createUser } from '../helpers/fixtures';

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

  it('ADMIN_PASSKEY_REQUIRED: admins enrol first and keep at least one', async () => {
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
