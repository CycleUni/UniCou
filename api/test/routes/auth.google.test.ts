import { d1 } from '../pg';
/** POST /auth/google (Google sign-in, ported from UniBooks) and the verifier in services/accounts/google.ts. */
import { afterEach, beforeAll, describe, expect, it } from 'vitest';
import { _resetGoogleKeyCache, verifyGoogleIdToken, GoogleTokenInvalid, GoogleUnavailable } from '../../src/services/accounts/google';
import { sha256Hex } from '../../src/lib/crypto';
import { googleDisplayName } from '../../src/services/accounts/auth';
import { hashPassword } from '../../src/services/accounts/passwords';
import type { Env } from '../../src/env';
import { configDocument } from '../../src/routes/system';
import { call, errCode, setCookies, testEnv } from '../helpers/app';
import { bearer, createCourse, createUser } from '../helpers/fixtures';
import { mockOutbound } from '../helpers/outbound';

const CLIENT_ID = 'test-client.apps.googleusercontent.com';
const CERTS = 'https://www.googleapis.com/oauth2/v3/certs';
const KID = 'test-kid-1';

let keys: CryptoKeyPair;
let publicJwk: JsonWebKey;

beforeAll(async () => {
  keys = (await crypto.subtle.generateKey(
    { name: 'RSASSA-PKCS1-v1_5', modulusLength: 2048, publicExponent: new Uint8Array([1, 0, 1]), hash: 'SHA-256' },
    true,
    ['sign', 'verify'],
  )) as CryptoKeyPair;
  publicJwk = (await crypto.subtle.exportKey('jwk', keys.publicKey)) as JsonWebKey;
});

let restore: () => void = () => undefined;
afterEach(() => {
  restore();
  _resetGoogleKeyCache();
});

function serveCerts(status = 200) {
  const m = mockOutbound({
    [CERTS]: () =>
      status === 200
        ? Response.json({ keys: [{ ...publicJwk, kid: KID, alg: 'RS256', use: 'sig' }] }, { headers: { 'Cache-Control': 'max-age=600' } })
        : new Response('down', { status }),
  });
  restore = m.restore;
  return m;
}

const b64url = (bytes: Uint8Array | string) => {
  const bin = typeof bytes === 'string' ? bytes : String.fromCharCode(...bytes);
  return btoa(bin).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
};

async function idToken(claims: Record<string, unknown> = {}, header: Record<string, unknown> = {}): Promise<string> {
  const now = Math.floor(Date.now() / 1000);
  const h = b64url(
    new TextEncoder()
      .encode(JSON.stringify({ alg: 'RS256', kid: KID, typ: 'JWT', ...header }))
      .reduce((s, b) => s + String.fromCharCode(b), ''),
  );
  const p = b64url(
    new TextEncoder()
      .encode(
        JSON.stringify({
          iss: 'https://accounts.google.com',
          aud: CLIENT_ID,
          sub: 'google-sub-1',
          email: 'someone@example.edu',
          email_verified: true,
          name: '王小明',
          iat: now,
          exp: now + 3600,
          ...claims,
        }),
      )
      .reduce((s, b) => s + String.fromCharCode(b), ''),
  );
  const sig = new Uint8Array(await crypto.subtle.sign('RSASSA-PKCS1-v1_5', keys.privateKey, new TextEncoder().encode(`${h}.${p}`)));
  return `${h}.${p}.${b64url(sig)}`;
}

const genv = () => testEnv({ GOOGLE_CLIENT_ID: CLIENT_ID });
const signIn = (credential: string, client = 'web', e = genv()) => call('POST', '/auth/google', { body: { credential, client }, env: e });
const uniq = () => crypto.randomUUID().slice(0, 8);

