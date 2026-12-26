import { DOWN } from '../pg';
import { d1 } from '../pg';
import { env } from 'cloudflare:workers';
import { afterEach, describe, expect, it } from 'vitest';
import { POLICY } from '../../src/lib/policy';
import { setClock } from '../../src/lib/time';
import { issueSession } from '../../src/services/accounts/sessions';
import { call, cookieValue, errCode, setCookies, testEnv } from '../helpers/app';
import { createUser } from '../helpers/fixtures';

let restoreClock: () => void = () => undefined;
afterEach(() => {
  restoreClock();
});
/** Shift the server clock (ms) relative to real time. */
function advance(ms: number) {
  restoreClock();
  restoreClock = setClock(() => Date.now() + ms);
}

const refreshBody = (token: string, opts: Parameters<typeof call>[2] = {}) =>
  call('POST', '/auth/refresh', { body: { refresh_token: token }, browser: false, ...opts });
const refreshCookie = (token: string, extra = '') =>
  call('POST', '/auth/refresh', { headers: { Cookie: `__Secure-uc_rt=${token}${extra}` } });

async function familyRows(fam: string) {
  return (
    await d1
      .prepare(`SELECT jti, rotated_at, replaced_by, revoked_at FROM refresh_tokens WHERE family_id = ? ORDER BY issued_at, jti`)
      .bind(fam)
      .all()
  ).results;
}
async function auditActions(userId: string) {
  return (await d1.prepare(`SELECT action FROM audit_events WHERE actor_id = ?`).bind(userId).all<{ action: string }>()).results.map(
    (r) => r.action,
  );
}

