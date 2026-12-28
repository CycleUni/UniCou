/**
 * Exam integrity (SDD §22.28 / §22.30): a monitoring record that is missing, cut short or explained shows as such. Beats
 * and gaps, a leave that never came back, lengths of signals, pastes from the paper itself, full screen, and what happens
 * after the hand-in. A missing record is never called suspicious, and an App that sends none of this reads as before.
 */
import { env } from 'cloudflare:workers';
import { runInDurableObject } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';
import { POLICY } from '../../src/lib/policy';
import { processExport } from '../../src/services/exports/exports';
import { call, errCode } from '../helpers/app';
import { bearer, type TestUser } from '../helpers/fixtures';
import {
  advance,
  clock,
  connect,
  drainAlarms,
  failD1,
  healD1,
  hello,
  liveCourse,
  playQuestion,
  type LiveCourse,
  type Question,
} from '../helpers/live';
import { d1 } from '../pg';

const MIN = 60_000;
const ITEMS = [{ type: 'single', prompt: 'Q', points: 1, options: [{ label: 'a', is_correct: true }, { label: 'b' }] }];

interface Row {
  user_id: string;
  state: string;
  data: string;
  gap_ms: number;
  last_seen_at: number | null;
  away_since: number | null;
  leave_count: number;
  suspicious_count: number;
  signal_count: number;
  away_ms: number;
  blur_ms: number;
  no_fullscreen_ms: number;
  fullscreen_unsupported: boolean;
  picker_ms: number;
  after_submit: { leave_count: number; away_ms: number; signal_count: number; no_fullscreen_ms: number };
}
interface Event {
  kind: string;
  action: string | null;
  user_id: string;
  duration_ms: number | null;
  suspicious: boolean;
  no_return: boolean;
  after_submit: boolean;
  internal: boolean;
  received_at: number;
  returned_at: number | null;
}
interface View {
  summary: { suspicious: number; away_now: number };
  students: Row[];
  events: Event[];
}

const staff = (lc: LiveCourse) => bearer(lc.teacher);
async function openExam(lc: LiveCourse, over: Record<string, unknown> = {}): Promise<Question> {
  const res = await call('POST', `/courses/${lc.cid}/activities`, {
    body: { kind: 'exam', title: 'Quiz', items: ITEMS, exam: { monitor: true }, ...over },
    headers: lc.staffHeaders,
  });
  expect(res.status).toBe(201);
  const q = await res.json<Question>();
  await playQuestion(lc, q);
  return q;
}
const start = async (s: TestUser, q: Question) => {
  expect((await call('GET', `/activities/${q.id}`, { headers: await bearer(s) })).status).toBe(200);
};
const report = async (s: TestUser, q: Question, events: Record<string, unknown>[], device = 'd') =>
  call('POST', `/activities/${q.id}/monitor-events`, { body: { device_id: device, client: 'web', events }, headers: await bearer(s) });
let n = 0;
const beat = async (s: TestUser, q: Question) => {
  const r = await report(s, q, [{ id: `beat-${++n}`, kind: 'beat', at: clock() }]);
  expect(r.status, await r.clone().text()).toBe(200);
  return r.json<{ stored: number }>();
};
const beatsFor = async (s: TestUser, q: Question, minutes: number) => {
  for (let i = 0; i < minutes; i++) {
    advance(MIN);
    await beat(s, q);
  }
};
const handIn = async (s: TestUser, q: Question) => {
  expect(
    (
      await call('POST', `/activities/${q.id}/submission`, {
        body: { answers: [] },
        headers: { ...(await bearer(s)), 'Idempotency-Key': crypto.randomUUID() },
      })
    ).status,
  ).toBe(200);
};
const close = async (lc: LiveCourse, q: Question) => {
  expect((await call('POST', `/activities/${q.id}/close`, { headers: await staff(lc), body: { force: true } })).status).toBe(200);
  await drainAlarms(lc.stub);
};
const view = async (lc: LiveCourse, q: Question) =>
  (await call('GET', `/activities/${q.id}/monitor?details=1`, { headers: await staff(lc) })).json<View>();
const rowOf = async (lc: LiveCourse, q: Question, s: TestUser) => (await view(lc, q)).students.find((r) => r.user_id === s.id);
const setWindow = async (lc: LiveCourse, q: Question, s: TestUser, body: Record<string, unknown>) => {
  expect(
    (await call('PUT', `/activities/${q.id}/windows/${s.id}`, { body: { reason: 'other', ...body }, headers: await staff(lc) })).status,
  ).toBe(200);
};
const stored = async (q: Question) =>
  (await d1.prepare(`SELECT count(*) AS n FROM exam_monitor_events WHERE activity_id = ?`).bind(q.id).first<{ n: number }>())?.n ?? 0;
async function csvOf(lc: LiveCourse, q: Question): Promise<string> {
  const job = await (
    await call('POST', `/courses/${lc.cid}/exports`, {
      body: { kind: 'exam_scores', params: { activity_id: q.id } },
      headers: await staff(lc),
    })
  ).json<{ id: string }>();
  expect(await processExport(env, job.id, 1)).toBe('done');
  const done = await d1.prepare(`SELECT r2_key FROM export_jobs WHERE id = ?`).bind(job.id).first<{ r2_key: string }>();
  return (await (await env.UNICOU_R2_EXPORTS.get(done?.r2_key ?? ''))?.text()) ?? '';
}

