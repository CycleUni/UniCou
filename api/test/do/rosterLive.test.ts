/** Roster and group writes over the course socket (docs/02-SDD.md 9.4.4). */
import { env } from 'cloudflare:workers';
import { describe, expect, it } from 'vitest';
import { POLICY } from '../../src/lib/policy';
import { notifyRosterChanged } from '../../src/services/live/liveClient';
import { freezeRoster } from '../../src/services/roster/enrolment';
import { commitImport, previewImport, removeMember } from '../../src/services/roster/roster';
import { call, testEnv } from '../helpers/app';
import { bearer, createUser } from '../helpers/fixtures';
import { d1 } from '../pg';
import { connect, liveCourse, type LiveCourse } from '../helpers/live';

async function open(lc: LiveCourse, user: { id: string }) {
  const socket = (await connect(lc, user)).socket;
  if (socket === null) throw new Error('no socket');
  socket.send('hello', {});
  await socket.next('snapshot');
  return socket;
}
type Sock = Awaited<ReturnType<typeof open>>;
type Data = Record<string, unknown>;
const wait = (ms: number) => new Promise((r) => setTimeout(r, ms));
const hints = (s: Sock, scope: string) =>
  s.messages.filter((m) => m.type === 'course.changed' && (m.data as Data).scope === scope).map((m) => m.data as Data);

function counted() {
  const ns = env.UNICOU_COURSE_LIVE;
  const n = { gets: 0 };
  const wrapped = {
    idFromName: (name: string) => ns.idFromName(name),
    get: (id: DurableObjectId) => {
      n.gets++;
      return ns.get(id);
    },
  } as unknown as typeof ns;
  return { n, env: testEnv({ UNICOU_COURSE_LIVE: wrapped }) };
}

describe('every roster write tells the staff sockets (one hint, scope roster)', () => {
  type Ctx = { lc: LiveCourse; s0: { id: string; email: string }; headers: Record<string, string> };
  const cases: [string, (c: Ctx) => Promise<Response>, { groups?: true }?][] = [
    ['add a member', (c) => call('POST', `/courses/${c.lc.cid}/members`, { body: { email: 'new-1@example.edu' }, headers: c.headers })],
    ['remove a member', (c) => call('DELETE', `/courses/${c.lc.cid}/members/${c.s0.id}`, { headers: c.headers }), { groups: true }],
    ['set auditing', (c) => call('PATCH', `/courses/${c.lc.cid}/members/${c.s0.id}`, { body: { auditing: true }, headers: c.headers })],
    [
      'set a student number',
      (c) => call('PATCH', `/courses/${c.lc.cid}/members/${c.s0.id}/student-no`, { body: { student_no: 'B12345678' }, headers: c.headers }),
    ],
    ['freeze', (c) => call('POST', `/courses/${c.lc.cid}/roster-freeze`, { headers: c.headers })],
    [
      'renew invites is not a write when nothing is pending',
      async (c) => call('GET', `/courses/${c.lc.cid}/members`, { headers: c.headers }),
    ],
    [
      'reorder',
      (c) => call('POST', `/courses/${c.lc.cid}/members/reorder`, { body: { user_id: c.s0.id, after_user_id: null }, headers: c.headers }),
    ],
    [
      'add a TA',
      (c) => call('POST', `/courses/${c.lc.cid}/tas`, { body: { email: 'ta-1@example.edu', display_name: 'TA' }, headers: c.headers }),
    ],
  ];
  for (const [name, run, o] of cases) {
    it(name, async () => {
      const lc = await liveCourse(2);
      const s0 = lc.students[0];
      if (!s0) throw new Error('student');
      const staff = await open(lc, lc.teacher);
      const other = await open(lc, lc.students[1] ?? s0);
      const res = await run({ lc, s0, headers: lc.staffHeaders });
      expect(res.status).toBeLessThan(300);
      if (name.startsWith('renew')) {
        await wait(200);
        expect(hints(staff, 'roster')).toEqual([]);
        return;
      }
      await staff.next('course.changed');
      await wait(100);
      expect(hints(staff, 'roster')).toEqual([{ course_id: lc.cid, scope: 'roster' }]);
      // A student never hears a roster hint meant for staff (no student number, no e-mail travels in a hint at all).
      expect(hints(other, 'roster')).toEqual([]);
      if (o?.groups) expect(hints(staff, 'groups')).toHaveLength(1);
    });
  }

  it('unfreeze', async () => {
    const lc = await liveCourse(1);
    expect((await call('POST', `/courses/${lc.cid}/roster-freeze`, { headers: lc.staffHeaders })).status).toBeLessThan(300);
    const staff = await open(lc, lc.teacher);
    expect((await call('DELETE', `/courses/${lc.cid}/roster-freeze`, { headers: lc.staffHeaders })).status).toBeLessThan(300);
    await staff.next('course.changed');
    expect(hints(staff, 'roster')).toHaveLength(1);
  });

  it('a student joining by code', async () => {
    const lc = await liveCourse(0);
    await d1.prepare('UPDATE courses SET join_code = ? WHERE id = ?').bind('RSTK22', lc.cid).run();
    const staff = await open(lc, lc.teacher);
    const joiner = await createUser();
    const res = await call('POST', '/courses/join', { body: { code: 'RSTK22', student_no: 'B99999999' }, headers: await bearer(joiner) });
    expect(res.status).toBe(201);
    await staff.next('course.changed');
    expect(hints(staff, 'roster')).toEqual([{ course_id: lc.cid, scope: 'roster' }]);
  });

  it('a student leaving', async () => {
    const lc = await liveCourse(1);
    const s0 = lc.students[0];
    if (!s0) throw new Error('student');
    const staff = await open(lc, lc.teacher);
    expect((await call('POST', `/courses/${lc.cid}/leave`, { headers: await bearer(s0) })).status).toBeLessThan(300);
    await staff.next('course.changed');
    expect(hints(staff, 'roster')).toHaveLength(1);
  });

  it('TAs and teachers leaving', async () => {
    const lc = await liveCourse(0);
    const added = await call('POST', `/courses/${lc.cid}/tas`, {
      body: { email: 'ta-2@example.edu', display_name: 'TA' },
      headers: lc.staffHeaders,
    });
    const ta = (await added.json<{ ta: { user_id: string } }>()).ta;
    await wait(POLICY.LIVE_CHANGED_COALESCE_MS + 200);
    const staff = await open(lc, lc.teacher);
    expect((await call('DELETE', `/courses/${lc.cid}/tas/${ta.user_id}`, { headers: lc.staffHeaders })).status).toBeLessThan(300);
    await staff.next('course.changed');
    expect(hints(staff, 'roster')).toHaveLength(1);
  });
});

