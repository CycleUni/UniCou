/** `course.changed` hints and the assignment / submission events (docs/02-SDD.md 9.4.3). */
import { env } from 'cloudflare:workers';
import { runInDurableObject } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';
import { COURSE_CHANGED_SCOPES } from '../../src/durable-objects/live/protocol';
import { POLICY } from '../../src/lib/policy';
import { notifyCourseChanged } from '../../src/services/live/liveClient';
import { call, testEnv } from '../helpers/app';
import { bearer } from '../helpers/fixtures';
import { connect, liveCourse, uploadFile, type LiveCourse } from '../helpers/live';
import dartScopes from '../../../app/lib/core/realtime/live/changed.dart?raw';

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
const of = (s: Sock, type: string) => s.messages.filter((m) => m.type === type).map((m) => m.data as Data);
const state = (lc: LiveCourse) =>
  runInDurableObject(lc.stub, (_o, st) => ({
    events: st.storage.sql.exec<{ c: number }>('SELECT COUNT(*) AS c FROM events').one().c,
    alarm: st.storage.getAlarm(),
  }));

/** An environment whose Durable Object lookups are counted. */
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

async function hw(lc: LiveCourse, body: Record<string, unknown> = {}) {
  const res = await call('POST', `/courses/${lc.cid}/assignments`, {
    body: { title: 'HW1', status: 'published', max_score: 10, ...body },
    headers: lc.staffHeaders,
  });
  expect(res.status).toBe(201);
  return res.json<{ id: string; rev: number }>();
}

async function submitAs(lc: LiveCourse, hid: string, i: number) {
  const st = lc.students[i];
  if (!st) throw new Error('student');
  const f = await uploadFile(lc, st, 'assignment_submission');
  const res = await call('PUT', `/assignments/${hid}/my-submission`, { body: { file_ids: [f] }, headers: await bearer(st) });
  expect(res.status).toBe(200);
}

describe('course.changed scopes', () => {
  it('the server list and the App list are the same', () => {
    const m = /courseChangedScopes\s*=\s*\{([^}]*)\}/.exec(dartScopes);
    const app = [...(m?.[1] ?? '').matchAll(/'([a-z_]+)'/g)].map((x) => x[1]);
    expect(app).toEqual([...COURSE_CHANGED_SCOPES]);
  });
});

describe('notifyCourseChanged', () => {
  it('reaches only the named audience; one DO call; nothing stored; guests hear nothing', async () => {
    const lc = await liveCourse(2);
    const [a, b] = lc.students;
    if (!a || !b) throw new Error('students');
    const staff = await open(lc, lc.teacher);
    const sa = await open(lc, a);
    const sb = await open(lc, b);
    const before = await state(lc);
    const c = counted();
    await notifyCourseChanged(c.env, lc.cid, { scope: 'roster', audience: `user:${a.id}`, id: 'x1' });
    expect(c.n.gets).toBe(1);
    expect((await sa.next('course.changed')).data).toEqual({ course_id: lc.cid, scope: 'roster', id: 'x1' });
    await notifyCourseChanged(c.env, lc.cid, { scope: 'groups', audience: 'staff' });
    await staff.next('course.changed');
    await wait(100);
    expect(of(sb, 'course.changed')).toEqual([]);
    expect(of(sa, 'course.changed')).toHaveLength(1);
    expect(of(staff, 'course.changed').map((d) => d.scope)).toEqual(['groups']);
    await notifyCourseChanged(c.env, lc.cid, { scope: 'settings', audience: 'both' });
    await staff.next('course.changed');
    await sb.next('course.changed');
    expect(await state(lc)).toEqual(before);
  });

  it('a burst of one scope is a leading frame plus one merged trailing frame (id kept only when equal, newest rev)', async () => {
    const lc = await liveCourse(1);
    const staff = await open(lc, lc.teacher);
    for (const [id, rev] of [
      ['a', 1],
      ['b', 2],
      ['b', 5],
      ['c', 3],
    ] as const)
      await notifyCourseChanged(env, lc.cid, { scope: 'groups', audience: 'staff', id, rev });
    await notifyCourseChanged(env, lc.cid, { scope: 'grades', audience: 'staff' }); // another scope has its own window
    await wait(POLICY.LIVE_CHANGED_COALESCE_MS + 500);
    const frames = of(staff, 'course.changed');
    expect(frames.filter((d) => d.scope === 'groups')).toEqual([
      { course_id: lc.cid, scope: 'groups', id: 'a', rev: 1 },
      { course_id: lc.cid, scope: 'groups', rev: 5 },
    ]);
    expect(frames.filter((d) => d.scope === 'grades')).toHaveLength(1);
  });

  it('never fails the write: a broken Durable Object namespace is swallowed', async () => {
    const bad = testEnv({ UNICOU_COURSE_LIVE: undefined as never });
    await expect(notifyCourseChanged(bad, 'c1', { scope: 'roster', audience: 'both' })).resolves.toBeUndefined();
  });
});

