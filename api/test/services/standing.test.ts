/**
 * The standing mirror (UniAuth docs/11-standing-sync.md, tasks C1-C3): ordering, duplicates, lost events, outage rule, expiry by the
 * local clock, dormant staff, no RPC on the request path, the UA_STANDING flag, local mode untouched.
 */
import { env } from 'cloudflare:workers';
import { beforeEach, describe, expect, it, vi } from 'vitest';
import type { UniAuthRpc, UniAuthStanding, UniAuthStandingResult } from '../../src/lib/uniauth';
import { handleUniAuthEvents, type UniAuthEvent, type UniAuthEventMessage } from '../../src/queues/uniauthEvents';
import { issueSession, rotateRefresh } from '../../src/services/accounts/sessions';
import {
  applyStanding,
  authorityFromStanding,
  decide,
  resetStandingCaches,
  rowToMirror,
  shadowCompare,
  STANDING_GRACE,
  STANDING_MAX_AGE,
} from '../../src/services/accounts/standing';
import { loadAuthUser } from '../../src/services/accounts/users';
import { call, errCode, testEnv } from '../helpers/app';
import { bearer, createSchool, createUser } from '../helpers/fixtures';
import { POLICY } from '../../src/lib/policy';
import { turnstile } from '../helpers/outbound';

const HOUR = 3_600_000;
beforeEach(async () => {
  resetStandingCaches();
  await env.UNICOU_DB.prepare('DELETE FROM ua_state').run(); // the platform terms are shared by every test
});

const snap = (userId: string, over: Partial<UniAuthStandingResult> = {}): UniAuthStandingResult => ({
  userId,
  version: 1,
  readAt: Date.now(),
  status: 'ok',
  tokenVersion: 0,
  restriction: null,
  staff: { roles: [], permissions: {}, dormant: false },
  terms: {
    accepted: { cycleuni: '1', unicou: '1' },
    current: { cycleuni: { version: '1', publishedAt: 100 }, unicou: { version: '1', publishedAt: 100 } },
  },
  ...over,
});
const lock = (userId: string, version: number, over: Partial<UniAuthStandingResult> = {}): UniAuthStandingResult =>
  snap(userId, {
    version,
    status: 'locked',
    tokenVersion: 1,
    restriction: { kind: 'ban', reasonCode: 'abuse', publicNote: 'See the rules', expiresAt: null, appealUrl: null },
    ...over,
  });
const staffOf = (...perms: [string, { global?: boolean; schools?: string[] }][]): UniAuthStanding['staff'] => ({
  roles: [{ role: 'unicou_admin', scopeType: 'global', scopeValue: '' }],
  permissions: Object.fromEntries(perms.map(([k, v]) => [k, { global: v.global ?? false, regions: [], schools: v.schools ?? [] }])),
  dormant: false,
});

/** A UNICOU_AUTH that counts what it is asked; `standing` answers getStanding (a function, a result, or a failure). */
function fakeAuth(answer: (userId: string) => unknown = () => ({ ok: false, code: 'common.errUnavailable' })) {
  const calls: { method: string; input: unknown }[] = [];
  const getStanding = vi.fn((input: { userId: string }) => {
    calls.push({ method: 'getStanding', input });
    const r = answer(input.userId);
    if (r instanceof Error) return Promise.reject(r);
    return Promise.resolve(r);
  });
  const rpc = new Proxy({ getStanding } as unknown as UniAuthRpc, {
    get(target, prop: string) {
      if (prop in target) return (target as unknown as Record<string, unknown>)[prop];
      return (input: unknown) => {
        calls.push({ method: prop, input });
        return Promise.resolve({ ok: false, code: 'common.errUnavailable' });
      };
    },
  });
  return { calls, rpc, getStanding };
}
const okStanding = (s: UniAuthStanding): { ok: true; data: UniAuthStandingResult } => ({ ok: true, data: s });
const mirrorEnv = (rpc: UniAuthRpc, over: Record<string, string> = {}) =>
  testEnv({ AUTH_BACKEND: 'uniauth', UA_STANDING: 'mirror', UNICOU_AUTH: rpc, ...over });

async function seed(userId: string, s: UniAuthStanding, checkedAt: number | null = Date.now()): Promise<void> {
  await applyStanding(env, s, 'rpc');
  await env.UNICOU_DB.prepare('UPDATE users SET ua_checked_at = ? WHERE id = ?').bind(checkedAt, userId).run();
}
const row = (id: string) =>
  env.UNICOU_DB.prepare(
    'SELECT ua_version, ua_status, ua_token_version, ua_checked_at, ua_restricted_until, token_version FROM users WHERE id = ?',
  )
    .bind(id)
    .first<{
      ua_version: number | null;
      ua_status: string | null;
      ua_token_version: number | null;
      ua_checked_at: number | null;
      ua_restricted_until: number | null;
      token_version: number;
    }>();
const me = (u: { id: string }, e: ReturnType<typeof testEnv>) =>
  bearer(u).then((headers) => call('GET', '/me', { headers, browser: false, env: e }));

