import { d1 } from '../pg';
/** Invitation expiry: visible on the roster, renewed by staff and by teaching, and kept equal with UniAuth. */
import { env } from 'cloudflare:workers';
import { beforeEach, describe, expect, it, vi } from 'vitest';
import { cleanup } from '../../src/jobs/cleanup';
import { POLICY } from '../../src/lib/policy';
import type { UniAuthRpc } from '../../src/lib/uniauth';
import { authBreakerOpen, resetAuthBreaker } from '../../src/lib/uniauthCall';
import { call, errCode, testEnv } from '../helpers/app';
import { addMember, bearer, createCourse, createUser } from '../helpers/fixtures';

const DAY = 86_400_000;

async function course() {
  const teacher = await createUser({ role: 'teacher' });
  const cid = await createCourse(teacher, { joinCode: null });
  return { teacher, cid, headers: await bearer(teacher) };
}

/** A pending (invited, never signed in) student of [cid] whose invitation ends in [days]. */
async function invitee(cid: string, days: number, seat: number) {
  const u = await createUser({ activated: false });
  await setExpiry(u.id, Date.now() + days * DAY);
  await addMember(cid, u, 'student', seat);
  return u;
}

const setExpiry = (id: string, at: number | null) => d1.prepare('UPDATE users SET invite_expires_at = ? WHERE id = ?').bind(at, id).run();
const expiryOf = async (id: string) =>
  (await d1.prepare('SELECT invite_expires_at AS at FROM users WHERE id = ?').bind(id).first<{ at: number | null }>())?.at ?? null;
const fullTerm = () => Date.now() + POLICY.INVITE_TTL - 60_000;

interface Members {
  results: { user_id: string; activated: boolean; invite_expires_at: number | null }[];
  invites: { pending: number; expiring_soon: number; earliest_expires_at: number | null; warning_days: number };
}

/** Teaching, as the renewal job sees it: a roll call opened now. */
async function teach(cid: string, headers: Record<string, string>) {
  const res = await call('POST', `/courses/${cid}/attendance`, { headers, body: { mode: 'manual' } });
  expect(res.status).toBe(201);
}