describe('a student-number conflict', () => {
  it('the member whose typed-in number an import puts in conflict hears it', async () => {
    const lc = await liveCourse(2);
    const [a, b] = lc.students;
    if (!a || !b) throw new Error('students');
    await d1.prepare(`UPDATE course_members SET student_no = 'B1', student_no_state = 'claimed' WHERE user_id = ?`).bind(a.id).run();
    const [sa, sb] = await Promise.all([open(lc, a), open(lc, b)]);
    const url = `/courses/${lc.cid}/roster-imports`;
    const p = await call('POST', url, { headers: lc.staffHeaders, body: { csv: 'name,email,student_no\nX,x-conflict@example.edu,b1' } });
    const { import_id } = await p.json<{ import_id: string }>();
    expect((await call('POST', `/roster-imports/${import_id}/commit`, { headers: lc.staffHeaders })).status).toBe(200);
    await sa.next('course.changed');
    await wait(POLICY.LIVE_CHANGED_COALESCE_MS + 200);
    expect([hints(sa, 'roster').length, hints(sb, 'roster').length]).toEqual([1, 0]);
  });

  it('when it ends, both members hear it for themselves: the one staff changed and the one left alone with the number', async () => {
    const lc = await liveCourse(3);
    const [a, b, c] = lc.students;
    if (!a || !b || !c) throw new Error('students');
    const conflict = () =>
      d1
        .prepare(`UPDATE course_members SET student_no = 'B1', student_no_state = 'conflict' WHERE course_id = ? AND user_id IN (?, ?)`)
        .bind(lc.cid, a.id, b.id)
        .run();
    const heard = async (body: unknown) => {
      await conflict();
      const sockets = await Promise.all([a, b, c].map((u) => open(lc, u)));
      const res = await call('PATCH', `/courses/${lc.cid}/members/${a.id}/student-no`, { headers: lc.staffHeaders, body });
      expect(res.status).toBe(200);
      await sockets[0]?.next('course.changed');
      await wait(POLICY.LIVE_CHANGED_COALESCE_MS + 200);
      return sockets.map((s) => hints(s, 'roster').length);
    };
    expect(await heard({ student_no: null })).toEqual([1, 1, 0]); // b is settled
    expect(await heard({})).toEqual([1, 1, 0]); // b loses the number
  });
});