describe('beats: whether the monitoring data is complete', () => {
  it('a beat is no event: one row per paper, nothing in the feed or the cap, no Durable Object write, and data reads ok', async () => {
    const lc = await liveCourse(1);
    const [s = lc.teacher] = lc.students;
    const q = await openExam(lc);
    await start(s, q);
    const written = () =>
      runInDurableObject(lc.stub, (_i, state) => ({
        rows: state.storage.sql.exec<{ n: number }>(`SELECT total_changes() AS n`).one().n,
        events: state.storage.sql.exec<{ n: number }>(`SELECT count(*) AS n FROM events`).one().n,
      }));
    const before = await written();
    for (let i = 0; i < 3; i++) {
      advance(MIN);
      expect(await beat(s, q)).toMatchObject({ stored: 0 });
    }
    expect(await written()).toEqual(before);
    expect(await stored(q)).toBe(0);
    const rows = await d1.prepare(`SELECT * FROM exam_monitor_beats WHERE activity_id = ?`).bind(q.id).all();
    expect(rows.results).toHaveLength(1);
    const v = await view(lc, q);
    expect(v.events).toEqual([]);
    expect(v.students[0]).toMatchObject({ data: 'ok', gap_ms: 0, last_seen_at: clock(), signal_count: 0, suspicious_count: 0 });
  });

  it('over 3 minutes without a report is a gap, by the server’s clock, running ones included; it is never suspicious and ends at the hand-in', async () => {
    const lc = await liveCourse(1);
    const [s = lc.teacher] = lc.students;
    const q = await openExam(lc);
    await start(s, q);
    await beatsFor(s, q, 2);
    advance(3 * MIN);
    await beat(s, q); // three minutes: not over
    expect(await rowOf(lc, q, s)).toMatchObject({ data: 'ok', gap_ms: 0 });
    advance(5 * MIN);
    // Still running.
    expect(await rowOf(lc, q, s)).toMatchObject({ data: 'gaps', gap_ms: 5 * MIN });
    await beat(s, q);
    await beatsFor(s, q, 1);
    expect(await rowOf(lc, q, s)).toMatchObject({ data: 'gaps', gap_ms: 5 * MIN, suspicious_count: 0 });
    // Any accepted report is a sign of life: the four minutes are two of two.
    advance(2 * MIN);
    await report(s, q, [{ id: 'c', kind: 'clipboard', action: 'copy', at: 1 }]);
    advance(2 * MIN);
    await beat(s, q);
    expect(await rowOf(lc, q, s)).toMatchObject({ gap_ms: 5 * MIN });
    advance(4 * MIN);
    await handIn(s, q);
    advance(10 * MIN);
    expect(await rowOf(lc, q, s)).toMatchObject({ state: 'submitted', data: 'gaps', gap_ms: 9 * MIN });
    await close(lc, q);
    advance(10 * MIN);
    expect(await rowOf(lc, q, s)).toMatchObject({ data: 'gaps', gap_ms: 9 * MIN });
  });

  it('a beat that comes with a draft counts like one of its own: data, gaps and another device’s open leave', async () => {
    const lc = await liveCourse(2);
    const [s = lc.teacher, other = lc.teacher] = lc.students;
    const q = await openExam(lc);
    await start(s, q);
    let seq = 0;
    const draft = async (u: TestUser, exam: Question, device = 'd', over: Record<string, unknown> = {}) => {
      const r = await call('PUT', `/activities/${exam.id}/draft`, {
        body: { seq: ++seq, answers: [], beat: { device_id: device }, ...over },
        headers: await bearer(u),
      });
      expect(r.status, await r.clone().text()).toBe(200);
      return r.json<Record<string, unknown>>();
    };
    for (let i = 0; i < 3; i++) {
      advance(MIN);
      expect(await draft(s, q)).toEqual({ saved_at: clock(), seq, saved: 0, rejected: [], beat: true });
    }
    expect(await rowOf(lc, q, s)).toMatchObject({ data: 'ok', gap_ms: 0, last_seen_at: clock() });
    advance(5 * MIN);
    await draft(s, q);
    expect(await rowOf(lc, q, s)).toMatchObject({ data: 'gaps', gap_ms: 5 * MIN });
    expect((await view(lc, q)).events).toEqual([]);

    // Gone on another device: a draft from there ends the open leave, one from the device that left does not.
    await report(s, q, [{ id: 'a', kind: 'away', at: 1 }]);
    advance(20_000);
    await draft(s, q);
    expect((await view(lc, q)).summary.away_now).toBe(1);
    // Another device's newer draft stands: this one is stale, its beat still counts.
    expect(await draft(s, q, 'e', { base: null })).toMatchObject({ stale: true, beat: true });
    expect(await view(lc, q)).toMatchObject({
      summary: { away_now: 0 },
      events: [{ kind: 'leave', duration_ms: 20_000, suspicious: true }],
    });

    // Without `beat` nothing is reported; an exam without monitoring saves the draft and takes no beat.
    await start(other, q);
    const plain = await call('PUT', `/activities/${q.id}/draft`, { body: { seq: 1, answers: [] }, headers: await bearer(other) });
    expect(await plain.json()).not.toHaveProperty('beat');
    expect(await rowOf(lc, q, other)).toMatchObject({ last_seen_at: null });
    const free = await openExam(lc, { exam: { monitor: false } });
    await start(s, free);
    expect(await draft(s, free)).toEqual({ saved_at: clock(), seq, saved: 0, rejected: [] });
  });

  it('nothing at all for over 2 minutes is "none"; an App that sends no beats is "unknown"; a paper not started is neither', async () => {
    const lc = await liveCourse(3);
    const [silent = lc.teacher, old = lc.teacher, absent = lc.teacher] = lc.students;
    const q = await openExam(lc);
    await start(silent, q);
    await start(old, q);
    await report(old, q, [{ id: 'o', kind: 'open', at: 1 }]);
    const seen = clock();
    advance(2 * MIN);
    expect(await rowOf(lc, q, silent)).toMatchObject({ data: 'ok', last_seen_at: null });
    advance(20 * MIN);
    expect(await rowOf(lc, q, silent)).toMatchObject({ data: 'none', last_seen_at: null, suspicious_count: 0 });
    expect(await rowOf(lc, q, old)).toMatchObject({ data: 'unknown', gap_ms: 0, last_seen_at: seen, suspicious_count: 0 });
    expect(await rowOf(lc, q, absent)).toMatchObject({ state: 'not_entered', data: 'ok', gap_ms: 0 });
    await handIn(silent, q);
    await close(lc, q);
    expect(await rowOf(lc, q, silent)).toMatchObject({ data: 'none' });
  });

  it('counts only the student’s own time: to the class’s end, through an extension, and inside a make-up', async () => {
    const lc = await liveCourse(3);
    const [plain = lc.teacher, longer = lc.teacher, later = lc.teacher] = lc.students;
    const q = await openExam(lc, { duration_sec: 600 });
    const opened = clock();
    await setWindow(lc, q, longer, { extra_sec: 600 });
    await setWindow(lc, q, later, { makeup_starts_at: opened + 60 * MIN, makeup_ends_at: opened + 70 * MIN });
    for (const s of [plain, longer]) await start(s, q);
    for (const s of [plain, longer]) await beat(s, q);
    advance(15 * MIN);
    // The class's ten minutes are over; the extension runs until minute 20.
    expect(await rowOf(lc, q, plain)).toMatchObject({ gap_ms: 10 * MIN });
    expect(await rowOf(lc, q, longer)).toMatchObject({ gap_ms: 15 * MIN });
    await beat(longer, q);
    advance(4 * MIN);
    await beat(longer, q);
    await drainAlarms(lc.stub);
    advance(opened + 61 * MIN - clock());
    expect(await rowOf(lc, q, longer)).toMatchObject({ gap_ms: 19 * MIN });
    await start(later, q);
    await beat(later, q);
    advance(4 * MIN);
    await beat(later, q);
    expect(await rowOf(lc, q, later)).toMatchObject({ data: 'gaps', gap_ms: 4 * MIN });
    expect(await rowOf(lc, q, plain)).toMatchObject({ gap_ms: 10 * MIN });
    advance(30 * MIN);
    await drainAlarms(lc.stub);
    expect(await rowOf(lc, q, later)).toMatchObject({ gap_ms: 9 * MIN });
  });

  it('a hand-in whose own note was lost is noted by the next report, and nothing after it is a gap', async () => {
    const lc = await liveCourse(1);
    const [s = lc.teacher] = lc.students;
    const q = await openExam(lc, { allow_revise: true });
    await start(s, q);
    await beatsFor(s, q, 1);
    failD1((_op, sql) => sql.includes('exam_monitor_beats'));
    await handIn(s, q);
    healD1();
    await beat(s, q);
    advance(10 * MIN);
    // SDD §22.94: an exam is not revised, so nothing more is taken.
    expect(await errCode(await report(s, q, [{ id: 'late', kind: 'beat', at: 1 }]))).toBe('exam.errMonitorSubmitted');
    expect(await rowOf(lc, q, s)).toMatchObject({ state: 'submitted', data: 'ok', gap_ms: 0 });
  });
});