describe('invitation expiry', () => {
  it('lasts long enough for a roster imported in the winter break', () => {
    expect(POLICY.INVITE_TTL).toBe(90 * DAY);
  });

  it('is shown per member, with how many are about to lapse (also on the course badges)', async () => {
    const { cid, headers } = await course();
    const soon = await invitee(cid, 3, 1);
    const later = await invitee(cid, 60, 2);
    const signedIn = await createUser();
    await addMember(cid, signedIn, 'student', 3);

    const body = await (await call('GET', `/courses/${cid}/members`, { headers })).json<Members>();
    const by = new Map(body.results.map((r) => [r.user_id, r]));
    expect(by.get(soon.id)?.invite_expires_at).toBe(await expiryOf(soon.id));
    expect(by.get(later.id)?.invite_expires_at).toBe(await expiryOf(later.id));
    expect(by.get(signedIn.id)?.invite_expires_at).toBeNull();
    expect(body.invites).toEqual({ pending: 2, expiring_soon: 1, earliest_expires_at: await expiryOf(soon.id), warning_days: 14 });
    const badges = await (await call('GET', `/courses/${cid}/badges`, { headers })).json<{ invites_expiring: number }>();
    expect(badges.invites_expiring).toBe(1);
  });

  it('staff renew one or all; a later date is never pulled in; only this course’s unclaimed ones', async () => {
    const { cid, headers } = await course();
    const a = await invitee(cid, 3, 1);
    const b = await invitee(cid, 5, 2);
    const far = await invitee(cid, 150, 3);
    const farAt = await expiryOf(far.id);
    const other = await course();
    const elsewhere = await invitee(other.cid, 3, 1);
    const elsewhereAt = await expiryOf(elsewhere.id);

    const one = await call('POST', `/courses/${cid}/members/${a.id}/invite/renew`, { headers });
    expect(one.status).toBe(200);
    expect(await one.json()).toMatchObject({ renewed: 1, activated: 0, not_renewed: 0 });
    expect(await expiryOf(a.id)).toBeGreaterThan(fullTerm());
    expect(await expiryOf(b.id)).toBeLessThan(Date.now() + 6 * DAY);

    const all = await call('POST', `/courses/${cid}/invites/renew`, { headers });
    expect(await all.json()).toMatchObject({ renewed: 3, activated: 0, not_renewed: 0 });
    expect(await expiryOf(b.id)).toBeGreaterThan(fullTerm());
    expect(await expiryOf(far.id)).toBe(farAt);
    expect(await expiryOf(elsewhere.id)).toBe(elsewhereAt);

    const outsider = await call('POST', `/courses/${cid}/members/${elsewhere.id}/invite/renew`, { headers });
    expect(outsider.status).toBe(404);
    const signedIn = await createUser();
    await addMember(cid, signedIn, 'student', 4);
    const claimed = await call('POST', `/courses/${cid}/members/${signedIn.id}/invite/renew`, { headers });
    expect(await errCode(claimed)).toBe('roster.errInviteNotPending');
  });

  it('the hourly cleanup renews the invitations of courses being taught, before it deletes expired ones', async () => {
    const taught = await course();
    const lapsed = await invitee(taught.cid, -1, 1);
    const stale = await invitee(taught.cid, 30, 2);
    const recent = await invitee(taught.cid, 88, 3); // renewed 2 days ago: not again yet
    const recentAt = await expiryOf(recent.id);
    await teach(taught.cid, taught.headers);

    const idle = await course();
    const waiting = await invitee(idle.cid, 30, 1);
    const waitingAt = await expiryOf(waiting.id);
    const gone = await invitee(idle.cid, -1, 2);

    const report = await cleanup(env);
    expect(report.failedSteps).toEqual([]);
    expect(report.invitesRenewed).toBeGreaterThanOrEqual(2);
    expect(await expiryOf(lapsed.id)).toBeGreaterThan(fullTerm());
    expect(await expiryOf(stale.id)).toBeGreaterThan(fullTerm());
    expect(await expiryOf(recent.id)).toBe(recentAt);
    expect(await expiryOf(waiting.id)).toBe(waitingAt);
    expect(await d1.prepare('SELECT 1 FROM users WHERE id = ?').bind(gone.id).first()).toBeNull();
  });
});

/** A UNICOU_AUTH holding invites like UniAuth does: createInvite and extendInvites answer with the date they stored. */
function fakeAuth(over: Partial<Record<'activated' | 'unknown', string[]>> = {}) {
  const createInvite = vi.fn((i: { email: string; expiresAt?: number }) =>
    Promise.resolve({
      ok: true,
      data: { userId: `ua-${i.email.split('@')[0] ?? ''}`, created: true, activated: false, expiresAt: i.expiresAt },
    }),
  );
  const extendInvites = vi.fn((i: { userIds: string[]; expiresAt: number }) =>
    Promise.resolve({
      ok: true,
      data: {
        invites: i.userIds
          .filter((u) => !over.activated?.includes(u) && !over.unknown?.includes(u))
          .map((userId) => ({ userId, expiresAt: i.expiresAt })),
        activated: i.userIds.filter((u) => over.activated?.includes(u)),
      },
    }),
  );
  const rpc = { createInvite, extendInvites } as unknown as UniAuthRpc;
  return { createInvite, extendInvites, env: testEnv({ AUTH_BACKEND: 'uniauth', UNICOU_AUTH: rpc }) };
}