describe('verifyGoogleIdToken', () => {
  it('accepts a correctly signed token for our audience', async () => {
    serveCerts();
    const claims = await verifyGoogleIdToken(await idToken(), CLIENT_ID);
    expect(claims.sub).toBe('google-sub-1');
  });

  it.each([
    ['wrong audience', { aud: 'someone-else' }],
    ['wrong issuer', { iss: 'https://evil.example' }],
    ['expired', { exp: Math.floor(Date.now() / 1000) - 60 }],
    ['issued in the future', { iat: Math.floor(Date.now() / 1000) + 600 }],
    ['no subject', { sub: '' }],
  ])('refuses a token with %s', async (_name, claims) => {
    serveCerts();
    await expect(verifyGoogleIdToken(await idToken(claims), CLIENT_ID)).rejects.toBeInstanceOf(GoogleTokenInvalid);
  });

  it('refuses an unknown key id, a tampered payload and a non-JWT', async () => {
    serveCerts();
    await expect(verifyGoogleIdToken(await idToken({}, { kid: 'other' }), CLIENT_ID)).rejects.toBeInstanceOf(GoogleTokenInvalid);
    const [h, , s] = (await idToken()).split('.');
    const forged = b64url(JSON.stringify({ iss: 'accounts.google.com', aud: CLIENT_ID, sub: 'x', exp: 9_999_999_999 }));
    await expect(verifyGoogleIdToken(`${h}.${forged}.${s}`, CLIENT_ID)).rejects.toBeInstanceOf(GoogleTokenInvalid);
    await expect(verifyGoogleIdToken('nope', CLIENT_ID)).rejects.toBeInstanceOf(GoogleTokenInvalid);
  });

  it('reports Google being unreachable separately from a bad token', async () => {
    serveCerts(500);
    await expect(verifyGoogleIdToken(await idToken(), CLIENT_ID)).rejects.toBeInstanceOf(GoogleUnavailable);
  });
});