describe('a leave that did not come back', () => {
  it('is kept at once, shows as away now, and the return closes it, however often either is sent', async () => {
    const lc = await liveCourse(1);
    const [s = lc.teacher] = lc.students;
    const q = await openExam(lc);
    const { socket } = await connect(lc, lc.teacher);
    await hello(socket);
    if (socket === null) throw new Error('no socket');
    await start(s, q);
    advance(MIN);
    const away = [{ id: 'a', kind: 'away', at: 1000 }];
    expect(await (await report(s, q, away)).json()).toMatchObject({ stored: 0 });
    expect((await socket.next('monitor.away')).data).toMatchObject({ away: true });
    expect(await stored(q)).toBe(1);
    let v = await view(lc, q);
    expect(v.events).toEqual([]);
    expect(v.students[0]).toMatchObject({ away_since: clock(), leave_count: 0, away_ms: 0, suspicious_count: 0 });
    await report(s, q, away);
    await socket.next('monitor.away');
    expect(await stored(q)).toBe(1);

    advance(8000);
    const back = [{ id: 'l', kind: 'leave', left_at: 1000, returned_at: 9000 }];
    expect(await (await report(s, q, back)).json()).toMatchObject({ stored: 1 });
    expect((await socket.next('monitor.event')).data).toMatchObject({ event: { kind: 'leave', duration_ms: 8000, no_return: false } });
    expect((await socket.next('monitor.away')).data).toMatchObject({ away: false });
    expect(await (await report(s, q, back)).json()).toMatchObject({ stored: 0 });
    await report(s, q, away); // a late copy of the away
    expect(await stored(q)).toBe(1);
    v = await view(lc, q);
    expect(v.events).toHaveLength(1);
    expect(v.events[0]).toMatchObject({ duration_ms: 8000, suspicious: true, no_return: false, returned_at: 9000 });
    expect(v.students[0]).toMatchObject({ leave_count: 1, away_ms: 8000, suspicious_count: 1 });
    socket.ws.close();
  });

  it('a leave that arrives before its away leaves nothing open', async () => {
    const lc = await liveCourse(1);
    const [s = lc.teacher] = lc.students;
    const q = await openExam(lc);
    await start(s, q);
    advance(MIN);
    await report(s, q, [{ id: 'l', kind: 'leave', left_at: 1000, returned_at: 3000 }]);
    await report(s, q, [{ id: 'a', kind: 'away', at: 1000 }]);
    await report(s, q, [
      { id: 'a2', kind: 'away', at: 5000 },
      { id: 'l2', kind: 'leave', left_at: 5000, returned_at: 6000 },
    ]);
    expect(await stored(q)).toBe(2);
    await handIn(s, q);
    expect(await rowOf(lc, q, s)).toMatchObject({ leave_count: 2, away_ms: 3000, suspicious_count: 0 });
  });

  it('an away and its leave arriving together are one leave', async () => {
    const lc = await liveCourse(1);
    const [s = lc.teacher] = lc.students;
    const q = await openExam(lc);
    await start(s, q);
    advance(MIN); // a leave is never longer than the exam has been open
    for (let i = 0; i < 5; i++) {
      const at = 1000 + i * 100_000;
      await Promise.all([
        report(s, q, [{ id: `a${i}`, kind: 'away', at }]),
        report(s, q, [{ id: `l${i}`, kind: 'leave', left_at: at, returned_at: at + 2000 }]),
      ]);
    }
    advance(MIN);
    await handIn(s, q);
    expect(await rowOf(lc, q, s)).toMatchObject({ leave_count: 5, away_ms: 10_000, suspicious_count: 0 });
    expect((await view(lc, q)).events.filter((e) => e.no_return)).toEqual([]);
  });

  it('counts from the server’s receipt to the hand-in, or to the student’s end, with the 5 s rule', async () => {
    const lc = await liveCourse(3);
    const [a = lc.teacher, b = lc.teacher, c = lc.teacher] = lc.students;
    const q = await openExam(lc, { duration_sec: 600 });
    for (const s of [a, b, c]) await start(s, q);
    advance(5 * MIN);
    for (const s of [a, b]) await report(s, q, [{ id: 'a', kind: 'away', at: 1 }]);
    advance(2 * MIN);
    await handIn(a, q);
    await report(c, q, [{ id: 'a', kind: 'away', at: 1 }]);
    advance(3000);
    await handIn(c, q);
    let v = await view(lc, q);
    const of = (s: TestUser) => v.students.find((r) => r.user_id === s.id);
    expect(v.events.find((e) => e.user_id === a.id)).toMatchObject({
      kind: 'leave',
      no_return: true,
      duration_ms: 2 * MIN,
      suspicious: true,
      returned_at: null,
    });
    expect(of(a)).toMatchObject({ leave_count: 1, away_ms: 2 * MIN, suspicious_count: 1, away_since: null });
    expect(v.events.find((e) => e.user_id === c.id)).toMatchObject({ no_return: true, duration_ms: 3000, suspicious: false });
    expect(of(b)).toMatchObject({ leave_count: 0, suspicious_count: 0 });
    expect(of(b)?.away_since).not.toBeNull();
    await drainAlarms(lc.stub);
    v = await view(lc, q);
    expect(of(b)).toMatchObject({ leave_count: 1, away_ms: 5 * MIN, suspicious_count: 1 });
    expect(v.summary.suspicious).toBe(2);
    const csv = await csvOf(lc, q);
    expect(csv).toContain('離開後未返回 1');
    expect(csv).toMatch(/,1,1,300,/);
  });

  it('the cap never loses the return of a leave it holds', async () => {
    const lc = await liveCourse(1);
    const [s = lc.teacher] = lc.students;
    const q = await openExam(lc);
    await start(s, q);
    advance(MIN);
    await report(s, q, [{ id: 'a', kind: 'away', at: 1000 }]);
    await d1
      .prepare(
        `INSERT INTO exam_monitor_signals (activity_id, run_no, user_id, kind, client_id, received_at)
         SELECT ?, 1, ?, 'blur', 'x' || g, ?::bigint FROM generate_series(1, ?::int) g`,
      )
      .bind(q.id, s.id, clock(), POLICY.EXAM_MONITOR_MAX_PER_USER)
      .run();
    const r = await report(s, q, [
      { id: 'other', kind: 'leave', left_at: 10, returned_at: 20 },
      { id: 'l', kind: 'leave', left_at: 1000, returned_at: 4000 },
    ]);
    expect(await r.json()).toMatchObject({ stored: 1 });
    expect(await rowOf(lc, q, s)).toMatchObject({ leave_count: 1, away_ms: 3000 });
  });

  it('opening the paper again on that device is a return too; its own report still corrects the length', async () => {
    const lc = await liveCourse(1);
    const [s = lc.teacher] = lc.students;
    const q = await openExam(lc);
    await start(s, q);
    await report(s, q, [{ id: 'o', kind: 'open', at: 500 }]);
    advance(MIN);
    await report(s, q, [{ id: 'a', kind: 'away', at: 1000 }]);
    // An open from before the leave, sent again, is none.
    await report(s, q, [{ id: 'o', kind: 'open', at: 500 }]);
    expect((await rowOf(lc, q, s))?.away_since).not.toBeNull();
    advance(20_000);
    await report(s, q, [{ id: 'o2', kind: 'open', at: 21_000 }]);
    expect(await rowOf(lc, q, s)).toMatchObject({ away_since: null, leave_count: 1, away_ms: 20_000 });
    advance(30 * MIN);
    await handIn(s, q);
    let v = await view(lc, q);
    expect(v.events.filter((e) => e.kind === 'leave')).toHaveLength(1);
    expect(v.events.find((e) => e.kind === 'leave')).toMatchObject({ no_return: false, duration_ms: 20_000 });
    await report(s, q, [{ id: 'l', kind: 'leave', left_at: 1000, returned_at: 5000 }]);
    v = await view(lc, q);
    expect(v.students[0]).toMatchObject({ leave_count: 1, away_ms: 4000, suspicious_count: 0 });
  });
});