describe('assignments over the course socket', () => {
  it('a draft is for staff only; publishing it is a create with the item for students; unpublishing is a delete', async () => {
    const lc = await liveCourse(1);
    const st = lc.students[0];
    if (!st) throw new Error('student');
    const staff = await open(lc, lc.teacher);
    const s = await open(lc, st);
    const made = await hw(lc, { status: 'draft' });
    const d = (await staff.next('assignment.changed')).data as Data;
    expect(d).toMatchObject({ op: 'create', id: made.id, title: 'HW1' });
    expect(d.item).toMatchObject({ id: made.id, stored_status: 'draft', rev: made.rev });
    await wait(150);
    expect(of(s, 'assignment.changed')).toEqual([]);

    const pub = await call('PATCH', `/assignments/${made.id}`, { body: { rev: made.rev, status: 'published' }, headers: lc.staffHeaders });
    expect(pub.status).toBe(200);
    const sd = (await s.next('assignment.changed')).data as Data;
    expect(sd).toMatchObject({ op: 'create', id: made.id });
    expect(sd.item).toMatchObject({ id: made.id, title: 'HW1', status: 'published' });
    expect(sd.item).not.toHaveProperty('stored_status');
    expect(sd.item).not.toHaveProperty('my_submission');

    const rev = (await pub.json<{ rev: number }>()).rev;
    await call('PATCH', `/assignments/${made.id}`, { body: { rev, status: 'draft' }, headers: lc.staffHeaders });
    expect((await s.next('assignment.changed')).data).toMatchObject({ op: 'delete', id: made.id });
  });

  it('an edit reaches both; a re-timed due date is op due; delete reaches students only if it was shown; one DO call per write', async () => {
    const lc = await liveCourse(1);
    const st = lc.students[0];
    if (!st) throw new Error('student');
    const staff = await open(lc, lc.teacher);
    const s = await open(lc, st);
    const c = counted();
    const res = await call('POST', `/courses/${lc.cid}/assignments`, {
      body: { title: 'HW2', status: 'published' },
      headers: lc.staffHeaders,
      env: c.env,
    });
    expect(c.n.gets).toBe(1);
    const made = await res.json<{ id: string; rev: number }>();
    await staff.next('assignment.changed');
    await s.next('assignment.changed');
    c.n.gets = 0;
    const r2 = await call('PATCH', `/assignments/${made.id}`, {
      body: { rev: made.rev, title: 'HW2b' },
      headers: lc.staffHeaders,
      env: c.env,
    });
    expect(c.n.gets).toBe(1);
    expect((await s.next('assignment.changed')).data).toMatchObject({ op: 'update', rev: made.rev + 1 });
    const rev2 = (await r2.json<{ rev: number }>()).rev;
    await call('PATCH', `/assignments/${made.id}`, { body: { rev: rev2, due_at: Date.now() + 86_400_000 }, headers: lc.staffHeaders });
    expect((await s.next('assignment.changed')).data).toMatchObject({ op: 'due' });
    await call('DELETE', `/assignments/${made.id}`, { headers: lc.staffHeaders });
    expect((await s.next('assignment.changed')).data).toMatchObject({ op: 'delete', id: made.id });
    expect(of(staff, 'assignment.changed').map((d) => d.op)).toEqual(['create', 'update', 'due', 'delete']);
  });

  it('an item over the cap is a hint', async () => {
    const lc = await liveCourse(1);
    const staff = await open(lc, lc.teacher);
    await hw(lc, { body: 'x'.repeat(POLICY.LIVE_CONTENT_MAX_BYTES + 50) });
    const d = (await staff.next('assignment.changed')).data as Data;
    expect(d.item).toBeUndefined();
    expect(d).toMatchObject({ op: 'create', title: 'HW1' });
  });

  it('releasing scores or changing full marks also hints the students (their own row changes)', async () => {
    const lc = await liveCourse(1);
    const st = lc.students[0];
    if (!st) throw new Error('student');
    const staff = await open(lc, lc.teacher);
    const s = await open(lc, st);
    const made = await hw(lc);
    await s.next('assignment.changed');
    await call('PATCH', `/assignments/${made.id}`, { body: { rev: made.rev, scores_released: true }, headers: lc.staffHeaders });
    expect((await s.next('course.changed')).data).toEqual({ course_id: lc.cid, scope: 'assignments', id: made.id, rev: made.rev + 1 });
    await wait(100);
    expect(of(staff, 'course.changed')).toEqual([]); // staff have the item
  });
});

