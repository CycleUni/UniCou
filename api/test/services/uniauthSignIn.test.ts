import { d1 } from '../pg';
import { createExecutionContext, waitOnExecutionContext } from 'cloudflare:test';
import { describe, expect, it, vi } from 'vitest';
import type { UniAuthRpc, UniAuthUser } from '../../src/lib/uniauth';
import { app } from '../../src/app';
import { call, errCode, testEnv } from '../helpers/app';
import { bearer, createCourse, createSchool, createUser } from '../helpers/fixtures';
import { POLICY } from '../../src/lib/policy';

const au = (over: Partial<UniAuthUser> = {}): UniAuthUser => ({
  id: 'ua-user-1',
  email: 'ua1@example.com',
  emailVerified: true,
  username: null,
  displayName: 'Ua One',
  givenName: null,
  familyName: null,
  avatarUrl: null,
  locale: 'en',
  tokenVersion: 0,
  profileVersion: 1,
  hasPassword: true,
  passkeyRequired: false,
  ...over,
});

/** A UNICOU_AUTH that records what UniCou sent and answers with [result]. */
function fakeAuth(result: unknown) {
  const sent: { method: string; input: unknown }[] = [];
  const answer = (method: string) => (input: unknown) => {
    sent.push({ method, input });
    return Promise.resolve(result);
  };
  const rpc = { signInWithIdToken: answer('signInWithIdToken') } as unknown as UniAuthRpc;
  return { rpc, sent, env: testEnv({ AUTH_BACKEND: 'uniauth', UNICOU_AUTH: rpc }) };
}
const body = { credential: 'id-token-0123456789-abcdef', client: 'web' };

