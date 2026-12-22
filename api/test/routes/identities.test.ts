/** Sign-in methods and Apple sign-in (SDD §22.15). */
import { afterEach, beforeEach, describe, expect, it } from 'vitest';
import { configDocument } from '../../src/routes/system';
import { call, errCode, testEnv } from '../helpers/app';
import { bearer, createUser } from '../helpers/fixtures';
import { APPLE_NONCE, appleToken, GOOGLE_CLIENT, googleToken, serveProviderKeys } from '../helpers/idTokens';

let restore: () => void = () => undefined;
beforeEach(async () => {
  restore = await serveProviderKeys();
});
afterEach(() => {
  restore();
});

const genv = () => testEnv({ GOOGLE_CLIENT_ID: GOOGLE_CLIENT });
const uniq = () => crypto.randomUUID().slice(0, 8);

describe('sign-up', () => {
  it('e-mail sign-up does not exist (no e-mail is sent); /config says so', async () => {
    const res = await call('POST', '/auth/register', {
      body: {
        email: `x-${uniq()}@example.edu`,
        password: 'long-enough-password-1',
        display_name: 'X',
        turnstile_token: 'XXXX.DUMMY.TOKEN.XXXX',
      },
    });
    expect(res.status).toBe(404);
    const cfg = await (await call('GET', '/config')).json<{ signup_enabled: boolean; apple_enabled: boolean }>();
    expect(cfg).toMatchObject({ signup_enabled: false, apple_enabled: true });
  });
});

describe('POST /auth/apple', () => {
  it('creates an account, then signs the same Apple id in again', async () => {
    const sub = `apple-${uniq()}`;
    const email = `a-${uniq()}@privaterelay.appleid.com`;
    const first = await call('POST', '/auth/apple', {
      body: { credential: await appleToken(sub, email), nonce: APPLE_NONCE, client: 'native', name: '蘋果 使用者' },
    });
    expect(first.status).toBe(201);
    expect((await first.json<{ user: { display_name: string } }>()).user.display_name).toBe('蘋果 使用者');
    const again = await call('POST', '/auth/apple', {
      body: { credential: await appleToken(sub, email), nonce: APPLE_NONCE, client: 'native' },
    });
    expect(again.status).toBe(200);
    expect(await errCode(await call('POST', '/auth/apple', { body: { credential: 'x'.repeat(40), client: 'native' } }))).toBe(
      'auth.errAppleTokenInvalid',
    );
  });
});

describe('Apple nonce (gap review §5)', () => {
  const signIn = async (body: Record<string, unknown>, e?: ReturnType<typeof testEnv>) =>
    call('POST', '/auth/apple', { body: { client: 'native', ...body }, ...(e ? { env: e } : {}) });

  it('refuses a token without its raw nonce, with another nonce, or minted without one', async () => {
    const sub = `apple-${uniq()}`;
    const email = `n-${uniq()}@privaterelay.appleid.com`;
    const token = await appleToken(sub, email);
    expect(await errCode(await signIn({ credential: token }))).toBe('auth.errAppleTokenInvalid');
    expect(await errCode(await signIn({ credential: token, nonce: 'another-nonce-0123456789abcdef' }))).toBe('auth.errAppleTokenInvalid');
    const bare = await appleToken(sub, email, { nonce: null });
    expect(await errCode(await signIn({ credential: bare, nonce: APPLE_NONCE }))).toBe('auth.errAppleTokenInvalid');
    expect(await errCode(await signIn({ credential: bare }))).toBe('auth.errAppleTokenInvalid');
    expect((await signIn({ credential: token, nonce: APPLE_NONCE })).status).toBe(201);
  });

  it('rejects a malformed nonce before checking the token', async () => {
    const res = await signIn({ credential: await appleToken(`apple-${uniq()}`, `m-${uniq()}@x.edu`), nonce: 'bad nonce with spaces!!' });
    expect(res.status).toBe(400);
  });

  it('accepts the web Services ID as an audience and publishes it in /config', async () => {
    const e = testEnv({ APPLE_CLIENT_IDS: 'com.cycleuni.unicou', APPLE_SERVICES_ID: 'com.cycleuni.unicou.web' });
    const token = await appleToken(`apple-${uniq()}`, `w-${uniq()}@privaterelay.appleid.com`, { aud: 'com.cycleuni.unicou.web' });
    expect((await signIn({ credential: token, nonce: APPLE_NONCE, client: 'web' }, e)).status).toBe(201);
    // /config is edge-cached per deploy, so the document is checked directly.
    expect(configDocument(e)).toMatchObject({ apple_enabled: true, apple_services_id: 'com.cycleuni.unicou.web' });
    expect(configDocument(testEnv({ APPLE_CLIENT_IDS: '', APPLE_SERVICES_ID: '' }))).toMatchObject({
      apple_enabled: false,
      apple_services_id: '',
    });
  });

  it('reauth with Apple needs the nonce too', async () => {
    const sub = `apple-${uniq()}`;
    const email = `r-${uniq()}@privaterelay.appleid.com`;
    const first = await signIn({ credential: await appleToken(sub, email), nonce: APPLE_NONCE });
    const { access_token } = await first.json<{ access_token: string }>();
    const reauth = async (body: Record<string, unknown>) =>
      call('POST', '/auth/reauth', {
        body: { provider: 'apple', ...body },
        headers: { Authorization: `Bearer ${access_token}` },
        browser: false,
      });
    expect(await errCode(await reauth({ credential: await appleToken(sub, email) }))).toBe('auth.errAppleTokenInvalid');
    expect((await reauth({ credential: await appleToken(sub, email), nonce: APPLE_NONCE })).status).toBe(200);
  });
});

describe('/me/identities', () => {
  it('lists the methods sign-in created; linking, unlinking and merging are not offered', async () => {
    const u = await createUser();
    const email = u.email;
    const signedIn = await call('POST', '/auth/google', {
      body: { credential: await googleToken(`g-${uniq()}`, email), client: 'native' },
      env: genv(),
    });
    expect(signedIn.status).toBe(200);
    const { access_token } = await signedIn.json<{ access_token: string }>();
    const headers = { Authorization: `Bearer ${access_token}` };
    const methods = await (
      await call('GET', '/me/identities', { headers })
    ).json<{ identities: { provider: string }[]; has_password: boolean }>();
    expect(methods.identities.map((i) => i.provider)).toEqual(['google']);
    expect(methods.has_password).toBe(false);
    // Identity management belongs to UniAuth: these routes do not exist, in either mode.
    const removed: [string, string, unknown?][] = [
      ['POST', '/me/identities/google', { credential: 'x'.repeat(40) }],
      ['POST', '/me/identities/apple', { credential: 'x'.repeat(40) }],
      ['POST', '/me/identities/sso', { email, password: 'whatever-password' }],
      ['DELETE', '/me/identities/google'],
      ['POST', '/me/merge', { merge_token: 'x'.repeat(40) }],
    ];
    for (const [method, path, body] of removed) {
      expect((await call(method, path, { headers, ...(body === undefined ? {} : { body }) })).status, `${method} ${path}`).toBe(404);
    }
    expect((await call('GET', '/me/identities', { headers: await bearer(await createUser()) })).status).toBe(200);
  });
});
