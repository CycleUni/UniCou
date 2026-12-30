import { d1 } from '../pg';
/**
 * AUTH_BACKEND=uniauth after sign-in (SDD §22.39): confirmed e-mail only, UniAuth consulted at every refresh,
 * re-authentication, the CycleUni passkey for admins, profile edits and new terms.
 */
import { env } from 'cloudflare:workers';
import { describe, expect, it, vi } from 'vitest';
import type { UniAuthRpc, UniAuthUser } from '../../src/lib/uniauth';
import { POLICY } from '../../src/lib/policy';
import { handleUniAuthEvents, type UniAuthEvent } from '../../src/queues/uniauthEvents';
import * as deletion from '../../src/services/accounts/uniauthDeletion';
import { currentTermsVersion } from '../../src/services/accounts/termsVersion';
import { call, errCode, testEnv } from '../helpers/app';
import { createCourse, createSchool, createUser, type TestUser } from '../helpers/fixtures';

const HOUR = 3_600_000;
const ID_TOKEN = 'id-token-0123456789-abcdef';

const au = (u: { id: string; email: string }, over: Partial<UniAuthUser> = {}): UniAuthUser => ({
  id: u.id,
  email: u.email,
  emailVerified: true,
  username: null,
  displayName: 'Ua Person',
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

const ok = <T>(data: T) => Promise.resolve({ ok: true as const, data });
const refuse = (code: string, status = 400) => Promise.resolve({ ok: false as const, code, status });
const check = (user: UniAuthUser, over: Record<string, unknown> = {}) =>
  ok({ status: 'ok', tokenVersion: user.tokenVersion, consentsOutdated: false, user, ...over });

type Stub = Partial<Record<keyof UniAuthRpc, unknown>>;
const withAuth = (rpc: Stub, over: Parameters<typeof testEnv>[0] = {}) =>
  testEnv({ AUTH_BACKEND: 'uniauth', UNICOU_AUTH: rpc as unknown as UniAuthRpc, ...over });

interface Native {
  access_token: string;
  refresh_token: string;
}

async function signIn(user: TestUser, over: Partial<UniAuthUser> = {}): Promise<Native> {
  const e = withAuth({ signInWithIdToken: () => ok({ user: au(user, over), consentsRequired: [] }) });
  const res = await call('POST', '/auth/google', {
    body: { credential: ID_TOKEN, client: 'native' },
    env: e,
  });
  expect(res.status).toBe(200);
  return res.json<Native>();
}

const refresh = (token: string, e = testEnv()) => call('POST', '/auth/refresh', { body: { refresh_token: token }, env: e });
const auth = (s: Native) => ({ Authorization: `Bearer ${s.access_token}` });

describe('an unconfirmed e-mail address', () => {
  it('cannot sign in, and nothing is created or claimed for it', async () => {
    const e = withAuth({
      signInWithIdToken: () => ok({ user: au({ id: 'ua-unverified', email: 'victim@example.edu' }, { emailVerified: false }) }),
    });
    const res = await call('POST', '/auth/google', {
      body: { credential: ID_TOKEN, client: 'web' },
      env: e,
    });
    expect(res.status).toBe(403);
    expect(await errCode(res)).toBe('auth.errEmailNotVerified');
    expect(await d1.prepare("SELECT COUNT(*) AS n FROM users WHERE id = 'ua-unverified'").first()).toEqual({ n: 0 });
  });

  it('ends a session at the next refresh', async () => {
    const u = await createUser();
    const s = await signIn(u);
    const res = await refresh(s.refresh_token, withAuth({ checkSession: () => check(au(u, { emailVerified: false })) }));
    expect(res.status).toBe(401);
  });

  it('the owner taking the account over (new token version) ends the earlier session', async () => {
    const u = await createUser();
    const s = await signIn(u);
    const e = withAuth({ checkSession: () => check(au(u, { tokenVersion: 1 })) });
    const res = await refresh(s.refresh_token, e);
    expect(res.status).toBe(401);
    expect(await errCode(res)).toBe('auth.errSessionRevoked');
    // Revoked for good, also if UniAuth were unreachable afterwards.
    expect((await refresh(s.refresh_token, withAuth({ checkSession: () => Promise.reject(new Error('down')) }))).status).toBe(401);
    expect((await call('GET', '/me', { headers: auth(s), env: e })).status).toBe(401);
  });
});

describe('refresh when UniAuth answers slowly', () => {
  /** Later than a refresh waits. `call` returns once the work after the response is done too. */
  const slowly = (answer: () => Promise<unknown>): Stub => ({
    checkSession: async () => {
      await new Promise((r) => setTimeout(r, POLICY.UNIAUTH_REFRESH_WAIT + 800));
      return answer();
    },
  });
  const checkedAt = (u: TestUser, at: number) =>
    d1.prepare('UPDATE refresh_tokens SET auth_checked_at = ? WHERE user_id = ?').bind(at, u.id).run();
  const lastCheck = async (u: TestUser) => {
    const row = await d1
      .prepare('SELECT auth_checked_at AS at FROM refresh_tokens WHERE user_id = ? AND rotated_at IS NULL')
      .bind(u.id)
      .first<{ at: number }>();
    return row?.at;
  };

  it('goes on at once when checked recently; the answer then counts as a check and brings a new name', async () => {
    const u = await createUser();
    const s = await signIn(u);
    const before = Date.now() - 2 * HOUR;
    await checkedAt(u, before);
    const res = await refresh(s.refresh_token, withAuth(slowly(() => check(au(u, { displayName: 'Renamed There' })))));
    expect(res.status).toBe(200);
    // Issued before the answer: the name in it is the old one.
    const issued = await res.json<Native & { user: { display_name: string } }>();
    expect(issued.user.display_name).not.toBe('Renamed There');
    expect(await lastCheck(u)).toBeGreaterThan(before + HOUR);
    const me = await (await call('GET', '/me', { headers: auth(issued) })).json<{ display_name: string }>();
    expect(me.display_name).toBe('Renamed There');
  });

  it.each([
    ['a changed password', (u: TestUser) => check(au(u, { tokenVersion: 9 }))],
    ['a locked account', () => ok({ status: 'locked', tokenVersion: 0, consentsOutdated: false })],
  ])('%s: what was issued meanwhile is revoked', async (_, answer) => {
    const u = await createUser();
    const s = await signIn(u);
    const res = await refresh(s.refresh_token, withAuth(slowly(() => answer(u))));
    expect(res.status).toBe(200);
    const issued = await res.json<Native>();
    expect(await errCode(await call('GET', '/me', { headers: auth(issued) }))).toBe('auth.errSessionRevoked');
    expect((await refresh(issued.refresh_token)).status).toBe(401);
  });

  it('a replay of the token just rotated is judged by the late answer too', async () => {
    const u = await createUser();
    const s = await signIn(u);
    expect((await refresh(s.refresh_token, withAuth({ checkSession: () => check(au(u)) }))).status).toBe(200);
    const again = await refresh(s.refresh_token, withAuth(slowly(() => check(au(u, { tokenVersion: 9 })))));
    expect(again.status).toBe(200);
    expect((await call('GET', '/me', { headers: auth(await again.json<Native>()) })).status).toBe(401);
  });

  it('no answer at all: the session stays, and the last check is not moved', async () => {
    const u = await createUser();
    const s = await signIn(u);
    const before = Date.now() - 2 * HOUR;
    await checkedAt(u, before);
    const res = await refresh(s.refresh_token, withAuth(slowly(() => refuse('common.errUnavailable', 503))));
    expect(res.status).toBe(200);
    expect((await call('GET', '/me', { headers: auth(await res.json<Native>()) })).status).toBe(200);
    expect(await lastCheck(u)).toBe(before);
  });

  it('is waited for when the last check is older than the grace period, or there was none', async () => {
    for (const change of ['auth_checked_at = auth_checked_at - 25200000', 'auth_checked_at = NULL']) {
      const u = await createUser();
      const s = await signIn(u);
      await d1.prepare(`UPDATE refresh_tokens SET ${change} WHERE user_id = ?`).bind(u.id).run();
      const res = await refresh(s.refresh_token, withAuth(slowly(() => check(au(u, { tokenVersion: 9 })))));
      expect(res.status, change).toBe(401);
    }
  });
});

describe('refresh asks UniAuth', () => {
  it('carries on while nothing changed, and copies a new name over', async () => {
    const u = await createUser();
    const s = await signIn(u);
    const checkSession = vi.fn(() => check(au(u, { displayName: 'Renamed There', locale: 'zh-TW' })));
    const first = await refresh(s.refresh_token, withAuth({ checkSession }));
    expect(first.status).toBe(200);
    expect(checkSession).toHaveBeenCalledWith({ userId: u.id });
    expect(await d1.prepare('SELECT display_name, locale FROM users WHERE id = ?').bind(u.id).first()).toEqual({
      display_name: 'Renamed There',
      locale: 'zh-TW',
    });
    const next = (await first.json<Native>()).refresh_token;
    expect((await refresh(next, withAuth({ checkSession }))).status).toBe(200);
  });

  it.each([
    ['locked', 403, 'auth.errAccountDisabled'],
    ['deleted', 401, 'auth.errSessionRevoked'],
    ['not_found', 401, 'auth.errSessionRevoked'],
  ])('a %s account is signed out', async (status, http, code) => {
    const u = await createUser();
    const s = await signIn(u);
    const res = await refresh(s.refresh_token, withAuth({ checkSession: () => ok({ status, tokenVersion: 0, consentsOutdated: false }) }));
    expect(res.status).toBe(http);
    expect(await errCode(res)).toBe(code);
    const live = await d1.prepare('SELECT COUNT(*) AS n FROM refresh_tokens WHERE user_id = ? AND revoked_at IS NULL').bind(u.id).first();
    expect(live).toEqual({ n: 0 });
  });

  const person = (id: string) =>
    d1
      .prepare('SELECT email, username, display_name_kind, deleted_at FROM users WHERE id = ?')
      .bind(id)
      .first<{ email: string; username: string | null; display_name_kind: string | null; deleted_at: number | null }>();
  const says = (status: string, deletion?: string): Stub => ({
    checkSession: () => ok({ status, tokenVersion: 0, consentsOutdated: false, ...(deletion === undefined ? {} : { deletion }) }),
  });

  it('a deleted account whose account.deleted event was lost is deleted here too, its courses archived', async () => {
    const u = await createUser({ role: 'teacher' });
    const cid = await createCourse(u, { joinCode: null });
    const s = await signIn(u);
    expect((await refresh(s.refresh_token, withAuth(says('deleted', 'account')))).status).toBe(401);
    const row = await person(u.id);
    expect(row).toMatchObject({ email: `deleted+${u.id}@invalid.unicou`, username: null, display_name_kind: 'deleted' });
    expect(row?.deleted_at).not.toBeNull();
    const c = await d1
      .prepare(
        'SELECT archived_at IS NOT NULL AS archived, owner_deleted_at IS NOT NULL AS ownerless, deleted_at FROM courses WHERE id = ?',
      )
      .bind(cid)
      .first();
    expect(c).toEqual({ archived: 1, ownerless: 1, deleted_at: null });
    // The event arriving after all changes nothing.
    await handleUniAuthEvents(
      {
        queue: 'uniauth-events-unicou',
        messages: [
          { body: { type: 'account.deleted', userId: u.id, eventId: crypto.randomUUID(), at: Date.now() }, ack: () => 0, retry: () => 0 },
        ],
      } as unknown as MessageBatch,
      env,
    );
    expect(await person(u.id)).toEqual(row);
  });

  it.each<[string, Stub]>([
    ['locked', says('locked')],
    ['not_found', says('not_found')],
    ['another token version', { checkSession: () => ok({ status: 'ok', tokenVersion: 9, consentsOutdated: false }) }],
    ['a refusal', { checkSession: () => refuse('common.errForbidden', 403) }],
    ['an error', { checkSession: () => refuse('common.errUnavailable', 503) }],
    ['no answer', { checkSession: () => Promise.reject(new Error('down')) }],
  ])('%s never deletes the account', async (_n, rpc) => {
    const u = await createUser();
    const s = await signIn(u);
    await refresh(s.refresh_token, withAuth(rpc));
    expect(await person(u.id)).toMatchObject({ email: u.email, deleted_at: null });
  });

  it.each([
    ['does not say why (an older UniAuth)', undefined],
    ['says it was merged into another one', 'merged'],
    ['gives a reason not known here', 'something_new'],
  ])('a deleted account only signs out when UniAuth %s: its data may belong to another account', async (_n, deletion) => {
    const u = await createUser({ role: 'teacher' });
    const cid = await createCourse(u, { joinCode: null });
    const s = await signIn(u);
    const res = await refresh(s.refresh_token, withAuth(says('deleted', deletion)));
    expect(res.status).toBe(401);
    expect(await errCode(res)).toBe('auth.errSessionRevoked');
    expect(await person(u.id)).toMatchObject({ email: u.email, deleted_at: null });
    expect(await d1.prepare('SELECT archived_at, owner_deleted_at FROM courses WHERE id = ?').bind(cid).first()).toEqual({
      archived_at: null,
      owner_deleted_at: null,
    });
    const live = await d1.prepare('SELECT COUNT(*) AS n FROM refresh_tokens WHERE user_id = ? AND revoked_at IS NULL').bind(u.id).first();
    expect(live).toEqual({ n: 0 });
  });

  it('a deletion that fails issues nothing and is tried again at the next refresh', async () => {
    const u = await createUser();
    const s = await signIn(u);
    const failing = vi.spyOn(deletion, 'deleteAccountOfUniauth').mockRejectedValueOnce(new Error('db'));
    const first = await refresh(s.refresh_token, withAuth(says('deleted', 'account')));
    failing.mockRestore();
    expect(first.status).toBe(503);
    expect(await person(u.id)).toMatchObject({ deleted_at: null });
    expect((await refresh(s.refresh_token, withAuth(says('deleted', 'account')))).status).toBe(401);
    expect((await person(u.id))?.deleted_at).not.toBeNull();
  });

  const unreachable: Stub = { checkSession: () => Promise.reject(new Error('down')) };
  const down: [string, Stub][] = [
    ['throws', unreachable],
    ['answers an error', { checkSession: () => refuse('common.errUnavailable', 503) }],
  ];
  const age = (userId: string, ms: number) =>
    d1.prepare('UPDATE refresh_tokens SET auth_checked_at = auth_checked_at - ? WHERE user_id = ?').bind(ms, userId).run();

  it.each(down)('when UniAuth %s, a session checked within 6 hours carries on, without restarting the clock', async (_n, rpc) => {
    const u = await createUser();
    const s = await signIn(u);
    await age(u.id, 5 * HOUR);
    const res = await refresh(s.refresh_token, withAuth(rpc));
    expect(res.status).toBe(200);
    await age(u.id, 2 * HOUR);
    const next = (await res.json<Native>()).refresh_token;
    const later = await refresh(next, withAuth(rpc));
    // Past the grace nothing is issued, but the session is not ended: a page left open overnight that wakes during
    // an outage says "try again later" and carries on once UniAuth answers, instead of sending the person to sign in.
    expect(later.status).toBe(503);
    expect(await errCode(later)).toBe('common.errUnavailable');
    expect((await refresh(next, withAuth({ checkSession: () => check(au(u)) }))).status).toBe(200);
  });

  it('a definite refusal gets no grace, but does not end the session', async () => {
    const u = await createUser();
    const s = await signIn(u);
    await age(u.id, 1 * HOUR); // well within the grace period
    const res = await refresh(s.refresh_token, withAuth({ checkSession: () => refuse('common.errForbidden', 403) }));
    expect(res.status).toBe(503);
    expect(await errCode(res)).toBe('common.errUnavailable');
    // Nothing was issued and nothing was revoked: the same token refreshes once UniAuth answers normally.
    expect((await refresh(s.refresh_token, withAuth({ checkSession: () => check(au(u)) }))).status).toBe(200);
  });

  it('the grace period is a setting', async () => {
    const u = await createUser();
    const s = await signIn(u);
    await age(u.id, 2 * HOUR);
    expect((await refresh(s.refresh_token, withAuth(unreachable, { UNIAUTH_CHECK_GRACE_HOURS: '1' }))).status).toBe(503);
    expect((await refresh(s.refresh_token, withAuth(unreachable, { UNIAUTH_CHECK_GRACE_HOURS: '3' }))).status).toBe(200);
  });

  it('local accounts never ask', async () => {
    const u = await createUser();
    const s = await signIn(u);
    const checkSession = vi.fn();
    const res = await refresh(s.refresh_token, testEnv({ UNICOU_AUTH: { checkSession } as unknown as UniAuthRpc }));
    expect(res.status).toBe(200);
    expect(checkSession).not.toHaveBeenCalled();
  });
});

describe('POST /auth/reauth through UniAuth', () => {
  const reauth = (s: Native, rpc: Stub, body: unknown = { provider: 'sso', password: 'their-password' }) =>
    call('POST', '/auth/reauth', { body, headers: auth(s), env: withAuth(rpc) });

  it('the password is checked there and a new session replaces the old one', async () => {
    const u = await createUser();
    const s = await signIn(u);
    const reauthProof = vi.fn(() => ok({ user: au(u) }));
    const res = await reauth(s, { reauthProof });
    expect(res.status).toBe(200);
    expect(reauthProof).toHaveBeenCalledWith({ userId: u.id, proof: { type: 'password', password: 'their-password' } });
    const next = await res.json<Native>();
    expect((await call('GET', '/me', { headers: auth(next), env: withAuth({}) })).status).toBe(200);
    expect((await call('GET', '/me', { headers: auth(s), env: withAuth({}) })).status).toBe(401);
  });

  it.each([
    ['auth.errInvalidCredentials', { provider: 'sso', password: 'wrong' }, 'auth.errInvalidCredentials'],
    ['auth.errInvalidCredentials', { provider: 'google', credential: 'x'.repeat(40) }, 'auth.errReauthWrongAccount'],
    ['auth.errIdTokenInvalid', { provider: 'google', credential: 'x'.repeat(40) }, 'auth.errGoogleTokenInvalid'],
    ['auth.errIdTokenInvalid', { provider: 'apple', credential: 'x'.repeat(40) }, 'auth.errAppleTokenInvalid'],
    ['auth.errSecondFactorRequired', { provider: 'sso', password: 'right' }, 'auth.errSecondFactorRequired'],
  ])('UniAuth answering %s for %j becomes %s', async (upstream, body, code) => {
    const u = await createUser();
    const s = await signIn(u);
    expect(await errCode(await reauth(s, { reauthProof: () => refuse(upstream) }, body))).toBe(code);
  });

  describe("with a new sign-in on CycleUni's page", () => {
    const proof = {
      provider: 'account_center',
      code: 'one-time',
      code_verifier: 'v'.repeat(43),
      redirect_uri: 'http://localhost:8787/login',
    };
    const code = (u: TestUser, ctx: unknown = { authTime: Date.now(), amr: ['google'] }) =>
      vi.fn(() => ok({ user: au(u), consentsRequired: [], ...(ctx === null ? {} : { ctx }) }));

    it('the code is redeemed there and a new session replaces the old one', async () => {
      const u = await createUser();
      const s = await signIn(u);
      const exchangeCode = code(u);
      const res = await reauth(s, { exchangeCode }, proof);
      expect(res.status).toBe(200);
      expect(exchangeCode).toHaveBeenCalledWith({ code: 'one-time', codeVerifier: proof.code_verifier, redirectUri: proof.redirect_uri });
      expect((await call('GET', '/me', { headers: auth(await res.json<Native>()), env: withAuth({}) })).status).toBe(200);
      expect((await call('GET', '/me', { headers: auth(s), env: withAuth({}) })).status).toBe(401);
    });

    it('another account is refused: nothing is stored for it and the session goes on', async () => {
      const u = await createUser();
      const s = await signIn(u);
      const other = { ...au(u), id: crypto.randomUUID(), email: 'someone-else@example.com' };
      const exchangeCode = () => ok({ user: other, consentsRequired: [], ctx: { authTime: Date.now(), amr: ['google'] } });
      expect(await errCode(await reauth(s, { exchangeCode }, proof))).toBe('auth.errReauthWrongAccount');
      expect((await call('GET', '/me', { headers: auth(s), env: withAuth({}) })).status).toBe(200);
      expect(await d1.prepare('SELECT COUNT(*) AS n FROM users WHERE id = ?').bind(other.id).first()).toEqual({ n: 0 });
    });

    it.each([
      ['an old sign-in', { authTime: Date.now() - 6 * 60_000, amr: ['google'] }],
      ['a sign-in without its time', null],
    ])('%s is refused', async (_, ctx) => {
      const u = await createUser();
      const s = await signIn(u);
      expect(await errCode(await reauth(s, { exchangeCode: code(u, ctx) }, proof))).toBe('auth.errSignInCodeInvalid');
      expect((await call('GET', '/me', { headers: auth(s), env: withAuth({}) })).status).toBe(200);
    });

    it.each([
      ['google', 200],
      ['pwd', 403],
    ])('signed in there with %s, the admin API answers %i when it needs two steps', async (method, status) => {
      const admin = await createUser({ role: 'admin' });
      const s = await signIn(admin);
      const res = await reauth(s, { exchangeCode: code(admin, { authTime: Date.now(), amr: [method] }) }, proof);
      const next = await res.json<Native>();
      const e = withAuth({}, { ADMIN_PASSKEY_REQUIRED: '1' });
      expect((await call('GET', '/admin/overview', { headers: auth(next), env: e })).status).toBe(status);
    });

    it('is not a proof for switching a linked account, nor without CycleUni accounts', async () => {
      const u = await createUser();
      const rebind = { rebind_token: 'x'.repeat(40), proof, client: 'native' };
      expect((await call('POST', '/auth/rebind', { body: rebind, env: withAuth({}) })).status).toBe(400);
      const res = await call('POST', '/auth/reauth', { body: proof, headers: auth(await signIn(u)) });
      expect(await errCode(res)).toBe('auth.errSignInCodeInvalid');
    });
  });

  it('a proof for another account is refused', async () => {
    const u = await createUser();
    const s = await signIn(u);
    const res = await reauth(s, { reauthProof: () => ok({ user: au({ id: 'someone-else', email: 'e@example.com' }) }) });
    expect(await errCode(res)).toBe('auth.errReauthWrongAccount');
  });
});

describe('admin sign-in with CycleUni: anything but a password alone', () => {
  const REDIRECT = 'http://localhost:8787/admin/login/';
  const body = { code: 'one-time-code', code_verifier: 'v'.repeat(43), redirect_uri: REDIRECT, client: 'native' };
  const required = { ADMIN_PASSKEY_REQUIRED: '1' };

  async function exchange(u: TestUser, passkeyAt?: number): Promise<Native> {
    const exchangeCode = vi.fn(() =>
      ok({
        user: au(u),
        consentsRequired: [],
        ctx: { authTime: Date.now(), amr: passkeyAt ? ['passkey'] : ['pwd'], ...(passkeyAt ? { passkeyAt } : {}) },
      }),
    );
    const res = await call('POST', '/auth/uniauth/exchange', { body, env: withAuth({ exchangeCode }) });
    expect(res.status).toBe(200);
    expect(exchangeCode).toHaveBeenCalledWith({ code: body.code, codeVerifier: body.code_verifier, redirectUri: REDIRECT });
    return res.json<Native>();
  }
  const overview = (s: Native, e = withAuth({}, required)) => call('GET', '/admin/overview', { headers: auth(s), env: e });

  it('a sign-in that used a passkey opens the admin API', async () => {
    const admin = await createUser({ role: 'admin' });
    expect((await overview(await exchange(admin, Date.now()))).status).toBe(200);
  });

  it('as UniAuth reports it (amr "passkey" at authTime, no passkeyAt) it opens the admin API too', async () => {
    const admin = await createUser({ role: 'admin' });
    const exchangeCode = vi.fn(() => ok({ user: au(admin), consentsRequired: [], ctx: { authTime: Date.now(), amr: ['passkey'] } }));
    const res = await call('POST', '/auth/uniauth/exchange', { body, env: withAuth({ exchangeCode }) });
    expect(res.status).toBe(200);
    expect((await overview(await res.json<Native>())).status).toBe(200);
  });

  it.each(['google', 'apple', 'sso'])('so does one through CycleUni with %s', async (method) => {
    const admin = await createUser({ role: 'admin' });
    const exchangeCode = vi.fn(() => ok({ user: au(admin), consentsRequired: [], ctx: { authTime: Date.now(), amr: [method] } }));
    const res = await call('POST', '/auth/uniauth/exchange', { body, env: withAuth({ exchangeCode }) });
    expect((await overview(await res.json<Native>())).status).toBe(200);
  });

  it('and the Google button of the sign-in page itself', async () => {
    const admin = await createUser({ role: 'admin' });
    const signInWithIdToken = vi.fn(() => ok({ user: au(admin), consentsRequired: [], ctx: { authTime: Date.now(), amr: ['google'] } }));
    const res = await call('POST', '/auth/google', {
      body: { credential: 'x'.repeat(40), client: 'native' },
      env: withAuth({ signInWithIdToken }, { GOOGLE_CLIENT_ID: 'test.apps.googleusercontent.com' }),
    });
    expect(res.status).toBe(200);
    expect((await overview(await res.json<Native>())).status).toBe(200);
  });

  it('a password alone, or a passkey used too long ago, does not', async () => {
    const admin = await createUser({ role: 'admin' });
    for (const at of [undefined, Date.now() - POLICY.SECOND_FACTOR_TTL - 60_000]) {
      const res = await overview(await exchange(admin, at));
      expect(res.status).toBe(403);
      expect(await res.json()).toMatchObject({ error: { code: 'auth.errSecondFactorRequired', via: 'account_center' } });
    }
    expect((await overview(await signIn(admin))).status).toBe(403);
  });

  it('re-entering the password keeps the passkey of the session', async () => {
    const admin = await createUser({ role: 'admin' });
    const s = await exchange(admin, Date.now());
    const res = await call('POST', '/auth/reauth', {
      body: { provider: 'sso', password: 'their-password' },
      headers: auth(s),
      env: withAuth({ reauthProof: () => ok({ user: au(admin) }) }),
    });
    expect((await overview(await res.json<Native>())).status).toBe(200);
  });

  it('a refreshed session keeps it until the time limit, then the console is sent to sign in again', async () => {
    const admin = await createUser({ role: 'admin' });
    const exchangeCode = () => ok({ user: au(admin), consentsRequired: [], ctx: { authTime: Date.now(), amr: ['google'] } });
    const s = await (await call('POST', '/auth/uniauth/exchange', { body, env: withAuth({ exchangeCode }) })).json<Native>();
    const res = await refresh(s.refresh_token, withAuth({ checkSession: () => check(au(admin)) }));
    const next = await res.json<Native>();
    expect((await overview(next)).status).toBe(200);
    await d1
      .prepare('UPDATE session_second_factors SET verified_at = ? WHERE user_id = ?')
      .bind(Date.now() - POLICY.SECOND_FACTOR_TTL - 60_000, admin.id)
      .run();
    const late = await overview(next);
    expect(late.status).toBe(403);
    expect(await late.json()).toMatchObject({ error: { code: 'auth.errSecondFactorRequired', via: 'account_center' } });
  });

  it('the Apple button counts; a password followed by a passkey on the CycleUni page counts', async () => {
    const admin = await createUser({ role: 'admin' });
    const answer = (amr: string[]) => () => ok({ user: au(admin), consentsRequired: [], ctx: { authTime: Date.now(), amr } });
    const apple = await call('POST', '/auth/apple', {
      body: { credential: 'x'.repeat(40), nonce: 'n'.repeat(32), client: 'native' },
      env: withAuth({ signInWithIdToken: answer(['apple']) }),
    });
    expect((await overview(await apple.json<Native>())).status).toBe(200);
    const both = await call('POST', '/auth/uniauth/exchange', { body, env: withAuth({ exchangeCode: answer(['pwd', 'passkey']) }) });
    expect((await overview(await both.json<Native>())).status).toBe(200);
  });

  it('confirming with Google makes a password session count; so does a rebind proven with Google, not with a password', async () => {
    const admin = await createUser({ role: 'admin' });
    const google = { provider: 'google', credential: 'x'.repeat(40) };
    const res = await call('POST', '/auth/reauth', {
      body: google,
      headers: auth(await signIn(admin)),
      env: withAuth({ reauthProof: () => ok({ user: au(admin) }) }),
    });
    expect((await overview(await res.json<Native>())).status).toBe(200);
    for (const [proof, amr, status] of [
      [google, 'google', 200],
      [{ provider: 'sso', password: 'their-password' }, 'pwd', 403],
    ] as const) {
      const rebound = await call('POST', '/auth/rebind', {
        body: { rebind_token: 'r'.repeat(40), proof, client: 'native' },
        env: withAuth({ rebind: () => ok({ user: au(admin), consentsRequired: [], ctx: { authTime: Date.now(), amr: [amr] } }) }),
      });
      expect((await overview(await rebound.json<Native>())).status).toBe(status);
    }
  });

  it('CycleUni refusing a staff password asks for two-step verification, not "unavailable"', async () => {
    const res = await call('POST', '/auth/rebind', {
      body: { rebind_token: 'r'.repeat(40), proof: { provider: 'sso', password: 'their-password' }, client: 'web' },
      env: withAuth({ rebind: () => refuse('auth.errStaffPasswordSignIn', 403) }),
    });
    expect(res.status).toBe(403);
    expect(await errCode(res)).toBe('auth.errSecondFactorRequired');
  });

  it('ADMIN_PASSKEY_REQUIRED=0 asks for nothing, even from an admin with an old UniCou passkey', async () => {
    const admin = await createUser({ role: 'admin' });
    await d1
      .prepare("INSERT INTO user_passkeys (id, user_id, public_key, name, created_at) VALUES (?, ?, 'AA', 'Old key', 1)")
      .bind(`pk-${admin.id}`, admin.id)
      .run();
    expect((await overview(await signIn(admin), withAuth({}, { ADMIN_PASSKEY_REQUIRED: '0' }))).status).toBe(200);
  });

  it('the exchange only exists with UniAuth accounts; a bad code is named', async () => {
    expect((await call('POST', '/auth/uniauth/exchange', { body })).status).toBe(404);
    const res = await call('POST', '/auth/uniauth/exchange', {
      body,
      env: withAuth({ exchangeCode: () => refuse('auth.errInvalidCode') }),
    });
    expect(res.status).toBe(400);
    expect(await errCode(res)).toBe('auth.errSignInCodeInvalid');
  });
});

describe('PATCH /me name and language', () => {
  const patch = async (u: TestUser, body: unknown, rpc: Stub) =>
    call('PATCH', '/me', { body, headers: auth(await signIn(u)), env: withAuth(rpc) });
  const row = (id: string) => d1.prepare('SELECT display_name, default_student_no, school_id FROM users WHERE id = ?').bind(id).first();

  const known = { checkSession: () => ok({ status: 'ok', tokenVersion: 1, consentsOutdated: false }) };
  const unknown = { checkSession: () => ok({ status: 'not_found', tokenVersion: 0, consentsOutdated: false }) };

  it('the language is set at UniAuth with setLocale, and stored as it answers', async () => {
    const u = await createUser();
    // UniAuth answers zh-HK, which UniCou keeps as zh-TW; signing in left 'en'.
    const setLocale = vi.fn(() => ok({ locale: 'zh-HK', profileVersion: 1 }));
    const res = await patch(u, { locale: 'zh-TW' }, { setLocale });
    expect(res.status).toBe(200);
    expect(setLocale).toHaveBeenCalledWith({ userId: u.id, locale: 'zh-TW' });
    expect(await d1.prepare('SELECT locale FROM users WHERE id = ?').bind(u.id).first()).toMatchObject({ locale: 'zh-TW' });
  });

  it('the language is not saved when UniAuth refuses', async () => {
    const u = await createUser();
    // Signing in copies UniAuth's language ('en' in au()), so ask for the other one.
    const res = await patch(u, { locale: 'zh-TW' }, { setLocale: () => refuse('common.errUnavailable', 503) });
    expect(res.status).toBe(503);
    expect(await d1.prepare('SELECT locale FROM users WHERE id = ?').bind(u.id).first()).toMatchObject({ locale: 'en' });
  });

  it('a new name belongs to the account centre: refused, nothing saved', async () => {
    const u = await createUser();
    const res = await patch(u, { display_name: 'Elsewhere', default_student_no: 'B1', school_id: await createSchool() }, known);
    expect(res.status).toBe(409);
    expect(await errCode(res)).toBe('auth.errManagedByAccountCenter');
    expect(await row(u.id)).toMatchObject({ display_name: 'Ua Person', default_student_no: null, school_id: null });
  });

  describe("the username: the first one may be typed here, changing it is the account centre's", () => {
    const name = (id: string) => d1.prepare('SELECT username FROM users WHERE id = ?').bind(id).first<{ username: string | null }>();

    it('the first one goes to UniAuth with setInitialUsername and is stored as it answers', async () => {
      const u = await createUser();
      const setInitialUsername = vi.fn(() => ok({ username: 'first_name', profileVersion: 5 }));
      const res = await patch(u, { username: 'First_Name' }, { ...known, setInitialUsername });
      expect(res.status).toBe(200);
      expect(setInitialUsername).toHaveBeenCalledWith({ userId: u.id, username: 'first_name' });
      expect((await name(u.id))?.username).toBe('first_name');
      expect(await res.json()).toMatchObject({ username: 'first_name' });
    });

    it('a name UniAuth refuses (taken, reserved) is not stored', async () => {
      const u = await createUser();
      const res = await patch(u, { username: 'taken_name' }, { ...known, setInitialUsername: () => refuse('users.errUsernameTaken', 409) });
      expect(res.status).toBe(409);
      expect(await errCode(res)).toBe('users.errUsernameTaken');
      expect((await name(u.id))?.username).toBeNull();
    });

    it("changing or clearing an existing one, or one the account centre already holds, is the account centre's", async () => {
      const u = await createUser();
      const headers = auth(await signIn(u)); // signing in mirrors UniAuth's (empty) username: set the local one after it
      await d1.prepare("UPDATE users SET username = 'mine_here' WHERE id = ?").bind(u.id).run();
      const setInitialUsername = vi.fn(() => ok({ username: 'x', profileVersion: 1 }));
      for (const username of ['other_name', null]) {
        const res = await call('PATCH', '/me', { body: { username }, headers, env: withAuth({ ...known, setInitialUsername }) });
        expect(res.status).toBe(409);
        expect(await errCode(res)).toBe('auth.errManagedByAccountCenter');
      }
      expect(setInitialUsername).not.toHaveBeenCalled();
      expect((await name(u.id))?.username).toBe('mine_here');

      // Not mirrored here yet, but UniAuth already has one: its conflict answer reads the same.
      const v = await createUser();
      const res = await patch(v, { username: 'late_try' }, { ...known, setInitialUsername: () => refuse('common.errConflict', 409) });
      expect(await errCode(res)).toBe('auth.errManagedByAccountCenter');
      expect((await name(v.id))?.username).toBeNull();
    });

    it('an account UniAuth does not know keeps the local rules (no call)', async () => {
      const u = await createUser();
      const setInitialUsername = vi.fn(() => ok({ username: 'x', profileVersion: 1 }));
      const res = await patch(u, { username: 'local_only' }, { ...unknown, setInitialUsername });
      expect(res.status).toBe(200);
      expect(setInitialUsername).not.toHaveBeenCalled();
      expect((await name(u.id))?.username).toBe('local_only');
    });
  });

  it('the name as it is passes, so a form that sends every field still saves the rest', async () => {
    const u = await createUser();
    const checkSession = vi.fn();
    expect((await patch(u, { display_name: 'Ua Person', default_student_no: 'B2' }, { checkSession })).status).toBe(200);
    expect(checkSession).not.toHaveBeenCalled();
    expect(await row(u.id)).toMatchObject({ default_student_no: 'B2' });
  });

  it('stay local for an account UniAuth does not have; other settings never go there', async () => {
    const u = await createUser();
    const setLocale = () => refuse('common.errNotFound', 404);
    expect((await patch(u, { display_name: 'Local Only', locale: 'zh-TW' }, { ...unknown, setLocale })).status).toBe(200);
    expect(await row(u.id)).toMatchObject({ display_name: 'Local Only' });
    expect(await d1.prepare('SELECT locale FROM users WHERE id = ?').bind(u.id).first()).toMatchObject({ locale: 'zh-TW' });
    const rpc = { checkSession: vi.fn(), setLocale: vi.fn() };
    expect((await patch(u, { default_student_no: 'B123' }, rpc)).status).toBe(200);
    expect(rpc.checkSession).not.toHaveBeenCalled();
    expect(rpc.setLocale).not.toHaveBeenCalled();
  });
});

describe('new terms', () => {
  async function publish(event: UniAuthEvent): Promise<void> {
    await handleUniAuthEvents(
      {
        queue: 'uniauth-events-unicou',
        messages: [{ body: { ...event, eventId: crypto.randomUUID(), at: Date.now() }, ack: () => 0, retry: () => 0 }],
      } as unknown as MessageBatch,
      env,
    );
  }

  it('consent.changed asks everybody again; accepting the new version lets them back in', async () => {
    const u = await createUser();
    const s = await signIn(u);
    const me = () => call('GET', '/me', { headers: auth(s), env: withAuth({}) });
    const courses = () => call('GET', '/courses', { headers: auth(s), env: withAuth({}) });
    expect((await courses()).status).toBe(200);

    await publish({ type: 'consent.changed', document: 'unibooks', version: '2027-01-01' });
    expect(await currentTermsVersion(env)).toBe(POLICY.TERMS_VERSION);

    await publish({ type: 'consent.changed', document: 'unicou', version: '2027-01-01' });
    const version = await currentTermsVersion(env);
    expect(version).not.toBe(POLICY.TERMS_VERSION);
    expect(version.length).toBeLessThanOrEqual(32);
    expect(await errCode(await courses())).toBe('auth.errTermsRequired');
    expect(await (await me()).json()).toMatchObject({ terms: { version, accepted_at: null } });

    // The same version announced again changes nothing.
    await publish({ type: 'consent.changed', document: 'unicou', version: '2027-01-01' });
    expect(await currentTermsVersion(env)).toBe(version);

    const accept = await call('POST', '/me/terms', {
      body: { version },
      headers: auth(s),
      env: withAuth({ getTerms: () => ok({ documents: [] }), acceptConsents: () => ok({ missing: [] }) }),
    });
    expect(accept.status).toBeLessThan(300);
    expect((await courses()).status).toBe(200);
  });

  it('a refresh that finds the consents outdated asks that person again', async () => {
    const u = await createUser();
    const s = await signIn(u);
    const res = await refresh(s.refresh_token, withAuth({ checkSession: () => check(au(u), { consentsOutdated: true }) }));
    expect(res.status).toBe(200);
    expect((await res.json<{ user: { terms: { accepted_at: number | null } } }>()).user.terms.accepted_at).toBeNull();
  });
});
