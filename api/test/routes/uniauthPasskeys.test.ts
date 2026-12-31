import { d1 } from '../pg';
/** With AUTH_BACKEND=uniauth the passkeys are UniAuth's; UniCou lists, renames, removes and adds them through the RPC. */
import { describe, expect, it, vi } from 'vitest';
import { toBase64Url } from '../../src/lib/crypto';
import { POLICY } from '../../src/lib/policy';
import type { UniAuthRpc } from '../../src/lib/uniauth';
import { configDocument } from '../../src/routes/system';
import { APP_ORIGIN, call, errCode, testEnv } from '../helpers/app';
import { bearer, createUser } from '../helpers/fixtures';

const CENTER = 'https://cycleuni.com/account/';
const withAuth = (rpc: Partial<UniAuthRpc>) =>
  testEnv({ AUTH_BACKEND: 'uniauth', ACCOUNT_CENTER_URL: CENTER, UNICOU_AUTH: rpc as unknown as UniAuthRpc });
const ok = <T>(data: T) => ({ ok: true as const, data });
const origin = { Origin: APP_ORIGIN };

describe('GET /config passkeys', () => {
  it('names UniAuth and the account centre, or the local setup', () => {
    expect(configDocument(testEnv({ AUTH_BACKEND: 'uniauth', ACCOUNT_CENTER_URL: CENTER })).passkeys).toEqual({
      provider: 'uniauth',
      manage_url: CENTER,
    });
    expect(configDocument(testEnv()).passkeys).toEqual({ provider: 'local', manage_url: '' });
  });
});

describe('passkeys with UniAuth accounts', () => {
  it('lists UniAuth’s passkeys newest first, in the local response shape', async () => {
    const user = await createUser();
    const listPasskeys = vi.fn().mockResolvedValue(
      ok({
        passkeys: [
          { id: 'a', name: 'Old', deviceType: 'singleDevice', backedUp: false, createdAt: 1, lastUsedAt: null },
          { id: 'b', name: 'New', deviceType: 'multiDevice', backedUp: true, createdAt: 2, lastUsedAt: 5 },
        ],
      }),
    );
    const res = await call('GET', '/me/passkeys', { headers: await bearer(user), env: withAuth({ listPasskeys }) });
    expect(listPasskeys).toHaveBeenCalledWith({ userId: user.id });
    expect((await res.json<{ results: { id: string; created_at: number; last_used_at: number | null }[] }>()).results).toEqual([
      { id: 'b', name: 'New', created_at: 2, last_used_at: 5, device_type: 'multiDevice', backed_up: true },
      { id: 'a', name: 'Old', created_at: 1, last_used_at: null, device_type: 'singleDevice', backed_up: false },
    ]);
  });

  it('asks UniAuth for registration options with the browser origin, and refuses a foreign one', async () => {
    const user = await createUser();
    const passkeyRegistrationOptions = vi.fn().mockResolvedValue(ok({ challengeId: 'c1', options: { challenge: 'x' } }));
    const env = withAuth({ passkeyRegistrationOptions });
    const res = await call('POST', '/me/passkeys/register/options', { headers: { ...(await bearer(user)), ...origin }, env });
    expect(await res.json()).toEqual({ challenge_id: 'c1', options: { challenge: 'x' } });
    expect(passkeyRegistrationOptions).toHaveBeenCalledWith({ userId: user.id, origin: APP_ORIGIN });

    passkeyRegistrationOptions.mockClear();
    const bad = await call('POST', '/me/passkeys/register/options', {
      headers: { ...(await bearer(user)), Origin: 'https://evil.example' },
      env,
    });
    expect(await errCode(bad)).toBe('common.errForbiddenOrigin');
    expect(passkeyRegistrationOptions).not.toHaveBeenCalled();
  });

  it('verifies a registration through UniAuth with the name and the person’s language', async () => {
    const user = await createUser();
    const verifyPasskeyRegistration = vi.fn().mockResolvedValue(ok({ id: 'k1', name: 'Mac' }));
    const res = await call('POST', '/me/passkeys/register/verify', {
      headers: { ...(await bearer(user)), ...origin },
      env: withAuth({ verifyPasskeyRegistration }),
      body: { challenge_id: 'c1', response: { id: 'cred' }, name: ' Mac ' },
    });
    expect(res.status).toBe(201);
    expect(await res.json()).toEqual({ id: 'k1', name: 'Mac' });
    expect(verifyPasskeyRegistration).toHaveBeenCalledWith(
      expect.objectContaining({ userId: user.id, challengeId: 'c1', origin: APP_ORIGIN, name: 'Mac' }),
    );
  });

  it('shows a failed ceremony as UniCou’s auth.errPasskeyInvalid', async () => {
    const user = await createUser();
    const verifyPasskeyRegistration = vi.fn().mockResolvedValue({ ok: false, code: 'auth.errPasskeyFailed' });
    const res = await call('POST', '/me/passkeys/register/verify', {
      headers: { ...(await bearer(user)), ...origin },
      env: withAuth({ verifyPasskeyRegistration }),
      body: { challenge_id: 'c1', response: { id: 'cred' } },
    });
    expect(await errCode(res)).toBe('auth.errPasskeyInvalid');
  });

  it('renames and removes through UniAuth', async () => {
    const user = await createUser();
    const renamePasskey = vi.fn().mockResolvedValue(ok({ id: 'k1', name: 'Work' }));
    const deletePasskey = vi.fn().mockResolvedValue(ok({ status: 'deleted' }));
    const env = withAuth({ renamePasskey, deletePasskey });
    const headers = await bearer(user);
    const renamed = await call('PATCH', '/me/passkeys/k1', { headers, env, body: { name: ' Work ' } });
    expect(await renamed.json()).toEqual({ id: 'k1', name: 'Work' });
    expect(renamePasskey).toHaveBeenCalledWith({ userId: user.id, id: 'k1', name: 'Work' });
    const removed = await call('DELETE', '/me/passkeys/k1', { headers, env });
    expect(removed.status).toBe(204);
    expect(deletePasskey).toHaveBeenCalledWith({ userId: user.id, id: 'k1' });
  });

  it('passes UniAuth’s refusal of the last sign-in method through, and wants a recent sign-in', async () => {
    const user = await createUser();
    const deletePasskey = vi.fn().mockResolvedValue({ ok: false, code: 'auth.errLastSignInMethod' });
    const env = withAuth({ deletePasskey });
    expect(await errCode(await call('DELETE', '/me/passkeys/k1', { headers: await bearer(user), env }))).toBe('auth.errLastSignInMethod');
    const stale = await bearer(user, { authTime: Math.floor(Date.now() / 1000) - 86_400 });
    expect(await errCode(await call('DELETE', '/me/passkeys/k1', { headers: stale, env }))).toBe('auth.errRecentSignInRequired');
    expect(deletePasskey).toHaveBeenCalledTimes(1);
  });
});

