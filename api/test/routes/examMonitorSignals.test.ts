import { d1 } from '../pg';
/**
 * Proctoring signals other than a leave (migration 0001_init.sql; SDD §22.28 / §22.30): clipboard use, leaving the full screen,
 * a blurred window and the native App's split screen / screenshot / recording. They go through the monitor's one
 * endpoint (batched and folded by the App, idempotent, only while the paper is open), are never pushed live (no Durable
 * Object write: staff see them on their next reload), and the SEB page's standard level is the monitor's switch.
 */
import { env } from 'cloudflare:workers';
import { describe, expect, it } from 'vitest';
import { processExport } from '../../src/services/exports/exports';
import { call, errCode, fakeQueue, testEnv } from '../helpers/app';
import { bearer, type TestUser } from '../helpers/fixtures';
import { advance, connect, drainAlarms, hello, liveCourse, playQuestion, type LiveCourse, type Question } from '../helpers/live';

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
