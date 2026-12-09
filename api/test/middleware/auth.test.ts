import { Hono } from 'hono';
import { describe, expect, it } from 'vitest';
import type { AppEnv } from '../../src/env';
import { errorHandler } from '../../src/middleware/error';
import { getAuth, optionalAuth, requireAuth, requireGlobalRole, requireRecentSignIn } from '../../src/middleware/auth';
import { nowSeconds } from '../../src/lib/time';
import { issueSession, revokeFamily } from '../../src/services/accounts/sessions';
import { testEnv } from '../helpers/app';
import { accessToken, bearer, createUser } from '../helpers/fixtures';

const h = new Hono<AppEnv>();
h.get('/who', requireAuth(), (c) => c.json(getAuth(c)));
h.get('/maybe', optionalAuth(), (c) => c.json({ user: c.get('userId') ?? null }));
h.get('/teacher', requireAuth(), requireGlobalRole('teacher'), (c) => c.json({ ok: true }));
h.get('/recent', requireAuth(), requireRecentSignIn(), (c) => c.json({ ok: true }));
h.onError(errorHandler);

const env = testEnv();
const code = async (res: Response) => (await res.json<{ error: { code: string } }>()).error.code;

describe('requireAuth (SDD §6.2 #3)', () => {
  it('accepts a Bearer access token', async () => {
    const u = await createUser();
    const res = await h.request('/who', { headers: await bearer(u) }, env);
    expect(res.status).toBe(200);
    expect(await res.json()).toMatchObject({ userId: u.id, role: 'student', via: 'bearer' });
  });

  it('accepts the __Host-uc_at cookie', async () => {
    const u = await createUser();
    const res = await h.request('/who', { headers: { Cookie: `__Host-uc_at=${await accessToken(u)}` } }, env);
    expect(await res.json()).toMatchObject({ userId: u.id, via: 'cookie' });
  });

  it('uses only Bearer when both are present (cookie ignored)', async () => {
    const a = await createUser();
    const b = await createUser();
    const res = await h.request('/who', { headers: { ...(await bearer(a)), Cookie: `__Host-uc_at=${await accessToken(b)}` } }, env);
    expect(await res.json()).toMatchObject({ userId: a.id, via: 'bearer' });
    const bad = await h.request(
      '/who',
      { headers: { Authorization: 'Bearer garbage', Cookie: `__Host-uc_at=${await accessToken(b)}` } },
      env,
    );
    expect(bad.status).toBe(401);
  });

  it('401 without credentials; optionalAuth stays anonymous', async () => {
    const res = await h.request('/who', {}, env);
    expect(res.status).toBe(401);
    expect(await code(res)).toBe('common.errUnauthorized');
    expect(await (await h.request('/maybe', {}, env)).json()).toEqual({ user: null });
  });

  it('distinguishes expired tokens so clients know to refresh', async () => {
    const u = await createUser();
    const res = await h.request('/who', { headers: await bearer(u, { ttl: -1 }) }, env);
    expect(res.status).toBe(401);
    expect(await code(res)).toBe('auth.errTokenExpired');
  });

  it('re-reads the user each request: token_version bump revokes, bans and deactivation apply at once', async () => {
    const u = await createUser({ tokenVersion: 1 });
    const stale = await h.request('/who', { headers: await bearer(u, { tv: 0 }) }, env);
    expect(await code(stale)).toBe('auth.errSessionRevoked');

    const banned = await createUser({ banned: true });
    const r1 = await h.request('/who', { headers: await bearer(banned) }, env);
    expect(r1.status).toBe(403);
    expect(await code(r1)).toBe('auth.errAccountDisabled');

    const inactive = await createUser({ active: false });
    expect((await h.request('/who', { headers: await bearer(inactive) }, env)).status).toBe(403);

    const ghost = { id: '0190f5c4-8a2b-7c3d-9e4f-0123456789ab' };
    expect((await h.request('/who', { headers: await bearer(ghost) }, env)).status).toBe(401);
  });

  it('a revoked refresh family (logout) kills its access token at once; other families of the user keep working', async () => {
    const u = await createUser();
    const a = await issueSession(env, u.id, 0, 'native');
    const b = await issueSession(env, u.id, 0, 'native');
    const get = (s: { accessToken: string }) => h.request('/who', { headers: { Authorization: `Bearer ${s.accessToken}` } }, env);
    expect((await get(a)).status).toBe(200);
    await revokeFamily(env, a.familyId);
    const res = await get(a);
    expect(res.status).toBe(401);
    expect(await code(res)).toBe('auth.errSessionRevoked');
    expect((await get(b)).status).toBe(200);
  });

  it('rejects multiple access cookies (planted by a sibling subdomain)', async () => {
    const u = await createUser();
    const t = await accessToken(u);
    const res = await h.request('/who', { headers: { Cookie: `__Host-uc_at=${t}; __Host-uc_at=${t}` } }, env);
    expect(res.status).toBe(401);
  });

  it('returns 503 (not 401) when D1 is down', async () => {
    const u = await createUser();
    const broken = testEnv({
      UNICOU_DB: { prepare: () => ({ bind: () => ({ first: () => Promise.reject(new Error('down')) }) }) } as unknown as D1Database,
    });
    const res = await h.request('/who', { headers: await bearer(u) }, broken);
    expect(res.status).toBe(503);
  });
});

describe('requireGlobalRole / requireRecentSignIn', () => {
  it('403 for the wrong global role', async () => {
    const s = await createUser();
    const t = await createUser({ role: 'teacher' });
    expect((await h.request('/teacher', { headers: await bearer(s) }, env)).status).toBe(403);
    expect((await h.request('/teacher', { headers: await bearer(t) }, env)).status).toBe(200);
  });

  it('requires auth_time within 15 minutes', async () => {
    const u = await createUser();
    expect((await h.request('/recent', { headers: await bearer(u) }, env)).status).toBe(200);
    const old = await h.request('/recent', { headers: await bearer(u, { authTime: nowSeconds() - 16 * 60 }) }, env);
    expect(old.status).toBe(401);
    expect(await code(old)).toBe('auth.errRecentSignInRequired');
  });
});
