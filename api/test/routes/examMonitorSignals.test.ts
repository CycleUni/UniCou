import { d1 } from '../pg';
/**
 * Proctoring signals other than a leave (migration 0001_init.sql; SDD §22.28 / §22.30): clipboard use, leaving the full screen,
 * a blurred window and the native App's split screen / screenshot / recording. They go through the monitor's one
 * endpoint (batched and folded by the App, idempotent, only while the paper is open), are never pushed live (no Durable
 * Object write: staff see them on their next reload), and the SEB page's standard level is the monitor's switch.
 */
import { env } from 'cloudflare:workers';
import { evictDurableObject, runInDurableObject } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';
import { POLICY } from '../../src/lib/policy';
import { processExport } from '../../src/services/exports/exports';
import { call, errCode, fakeQueue, testEnv } from '../helpers/app';
import { bearer, type TestUser } from '../helpers/fixtures';
import {
  advance,
  clock,
  connect,
  drainAlarms,
  failD1,
  hello,
  liveCourse,
  playQuestion,
  unitPhase,
  type LiveCourse,
  type Question,
} from '../helpers/live';

const ITEMS = [{ type: 'single', prompt: 'Q', points: 1, options: [{ label: 'a', is_correct: true }, { label: 'b' }] }];

async function createExam(lc: LiveCourse, exam?: Record<string, unknown>) {
  const res = await call('POST', `/courses/${lc.cid}/activities`, {
    body: { kind: 'exam', title: 'Quiz', items: ITEMS, ...(exam ? { exam } : {}) },
    headers: lc.staffHeaders,
  });
  expect(res.status).toBe(201);
  return res.json<{ id: string; rev: number; exam: { monitor: boolean; monitor_fullscreen: boolean } }>();
}

async function openExam(lc: LiveCourse): Promise<{ id: string }> {
  const q = await createExam(lc, { monitor: true });
  await playQuestion(lc, q as unknown as Question);
  advance(60_000);
  return q;
}

/** As the App does: the paper is open (reading it starts it) before anything is reported. */
const report = async (s: TestUser, aid: string, body: Record<string, unknown>) => {
  await call('GET', `/activities/${aid}`, { headers: await bearer(s) });
  return call('POST', `/activities/${aid}/monitor-events`, { body, headers: await bearer(s) });
};

interface Feed {
  students: { user_id: string; suspicious_count: number; leave_count: number; signal_count: number }[];
  summary: { suspicious: number };
  events: { id: string; kind: string; action: string | null; count: number | null; suspicious: boolean; picker: boolean }[];
}
const view = async (lc: LiveCourse, aid: string) =>
  (await call('GET', `/activities/${aid}/monitor`, { headers: lc.staffHeaders })).json<Feed>();