describe('applyStanding: the version gate', () => {
  it('an older event after a newer one changes nothing (v6 lock, then v5)', async () => {
    const u = await createUser();
    expect((await applyStanding(env, lock(u.id, 6), 'event')).applied).toBe(true);
    expect((await applyStanding(env, snap(u.id, { version: 5 }), 'event')).applied).toBe(false);
    expect(await row(u.id)).toMatchObject({ ua_version: 6, ua_status: 'locked' });
  });

  it('arriving v5 then v6 gives the same result as v6 then v5', async () => {
    const a = await createUser();
    const b = await createUser();
    await applyStanding(env, snap(a.id, { version: 5 }), 'event');
    await applyStanding(env, lock(a.id, 6), 'event');
    await applyStanding(env, lock(b.id, 6), 'event');
    await applyStanding(env, snap(b.id, { version: 5 }), 'event');
    expect((await row(a.id))?.ua_status).toBe('locked');
    expect((await row(b.id))?.ua_status).toBe('locked');
  });

  it('a duplicate event writes nothing (events need a strictly higher version)', async () => {
    const u = await createUser();
    await applyStanding(env, lock(u.id, 6), 'event');
    const before = await env.UNICOU_DB.prepare('SELECT total_changes() AS n').first<{ n: number }>();
    const again = await applyStanding(env, lock(u.id, 6), 'event');
    const after = await env.UNICOU_DB.prepare('SELECT total_changes() AS n').first<{ n: number }>();
    expect(again).toEqual({ applied: false, tokenRaised: false });
    // total_changes counts rows changed by this connection: the duplicate's UPDATEs matched no row.
    expect((after?.n ?? 0) - (before?.n ?? 0)).toBe(0);
    // Equal is a duplicate by the gate itself, not by content: an event of the same version with other content changes nothing.
    expect((await applyStanding(env, snap(u.id, { version: 6 }), 'event')).applied).toBe(false);
    expect((await row(u.id))?.ua_status).toBe('locked');
  });

  it('an RPC answer of the same version applies again and stamps the check time; an event of it does not', async () => {
    const u = await createUser();
    await applyStanding(env, snap(u.id, { version: 3 }), 'event');
    expect((await row(u.id))?.ua_checked_at).toBeNull(); // an event proves nothing about what it missed
    expect((await applyStanding(env, snap(u.id, { version: 3 }), 'rpc')).applied).toBe(true);
    expect((await row(u.id))?.ua_checked_at).not.toBeNull();
  });

  it('tokenVersion only goes up and is judged outside the version gate; a first sync is not a raise', async () => {
    const u = await createUser();
    expect((await applyStanding(env, snap(u.id, { version: 2, tokenVersion: 4 }), 'event')).tokenRaised).toBe(false);
    // An older snapshot cannot lower it, but one with a higher token version raises it even though its version is old.
    expect((await applyStanding(env, snap(u.id, { version: 1, tokenVersion: 3 }), 'event')).tokenRaised).toBe(false);
    expect((await row(u.id))?.ua_token_version).toBe(4);
    expect((await applyStanding(env, snap(u.id, { version: 1, tokenVersion: 5 }), 'event')).tokenRaised).toBe(true);
    expect(await row(u.id)).toMatchObject({ ua_token_version: 5, ua_version: 2 });
  });

  it('a person UniCou has no row for is ignored', async () => {
    expect(await applyStanding(env, lock('nobody-here', 3), 'event')).toEqual({ applied: false, tokenRaised: false });
    expect(await env.UNICOU_DB.prepare("SELECT 1 FROM users WHERE id = 'nobody-here'").first()).toBeNull();
  });

  it('the platform terms in ua_state keep the newest publishedAt: an old consent.changed cannot put an old version back', async () => {
    await env.UNICOU_DB.prepare("DELETE FROM ua_state WHERE key = 'terms'").run();
    const u = await createUser();
    await applyStanding(env, snap(u.id, { terms: { accepted: {}, current: { unicou: { version: '3', publishedAt: 300 } } } }), 'rpc');
    const ev = (version: string, publishedAt: number): UniAuthEventMessage => ({
      type: 'consent.changed',
      document: 'unicou',
      version,
      publishedAt,
      eventId: crypto.randomUUID(),
      at: Date.now(),
    });
    const run = (m: UniAuthEventMessage) =>
      handleUniAuthEvents(
        { queue: 'q', messages: [{ body: m, ack: () => undefined, retry: () => undefined }] } as unknown as MessageBatch,
        env,
      );
    await run(ev('2', 200));
    const held = await env.UNICOU_DB.prepare("SELECT value FROM ua_state WHERE key = 'terms'").first<{ value: string }>();
    expect(JSON.parse(held?.value ?? '{}')).toEqual({ unicou: { version: '3', publishedAt: 300 } });
    await run(ev('4', 400));
    const newer = await env.UNICOU_DB.prepare("SELECT value FROM ua_state WHERE key = 'terms'").first<{ value: string }>();
    expect(JSON.parse(newer?.value ?? '{}')).toEqual({ unicou: { version: '4', publishedAt: 400 } });
  });
});