describe('AUTH_BACKEND=uniauth', () => {
  it('the e-mail and password sign-in does not exist, there or in production', async () => {
    const f = fakeAuth({ ok: true, data: { user: au() } });
    const password = { email: 'ua1@example.com', password: 'whatever-pw', client: 'native' };
    expect((await call('POST', '/auth/login', { body: password, browser: false, env: f.env })).status).toBe(404);
    const local = testEnv({ ENVIRONMENT: 'production', APP_ORIGINS: '', UNICOU_AUTH: f.rpc });
    // Over https: production refuses a plain http request before it reaches the route.
    const ctx = createExecutionContext();
    const init = { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify(password) };
    expect((await app.request('https://unicou.app/api/v1/auth/login', init, local, ctx)).status).toBe(404);
    await waitOnExecutionContext(ctx);
    expect(f.sent).toHaveLength(0);
  });

  it('UniAuth verifies the sign-in, a mirror row is made and a session starts', async () => {
    const f = fakeAuth({ ok: true, data: { user: au() } });
    const res = await call('POST', '/auth/google', { body, env: f.env });
    expect(res.status).toBe(201);
    expect(await res.json()).toMatchObject({ user: { id: 'ua-user-1', email: 'ua1@example.com', role: 'student' } });
    const row = await d1
      .prepare('SELECT display_name, locale, password_hash, activated_at FROM users WHERE id = ?')
      .bind('ua-user-1')
      .first();
    expect(row).toMatchObject({ display_name: 'Ua One', locale: 'en', password_hash: null });
    expect(row?.activated_at).not.toBeNull();
  });

  it("an account set to Hong Kong Chinese in UniAuth signs in with UniCou's Traditional Chinese", async () => {
    const f = fakeAuth({ ok: true, data: { user: au({ id: 'ua-hk', email: 'hk@example.com', locale: 'zh-HK' }) } });
    const res = await call('POST', '/auth/google', { body: body, env: f.env });
    expect(res.status).toBe(201);
    const row = await d1.prepare('SELECT locale FROM users WHERE id = ?').bind('ua-hk').first();
    expect(row).toMatchObject({ locale: 'zh-TW' });
    // and a later sign-in, after the language changed there, keeps it valid here too
    const again = fakeAuth({ ok: true, data: { user: au({ id: 'ua-hk', email: 'hk@example.com', locale: 'zh-HK', displayName: 'HK' }) } });
    expect((await call('POST', '/auth/google', { body: body, env: again.env })).status).toBe(200);
  });

  it('a second sign-in refreshes the mirror instead of duplicating it', async () => {
    await call('POST', '/auth/google', { body, env: fakeAuth({ ok: true, data: { user: au() } }).env });
    const res = await call('POST', '/auth/google', {
      body,
      env: fakeAuth({ ok: true, data: { user: au({ displayName: 'Renamed' }) } }).env,
    });
    expect(res.status).toBe(200);
    const rows = await d1.prepare("SELECT display_name FROM users WHERE id = 'ua-user-1'").all();
    expect(rows.results).toEqual([{ display_name: 'Renamed' }]);
  });

  it('a username set, changed or cleared in UniAuth follows on the next sign-in; a name another account holds is not taken', async () => {
    const login = (user: UniAuthUser) => call('POST', '/auth/google', { body, env: fakeAuth({ ok: true, data: { user } }).env });
    const username = async () =>
      (await d1.prepare("SELECT username FROM users WHERE id = 'ua-user-1'").first<{ username: string | null }>())?.username;
    await login(au());
    expect(await username()).toBeNull();
    await login(au({ username: 'first_name' }));
    expect(await username()).toBe('first_name');
    await login(au({ username: 'second_name' }));
    expect(await username()).toBe('second_name');
    await login(au({ username: null }));
    expect(await username()).toBeNull();
    // Another UniCou account already holds the name: the sign-in still works and the old value stays.
    const other = await createUser({ role: 'student' });
    await d1.prepare('UPDATE users SET username = ? WHERE id = ?').bind('taken_name', other.id).run();
    expect((await login(au({ username: 'taken_name' }))).status).toBe(200);
    expect(await username()).toBeNull();
  });

  it('the picture and who sees it are stored at the first sign-in and follow every change', async () => {
    const login = (over: Partial<ReturnType<typeof au>>) =>
      call('POST', '/auth/google', { body, env: fakeAuth({ ok: true, data: { user: au(over) } }).env });
    const [one, two] = ['https://lh3.googleusercontent.com/a/one=s96-c', 'https://lh3.googleusercontent.com/a/two=s96-c'];
    for (const [sent, avatar_url, avatar_visibility] of [
      [{ avatarUrl: null, picture: one, avatarVisibility: 'friends' }, one, 'friends'],
      [{ avatarUrl: two, picture: two, avatarVisibility: 'everyone' }, two, 'everyone'],
      [{ avatarUrl: null, picture: two, avatarVisibility: 'self' }, two, 'self'],
      [{ avatarUrl: null, picture: null, avatarVisibility: 'self' }, null, 'self'],
      // A UniAuth from before the choice sends only what everyone may see; a choice added there later is nobody else's here.
      [{ avatarUrl: one }, one, 'everyone'],
      [{ avatarUrl: null, picture: one, avatarVisibility: 'class' as 'self' }, one, 'self'],
    ] as const) {
      const res = await login(sent);
      expect(await d1.prepare("SELECT avatar_url, avatar_visibility FROM users WHERE id = 'ua-user-1'").first()).toEqual({
        avatar_url,
        avatar_visibility,
      });
      expect(await res.json()).toMatchObject({ user: { avatar_url } }); // its owner always sees it
    }
  });

  it('POST /me/sync pulls name, address, language and username from the account centre at once; unreachable or locked changes nothing', async () => {
    const user = await createUser({ email: 'sync-before@example.com' });
    const headers = await bearer(user);
    const sync = (check: unknown, backend = 'uniauth') =>
      call('POST', '/me/sync', {
        headers,
        env: testEnv({ AUTH_BACKEND: backend, UNICOU_AUTH: { checkSession: () => Promise.resolve(check) } as unknown as UniAuthRpc }),
      });
    const row = () =>
      d1
        .prepare('SELECT email, display_name, locale, username, avatar_url FROM users WHERE id = ?')
        .bind(user.id)
        .first<Record<string, unknown>>();
    const changed = au({
      id: user.id,
      email: 'sync-after@example.com',
      displayName: 'Changed Name',
      locale: 'zh-TW',
      username: 'changed_name',
      avatarUrl: 'https://lh3.googleusercontent.com/a/new=s96-c',
    });

    // Locked or unknown there: nothing is written.
    expect((await sync({ ok: true, data: { status: 'locked', tokenVersion: 1, consentsOutdated: false } })).status).toBe(200);
    expect((await sync({ ok: false, code: 'common.errUnavailable' })).status).toBe(200);
    expect((await row())?.email).toBe('sync-before@example.com');

    // Local accounts (AUTH_BACKEND=local): the account centre is not asked.
    expect(
      (await sync({ ok: true, data: { status: 'ok', tokenVersion: 1, consentsOutdated: false, user: changed } }, 'local')).status,
    ).toBe(200);
    expect((await row())?.email).toBe('sync-before@example.com');

    const res = await sync({ ok: true, data: { status: 'ok', tokenVersion: 1, consentsOutdated: false, user: changed } });
    expect(res.status).toBe(200);
    expect(await row()).toEqual({
      email: 'sync-after@example.com',
      display_name: 'Changed Name',
      locale: 'zh-TW',
      username: 'changed_name',
      avatar_url: 'https://lh3.googleusercontent.com/a/new=s96-c',
    });
    expect(await res.json()).toMatchObject({
      email: 'sync-after@example.com',
      display_name: 'Changed Name',
      username: 'changed_name',
      avatar_url: 'https://lh3.googleusercontent.com/a/new=s96-c',
    });
  });

  it("UniAuth's refusals pass through; unknown codes become 503", async () => {
    const bad = await call('POST', '/auth/google', {
      body,
      env: fakeAuth({ ok: false, code: 'auth.errInvalidCredentials', status: 401 }).env,
    });
    expect(bad.status).toBe(401);
    expect(await errCode(bad)).toBe('auth.errInvalidCredentials');
    const odd = await call('POST', '/auth/google', { body, env: fakeAuth({ ok: false, code: 'auth.errSomethingNew', status: 400 }).env });
    expect(odd.status).toBe(503);
  });

  it('an account UniAuth has restricted is told so, not that the service is down', async () => {
    const extra = { kind: 'suspension', reasonCode: 'spam', publicNote: null, expiresAt: 1_900_000_000_000, appealUrl: null };
    const res = await call('POST', '/auth/google', {
      body,
      env: fakeAuth({ ok: false, code: 'auth.errAccountRestricted', status: 403, extra }).env,
    });
    expect(res.status).toBe(403);
    expect(await errCode(res)).toBe('auth.errAccountDisabled');
    const google = await call('POST', '/auth/google', {
      body,
      env: fakeAuth({ ok: false, code: 'auth.errEmailUnverified', status: 403 }).env,
    });
    expect(await errCode(google)).toBe('auth.errEmailNotVerified');
  });

  it('a ban kept in UniCou still blocks a sign-in UniAuth accepted', async () => {
    const u = await createUser({ email: 'banned@example.com' });
    await d1.prepare('UPDATE users SET is_banned = 1 WHERE id = ?').bind(u.id).run();
    const res = await call('POST', '/auth/google', {
      body,
      env: fakeAuth({ ok: true, data: { user: au({ id: u.id, email: 'banned@example.com' }) } }).env,
    });
    expect(res.status).toBe(403);
    expect(await errCode(res)).toBe('auth.errAccountDisabled');
  });

  it('a pending local invitation with the same e-mail but another id is refused, not merged', async () => {
    const u = await createUser({ email: 'pending@example.com' });
    await d1.prepare('UPDATE users SET activated_at = NULL WHERE id = ?').bind(u.id).run();
    const res = await call('POST', '/auth/google', {
      body,
      env: fakeAuth({ ok: true, data: { user: au({ id: 'ua-pending', email: 'pending@example.com' }) } }).env,
    });
    expect(res.status).toBe(409);
  });

  it('Google: forwards the ID token; the first sign-in answers 201', async () => {
    const f = fakeAuth({ ok: true, data: { user: au({ id: 'ua-g-1', email: 'g1@example.com' }) } });
    const res = await call('POST', '/auth/google', {
      body: { credential: 'id-token-0123456789-abcdef', nonce: 'n'.repeat(20), client: 'web' },
      env: f.env,
    });
    expect(res.status).toBe(201);
    expect(f.sent[0]).toMatchObject({
      method: 'signInWithIdToken',
      input: { provider: 'google', credential: 'id-token-0123456789-abcdef' },
    });
    const again = await call('POST', '/auth/google', {
      body: { credential: 'id-token-0123456789-abcdef', nonce: 'n'.repeat(20), client: 'web' },
      env: f.env,
    });
    expect(again.status).toBe(200);
  });

  it('Apple: forwards the name whole and in its two parts', async () => {
    const f = fakeAuth({ ok: true, data: { user: au({ id: 'ua-a-1', email: 'a1@example.com' }) } });
    const names = { name: '王小明', given_name: '小明', family_name: '王' };
    const res = await call('POST', '/auth/apple', {
      body: { credential: 'id-token-0123456789-abcdef', nonce: 'n'.repeat(20), ...names, client: 'web' },
      env: f.env,
    });
    expect(res.status).toBe(201);
    expect(f.sent[0]).toMatchObject({ input: { provider: 'apple', name: '王小明', givenName: '小明', familyName: '王' } });
  });

  it('default stays local: the binding is not called', async () => {
    const f = fakeAuth({ ok: true, data: { user: au() } });
    const password = { email: 'ua1@example.com', password: 'whatever-pw', client: 'web' };
    const res = await call('POST', '/auth/login', { body: password, env: testEnv({ UNICOU_AUTH: f.rpc }) });
    expect(f.sent).toHaveLength(0);
    expect(res.status).toBe(401);
  });

  it('an invitation gets its id from UniAuth, and that person signing in claims the same row', async () => {
    const teacher = await createUser({ role: 'teacher' });
    const cid = await createCourse(teacher, { joinCode: null });
    const createInvite = vi.fn().mockResolvedValue({ ok: true, data: { userId: 'ua-invited-1', created: true, activated: false } });
    const inviteEnv = testEnv({ AUTH_BACKEND: 'uniauth', UNICOU_AUTH: { createInvite } as unknown as UniAuthRpc });
    const add = await call('POST', `/courses/${cid}/members`, {
      body: { email: 'invitee@example.edu' },
      headers: await bearer(teacher),
      env: inviteEnv,
    });
    expect(add.status).toBeLessThan(300);
    expect(createInvite).toHaveBeenCalledWith(expect.objectContaining({ email: 'invitee@example.edu' }));
    expect(await add.json()).toMatchObject({ user_id: 'ua-invited-1' });

    const f = fakeAuth({ ok: true, data: { user: au({ id: 'ua-invited-1', email: 'invitee@example.edu' }) } });
    const res = await call('POST', '/auth/google', { body: body, env: f.env });
    expect(res.status).toBe(200);
    const row = await d1
      .prepare(
        "SELECT activated_at, invite_expires_at, (SELECT COUNT(*) FROM users WHERE email = 'invitee@example.edu') AS n, (SELECT COUNT(*) FROM course_members WHERE user_id = 'ua-invited-1') AS m FROM users WHERE id = 'ua-invited-1'",
      )
      .first<{ activated_at: number | null; invite_expires_at: number | null; n: number; m: number }>();
    expect(row?.activated_at).toBeGreaterThan(0);
    expect(row).toMatchObject({ invite_expires_at: null, n: 1, m: 1 });
  });

  it('Google mismatch: the rebind offer comes back in snake_case, and /auth/rebind goes through UniAuth', async () => {
    const offer = fakeAuth({
      ok: false,
      code: 'auth.errGoogleAccountMismatch',
      status: 409,
      extra: { rebindToken: 'tok-123', email: 'x@example.com', methods: ['password'] },
    });
    const res = await call('POST', '/auth/google', { body: { credential: 'id-token-0123456789-abcdef', client: 'web' }, env: offer.env });
    expect(res.status).toBe(409);
    expect(await res.json()).toMatchObject({
      error: { code: 'auth.errGoogleAccountMismatch', rebind_token: 'tok-123', methods: ['password'] },
    });

    const rebind = vi.fn().mockResolvedValue({ ok: true, data: { user: au({ id: 'ua-rebind', email: 'rb@example.com' }) } });
    const rbEnv = testEnv({ AUTH_BACKEND: 'uniauth', UNICOU_AUTH: { rebind } as unknown as UniAuthRpc });
    const done = await call('POST', '/auth/rebind', {
      body: { rebind_token: 'r'.repeat(30), proof: { provider: 'sso', password: 'pw-1234567' }, client: 'web' },
      env: rbEnv,
    });
    expect(done.status).toBe(200);
    expect(rebind).toHaveBeenCalledWith({ rebindToken: 'r'.repeat(30), proof: { type: 'password', password: 'pw-1234567' } });
  });

  it('a person UniAuth already knows as active is not left as an expiring invitation', async () => {
    const teacher = await createUser({ role: 'teacher' });
    const cid = await createCourse(teacher, { joinCode: null });
    const createInvite = vi.fn().mockResolvedValue({ ok: true, data: { userId: 'ua-known-1', created: false, activated: true } });
    const add = await call('POST', `/courses/${cid}/members`, {
      body: { email: 'known@example.edu' },
      headers: await bearer(teacher),
      env: testEnv({ AUTH_BACKEND: 'uniauth', UNICOU_AUTH: { createInvite } as unknown as UniAuthRpc }),
    });
    expect(add.status).toBeLessThan(300);
    const row = await d1.prepare("SELECT activated_at, invite_expires_at FROM users WHERE id = 'ua-known-1'").first<{
      activated_at: number | null;
      invite_expires_at: number | null;
    }>();
    expect(row?.activated_at).toBeGreaterThan(0);
    expect(row?.invite_expires_at).toBeNull();
  });

  it('terms: accepted at UniAuth means no second prompt; otherwise the acceptance is passed on to UniAuth', async () => {
    const accepted = fakeAuth({ ok: true, data: { user: au({ id: 'ua-terms-1', email: 'terms1@example.com' }), consentsRequired: [] } });
    await call('POST', '/auth/google', { body: body, env: accepted.env });
    expect(await d1.prepare("SELECT COUNT(*) AS n FROM user_consents WHERE user_id = 'ua-terms-1'").first()).toEqual({ n: 1 });

    const pending = fakeAuth({
      ok: true,
      data: { user: au({ id: 'ua-terms-2', email: 'terms2@example.com' }), consentsRequired: ['unicou'] },
    });
    await call('POST', '/auth/google', { body: body, env: pending.env });
    expect(await d1.prepare("SELECT COUNT(*) AS n FROM user_consents WHERE user_id = 'ua-terms-2'").first()).toEqual({ n: 0 });

    const getTerms = vi.fn().mockResolvedValue({
      ok: true,
      data: {
        documents: [
          { document: 'cycleuni', version: 'v1' },
          { document: 'unicou', version: 'v1' },
        ],
      },
    });
    const acceptConsents = vi.fn().mockResolvedValue({ ok: true, data: { missing: [] } });
    const res = await call('POST', '/me/terms', {
      body: { version: POLICY.TERMS_VERSION },
      headers: await bearer({ id: 'ua-terms-2' }),
      env: testEnv({ AUTH_BACKEND: 'uniauth', UNICOU_AUTH: { getTerms, acceptConsents } as unknown as UniAuthRpc }),
    });
    expect(res.status).toBeLessThan(300);
    expect(acceptConsents).toHaveBeenCalledWith({
      userId: 'ua-terms-2',
      documents: [
        { document: 'cycleuni', version: 'v1' },
        { document: 'unicou', version: 'v1' },
      ],
    });
    expect(await d1.prepare("SELECT COUNT(*) AS n FROM user_consents WHERE user_id = 'ua-terms-2'").first()).toEqual({ n: 1 });
  });
});