describe('confirming identity with a passkey (UniAuth accounts)', () => {
  const clientData = (from: string) => toBase64Url(new TextEncoder().encode(JSON.stringify({ type: 'webauthn.get', origin: from })));
  const assertion = (from: string) => ({
    id: 'cred',
    rawId: 'cred',
    type: 'public-key',
    response: { clientDataJSON: clientData(from), authenticatorData: 'a', signature: 's' },
  });

  it('takes a challenge from UniAuth and has it check the answer on the origin it ran on', async () => {
    const user = await createUser();
    const passkeyLoginOptions = vi.fn().mockResolvedValue(ok({ challengeId: 'c9', options: { challenge: 'x' } }));
    const reauthProof = vi.fn().mockResolvedValue(ok({ user: { id: user.id, emailVerified: true, tokenVersion: 0 } }));
    const env = withAuth({ passkeyLoginOptions, reauthProof });
    const headers = await bearer(user);
    const options = await call('POST', '/auth/reauth/passkey/options', { headers, env });
    expect(await options.json()).toEqual({ challenge_id: 'c9', options: { challenge: 'x' } });

    const android = 'android:apk-key-hash:bvzWYVGyKkFg1rz6ALT7HyakTKxLmxivOEOmzzTt_Wk';
    for (const [sent, signed, expected] of [
      [origin, APP_ORIGIN, APP_ORIGIN],
      [{}, android, android],
      [{}, 'https://cycleuni.com', 'https://cycleuni.com'],
      // Without a browser, a web origin in the signed data is not taken for one: UniAuth compares and refuses.
      [{}, 'https://evil.example', 'https://cycleuni.com'],
    ] as const) {
      reauthProof.mockClear();
      const res = await call('POST', '/auth/reauth', {
        headers: { ...(await bearer(user)), ...sent },
        browser: false,
        env,
        body: { provider: 'passkey', challenge_id: 'c9', response: assertion(signed) },
      });
      expect(res.status).toBe(200);
      expect(reauthProof).toHaveBeenCalledWith({
        userId: user.id,
        proof: { type: 'passkey', challengeId: 'c9', response: assertion(signed), origin: expected },
      });
    }
  });

  it('refuses another account’s passkey and a foreign page, and keeps the session', async () => {
    const user = await createUser();
    const reauthProof = vi.fn().mockResolvedValue({ ok: false, code: 'auth.errPasskeyFailed', status: 401 });
    const env = withAuth({ reauthProof });
    const body = { provider: 'passkey', challenge_id: 'c9', response: assertion(APP_ORIGIN) };
    const headers = { ...(await bearer(user)), ...origin };
    expect(await errCode(await call('POST', '/auth/reauth', { headers, env, body }))).toBe('auth.errPasskeyInvalid');
    expect((await call('GET', '/me', { headers })).status).toBe(200);
    // Refused ones count, as wrong passwords do.
    const limited = { ...env, RATE_LIMIT_IN_TEST: '1' };
    for (let i = 0; i < POLICY.REAUTH_FAIL_LIMIT.limit; i++) await call('POST', '/auth/reauth', { headers, env: limited, body });
    reauthProof.mockClear();
    expect((await call('POST', '/auth/reauth', { headers, env: limited, body })).status).toBe(429);
    expect(reauthProof).not.toHaveBeenCalled();
    const foreign = { ...(await bearer(user)), Origin: 'https://evil.example' };
    expect((await call('POST', '/auth/reauth', { headers: foreign, env, body })).status).toBe(403);
    expect(reauthProof).not.toHaveBeenCalled();
  });

  it('adds a passkey from the apps, which send no Origin', async () => {
    const user = await createUser();
    const passkeyRegistrationOptions = vi.fn().mockResolvedValue(ok({ challengeId: 'c1', options: {} }));
    const verifyPasskeyRegistration = vi.fn().mockResolvedValue(ok({ id: 'k1', name: 'Phone' }));
    const env = withAuth({ passkeyRegistrationOptions, verifyPasskeyRegistration });
    const headers = await bearer(user);
    expect((await call('POST', '/me/passkeys/register/options', { headers, env, browser: false })).status).toBe(200);
    expect(passkeyRegistrationOptions).toHaveBeenCalledWith({ userId: user.id, origin: 'https://cycleuni.com' });
    const android = 'android:apk-key-hash:K-pj-ecQSGlCY8HTUmU9QZpQT0Et9TZhmvg1KtEkRRU';
    const res = await call('POST', '/me/passkeys/register/verify', {
      headers,
      env,
      browser: false,
      body: { challenge_id: 'c1', response: { id: 'cred', response: { clientDataJSON: clientData(android) } } },
    });
    expect(res.status).toBe(201);
    expect(verifyPasskeyRegistration).toHaveBeenCalledWith(expect.objectContaining({ origin: android }));
  });
});