describe('decide (pure)', () => {
  const m = (s: UniAuthStanding, checkedAt: number | null, restrictedUntil?: number | null) =>
    rowToMirror({
      ua_version: s.version,
      ua_checked_at: checkedAt,
      ua_status: s.status === 'not_found' ? null : s.status,
      ua_restricted_until: restrictedUntil === undefined ? (s.restriction?.expiresAt ?? null) : restrictedUntil,
      ua_restriction: s.restriction ? JSON.stringify(s.restriction) : null,
      ua_staff: JSON.stringify(s.staff),
      ua_terms: JSON.stringify(s.terms.accepted),
      ua_token_version: s.tokenVersion,
      terms_current: JSON.stringify(s.terms.current),
    });
  const T = 10_000_000_000;

  it('a lock without an end holds however old the mirror is', () => {
    expect(decide(m(lock('u', 2), T - 40 * HOUR), T).restriction?.kind).toBe('ban');
  });

  it('a lock with an end lapses by the local clock, without any event', () => {
    const s = lock('u', 2, { restriction: { kind: 'suspension', reasonCode: 'x', publicNote: null, expiresAt: T - 1, appealUrl: null } });
    expect(decide(m(s, T - HOUR), T).restriction).toBeNull();
    expect(decide(m(s, T - HOUR), T - 1000).restriction?.kind).toBe('suspension');
  });

  it('staff powers need roles, no dormancy, and a successful check within 6 hours', () => {
    const staff = staffOf(['unicou.admin', { global: true }]);
    expect(decide(m(snap('u', { staff }), T - 5 * HOUR), T).staffActive).toBe(true);
    expect(decide(m(snap('u', { staff }), T - STANDING_GRACE - 1), T).staffActive).toBe(false);
    expect(decide(m(snap('u', { staff }), null), T).staffActive).toBe(false);
    expect(decide(m(snap('u', { staff: { ...staff, dormant: true, roles: [] } }), T), T).staffActive).toBe(false);
    expect(decide(m(lock('u', 2, { staff }), T), T).staffActive).toBe(false);
  });

  it('terms: outdated only when the current version is known and not held', () => {
    expect(decide(m(snap('u'), T), T).termsOutdated).toBe(false);
    const s = snap('u', { terms: { accepted: { unicou: '1' }, current: { unicou: { version: '2', publishedAt: 5 } } } });
    expect(decide(m(s, T), T).termsOutdated).toBe(true);
    const unknown = { ...m(snap('u'), T), termsCurrent: null };
    expect(decide(unknown, T).termsOutdated).toBe(false);
  });

  it('authority: unicou.admin global = platform admin; school_admin = that school (the local one when listed); none = no admin', () => {
    const local = { role: 'admin', adminScope: 'platform', schoolId: null } as const;
    const platform = staffOf(['unicou.admin', { global: true }], ['unicou.school_admin', { global: true }]);
    expect(authorityFromStanding({ ...local, role: 'student' }, platform, true)).toMatchObject({ role: 'admin', adminScope: 'platform' });
    const school = staffOf(['unicou.school_admin', { schools: ['s-b', 's-a'] }]);
    expect(authorityFromStanding({ role: 'student', adminScope: 'platform', schoolId: null }, school, true)).toEqual({
      role: 'admin',
      adminScope: 'school',
      schoolId: 's-a',
    });
    expect(authorityFromStanding({ role: 'student', adminScope: 'platform', schoolId: 's-b' }, school, true).schoolId).toBe('s-b');
    // A local 'admin' that UniAuth does not back is an ordinary student; teacher / ta stay.
    expect(authorityFromStanding(local, null, false).role).toBe('student');
    expect(authorityFromStanding({ role: 'teacher', adminScope: 'platform', schoolId: null }, null, false).role).toBe('teacher');
    expect(authorityFromStanding({ role: 'student', adminScope: 'platform', schoolId: null }, platform, false).role).toBe('student');
  });
});