describe('POST /auth/passkey (the apps)', () => {
  const clientData = (origin: string) => btoa(JSON.stringify({ type: 'webauthn.get', challenge: 'x', origin })).replace(/=+$/, '');
  const answer = (origin: string) => ({
    id: 'cred-1',
    rawId: 'cred-1',
    type: 'public-key',
    response: { clientDataJSON: clientData(origin), authenticatorData: 'AA', signature: 'AA', userHandle: 'AA' },
    clientExtensionResults: {},
  });
  const send = (rpc: Partial<UniAuthRpc>, body: unknown, path = '/auth/passkey') =>
    call('POST', path, { body, env: testEnv({ AUTH_BACKEND: 'uniauth', UNICOU_AUTH: rpc as unknown as UniAuthRpc }) });
  const signedIn = (user: UniAuthUser) =>
    vi.fn(() =>
      Promise.resolve({ ok: true as const, data: { user, consentsRequired: [], ctx: { authTime: Date.now(), amr: ['passkey'] } } }),
    );

  it('hands out UniAuth’s challenge', async () => {
    const passkeyLoginOptions = vi.fn(() =>
      Promise.resolve({ ok: true as const, data: { challengeId: 'c1', options: { challenge: 'x' } } }),
    );
    const res = await send({ passkeyLoginOptions }, undefined, '/auth/passkey/options');
    expect(res.status).toBe(200);
    expect(await res.json()).toEqual({ challenge_id: 'c1', options: { challenge: 'x' } });
  });

  it('signs in, first visit 201 then 200, and counts as more than a password', async () => {
    const user = au({ id: 'ua-passkey-1', email: 'pk1@example.com', passkeyRequired: true });
    const signInWithPasskey = signedIn(user);
    const response = answer('https://cycleuni.com');
    const body = { challenge_id: 'c1', response, client: 'native' };
    const first = await send({ signInWithPasskey }, body);
    expect(first.status).toBe(201);
    const session = await first.json<{ user: { id: string }; access_token: string }>();
    expect(session.user.id).toBe('ua-passkey-1');
    expect(session.access_token).not.toBe('');
    expect(signInWithPasskey).toHaveBeenCalledWith({ challengeId: 'c1', response, origin: undefined });
    expect((await send({ signInWithPasskey }, body)).status).toBe(200);
    const n = await d1
      .prepare('SELECT COUNT(*) AS n FROM session_second_factors WHERE user_id = ?')
      .bind('ua-passkey-1')
      .first<{ n: number }>();
    expect(Number(n?.n)).toBe(2);
  });

  it('names the origin only for an Android app; UniAuth decides whether it is allowed', async () => {
    const app = `android:apk-key-hash:${'A'.repeat(43)}`;
    const signInWithPasskey = signedIn(au({ id: 'ua-passkey-2', email: 'pk2@example.com' }));
    for (const [origin, sent] of [
      [app, app],
      ['https://evil.example', undefined],
    ] as const) {
      await send({ signInWithPasskey }, { challenge_id: 'c1', response: answer(origin), client: 'native' });
      expect(signInWithPasskey).toHaveBeenLastCalledWith(expect.objectContaining({ origin: sent }));
    }
    const unreadable = answer(app);
    unreadable.response.clientDataJSON = '%%%';
    await send({ signInWithPasskey }, { challenge_id: 'c1', response: unreadable, client: 'native' });
    expect(signInWithPasskey).toHaveBeenLastCalledWith(expect.objectContaining({ origin: undefined }));
  });

  it('a refused passkey and a spent challenge have UniCou’s codes', async () => {
    const body = { challenge_id: 'c1', response: answer('https://cycleuni.com'), client: 'native' };
    for (const [code, shown] of [
      ['auth.errPasskeyFailed', 'auth.errPasskeyInvalid'],
      ['auth.errPasskeyChallenge', 'auth.errPasskeyChallenge'],
    ]) {
      const signInWithPasskey = vi.fn(() => Promise.resolve({ ok: false as const, code: code as string }));
      expect(await errCode(await send({ signInWithPasskey }, body))).toBe(shown);
    }
  });

  it('is for the apps, and only with UniAuth accounts', async () => {
    const signInWithPasskey = signedIn(au());
    const body = { challenge_id: 'c1', response: answer('https://cycleuni.com'), client: 'web' };
    expect((await send({ signInWithPasskey }, body)).status).toBe(400);
    expect(signInWithPasskey).not.toHaveBeenCalled();
    expect((await call('POST', '/auth/passkey', { body: { ...body, client: 'native' } })).status).toBe(404);
    expect((await call('POST', '/auth/passkey/options')).status).toBe(404);
  });
});