describe('two devices, two tabs, a lost return', () => {
  it('a beat or an open from another device ends the leave there and then', async () => {
    const lc = await liveCourse(2);
    const [a = lc.teacher, b = lc.teacher] = lc.students;
    const q = await openExam(lc);
    const { socket } = await connect(lc, lc.teacher);
    await hello(socket);
    if (socket === null) throw new Error('no socket');
    for (const s of [a, b]) await start(s, q);
    advance(MIN);
    for (const s of [a, b]) {
      await report(s, q, [{ id: 'o', kind: 'open', at: 1 }], 'laptop');
      await report(s, q, [{ id: 'away', kind: 'away', at: 1000 }], 'phone');
      await socket.next('monitor.away');
    }
    // A beat of the device that is away says nothing: some timers run on in the background.
    await report(a, q, [{ id: 'b0', kind: 'beat', at: 1 }], 'phone');
    expect((await rowOf(lc, q, a))?.away_since).not.toBeNull();
    advance(20_000);
    await report(a, q, [{ id: 'b1', kind: 'beat', at: 1 }], 'laptop');
    await report(b, q, [{ id: 'o2', kind: 'open', at: 1 }], 'laptop');
    for (const s of [a, b]) {
      expect((await socket.next('monitor.away')).data).toMatchObject({ user_id: s.id, away: false });
      const pushed = (await socket.next('monitor.event')).data as { event: Event };
      expect(pushed.event).toMatchObject({ user_id: s.id, kind: 'leave', duration_ms: 20_000, suspicious: true });
      expect(await rowOf(lc, q, s)).toMatchObject({ away_since: null, leave_count: 1, away_ms: 20_000 });
    }
    // Twenty minutes on the laptop are no leave, also when the phone comes back and reports its own.
    for (let i = 0; i < 20; i++) {
      advance(MIN);
      await report(a, q, [{ id: `c${i}`, kind: 'beat', at: 1 }], 'laptop');
    }
    await report(a, q, [{ id: 'l', kind: 'leave', left_at: 1000, returned_at: 1000 + 20 * MIN }], 'phone');
    expect(await rowOf(lc, q, a)).toMatchObject({ leave_count: 1, away_ms: 20_000 });
    // A shorter one is the truth.
    await report(a, q, [{ id: 'l9', kind: 'leave', left_at: 1000, returned_at: 4000 }], 'phone');
    expect(await rowOf(lc, q, a)).toMatchObject({ leave_count: 1, away_ms: 3000 });
    await handIn(a, q);
    expect((await view(lc, q)).events.filter((e) => e.user_id === a.id && e.kind === 'leave')).toHaveLength(1);
    socket.ws.close();
  });

  it('two devices away do not end each other’s leave with their beats, and nothing after the hand-in does', async () => {
    const lc = await liveCourse(1);
    const [s = lc.teacher] = lc.students;
    const q = await openExam(lc, { allow_revise: true });
    await start(s, q);
    advance(MIN);
    await report(s, q, [{ id: 'a', kind: 'away', at: 1000 }], 'phone');
    await report(s, q, [{ id: 'a', kind: 'away', at: 1000 }], 'laptop');
    advance(4000);
    for (const d of ['phone', 'laptop']) await report(s, q, [{ id: `b${d}`, kind: 'beat', at: 1 }], d);
    expect(await rowOf(lc, q, s)).toMatchObject({ leave_count: 0 });
    await handIn(s, q);
    advance(10 * MIN);
    await report(s, q, [{ id: 'z', kind: 'open', at: 700_000 }], 'tablet');
    const leaves = (await view(lc, q)).events.filter((e) => e.kind === 'leave');
    expect(leaves.map((e) => [e.no_return, e.duration_ms])).toEqual([
      [true, 4000],
      [true, 4000],
    ]);
  });

  it('the same leave finished by two tabs is one, with the longer length, in any order and at once', async () => {
    const lc = await liveCourse(1);
    const [s = lc.teacher] = lc.students;
    const q = await openExam(lc);
    await start(s, q);
    advance(10 * MIN);
    const leave = (id: string, at: number, ms: number) => [{ id, kind: 'leave', left_at: at, returned_at: at + ms }];
    await report(s, q, leave('x1', 1000, 3000));
    await report(s, q, leave('x2', 1000, 8000));
    await report(s, q, leave('y1', 100_000, 8000));
    await report(s, q, leave('y2', 100_000, 3000));
    await Promise.all([report(s, q, leave('z1', 200_000, 8000)), report(s, q, leave('z2', 200_000, 3000))]);
    await report(s, q, [...leave('w1', 300_000, 3000), ...leave('w2', 300_000, 8000)]);
    expect(await rowOf(lc, q, s)).toMatchObject({ leave_count: 4, away_ms: 32_000, suspicious_count: 4 });
    // Another device's leave of the same moment is its own.
    await report(s, q, leave('v', 1000, 2000), 'other');
    expect(await rowOf(lc, q, s)).toMatchObject({ leave_count: 5, away_ms: 34_000 });
  });

  it('a lost return followed by a later leave of that device counts once, without a length, and is not suspicious', async () => {
    const lc = await liveCourse(1);
    const [s = lc.teacher] = lc.students;
    const q = await openExam(lc);
    await start(s, q);
    advance(MIN);
    await report(s, q, [{ id: 'a1', kind: 'away', at: 1000 }]);
    advance(10 * MIN);
    await report(s, q, [{ id: 'l2', kind: 'leave', left_at: 500_000, returned_at: 502_000 }]);
    const v = await view(lc, q);
    expect(v.students[0]).toMatchObject({ leave_count: 2, away_ms: 2000, suspicious_count: 0, away_since: null });
    expect(v.events.filter((e) => e.duration_ms === null)).toEqual([
      expect.objectContaining({ kind: 'leave', no_return: false, suspicious: false }),
    ]);
    await handIn(s, q);
    expect(await rowOf(lc, q, s)).toMatchObject({ leave_count: 2, away_ms: 2000, suspicious_count: 0 });
  });
});

