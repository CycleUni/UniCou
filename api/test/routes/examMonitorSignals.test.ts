/**
 * Proctoring signals other than a leave (migration 0146; SDD §22.28 / §22.30): clipboard use, leaving the full screen,
 * a blurred window and the native App's split screen / screenshot / recording. They go through the monitor's one
 * endpoint (batched, idempotent, only while the paper is open), only suspicious ones are pushed live, and the browser
 * checks of the SEB page are the monitor's switch.
 */
import { env } from 'cloudflare:workers';
import { describe, expect, it } from 'vitest';
import migration0146 from '../../src/db/migrations/0146_exam_monitor_signals.sql?raw';
import { processExport } from '../../src/services/exports/exports';
import { call, errCode } from '../helpers/app';
import { bearer, type TestUser } from '../helpers/fixtures';
import { advance, connect, drainAlarms, liveCourse, playQuestion, type LiveCourse, type Question } from '../helpers/live';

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

const report = async (s: TestUser, aid: string, body: Record<string, unknown>) =>
  call('POST', `/activities/${aid}/monitor-events`, { body, headers: await bearer(s) });

interface Feed {
  students: { user_id: string; suspicious_count: number; leave_count: number; signal_count: number }[];
  summary: { suspicious: number };
  events: { id: string; kind: string; action: string | null; count: number | null; suspicious: boolean; picker: boolean }[];
}
const view = async (lc: LiveCourse, aid: string) =>
  (await call('GET', `/activities/${aid}/monitor`, { headers: lc.staffHeaders })).json<Feed>();

describe('proctoring signals (0146)', () => {
  it('stores each kind once per client id, marks only paste / full screen / native kinds suspicious, pushes only those', async () => {
    const lc = await liveCourse(1);
    const [s1 = lc.teacher] = lc.students;
    const q = await openExam(lc);
    const { socket } = await connect(lc, lc.teacher);
    if (socket === null) throw new Error('no socket');

    // Not suspicious: never pushed.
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
    // One push for the whole request (staff re-read the log on it); the quiet batch pushed nothing before it.
    const pushed = await socket.next('monitor.event');
    expect(pushed.data).toMatchObject({ activity_id: q.id, event: { suspicious: true } });
    expect(socket.messages.filter((m) => m.type === 'monitor.event')).toHaveLength(1);

    const v = await view(lc, q.id);
    expect(v.events).toHaveLength(8);
    const byKind = Object.fromEntries(v.events.map((e) => [`${e.kind}${e.action ? `:${e.action}` : ''}`, e]));
    expect(byKind['clipboard:paste']).toMatchObject({ suspicious: true, count: 2 });
    expect(byKind['clipboard:copy']).toMatchObject({ suspicious: false, count: 3 });
    expect(byKind['clipboard:cut']).toMatchObject({ suspicious: false, count: 1 });
    expect(byKind.blur).toMatchObject({ suspicious: false });
    for (const k of ['fullscreen_exit', 'multi_window', 'screenshot', 'recording']) expect(byKind[k]).toMatchObject({ suspicious: true });
    // A suspicious signal is a suspicious event; none is a leave.
    expect(v.students[0]).toMatchObject({ user_id: s1.id, suspicious_count: 5, leave_count: 0, signal_count: 8 });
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
      })
    ).json<{ id: string }>();
    expect(await processExport(env, job.id, 1)).toBe('done');
    const done = await env.UNICOU_DB.prepare(`SELECT r2_key FROM export_jobs WHERE id = ?`).bind(job.id).first<{ r2_key: string }>();
    const csv = (await (await env.UNICOU_R2_EXPORTS.get(done?.r2_key ?? ''))?.text()) ?? '';
    expect(csv).toContain('其他紀錄');
    expect(csv).toContain('貼上 2、離開全螢幕 1、失焦 1');
  });
});

describe('a student’s data export (0146)', () => {
  it('carries their own signals and SEB page events of a closed exam', async () => {
    const lc = await liveCourse(2);
    const [s1 = lc.teacher, s2 = lc.teacher] = lc.students;
    const q = await openExam(lc);
    await report(s1, q.id, { device_id: 'd', events: [{ id: 'p', kind: 'clipboard', action: 'paste', at: 1, count: 2 }] });
    await report(s2, q.id, { device_id: 'e', events: [{ id: 'b', kind: 'blur', at: 1 }] });
    await env.UNICOU_DB.prepare(
      `INSERT INTO seb_events (id, activity_id, user_id, reason, enforced, user_agent, created_at) VALUES ('x1', ?, ?, 'seb.required', 1, 'SEB/3', 5)`,
    )
      .bind(q.id, s1.id)
      .run();
    expect((await call('POST', `/activities/${q.id}/close`, { headers: lc.staffHeaders })).status).toBe(200);
    await drainAlarms(lc.stub);
    const body = await (await call('POST', '/me/data-export', { headers: await bearer(s1) })).json<Record<string, unknown>>();
    expect(body.exam_monitor_signals).toEqual([
      expect.objectContaining({ activity_id: q.id, kind: 'clipboard', action: 'paste', count: 2, suspicious: true }),
    ]);
    expect(body.seb_events).toEqual([{ activity_id: q.id, reason: 'seb.required', enforced: true, user_agent: 'SEB/3', created_at: 5 }]);
  });
});