describe('a school sign-in decides the school (SDD §22.42)', () => {
  const periods = (n: number) =>
    Array.from({ length: n }, (_, i) => ({ label: String(i + 1), start_time: `0${i}:00`, end_time: `0${i}:50` }));
  async function school(n?: number) {
    const id = await createSchool(undefined, n === undefined ? undefined : periods(n));
    await d1.prepare('UPDATE schools SET uniauth_id = ?, uniauth_active = 1 WHERE id = ?').bind(`ua-${id}`, id).run();
    return id;
  }
  async function signIn(u: { id: string; email: string }, schoolId: string) {
    const ctx = { authTime: Date.now(), amr: ['school'], schoolId: `ua-${schoolId}`, schoolClaims: {} };
    const f = fakeAuth({ ok: true, data: { user: au({ id: u.id, email: u.email }), consentsRequired: [], ctx } });
    const res = await call('POST', '/auth/google', { body, env: f.env });
    expect(res.status, await res.clone().text()).toBeLessThan(300);
    return (await res.json<{ user: { school: { id: string } | null; school_managed: boolean } }>()).user;
  }

  it('moves a person who had picked another school, and never an admin', async () => {
    const [mine, picked] = [await school(), await school()];
    const u = await createUser({ schoolId: picked });
    expect(await signIn(u, mine)).toMatchObject({ school: { id: mine }, school_managed: true });
    const admin = await createUser({ role: 'admin', adminScope: 'school', schoolId: picked });
    // With UniAuth the column admin_scope says nothing about what somebody administers, so it keeps their school from nothing.
    expect(await signIn(admin, mine)).toMatchObject({ school: { id: picked }, school_managed: false });
    const platform = await createUser({ role: 'admin', schoolId: picked });
    expect(await signIn(platform, mine)).toMatchObject({ school: { id: picked }, school_managed: false });
  });

  it("a teacher whose courses do not fit the school's periods signs in and stays", async () => {
    const [mine, picked] = [await school(2), await school()];
    const u = await createUser({ role: 'teacher', schoolId: picked });
    const cid = await createCourse(u);
    await d1
      .prepare('INSERT INTO course_meetings (id, course_id, weekday, period_from, period_to, created_at) VALUES (?, ?, 1, 3, 4, 0)')
      .bind(crypto.randomUUID(), cid)
      .run();
    expect(await signIn(u, mine)).toMatchObject({ school: { id: picked }, school_managed: false });
    await d1.prepare('DELETE FROM course_meetings WHERE course_id = ?').bind(cid).run();
    expect(await signIn(u, mine)).toMatchObject({ school: { id: mine }, school_managed: true });
  });
});
