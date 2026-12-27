import { d1 } from '../pg';
/** Helpers for CourseLive / attendance tests: a course with students, a controllable clock, alarm driving. */
import { POLICY } from '../../src/lib/policy';
import { env } from 'cloudflare:workers';
import { runDurableObjectAlarm, runInDurableObject } from 'cloudflare:test';
import { afterEach, beforeEach } from 'vitest';
import type { CourseLive } from '../../src/durable-objects/live/CourseLive';
import { setD1FaultHook } from '../../src/lib/faults';
import { setClock } from '../../src/lib/time';
import { rawLiveStub } from '../../src/services/live/liveClient';
import { call } from './app';
import { addMember, bearer, createCourse, createUser, type TestUser } from './fixtures';

let base = 0;
let offset = 0;
let restoreClock: (() => void) | null = null;
let restoreFaults: (() => void) | null = null;

/** Server time is frozen per test and only moves via advance() (DO and Worker share the clock in tests). */
beforeEach(() => {
  // A year ahead: DO alarms are scheduled in *real* time by the runtime, so a near-real frozen clock lets
  // workerd fire them on its own mid-test. In the future they only run when a test drives them.
  base = Date.now() + 365 * 24 * 3_600_000;
  offset = 0;
  restoreClock = setClock(() => base + offset);
});

export function advance(ms: number): void {
  offset += ms;
}

export function clock(): number {
  return base + offset;
}

export function failD1(predicate: (op: string, sql: string) => boolean): void {
  restoreFaults?.();
  restoreFaults = setD1FaultHook((op, sql) => {
    if (predicate(op, sql)) throw new Error('D1_ERROR: injected fault');
  });
}

export function healD1(): void {
  restoreFaults?.();
  restoreFaults = null;
}

afterEach(() => {
  restoreClock?.();
  restoreClock = null;
  healD1();
});

export interface LiveCourse {
  cid: string;
  teacher: TestUser;
  students: TestUser[];
  staffHeaders: Record<string, string>;
  stub: DurableObjectStub<CourseLive>;
}

export async function liveCourse(n = 3): Promise<LiveCourse> {
  const teacher = await createUser({ role: 'teacher' });
  const cid = await createCourse(teacher);
  const students: TestUser[] = [];
  for (let i = 0; i < n; i++) {
    const s = await createUser();
    await addMember(cid, s, 'student', i + 1);
    students.push(s);
  }
  return { cid, teacher, students, staffHeaders: await bearer(teacher), stub: rawLiveStub(env, cid) };
}

export async function openSheet(lc: LiveCourse, body: Record<string, unknown> = {}): Promise<{ id: string; [k: string]: unknown }> {
  const res = await call('POST', `/courses/${lc.cid}/attendance`, { body: { mode: 'quick', ...body }, headers: lc.staffHeaders });
  if (res.status !== 201) throw new Error(`openSheet failed: ${res.status} ${await res.text()}`);
  return res.json();
}

export async function checkIn(
  _lc: LiveCourse,
  student: TestUser,
  atid: string,
  body: Record<string, unknown> = {},
  key = crypto.randomUUID(),
) {
  return call('POST', `/attendance/${atid}/check-in`, { body, headers: { ...(await bearer(student)), 'Idempotency-Key': key } });
}

/**
 * Run pending alarms, jumping the clock to each alarm's scheduled time, until none is left, `max`
 * alarms ran, or the next alarm lies beyond `until` (absolute ms). Returns the number of alarms run.
 */