describe('a roster import with AUTH_BACKEND=uniauth', () => {
  type Invite = { email: string; displayName?: string };
  type Batch = { invites: Invite[]; expiresAt?: number };
  const idOf = (email: string) => `ua-${email.split('@')[0] ?? ''}`;
  const answer = (i: Invite) => ({ userId: idOf(i.email), created: true, activated: i.email.startsWith('known') });
  /** [over]: a UniAuth that lacks the batch, or fails. */
  function auth(over: Record<string, unknown> = {}) {
    const createInvite = vi.fn((i: Invite) => Promise.resolve({ ok: true, data: answer(i) }));
    const createInvites = vi.fn((b: Batch) => Promise.resolve({ ok: true, data: b.invites.map(answer) }));
    const { extendInvites } = fakeAuth();
    const rpc = { createInvite, createInvites, extendInvites, ...over } as unknown as UniAuthRpc;
    return { createInvite, createInvites, env: testEnv({ AUTH_BACKEND: 'uniauth', UNICOU_AUTH: rpc }) };
  }
  async function importRows(emails: string[], e: ReturnType<typeof testEnv>) {
    const { cid, headers } = await course();
    const csv = ['name,email', ...emails.map((m, i) => `N${i},${m}`)].join('\n');
    const preview = await call('POST', `/courses/${cid}/roster-imports`, { headers, body: { csv }, env: e });
    expect(preview.status).toBe(201);
    const { import_id: id } = await preview.json<{ import_id: string }>();
    const commit = () => call('POST', `/roster-imports/${id}/commit`, { headers, env: e });
    const members = async () =>
      (
        await d1
          .prepare(
            `SELECT u.id, u.email, u.display_name AS name, u.activated_at IS NOT NULL AS active FROM course_members m JOIN users u ON u.id = m.user_id
              WHERE m.course_id = ? AND m.course_role = 'student' ORDER BY m.seat_no`,
          )
          .bind(cid)
          .all<{ id: string; email: string; name: string; active: boolean }>()
      ).results;
    return { commit, members };
  }
  const emails = (n: number, prefix = 'new') => {
    const run = crypto.randomUUID().slice(0, 8);
    return Array.from({ length: n }, (_, i) => `${prefix}-${run}-${i}@school.edu`);
  };
  /** The bound test Worker has no such method, so this is the runtime's own error (vitest.config.ts). */
  const absent = vi.fn((b: Batch) => env.UNICOU_AUTH.createInvites(b));

  beforeEach(() => {
    resetAuthBreaker();
    absent.mockClear();
  });

  it('asks for up to 200 accounts at a time and gives each row its own id', async () => {
    const rows = [...emails(1, 'known'), ...emails(200)];
    const f = auth();
    const i = await importRows(rows, f.env);
    expect((await i.commit()).status).toBe(200);
    expect(f.createInvites.mock.calls.map(([b]) => b.invites.length)).toEqual([200, 1]);
    expect(f.createInvites.mock.calls[0]?.[0].invites[0]).toEqual({ email: rows[0], displayName: 'N0' });
    expect(f.createInvites.mock.calls[0]?.[0].expiresAt).toBeGreaterThan(fullTerm());
    expect(f.createInvite).not.toHaveBeenCalled();
    const members = await i.members();
    expect(members.map((m) => [m.id, m.email, m.name])).toEqual(rows.map((email, n) => [idOf(email), email, `N${n}`]));
    expect(members.filter((m) => m.active).map((m) => m.email)).toEqual([rows[0]]);
  });

  it('a UniAuth without the batch is asked once, then one account at a time, and that is no outage', async () => {
    const warn = vi.spyOn(console, 'warn').mockImplementation(() => undefined);
    // A call that counts towards the breaker leaves this line; more imports than it takes to open it.
    for (let n = 0; n <= POLICY.UNIAUTH_BREAKER_FAILURES; n++) {
      const rows = emails(n === 0 ? 201 : 2);
      const f = auth({ createInvites: absent });
      const i = await importRows(rows, f.env);
      expect((await i.commit()).status).toBe(200);
      expect(f.createInvite).toHaveBeenCalledTimes(rows.length);
      expect((await i.members()).map((m) => m.id)).toEqual(rows.map(idOf));
    }
    expect(absent).toHaveBeenCalledTimes(POLICY.UNIAUTH_BREAKER_FAILURES + 1);
    expect(authBreakerOpen()).toBe(false);
    expect(warn.mock.calls.filter(([line]) => String(line).includes('uniauth.call_failed'))).toEqual([]);
    warn.mockRestore();
  });

  it.each([
    ['refuses', () => Promise.resolve({ ok: false, code: 'common.errThrottled' }), 429],
    ['is down', () => Promise.reject(new Error('down')), 503],
    // Its own bug, not a missing batch: it must not be hidden by asking one by one.
    ['breaks', () => Promise.reject(new TypeError('The RPC receiver does not implement the method "other".')), 503],
    ['answers for fewer accounts', () => Promise.resolve({ ok: true, data: [] }), 503],
  ])('when UniAuth %s nothing is imported, and the import can be tried again', async (_what, createInvites, status) => {
    const warn = vi.spyOn(console, 'warn').mockImplementation(() => undefined);
    const f = auth();
    f.createInvites.mockImplementationOnce(createInvites as unknown as typeof f.createInvites);
    const rows = emails(3);
    const i = await importRows(rows, f.env);
    expect((await i.commit()).status).toBe(status);
    expect(f.createInvite).not.toHaveBeenCalled();
    expect(await i.members()).toEqual([]);
    expect((await i.commit()).status).toBe(200);
    expect((await i.members()).map((m) => m.id)).toEqual(rows.map(idOf));
    warn.mockRestore();
  });
});

