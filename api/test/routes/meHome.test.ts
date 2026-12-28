import { POLICY } from '../../src/lib/policy';
import { d1 } from '../pg';
/* eslint-disable @typescript-eslint/no-unsafe-assignment -- vitest asymmetric matchers (expect.any) are typed `any` */
/** GET /me/home — the App's home summary (SDD §22.10). */
import { describe, expect, it } from 'vitest';
import { setQueryProbe } from '../../src/db';
import { taipeiWeekday } from '../../src/services/courses/meetings';
import { notify } from '../../src/services/notify/inbox';
import { call, testEnv } from '../helpers/app';
import { addMember, bearer, createCourse, createUser, type TestUser } from '../helpers/fixtures';
import { answer, checkIn, clock, createQuestion, liveCourse, openSheet, openSocket, opt, playQuestion, uploadFile } from '../helpers/live';

interface Home {
  server_now: number;
  live: { course_id: string; course_title: string; kind: string; id: string; title: string; phase: string; role: string; done: boolean }[];
  today: {
    course_id: string;
    meeting_id: string;
    period_from: number;
    period_to: number;
    from_label: string;
    to_label: string;
    start_time: string;
    end_time: string;
    location: string | null;
  }[];
  todo: Record<string, unknown>[];
  announcements: { id: string; title: string; is_read: boolean; course_id: string }[];
  unread_count: number;
  course_unread: Record<string, number>;
  has_unread: boolean;
  friend_requests: number;
  live_ticket: { ticket: string; expires_in: number; protocols: string[] };
}

async function home(user: TestUser): Promise<Home> {
  const res = await call('GET', '/me/home', { headers: await bearer(user) });
  expect(res.status).toBe(200);
  expect(res.headers.get('Cache-Control')).toBe('private, no-store');
  return res.json<Home>();
}

const DAY = 86_400_000;

