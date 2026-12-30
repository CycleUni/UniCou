/**
 * People who made themselves teachers and open no course (SDD §22.108): the notice at 23 days, back to student at 30 and never sooner
 * than 7 days after the notice, and above all who is never touched: anybody confirmed, and anybody who has taught.
 */
import { d1 } from '../pg';
import { env } from 'cloudflare:workers';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { withDb } from '../../src/db';
import type { Env } from '../../src/env';
import { purgeDeletedCourses } from '../../src/jobs/purgeCourses';
import { selfTeacherExpiry } from '../../src/jobs/selfTeacherExpiry';
import { POLICY } from '../../src/lib/policy';
import { DAY, setClock } from '../../src/lib/time';
import { call, fakeQueue, pushItems, testEnv } from '../helpers/app';
import { addMember, bearer, createCourse, createUser, type TestUser } from '../helpers/fixtures';
import { blocked, transaction } from '../helpers/locks';

const T0 = Date.UTC(2027, 5, 1, 23, 17);
const NOTHING = { settled: 0, dropped: 0, demoted: 0, noticed: 0, failed: 0, backlog: false };

/** Somebody who made themselves a teacher `days` before T0; `notified`: told that many days before. */
async function selfMade(days: number, o: { notified?: number; user?: Parameters<typeof createUser>[0] } = {}): Promise<TestUser> {
  const u = await createUser({ role: 'teacher', ...o.user });
  await d1
    .prepare('INSERT INTO self_teachers (user_id, since, notified_at) VALUES (?, ?, ?)')
    .bind(u.id, T0 - days * DAY, o.notified === undefined ? null : T0 - o.notified * DAY)
    .run();
  return u;
}
const row = (u: TestUser) =>
  d1
    .prepare('SELECT since, notified_at FROM self_teachers WHERE user_id = ?')
    .bind(u.id)
    .first<{ since: number; notified_at: number | null }>();
const role = async (u: TestUser) => (await d1.prepare('SELECT role FROM users WHERE id = ?').bind(u.id).first<{ role: string }>())?.role;
const inbox = async (u: TestUser) =>
  (
    await d1
      .prepare('SELECT kind, title, body, link, created_at FROM notifications WHERE user_id = ? ORDER BY id')
      .bind(u.id)
      .all<{ kind: string; title: string; body: string; link: string; created_at: number }>()
  ).results;
const kinds = async (u: TestUser) => (await inbox(u)).map((n) => n.kind);
const audits = async (u: TestUser) =>
  (
    await d1
      .prepare(`SELECT actor_id, target_type FROM audit_events WHERE action = 'teacher.self_expired' AND target_id = ?`)
      .bind(u.id)
      .all()
  ).results;
const setUser = (u: TestUser, set: string) => d1.prepare(`UPDATE users SET ${set} WHERE id = ?`).bind(u.id).run();
const setCourse = (cid: string, set: string) => d1.prepare(`UPDATE courses SET ${set} WHERE id = ?`).bind(cid).run();
const setMember = (cid: string, u: TestUser, set: string) =>
  d1.prepare(`UPDATE course_members SET ${set} WHERE course_id = ? AND user_id = ?`).bind(cid, u.id).run();

let restore: (() => void) | undefined;
/** The job as the cron runs it, `days` after T0. */
async function run(days = 0, e: Env = env) {
  restore = setClock(() => T0 + days * DAY);
  try {
    return await withDb(undefined, () => selfTeacherExpiry(e));
  } finally {
    restore();
    restore = undefined;
  }
}

beforeEach(async () => {
  await d1.prepare('DELETE FROM self_teachers').run();
});
afterEach(() => {
  restore?.();
  vi.restoreAllMocks();
});