describe('renaming and removing a local passkey', () => {
  it('renames the caller’s own and answers 404 for another person’s', async () => {
    const me = await createUser();
    const other = await createUser();
    await d1
      .prepare('INSERT INTO user_passkeys (id, user_id, name, public_key, counter, created_at) VALUES (?, ?, ?, ?, 0, 1)')
      .bind('pk-mine', me.id, 'Before', 'AQID')
      .run();
    const mine = await call('PATCH', '/me/passkeys/pk-mine', { headers: await bearer(me), body: { name: ' After ' } });
    expect(await mine.json()).toEqual({ id: 'pk-mine', name: 'After' });
    const theirs = await call('PATCH', '/me/passkeys/pk-mine', { headers: await bearer(other), body: { name: 'x' } });
    expect(theirs.status).toBe(404);
  });

  it('removing one by its id takes only the caller’s own away', async () => {
    const me = await createUser();
    const other = await createUser();
    await d1
      .prepare('INSERT INTO user_passkeys (id, user_id, name, public_key, counter, created_at) VALUES (?, ?, ?, ?, 0, 1)')
      .bind('pk-kept', me.id, 'Mine', 'AQID')
      .run();
    const left = async () => (await d1.prepare('SELECT id FROM user_passkeys WHERE user_id = ?').bind(me.id).all()).results;
    const recorded = async () =>
      (await d1.prepare(`SELECT actor_id FROM audit_events WHERE action = 'auth.passkey_remove' AND target_id = 'pk-kept'`).all()).results;
    await call('DELETE', '/me/passkeys/pk-kept', { headers: await bearer(other) });
    expect(await left()).toEqual([{ id: 'pk-kept' }]);
    // Nothing was removed, so nothing is recorded as removed.
    expect(await recorded()).toEqual([]);
    expect((await call('DELETE', '/me/passkeys/pk-kept', { headers: await bearer(me) })).status).toBe(204);
    expect(await left()).toEqual([]);
    expect(await recorded()).toEqual([{ actor_id: me.id }]);
  });
});