describe('refresh rotation (SDD §6.5)', () => {
  it('native: rotates, returns a new pair, and the old token enters the grace window', async () => {
    const u = await createUser();
    const s = await issueSession(env, u.id, 0, 'native');
    const res = await refreshBody(s.refreshToken);
    expect(res.status).toBe(200);
    const next = await res.json<{ access_token: string; refresh_token: string }>();
    expect(next.refresh_token).not.toBe(s.refreshToken);
    const rows = await familyRows(s.familyId);
    expect(rows).toHaveLength(2);
    expect(rows.filter((r) => r.rotated_at !== null)).toHaveLength(1);
    expect((await call('GET', '/me', { headers: { Authorization: `Bearer ${next.access_token}` }, browser: false })).status).toBe(200);
  });

  it('a replay within 60 s returns the same successor refresh token', async () => {
    const u = await createUser();
    const s = await issueSession(env, u.id, 0, 'native');
    const first = await (await refreshBody(s.refreshToken)).json<{ refresh_token: string }>();
    advance(30_000);
    const replay = await refreshBody(s.refreshToken);
    expect(replay.status).toBe(200);
    expect((await replay.json<{ refresh_token: string }>()).refresh_token).toBe(first.refresh_token);
    expect(await familyRows(s.familyId)).toHaveLength(2); // no extra rotation
  });

  it('a replay after the grace window revokes the whole family and is audited', async () => {
    const u = await createUser();
    const s = await issueSession(env, u.id, 0, 'native');
    const first = await (await refreshBody(s.refreshToken)).json<{ refresh_token: string }>();
    advance(POLICY.REFRESH_REPLAY_GRACE + 1000);
    const replay = await refreshBody(s.refreshToken);
    expect(replay.status).toBe(401);
    expect(await errCode(replay)).toBe('auth.errSessionRevoked');
    expect((await refreshBody(first.refresh_token)).status).toBe(401); // the legitimate successor dies too
    expect((await familyRows(s.familyId)).every((r) => r.revoked_at !== null)).toBe(true);
    expect(await auditActions(u.id)).toContain('auth.refresh_replay');
  });

  it('a token never used again ends with its lifetime: signed out, not revoked, and no new pair', async () => {
    const u = await createUser();
    const s = await issueSession(env, u.id, 0, 'native');
    advance(POLICY.REFRESH_TTL + 1000);
    const res = await refreshBody(s.refreshToken);
    expect(res.status).toBe(401);
    expect(await errCode(res)).toBe('auth.errSessionExpired');
    expect(await familyRows(s.familyId)).toMatchObject([{ rotated_at: null, revoked_at: null }]);
    advance(POLICY.REFRESH_TTL - 60_000);
    expect((await refreshBody(s.refreshToken)).status).toBe(200);
  });

  it('two concurrent rotations of the same token converge on one successor', async () => {
    const u = await createUser();
    const s = await issueSession(env, u.id, 0, 'native');
    const [a, b] = await Promise.all([refreshBody(s.refreshToken), refreshBody(s.refreshToken)]);
    expect(a.status).toBe(200);
    expect(b.status).toBe(200);
    expect((await a.json<{ refresh_token: string }>()).refresh_token).toBe((await b.json<{ refresh_token: string }>()).refresh_token);
    expect(await familyRows(s.familyId)).toHaveLength(2);
  });

  it('web: refresh from the cookie re-sets cookies', async () => {
    const u = await createUser();
    const s = await issueSession(env, u.id, 0, 'web');
    const res = await refreshCookie(s.refreshToken);
    expect(res.status).toBe(200);
    const ck = setCookies(res);
    expect(cookieValue(ck.get('__Secure-uc_rt'))).not.toBe(s.refreshToken);
    expect(await res.json()).not.toHaveProperty('refresh_token');
  });

  it('web: an empty JSON-typed body (what the App sends) still refreshes from the cookie', async () => {
    const u = await createUser();
    const s = await issueSession(env, u.id, 0, 'web');
    const res = await call('POST', '/auth/refresh', {
      headers: { Cookie: `__Secure-uc_rt=${s.refreshToken}`, 'Content-Type': 'application/json' },
    });
    expect(res.status).toBe(200);
  });

  it('channel binding: a web token in the body (or native token in a cookie) revokes the family', async () => {
    const u = await createUser();
    const web = await issueSession(env, u.id, 0, 'web');
    expect(await errCode(await refreshBody(web.refreshToken))).toBe('auth.errSessionRevoked');
    expect((await refreshCookie(web.refreshToken)).status).toBe(401); // family already revoked

    const native = await issueSession(env, u.id, 0, 'native');
    expect((await refreshCookie(native.refreshToken)).status).toBe(401);
    expect((await refreshBody(native.refreshToken)).status).toBe(401);
    expect(await auditActions(u.id)).toContain('auth.refresh_channel_mismatch');
  });

  it('rejects two uc_rt cookies (R-20) without rotating, and clears cookies', async () => {
    const u = await createUser();
    const s = await issueSession(env, u.id, 0, 'web');
    const res = await refreshCookie(s.refreshToken, `; __Secure-uc_rt=planted`);
    expect(res.status).toBe(400);
    expect(await errCode(res)).toBe('auth.errDuplicateRefreshCookie');
    expect(setCookies(res).get('__Secure-uc_rt')).toMatch(/Max-Age=0/);
    expect(await familyRows(s.familyId)).toHaveLength(1);
  });

  it('web_bearer: body only, allowed Origin required, family capped at 12 h', async () => {
    const u = await createUser();
    const bearerEnv = testEnv({ WEB_AUTH_MODE: 'bearer' });
    const s = await issueSession(env, u.id, 0, 'web_bearer');
    expect(await errCode(await refreshBody(s.refreshToken, { env: bearerEnv }))).toBe('auth.errClientMismatch'); // no Origin
    const ok = await call('POST', '/auth/refresh', { body: { refresh_token: s.refreshToken }, env: bearerEnv });
    expect(ok.status).toBe(200);
    const row = await d1
      .prepare(`SELECT MAX(expires_at) - MIN(issued_at) AS span FROM refresh_tokens WHERE family_id = ?`)
      .bind(s.familyId)
      .first<{ span: number }>();
    expect(row?.span).toBeLessThanOrEqual(POLICY.REFRESH_TTL_WEB_BEARER);
  });

  it('banned users cannot refresh; D1 outage is 503, not 401', async () => {
    const u = await createUser();
    const s = await issueSession(env, u.id, 0, 'native');
    await d1.prepare(`UPDATE users SET is_banned = 1 WHERE id = ?`).bind(u.id).run();
    expect(await errCode(await refreshBody(s.refreshToken))).toBe('auth.errAccountDisabled');

    const v = await createUser();
    const t = await issueSession(env, v.id, 0, 'native');
    const broken = testEnv({
      UNICOU_DB: { connectionString: DOWN } as unknown as Hyperdrive,
    });
    expect((await refreshBody(t.refreshToken, { env: broken })).status).toBe(503);
  });

  it('garbage and missing tokens are 401', async () => {
    expect((await refreshBody('nope')).status).toBe(401);
    expect((await call('POST', '/auth/refresh', {})).status).toBe(401);
  });
});