describe('self-made teachers: notice, then back to student', () => {
  it('tells at 23 days, not at 22; goes back at 30, not at 29; each once', async () => {
    const u = await selfMade(22);
    expect(await run()).toEqual(NOTHING);
    expect(await run(1)).toEqual({ ...NOTHING, noticed: 1 });
    expect(await row(u)).toEqual({ since: T0 - 22 * DAY, notified_at: T0 + DAY });
    expect(await inbox(u)).toEqual([
      {
        kind: 'self_teacher_expiring',
        title: '教師身分將在 7 天後停用',
        body: '尚未建立課程。如需保留教師身分，請在期限前建立課程（範例課程不計入）。',
        link: '/me/profile',
        created_at: T0 + DAY,
      },
    ]);
    expect(await run(1)).toEqual(NOTHING);
    expect(await run(7)).toEqual(NOTHING);
    expect(await role(u)).toBe('teacher');

    expect(await run(8)).toEqual({ ...NOTHING, demoted: 1 });
    expect([await role(u), await row(u)]).toEqual(['student', null]);
    expect((await inbox(u))[1]).toEqual({
      kind: 'self_teacher_expired',
      title: '教師身分已停用，帳號改回學生',
      body: '超過 30 天未建立課程。資料均會保留；如需開課，可在個人資料重新啟用教師身分。',
      link: '/me/profile',
      created_at: T0 + 8 * DAY,
    });
    expect(await audits(u)).toEqual([{ actor_id: null, target_type: 'user' }]);
    expect(await run(8)).toEqual(NOTHING);
    expect(await inbox(u)).toHaveLength(2);
  });

  it('one from long ago gets the notice first, and the full 7 days from it', async () => {
    const u = await selfMade(300);
    expect(await run()).toEqual({ ...NOTHING, noticed: 1 });
    expect(await run(6.99)).toEqual(NOTHING);
    expect(await role(u)).toBe('teacher');
    expect(await run(7)).toEqual({ ...NOTHING, demoted: 1 });
  });

  it('30 days count even when the notice is older than 7', async () => {
    const u = await selfMade(29, { notified: 20 });
    expect(await run()).toEqual(NOTHING);
    expect(await run(1)).toEqual({ ...NOTHING, demoted: 1 });
    expect(await role(u)).toBe('student');
  });

  it('counts the 7 days from each message, also when the run takes long', async () => {
    const people = [await selfMade(40), await selfMade(40), await selfMade(40)];
    let clock = T0;
    restore = setClock(() => (clock += 60_000));
    expect(await withDb(undefined, () => selfTeacherExpiry(env))).toMatchObject({ noticed: 3 });
    const told = await Promise.all(people.map(async (u) => (await inbox(u))[0]?.created_at));
    expect(await Promise.all(people.map(async (u) => (await row(u))?.notified_at))).toEqual(told);
    expect(new Set(told).size).toBe(3);
  });

  it('is in the language of the person; both push, to a page the installed Apps open', async () => {
    const u = await selfMade(23, { user: { locale: 'en' } });
    const { sent, queue } = fakeQueue();
    const e = testEnv({ UNICOU_PUSH_QUEUE: queue, FCM_SERVICE_ACCOUNT: '{}' });
    await run(0, e);
    await run(7, e);
    expect((await inbox(u)).map((n) => n.title)).toEqual(['Teacher access ends in 7 days', 'Teacher access has ended']);
    expect(pushItems(sent).map((i) => [i.user_id, i.inbox_kind, i.link])).toEqual([
      [u.id, 'self_teacher_expiring', '/me/profile'],
      [u.id, 'self_teacher_expired', '/me/profile'],
    ]);
  });

  it('changes the role only: still signed in, own sample course kept, no new course; a teacher again gets a new 30 days', async () => {
    const u = await selfMade(30, { notified: 7 });
    const h = await bearer(u);
    const sample = await createCourse(u);
    await setCourse(sample, 'is_sample = 1');
    expect(await run()).toEqual({ ...NOTHING, demoted: 1 });
    expect((await call('GET', `/courses/${sample}`, { headers: h })).status).toBe(200);
    expect((await call('POST', '/courses', { headers: h, body: { title: 'New' } })).status).toBe(403);
    expect((await call('DELETE', `/courses/${sample}/sample`, { headers: h })).status).toBe(204);

    const again = await call('POST', '/me/teacher-application', {
      headers: h,
      body: { school_id: null },
      env: testEnv({ TEACHER_REVIEW: '0' }),
    });
    expect(again.status, await again.clone().text()).toBe(201);
    expect(await role(u)).toBe('teacher');
    const fresh = await row(u);
    expect(fresh?.notified_at).toBeNull();
    const start = ((fresh?.since ?? 0) - T0) / DAY;
    expect(await run(start + 22.9)).toEqual(NOTHING);
    expect(await run(start + 23)).toEqual({ ...NOTHING, noticed: 1 });
    expect(await run(start + 30)).toEqual({ ...NOTHING, demoted: 1 });
  });

  it('works through more people than one round takes', async () => {
    const [old, fresh] = [
      await Promise.all(Array.from({ length: 30 }, () => selfMade(40, { notified: 10 }))),
      await Promise.all(Array.from({ length: 30 }, () => selfMade(25))),
    ];
    expect(await run()).toEqual({ ...NOTHING, demoted: 30, noticed: 30 });
    for (const u of old) expect(await kinds(u)).toEqual(['self_teacher_expired']);
    for (const u of fresh) expect(await kinds(u)).toEqual(['self_teacher_expiring']);
  });

  it('a message that cannot be written changes nothing, does not stop the others, and is tried again', async () => {
    const [due, told] = [await selfMade(40), await selfMade(40, { notified: 10 })];
    const others = [await selfMade(25), await selfMade(31, { notified: 8 })] as const;
    await d1
      .prepare(
        `CREATE FUNCTION refuse_notice() RETURNS trigger LANGUAGE plpgsql AS $$ BEGIN
           IF NEW.user_id IN ('${due.id}', '${told.id}') THEN RAISE EXCEPTION 'refused'; END IF; RETURN NEW; END $$`,
      )
      .run();
    await d1.prepare('CREATE TRIGGER refuse_notice BEFORE INSERT ON notifications FOR EACH ROW EXECUTE FUNCTION refuse_notice()').run();
    try {
      expect(await run()).toEqual({ ...NOTHING, demoted: 1, noticed: 1, failed: 2 });
      expect((await row(due))?.notified_at).toBeNull();
      expect([await role(told), (await row(told))?.notified_at, await audits(told)]).toEqual(['teacher', T0 - 10 * DAY, []]);
      expect(await role(others[1])).toBe('student');
    } finally {
      await d1.prepare('DROP TRIGGER refuse_notice ON notifications').run();
      await d1.prepare('DROP FUNCTION refuse_notice()').run();
    }
    expect(await run()).toEqual({ ...NOTHING, demoted: 1, noticed: 1 });
  });

  it('writes counts to the log, no people', async () => {
    const [a, b] = [await selfMade(25), await selfMade(40, { notified: 10 })];
    const lines: string[] = [];
    for (const m of ['log', 'info', 'warn', 'error'] as const)
      vi.spyOn(console, m).mockImplementation((...x: unknown[]) => void lines.push(x.join(' ')));
    await run();
    expect(lines.filter((l) => l.includes('self_teachers.expiry'))).toHaveLength(1);
    expect(lines.join('\n')).not.toMatch(new RegExp(`${a.id}|${b.id}`));
  });
});

