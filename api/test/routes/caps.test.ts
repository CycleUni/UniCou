import { d1 } from '../pg';
/** SDD §22.73: upper bounds on what people can create (lib/caps.ts). Each case lowers its own cap, fills it, then goes one over. */
import { env } from 'cloudflare:workers';
import { afterEach, describe, expect, it } from 'vitest';
import { setQueryProbe } from '../../src/db';
import { capped, limitErrorOf } from '../../src/lib/caps';
import { POLICY } from '../../src/lib/policy';
import { insertRosterDiff } from '../../src/services/roster/enrolment';
import { call, errCode } from '../helpers/app';
import { addMember, bearer, createCourse, createUser } from '../helpers/fixtures';
import { clock, createQuestion, liveCourse, uploadFile, type LiveCourse } from '../helpers/live';

const policy = POLICY as unknown as Record<string, number>;
const saved = { ...policy };
afterEach(() => {
  Object.assign(policy, saved);
});

const run = (q: string, ...args: unknown[]) =>
  d1
    .prepare(q)
    .bind(...args)
    .run();
const count = async (q: string, ...args: unknown[]) =>
  (
    await d1
      .prepare(q)
      .bind(...args)
      .first<{ n: number }>()
  )?.n ?? -1;
const day = (offset: number) => new Date(clock() + 8 * 3_600_000 + offset * 86_400_000).toISOString().slice(0, 10);
const question = { kind: 'question', title: 'Q', status: 'draft', items: [{ type: 'text', prompt: 'P' }] };

interface Case {
  what: string;
  key: string;
  create: (lc: LiveCourse) => Promise<Response>;
  /** Rows of the thing in the course (parameter: the course id). */
  table: string;
}
const post = (path: (cid: string) => string, body: unknown) => (lc: LiveCourse) =>
  call('POST', path(lc.cid), { headers: lc.staffHeaders, body });

/** A schedule with one sheet on each of the next `days` days. */
const plan = (lc: LiveCourse, days: number) =>
  call('POST', `/courses/${lc.cid}/attendance-schedules`, {
    headers: lc.staffHeaders,
    body: {
      mode: 'quick',
      start_date: day(1),
      end_date: day(days),
      weekdays: [0, 1, 2, 3, 4, 5, 6],
      time_of_day: '08:10',
      on_time_min: 5,
      late_min: 10,
    },
  });

const CASES: Case[] = [
  { what: 'activities', key: 'COURSE_ACTIVITIES_MAX', table: 'activities', create: post((c) => `/courses/${c}/activities`, question) },
  {
    what: 'assignments',
    key: 'COURSE_ASSIGNMENTS_MAX',
    table: 'assignments',
    create: post((c) => `/courses/${c}/assignments`, { title: 'A' }),
  },
  {
    what: 'announcements',
    key: 'COURSE_ANNOUNCEMENTS_MAX',
    table: 'announcements',
    create: post((c) => `/courses/${c}/announcements`, { title: 'A', body: 'B' }),
  },
  {
    what: 'topics',
    key: 'COURSE_TOPICS_MAX',
    table: 'discussion_topics',
    create: post((c) => `/courses/${c}/discussions`, { title: 'T' }),
  },
  { what: 'folders', key: 'COURSE_FOLDERS_MAX', table: 'folders', create: post((c) => `/courses/${c}/folders`, { name: 'F' }) },
  {
    what: 'attendance_sessions',
    key: 'COURSE_ATTENDANCE_MAX',
    table: 'attendance_sessions',
    create: post((c) => `/courses/${c}/attendance`, { mode: 'manual' }),
  },
  {
    what: 'attendance_schedules',
    key: 'COURSE_SCHEDULES_MAX',
    table: 'attendance_schedules',
    create: (lc) => plan(lc, 1),
  },
];