describe('what is taken from whom', () => {
  it('a student without a paper is answered and nothing is stored; another run is refused', async () => {
    const lc = await liveCourse(1);
    const [s = lc.teacher] = lc.students;
    const q = await openExam(lc);
    const events = [
      { id: 'o', kind: 'open', at: 1 },
      { id: 'b', kind: 'beat', at: 1 },
      { id: 'a', kind: 'away', at: 1 },
      { id: 'p', kind: 'clipboard', action: 'paste', at: 1 },
    ];
    const rows = async () => {
      const of = async (t: string) =>
        Number((await d1.prepare(`SELECT count(*) AS n FROM ${t} WHERE activity_id = ?`).bind(q.id).first<{ n: number }>())?.n);
      return [await of('exam_monitor_events'), await of('exam_monitor_signals'), await of('exam_monitor_beats')];
    };
    for (const list of [events, [events[1] ?? {}]]) {
      const res = await report(s, q, list);
      expect(res.status).toBe(200);
      expect(await res.json()).toMatchObject({ stored: 0 });
    }
    expect(await rows()).toEqual([0, 0, 0]);
    expect(await rowOf(lc, q, s)).toMatchObject({ state: 'not_entered', away_since: null });

    await start(s, q);
    const body = (run_no: number) => ({ device_id: 'd', run_no, events });
    const send = async (run: number) => call('POST', `/activities/${q.id}/monitor-events`, { body: body(run), headers: await bearer(s) });
    const stale = await send(2);
    expect(stale.status).toBe(409);
    expect(await errCode(stale)).toBe('exam.errStaleRun');
    expect(await rows()).toEqual([0, 0, 0]);
    expect((await send(1)).status).toBe(200);
    expect(await rows()).toEqual([2, 1, 1]);
  });

  it('the feed names kinds an older staff App does not know, and leaves without a length, only with details=1', async () => {
    const lc = await liveCourse(1);
    const [s = lc.teacher] = lc.students;
    const q = await openExam(lc);
    await start(s, q);
    advance(10 * MIN);
    await report(s, q, [{ id: 'a1', kind: 'away', at: 1000 }]);
    await report(s, q, [
      { id: 'l2', kind: 'leave', left_at: 500_000, returned_at: 502_000 },
      { id: 'n', kind: 'no_fullscreen', at: 1, duration_ms: 7000 },
      { id: 'k', kind: 'picker', at: 1, duration_ms: 9000, count: 2 },
      { id: 'b', kind: 'blur', at: 1 },
    ]);
    const all = await view(lc, q);
    expect(all.events.map((e) => e.kind).sort()).toEqual(['blur', 'leave', 'leave', 'no_fullscreen', 'picker']);
    expect(all.events.find((e) => e.kind === 'picker')).toMatchObject({ duration_ms: 9000, suspicious: false });
    expect(all.students[0]).toMatchObject({ picker_ms: 9000, no_fullscreen_ms: 7000, signal_count: 2, suspicious_count: 0 });
    const old = await (await call('GET', `/activities/${q.id}/monitor`, { headers: await staff(lc) })).json<View>();
    expect(old.events.map((e) => [e.kind, e.duration_ms])).toEqual(
      expect.arrayContaining([
        ['blur', null],
        ['leave', 2000],
      ]),
    );
    expect(old.events).toHaveLength(2);
    expect(old.students).toEqual(all.students);
  });
});