describe('SEB browser checks are the monitor (0146)', () => {
  const seb = (aid: string, lc: LiveCourse, browser: Record<string, unknown>) =>
    call('PUT', `/activities/${aid}/seb/settings`, { body: { mode: 'off', browser_checks: browser }, headers: lc.staffHeaders });

  it('turning them on turns the exam’s monitor on (full screen as its option); off turns it off; reads follow the monitor', async () => {
    const lc = await liveCourse(1);
    const q = await createExam(lc);
    const put = await seb(q.id, lc, { enabled: true, fullscreen: true });
    expect(put.status).toBe(200);
    expect(await put.json()).toMatchObject({ browser_checks: { enabled: true, fullscreen: true }, monitor: { locked: false } });
    let a = await (await call('GET', `/activities/${q.id}`, { headers: lc.staffHeaders })).json<{ exam: Record<string, boolean> }>();
    expect(a.exam).toMatchObject({ monitor: true, monitor_fullscreen: true });

    // The exam editor's switch is the same one: the SEB page reads it back.
    const cur = await (await call('GET', `/activities/${q.id}`, { headers: lc.staffHeaders })).json<{ rev: number }>();
    expect(
      (await call('PUT', `/activities/${q.id}`, { body: { rev: cur.rev, exam: { monitor: false } }, headers: lc.staffHeaders })).status,
    ).toBe(200);
    const got = await (await call('GET', `/activities/${q.id}/seb/settings`, { headers: lc.staffHeaders })).json();
    expect(got).toMatchObject({ browser_checks: { enabled: false, fullscreen: false } });

    await seb(q.id, lc, { enabled: true });
    a = await (await call('GET', `/activities/${q.id}`, { headers: lc.staffHeaders })).json();
    expect(a.exam).toMatchObject({ monitor: true, monitor_fullscreen: false });
    await seb(q.id, lc, { enabled: false });
    a = await (await call('GET', `/activities/${q.id}`, { headers: lc.staffHeaders })).json();
    expect(a.exam.monitor).toBe(false);
  });

  it('once the exam is played the monitor stays as it is: the rest of the SEB settings still save', async () => {
    const lc = await liveCourse(1);
    const q = await createExam(lc);
    await playQuestion(lc, q as unknown as Question);
    const put = await seb(q.id, lc, { enabled: true });
    expect(put.status).toBe(200);
    expect(await put.json()).toMatchObject({ browser_checks: { enabled: false }, monitor: { locked: true } });
    const a = await (await call('GET', `/activities/${q.id}`, { headers: lc.staffHeaders })).json<{ exam: { monitor: boolean } }>();
    expect(a.exam.monitor).toBe(false);
  });

  it('the old per-event route still answers, keeps no User-Agent and leaves tab switches to the monitor', async () => {
    const lc = await liveCourse(1);
    const [s1 = lc.teacher] = lc.students;
    const q = await createExam(lc);
    await seb(q.id, lc, { enabled: true });
    await playQuestion(lc, q as unknown as Question);
    // Only students report.
    expect(
      (await call('POST', `/activities/${q.id}/seb/browser-events`, { body: { kind: 'clipboard' }, headers: lc.staffHeaders })).status,
    ).toBe(403);
    const student = { ...(await bearer(s1)), 'User-Agent': 'Mozilla/5.0 (Secret Device) Chrome/1' };
    const as = (kind: string) => call('POST', `/activities/${q.id}/seb/browser-events`, { body: { kind }, headers: student });
    expect(await (await as('tab_switch')).json()).toEqual({ recorded: false });
    expect(await (await as('clipboard')).json()).toEqual({ recorded: true });
    const rows = await env.UNICOU_DB.prepare(`SELECT reason, user_agent FROM seb_events WHERE activity_id = ?`)
      .bind(q.id)
      .all<{ reason: string; user_agent: string | null }>();
    expect(rows.results).toEqual([{ reason: 'browser.clipboard', user_agent: null }]);
  });

  it('migration 0146 turns the monitor on where the browser checks were on and drops the stored User-Agents', async () => {
    const lc = await liveCourse(1);
    const [s1 = lc.teacher] = lc.students;
    const on = await createExam(lc);
    const off = await createExam(lc);
    const db = env.UNICOU_DB;
    for (const [aid, json] of [
      [on.id, '{"enabled":true,"fullscreen":true}'],
      [off.id, '{"enabled":false}'],
    ] as const) {
      await db
        .prepare(
          `INSERT INTO seb_settings (activity_id, mode, verify, browser_json, updated_by, updated_at) VALUES (?, 'off', 'config_key', ?, ?, 1)`,
        )
        .bind(aid, json, lc.teacher.id)
        .run();
    }
    await db
      .prepare(
        `INSERT INTO seb_events (id, activity_id, user_id, reason, enforced, user_agent, created_at) VALUES ('e1', ?, ?, 'browser.clipboard', 0, 'UA', 1), ('e2', ?, ?, 'seb.required', 1, 'UA', 1)`,
      )
      .bind(on.id, s1.id, on.id, s1.id)
      .run();
    for (const stmt of migration0146.split(';').map((x) => x.trim())) {
      const body = stmt.replace(/^(--.*\n)+/, '').trim();
      if (body.startsWith('UPDATE')) await db.prepare(body).run();
    }
    const exam = async (aid: string) =>
      (await (await call('GET', `/activities/${aid}`, { headers: lc.staffHeaders })).json<{ exam: Record<string, boolean> }>()).exam;
    expect(await exam(on.id)).toMatchObject({ monitor: true, monitor_fullscreen: true });
    expect(await exam(off.id)).toMatchObject({ monitor: false, monitor_fullscreen: false });
    const ua = await db.prepare(`SELECT id, user_agent FROM seb_events WHERE activity_id = ? ORDER BY id`).bind(on.id).all();
    expect(ua.results).toEqual([
      { id: 'e1', user_agent: null },
      { id: 'e2', user_agent: 'UA' },
    ]);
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