describe('caps per course', () => {
  it.each(CASES)('$what: the one over the cap is refused whole; deleting one makes room', async ({ what, key, table, create }) => {
    const lc = await liveCourse(1);
    policy[key] = 2;
    for (let i = 0; i < 2; i++) {
      const res = await create(lc);
      expect(res.status, await res.clone().text()).toBe(201);
    }
    const audits = () => count('SELECT COUNT(*) AS n FROM audit_events WHERE course_id = ?', lc.cid);
    const items = () =>
      count('SELECT COUNT(*) AS n FROM activity_items i JOIN activities a ON a.id = i.activity_id WHERE a.course_id = ?', lc.cid);
    const before = [await audits(), await items()];
    const refused = await create(lc);
    expect(refused.status).toBe(409);
    expect(await refused.json()).toEqual({ error: { code: 'common.errLimitReached', what, max: 2 } });
    expect([await audits(), await items()]).toEqual(before);
    expect(await count(`SELECT COUNT(*) AS n FROM ${table} WHERE course_id = ?`, lc.cid)).toBe(2);
    // Another course is not affected.
    expect((await create(await liveCourse(0))).status).toBe(201);

    await run(`UPDATE ${table} SET deleted_at = 1 WHERE id = (SELECT id FROM ${table} WHERE course_id = ? LIMIT 1)`, lc.cid);
    expect((await create(lc)).status).toBe(201);
  });

  it('a create costs no statement more for its cap, and a refused Idempotency-Key can be used again', async () => {
    const lc = await liveCourse(0);
    const sent: string[] = [];
    setQueryProbe({ query: () => undefined, batch: () => undefined, sent: (q) => sent.push(q) });
    try {
      await (await call('POST', `/courses/${lc.cid}/folders`, { headers: lc.staffHeaders, body: { name: 'F' } })).text();
    } finally {
      setQueryProbe(undefined);
    }
    // The count rides in the INSERT itself.
    expect(sent.filter((q) => q.includes('auto_date IS NULL')).map((q) => q.slice(0, 11).toLowerCase())).toEqual(['insert into']);

    policy.COURSE_ASSIGNMENTS_MAX = 0;
    const headers = { ...lc.staffHeaders, 'Idempotency-Key': crypto.randomUUID() };
    const send = () => call('POST', `/courses/${lc.cid}/assignments`, { headers, body: { title: 'A' } });
    expect(await errCode(await send())).toBe('common.errLimitReached');
    policy.COURSE_ASSIGNMENTS_MAX = 1;
    expect((await send()).status).toBe(201);
  });

  it('a schedule counts every sheet it plans', async () => {
    const lc = await liveCourse(0);
    policy.COURSE_ATTENDANCE_MAX = 3;
    expect(await (await plan(lc, 4)).json()).toMatchObject({
      error: { code: 'common.errLimitReached', what: 'attendance_sessions', max: 3 },
    });
    expect(await count('SELECT COUNT(*) AS n FROM attendance_schedules WHERE course_id = ?', lc.cid)).toBe(0);
    expect((await plan(lc, 3)).status).toBe(201);
  });

  it('dated folders are neither counted nor refused', async () => {
    const lc = await liveCourse(1);
    policy.COURSE_FOLDERS_MAX = 1;
    expect((await call('POST', `/courses/${lc.cid}/folders`, { headers: lc.staffHeaders, body: { name: 'F' } })).status).toBe(201);
    const q = await createQuestion(lc);
    expect((await call('POST', `/activities/${q.id}/open`, { headers: lc.staffHeaders, body: {} })).status).toBe(200);
    expect(await count('SELECT COUNT(*) AS n FROM folders WHERE course_id = ? AND auto_date IS NOT NULL', lc.cid)).toBe(1);
  });
});