export async function drainAlarms(stub: DurableObjectStub<CourseLive>, opts: { max?: number; until?: number } = {}): Promise<number> {
  const max = opts.max ?? 100;
  // Default horizon: 30 min ahead — far enough for any settle, short of the 24 h purge (and token expiry).
  const until = opts.until ?? clock() + 30 * 60_000;
  let n = 0;
  while (n < max) {
    let at = await runInDurableObject(stub, (_i, state) => state.storage.getAlarm());
    // While the runtime itself is running a due alarm (real time moves, the test clock does not),
    // getAlarm() reads null until that handler re-arms; give it a moment before concluding "drained".
    for (let wait = 0; at === null && wait < 10; wait++) {
      await new Promise((r) => setTimeout(r, 20));
      at = await runInDurableObject(stub, (_i, state) => state.storage.getAlarm());
    }
    if (at === null || at > until) break;
    if (at > clock()) advance(at - clock());
    // `false` means the runtime already fired this alarm on its own (real time moves even though the test
    // clock is frozen); the next iteration re-reads whatever alarm that run scheduled.
    await runDurableObjectAlarm(stub);
    n++;
  }
  return n;
}

export async function unitPhase(stub: DurableObjectStub<CourseLive>, unitId: string): Promise<string | null> {
  return runInDurableObject(stub, (_i, state) => {
    const rows = state.storage.sql.exec<{ phase: string }>(`SELECT phase FROM live_units WHERE unit_id = ?`, unitId).toArray();
    return rows[0]?.phase ?? null;
  });
}

export async function d1Sheet(id: string) {
  return d1
    .prepare(`SELECT status, record_count, flushed_at, closed_at, close_reason FROM attendance_sessions WHERE id = ?`)
    .bind(id)
    .first<{ status: string; record_count: number; flushed_at: number | null; closed_at: number | null; close_reason: string | null }>();
}

export async function d1Records(id: string) {
  return (
    await d1
      .prepare(`SELECT user_id, status, rev, gps_flag, source FROM attendance_records WHERE attendance_id = ? ORDER BY user_id`)
      .bind(id)
      .all<{ user_id: string; status: string; rev: number; gps_flag: string; source: string }>()
  ).results;
}

/** Close a sheet and drive it to `closed` (past grace + jitter). */
export async function closeAndSettle(lc: LiveCourse, atid: string): Promise<void> {
  const res = await call('POST', `/attendance/${atid}/close`, { headers: lc.staffHeaders });
  if (res.status !== 200) throw new Error(`close failed ${res.status}`);
  await drainAlarms(lc.stub);
}

/** Bulk-create `n` active students in one statement pair (jsonb_to_recordset), for 300-user scenarios. */
export async function bulkStudents(cid: string, n: number): Promise<{ id: string }[]> {
  const t = Date.now();
  const tag = crypto.randomUUID().slice(0, 8);
  const users = Array.from({ length: n }, (_, i) => ({ id: crypto.randomUUID(), email: `bulk-${tag}-${i}@school.edu`, seat: 1000 + i }));
  const payload = JSON.stringify(users);
  const rows = `jsonb_to_recordset(?::jsonb) AS j(id text, email text, seat bigint)`;
  await d1.batch([
    d1
      .prepare(
        `INSERT INTO users (id, email, display_name, role, activated_at, created_at, updated_at)
       SELECT j.id, j.email, 'Bulk', 'student', ?::bigint, ?::bigint, ?::bigint FROM ${rows}`,
      )
      .bind(t, t, t, payload),
    d1
      .prepare(`INSERT INTO user_consents (user_id, version, accepted_at) SELECT j.id, ?::text, ?::bigint FROM ${rows}`)
      .bind(POLICY.TERMS_VERSION, t, payload),
    d1
      .prepare(
        `INSERT INTO course_members (course_id, user_id, course_role, seat_no, joined_via, created_at)
       SELECT ?::text, j.id, 'student', j.seat, 'import', ?::bigint FROM ${rows}`,
      )
      .bind(cid, t, payload),
  ]);
  return users.map((u) => ({ id: u.id }));
}

/** Count of D1 batch calls touching attendance_records (observes flush turns). */
export function countFlushBatches(): { count: () => number } {
  let n = 0;
  restoreFaults?.();
  restoreFaults = setD1FaultHook((op, sql) => {
    if (op === 'batch' && /insert into "attendance_records"/i.test(sql)) n++;
  });
  return { count: () => n };
}