describe('self-made teachers: who stays', () => {
  it('a teacher without a row was confirmed by somebody: never touched', async () => {
    const u = await createUser({ role: 'teacher' });
    expect(await run(3000)).toEqual(NOTHING);
    expect([await role(u), await inbox(u)]).toEqual(['teacher', []]);
  });

  it.each([
    ['open', 'rev = rev'],
    ['archived', 'archived_at = 1'],
    ['deleted', 'deleted_at = 1'],
  ])('an own course counts for good: %s', async (_, set) => {
    const u = await selfMade(40, { notified: 10 });
    await setCourse(await createCourse(u), set);
    expect(await run()).toEqual({ ...NOTHING, settled: 1 });
    expect([await role(u), await row(u), await inbox(u)]).toEqual(['teacher', null, []]);
    expect(await run(3000)).toEqual(NOTHING);
  });

  it('a sample course does not count', async () => {
    const u = await selfMade(40, { notified: 10 });
    await setCourse(await createCourse(u), 'is_sample = 1');
    expect(await run()).toEqual({ ...NOTHING, demoted: 1 });
  });

  it('a course made and deleted between two runs counts, though the cleanup removes it before the next one', async () => {
    await purgeDeletedCourses(env); // what other tests left
    const [u, co, sampler] = [await selfMade(1), await selfMade(1), await selfMade(1)];
    const [cid, sample] = [await createCourse(u), await createCourse(sampler)];
    await addMember(cid, co, 'ta');
    await setMember(cid, co, `course_role = 'owner'`);
    await setCourse(sample, 'is_sample = 1');
    for (const id of [cid, sample]) await setCourse(id, 'deleted_at = 1');
    expect(await purgeDeletedCourses(env)).toMatchObject({ courses: 2 });
    expect([await row(u), await row(co)]).toEqual([null, null]);
    expect(await row(sampler)).not.toBeNull();
  });

  it.each([
    ['now', `course_role = 'owner'`],
    ['in the past', `course_role = 'owner', status = 'removed', removed_at = 1`],
  ])('a co-teacher %s counts like an owner', async (_, set) => {
    const u = await selfMade(40, { notified: 10 });
    const cid = await createCourse(await createUser({ role: 'teacher' }));
    await addMember(cid, u, 'ta');
    await setMember(cid, u, set);
    expect(await run()).toEqual({ ...NOTHING, settled: 1 });
    expect(await role(u)).toBe('teacher');
  });

  it('a teaching assistant is neither told nor sent back while they are one; afterwards they get the notice and 7 days', async () => {
    const [told, untold] = [await selfMade(40, { notified: 10 }), await selfMade(40)];
    const cid = await createCourse(await createUser({ role: 'teacher' }));
    for (const u of [told, untold]) await addMember(cid, u, 'ta');
    expect(await run()).toEqual({ ...NOTHING, dropped: 1 });
    expect(await run(100)).toEqual(NOTHING);
    for (const u of [told, untold]) {
      expect([await role(u), (await row(u))?.since]).toEqual(['teacher', T0 - 40 * DAY]);
      await setMember(cid, u, `status = 'removed', removed_at = 1`);
    }
    expect(await run(101)).toEqual({ ...NOTHING, noticed: 2 });
    expect(await run(107)).toEqual(NOTHING);
    expect(await run(108)).toEqual({ ...NOTHING, demoted: 2 });
  });

  it('a student in a course is no assistant', async () => {
    const u = await selfMade(40, { notified: 10 });
    await addMember(await createCourse(await createUser({ role: 'teacher' })), u, 'student', 1);
    expect(await run()).toEqual({ ...NOTHING, demoted: 1 });
  });

  it.each([
    ['is_banned = 1', 'is_banned = 0'],
    ['is_active = 0', 'is_active = 1'],
  ])('neither tells nor changes while %s; afterwards the 7 days start over', async (off, on) => {
    const u = await selfMade(40, { notified: 6 });
    await setUser(u, off);
    expect(await run(1)).toEqual({ ...NOTHING, dropped: 1 });
    expect(await run(50)).toEqual(NOTHING);
    await setUser(u, on);
    expect(await run(51)).toEqual({ ...NOTHING, noticed: 1 });
    expect(await run(58)).toEqual({ ...NOTHING, demoted: 1 });
  });

  it.each([`role = 'student'`, `role = 'admin'`, 'deleted_at = 1'])('forgets the row of an account with %s', async (set) => {
    const u = await selfMade(40, { notified: 10 });
    await setUser(u, set);
    const before = await role(u);
    expect(await run()).toEqual({ ...NOTHING, settled: 1 });
    expect([await role(u), await row(u), await inbox(u)]).toEqual([before, null, []]);
  });
});