describe('proctoring signals (0154)', () => {
  it('stores each kind once per client id, marks only paste / full screen / native kinds suspicious, pushes none', async () => {
    const lc = await liveCourse(1);
    const [s1 = lc.teacher] = lc.students;
    const q = await openExam(lc);
    const { socket } = await connect(lc, lc.teacher);
    await hello(socket);
    if (socket === null) throw new Error('no socket');

    const quiet = {
      device_id: 'd',
      client: 'web',
      events: [
        { id: 'b1', kind: 'blur', at: 1 },
        { id: 'c1', kind: 'clipboard', action: 'copy', at: 2, count: 3 },
        { id: 'c2', kind: 'clipboard', action: 'cut', at: 3 },
      ],
    };
    let res = await report(s1, q.id, quiet);
    expect(res.status).toBe(200);
    expect(await res.json()).toMatchObject({ stored: 3 });
    // A resent batch counts once.
    expect(await (await report(s1, q.id, quiet)).json()).toMatchObject({ stored: 0 });

    res = await report(s1, q.id, {
      device_id: 'd',
      events: [
        { id: 'p1', kind: 'clipboard', action: 'paste', at: 4, count: 2 },
        { id: 'f1', kind: 'fullscreen_exit', at: 5 },
        { id: 'n1', kind: 'multi_window', at: 6 },
        { id: 'n2', kind: 'screenshot', at: 7 },
        { id: 'n3', kind: 'recording', at: 8 },
      ],
    });
    expect(await res.json()).toMatchObject({ stored: 5 });
    // Suspicious or not, a signal costs no Durable Object write: a leave right after is the first push.
    await report(s1, q.id, { device_id: 'd', events: [{ id: 'l1', kind: 'leave', left_at: 10, returned_at: 20 }] });
    const pushed = await socket.next('monitor.event');
    expect(pushed.data).toMatchObject({ activity_id: q.id, event: { kind: 'leave' } });
    expect(socket.messages.filter((m) => m.type === 'monitor.event')).toHaveLength(1);

    const v = await view(lc, q.id);
    expect(v.events).toHaveLength(9);
    const byKind = Object.fromEntries(v.events.map((e) => [`${e.kind}${e.action ? `:${e.action}` : ''}`, e]));
    expect(byKind['clipboard:paste']).toMatchObject({ suspicious: true, count: 2 });
    expect(byKind['clipboard:copy']).toMatchObject({ suspicious: false, count: 3 });
    expect(byKind['clipboard:cut']).toMatchObject({ suspicious: false, count: 1 });
    expect(byKind.blur).toMatchObject({ suspicious: false });
    for (const k of ['fullscreen_exit', 'multi_window', 'screenshot', 'recording']) expect(byKind[k]).toMatchObject({ suspicious: true });
    // A suspicious signal is a suspicious event; none is a leave.
    expect(v.students[0]).toMatchObject({ user_id: s1.id, suspicious_count: 5, leave_count: 1, signal_count: 8 });
    expect(v.summary.suspicious).toBe(5);
    socket.ws.close();
  });

  it('a long leave that began in UniCou’s own picker keeps its mark', async () => {
    const lc = await liveCourse(1);
    const [s1 = lc.teacher] = lc.students;
    const q = await openExam(lc);
    await report(s1, q.id, {
      device_id: 'd',
      events: [{ id: 'l', kind: 'leave', left_at: 0, returned_at: 50_000, picker: true }],
    });
    const v = await view(lc, q.id);
    expect(v.events[0]).toMatchObject({ kind: 'leave', picker: true, suspicious: true });
  });

  it('validates: clipboard needs its action, nothing else takes one; unknown kinds and counts out of range are refused', async () => {
    const lc = await liveCourse(1);
    const [s1 = lc.teacher] = lc.students;
    const q = await openExam(lc);
    for (const e of [
      { id: 'x', kind: 'clipboard', at: 1 },
      { id: 'x', kind: 'blur', action: 'paste', at: 1 },
      { id: 'x', kind: 'context_menu', at: 1 },
      { id: 'x', kind: 'blur', at: 1, count: 0 },
      { id: 'x', kind: 'leave', left_at: 0, returned_at: 1, picker: false },
    ]) {
      const r = await report(s1, q.id, { device_id: 'd', events: [e] });
      expect(r.status, JSON.stringify(e)).toBe(400);
    }
  });

  it('the cap counts signals too, and the export lists them next to the leaves', async () => {
    const lc = await liveCourse(1);
    const [s1 = lc.teacher] = lc.students;
    const q = await openExam(lc);
    await report(s1, q.id, {
      device_id: 'd',
      events: [
        { id: 'p', kind: 'clipboard', action: 'paste', at: 1, count: 2 },
        { id: 'b', kind: 'blur', at: 2 },
        { id: 'f', kind: 'fullscreen_exit', at: 3 },
      ],
    });
    expect((await call('POST', `/activities/${q.id}/close`, { headers: lc.staffHeaders })).status).toBe(200);
    await drainAlarms(lc.stub);
    const job = await (
      await call('POST', `/courses/${lc.cid}/exports`, {
        body: { kind: 'exam_scores', params: { activity_id: q.id } },
        headers: lc.staffHeaders,
        env: testEnv({ UNICOU_EXPORT_QUEUE: fakeQueue().queue }),
      })
    ).json<{ id: string }>();
    expect(await processExport(env, job.id, 1)).toBe('done');
    const done = await d1.prepare(`SELECT r2_key FROM export_jobs WHERE id = ?`).bind(job.id).first<{ r2_key: string }>();
    const csv = (await (await env.UNICOU_R2_EXPORTS.get(done?.r2_key ?? ''))?.text()) ?? '';
    expect(csv).toContain('其他紀錄');
    expect(csv).toContain('貼上 2、離開全螢幕 1、失焦 1');
  });
});