export { evictDurableObject } from 'cloudflare:test';

export interface TestSocket {
  ws: WebSocket;
  messages: { type: string; seq: number; ts: number; data: Record<string, unknown> }[];
  closed: Promise<{ code: number }>;
  send: (type: string, data?: Record<string, unknown>) => void;
  next: (type: string, timeoutMs?: number) => Promise<{ type: string; seq: number; ts: number; data: Record<string, unknown> }>;
}

/** Open a live WebSocket through the real app (ticket → upgrade), as a browser on the App origin by default. */
export async function connect(
  lc: { cid: string },
  user: { id: string },
  opts: { origin?: string | null; protocols?: string } = {},
): Promise<{ res: Response; socket: TestSocket | null }> {
  const { bearer } = await import('./fixtures');
  const t = await call('POST', `/courses/${lc.cid}/live/ticket`, { headers: await bearer(user) });
  const { ticket } = await t.json<{ ticket: string }>();
  return openSocket(`/courses/${lc.cid}/live/ws`, ticket, opts);
}

/** Public-play guest socket: ticket via X-Guest-Token, then the guest WS route. */
export async function connectGuest(
  aid: string,
  guestToken: string,
  opts: { origin?: string | null; protocols?: string } = {},
): Promise<{ res: Response; socket: TestSocket | null }> {
  const t = await call('POST', `/public/activities/${aid}/ticket`, { headers: { 'X-Guest-Token': guestToken } });
  const { ticket } = await t.json<{ ticket: string }>();
  return openSocket(`/public/activities/${aid}/ws`, ticket, opts);
}

export async function openSocket(
  path: string,
  ticket: string,
  opts: { origin?: string | null; protocols?: string } = {},
): Promise<{ res: Response; socket: TestSocket | null }> {
  const { app } = await import('../../src/app');
  const { API, APP_ORIGIN, testEnv } = await import('./app');
  const headers: Record<string, string> = {
    Upgrade: 'websocket',
    'Sec-WebSocket-Protocol': opts.protocols ?? `unicou.v1, ticket.${ticket}`,
  };
  const origin = opts.origin === undefined ? APP_ORIGIN : opts.origin;
  if (origin !== null) headers.Origin = origin;
  const res = await app.request(`${API}/api/v1${path}`, { headers }, testEnv());
  if (res.webSocket === null) return { res, socket: null };
  const ws = res.webSocket;
  ws.accept();
  const messages: TestSocket['messages'] = [];
  const waiters: { type: string; resolve: (m: TestSocket['messages'][number]) => void }[] = [];
  let resolveClose!: (v: { code: number }) => void;
  const closed = new Promise<{ code: number }>((r) => (resolveClose = r));
  ws.addEventListener('message', (e) => {
    const m = JSON.parse(e.data as string) as TestSocket['messages'][number];
    messages.push(m);
    for (const w of waiters.splice(0)) {
      if (w.type === m.type) w.resolve(m);
      else waiters.push(w);
    }
  });
  ws.addEventListener('close', (e) => {
    resolveClose({ code: e.code });
  });
  const socket: TestSocket = {
    ws,
    messages,
    closed,
    send: (type, data = {}) => {
      ws.send(JSON.stringify({ type, data }));
    },
    next: (type, timeoutMs = 2000) => {
      const seen = messages.find((m) => m.type === type && !(m as { _taken?: boolean })._taken);
      if (seen) {
        (seen as { _taken?: boolean })._taken = true;
        return Promise.resolve(seen);
      }
      return new Promise((resolve, reject) => {
        const timer = setTimeout(() => {
          reject(new Error(`timeout waiting for ${type}; got ${messages.map((m) => m.type).join(',')}`));
        }, timeoutMs);
        waiters.push({
          type,
          resolve: (m) => {
            clearTimeout(timer);
            (m as { _taken?: boolean })._taken = true;
            resolve(m);
          },
        });
      });
    },
  };
  return { res, socket };
}

