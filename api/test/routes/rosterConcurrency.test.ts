import { d1 } from '../pg';
/** Joins and group creation racing each other: seats never collide, and the roster / group limits hold exactly. */
import { describe, expect, it } from 'vitest';
import { POLICY } from '../../src/lib/policy';
import { call, errCode } from '../helpers/app';
import { bearer, createCourse, createUser } from '../helpers/fixtures';

async function courseWithCode() {
  const owner = await createUser({ role: 'teacher' });
  const code = `C${Math.random()
    .toString(36)
    .slice(2, 7)
    .toUpperCase()
    .replace(/[01OI]/g, 'X')}`;
  const cid = await createCourse(owner, { joinCode: code });
  return { owner, cid, code };
}

/** `n` students (users + active memberships, seats 1..n) written straight to the tables. */
async function fillRoster(cid: string, n: number) {
  const tag = crypto.randomUUID().slice(0, 8);
  await d1
    .prepare(
      `INSERT INTO users (id, email, display_name, role, admin_scope, is_active, is_banned, token_version, created_at, updated_at)
       SELECT 'f-' || ? || g, 'f-' || ? || g || '@example.edu', 'Filler', 'student', 'platform', 1, 0, 0, 1, 1 FROM generate_series(1, ?::int) g`,
    )
    .bind(tag, tag, n)
    .run();
  await d1
    .prepare(
      `INSERT INTO course_members (course_id, user_id, course_role, seat_no, joined_via, created_at)
       SELECT ?, 'f-' || ? || g, 'student', g, 'manual', 1 FROM generate_series(1, ?::int) g`,
    )
    .bind(cid, tag, n)
    .run();
}

describe('concurrent joins', () => {
  it('give every student their own seat', async () => {
    const { cid, code } = await courseWithCode();
    const users = await Promise.all(Array.from({ length: 12 }, () => createUser()));
    const heads = await Promise.all(users.map((u) => bearer(u)));
    const res = await Promise.all(heads.map((h) => call('POST', '/courses/join', { body: { code }, headers: h })));
    expect(res.map((r) => r.status)).toEqual(users.map(() => 201));
    const seats = await d1
      .prepare(`SELECT seat_no FROM course_members WHERE course_id = ? AND course_role = 'student' ORDER BY seat_no`)
      .bind(cid)
      .all<{ seat_no: number }>();
    expect(seats.results.map((r) => r.seat_no)).toEqual(Array.from({ length: 12 }, (_, i) => i + 1));
  });

  it('stop at the roster limit: a full course takes exactly the seats left', async () => {
    const { cid, code } = await courseWithCode();
    await fillRoster(cid, POLICY.ROSTER_MAX - 2);
    const users = await Promise.all(Array.from({ length: 5 }, () => createUser()));
    const heads = await Promise.all(users.map((u) => bearer(u)));
    const res = await Promise.all(heads.map((h) => call('POST', '/courses/join', { body: { code }, headers: h })));
    expect(res.filter((r) => r.status === 201)).toHaveLength(2);
    for (const r of res.filter((x) => x.status !== 201)) expect(await errCode(r)).toBe('courses.errRosterFull');
    const n = await d1
      .prepare(`SELECT COUNT(*) AS n FROM course_members WHERE course_id = ? AND course_role = 'student' AND status = 'active'`)
      .bind(cid)
      .first<{ n: number }>();
    expect(n?.n).toBe(POLICY.ROSTER_MAX);
  });

  it('manual adds race joins for the last seat', async () => {
    const { owner, cid, code } = await courseWithCode();
    await fillRoster(cid, POLICY.ROSTER_MAX - 1);
    const joiner = await createUser();
    const added = await createUser();
    const [a, b] = await Promise.all([
      call('POST', `/courses/${cid}/members`, { body: { email: added.email }, headers: await bearer(owner) }),
      call('POST', '/courses/join', { body: { code }, headers: await bearer(joiner) }),
    ]);
    expect([a.status, b.status].filter((s) => s < 300)).toHaveLength(1);
    const n = await d1
      .prepare(`SELECT COUNT(*) AS n FROM course_members WHERE course_id = ? AND course_role = 'student' AND status = 'active'`)
      .bind(cid)
      .first<{ n: number }>();
    expect(n?.n).toBe(POLICY.ROSTER_MAX);
  });
});

describe('concurrent group creation', () => {
  it('stops at the group limit', async () => {
    const { owner, cid } = await courseWithCode();
    await d1
      .prepare(
        `INSERT INTO groups (id, course_id, name, sort, created_at) SELECT 'g-' || ? || g, ?, 'G' || g, g, 1 FROM generate_series(1, ?::int) g`,
      )
      .bind(cid, cid, POLICY.GROUPS_MAX - 1)
      .run();
    const h = await bearer(owner);
    const res = await Promise.all(['a', 'b', 'c'].map((name) => call('POST', `/courses/${cid}/groups`, { body: { name }, headers: h })));
    expect(res.filter((r) => r.status === 201)).toHaveLength(1);
    for (const r of res.filter((x) => x.status !== 201)) expect(await errCode(r)).toBe('group.errTooMany');
  });
});