describe('a member taken out of the course', () => {
  it('hears a roster hint for themselves, then is closed (4003); the others are not told whom', async () => {
    const lc = await liveCourse(2);
    const [gone, stays] = lc.students;
    if (!gone || !stays) throw new Error('students');
    const staff = await open(lc, lc.teacher);
    const g = await open(lc, gone);
    const s = await open(lc, stays);
    expect((await call('DELETE', `/courses/${lc.cid}/members/${gone.id}`, { headers: lc.staffHeaders })).status).toBeLessThan(300);
    expect((await g.next('course.changed')).data).toEqual({ course_id: lc.cid, scope: 'roster' });
    expect((await g.closed).code).toBe(4003);
    await s.next('course.changed'); // the groups hint (students see groups)
    await wait(100);
    expect(hints(s, 'roster')).toEqual([]);
    expect(hints(s, 'groups')).toEqual([{ course_id: lc.cid, scope: 'groups' }]);
    expect(hints(staff, 'roster')).toHaveLength(1);
  });

  it('a removed student gets no later broadcast (the socket is gone)', async () => {
    const lc = await liveCourse(1);
    const gone = lc.students[0];
    if (!gone) throw new Error('student');
    const g = await open(lc, gone);
    await call('DELETE', `/courses/${lc.cid}/members/${gone.id}`, { headers: lc.staffHeaders });
    await g.closed;
    const before = g.messages.length;
    await call('POST', `/courses/${lc.cid}/groups`, { body: { name: 'A' }, headers: lc.staffHeaders });
    await wait(100);
    expect(g.messages.length).toBe(before);
  });
});

describe('groups', () => {
  it('every group write is one hint to staff and students (scope groups)', async () => {
    const lc = await liveCourse(2);
    const [a, b] = lc.students;
    if (!a || !b) throw new Error('students');
    const staff = await open(lc, lc.teacher);
    const st = await open(lc, a);
    const step = async (run: () => Promise<Response>, n: number) => {
      await wait(POLICY.LIVE_CHANGED_COALESCE_MS + 150); // a window closes before the next write, so each one is a leading frame
      expect((await run()).status).toBeLessThan(300);
      await wait(100);
      expect(hints(staff, 'groups')).toHaveLength(n);
      expect(hints(st, 'groups')).toHaveLength(n);
    };
    const h = lc.staffHeaders;
    let gid = '';
    await step(async () => {
      const r = await call('POST', `/courses/${lc.cid}/groups`, { body: { name: 'G1', user_ids: [a.id] }, headers: h });
      gid = (await r.clone().json<{ id: string }>()).id;
      return r;
    }, 1);
    await step(() => call('PATCH', `/groups/${gid}`, { body: { name: 'G1b' }, headers: h }), 2);
    await step(() => call('PUT', `/groups/${gid}/members`, { body: { user_ids: [b.id] }, headers: h }), 3);
    await step(() => call('POST', `/courses/${lc.cid}/groups/auto`, { body: { group_count: 1 }, headers: h }), 4);
    await step(() => call('DELETE', `/courses/${lc.cid}/groups`, { headers: h }), 5);
    expect(hints(staff, 'roster')).toEqual([]);
  });
});

describe('cost: one Durable Object call per write', () => {
  it('a removal (hint + groups + kick) is one call; a freeze is one; a bulk notify is one', async () => {
    const lc = await liveCourse(3);
    const [a] = lc.students;
    if (!a) throw new Error('student');
    const c = counted();
    await removeMember(c.env, lc.cid, lc.teacher.id, a.id, {});
    expect(c.n.gets).toBe(1);
    await freezeRoster(c.env, lc.cid, lc.teacher.id, {});
    expect(c.n.gets).toBe(2);
    await notifyRosterChanged(c.env, lc.cid, { groups: true, users: lc.students.map((s) => s.id), kick: lc.students.map((s) => s.id) });
    expect(c.n.gets).toBe(3);
  });

  it('a bulk import of 30 students is one call', async () => {
    const lc = await liveCourse(0);
    const csv = ['email', ...Array.from({ length: 30 }, (_, i) => `bulk-${i}@example.edu`)].join('\n');
    const preview = await previewImport(env, lc.cid, lc.teacher.id, csv);
    const c = counted();
    await commitImport(c.env, preview.import_id, lc.teacher.id, {});
    expect(c.n.gets).toBe(1);
  });

  it('200 joins in a burst are one leading frame and one trailing frame to staff', async () => {
    const lc = await liveCourse(0);
    const staff = await open(lc, lc.teacher);
    for (let i = 0; i < 200; i++) await notifyRosterChanged(env, lc.cid, {});
    await wait(POLICY.LIVE_CHANGED_COALESCE_MS + 500);
    expect(hints(staff, 'roster')).toHaveLength(2);
  });

  it('a bulk removal over the cap closes the sockets and hints only the first LIVE_ROSTER_USER_HINT_MAX', async () => {
    const lc = await liveCourse(2);
    const [a, b] = lc.students;
    if (!a || !b) throw new Error('students');
    const sb = await open(lc, b);
    const fake = Array.from({ length: POLICY.LIVE_ROSTER_USER_HINT_MAX }, (_, i) => `u-${i}`);
    await notifyRosterChanged(env, lc.cid, { users: [...fake, b.id], kick: [b.id] });
    expect((await sb.closed).code).toBe(4003);
    expect(hints(sb, 'roster')).toEqual([]);
  });
});