describe('self-made teachers: something else at the same moment', () => {
  it('a course being created is waited for, and keeps its owner a teacher', async () => {
    const u = await selfMade(40, { notified: 10 });
    const tx = await transaction();
    const cid = crypto.randomUUID();
    await tx.run(`INSERT INTO courses (id, owner_id, title, created_at, updated_at) VALUES ($1, $2, 'New', 1, 1)`, [cid, u.id]);
    const job = run();
    await blocked();
    await tx.commit();
    expect(await job).toMatchObject({ demoted: 0, failed: 0 });
    expect([await role(u), await inbox(u), await audits(u)]).toEqual(['teacher', [], []]);
    expect(await run()).toEqual({ ...NOTHING, settled: 1 });
  });

  it('being added as a co-teacher is waited for too', async () => {
    const u = await selfMade(40, { notified: 10 });
    const cid = await createCourse(await createUser({ role: 'teacher' }));
    const tx = await transaction();
    await tx.run(
      `INSERT INTO course_members (course_id, user_id, course_role, joined_via, created_at) VALUES ($1, $2, 'owner', 'invite', 1)`,
      [cid, u.id],
    );
    const job = run();
    await blocked();
    await tx.commit();
    expect(await job).toMatchObject({ demoted: 0, failed: 0 });
    expect(await role(u)).toBe('teacher');
  });

  it('a confirmation being written wins', async () => {
    const u = await selfMade(40, { notified: 10 });
    const tx = await transaction();
    await tx.run('DELETE FROM self_teachers WHERE user_id = $1', [u.id]);
    const job = run();
    await blocked();
    await tx.commit();
    expect(await job).toMatchObject({ demoted: 0, failed: 0 });
    expect([await role(u), await inbox(u)]).toEqual(['teacher', []]);
  });

  it('the change itself checks everything again, for when there is more to settle than one run takes', async () => {
    const people: TestUser[] = [];
    for (let i = 0; i < 22; i++) {
      const u = await selfMade(40, { notified: 10 });
      await createCourse(u);
      people.push(u);
    }
    const policy = POLICY as unknown as Record<string, number>;
    const limit = POLICY.CRON_BATCH_LIMIT;
    policy.CRON_BATCH_LIMIT = 1;
    try {
      expect(await run()).toEqual({ ...NOTHING, settled: 20, backlog: true });
    } finally {
      policy.CRON_BATCH_LIMIT = limit;
    }
    for (const u of people) expect(await role(u)).toBe('teacher');
  });
});