describe('the request path', () => {
  it('asks UniAuth nothing: 100 requests each for an ordinary user and an admin, fresh mirror', async () => {
    const plain = await createUser();
    const admin = await createUser();
    await seed(plain.id, snap(plain.id));
    await seed(admin.id, snap(admin.id, { staff: staffOf(['unicou.admin', { global: true }]) }));
    const f = fakeAuth();
    const e = mirrorEnv(f.rpc);
    const plainHeaders = await bearer(plain);
    const adminHeaders = await bearer(admin);
    for (let i = 0; i < 100; i++) {
      expect((await call('GET', '/me', { headers: plainHeaders, browser: false, env: e })).status).toBe(200);
      expect((await call('GET', '/admin/overview', { headers: adminHeaders, browser: false, env: e })).status).toBe(200);
    }
    expect((await call('GET', '/me', { browser: false, env: e })).status).toBe(401); // anonymous: no read, no call
    expect(f.calls).toHaveLength(0);
  }, 60_000);

  it('legacy mode (UA_STANDING unset) asks nothing either, and decides as before', async () => {
    const u = await createUser();
    await seed(u.id, lock(u.id, 4));
    const f = fakeAuth();
    const e = testEnv({ AUTH_BACKEND: 'uniauth', UNICOU_AUTH: f.rpc });
    expect((await me(u, e)).status).toBe(200); // the mirror says locked, legacy does not look
    expect(f.calls).toHaveLength(0);
  });

  it('local mode is untouched: mirror columns are ignored, the local role stands', async () => {
    const admin = await createUser({ role: 'admin' });
    const locked = await createUser();
    await seed(admin.id, snap(admin.id)); // no staff role at UniAuth
    await seed(locked.id, lock(locked.id, 4));
    const f = fakeAuth();
    const e = testEnv({ UNICOU_AUTH: f.rpc, UA_STANDING: 'mirror' }); // AUTH_BACKEND is local
    expect((await call('GET', '/admin/overview', { headers: await bearer(admin), browser: false, env: e })).status).toBe(200);
    expect((await me(locked, e)).status).toBe(200);
    expect(f.calls).toHaveLength(0);
  });

  it('a platform lock denies with errAccountRestricted and the details, whatever the age of the mirror and an outage', async () => {
    const u = await createUser();
    await seed(u.id, lock(u.id, 4), Date.now() - 50 * HOUR); // stale: asks once, UniAuth is down, the known lock stays
    const f = fakeAuth(() => new Error('binding down'));
    const res = await me(u, mirrorEnv(f.rpc));
    expect(res.status).toBe(403);
    expect(await errCode(res)).toBe('auth.errAccountRestricted');
    expect(await res.json()).toMatchObject({
      error: { kind: 'ban', reason_code: 'abuse', public_note: 'See the rules', expires_at: null },
    });
    expect(f.calls).toHaveLength(1);
    expect((await row(u.id))?.ua_status).toBe('locked'); // a failed call clears nothing
  });

  it('a suspension that ended by the local clock lets the person in without any event', async () => {
    const u = await createUser();
    const s = lock(u.id, 4, {
      restriction: { kind: 'suspension', reasonCode: 'x', publicNote: null, expiresAt: Date.now() - 1000, appealUrl: null },
    });
    await seed(u.id, s);
    expect((await me(u, mirrorEnv(fakeAuth().rpc))).status).toBe(200);
    const later = await createUser();
    await seed(
      later.id,
      lock(later.id, 4, {
        restriction: { kind: 'suspension', reasonCode: 'x', publicNote: null, expiresAt: Date.now() + HOUR, appealUrl: null },
      }),
    );
    expect((await me(later, mirrorEnv(fakeAuth().rpc))).status).toBe(403);
  });

  it('the local ban and the platform lock are a union: lifting one leaves the other', async () => {
    const u = await createUser({ banned: true });
    await seed(u.id, lock(u.id, 4));
    const e = mirrorEnv(fakeAuth().rpc);
    expect(await errCode(await me(u, e))).toBe('auth.errAccountDisabled'); // local first
    await env.UNICOU_DB.prepare('UPDATE users SET is_banned = 0 WHERE id = ?').bind(u.id).run();
    expect(await errCode(await me(u, e))).toBe('auth.errAccountRestricted'); // the platform lock still holds
    await applyStanding(env, snap(u.id, { version: 9, tokenVersion: 1 }), 'event'); // lifted at UniAuth
    expect((await me(u, e)).status).toBe(200);
    await env.UNICOU_DB.prepare('UPDATE users SET is_banned = 1 WHERE id = ?').bind(u.id).run();
    expect(await errCode(await me(u, e))).toBe('auth.errAccountDisabled'); // and the local one still holds alone
  });

  it('lost event: a never-synced mirror asks once; a locked answer denies, an ok answer is applied', async () => {
    const lockedUser = await createUser();
    const okUser = await createUser();
    const f = fakeAuth((id) => okStanding(id === lockedUser.id ? lock(id, 3) : snap(id, { version: 3 })));
    const e = mirrorEnv(f.rpc);
    expect(await errCode(await me(lockedUser, e))).toBe('auth.errAccountRestricted');
    expect((await me(okUser, e)).status).toBe(200);
    expect(f.calls).toHaveLength(2);
    expect(await row(okUser.id)).toMatchObject({ ua_version: 3 });
    expect((await row(okUser.id))?.ua_checked_at).not.toBeNull();
    await me(okUser, e);
    expect(f.calls).toHaveLength(2); // now fresh: no more
  });

  it('a stale mirror is re-checked once for ten concurrent requests (single-flight), and a failure is not retried at once', async () => {
    const u = await createUser();
    await seed(u.id, snap(u.id, { version: 2 }), Date.now() - STANDING_MAX_AGE - 1000);
    // The answer comes 100 ms late, so all ten requests are waiting on the call before the first one is applied.
    const f = fakeAuth(
      (id) =>
        new Promise((resolve) =>
          setTimeout(() => {
            resolve(okStanding(snap(id, { version: 2 })));
          }, 100),
        ),
    );
    const e = mirrorEnv(f.rpc);
    const h = await bearer(u);
    const rs = await Promise.all(Array.from({ length: 10 }, () => call('GET', '/me', { headers: h, browser: false, env: e })));
    expect(rs.every((r) => r.status === 200)).toBe(true);
    expect(f.calls).toHaveLength(1);

    const v = await createUser();
    await seed(v.id, snap(v.id, { version: 2 }), Date.now() - STANDING_MAX_AGE - 1000);
    const down = fakeAuth(() => new Error('down'));
    const hv = await bearer(v);
    for (let i = 0; i < 5; i++)
      expect((await call('GET', '/me', { headers: hv, browser: false, env: mirrorEnv(down.rpc) })).status).toBe(200);
    expect(down.calls).toHaveLength(1);
  });

  it('a raised UniAuth tokenVersion found on the request path ends the sessions (errSessionRevoked)', async () => {
    const u = await createUser();
    await seed(u.id, snap(u.id, { version: 2, tokenVersion: 1 }), Date.now() - 2 * HOUR);
    const f = fakeAuth((id) => okStanding(snap(id, { version: 3, tokenVersion: 2 })));
    const res = await me(u, mirrorEnv(f.rpc));
    expect(await errCode(res)).toBe('auth.errSessionRevoked');
    expect((await row(u.id))?.token_version).toBe(1); // UniCou's own counter moved: every access token of the person is dead
  });

  describe('staff powers from UniAuth', () => {
    it('unicou.admin global = platform admin even though the local role is student; the local role is not read', async () => {
      const u = await createUser();
      const old = await createUser({ role: 'admin' }); // a local admin UniAuth does not back
      await seed(u.id, snap(u.id, { staff: staffOf(['unicou.admin', { global: true }]) }));
      await seed(old.id, snap(old.id));
      const e = mirrorEnv(fakeAuth().rpc);
      expect((await call('GET', '/admin/overview', { headers: await bearer(u), browser: false, env: e })).status).toBe(200);
      expect((await call('GET', '/admin/overview', { headers: await bearer(old), browser: false, env: e })).status).toBe(403);
      expect(await (await me(u, e)).json()).toMatchObject({ role: 'admin', admin_scope: 'platform' });
    });

    it('unicou.school_admin with a school = school admin of that school', async () => {
      const school = await createSchool();
      const u = await createUser();
      await seed(
        u.id,
        snap(u.id, {
          staff: {
            ...staffOf(['unicou.school_admin', { schools: [school] }]),
            roles: [{ role: 'unicou_school_admin', scopeType: 'school', scopeValue: school }],
          },
        }),
      );
      const e = mirrorEnv(fakeAuth().rpc);
      const headers = await bearer(u);
      expect(await (await me(u, e)).json()).toMatchObject({ role: 'admin', admin_scope: 'school', school: { id: school } });
      expect((await call('GET', '/admin/overview', { headers, browser: false, env: e })).status).toBe(200);
    });

    it('dormant staff (roles held, no passkey) have no power; neither do roles after 6 hours of failed checks, while ordinary use goes on', async () => {
      const dormant = await createUser({ role: 'admin' });
      await seed(dormant.id, snap(dormant.id, { staff: { roles: [], permissions: {}, dormant: true } }));
      const old = await createUser();
      await seed(old.id, snap(old.id, { staff: staffOf(['unicou.admin', { global: true }]) }), Date.now() - STANDING_GRACE - HOUR);
      const recent = await createUser();
      await seed(recent.id, snap(recent.id, { staff: staffOf(['unicou.admin', { global: true }]) }), Date.now() - 5 * HOUR);
      const down = fakeAuth(() => new Error('down'));
      const e = mirrorEnv(down.rpc);
      const overview = async (u: { id: string }) =>
        (await call('GET', '/admin/overview', { headers: await bearer(u), browser: false, env: e })).status;
      expect(await overview(dormant)).toBe(403);
      expect(await overview(old)).toBe(403);
      expect((await me(old, e)).status).toBe(200); // not locked out of the ordinary app
      expect(await overview(recent)).toBe(200); // 5 hours: still powers (the mirror is stale, one failed call, memoised)
    });

    it('UniAuth admin passkey enforcement replaces the local second factor; local mode keeps it', async () => {
      const u = await createUser();
      await seed(u.id, snap(u.id, { staff: staffOf(['unicou.admin', { global: true }]) }));
      const e = mirrorEnv(fakeAuth().rpc, { ADMIN_PASSKEY_REQUIRED: '1' });
      expect((await call('GET', '/admin/overview', { headers: await bearer(u), browser: false, env: e })).status).toBe(200);
      const local = await createUser({ role: 'admin' });
      const res = await call('GET', '/admin/overview', {
        headers: await bearer(local),
        browser: false,
        env: testEnv({ ADMIN_PASSKEY_REQUIRED: '1' }),
      });
      expect(await errCode(res)).toBe('auth.errSecondFactorEnrolRequired');
    });

    it('role edits that touch admin are refused in mirror mode (409), and a school admin cannot touch a UniAuth admin', async () => {
      const actor = await createUser();
      await seed(actor.id, snap(actor.id, { staff: staffOf(['unicou.admin', { global: true }]) }));
      const target = await createUser();
      const e = mirrorEnv(fakeAuth().rpc);
      const [t] = [
        await env.UNICOU_DB.prepare('SELECT updated_at FROM users WHERE id = ?').bind(target.id).first<{ updated_at: number }>(),
      ];
      const res = await call('PATCH', `/admin/users/${target.id}`, {
        headers: await bearer(actor),
        browser: false,
        env: e,
        body: { role: 'admin', expected_updated_at: t?.updated_at },
      });
      expect(res.status).toBe(409);
      expect(await errCode(res)).toBe('admin.errStaffAtUniauth');
    });

    it('a school admin cannot touch an account that holds UniAuth staff roles even though its local role says student', async () => {
      const school = await createSchool();
      const actor = await createUser({ schoolId: school });
      await seed(
        actor.id,
        snap(actor.id, {
          staff: {
            ...staffOf(['unicou.school_admin', { schools: [school] }]),
            roles: [{ role: 'unicou_school_admin', scopeType: 'school', scopeValue: school }],
          },
        }),
      );
      const peer = await createUser({ schoolId: school });
      await seed(peer.id, snap(peer.id, { staff: staffOf(['unicou.admin', { global: true }]) }));
      const plain = await createUser({ schoolId: school });
      const e = mirrorEnv(fakeAuth().rpc);
      const patch = async (target: { id: string }) => {
        const r = await env.UNICOU_DB.prepare('SELECT updated_at FROM users WHERE id = ?').bind(target.id).first<{ updated_at: number }>();
        return call('PATCH', `/admin/users/${target.id}`, {
          headers: await bearer(actor),
          browser: false,
          env: e,
          body: { is_banned: true, expected_updated_at: r?.updated_at },
        });
      };
      const refused = await patch(peer);
      expect(refused.status).toBe(403);
      expect(await errCode(refused)).toBe('admin.errForbiddenTarget');
      expect((await patch(plain)).status).toBe(200);
    });
  });

  describe('terms', () => {
    const outdated = (id: string, accepted: string | null): UniAuthStanding =>
      snap(id, { version: 5, terms: { accepted: { unicou: accepted }, current: { unicou: { version: '2', publishedAt: 900 } } } });

    it('outdated by the mirror: one getStanding confirms; accepted at the account centre lets the person through', async () => {
      const u = await createUser();
      await seed(u.id, outdated(u.id, '1'));
      const f = fakeAuth((id) => okStanding(outdated(id, '2')));
      const e = mirrorEnv(f.rpc);
      const h = await bearer(u);
      const go = () => call('GET', '/courses', { headers: h, browser: false, env: e });
      expect((await go()).status).toBe(200);
      expect(f.calls).toHaveLength(1);
      await go();
      expect(f.calls).toHaveLength(1); // the mirror now holds version 2
    });

    it('still outdated after the confirmation: 403 errTermsRequired; routes that take pending terms are not held back', async () => {
      const u = await createUser();
      await seed(u.id, outdated(u.id, '1'));
      const f = fakeAuth((id) => okStanding(outdated(id, '1')));
      const e = mirrorEnv(f.rpc);
      const headers = await bearer(u);
      expect(await errCode(await call('GET', '/courses', { headers, browser: false, env: e }))).toBe('auth.errTermsRequired');
      expect(f.calls).toHaveLength(1);
      expect((await call('GET', '/me', { headers, browser: false, env: e })).status).toBe(200); // GET /me passes pending terms
      expect(f.calls).toHaveLength(1);
    });
  });

  it('the shadow comparison (legacy mode) logs where the mirror would have decided differently, and only then', async () => {
    const warn = vi.spyOn(console, 'warn').mockImplementation(() => undefined);
    try {
      const u = await createUser({ role: 'admin' });
      await seed(u.id, snap(u.id)); // UniAuth: not staff; UniCou: admin
      const user = await loadAuthUser(env, u.id);
      expect(user).not.toBeNull();
      if (user === null) return;
      expect(shadowCompare(user, Date.now(), 1)).toBe(true);
      expect(warn.mock.calls[0]?.[0]).toBe('[standing] mismatch');
      expect(shadowCompare(user, Date.now(), 0)).toBe(false); // not sampled
      const same = await createUser();
      await seed(same.id, snap(same.id));
      const plain = await loadAuthUser(env, same.id);
      if (plain !== null) expect(shadowCompare(plain, Date.now(), 1)).toBe(false);
    } finally {
      warn.mockRestore();
    }
  });
});