describe('caps on bulk paths', () => {
  it('copying activities into a course stops before any file is copied', async () => {
    const from = await liveCourse(0);
    const to = await createCourse(from.teacher);
    const ids: string[] = [];
    for (let i = 0; i < 3; i++) {
      const res = await call('POST', `/courses/${from.cid}/activities`, { headers: from.staffHeaders, body: question });
      ids.push((await res.json<{ id: string }>()).id);
    }
    policy.COURSE_ACTIVITIES_MAX = 2;
    const copy = (activity_ids: string[]) =>
      call('POST', `/courses/${to}/copy-activities`, { headers: from.staffHeaders, body: { source_course_id: from.cid, activity_ids } });
    expect(await errCode(await copy(ids))).toBe('common.errLimitReached');
    expect(await count('SELECT COUNT(*) AS n FROM activities WHERE course_id = ?', to)).toBe(0);
    expect((await copy(ids.slice(0, 2))).status).toBeLessThan(300);

    // The whole course has 3, more than a course may hold now.
    const whole = await call('POST', `/courses/${from.cid}/copy`, {
      headers: { ...from.staffHeaders, 'Idempotency-Key': crypto.randomUUID() },
      body: { title: 'Copy' },
    });
    expect(await whole.json()).toMatchObject({ error: { code: 'common.errLimitReached', what: 'activities', max: 2 } });
  });

  it('a question import is all or nothing, for questions and for new folders', async () => {
    const lc = await liveCourse(0);
    const csv = (n: number) => ['type,prompt,chapter', ...Array.from({ length: n }, (_, i) => `text,Question ${i},C${i}`)].join('\n');
    const send = async (n: number) => {
      const { app } = await import('../../src/app');
      const { API, APP_ORIGIN, testEnv } = await import('../helpers/app');
      return app.request(
        `${API}/api/v1/courses/${lc.cid}/question-imports?status=ready`,
        { method: 'POST', body: csv(n), headers: { ...lc.staffHeaders, 'Content-Type': 'text/csv', Origin: APP_ORIGIN } },
        testEnv(),
      );
    };
    const made = () => count('SELECT COUNT(*) AS n FROM activities WHERE course_id = ?', lc.cid);
    // Two chunks of the INSERT: the second sees the first.
    policy.COURSE_ACTIVITIES_MAX = 59;
    expect(await (await send(60)).json()).toMatchObject({ error: { what: 'activities', max: 59 } });
    policy.COURSE_ACTIVITIES_MAX = 60;
    policy.COURSE_FOLDERS_MAX = 59;
    expect(await (await send(60)).json()).toMatchObject({ error: { what: 'folders', max: 59 } });
    expect(await made()).toBe(0);
    policy.COURSE_FOLDERS_MAX = 60;
    expect((await send(60)).status).toBe(201);
    expect(await made()).toBe(60);
  });
});

describe('caps per topic, thread, person and activity', () => {
  it('replies to one topic', async () => {
    const lc = await liveCourse(1);
    const topic = async () =>
      (
        await (
          await call('POST', `/courses/${lc.cid}/discussions`, { headers: lc.staffHeaders, body: { title: 'T' } })
        ).json<{ id: string }>()
      ).id;
    const [a, b] = [await topic(), await topic()];
    const reply = (id: string) => call('POST', `/discussions/${id}/replies`, { headers: lc.staffHeaders, body: { body: 'R' } });
    policy.TOPIC_REPLIES_MAX = 1;
    expect((await reply(a)).status).toBe(201);
    expect(await (await reply(a)).json()).toEqual({ error: { code: 'common.errLimitReached', what: 'replies', max: 1 } });
    expect((await reply(b)).status).toBe(201);
  });

  it('messages of one student', async () => {
    const lc = await liveCourse(2);
    await run('UPDATE courses SET messages_open = 1 WHERE id = ?', lc.cid);
    const send = (uid = '') => call('POST', `/courses/${lc.cid}/messages/${uid}`, { headers: lc.staffHeaders, body: { body: 'M' } });
    policy.THREAD_MESSAGES_MAX = 1;
    expect((await send(lc.students[0]?.id)).status).toBe(201);
    expect(await (await send(lc.students[0]?.id)).json()).toMatchObject({ error: { what: 'messages', max: 1 } });
    expect((await send(lc.students[1]?.id)).status).toBe(201);
  });

  it('courses a student joins by code; archived ones do not count and staff can still add them', async () => {
    const teacher = await createUser({ role: 'teacher' });
    const student = await createUser();
    const code = () =>
      Array.from({ length: 6 }, () => POLICY.JOIN_CODE_ALPHABET[Math.floor(Math.random() * POLICY.JOIN_CODE_ALPHABET.length)]).join('');
    const codes = [code(), code()];
    const cids = await Promise.all(codes.map((joinCode) => createCourse(teacher, { joinCode })));
    const headers = await bearer(student);
    const join = (i: number) => call('POST', '/courses/join', { headers, body: { code: codes[i] } });
    policy.JOINED_COURSES_MAX = 1;
    expect((await join(0)).status).toBe(201);
    expect(await (await join(1)).json()).toMatchObject({ error: { code: 'common.errLimitReached', what: 'joined_courses', max: 1 } });
    expect((await join(0)).status).toBe(200); // already in
    await run('UPDATE courses SET archived_at = 1 WHERE id = ?', cids[0]);
    expect((await join(1)).status).toBe(201);
    const third = await createCourse(teacher);
    const add = await call('POST', `/courses/${third}/members`, { headers: await bearer(teacher), body: { email: student.email } });
    expect(add.status).toBe(201);
  });

  it('blocks and open reports; repeating one at the cap is still fine', async () => {
    const me = await bearer(await createUser());
    const [a, b] = [await createUser(), await createUser()];
    policy.BLOCKS_MAX = 1;
    policy.OPEN_REPORTS_MAX = 1;
    const block = (id: string) => call('POST', '/me/blocks', { headers: me, body: { user_id: id } });
    const report = (id: string) => call('POST', '/reports', { headers: me, body: { kind: 'user', target_id: id, reason: 'spam' } });
    for (const [send, what] of [
      [block, 'blocks'],
      [report, 'reports'],
    ] as const) {
      expect((await send(a.id)).status).toBeLessThan(300);
      expect((await send(a.id)).status).toBeLessThan(300);
      expect(await (await send(b.id)).json()).toEqual({ error: { code: 'common.errLimitReached', what, max: 1 } });
    }
  });

  it('runs of one activity', async () => {
    const lc = await liveCourse(0);
    const q = await createQuestion(lc);
    await run(`UPDATE activities SET status = 'closed', flushed_at = 1, run_no = ? WHERE id = ?`, POLICY.ACTIVITY_RUNS_MAX, q.id);
    const res = await call('POST', `/activities/${q.id}/reset`, { headers: lc.staffHeaders, body: {} });
    expect(await res.json()).toEqual({ error: { code: 'common.errLimitReached', what: 'activity_runs', max: POLICY.ACTIVITY_RUNS_MAX } });
  });

  it('roster freezes', async () => {
    const lc = await liveCourse(1);
    policy.ROSTER_FREEZES_MAX = 1;
    const freeze = () => call('POST', `/courses/${lc.cid}/roster-freeze`, { headers: lc.staffHeaders });
    expect((await freeze()).status).toBeLessThan(300);
    expect((await freeze()).status).toBeLessThan(300); // in force already
    await run('UPDATE roster_freezes SET unfrozen_at = 1 WHERE course_id = ?', lc.cid);
    expect(await errCode(await freeze())).toBe('common.errLimitReached');
  });

  it('files of one user in one course', async () => {
    const lc = await liveCourse(1);
    policy.UPLOAD_USER_COURSE_FILES_MAX = 1;
    await uploadFile(lc, lc.teacher, 'assignment_brief');
    const ticket = async (user: { id: string }, purpose: string) =>
      call('POST', '/uploads', {
        headers: await bearer(user),
        body: { purpose, course_id: lc.cid, content_type: 'application/zip', size: 5, name: 'a.zip' },
      });
    expect(await (await ticket(lc.teacher, 'assignment_brief')).json()).toMatchObject({ error: { what: 'course_files', max: 1 } });
    expect((await ticket(lc.students[0] ?? lc.teacher, 'assignment_submission')).status).toBe(201);
  });
});