describe('signals with a length, their own paper, full screen', () => {
  it('blur and time out of full screen have lengths and are not suspicious; an internal paste is not either', async () => {
    const lc = await liveCourse(1);
    const [s = lc.teacher] = lc.students;
    const q = await openExam(lc);
    await start(s, q);
    advance(10 * MIN);
    const r = await report(s, q, [
      { id: 'b1', kind: 'blur', at: 1, count: 2, duration_ms: 12_000 },
      { id: 'b2', kind: 'blur', at: 2 },
      { id: 'n1', kind: 'no_fullscreen', at: 3, duration_ms: 30_000 },
      { id: 'n2', kind: 'no_fullscreen', at: 4, action: 'unsupported' },
      { id: 'p1', kind: 'clipboard', action: 'paste', at: 5, internal: true },
      { id: 'p2', kind: 'clipboard', action: 'paste', at: 6 },
      { id: 'b3', kind: 'blur', at: 7, duration_ms: 3_600_000 },
    ]);
    expect(await r.json()).toMatchObject({ stored: 7 });
    const v = await view(lc, q);
    const e = (kind: string, action: string | null, internal = false) =>
      v.events.find((x) => x.kind === kind && x.action === action && x.internal === internal);
    expect(
      v.events
        .filter((x) => x.kind === 'blur')
        .map((x) => x.duration_ms)
        .sort(),
    ).toEqual([12_000, 10 * MIN, null].sort());
    expect(v.events.filter((x) => x.kind === 'blur').some((x) => x.suspicious)).toBe(false);
    expect(e('no_fullscreen', null)).toMatchObject({ duration_ms: 30_000, suspicious: false });
    expect(e('no_fullscreen', 'unsupported')).toMatchObject({ duration_ms: null, suspicious: false });
    expect(e('clipboard', 'paste', true)).toMatchObject({ suspicious: false });
    expect(e('clipboard', 'paste')).toMatchObject({ suspicious: true });
    expect(v.students[0]).toMatchObject({
      blur_ms: 12_000 + 10 * MIN,
      no_fullscreen_ms: 30_000,
      fullscreen_unsupported: true,
      suspicious_count: 1,
      signal_count: 6,
    });
  });

  it('validates: each addition only where it belongs', async () => {
    const lc = await liveCourse(1);
    const [s = lc.teacher] = lc.students;
    const q = await openExam(lc);
    for (const e of [
      { kind: 'no_fullscreen', at: 1 },
      { kind: 'no_fullscreen', at: 1, action: 'unsupported', duration_ms: 1 },
      { kind: 'no_fullscreen', at: 1, action: 'paste' },
      { kind: 'blur', at: 1, action: 'unsupported' },
      { kind: 'clipboard', at: 1, action: 'unsupported' },
      { kind: 'clipboard', at: 1, action: 'copy', internal: true },
      { kind: 'clipboard', at: 1, action: 'paste', internal: false },
      { kind: 'fullscreen_exit', at: 1, duration_ms: 5 },
      { kind: 'picker', at: 1 },
      { kind: 'picker', at: 1, duration_ms: 1, action: 'paste' },
      { kind: 'blur', at: 1, duration_ms: -1 },
      { kind: 'blur', at: 1, after_submit: false },
      { kind: 'beat' },
      { kind: 'beat', at: 1, after_submit: true },
      { kind: 'away', at: 1, after_submit: true },
    ]) {
      const r = await report(s, q, [{ id: 'x', ...e }]);
      expect(r.status, JSON.stringify(e)).toBe(400);
    }
  });

  it('after_submit is honoured only once the paper is handed in, and never for a leave that began before', async () => {
    const lc = await liveCourse(1);
    const [s = lc.teacher] = lc.students;
    const q = await openExam(lc, { allow_revise: true });
    await start(s, q);
    advance(5 * MIN);
    // Not handed in: the claim is ignored.
    await report(s, q, [
      { id: 'p1', kind: 'clipboard', action: 'paste', at: 1, after_submit: true },
      { id: 'l1', kind: 'leave', left_at: 0, returned_at: 9000, after_submit: true },
      { id: 'a', kind: 'away', at: 50_000 },
    ]);
    expect(await rowOf(lc, q, s)).toMatchObject({ suspicious_count: 2 });
    advance(MIN);
    await handIn(s, q);
    advance(MIN);
    // Left before the hand-in, and one as long as reaching back before it.
    await report(s, q, [
      { id: 'l2', kind: 'leave', left_at: 50_000, returned_at: 170_000, after_submit: true },
      { id: 'l3', kind: 'leave', left_at: 60_000, returned_at: 150_000, after_submit: true },
    ]);
    expect(await rowOf(lc, q, s)).toMatchObject({ suspicious_count: 4, leave_count: 3 });
    // Really after it: shown, marked, never suspicious, in no total.
    await report(s, q, [
      { id: 'l4', kind: 'leave', left_at: 200_000, returned_at: 230_000, after_submit: true },
      { id: 'p2', kind: 'clipboard', action: 'paste', at: 1, after_submit: true },
      { id: 'f', kind: 'fullscreen_exit', at: 1, after_submit: true },
      { id: 'b', kind: 'blur', at: 1, duration_ms: 7000, after_submit: true },
      { id: 'nf', kind: 'no_fullscreen', at: 1, duration_ms: 6000, after_submit: true },
      { id: 'pk', kind: 'picker', at: 1, duration_ms: 5000, after_submit: true },
    ]);
    const v = await view(lc, q);
    expect(v.students[0]).toMatchObject({
      suspicious_count: 4,
      leave_count: 3,
      signal_count: 1,
      blur_ms: 0,
      no_fullscreen_ms: 0,
      picker_ms: 0,
    });
    expect(v.students[0]?.after_submit).toEqual({ leave_count: 1, away_ms: 30_000, signal_count: 4, no_fullscreen_ms: 6000 });
    const after = v.events.filter((e) => e.after_submit);
    expect(after.map((e) => e.kind).sort()).toEqual(['blur', 'clipboard', 'fullscreen_exit', 'leave', 'no_fullscreen', 'picker']);
    expect(after.some((e) => e.suspicious)).toBe(false);
    // Without the mark today's rules stay.
    await report(s, q, [{ id: 'p3', kind: 'clipboard', action: 'paste', at: 1 }]);
    expect(await rowOf(lc, q, s)).toMatchObject({ suspicious_count: 5 });
    // Away while revising opens no leave.
    const rows = await stored(q);
    await report(s, q, [{ id: 'a9', kind: 'away', at: 900_000 }]);
    expect(await stored(q)).toBe(rows);
    await close(lc, q);
    const csv = await csvOf(lc, q);
    expect(csv).toContain('監控資料,交卷後離開次數,交卷後離開秒數,交卷後其他紀錄數,交卷後不在全螢幕秒數');
    expect(csv).toMatch(/,1,30,4,6\r?\n/);
  });

  it('the export names lengths, internal pastes and missing data, in both languages', async () => {
    const lc = await liveCourse(4);
    const [s = lc.teacher, silent = lc.teacher, gap = lc.teacher, old = lc.teacher] = lc.students;
    const q = await openExam(lc);
    for (const u of [s, silent, gap, old]) await start(u, q);
    await beat(gap, q);
    await beat(s, q);
    advance(2 * MIN);
    await report(s, q, [
      { id: 'b', kind: 'blur', at: 1, duration_ms: 12_000 },
      { id: 'n', kind: 'no_fullscreen', at: 3, duration_ms: 30_000 },
      { id: 'u', kind: 'no_fullscreen', at: 4, action: 'unsupported' },
      { id: 'p', kind: 'clipboard', action: 'paste', at: 5, internal: true, count: 2 },
      { id: 'q', kind: 'clipboard', action: 'paste', at: 6 },
      { id: 'k', kind: 'picker', at: 7, duration_ms: 9000 },
    ]);
    await report(old, q, [{ id: 'o', kind: 'blur', at: 1 }]);
    advance(2 * MIN);
    await close(lc, q);
    const zh = await csvOf(lc, q);
    expect(zh).toContain('監控資料');
    expect(zh).toContain(
      '貼上 1、貼上本卷內複製的內容 2、失焦 1（12 秒）、未在全螢幕 1（30 秒）、瀏覽器不支援全螢幕、使用檔案或相機選擇器 1（9 秒）,完整,0,0,0,0',
    );
    expect(zh).toContain('無監控資料');
    expect(zh).toContain('缺少 4 分鐘');
    expect(zh).toMatch(/失焦 1,App 未回報/);
    await d1.prepare(`UPDATE users SET locale = 'en' WHERE id = ?`).bind(lc.teacher.id).run();
    const en = await csvOf(lc, q);
    expect(en).toContain('Monitoring data');
    expect(en).toContain(
      '"Paste 1, Paste of text copied on this paper 2, Lost focus 1 (12 s), Not in full screen 1 (30 s), Browser has no full screen, Used the file or camera picker 1 (9 s)",Complete,0,0,0,0',
    );
    for (const text of ['No monitoring data', '4 min missing', 'Not reported by the app']) expect(en).toContain(text);
  });
});