describe('POST /auth/google', () => {
  it('is off (503) without GOOGLE_CLIENT_ID', async () => {
    const res = await signIn(await idToken(), 'web', testEnv({ GOOGLE_CLIENT_ID: '' }));
    expect(res.status).toBe(503);
    expect(await errCode(res)).toBe('auth.errGoogleNotConfigured');
  });

  it('creates an activated, passwordless student account on first sign-in (201, web cookies)', async () => {
    serveCerts();
    const email = `g-${uniq()}@Example.edu`;
    const sub = `sub-${uniq()}`;
    const res = await signIn(await idToken({ email, sub }));
    expect(res.status).toBe(201);
    const body = await res.json<{
      user: { email: string; role: string; has_password: boolean; google_linked: boolean; display_name: string };
    }>();
    expect(body.user).toMatchObject({
      email: email.toLowerCase(),
      role: 'student',
      has_password: false,
      google_linked: true,
      display_name: '王小明',
    });
    expect(setCookies(res).has('__Host-uc_at')).toBe(true);
    const row = await d1
      .prepare(
        `SELECT (SELECT subject FROM user_identities WHERE user_id = users.id AND provider = 'google') AS google_id, activated_at, email_verified_at, password_hash FROM users WHERE email = ?`,
      )
      .bind(email.toLowerCase())
      .first<{ google_id: string; activated_at: number; email_verified_at: number; password_hash: string | null }>();
    expect(row).toMatchObject({ google_id: sub, password_hash: null });
    expect(row?.activated_at).toBeGreaterThan(0);

    // Second sign-in: same account, 200.
    const again = await signIn(await idToken({ email, sub }), 'native');
    expect(again.status).toBe(200);
    expect(await again.json()).toHaveProperty('refresh_token');
    const n = await d1.prepare(`SELECT COUNT(*) AS n FROM users WHERE email = ?`).bind(email.toLowerCase()).first<{ n: number }>();
    expect(n?.n).toBe(1);
  });

  it('create_account: false signs in existing accounts only (admin console)', async () => {
    serveCerts();
    const res = await call('POST', '/auth/google', {
      body: {
        credential: await idToken({ email: `none-${uniq()}@example.edu`, sub: `sub-${uniq()}` }),
        client: 'web',
        create_account: false,
      },
      env: genv(),
    });
    expect(res.status).toBe(404);
    expect(await errCode(res)).toBe('auth.errGoogleNoAccount');
  });

  it('links an existing password account and keeps its password', async () => {
    serveCerts();
    const { hash, params } = await hashPassword('correct horse battery');
    const u = await createUser({ email: `p-${uniq()}@example.edu`, role: 'teacher' });
    await d1.prepare(`UPDATE users SET password_hash = ?, password_params = ? WHERE id = ?`).bind(hash, params, u.id).run();
    const sub = `sub-${uniq()}`;
    const res = await signIn(await idToken({ email: u.email, sub }));
    expect(res.status).toBe(200);
    const body = await res.json<{ user: { id: string; role: string; has_password: boolean; google_linked: boolean } }>();
    expect(body.user).toMatchObject({ id: u.id, role: 'teacher', has_password: true, google_linked: true });
  });

  it('signs a linked account in by its Google id even after its address changed', async () => {
    serveCerts();
    const u = await createUser();
    const sub = `sub-${uniq()}`;
    await d1
      .prepare(`INSERT INTO user_identities (provider, subject, user_id, created_at) VALUES ('google', ?, ?, 0)`)
      .bind(sub, u.id)
      .run();
    const res = await signIn(await idToken({ email: `new-${uniq()}@example.edu`, sub }));
    expect(res.status).toBe(200);
    expect((await res.json<{ user: { id: string } }>()).user.id).toBe(u.id);
  });

  it('claims a never-activated account: activates it and drops the password someone else may have set', async () => {
    serveCerts();
    const { hash, params } = await hashPassword('attacker password');
    const u = await createUser({ activated: false, email: `pending-${uniq()}@example.edu` });
    await d1.prepare(`UPDATE users SET password_hash = ?, password_params = ? WHERE id = ?`).bind(hash, params, u.id).run();
    const res = await signIn(await idToken({ email: u.email, sub: `sub-${uniq()}` }));
    expect(res.status).toBe(200);
    const row = await d1
      .prepare(`SELECT activated_at, password_hash FROM users WHERE id = ?`)
      .bind(u.id)
      .first<{ activated_at: number | null; password_hash: string | null }>();
    expect(row?.activated_at).toBeGreaterThan(0);
    expect(row?.password_hash).toBeNull();
  });

  it('claims a roster invitation: same account (no duplicate), enrolment kept, identity linked, expiry cleared', async () => {
    serveCerts();
    const teacher = await createUser({ role: 'teacher' });
    const cid = await createCourse(teacher, { joinCode: null });
    const email = `invited-${uniq()}@example.edu`;
    const add = await call('POST', `/courses/${cid}/members`, { body: { email }, headers: await bearer(teacher) });
    const { user_id } = await add.json<{ user_id: string }>();
    const sub = `sub-${uniq()}`;
    const res = await signIn(await idToken({ email: email.toUpperCase(), sub }));
    expect(res.status).toBe(200); // not 201: no new account
    expect(await res.json()).toMatchObject({ user: { id: user_id } });
    const row = await d1
      .prepare(
        `SELECT activated_at, invite_expires_at, (SELECT COUNT(*) FROM users WHERE email = ?) AS n,
              (SELECT user_id FROM user_identities WHERE provider = 'google' AND subject = ?) AS linked,
              (SELECT status FROM course_members WHERE course_id = ? AND user_id = users.id) AS enrolment
         FROM users WHERE id = ?`,
      )
      .bind(email, sub, cid, user_id)
      .first();
    expect(row).toMatchObject({ invite_expires_at: null, n: 1, linked: user_id, enrolment: 'active' });
    expect(row?.activated_at).toBeGreaterThan(0);
  });

  it('an expired invitation is not claimed: it is deleted with its enrolment and a fresh account is made', async () => {
    serveCerts();
    const teacher = await createUser({ role: 'teacher' });
    const cid = await createCourse(teacher, { joinCode: null });
    const email = `expired-${uniq()}@example.edu`;
    const { user_id } = await (
      await call('POST', `/courses/${cid}/members`, { body: { email }, headers: await bearer(teacher) })
    ).json<{ user_id: string }>();
    await d1
      .prepare(`UPDATE users SET invite_expires_at = ? WHERE id = ?`)
      .bind(Date.now() - 1000, user_id)
      .run();
    const res = await signIn(await idToken({ email, sub: `sub-${uniq()}` }));
    expect(res.status).toBe(201);
    const body = await res.json<{ user: { id: string } }>();
    expect(body.user.id).not.toBe(user_id);
    const gone = await d1
      .prepare(`SELECT (SELECT COUNT(*) FROM users WHERE id = ?1) AS u, (SELECT COUNT(*) FROM course_members WHERE user_id = ?1) AS cm`)
      .bind(user_id)
      .first();
    expect(gone).toEqual({ u: 0, cm: 0 });
  });

  it('an unverified Google address never claims an invitation', async () => {
    serveCerts();
    const u = await createUser({ activated: false, email: `pending-${uniq()}@example.edu` });
    const res = await signIn(await idToken({ email: u.email, sub: `sub-${uniq()}`, email_verified: false }));
    expect(await errCode(res)).toBe('auth.errGoogleEmailUnverified');
    const row = await d1.prepare(`SELECT activated_at FROM users WHERE id = ?`).bind(u.id).first();
    expect(row).toEqual({ activated_at: null });
  });

  it('refuses an address whose account is linked to another Google account (409)', async () => {
    serveCerts();
    const u = await createUser();
    await d1
      .prepare(`INSERT INTO user_identities (provider, subject, user_id, created_at) VALUES ('google', ?, ?, 0)`)
      .bind(`sub-${uniq()}`, u.id)
      .run();
    const res = await signIn(await idToken({ email: u.email, sub: `other-${uniq()}` }));
    expect(res.status).toBe(409);
    expect(await errCode(res)).toBe('auth.errGoogleAccountMismatch');
    const extra = (await res.json<{ error: { rebind_token?: string; email?: string; methods?: string[] } }>()).error;
    expect(extra.rebind_token).toEqual(expect.any(String));
    expect(extra.email).toBe(u.email);
    expect(extra.methods).toEqual(['google']);
  });

  it('refuses unverified Google addresses, banned accounts and bad tokens', async () => {
    serveCerts();
    const unverified = await signIn(await idToken({ email: `u-${uniq()}@example.edu`, email_verified: false }));
    expect(unverified.status).toBe(403);
    expect(await errCode(unverified)).toBe('auth.errGoogleEmailUnverified');

    const banned = await createUser({ banned: true });
    const b = await signIn(await idToken({ email: banned.email, sub: `sub-${uniq()}` }));
    expect(b.status).toBe(403);
    expect(await errCode(b)).toBe('auth.errAccountDisabled');

    const bad = await signIn(await idToken({ aud: 'other-app' }));
    expect(bad.status).toBe(401);
    expect(await errCode(bad)).toBe('auth.errGoogleTokenInvalid');
  });

  it('answers 503 when Google keys are unreachable', async () => {
    serveCerts(502);
    const res = await signIn(await idToken());
    expect(res.status).toBe(503);
    expect(await errCode(res)).toBe('auth.errGoogleNotConfigured');
  });

  it('reauth: the Google identity of this account passes, another one is refused (403)', async () => {
    serveCerts();
    const first = await signIn(await idToken({ sub: 'reauth-sub-1', email: `r1-${uniq()}@example.edu` }), 'native');
    const { access_token } = await first.json<{ access_token: string }>();
    const auth = { Authorization: `Bearer ${access_token}` };
    const reauth = async (sub: string) =>
      call('POST', '/auth/reauth', {
        body: { provider: 'google', credential: await idToken({ sub, email: `x-${uniq()}@example.edu` }) },
        headers: auth,
        env: genv(),
        browser: false,
      });
    const other = await reauth('someone-else');
    expect(other.status).toBe(403);
    expect(await errCode(other)).toBe('auth.errReauthWrongAccount');
    const ok = await reauth('reauth-sub-1');
    expect(ok.status).toBe(200);
    expect((await ok.json<{ access_token: string }>()).access_token).not.toBe(access_token);
  });

  it('an admin signed in with Google needs nothing more when two-step verification is required', async () => {
    serveCerts();
    const admin = await createUser({ role: 'admin' });
    const env = testEnv({ GOOGLE_CLIENT_ID: CLIENT_ID, ADMIN_PASSKEY_REQUIRED: '1' });
    const res = await signIn(await idToken({ sub: `admin-${uniq()}`, email: admin.email }), 'native', env);
    const { access_token } = await res.json<{ access_token: string }>();
    expect((await call('GET', '/admin/overview', { headers: { Authorization: `Bearer ${access_token}` }, env })).status).toBe(200);
  });

  it('reauth with a password on a Google-only account answers 409 auth.errNoPassword', async () => {
    const u = await createUser();
    const res = await call('POST', '/auth/reauth', {
      body: { provider: 'sso', password: 'whatever' },
      headers: await bearer(u),
      browser: false,
    });
    expect(res.status).toBe(409);
    expect(await errCode(res)).toBe('auth.errNoPassword');
  });

  it('nonce: a token minted with one needs its raw value', async () => {
    serveCerts();
    const raw = 'google-nonce-0123456789abcdefghijklmnop';
    const hashed = await sha256Hex(raw);
    const sub = `nonce-${uniq()}`;
    const email = `n-${uniq()}@example.edu`;
    const send = (credential: string, nonce?: string) =>
      call('POST', '/auth/google', { body: { credential, client: 'native', ...(nonce ? { nonce } : {}) }, env: genv() });
    expect(await errCode(await send(await idToken({ sub, email, nonce: hashed })))).toBe('auth.errGoogleTokenInvalid');
    expect(await errCode(await send(await idToken({ sub, email, nonce: hashed }), `${raw}x`))).toBe('auth.errGoogleTokenInvalid');
    expect((await send(await idToken({ sub, email, nonce: hashed }), raw)).status).toBe(201);
    // App versions from before nonces (and a platform that drops it): a token without one still signs in.
    expect((await send(await idToken({ sub, email }))).status).toBe(200);
    expect((await send(await idToken({ sub, email }), raw)).status).toBe(200);
  });

  it('/config exposes the public client id', async () => {
    const res = await call('GET', '/config', { env: genv() });
    expect(await res.json()).toMatchObject({ google_client_id: CLIENT_ID, google_enabled: true });
  });

  it('/config: with an account center Google is offered there, without a client id of our own', () => {
    const google = (vars: Partial<Env>) => {
      const { google_client_id, google_enabled } = configDocument(testEnv({ GOOGLE_CLIENT_ID: '', ...vars }));
      return { google_client_id, google_enabled };
    };
    expect(google({ AUTH_BACKEND: 'uniauth', ACCOUNT_CENTER_URL: 'https://cycleuni.test/account/' })).toEqual({
      google_client_id: '',
      google_enabled: true,
    });
    expect(google({ AUTH_BACKEND: 'local' })).toEqual({ google_client_id: '', google_enabled: false });
  });
});