describe('refresh', () => {
  const refreshOf = async (userId: string, e: ReturnType<typeof testEnv>) => {
    const s = await issueSession(env, userId, 0, 'native');
    return () => rotateRefresh(e, { token: s.refreshToken, channel: 'body', originAllowed: true, meta: {} });
  };

  it('asks UniAuth exactly once, applies the answer, and a lost rotation race does not ask twice', async () => {
    const u = await createUser();
    const f = fakeAuth((id) => okStanding(snap(id, { version: 2, user: undefined })));
    const rotate = await refreshOf(u.id, mirrorEnv(f.rpc));
    await rotate();
    expect(f.calls).toHaveLength(1);
    expect(await row(u.id)).toMatchObject({ ua_version: 2 });
    expect((await row(u.id))?.ua_checked_at).not.toBeNull();
    // The same token again is a grace replay: no second call.
    await rotate();
    expect(f.calls).toHaveLength(1);
  });

  it('is the same in legacy mode (the mirror is kept current); local mode makes no call', async () => {
    const u = await createUser();
    const f = fakeAuth((id) => okStanding(snap(id, { version: 2 })));
    await (
      await refreshOf(u.id, testEnv({ AUTH_BACKEND: 'uniauth', UNICOU_AUTH: f.rpc }))
    )();
    expect(f.calls).toHaveLength(1);
    const v = await createUser();
    const g = fakeAuth();
    await (
      await refreshOf(v.id, testEnv({ UNICOU_AUTH: g.rpc }))
    )();
    expect(g.calls).toHaveLength(0);
  });

  it('a failed call writes nothing and the session continues; a known lock still refuses', async () => {
    const u = await createUser();
    const f = fakeAuth(() => new Error('down'));
    const e = mirrorEnv(f.rpc);
    await (
      await refreshOf(u.id, e)
    )();
    expect((await row(u.id))?.ua_version).toBeNull();
    const locked = await createUser();
    await seed(locked.id, lock(locked.id, 4));
    await expect((await refreshOf(locked.id, e))()).rejects.toMatchObject({ code: 'auth.errAccountRestricted' });
  });

  it('an id UniAuth does not know (a family made in local mode): rotates under legacy, is revoked under mirror', async () => {
    const answer = () => okStanding(snap('x', { status: 'not_found' }));
    const a = await createUser();
    await (
      await refreshOf(a.id, testEnv({ AUTH_BACKEND: 'uniauth', UNICOU_AUTH: fakeAuth(answer).rpc }))
    )();
    expect((await row(a.id))?.ua_version).toBeNull();
    const b = await createUser();
    await expect((await refreshOf(b.id, mirrorEnv(fakeAuth(answer).rpc)))()).rejects.toMatchObject({ code: 'auth.errSessionRevoked' });
  });

  it('a lock UniAuth reports ends the family; a raised tokenVersion ends every session; a deleted person is revoked', async () => {
    const a = await createUser();
    await expect((await refreshOf(a.id, mirrorEnv(fakeAuth((id) => okStanding(lock(id, 3))).rpc)))()).rejects.toMatchObject({
      code: 'auth.errAccountRestricted',
    });
    const b = await createUser();
    await seed(b.id, snap(b.id, { version: 2, tokenVersion: 1 }));
    await expect(
      (await refreshOf(b.id, mirrorEnv(fakeAuth((id) => okStanding(snap(id, { version: 3, tokenVersion: 2 }))).rpc)))(),
    ).rejects.toMatchObject({
      code: 'auth.errSessionRevoked',
    });
    expect((await row(b.id))?.token_version).toBe(1);
    const c = await createUser();
    await expect(
      (await refreshOf(c.id, mirrorEnv(fakeAuth((id) => okStanding(snap(id, { status: 'deleted' }))).rpc)))(),
    ).rejects.toMatchObject({ code: 'auth.errSessionRevoked' });
  });
});