describe('invitation expiry with AUTH_BACKEND=uniauth', () => {
  it('a new invitation asks UniAuth for the same date UniCou keeps', async () => {
    const { cid, headers } = await course();
    const f = fakeAuth();
    const email = `sync-${crypto.randomUUID()}@school.edu`;
    const res = await call('POST', `/courses/${cid}/members`, { headers, body: { email }, env: f.env });
    expect(res.status).toBe(201);
    expect(f.createInvite.mock.calls[0]?.[0].expiresAt).toBeGreaterThan(fullTerm());
    const sent = f.extendInvites.mock.calls[0]?.[0];
    const row = await d1
      .prepare('SELECT id, invite_expires_at AS at FROM users WHERE email = ?')
      .bind(email)
      .first<{ id: string; at: number }>();
    expect(sent?.userIds).toEqual([row?.id]);
    expect(row?.at).toBe(sent?.expiresAt);
  });

  it('renewal stores what UniAuth confirms: claimed ones are activated, unknown ones keep their date', async () => {
    const { cid, headers } = await course();
    const ok = await invitee(cid, 3, 1);
    const claimed = await invitee(cid, 3, 2);
    const unknown = await invitee(cid, 3, 3);
    const unknownAt = await expiryOf(unknown.id);
    const f = fakeAuth({ activated: [claimed.id], unknown: [unknown.id] });
    const res = await call('POST', `/courses/${cid}/invites/renew`, { headers, env: f.env });
    expect(await res.json()).toMatchObject({ renewed: 1, activated: 1, not_renewed: 1 });
    expect(f.extendInvites).toHaveBeenCalledTimes(1);
    expect(await expiryOf(ok.id)).toBe(f.extendInvites.mock.calls[0]?.[0].expiresAt);
    expect(await expiryOf(unknown.id)).toBe(unknownAt);
    expect(await expiryOf(claimed.id)).toBeNull();
  });

  it('UniAuth down: a manual renewal fails and extends nothing; the cleanup carries on', async () => {
    const { cid, headers } = await course();
    const u = await invitee(cid, 3, 1);
    const at = await expiryOf(u.id);
    await teach(cid, headers);
    const down = testEnv({
      AUTH_BACKEND: 'uniauth',
      UNICOU_AUTH: { extendInvites: () => Promise.reject(new Error('down')) } as unknown as UniAuthRpc,
    });
    expect((await call('POST', `/courses/${cid}/invites/renew`, { headers, env: down })).status).toBeGreaterThanOrEqual(500);
    expect((await cleanup(down)).failedSteps).toContain('inviteRenewal');
    expect(await expiryOf(u.id)).toBe(at);
  });
});