describe('records of the exam page protection', () => {
  const responsesOf = async (lc: LiveCourse, aid: string) =>
    (
      await (
        await call('GET', `/activities/${aid}/responses`, { headers: lc.staffHeaders })
      ).json<{ results: { user_id: string; item_id: string; active_ms: number | null; changes: number | null }[] }>()
    ).results;

  async function setup() {
    const lc = await liveCourse(1);
    const [s1 = lc.teacher] = lc.students;
    const q = await openExam(lc);
    const paper = await (
      await call('GET', `/activities/${q.id}`, { headers: await bearer(s1) })
    ).json<{ items: { id: string; options: { id: string }[] }[] }>();
    return { lc, s1, q, item: paper.items[0]?.id ?? '', option: paper.items[0]?.options[0]?.id ?? '' };
  }
  const items = (id: string, item: string, ms: number, changes: number) => ({
    id,
    kind: 'items',
    at: 1,
    items: [{ item_id: item, ms, changes }],
  });
  const handIn = async (s: TestUser, aid: string, item: string, option: string) => {
    const res = await call('POST', `/activities/${aid}/submission`, {
      body: { answers: [{ item_id: item, answer: { options: [option] } }] },
      headers: { ...(await bearer(s)), 'Idempotency-Key': crypto.randomUUID() },
    });
    expect(res.status).toBe(200);
  };

  it('print and a drop are suspicious; several screens and an own drop are not', async () => {
    const lc = await liveCourse(1);
    const [s1 = lc.teacher] = lc.students;
    const q = await openExam(lc);
    const res = await report(s1, q.id, {
      device_id: 'd',
      events: [
        { id: 'p', kind: 'print', at: 1 },
        { id: 'd1', kind: 'clipboard', action: 'drop', at: 2 },
        { id: 'd2', kind: 'clipboard', action: 'drop', at: 3, internal: true },
        { id: 'm', kind: 'multi_screen', at: 4 },
      ],
    });
    expect(await res.json()).toMatchObject({ stored: 4 });
    const rows = await d1
      .prepare(`SELECT client_id, suspicious FROM exam_monitor_signals WHERE activity_id = ? ORDER BY id`)
      .bind(q.id)
      .all<{ client_id: string; suspicious: number }>();
    expect(rows.results.map((r) => [r.client_id, r.suspicious])).toEqual([
      ['p', 1],
      ['d1', 1],
      ['d2', 0],
      ['m', 0],
    ]);
    const bad = await report(s1, q.id, { device_id: 'd', events: [{ id: 'x', kind: 'print', at: 1, duration_ms: 5 }] });
    expect(bad.status).toBe(400);
  });

  it('per-question activity keeps the highest total of a device', async () => {
    const { lc, s1, q, item, option } = await setup();
    const before = await view(lc, q.id);
    for (const [id, device, ms, changes] of [
      ['a', 'dev-a', 5000, 2],
      ['b', 'dev-a', 3000, 1],
      ['c', 'dev-a', 9000, 3],
      ['d', 'dev-b', 1000, 1],
    ] as const) {
      const res = await report(s1, q.id, { device_id: device, events: [items(id, item, ms, changes)] });
      expect(res.status).toBe(200);
      expect(await res.json()).toMatchObject({ stored: 0 });
    }
    const after = await view(lc, q.id);
    expect(after.events).toEqual(before.events);
    expect(after.students[0]?.signal_count).toBe(0);
    await handIn(s1, q.id, item, option);
    expect(await responsesOf(lc, q.id)).toEqual([expect.objectContaining({ item_id: item, active_ms: 10_000, changes: 4 })]);
  });

  it('activity does not count towards the cap', async () => {
    const { lc, s1, q, item, option } = await setup();
    await d1
      .prepare(
        `INSERT INTO exam_monitor_signals (activity_id, run_no, user_id, kind, client_id, device_id, at, count, suspicious, received_at)
         SELECT ?, 1, ?, 'blur', 'full' || n, 'd', 1, 1, 0, 1 FROM generate_series(1, 500) n`,
      )
      .bind(q.id, s1.id)
      .run();
    await report(s1, q.id, { device_id: 'd', events: [items('i', item, 700, 1)] });
    await handIn(s1, q.id, item, option);
    expect(await responsesOf(lc, q.id)).toEqual([expect.objectContaining({ active_ms: 700, changes: 1 })]);
  });

  it('an unknown question id is left out', async () => {
    const { lc, s1, q, item, option } = await setup();
    const res = await report(s1, q.id, { device_id: 'd', events: [items('i', 'nope', 700, 1)] });
    expect(res.status).toBe(200);
    await handIn(s1, q.id, item, option);
    expect(await responsesOf(lc, q.id)).toEqual([expect.objectContaining({ item_id: item, active_ms: null, changes: null })]);
    const rows = await d1.prepare(`SELECT device_id FROM exam_item_activity WHERE activity_id = ?`).bind(q.id).all();
    expect(rows.results).toEqual([]);
  });

  it('activity in one report with a leave, a signal and an away: each is stored as by itself', async () => {
    const { lc, s1, q, item, option } = await setup();
    const res = await report(s1, q.id, {
      device_id: 'd',
      events: [
        items('i', item, 700, 2),
        { id: 'l', kind: 'leave', left_at: 1_000, returned_at: 4_000 },
        { id: 'p', kind: 'clipboard', action: 'paste', at: 5_000 },
        { id: 'a', kind: 'away', at: 6_000 },
      ],
    });
    expect(await res.json()).toMatchObject({ stored: 2 });
    const leaves = await d1
      .prepare(`SELECT left_at, duration_ms FROM exam_monitor_events WHERE activity_id = ? AND kind = 'leave' ORDER BY left_at`)
      .bind(q.id)
      .all();
    expect(leaves.results).toEqual([
      { left_at: 1_000, duration_ms: 3_000 },
      { left_at: 6_000, duration_ms: null },
    ]);
    const signals = await d1.prepare(`SELECT client_id, suspicious FROM exam_monitor_signals WHERE activity_id = ?`).bind(q.id).all();
    expect(signals.results).toEqual([{ client_id: 'p', suspicious: 1 }]);
    await handIn(s1, q.id, item, option);
    expect(await responsesOf(lc, q.id)).toEqual([expect.objectContaining({ active_ms: 700, changes: 2 })]);
  });

  it('activity is refused like the other events: another run, and after the close', async () => {
    const { lc, s1, q, item } = await setup();
    const body = (run_no: number) => ({ device_id: 'd', run_no, events: [items('i', item, 700, 1)] });
    expect(await errCode(await report(s1, q.id, body(2)))).toBe('exam.errStaleRun');
    expect((await call('POST', `/activities/${q.id}/close`, { headers: lc.staffHeaders })).status).toBe(200);
    await drainAlarms(lc.stub);
    advance(POLICY.EXAM_MONITOR_POST_SUBMIT_GRACE + 1);
    expect(await errCode(await report(s1, q.id, body(1)))).toBe('exam.errMonitorClosed');
    const rows = await d1.prepare(`SELECT device_id FROM exam_item_activity WHERE activity_id = ?`).bind(q.id).all();
    expect(rows.results).toEqual([]);
  });

  it('each student’s answers show their own activity', async () => {
    const lc = await liveCourse(2);
    const [s1 = lc.teacher, s2 = lc.teacher] = lc.students;
    const q = await openExam(lc);
    const paper = await (
      await call('GET', `/activities/${q.id}`, { headers: await bearer(s1) })
    ).json<{ items: { id: string; options: { id: string }[] }[] }>();
    const item = paper.items[0]?.id ?? '';
    for (const [s, ms, changes] of [
      [s1, 700, 1],
      [s2, 900, 3],
    ] as const) {
      await report(s, q.id, { device_id: 'd', events: [items('i', item, ms, changes)] });
      await handIn(s, q.id, item, paper.items[0]?.options[0]?.id ?? '');
    }
    const results = await responsesOf(lc, q.id);
    expect(Object.fromEntries(results.map((r) => [r.user_id, [r.active_ms, r.changes]]))).toEqual({
      [s1.id]: [700, 1],
      [s2.id]: [900, 3],
    });
  });

  it('the activity of one report is checked: 1 to 100 questions, each once, in range', async () => {
    const { s1, q, item } = await setup();
    const one = { item_id: item, ms: 1, changes: 0 };
    for (const list of [
      [],
      [one, one],
      Array.from({ length: 101 }, (_, i) => ({ ...one, item_id: `i${i}` })),
      [{ ...one, ms: 86_400_001 }],
      [{ ...one, changes: 100_001 }],
    ]) {
      const res = await report(s1, q.id, { device_id: 'd', events: [{ id: 'i', kind: 'items', at: 1, items: list }] });
      expect(res.status, JSON.stringify(list).slice(0, 80)).toBe(400);
    }
  });
});