describe('googleDisplayName', () => {
  it('prefers the full name, then given + family, then the mailbox, capped at 50 characters', () => {
    const base = { iss: '', aud: '', sub: 's', exp: 0 };
    expect(googleDisplayName({ ...base, name: '  Ada   Lovelace ' }, 'a@x.edu')).toBe('Ada Lovelace');
    expect(googleDisplayName({ ...base, given_name: 'Ada', family_name: 'L' }, 'a@x.edu')).toBe('Ada L');
    expect(googleDisplayName(base, 'ada.l@x.edu')).toBe('ada.l');
    expect(Array.from(googleDisplayName({ ...base, name: '字'.repeat(80) }, 'a@x.edu'))).toHaveLength(50);
  });
});

describe('POST /auth/rebind', () => {
  /** An account linked to Google [oldSub] (and a password when [password]), and the 409 a new Google identity gets. */
  async function conflict(opts: { password?: string; role?: 'admin' } = {}) {
    serveCerts();
    const oldSub = `old-${uniq()}`;
    const newSub = `new-${uniq()}`;
    const u = await createUser(opts.role ? { role: opts.role } : {});
    if (opts.password) {
      const { hash, params } = await hashPassword(opts.password);
      await d1.prepare(`UPDATE users SET password_hash = ?, password_params = ? WHERE id = ?`).bind(hash, params, u.id).run();
    }
    await d1
      .prepare(`INSERT INTO user_identities (provider, subject, user_id, created_at) VALUES ('google', ?, ?, 0)`)
      .bind(oldSub, u.id)
      .run();
    const res = await signIn(await idToken({ email: u.email, sub: newSub }));
    expect(res.status).toBe(409);
    const { rebind_token, methods } = (await res.json<{ error: { rebind_token: string; methods: string[] } }>()).error;
    return { u, oldSub, newSub, token: rebind_token, methods };
  }
  const rebind = (body: Record<string, unknown>, e = genv()) =>
    call('POST', '/auth/rebind', { body: { client: 'native', ...body }, env: e });
  const subjects = async (userId: string) =>
    (
      await d1.prepare(`SELECT subject FROM user_identities WHERE user_id = ? AND provider = 'google'`).bind(userId).all<{
        subject: string;
      }>()
    ).results.map((r) => r.subject);

  it('replaces the Google identity once the old Google account proves the account, and signs in', async () => {
    const { u, oldSub, newSub, token } = await conflict();
    const res = await rebind({
      rebind_token: token,
      proof: { provider: 'google', credential: await idToken({ email: u.email, sub: oldSub }) },
    });
    expect(res.status).toBe(200);
    const body = await res.json<{ access_token: string; user: { id: string } }>();
    expect(body.user.id).toBe(u.id);
    expect(body.access_token).toEqual(expect.any(String));
    expect(await subjects(u.id)).toEqual([newSub]);
    // The new Google account now signs in directly.
    expect((await signIn(await idToken({ email: u.email, sub: newSub }), 'native')).status).toBe(200);
  });

  it('two-step verification: an admin who proves the switch with Google passes, with the password not until confirming with Google', async () => {
    const env = testEnv({ GOOGLE_CLIENT_ID: CLIENT_ID, ADMIN_PASSKEY_REQUIRED: '1' });
    const overview = (token: string) => call('GET', '/admin/overview', { headers: { Authorization: `Bearer ${token}` }, env });
    const tokenOf = async (res: Response) => (await res.json<{ access_token: string }>()).access_token;

    const a = await conflict({ role: 'admin' });
    const google = { provider: 'google', credential: await idToken({ email: a.u.email, sub: a.oldSub }) };
    expect((await overview(await tokenOf(await rebind({ rebind_token: a.token, proof: google }, env)))).status).toBe(200);

    const b = await conflict({ role: 'admin', password: 'correct horse battery' });
    const proof = { provider: 'sso', password: 'correct horse battery' };
    const session = await tokenOf(await rebind({ rebind_token: b.token, proof }, env));
    expect(await errCode(await overview(session))).toBe('auth.errSecondFactorEnrolRequired');
    const confirmed = await call('POST', '/auth/reauth', {
      body: { provider: 'google', credential: await idToken({ email: b.u.email, sub: b.newSub }) },
      headers: { Authorization: `Bearer ${session}` },
      env,
      browser: false,
    });
    expect((await overview(await tokenOf(confirmed))).status).toBe(200);
  });

  it('web: the switch signs in with the session cookies, no tokens in the body', async () => {
    const { u, oldSub, newSub, token } = await conflict();
    const res = await rebind({
      client: 'web',
      rebind_token: token,
      proof: { provider: 'google', credential: await idToken({ email: u.email, sub: oldSub }) },
    });
    expect(res.status).toBe(200);
    const cookies = setCookies(res);
    expect(cookies.get('__Host-uc_at')).toMatch(/HttpOnly/i);
    expect(cookies.get('__Secure-uc_rt')).toMatch(/Path=\/api\/v1\/auth\//);
    const body = await res.json<Record<string, unknown>>();
    expect(body).not.toHaveProperty('access_token');
    expect(body).not.toHaveProperty('refresh_token');
    expect(body.user).toMatchObject({ id: u.id });
    expect(await subjects(u.id)).toEqual([newSub]);
  });

  it('web: refused from an origin that is not the app', async () => {
    const { u, oldSub, token } = await conflict();
    const res = await call('POST', '/auth/rebind', {
      body: {
        client: 'web',
        rebind_token: token,
        proof: { provider: 'google', credential: await idToken({ email: u.email, sub: oldSub }) },
      },
      headers: { Origin: 'https://evil.example', 'Sec-Fetch-Site': 'cross-site' },
      env: genv(),
    });
    expect(res.status).toBeGreaterThanOrEqual(400);
    expect(setCookies(res).has('__Host-uc_at')).toBe(false);
    expect(await subjects(u.id)).toEqual([oldSub]);
  });

  it('accepts the account password as proof and lists it among the methods', async () => {
    const { u, newSub, token, methods } = await conflict({ password: 'correct horse battery' });
    expect(methods.sort()).toEqual(['google', 'sso']);
    const res = await rebind({ rebind_token: token, proof: { provider: 'sso', password: 'correct horse battery' } });
    expect(res.status).toBe(200);
    expect(await subjects(u.id)).toEqual([newSub]);
  });

  it('refuses a proof that is not the account: the new Google account itself, another account, a wrong password', async () => {
    const { u, oldSub, newSub, token } = await conflict({ password: 'right password' });
    const self = await rebind({
      rebind_token: token,
      proof: { provider: 'google', credential: await idToken({ email: u.email, sub: newSub }) },
    });
    expect(self.status).toBe(403);
    expect(await errCode(self)).toBe('auth.errReauthWrongAccount');
    const wrong = await rebind({ rebind_token: token, proof: { provider: 'sso', password: 'nope nope' } });
    expect(await errCode(wrong)).toBe('auth.errInvalidCredentials');
    expect(await subjects(u.id)).toEqual([oldSub]);
  });

  it('refuses a forged or stale token', async () => {
    const { u, oldSub, token } = await conflict();
    const proof = { provider: 'google', credential: await idToken({ email: u.email, sub: oldSub }) };
    const forged = await rebind({ rebind_token: `${token.slice(0, -4)}AAAA`, proof });
    expect(forged.status).toBe(400);
    expect(await errCode(forged)).toBe('auth.errRebindTokenInvalid');
    // The account's Google identity changed since the offer: the token no longer applies.
    await d1
      .prepare(`UPDATE user_identities SET subject = ? WHERE user_id = ? AND provider = 'google'`)
      .bind(`changed-${uniq()}`, u.id)
      .run();
    const stale = await rebind({ rebind_token: token, proof });
    expect(await errCode(stale)).toBe('auth.errRebindTokenInvalid');
  });

  it('refuses when the new Google identity was linked elsewhere in the meantime', async () => {
    const { u, oldSub, newSub, token } = await conflict();
    const other = await createUser();
    await d1
      .prepare(`INSERT INTO user_identities (provider, subject, user_id, created_at) VALUES ('google', ?, ?, 0)`)
      .bind(newSub, other.id)
      .run();
    const res = await rebind({
      rebind_token: token,
      proof: { provider: 'google', credential: await idToken({ email: u.email, sub: oldSub }) },
    });
    expect(res.status).toBe(409);
    expect(await errCode(res)).toBe('auth.errGoogleAccountMismatch');
    expect(await subjects(u.id)).toEqual([oldSub]);
  });
});