/** Say hello and wait for its answer, as every client does on open: stored events reach a socket only from then on. */
export async function hello(socket: TestSocket | null): Promise<void> {
  if (socket === null) throw new Error('no socket');
  socket.send('hello', {});
  await socket.next('snapshot');
}

export interface Question {
  id: string;
  status: string;
  rev: number;
  items: { id: string; type: string; options: { id: string; label: string; is_correct?: boolean }[] }[];
  [k: string]: unknown;
}

/** A ready single-choice question with options A–D, B correct. */
export async function createQuestion(
  lc: LiveCourse,
  over: Record<string, unknown> = {},
  item: Record<string, unknown> = {},
): Promise<Question> {
  const body = {
    title: 'Q1',
    items: [
      {
        type: 'single',
        prompt: '1 + 1 = ?',
        options: [{ label: 'A' }, { label: 'B', is_correct: true }, { label: 'C' }, { label: 'D' }],
        ...item,
      },
    ],
    ...over,
  };
  const res = await call('POST', `/courses/${lc.cid}/activities`, { body, headers: lc.staffHeaders });
  if (res.status !== 201) throw new Error(`createQuestion failed ${res.status} ${await res.text()}`);
  return res.json();
}

export async function playQuestion(lc: LiveCourse, q: Question, body: Record<string, unknown> = {}) {
  const res = await call('POST', `/activities/${q.id}/open`, { body, headers: lc.staffHeaders });
  if (res.status !== 200) throw new Error(`open failed ${res.status} ${await res.text()}`);
  return res.json<{ ends_at: number | null; run_no: number; phase: string }>();
}

export async function answer(
  student: TestUser,
  q: Question,
  ans: { options: string[] } | { text: string },
  key = crypto.randomUUID(),
  itemId = q.items[0]?.id ?? '',
) {
  const { bearer: b } = await import('./fixtures');
  return call('POST', `/activities/${q.id}/responses`, {
    body: { item_id: itemId, answer: ans },
    headers: { ...(await b(student)), 'Idempotency-Key': key },
  });
}

export const opt = (q: Question, label: string) => q.items[0]?.options.find((o) => o.label === label)?.id ?? '';

export async function d1Activity(id: string) {
  return d1
    .prepare(
      `SELECT status, response_count, submission_count, flushed_at, closed_at, close_reason, folder_id, class_session_id, hard_close_at, ends_at, revealed, run_no FROM activities WHERE id = ?`,
    )
    .bind(id)
    .first<Record<string, number | string | null>>();
}

/** Upload a small file through the real two-step flow; returns its id. */
export async function uploadFile(
  lc: { cid: string },
  user: { id: string },
  purpose: string,
  bytes = new Uint8Array([0x50, 0x4b, 3, 4, 1]),
  ct = 'application/zip',
  name = 'hw.zip',
): Promise<string> {
  const { bearer } = await import('./fixtures');
  const { app } = await import('../../src/app');
  const { API, APP_ORIGIN, testEnv } = await import('./app');
  const t = await (
    await call('POST', '/uploads', {
      body: { purpose, course_id: lc.cid, content_type: ct, size: bytes.byteLength, name },
      headers: await bearer(user),
    })
  ).json<{ file_id: string; upload_token: string }>();
  const res = await app.request(
    `${API}/api/v1/uploads/${t.file_id}`,
    {
      method: 'PUT',
      body: bytes,
      headers: {
        Authorization: `Upload ${t.upload_token}`,
        'Content-Type': ct,
        'Content-Length': String(bytes.byteLength),
        Origin: APP_ORIGIN,
      },
    },
    testEnv(),
  );
  if (res.status !== 201) throw new Error(`upload failed ${res.status} ${await res.text()}`);
  return t.file_id;
}