describe('a student’s data export (0154)', () => {
  it('carries their own signals, SEB page events, per-question activity and rules of a closed exam', async () => {
    const lc = await liveCourse(2);
    const [s1 = lc.teacher, s2 = lc.teacher] = lc.students;
    const q = await openExam(lc);
    await report(s1, q.id, { device_id: 'd', events: [{ id: 'p', kind: 'clipboard', action: 'paste', at: 1, count: 2 }] });
    await report(s2, q.id, { device_id: 'e', events: [{ id: 'b', kind: 'blur', at: 1 }] });
    await d1
      .prepare(
        `INSERT INTO seb_events (id, activity_id, user_id, reason, enforced, user_agent, created_at) VALUES ('x1', ?, ?, 'seb.required', 1, 'SEB/3', 5)`,
      )
      .bind(q.id, s1.id)
      .run();
    // Per-question activity and a student's own rule (exam page protection); the other student's stay out.
    for (const [uid, device] of [
      [s1.id, 'd'],
      [s2.id, 'e'],
    ] as const) {
      await d1
        .prepare(
          `INSERT INTO exam_item_activity (activity_id, run_no, user_id, device_id, totals, total_ms, total_changes, received_at)
           VALUES (?, 1, ?, ?, '{"i1":[1200,3]}', 1200, 3, to_timestamp(0.007))`,
        )
        .bind(q.id, uid, device)
        .run();
      await d1
        .prepare(
          `INSERT INTO exam_student_rules (activity_id, user_id, no_limits, set_by, set_at) VALUES (?, ?, true, ?, to_timestamp(0.006))`,
        )
        .bind(q.id, uid, lc.teacher.id)
        .run();
    }
    const download = async () => (await call('POST', '/me/data-export', { headers: await bearer(s1) })).json<Record<string, unknown>>();
    // While the exam is still open neither is there: a rule would otherwise give away an exam not yet closed.
    expect(await download()).toMatchObject({ exam_item_activity: [], exam_student_rules: [] });
    expect((await call('POST', `/activities/${q.id}/close`, { headers: lc.staffHeaders })).status).toBe(200);
    await drainAlarms(lc.stub);
    const body = await download();
    expect(body.exam_monitor_signals).toEqual([
      expect.objectContaining({ activity_id: q.id, kind: 'clipboard', action: 'paste', count: 2, suspicious: true }),
    ]);
    expect(body.seb_events).toEqual([{ activity_id: q.id, reason: 'seb.required', enforced: true, user_agent: 'SEB/3', created_at: 5 }]);
    expect(body.exam_item_activity).toEqual([
      { activity_id: q.id, totals: { i1: [1200, 3] }, total_ms: 1200, total_changes: 3, received_at: 7 },
    ]);
    expect(body.exam_student_rules).toEqual([{ activity_id: q.id, no_limits: true, set_at: 6 }]);
  });
});