describe('kept short', () => {
  it('only the newest add/drop reports of a course stay', async () => {
    const owner = await createUser({ role: 'teacher' });
    const [cid, other] = [await createCourse(owner), await createCourse(owner)];
    await addMember(cid, await createUser(), 'student', 1);
    policy.ROSTER_DIFFS_KEEP = 3;
    const add = (c: string, email: string) =>
      insertRosterDiff(env, c, owner.id, { source: 'sync', applied: true, added: [{ email, student_no: null }], removed: [], missing: [] });
    await add(other, 'x');
    for (let i = 0; i < 5; i++) await add(cid, `n${i}`);
    const left = await d1
      .prepare('SELECT added_json FROM roster_diffs WHERE course_id = ? ORDER BY created_at, id')
      .bind(cid)
      .all<{ added_json: string }>();
    expect(left.results.map((r) => (JSON.parse(r.added_json) as { email: string }[])[0]?.email)).toEqual(['n2', 'n3', 'n4']);
    expect(await count('SELECT COUNT(*) AS n FROM roster_diffs WHERE course_id = ?', other)).toBe(1);
  });
});

describe('limitErrorOf', () => {
  it('only takes the refused cast, not another failure whose text has the marker', () => {
    const text = 'invalid input syntax for type bigint: "limit-reached:topics:5"';
    const pg = Object.assign(new Error(text), { code: '22P02' });
    expect(limitErrorOf(new Error('Failed query', { cause: pg }))?.extra).toEqual({ what: 'topics', max: 5 });
    expect(limitErrorOf(Object.assign(new Error(text), { code: '57014' }))).toBeNull();
    expect(limitErrorOf(new Error(`Failed query … params: limit-reached:topics:5`))).toBeNull();
    expect(capped('topics', 1, 'c')).toBeDefined();
  });
});
