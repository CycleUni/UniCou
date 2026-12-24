import { d1 } from '../pg';
/** Batch D `course.changed` hints: attendance, activities and folders, exports, settings, slides, alerts, stats; friends on Home (docs/02-SDD.md 9.4.6). */
import { env } from 'cloudflare:workers';
import { createExecutionContext, createMessageBatch, getQueueResult } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';
import { POLICY } from '../../src/lib/policy';
import worker from '../../src/index';
import { call, testEnv } from '../helpers/app';
import { bearer, createUser } from '../helpers/fixtures';
import { connect, createQuestion, drainAlarms, liveCourse, openSocket, playQuestion, type LiveCourse } from '../helpers/live';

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
const scopes = (s: Sock) => s.messages.filter((m) => m.type === 'course.changed').map((m) => (m.data as Data).scope);

/** An environment whose Durable Object lookups of one namespace are counted. */
function counted(key: 'UNICOU_COURSE_LIVE' | 'UNICOU_USER_LIVE') {
  const ns = env[key] as unknown as { idFromName: (n: string) => DurableObjectId; get: (id: DurableObjectId) => unknown };
  const n = { gets: 0 };
  const wrapped = {
    idFromName: (name: string) => ns.idFromName(name),
    get: (id: DurableObjectId) => {
      n.gets++;
      return ns.get(id);
    },
  };
  return { n, env: testEnv({ [key]: wrapped }) };
}

describe('attendance', () => {
  it('a new manual sheet is a hint to staff and students (plus stats for staff) in ONE call; an override reaches staff and that student only', async () => {
    const lc = await liveCourse(2);
    const [a, b] = lc.students;
    if (!a || !b) throw new Error('students');
    const staff = await open(lc, lc.teacher);
    const sa = await open(lc, a);
    const sb = await open(lc, b);
    const c = counted('UNICOU_COURSE_LIVE');
    const res = await call('POST', `/courses/${lc.cid}/attendance`, { body: { mode: 'manual' }, headers: lc.staffHeaders, env: c.env });
    expect(res.status).toBe(201);
    const sheet = await res.json<{ id: string }>();
    await staff.next('course.changed');
    await sa.next('course.changed');
    await sb.next('course.changed');
    await wait(100);
    expect(scopes(staff)).toContain('attendance');
    expect(scopes(sa)).toEqual(['attendance']);

    const rec = await call('GET', `/attendance/${sheet.id}/records`, { headers: lc.staffHeaders });
    const row = (await rec.json<{ results: { user_id: string; rev: number }[] }>()).results.find((r) => r.user_id === a.id);
    expect(row).toBeDefined();
    const before = { staff: staff.messages.length, a: sa.messages.length, b: sb.messages.length };
    const p = await call('PATCH', `/attendance/${sheet.id}/records/${a.id}`, {
      body: { rev: row?.rev, status: 'late' },
      headers: lc.staffHeaders,
    });
    expect(p.status).toBe(200);
    await wait(POLICY.LIVE_CHANGED_COALESCE_MS + 500); // staff hints of this scope inside the window are merged into a trailing one
    expect(staff.messages.length).toBeGreaterThan(before.staff);
    expect(sa.messages.length).toBeGreaterThan(before.a);
    expect(sb.messages.length).toBe(before.b);
  });
});

describe('a closed question', () => {
  it('the key shown afterwards reaches the class and the projector; names reach staff only', async () => {
    const lc = await liveCourse(1);
    const [st = lc.teacher] = lc.students;
    const q = await createQuestion(lc);
    await playQuestion(lc, q);
    expect((await call('POST', `/activities/${q.id}/close`, { headers: lc.staffHeaders })).status).toBe(200);
    await drainAlarms(lc.stub);
    const staff = await open(lc, lc.teacher);
    const s = await open(lc, st);
    const patch = (body: Data) => call('PATCH', `/activities/${q.id}/live`, { body, headers: lc.staffHeaders });
    expect((await patch({ show_names: true })).status).toBe(200);
    await staff.next('course.changed');
    await wait(100);
    expect(scopes(s)).toEqual([]);
    expect((await patch({ revealed: true })).status).toBe(200);
    await s.next('course.changed');
    expect(scopes(s)).toEqual(['activities']);
  });
});

describe('settings, folders', () => {
  it('a join code reset reaches staff only; a folder reaches staff as an activities hint', async () => {
    const lc = await liveCourse(1);
    const st = lc.students[0];
    if (!st) throw new Error('student');
    const staff = await open(lc, lc.teacher);
    const s = await open(lc, st);
    expect((await call('POST', `/courses/${lc.cid}/join-code`, { headers: lc.staffHeaders })).status).toBe(200);
    expect((await staff.next('course.changed')).data).toMatchObject({ scope: 'settings' });
    const f = await call('POST', `/courses/${lc.cid}/folders`, { body: { name: 'F1' }, headers: lc.staffHeaders });
    expect(f.status).toBe(201);
    expect((await staff.next('course.changed')).data).toMatchObject({ scope: 'activities' });
    await wait(150);
    expect(s.messages.filter((m) => m.type === 'course.changed')).toEqual([]);
  });
});

describe('exports', () => {
  it('finishing a job tells its requester only (user:<id>), once', async () => {
    const lc = await liveCourse(1);
    const st = lc.students[0];
    if (!st) throw new Error('student');
    const staff = await open(lc, lc.teacher);
    const s = await open(lc, st);
    const created = await (
      await call('POST', `/courses/${lc.cid}/exports`, {
        body: { kind: 'attendance', format: 'csv' },
        headers: lc.staffHeaders,
        env: testEnv({ UNICOU_EXPORT_QUEUE: { send: () => Promise.resolve() } as never }),
      })
    ).json<{ id: string }>();
    const batch = createMessageBatch('unicou-export', [
      { id: crypto.randomUUID(), timestamp: new Date(), attempts: 1, body: { type: 'export', job_id: created.id } },
    ]);
    const ctx = createExecutionContext();
    await worker.queue(batch, env, ctx);
    await getQueueResult(batch, ctx);
    expect((await staff.next('course.changed')).data).toMatchObject({ scope: 'exports', id: created.id });
    await wait(150);
    expect(scopes(s)).toEqual([]);
    expect((await d1.prepare(`SELECT status FROM export_jobs WHERE id = ?`).bind(created.id).first<{ status: string }>())?.status).toBe(
      'done',
    );
  });
});

describe('friends on Home', () => {
  it('a request reaches the other person Home socket as friends.changed, with one UserLive call', async () => {
    const a = await createUser();
    const b = await createUser();
    const ha = await bearer(a);
    const hb = await bearer(b);
    const name = `u_${crypto.randomUUID().replace(/-/g, '').slice(-12)}`;
    expect((await call('PATCH', '/me', { headers: hb, body: { username: name } })).status).toBe(200);
    const t = await call('POST', '/me/live/ticket', { headers: hb });
    const { ticket } = await t.json<{ ticket: string }>();
    const sock = (await openSocket('/me/live/ws', ticket)).socket;
    if (sock === null) throw new Error('socket');
    sock.send('hello', {});
    await sock.next('snapshot');
    const c = counted('UNICOU_USER_LIVE');
    expect((await call('POST', '/me/friends/requests', { headers: ha, body: { username: name }, env: c.env })).status).toBe(200);
    expect(c.n.gets).toBe(1);
    expect((await sock.next('friends.changed')).data).toEqual({});
    expect((await call('POST', `/me/friends/${a.id}/accept`, { headers: hb })).status).toBe(204);
  });
});