describe('submissions over the course socket', () => {
  it('a hand-in reaches staff as one small row, never students; no file names; one DO call; nothing stored', async () => {
    const lc = await liveCourse(2);
    const [a, b] = lc.students;
    if (!a || !b) throw new Error('students');
    const made = await hw(lc);
    const staff = await open(lc, lc.teacher);
    const sa = await open(lc, a);
    const sb = await open(lc, b);
    const before = await state(lc);
    const f = await uploadFile(lc, a, 'assignment_submission');
    const c = counted();
    const res = await call('PUT', `/assignments/${made.id}/my-submission`, {
      body: { file_ids: [f] },
      headers: await bearer(a),
      env: c.env,
    });
    expect(res.status).toBe(200);
    expect(c.n.gets).toBe(1);
    const d = (await staff.next('submission.changed')).data as Data;
    expect(d).toMatchObject({ course_id: lc.cid, id: made.id, op: 'submit' });
    expect(d.rows).toEqual([{ user_id: a.id, submitted: true, submitted_at: expect.any(Number) as unknown, version: 1 }]);
    expect(JSON.stringify(d)).not.toContain('file');
    await wait(150);
    for (const s of [sa, sb]) expect(s.messages.filter((m) => m.type === 'submission.changed')).toEqual([]);
    expect(await state(lc)).toEqual(before);
  });

  it('hand-ins of one assignment in a burst are a leading frame plus one merged trailing frame, in order', async () => {
    const lc = await liveCourse(4);
    const made = await hw(lc);
    const staff = await open(lc, lc.teacher);
    for (let i = 0; i < 4; i++) await submitAs(lc, made.id, i);
    await wait(POLICY.LIVE_CHANGED_COALESCE_MS + 500);
    const frames = of(staff, 'submission.changed');
    expect(frames.length).toBeLessThanOrEqual(3);
    expect(frames.flatMap((d) => (d.rows as { user_id: string }[]).map((r) => r.user_id))).toEqual(lc.students.map((x) => x.id));
  });

  it('a grade before release reaches staff with the score and the student NOT at all (no score, no hint)', async () => {
    const lc = await liveCourse(2);
    const [a, b] = lc.students;
    if (!a || !b) throw new Error('students');
    const made = await hw(lc);
    await submitAs(lc, made.id, 0);
    const staff = await open(lc, lc.teacher);
    const sa = await open(lc, a);
    const sb = await open(lc, b);
    const c = counted();
    const res = await call('PUT', `/assignments/${made.id}/submissions/${a.id}/grade`, {
      body: { score: 7, feedback: 'secret until released' },
      headers: lc.staffHeaders,
      env: c.env,
    });
    expect(res.status).toBe(200);
    expect(c.n.gets).toBe(1);
    const d = (await staff.next('submission.changed')).data as Data;
    expect(d).toMatchObject({ op: 'grade', id: made.id, author_id: lc.teacher.id });
    expect(d.rows).toEqual([expect.objectContaining({ user_id: a.id, score: 7, feedback: 'secret until released' })]);
    await wait(200);
    for (const s of [sa, sb]) {
      expect(JSON.stringify(s.messages)).not.toContain('secret until released');
      expect(s.messages.filter((m) => m.type === 'course.changed' || m.type === 'submission.changed')).toEqual([]);
    }
  });

  it('a grade after release hints only that student (the read applies the release rules), with no score in the frame', async () => {
    const lc = await liveCourse(2);
    const [a, b] = lc.students;
    if (!a || !b) throw new Error('students');
    const made = await hw(lc);
    await submitAs(lc, made.id, 0);
    await call('PATCH', `/assignments/${made.id}`, { body: { rev: made.rev, scores_released: true }, headers: lc.staffHeaders });
    const sa = await open(lc, a);
    const sb = await open(lc, b);
    await call('PUT', `/assignments/${made.id}/submissions/${a.id}/grade`, {
      body: { score: 9, feedback: 'well done' },
      headers: lc.staffHeaders,
    });
    expect((await sa.next('course.changed')).data).toEqual({ course_id: lc.cid, scope: 'assignments', id: made.id });
    await wait(200);
    expect(JSON.stringify(sa.messages)).not.toContain('well done');
    expect(sb.messages.filter((m) => m.type === 'course.changed')).toEqual([]);
  });

  it('a grade flushes the held hand-ins first (order kept)', async () => {
    const lc = await liveCourse(3);
    const made = await hw(lc);
    const staff = await open(lc, lc.teacher);
    for (let i = 0; i < 3; i++) await submitAs(lc, made.id, i);
    await call('PUT', `/assignments/${made.id}/submissions/${lc.students[2]?.id ?? ''}/grade`, {
      body: { score: 1, feedback: '' },
      headers: lc.staffHeaders,
    });
    const ops = of(staff, 'submission.changed').flatMap((d) =>
      (d.rows as { user_id: string }[]).map((r) => `${String(d.op)}:${r.user_id}`),
    );
    expect(ops).toEqual([
      `submit:${lc.students[0]?.id}`,
      `submit:${lc.students[1]?.id}`,
      `submit:${lc.students[2]?.id}`,
      `grade:${lc.students[2]?.id}`,
    ]);
  });
});

describe('an old App', () => {
  it('only sees types it does not know: every new frame is a plain envelope with seq 0 and a data object', async () => {
    const lc = await liveCourse(1);
    const staff = await open(lc, lc.teacher);
    await notifyCourseChanged(env, lc.cid, { scope: 'exports', audience: 'staff' });
    const m = await staff.next('course.changed');
    expect(m).toMatchObject({ v: 1, seq: 0 });
    expect(typeof m.data).toBe('object');
  });
});