describe('the SEB page’s standard level is the monitor (0154)', () => {
  const seb = (aid: string, lc: LiveCourse, monitor?: Record<string, unknown>) =>
    call('PUT', `/activities/${aid}/seb/settings`, { body: { mode: 'off', ...(monitor ? { monitor } : {}) }, headers: lc.staffHeaders });

  it('turning it on turns the exam’s monitor on (full screen as its option); off turns it off; reads follow the monitor', async () => {
    const lc = await liveCourse(1);
    const q = await createExam(lc);
    const put = await seb(q.id, lc, { enabled: true, fullscreen: true });
    expect(put.status).toBe(200);
    const body = await put.json<Record<string, unknown>>();
    expect(body).toMatchObject({ monitor: { enabled: true, fullscreen: true, locked: false } });
    expect(body).not.toHaveProperty('browser_checks');
    let a = await (await call('GET', `/activities/${q.id}`, { headers: lc.staffHeaders })).json<{ exam: Record<string, boolean> }>();
    expect(a.exam).toMatchObject({ monitor: true, monitor_fullscreen: true });

    // The exam editor's switch is the same one: the SEB page reads it back.
    const cur = await (await call('GET', `/activities/${q.id}`, { headers: lc.staffHeaders })).json<{ rev: number }>();
    expect(
      (await call('PUT', `/activities/${q.id}`, { body: { rev: cur.rev, exam: { monitor: false } }, headers: lc.staffHeaders })).status,
    ).toBe(200);
    const got = await (await call('GET', `/activities/${q.id}/seb/settings`, { headers: lc.staffHeaders })).json();
    expect(got).toMatchObject({ monitor: { enabled: false, fullscreen: false } });

    await seb(q.id, lc, { enabled: true });
    a = await (await call('GET', `/activities/${q.id}`, { headers: lc.staffHeaders })).json();
    expect(a.exam).toMatchObject({ monitor: true, monitor_fullscreen: false });
    // Saving the SEB settings without it leaves the monitor alone.
    await seb(q.id, lc);
    a = await (await call('GET', `/activities/${q.id}`, { headers: lc.staffHeaders })).json();
    expect(a.exam.monitor).toBe(true);
    await seb(q.id, lc, { enabled: false });
    a = await (await call('GET', `/activities/${q.id}`, { headers: lc.staffHeaders })).json();
    expect(a.exam.monitor).toBe(false);
  });

  it('the SEB page sets them with the monitor and keeps what it does not name', async () => {
    const lc = await liveCourse(1);
    const q = await createExam(lc);
    const exam = async () =>
      (await (await call('GET', `/activities/${q.id}`, { headers: lc.staffHeaders })).json<{ exam: Record<string, boolean> }>()).exam;
    const settings = async () => (await call('GET', `/activities/${q.id}/seb/settings`, { headers: lc.staffHeaders })).json();

    expect((await seb(q.id, lc, { enabled: true, cover_on_blur: true, watermark: true })).status).toBe(200);
    expect(await exam()).toMatchObject({ monitor: true, cover_on_blur: true, watermark: true });
    expect(await settings()).toMatchObject({ monitor: { cover_on_blur: true, watermark: true, can_uncover: false } });
    await seb(q.id, lc, { enabled: true, fullscreen: false });
    expect(await exam()).toMatchObject({ cover_on_blur: true, watermark: true });
    await seb(q.id, lc, { enabled: false, cover_on_blur: true, watermark: true });
    expect(await settings()).toMatchObject({ monitor: { enabled: false, cover_on_blur: false, watermark: false } });
  });

  it('turning the monitor on from the SEB page keeps a cover and watermark the exam editor had stored', async () => {
    const lc = await liveCourse(1);
    const q = await createExam(lc, { cover_on_blur: true, watermark: true });
    await seb(q.id, lc, { enabled: true });
    expect(await (await call('GET', `/activities/${q.id}/seb/settings`, { headers: lc.staffHeaders })).json()).toMatchObject({
      monitor: { enabled: true, cover_on_blur: true, watermark: true },
    });
  });

  it('turning the monitor off from the SEB page keeps the stored cover and watermark', async () => {
    const lc = await liveCourse(1);
    const q = await createExam(lc);
    await seb(q.id, lc, { enabled: true, cover_on_blur: true, watermark: true });
    expect(await (await seb(q.id, lc, { enabled: false })).json()).toMatchObject({
      monitor: { enabled: false, cover_on_blur: false, watermark: false },
    });
    expect(await (await seb(q.id, lc, { enabled: true })).json()).toMatchObject({
      monitor: { enabled: true, cover_on_blur: true, watermark: true },
    });
  });

  it('nothing to uncover in an open exam whose monitor is off', async () => {
    const lc = await liveCourse(1);
    const q = await createExam(lc, { cover_on_blur: true });
    await playQuestion(lc, q as unknown as Question);
    const got = await (await call('GET', `/activities/${q.id}/seb/settings`, { headers: lc.staffHeaders })).json();
    expect(got).toMatchObject({ monitor: { enabled: false, locked: true, can_uncover: false } });
  });

  it('frozen once open', async () => {
    const lc = await liveCourse(1);
    const q = await createExam(lc, { monitor: true, cover_on_blur: true });
    await playQuestion(lc, q as unknown as Question);
    const put = await seb(q.id, lc, { enabled: true, cover_on_blur: false, watermark: true });
    expect(put.status).toBe(200);
    expect(await put.json()).toMatchObject({ monitor: { cover_on_blur: true, watermark: false, locked: true, can_uncover: true } });
  });

  it('once the exam is played the monitor stays as it is: the rest of the SEB settings still save', async () => {
    const lc = await liveCourse(1);
    const q = await createExam(lc);
    await playQuestion(lc, q as unknown as Question);
    const put = await seb(q.id, lc, { enabled: true });
    expect(put.status).toBe(200);
    expect(await put.json()).toMatchObject({ monitor: { enabled: false, locked: true } });
    const a = await (await call('GET', `/activities/${q.id}`, { headers: lc.staffHeaders })).json<{ exam: { monitor: boolean } }>();
    expect(a.exam.monitor).toBe(false);
  });

  it('the SEB page keeps no browser checks of its own: no per-event route, nothing in its status, no stored column', async () => {
    const lc = await liveCourse(1);
    const [s1 = lc.teacher] = lc.students;
    const q = await createExam(lc, { monitor: true });
    await seb(q.id, lc);
    await playQuestion(lc, q as unknown as Question);
    const student = await bearer(s1);
    expect((await call('POST', `/activities/${q.id}/seb/browser-events`, { body: { kind: 'clipboard' }, headers: student })).status).toBe(
      404,
    );
    const st = await (await call('GET', `/activities/${q.id}/seb/status`, { headers: student })).json<Record<string, unknown>>();
    expect(st).not.toHaveProperty('browser_checks');
    const cols = await d1
      .prepare(`SELECT column_name AS name FROM information_schema.columns WHERE table_schema = 'public' AND table_name = 'seb_settings'`)
      .all<{ name: string }>();
    expect(cols.results.map((c) => c.name)).not.toContain('browser_json');
  });

  it('a monitor_fullscreen without the monitor is refused nowhere but means nothing; it is frozen like the rest', async () => {
    const lc = await liveCourse(1);
    const q = await createExam(lc, { monitor: true, monitor_fullscreen: true });
    expect(q.exam).toMatchObject({ monitor: true, monitor_fullscreen: true });
    await playQuestion(lc, q as unknown as Question);
    const cur = await (await call('GET', `/activities/${q.id}`, { headers: lc.staffHeaders })).json<{ rev: number }>();
    const r = await call('PUT', `/activities/${q.id}`, {
      body: { rev: cur.rev, exam: { monitor: true, monitor_fullscreen: false } },
      headers: lc.staffHeaders,
    });
    expect(await errCode(r)).toBe('live.errNotEditable');
  });
});