describe('events', () => {
  const batchOf = (...bodies: UniAuthEventMessage[]) => {
    const acked: string[] = [];
    const messages = bodies.map((body) => ({ body, ack: () => acked.push(body.eventId), retry: () => undefined }));
    return { b: { queue: 'uniauth-events-unicou', messages } as unknown as MessageBatch, acked };
  };
  const ev = (e: UniAuthEvent): UniAuthEventMessage => ({ ...e, eventId: crypto.randomUUID(), at: Date.now() });

  it('snapshot events apply by version, in any order, any number of times, without a KV mark', async () => {
    const u = await createUser();
    const staff = snap(u.id, { version: 6, staff: staffOf(['unicou.admin', { global: true }]) });
    const kv = vi.spyOn(env.UNICOU_KV, 'get');
    const locked = ev({
      type: 'account.locked',
      userId: u.id,
      standing: lock(u.id, 7, { staff: { roles: [], permissions: {}, dormant: false } }),
    });
    const staffEv = ev({ type: 'staff.changed', userId: u.id, product: 'unicou', standing: staff });
    const { b, acked } = batchOf(locked, staffEv, locked);
    await handleUniAuthEvents(b, env);
    expect(acked).toHaveLength(3);
    expect(await row(u.id)).toMatchObject({ ua_version: 7, ua_status: 'locked' });
    expect(kv).not.toHaveBeenCalled();
    kv.mockRestore();
  });

  it('a lock that raised the token version ends every session; a duplicate or old one does not end them again', async () => {
    const u = await createUser();
    await applyStanding(env, snap(u.id, { version: 1, tokenVersion: 0 }), 'event');
    const lockEv = ev({ type: 'account.locked', userId: u.id, standing: lock(u.id, 2) });
    await handleUniAuthEvents(batchOf(lockEv).b, mirrorEnvOnly());
    expect((await row(u.id))?.token_version).toBe(1);
    await handleUniAuthEvents(batchOf(lockEv).b, mirrorEnvOnly());
    await handleUniAuthEvents(
      batchOf(ev({ type: 'standing.changed', userId: u.id, reason: 'resync', standing: snap(u.id, { version: 1 }) })).b,
      mirrorEnvOnly(),
    );
    expect((await row(u.id))?.token_version).toBe(1);
  });

  it('unlock arrives as a newer snapshot and the next request passes', async () => {
    const u = await createUser();
    await applyStanding(env, lock(u.id, 2), 'event');
    const e = mirrorEnv(fakeAuth().rpc);
    await seed(u.id, lock(u.id, 2));
    expect(await errCode(await me(u, e))).toBe('auth.errAccountRestricted');
    await handleUniAuthEvents(
      batchOf(ev({ type: 'account.unlocked', userId: u.id, standing: snap(u.id, { version: 3, tokenVersion: 1 }) })).b,
      e,
    );
    expect((await me(u, e)).status).toBe(200);
  });

  it('an event for someone UniCou has never seen is acknowledged and ignored', async () => {
    const { b, acked } = batchOf(ev({ type: 'staff.changed', userId: 'stranger', product: 'unicou', standing: snap('stranger') }));
    await handleUniAuthEvents(b, env);
    expect(acked).toHaveLength(1);
  });

  it('events without standing (UniAuth in legacy mode): account.locked still ends every session, the rest is ignored', async () => {
    const u = await createUser();
    await handleUniAuthEvents(batchOf(ev({ type: 'account.locked', userId: u.id })).b, env);
    expect((await row(u.id))?.token_version).toBe(1);
    await handleUniAuthEvents(batchOf(ev({ type: 'staff.changed', userId: u.id, product: 'unicou' })).b, env);
    expect((await row(u.id))?.ua_version).toBeNull();
  });

  it('under legacy a lock event with a snapshot still always ends every session', async () => {
    const u = await createUser();
    await applyStanding(env, snap(u.id, { version: 1, tokenVersion: 1 }), 'event');
    await handleUniAuthEvents(
      batchOf(ev({ type: 'account.locked', userId: u.id, standing: lock(u.id, 2, { tokenVersion: 1 }) })).b,
      testEnv({ AUTH_BACKEND: 'uniauth' }),
    );
    expect((await row(u.id))?.token_version).toBe(1);
  });
});

