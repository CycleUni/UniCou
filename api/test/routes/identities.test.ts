/** Sign-in methods, Apple sign-in, linking and merging accounts (SDD §22.15). */
import { env } from 'cloudflare:workers';
import { afterEach, beforeEach, describe, expect, it } from 'vitest';
import { configDocument } from '../../src/routes/system';
import { hashPassword } from '../../src/services/accounts/passwords';
import { call, errCode, testEnv } from '../helpers/app';
import { addMember, bearer, createCourse, createUser } from '../helpers/fixtures';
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
  it('links Google to an existing account, lists methods, refuses removing the last one', async () => {
    const u = await createUser();
    const h = await bearer(u);
    const link = await call('POST', '/me/identities/google', {
      headers: h,
      body: { credential: await googleToken(`g-${uniq()}`, u.email) },
      env: genv(),
    });
    expect(await link.json()).toEqual({ status: 'linked' });
    const methods = await (
      await call('GET', '/me/identities', { headers: h })
    ).json<{ identities: { provider: string }[]; has_password: boolean }>();
    expect(methods.identities.map((i) => i.provider)).toEqual(['google']);
    expect(methods.has_password).toBe(false);
    // Google is this account's only way in: it cannot be removed.
    expect(await errCode(await call('DELETE', '/me/identities/google', { headers: h }))).toBe('auth.errLastSignInMethod');
  });

  it('a method owned by another account offers a merge; merging moves its courses and retires it', async () => {
    const teacher = await createUser({ role: 'teacher' });
    const cid = await createCourse(teacher);
    const a = await createUser();
    const h = await bearer(a);
    // B: an Apple-created account enrolled in a course.
    const sub = `apple-${uniq()}`;
    const bEmail = `b-${uniq()}@example.edu`;
    const b = await (
      await call('POST', '/auth/apple', { body: { credential: await appleToken(sub, bEmail), nonce: APPLE_NONCE, client: 'native' } })
    ).json<{
      user: { id: string };
    }>();
    await addMember(cid, { id: b.user.id }, 'student', 1);

    const offer = await call('POST', '/me/identities/apple', {
      headers: h,
      body: { credential: await appleToken(sub, bEmail), nonce: APPLE_NONCE },
    });
    expect(offer.status).toBe(409);
    const body = await offer.json<{ error: { code: string; merge_token: string; other: { course_count: number; email: string } } }>();
    expect(body.error).toMatchObject({ code: 'auth.errIdentityTaken', other: { course_count: 1, email: bEmail } });

    const merged = await call('POST', '/me/merge', { headers: h, body: { merge_token: body.error.merge_token } });
    expect(await merged.json()).toEqual({ moved_courses: 1 });
    // A now has the course and the Apple method; B is gone and its address is free.
    expect((await call('GET', `/courses/${cid}`, { headers: h })).status).toBe(200);
    const again = await call('POST', '/auth/apple', {
      body: { credential: await appleToken(sub, bEmail), nonce: APPLE_NONCE, client: 'native' },
    });
    expect((await again.json<{ user: { id: string } }>()).user.id).toBe(a.id);
    const row = await env.UNICOU_DB.prepare('SELECT deleted_at, email FROM users WHERE id = ?')
      .bind(b.user.id)
      .first<{ deleted_at: number | null; email: string }>();
    expect(row?.deleted_at).not.toBeNull();
    expect(row?.email).toMatch(/^merged\+/);
    // A token is single-account: reusing it now fails.
    expect(await errCode(await call('POST', '/me/merge', { headers: h, body: { merge_token: body.error.merge_token } }))).toBe(
      'auth.errMergeTokenInvalid',
    );
  });

  it('school-SSO stand-in: wrong passwords for one target e-mail lock after 5 failures, across different signed-in users', async () => {
    const target = await createUser();
    const e = testEnv({ RATE_LIMIT_IN_TEST: '1', UNICOU_LIMIT_10_PER_MIN: { limit: () => Promise.resolve({ success: true }) } });
    const guess = async (headers: Record<string, string>) =>
      call('POST', '/me/identities/sso', { headers, body: { email: target.email, password: 'wrong-guess-1' }, env: e });
    const a = await bearer(await createUser());
    const b = await bearer(await createUser());
    for (let i = 0; i < 5; i++) expect(await errCode(await guess(i % 2 === 0 ? a : b))).toBe('auth.errInvalidCredentials');
    const blocked = await guess(a);
    expect(blocked.status).toBe(429);
    expect((await guess(b)).status).toBe(429);
  });

  it('school-SSO stand-in: proving another password account offers the merge; a shared course is merged', async () => {
    const teacher = await createUser({ role: 'teacher' });
    const cid = await createCourse(teacher);
    const a = await createUser();
    const pw = await hashPassword('b-secret-password-1');
    const b = await createUser({ passwordHash: pw.hash });
    await env.UNICOU_DB.prepare('UPDATE users SET password_params = ? WHERE id = ?').bind(pw.params, b.id).run();
    await addMember(cid, a, 'student', 1);
    await addMember(cid, b, 'student', 2);
    const h = await bearer(a);
    expect(await errCode(await call('POST', '/me/identities/sso', { headers: h, body: { email: b.email, password: 'wrong' } }))).toBe(
      'auth.errInvalidCredentials',
    );
    const offer = await call('POST', '/me/identities/sso', { headers: h, body: { email: b.email, password: 'b-secret-password-1' } });
    expect(offer.status, await offer.clone().text()).toBe(409);
    const token = (await offer.json<{ error: { merge_token: string } }>()).error.merge_token;
    expect(await (await call('POST', '/me/merge', { headers: h, body: { merge_token: token } })).json()).toEqual({ moved_courses: 1 });
    const rows = await env.UNICOU_DB.prepare("SELECT user_id FROM course_members WHERE course_id = ? AND course_role = 'student'")
      .bind(cid)
      .all();
    expect(rows.results).toEqual([{ user_id: a.id }]);
  });

  it('the school account is one per account: bound → refused to bind another; unbinding needs another method', async () => {
    const pw = await hashPassword('a-secret-password-1');
    const a = await createUser({ passwordHash: pw.hash });
    await env.UNICOU_DB.prepare('UPDATE users SET password_params = ? WHERE id = ?').bind(pw.params, a.id).run();
    const h = await bearer(a);
    const other = await hashPassword('c-secret-password-1');
    const c = await createUser({ passwordHash: other.hash });
    await env.UNICOU_DB.prepare('UPDATE users SET password_params = ? WHERE id = ?').bind(other.params, c.id).run();
    expect(
      await errCode(await call('POST', '/me/identities/sso', { headers: h, body: { email: c.email, password: 'c-secret-password-1' } })),
    ).toBe('auth.errMergeProviderConflict');
    // Only the school account: cannot unbind it.
    expect(await errCode(await call('DELETE', '/me/identities/sso', { headers: h }))).toBe('auth.errLastSignInMethod');
    // With Google linked, unbinding removes the password.
    await call('POST', '/me/identities/google', {
      headers: h,
      body: { credential: await googleToken(`g-${uniq()}`, a.email) },
      env: genv(),
    });
    await env.UNICOU_DB.prepare(`INSERT INTO device_tokens (token, user_id, platform, created_at, updated_at) VALUES (?, ?, 'ios', 1, 1)`)
      .bind(`dev-${a.id}`, a.id)
      .run();
    expect((await call('DELETE', '/me/identities/sso', { headers: h })).status).toBe(204);
    expect(await env.UNICOU_DB.prepare(`SELECT 1 FROM device_tokens WHERE user_id = ?`).bind(a.id).first()).toBeNull();
    // Password gone and every session ended (token_version bumped).
    const row = await env.UNICOU_DB.prepare('SELECT password_hash FROM users WHERE id = ?')
      .bind(a.id)
      .first<{ password_hash: string | null }>();
    expect(row?.password_hash).toBeNull();
    expect((await call('GET', '/me/identities', { headers: h })).status).toBe(401);
  });
});