describe('the last activity of a paper whose time is over', () => {
  const MIN = 60_000;
  const GRACE = POLICY.EXAM_MONITOR_POST_SUBMIT_GRACE;
  interface Exam {
    id: string;
    items: { id: string; options: { id: string }[] }[];
  }

  async function play(lc: LiveCourse, exam: Record<string, unknown> = {}, over: Record<string, unknown> = {}): Promise<Exam> {
    const res = await call('POST', `/courses/${lc.cid}/activities`, {
      body: { kind: 'exam', title: 'Quiz', items: ITEMS, exam: { monitor: true, ...exam }, ...over },
      headers: lc.staffHeaders,
    });
    expect(res.status).toBe(201);
    const q = await res.json<Exam>();
    await playQuestion(lc, q as unknown as Question);
    return q;
  }
  const enter = async (s: TestUser, q: Exam) => {
    expect((await call('GET', `/activities/${q.id}`, { headers: await bearer(s) })).status).toBe(200);
  };
  const answers = (q: Exam) => [{ item_id: q.items[0]?.id, answer: { options: [q.items[0]?.options[0]?.id] } }];
  const handIn = async (s: TestUser, q: Exam) => {
    const res = await call('POST', `/activities/${q.id}/submission`, {
      body: { answers: answers(q) },
      headers: { ...(await bearer(s)), 'Idempotency-Key': crypto.randomUUID() },
    });
    expect(res.status).toBe(200);
  };
  const close = async (lc: LiveCourse, q: Exam) => {
    expect((await call('POST', `/activities/${q.id}/close`, { headers: lc.staffHeaders })).status).toBe(200);
  };
  const totals = (q: Exam, ms = 700) => ({ id: `i${ms}`, kind: 'items', at: 1, items: [{ item_id: q.items[0]?.id, ms, changes: 2 }] });
  /** Without reading the paper first, as its time is over. Null = taken, else why not. */
  const send = async (s: TestUser, q: Exam, body: Record<string, unknown> = {}) => {
    const res = await call('POST', `/activities/${q.id}/monitor-events`, {
      body: { device_id: 'd', run_no: 1, events: [totals(q)], ...body },
      headers: await bearer(s),
    });
    return res.status === 200 ? null : errCode(res);
  };
  /** Whose activity is stored, with its time. */
  const kept = async (q: Exam) =>
    Object.fromEntries(
      (
        await d1
          .prepare(`SELECT user_id, total_ms FROM exam_item_activity WHERE activity_id = ?`)
          .bind(q.id)
          .all<{ user_id: string; total_ms: number }>()
      ).results.map((r) => [r.user_id, r.total_ms]),
    );
  /** What the purge of a settled run removes. */
  const purge = async (lc: LiveCourse, q: Exam) => {
    const row = await d1.prepare(`SELECT status FROM activities WHERE id = ?`).bind(q.id).first();
    expect(row).toEqual({ status: 'closed' });
    await runInDurableObject(lc.stub, (_i, state) => {
      for (const t of ['live_submissions', 'live_answers']) state.storage.sql.exec(`DELETE FROM ${t} WHERE activity_id = ?`, q.id);
      state.storage.sql.exec(`DELETE FROM live_units WHERE unit_id = ?`, q.id);
    });
    await evictDurableObject(lc.stub);
    expect(await unitPhase(lc.stub, q.id)).toBeNull();
  };
  async function two(exam: Record<string, unknown> = {}, over: Record<string, unknown> = {}) {
    const lc = await liveCourse(2);
    const [a = lc.teacher, b = lc.teacher] = lc.students;
    return { lc, a, b, q: await play(lc, exam, over) };
  }

  it('is stored and still refused when the class time is over, handed in or not', async () => {
    const { lc, a, b, q } = await two({}, { duration_sec: 600 });
    await enter(a, q);
    await enter(b, q);
    advance(5 * MIN);
    await handIn(a, q);
    advance(5 * MIN + 2000);
    await drainAlarms(lc.stub, { until: clock() });
    expect(await unitPhase(lc.stub, q.id)).not.toBe('open');
    for (const s of [a, b]) expect(await send(s, q)).toBe('exam.errMonitorClosed');
    expect(await kept(q)).toEqual({ [a.id]: 700, [b.id]: 700 });
  });

  it.each([
    ['without a limit', {}],
    ['before its time was over', { duration_sec: 3600 }],
  ])('is stored and still refused when the teacher ended the exam %s, handed in or not', async (_name, over) => {
    const { lc, a, b, q } = await two({}, over);
    await enter(a, q);
    await enter(b, q);
    advance(5 * MIN);
    await handIn(a, q);
    advance(2 * MIN);
    await close(lc, q);
    expect(await send(a, q)).toBe('exam.errMonitorClosed');
    await drainAlarms(lc.stub);
    expect(await send(b, q)).toBe('exam.errMonitorClosed');
    expect(await kept(q)).toEqual({ [a.id]: 700, [b.id]: 700 });
  });

  it('is stored and still refused when their own time is over while others write', async () => {
    const { lc, a, b, q } = await two({ timing: 'personal' }, { duration_sec: 600 });
    await enter(a, q);
    advance(5 * MIN);
    await enter(b, q);
    advance(5 * MIN + 10_000);
    expect(await send(a, q)).toBe('exam.errMonitorClosed');
    expect(await send(b, q)).toBeNull();
    expect(await kept(q)).toEqual({ [a.id]: 700, [b.id]: 700 });
    expect(await unitPhase(lc.stub, q.id)).toBe('open');
    // Ending the exam gives a paper whose time was over no new grace.
    advance(MIN);
    await close(lc, q);
    expect(await send(a, q, { events: [totals(q, 900)] })).toBe('exam.errMonitorClosed');
    expect(await send(b, q, { events: [totals(q, 900)] })).toBe('exam.errMonitorClosed');
    expect(await kept(q)).toEqual({ [a.id]: 700, [b.id]: 900 });
  });

  it('is stored with the refusal of a paper handed in earlier only once their own time is over', async () => {
    const { a, b, q } = await two({ timing: 'personal' }, { duration_sec: 600 });
    await enter(a, q);
    advance(5 * MIN);
    await enter(b, q);
    await handIn(a, q);
    advance(2 * MIN);
    expect(await send(a, q)).toBe('exam.errMonitorSubmitted');
    expect(await kept(q)).toEqual({});
    advance(3 * MIN + 10_000);
    expect(await send(a, q)).toBe('exam.errMonitorSubmitted');
    expect(await kept(q)).toEqual({ [a.id]: 700 });
  });

  it('is stored when the class ended while a student with extra time writes on', async () => {
    const lc = await liveCourse(2);
    const [a = lc.teacher, b = lc.teacher] = lc.students;
    const q = await play(lc, {}, { duration_sec: 600 });
    const extra = await call('PUT', `/activities/${q.id}/windows/${b.id}`, {
      body: { extra_sec: 600, reason: 'accommodation' },
      headers: lc.staffHeaders,
    });
    expect(extra.status).toBe(200);
    await enter(a, q);
    await enter(b, q);
    advance(10 * MIN + 10_000);
    await drainAlarms(lc.stub, { until: clock() });
    expect(await unitPhase(lc.stub, q.id)).toBe('open');
    expect(await send(a, q)).toBe('exam.errMonitorClosed');
    expect(await kept(q)).toEqual({ [a.id]: 700 });
  });

  it.each([['class'], ['personal']])('is stored when the course’s object no longer holds the closed exam (%s time)', async (timing) => {
    const { lc, a, b, q } = await two(timing === 'personal' ? { timing } : {}, { duration_sec: 3600 });
    await enter(a, q);
    await enter(b, q);
    advance(5 * MIN);
    await handIn(a, q);
    await close(lc, q);
    await drainAlarms(lc.stub);
    await purge(lc, q);
    for (const s of [a, b]) expect(await send(s, q)).toBe('exam.errMonitorClosed');
    expect(await kept(q)).toEqual({ [a.id]: 700, [b.id]: 700 });
    advance(GRACE);
    expect(await send(a, q, { events: [totals(q, 900)] })).toBe('exam.errMonitorClosed');
    expect(await kept(q)).toEqual({ [a.id]: 700, [b.id]: 700 });
  });

  it('counts from the student’s own end also when the closed exam is no longer held', async () => {
    const { lc, a, b, q } = await two({ timing: 'personal' }, { duration_sec: 600 });
    await enter(a, q);
    advance(5 * MIN);
    await enter(b, q);
    advance(5 * MIN + GRACE + 1000);
    await close(lc, q);
    await drainAlarms(lc.stub);
    await purge(lc, q);
    for (const s of [a, b]) expect(await send(s, q)).toBe('exam.errMonitorClosed');
    expect(await kept(q)).toEqual({ [b.id]: 700 });
  });

  it('is stored after a make-up the teacher ended early, long after the class', async () => {
    const lc = await liveCourse(1);
    const [a = lc.teacher] = lc.students;
    const q = await play(lc, {}, { duration_sec: 600 });
    await close(lc, q);
    await drainAlarms(lc.stub);
    const from = clock() + 5 * MIN;
    const window = await call('PUT', `/activities/${q.id}/windows/${a.id}`, {
      body: { makeup_starts_at: from, makeup_ends_at: from + 60 * MIN, reason: 'leave' },
      headers: lc.staffHeaders,
    });
    expect(window.status).toBe(200);
    advance(5 * MIN + 1000);
    await enter(a, q);
    advance(MIN);
    await close(lc, q);
    expect(await send(a, q)).toBe('exam.errMonitorClosed');
    expect(await kept(q)).toEqual({ [a.id]: 700 });
    // No column has the end of a make-up closed early: the moment it settled stands in.
    await drainAlarms(lc.stub);
    await purge(lc, q);
    expect(await send(a, q, { events: [totals(q, 900)] })).toBe('exam.errMonitorClosed');
    expect(await kept(q)).toEqual({ [a.id]: 900 });
    advance(GRACE + 1);
    expect(await send(a, q, { events: [totals(q, 1100)] })).toBe('exam.errMonitorClosed');
    expect(await kept(q)).toEqual({ [a.id]: 900 });
  });

  it('is all that is taken of a mixed report', async () => {
    const { lc, a, q } = await two();
    await enter(a, q);
    expect(await send(a, q, { events: [{ id: 'w', kind: 'away', at: 500 }] })).toBeNull();
    const rows = async () =>
      Promise.all(
        ['exam_monitor_events', 'exam_monitor_signals', 'exam_monitor_beats'].map(
          async (t) => (await d1.prepare(`SELECT * FROM ${t} WHERE activity_id = ?`).bind(q.id).all()).results,
        ),
      );
    await close(lc, q);
    await drainAlarms(lc.stub);
    const before = await rows();
    const code = await send(a, q, {
      events: [
        { id: 'o', kind: 'open', at: 900 },
        { id: 'l', kind: 'leave', left_at: 1000, returned_at: 9000 },
        { id: 'p', kind: 'clipboard', action: 'paste', at: 5000 },
        { id: 'b', kind: 'beat', at: 6000 },
        totals(q, 300),
        totals(q),
        { id: 'x', kind: 'items', at: 1, items: [{ item_id: 'nope', ms: 9000, changes: 1 }] },
      ],
    });
    expect(code).toBe('exam.errMonitorClosed');
    expect(await kept(q)).toEqual({ [a.id]: 700 });
    expect(await rows()).toEqual(before);
  });

  it('is not stored once the grace is over', async () => {
    const { lc, a, q } = await two();
    await enter(a, q);
    await close(lc, q);
    advance(GRACE);
    expect(await send(a, q)).toBe('exam.errMonitorClosed');
    advance(1);
    expect(await send(a, q, { events: [totals(q, 900)] })).toBe('exam.errMonitorClosed');
    expect(await kept(q)).toEqual({ [a.id]: 700 });
  });

  it('is not stored for another run, without a paper, or without the monitor', async () => {
    const { lc, a, b, q } = await two();
    const off = await play(lc, { monitor: false });
    await enter(a, q);
    await enter(a, off);
    for (const x of [q, off]) await close(lc, x);
    expect(await send(a, q, { run_no: 2 })).toBe('exam.errStaleRun');
    expect(await send(b, q)).toBe('exam.errMonitorClosed');
    expect(await send(a, off)).toBe('exam.errMonitorOff');
    await drainAlarms(lc.stub);
    await purge(lc, q);
    expect(await send(b, q)).toBe('exam.errMonitorClosed');
    expect([await kept(q), await kept(off)]).toEqual([{}, {}]);
  });

  it('is refused the same when it cannot be stored', async () => {
    const { lc, a, q } = await two();
    await enter(a, q);
    await close(lc, q);
    let tried = false;
    failD1((_op, sql) => {
      const hit = /insert into "exam_item_activity"/i.test(sql);
      tried ||= hit;
      return hit;
    });
    expect(await send(a, q)).toBe('exam.errMonitorClosed');
    expect(tried).toBe(true);
    expect(await kept(q)).toEqual({});
  });
});