describe('GET /me/home', () => {
  it('?courses=1 adds what GET /courses answers, for no extra statement; without it nothing changes', async () => {
    const teacher = await createUser({ role: 'teacher' });
    const student = await createUser();
    const none = await createUser();
    for (const visible of [true, true, false]) {
      const cid = await createCourse(teacher);
      await addMember(cid, student, 'student', 1);
      if (!visible) await d1.prepare('UPDATE courses SET visible_to_students = 0 WHERE id = ?').bind(cid).run();
    }
    for (const [user, count] of [
      [teacher, 3],
      [student, 2],
      [none, 0],
    ] as const) {
      const headers = await bearer(user);
      const courses = await (await call('GET', '/courses', { headers })).text();
      expect((JSON.parse(courses) as { results: unknown[] }).results).toHaveLength(count);
      const ask = async (query: string) => {
        const sent: string[] = [];
        setQueryProbe({ query: () => undefined, batch: () => undefined, sent: (q) => sent.push(q) });
        try {
          return { text: await (await call('GET', `/me/home${query}`, { headers })).text(), statements: sent.length };
        } finally {
          setQueryProbe(undefined);
        }
      };
      const plain = await ask('');
      const more = await ask('?courses=1');
      expect(more.statements).toBe(plain.statements);
      const { courses: added, ...rest } = JSON.parse(more.text) as Record<string, unknown>;
      expect(JSON.stringify(added)).toBe(courses);
      expect(Object.keys(rest)).toEqual(Object.keys(JSON.parse(plain.text) as object));
      expect(plain.text).not.toContain('"courses"');
      expect((await ask('?courses=0')).text).not.toContain('"courses"');
    }
  });

  it('a user without courses gets empty lists', async () => {
    const h = await home(await createUser());
    expect(h).toEqual({
      server_now: expect.any(Number),
      live: [],
      today: [],
      todo: [],
      announcements: [],
      unread_count: 0,
      course_unread: {},
      has_unread: false,
      friend_requests: 0,
      live_ticket: { ticket: expect.any(String), expires_in: POLICY.WS_TICKET_TTL / 1000, protocols: expect.any(Array) },
      // The study card (what is due, the nearest exam) rides along so Home is one request.
      study: { review: expect.anything(), exam: null },
    });
  });

  it('has_unread: the notification dot rides along, apart from the announcement unread_count', async () => {
    // No courses: the early path still answers the dot, so Home needs no unread-count request.
    const u = await createUser();
    expect((await home(u)).has_unread).toBe(false);
    await notify(testEnv(), u.id, { kind: 'site_notice', text: { template: 'site_notice', zh: 'Hi', en: 'Hi' }, push: false });
    const h = await home(u);
    expect(h.has_unread).toBe(true);
    expect(h.unread_count).toBe(0); // announcements, not notifications
    // Another user's dot is not mine.
    expect((await home(await createUser())).has_unread).toBe(false);
    // The standalone endpoint agrees, and marking all read clears the dot on Home too.
    const uh = await bearer(u);
    expect(await (await call('GET', '/notifications/unread-count', { headers: uh })).json()).toEqual({ has_unread: true });
    expect((await call('POST', '/notifications/read-all', { headers: uh })).status).toBe(200);
    expect((await home(u)).has_unread).toBe(false);
  });

  it('counts incoming friend requests (the App badge), and hands out a home socket ticket that opens the socket', async () => {
    const name = () => `h_${crypto.randomUUID().replace(/-/g, '').slice(-12)}`;
    const me = await createUser();
    const meName = name();
    expect((await call('PATCH', '/me', { headers: await bearer(me), body: { username: meName } })).status).toBe(200);
    for (let i = 0; i < 2; i++) {
      const other = await createUser();
      await call('POST', '/me/friends/requests', { headers: await bearer(other), body: { username: meName } });
    }
    const h = await home(me);
    expect(h.friend_requests).toBe(2);
    // My own outgoing request is not counted.
    const target = await createUser();
    const targetName = name();
    await call('PATCH', '/me', { headers: await bearer(target), body: { username: targetName } });
    await call('POST', '/me/friends/requests', { headers: await bearer(me), body: { username: targetName } });
    expect((await home(me)).friend_requests).toBe(2);
    expect((await home(target)).friend_requests).toBe(1);

    expect((await openSocket('/me/live/ws', h.live_ticket.ticket)).socket).not.toBeNull();
  });

  it('401 without a session', async () => {
    expect((await call('GET', '/me/home')).status).toBe(401);
  });

  it('live: open sheets and activities, with `done` per student', async () => {
    const lc = await liveCourse(2);
    const [s1, s2] = lc.students;
    if (!s1 || !s2) throw new Error('fixture');
    const sheet = await openSheet(lc);
    const q = await createQuestion(lc, { title: 'Warm-up' });
    await playQuestion(lc, q);
    expect((await checkIn(lc, s1, sheet.id)).status).toBe(200);
    expect((await answer(s2, q, { options: [opt(q, 'B')] })).status).toBe(200);

    const h1 = await home(s1);
    expect(h1.live.map((l) => [l.kind, l.id, l.done, l.role, l.phase])).toEqual(
      expect.arrayContaining([
        ['attendance', sheet.id, true, 'student', 'open'],
        ['activity', q.id, false, 'student', 'open'],
      ]),
    );
    expect(h1.live).toHaveLength(2);
    const h2 = await home(s2);
    expect(Object.fromEntries(h2.live.map((l) => [l.id, l.done]))).toEqual({ [sheet.id]: false, [q.id]: true });

    // Staff see the same items, never `done`.
    const ht = await home(lc.teacher);
    expect(ht.live.map((l) => [l.id, l.role, l.done]).sort()).toEqual(
      [
        [sheet.id, 'owner', false],
        [q.id, 'owner', false],
      ].sort(),
    );
  });

  it('live: sheets with show_on_home off are left out for students (staff still see them); the switch works while open', async () => {
    const lc = await liveCourse(1);
    const [s1] = lc.students;
    if (!s1) throw new Error('fixture');
    const sheet = await openSheet(lc, { show_on_home: false });
    expect((await home(s1)).live).toEqual([]);
    expect((await home(lc.teacher)).live.map((l) => [l.kind, l.id])).toEqual([['attendance', sheet.id]]);
    // Still reachable inside the course: check-in works.
    expect((await checkIn(lc, s1, sheet.id)).status).toBe(200);
    await call('PATCH', `/attendance/${sheet.id}`, { body: { show_on_home: true }, headers: lc.staffHeaders });
    expect((await home(s1)).live.map((l) => [l.id, l.done])).toEqual([[sheet.id, true]]);
  });

  it("today: today's meetings (Asia/Taipei) across my courses, sorted by start", async () => {
    const owner = await createUser({ role: 'teacher' });
    const oh = await bearer(owner);
    const student = await createUser();
    const c1 = await createCourse(owner, { title: 'Physics' });
    const c2 = await createCourse(owner, { title: 'Algebra' });
    await addMember(c1, student, 'student', 1);
    await addMember(c2, student, 'student', 1);
    const wd = taipeiWeekday(clock());
    await call('PUT', `/courses/${c1}/meetings`, {
      body: {
        meetings: [
          { weekday: wd, period_from: 5, period_to: 6, location: 'P1' },
          { weekday: (wd + 1) % 7, period_from: 0, period_to: 0 },
        ],
      },
      headers: oh,
    });
    await call('PUT', `/courses/${c2}/meetings`, {
      body: { meetings: [{ weekday: wd, period_from: 1, period_to: 1 }] },
      headers: oh,
    });
    const h = await home(student);
    // Built-in table: period 2 = 09:10–10:00, periods 6–7 = 13:20–15:10.
    expect(
      h.today.map((t) => [t.course_id, t.period_from, t.period_to, t.from_label, t.to_label, t.start_time, t.end_time, t.location]),
    ).toEqual([
      [c2, 1, 1, '2', '2', '09:10', '10:00', null],
      [c1, 5, 6, '6', '7', '13:20', '15:10', 'P1'],
    ]);
    expect(h.today[0]).toMatchObject({ course_title: 'Algebra', meeting_id: expect.any(String) });
  });

  it('students: hidden courses, removed memberships and deleted courses are left out; staff still see hidden ones', async () => {
    const owner = await createUser({ role: 'teacher' });
    const student = await createUser();
    const hidden = await createCourse(owner, { visible: false });
    const removed = await createCourse(owner);
    const deleted = await createCourse(owner);
    const kept = await createCourse(owner, { title: 'Kept' });
    for (const cid of [hidden, removed, deleted, kept]) await addMember(cid, student, 'student', 1);
    await d1
      .prepare(`UPDATE course_members SET status = 'removed', removed_at = 1 WHERE course_id = ? AND user_id = ?`)
      .bind(removed, student.id)
      .run();
    const oh = await bearer(owner);
    for (const cid of [hidden, removed, deleted, kept])
      expect((await call('POST', `/courses/${cid}/announcements`, { body: { title: `A ${cid}`, body: '' }, headers: oh })).status).toBe(
        201,
      );
    await d1.prepare(`UPDATE courses SET deleted_at = 1 WHERE id = ?`).bind(deleted).run();

    const hs = await home(student);
    expect(hs.announcements.map((a) => a.course_id)).toEqual([kept]);
    expect(hs.unread_count).toBe(1);
    const ho = await home(owner);
    expect(new Set(ho.announcements.map((a) => a.course_id))).toEqual(new Set([hidden, removed, kept]));
  });

  it('announcements: unread first then newest, with is_read and the total unread count', async () => {
    const lc = await liveCourse(1);
    const s = lc.students[0];
    if (!s) throw new Error('fixture');
    const second = await createCourse(lc.teacher);
    await addMember(second, s, 'student', 1);
    const ids: string[] = [];
    for (const title of ['first', 'second', 'third']) {
      const r = await call('POST', `/courses/${lc.cid}/announcements`, { body: { title, body: '' }, headers: lc.staffHeaders });
      ids.push((await r.json<{ id: string }>()).id);
    }
    // Make published_at strictly increasing regardless of the frozen clock.
    for (const [i, id] of ids.entries())
      await d1
        .prepare(`UPDATE announcements SET published_at = ? WHERE id = ?`)
        .bind(1000 + i, id)
        .run();
    expect((await call('PUT', `/announcements/${ids[2]}/read`, { headers: await bearer(s) })).status).toBe(204);
    const h = await home(s);
    expect(h.announcements.map((a) => [a.title, a.is_read])).toEqual([
      ['second', false],
      ['first', false],
      ['third', true],
    ]);
    expect(h.unread_count).toBe(2);
    expect(h.course_unread).toEqual({ [lc.cid]: 2 }); // per course: where the course list's badges start
    expect(h.has_unread).toBe(true); // the announcements also landed in the notification inbox

    await call('POST', `/courses/${second}/announcements`, { body: { title: 'other', body: '' }, headers: lc.staffHeaders });
    const batches: string[] = [];
    setQueryProbe({ query: () => undefined, batch: (_, sql) => batches.push(sql) });
    try {
      expect(await home(s)).toMatchObject({ unread_count: 3, course_unread: { [lc.cid]: 2, [second]: 1 } });
    } finally {
      setQueryProbe(undefined);
    }
    // Counted once: the total is the sum of the courses.
    const unread = batches.join(';\n').match(/count\(\*\)[^;]*? from "announcements"/gi);
    expect(unread).toHaveLength(1);
  });

  it('todo (student): published, still open, not yet submitted; soonest first, no due date last', async () => {
    const lc = await liveCourse(1);
    const s = lc.students[0];
    if (!s) throw new Error('fixture');
    const mk = async (title: string, extra: Record<string, unknown>) => {
      const r = await call('POST', `/courses/${lc.cid}/assignments`, {
        body: { title, status: 'published', ...extra },
        headers: lc.staffHeaders,
      });
      expect(r.status).toBe(201);
      return (await r.json<{ id: string }>()).id;
    };
    await mk('later', { due_at: clock() + 3 * DAY });
    await mk('sooner', { due_at: clock() + DAY });
    await mk('no due', { due_at: null });
    await mk('past', { due_at: clock() - DAY });
    await mk('draft', { status: 'draft', due_at: clock() + DAY });
    const done = await mk('done', { due_at: clock() + 2 * DAY });
    const f = await uploadFile(lc, s, 'assignment_submission');
    expect((await call('PUT', `/assignments/${done}/my-submission`, { body: { file_id: f }, headers: await bearer(s) })).status).toBe(200);

    const h = await home(s);
    expect(h.todo.map((t) => t.title)).toEqual(['sooner', 'later', 'no due']);
    expect(h.todo[0]).toEqual({
      kind: 'submit',
      course_id: lc.cid,
      course_title: 'Course',
      assignment_id: expect.any(String),
      title: 'sooner',
      due_at: expect.any(Number),
    });

    // Staff: assignments with submissions to look at, with counts.
    const ht = await home(lc.teacher);
    expect(ht.todo).toEqual([
      {
        kind: 'review',
        course_id: lc.cid,
        course_title: 'Course',
        assignment_id: done,
        title: 'done',
        due_at: expect.any(Number),
        submitted_count: 1,
        roster_count: 1,
      },
    ]);
  });
});

describe('GET /me/home today: hand-added classes', () => {
  it("lists today's own classes as kind personal, beside course meetings", async () => {
    const u = await createUser();
    const h = await bearer(u);
    const wd = taipeiWeekday(clock());
    await call('PUT', '/me/timetable', {
      headers: h,
      body: {
        entries: [
          { title: '社團', weekday: wd, period_from: 7, period_to: 8 },
          { title: '別天的課', weekday: (wd + 1) % 7, period_from: 0, period_to: 0 },
        ],
      },
    });
    const home = await (
      await call('GET', '/me/home', { headers: h })
    ).json<{ today: { course_title: string; kind: string; course_id: string }[] }>();
    expect(home.today).toEqual([expect.objectContaining({ course_title: '社團', kind: 'personal', course_id: '' })]);
  });
});