function mirrorEnvOnly() {
  return testEnv({ AUTH_BACKEND: 'uniauth', UA_STANDING: 'mirror' });
}

describe('sign-in and write-through', () => {
  const au = (id: string) => ({
    id,
    email: `${id}@example.com`,
    emailVerified: true,
    username: null,
    displayName: 'Ua',
    givenName: null,
    familyName: null,
    avatarUrl: null,
    locale: 'en' as const,
    tokenVersion: 0,
    profileVersion: 1,
    hasPassword: true,
    passkeyRequired: false,
  });
  const loginBody = (id: string) => ({ email: `${id}@example.com`, password: 'whatever-pw', client: 'web', turnstile_token: 't' });
  const signIn = (answer: unknown, over: Record<string, string> = {}) => {
    const f = fakeAuth();
    (f.rpc as unknown as Record<string, unknown>)['signInWithPassword'] = () => Promise.resolve(answer);
    return { f, env: mirrorEnv(f.rpc, over) };
  };

  it('mirrors the standing of the sign-in result: the first request asks UniAuth nothing and the staff power is there', async () => {
    const t = turnstile(true);
    try {
      const id = 'ua-standing-1';
      const standing = snap(id, { version: 7, tokenVersion: 3, staff: staffOf(['unicou.admin', { global: true }]), user: au(id) });
      const { f, env: e } = signIn({ ok: true, data: { user: au(id), standing, consentsRequired: [] } });
      const res = await call('POST', '/auth/login', { body: loginBody(id), env: e });
      expect(res.status).toBe(200);
      expect(await res.json()).toMatchObject({ user: { role: 'admin', admin_scope: 'platform' } });
      expect(await row(id)).toMatchObject({ ua_version: 7, ua_token_version: 3 });
      expect((await row(id))?.ua_checked_at).not.toBeNull();
      expect((await call('GET', '/admin/overview', { headers: await bearer({ id }), browser: false, env: e })).status).toBe(200);
      expect(f.calls).toHaveLength(0);
    } finally {
      t.restore();
    }
  });

  it("UniAuth's refusal for a restricted person reaches the client with the details in snake_case", async () => {
    const t = turnstile(true);
    try {
      const { env: e } = signIn({
        ok: false,
        code: 'auth.errAccountRestricted',
        extra: {
          kind: 'suspension',
          reasonCode: 'spam',
          publicNote: 'Too many posts',
          expiresAt: 1790000000000,
          appealUrl: 'https://x.test/appeal',
        },
      });
      const res = await call('POST', '/auth/login', { body: loginBody('ua-standing-2'), env: e });
      expect(res.status).toBe(403);
      expect(await errCode(res)).toBe('auth.errAccountRestricted');
      expect(await res.json()).toMatchObject({
        error: {
          kind: 'suspension',
          reason_code: 'spam',
          public_note: 'Too many posts',
          expires_at: 1790000000000,
          appeal_url: 'https://x.test/appeal',
        },
      });
      const staff = signIn({ ok: false, code: 'auth.errStaffPasskeyRequired' });
      const res2 = await call('POST', '/auth/login', { body: loginBody('ua-standing-2'), env: staff.env });
      expect(res2.status).toBe(409);
      expect(await errCode(res2)).toBe('auth.errStaffPasskeyRequired');
    } finally {
      t.restore();
    }
  });

  it('a sign-in after a UniAuth password change (token version up) ends the older sessions and signs the new one with the new counter', async () => {
    const t = turnstile(true);
    try {
      const id = 'ua-standing-3';
      const login = (tv: number) =>
        signIn({ ok: true, data: { user: au(id), standing: snap(id, { version: tv + 1, tokenVersion: tv, user: au(id) }) } }).env;
      await call('POST', '/auth/login', { body: loginBody(id), env: login(0) });
      expect((await row(id))?.token_version).toBe(0);
      const res = await call('POST', '/auth/login', { body: loginBody(id), env: login(1) });
      expect(res.status).toBe(200);
      expect((await row(id))?.token_version).toBe(1);
    } finally {
      t.restore();
    }
  });

  it('accepting the terms writes the answer through: the next request is not held back and asks nothing', async () => {
    const u = await createUser({ termsAccepted: false });
    await seed(
      u.id,
      snap(u.id, { version: 1, terms: { accepted: { unicou: '1' }, current: { unicou: { version: '2', publishedAt: 500 } } } }),
    );
    const getTerms = vi.fn().mockResolvedValue({ ok: true, data: { documents: [{ document: 'unicou', version: '2' }] } });
    const acceptConsents = vi.fn().mockResolvedValue({
      ok: true,
      data: {
        missing: [],
        standing: snap(u.id, { version: 2, terms: { accepted: { unicou: '2' }, current: { unicou: { version: '2', publishedAt: 500 } } } }),
      },
    });
    const f = fakeAuth();
    const rpc = f.rpc as unknown as Record<string, unknown>;
    rpc['getTerms'] = getTerms;
    rpc['acceptConsents'] = acceptConsents;
    const e = mirrorEnv(f.rpc);
    const accepted = await call('POST', '/me/terms', { body: { version: POLICY.TERMS_VERSION }, headers: await bearer(u), env: e });
    expect(accepted.status).toBeLessThan(300);
    expect(await row(u.id)).toMatchObject({ ua_version: 2 });
    expect((await call('GET', '/courses', { headers: await bearer(u), browser: false, env: e })).status).toBe(200);
    expect(f.getStanding).not.toHaveBeenCalled();
  });
});