it('a student’s own data export has all of it', async () => {
  const lc = await liveCourse(1);
  const [s = lc.teacher] = lc.students;
  const q = await openExam(lc);
  await start(s, q);
  advance(MIN);
  const seen = clock();
  await beat(s, q);
  await report(s, q, [
    { id: 'l', kind: 'leave', left_at: 0, returned_at: 9000 },
    { id: 'p', kind: 'clipboard', action: 'paste', at: 1, internal: true },
    { id: 'b', kind: 'blur', at: 1, duration_ms: 7000 },
  ]);
  await close(lc, q);
  const res = await call('POST', '/me/data-export', { headers: await bearer(s) });
  expect(res.status).toBe(200);
  const mine = await res.json<Record<string, Record<string, unknown>[]>>();
  expect(mine.exam_monitor_data).toEqual([{ activity_id: q.id, first_seen_at: seen, last_seen_at: seen, gap_ms: 0, handed_in_at: null }]);
  expect(mine.exam_monitor_events).toEqual([expect.objectContaining({ kind: 'leave', duration_ms: 9000, after_submit: false })]);
  const signals = mine.exam_monitor_signals ?? [];
  expect(signals.find((x) => x.kind === 'clipboard')).toMatchObject({ internal: true, suspicious: false });
  expect(signals.find((x) => x.kind === 'blur')).toMatchObject({ duration_ms: 7000, internal: false });
});

it('an App without any of this gets the answers it always had', async () => {
  const lc = await liveCourse(1);
  const [s = lc.teacher] = lc.students;
  const q = await openExam(lc);
  await start(s, q);
  advance(MIN);
  await report(s, q, [
    { id: 'l', kind: 'leave', left_at: 0, returned_at: 9000 },
    { id: 'p', kind: 'clipboard', action: 'paste', at: 1 },
    { id: 'b', kind: 'blur', at: 1 },
  ]);
  await handIn(s, q);
  await report(s, q, [{ id: 'l2', kind: 'leave', left_at: 10_000, returned_at: 19_000 }]);
  expect(await rowOf(lc, q, s)).toMatchObject({ data: 'unknown', suspicious_count: 3, leave_count: 2, away_ms: 18_000, signal_count: 2 });
  advance(2 * MIN);
  expect(await errCode(await report(s, q, [{ id: 'z', kind: 'blur', at: 1 }]))).toBe('exam.errMonitorSubmitted');
});
