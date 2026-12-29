import { d1 } from '../pg';
/**
 * Exam proctoring (T-EXAM-09, S-EXAM-03; D-07; SDD §22.28): students report leaving the paper and the
 * devices that opened it while the exam is open; > 5 s is suspicious; idempotent per client event id; staff
 * get live pushes and read the log (also after close); the exam_scores export carries the totals. Nothing
 * is ever done to the student automatically.
 */
import { env } from 'cloudflare:workers';
import { describe, expect, it } from 'vitest';
import { processExport } from '../../src/services/exports/exports';
import { call, errCode, fakeQueue, testEnv } from '../helpers/app';
import { bearer, createCourse, type TestUser } from '../helpers/fixtures';
import { advance, connect, drainAlarms, hello, liveCourse, playQuestion, type LiveCourse, type Question } from '../helpers/live';

const ITEMS = [{ type: 'single', prompt: 'Q', points: 1, options: [{ label: 'a', is_correct: true }, { label: 'b' }] }];

async function openExam(lc: LiveCourse, monitor = true): Promise<{ id: string }> {
  const res = await call('POST', `/courses/${lc.cid}/activities`, {
    body: { kind: 'exam', title: 'Quiz', items: ITEMS, ...(monitor ? { exam: { monitor: true } } : {}) },
    headers: lc.staffHeaders,
  });
  expect(res.status).toBe(201);
  const q = await res.json<{ id: string }>();
  await playQuestion(lc, q as unknown as Question);
  advance(60_000); // the exam has been open for a minute (leaves are clamped to that)
  return q;
}

/** As the App does: the paper is open (reading it starts it) before anything is reported. */
const report = async (s: TestUser, aid: string, body: Record<string, unknown>) => {
  await call('GET', `/activities/${aid}`, { headers: await bearer(s) });
  return call('POST', `/activities/${aid}/monitor-events`, { body, headers: await bearer(s) });
};

interface View {
  status: string;
  suspicious_after_ms: number;
  students: {
    user_id: string;
    leave_count: number;
    suspicious_count: number;
    away_ms: number;
    device_count: number;
    display_name: string;
  }[];
  events: {
    kind: string;
    user_id: string;
    duration_ms: number | null;
    suspicious: boolean;
    device_count: number | null;
    received_at: number;
  }[];
}

const view = async (lc: LiveCourse, aid: string) =>
  (await call('GET', `/activities/${aid}/monitor`, { headers: lc.staffHeaders })).json<View>();

describe('exam proctoring (T-EXAM-09, S-EXAM-03)', () => {
  it('stores leaves (> 5 s suspicious), dedupes retries, detects a second device and pushes to staff', async () => {
    const lc = await liveCourse(2);
    const [s1 = lc.teacher, s2 = lc.teacher] = lc.students;
    const q = await openExam(lc);
    const { socket } = await connect(lc, lc.teacher);
    await hello(socket);
    if (socket === null) throw new Error('no socket');

    // First device: recorded, not shown.
    let res = await report(s1, q.id, { device_id: 'dev-a', client: 'web', events: [{ id: 'o1', kind: 'open', at: 1 }] });
    expect(res.status).toBe(200);
    expect(await res.json()).toMatchObject({ stored: 1, suspicious_after_ms: 5000 });

    // Away: live only.
    res = await report(s1, q.id, { device_id: 'dev-a', events: [{ id: 'a1', kind: 'away', at: 1000 }] });
    expect(await res.json()).toMatchObject({ stored: 0 });
    const away = await socket.next('monitor.away');
    expect(away.data).toMatchObject({ activity_id: q.id, user_id: s1.id, away: true });

    // Two leaves: 3 s (fine) and 8 s (suspicious, D-07). Client clocks are only used for the difference.
    const batch = {
      device_id: 'dev-a',
      events: [
        { id: 'l1', kind: 'leave', left_at: 1_000, returned_at: 4_000 },
        { id: 'l2', kind: 'leave', left_at: 10_000, returned_at: 18_000 },
      ],
    };
    res = await report(s1, q.id, batch);
    expect(await res.json()).toMatchObject({ stored: 2 });
    const ev = await socket.next('monitor.event');
    expect(ev.data).toMatchObject({ activity_id: q.id, event: { kind: 'leave', user_id: s1.id, duration_ms: 3000, suspicious: false } });
    expect((await socket.next('monitor.away')).data).toMatchObject({ user_id: s1.id, away: false });
    // A retried batch (weak network) is stored once.
    expect(await (await report(s1, q.id, batch)).json()).toMatchObject({ stored: 0 });

    // Same device again: nothing; a second device: multi_device.
    expect(await (await report(s1, q.id, { device_id: 'dev-a', events: [{ id: 'o2', kind: 'open', at: 2 }] })).json()).toMatchObject({
      stored: 0,
    });
    expect(await (await report(s1, q.id, { device_id: 'dev-b', events: [{ id: 'o3', kind: 'open', at: 3 }] })).json()).toMatchObject({
      stored: 2,
    });
    // Another student, one short leave.
    await report(s2, q.id, { device_id: 'dev-c', events: [{ id: 'x', kind: 'leave', left_at: 5, returned_at: 1005 }] });

    const v = await view(lc, q.id);
    expect(v.status).toBe('open');
    expect(v.events.map((e) => e.kind).sort()).toEqual(['leave', 'leave', 'leave', 'multi_device']);
    expect(v.events.find((e) => e.kind === 'multi_device')).toMatchObject({ user_id: s1.id, device_count: 2 });
    // Suspicious events: the 8 s leave and the second device.
    expect(v.events.find((e) => e.kind === 'multi_device')?.suspicious).toBe(true);
    expect(v.students[0]).toMatchObject({ user_id: s1.id, leave_count: 2, suspicious_count: 2, away_ms: 11_000, device_count: 2 });
    expect(v.students[1]).toMatchObject({ user_id: s2.id, leave_count: 1, suspicious_count: 0, away_ms: 1000, device_count: 0 });
    // Newest first by the server's receive time.
    const times = v.events.map((e) => e.received_at);
    expect([...times].sort((a, b) => b - a)).toEqual(times);
    socket.ws.close();
  });

  it('only while open; leaves clamped; only students report; the log and export remain after close', async () => {
    const lc = await liveCourse(1);
    const [s1 = lc.teacher] = lc.students;
    const q = await openExam(lc);
    // Validation: shape problems share one key; a leave must not end before it starts.
    const bad = await report(s1, q.id, { device_id: 'd', events: [{ id: 'l', kind: 'leave', left_at: 10, returned_at: 5 }] });
    expect(bad.status).toBe(400);
    expect(await bad.json()).toMatchObject({ error: { code: 'common.errValidation' } });
    expect((await report(s1, q.id, { device_id: 'd', events: [] })).status).toBe(400);
    // Staff cannot report.
    expect(
      (
        await call('POST', `/activities/${q.id}/monitor-events`, {
          body: { device_id: 'd', events: [{ id: 'o', kind: 'open', at: 1 }] },
          headers: lc.staffHeaders,
        })
      ).status,
    ).toBe(403);
    // A leave longer than the exam has been open is clamped to that.
    await report(s1, q.id, { device_id: 'd', events: [{ id: 'long', kind: 'leave', left_at: 0, returned_at: 3_600_000 }] });
    const before = await view(lc, q.id);
    expect(before.events[0]).toMatchObject({ duration_ms: 60_000, suspicious: true });
    // Students cannot read the log.
    expect((await call('GET', `/activities/${q.id}/monitor`, { headers: await bearer(s1) })).status).toBe(403);

    expect((await call('POST', `/activities/${q.id}/close`, { headers: lc.staffHeaders })).status).toBe(200);
    await drainAlarms(lc.stub);
    const late = await report(s1, q.id, { device_id: 'd', events: [{ id: 'late', kind: 'leave', left_at: 0, returned_at: 9000 }] });
    expect(late.status).toBe(409);
    expect(await errCode(late)).toBe('exam.errMonitorClosed');
    // Still readable after close (exam statistics page).
    const after = await view(lc, q.id);
    expect(after.status).toBe('closed');
    expect(after.events).toHaveLength(1);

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
    expect(csv).toContain('可疑離開次數（超過 5 秒）');
    expect(csv).toContain('累計離開秒數');
  });

  it('a question is not an exam (409 exam.errNotExam)', async () => {
    const lc = await liveCourse(1);
    const [s1 = lc.teacher] = lc.students;
    const res = await call('POST', `/courses/${lc.cid}/activities`, {
      body: { kind: 'question', title: 'Q', items: [{ type: 'single', prompt: 'Q', options: [{ label: 'a' }, { label: 'b' }] }] },
      headers: lc.staffHeaders,
    });
    const q = await res.json<{ id: string }>();
    await playQuestion(lc, q as unknown as Question);
    const r = await report(s1, q.id, { device_id: 'd', events: [{ id: 'o', kind: 'open', at: 1 }] });
    expect(await errCode(r)).toBe('exam.errNotExam');
  });
});

interface Dashboard {
  enabled: boolean;
  status: string;
  summary: { roster: number; not_entered: number; entered: number; submitted: number; suspicious: number; away_now: number };
  students: {
    user_id: string;
    state: string;
    away_since: number | null;
    devices: { client: string | null; os: string | null; browser: string | null }[];
    suspicious_count: number;
    removed: boolean;
  }[];
}

const dashboard = async (lc: LiveCourse, aid: string) =>
  (await call('GET', `/activities/${aid}/monitor`, { headers: lc.staffHeaders })).json<Dashboard>();

async function createExam(lc: LiveCourse, exam?: Record<string, unknown>, kind = 'exam') {
  const res = await call('POST', `/courses/${lc.cid}/activities`, {
    body: { kind, title: 'Quiz', items: ITEMS, ...(exam ? { exam } : {}) },
    headers: lc.staffHeaders,
  });
  expect(res.status).toBe(201);
  return res.json<{ id: string; rev: number; exam?: { monitor: boolean } }>();
}

async function examScoresCsv(lc: LiveCourse, aid: string): Promise<string> {
  const job = await (
    await call('POST', `/courses/${lc.cid}/exports`, {
      body: { kind: 'exam_scores', params: { activity_id: aid } },
      headers: lc.staffHeaders,
      env: testEnv({ UNICOU_EXPORT_QUEUE: fakeQueue().queue }),
    })
  ).json<{ id: string }>();
  expect(await processExport(env, job.id, 1)).toBe('done');
  const done = await d1.prepare(`SELECT r2_key FROM export_jobs WHERE id = ?`).bind(job.id).first<{ r2_key: string }>();
  return (await (await env.UNICOU_R2_EXPORTS.get(done?.r2_key ?? ''))?.text()) ?? '';
}

async function closeExam(lc: LiveCourse, aid: string) {
  expect((await call('POST', `/activities/${aid}/close`, { headers: lc.staffHeaders })).status).toBe(200);
  await drainAlarms(lc.stub);
}

describe('anti-cheat setting (T-EXAM-11) and dashboard (T-EXAM-12)', () => {
  it('is off by default: no events taken (409 exam.errMonitorOff), the log says not enabled, the export has no monitor columns', async () => {
    const lc = await liveCourse(1);
    const [s1 = lc.teacher] = lc.students;
    const q = await openExam(lc, false);
    const full = await (await call('GET', `/activities/${q.id}`, { headers: lc.staffHeaders })).json<{ exam: { monitor: boolean } }>();
    expect(full.exam.monitor).toBe(false);
    const r = await report(s1, q.id, { device_id: 'd', events: [{ id: 'o', kind: 'open', at: 1 }] });
    expect(r.status).toBe(409);
    expect(await errCode(r)).toBe('exam.errMonitorOff');
    expect((await dashboard(lc, q.id)).enabled).toBe(false);

    await closeExam(lc, q.id);
    const csv = await examScoresCsv(lc, q.id);
    expect(csv).not.toContain('離開作答畫面次數');
    expect(csv).not.toContain('裝置類型');
  });

  it('locks once played (live.errNotEditable), editable again after a reset; duplicate and course copy keep it; only exams carry it', async () => {
    const lc = await liveCourse(1);
    const q = await createExam(lc, { monitor: true });
    expect(q.exam?.monitor).toBe(true);
    // Turn off and on again while ready.
    let res = await call('PUT', `/activities/${q.id}`, { body: { rev: q.rev, exam: { monitor: false } }, headers: lc.staffHeaders });
    expect(res.status).toBe(200);
    let cur = await res.json<{ rev: number; exam: { monitor: boolean } }>();
    expect(cur.exam.monitor).toBe(false);
    res = await call('PUT', `/activities/${q.id}`, { body: { rev: cur.rev, exam: { monitor: true } }, headers: lc.staffHeaders });
    cur = await res.json();
    expect(cur.exam.monitor).toBe(true);

    await playQuestion(lc, q as unknown as Question);
    for (const monitor of [false, true]) {
      const locked = await call('PUT', `/activities/${q.id}`, { body: { rev: cur.rev, exam: { monitor } }, headers: lc.staffHeaders });
      expect(await errCode(locked)).toBe('live.errNotEditable');
    }
    await closeExam(lc, q.id);
    const closed = await (await call('GET', `/activities/${q.id}`, { headers: lc.staffHeaders })).json<{ rev: number }>();
    expect(
      await errCode(
        await call('PUT', `/activities/${q.id}`, { body: { rev: closed.rev, exam: { monitor: false } }, headers: lc.staffHeaders }),
      ),
    ).toBe('live.errNotEditable');
    // A new run (reset → ready) may change it.
    const reset = await (await call('POST', `/activities/${q.id}/reset`, { headers: lc.staffHeaders })).json<{ rev: number }>();
    res = await call('PUT', `/activities/${q.id}`, { body: { rev: reset.rev, exam: { monitor: false } }, headers: lc.staffHeaders });
    expect(res.status).toBe(200);
    expect((await res.json<{ exam: { monitor: boolean } }>()).exam.monitor).toBe(false);

    // Duplicate and course copy carry the setting.
    const on = await createExam(lc, { monitor: true, shuffle_items: true });
    const dup = await (
      await call('POST', `/activities/${on.id}/duplicate`, { headers: lc.staffHeaders })
    ).json<{ exam: { monitor: boolean } }>();
    expect(dup.exam.monitor).toBe(true);
    const other = await createCourse(lc.teacher, { title: 'Other' });
    const copied = await call('POST', `/courses/${other}/copy-activities`, {
      headers: lc.staffHeaders,
      body: { source_course_id: lc.cid, activity_ids: [on.id] },
    });
    expect(copied.status).toBe(201);
    const [c] = (await copied.json<{ results: { id: string }[] }>()).results;
    const copy = await (
      await call('GET', `/activities/${c?.id ?? ''}`, { headers: lc.staffHeaders })
    ).json<{ exam: { monitor: boolean } }>();
    expect(copy.exam.monitor).toBe(true);

    // A set never carries exam settings.
    const set = await createExam(lc, { monitor: true }, 'set');
    expect(set.exam).toBeUndefined();
  });

  it('dashboard: roster rows with paper state, away now (kept server-side, cleared on return / hand-in), device types', async () => {
    const lc = await liveCourse(3);
    const [s1 = lc.teacher, s2 = lc.teacher, s3 = lc.teacher] = lc.students;
    const q = await openExam(lc);
    let d = await dashboard(lc, q.id);
    expect(d.enabled).toBe(true);
    expect(d.summary).toMatchObject({ roster: 3, not_entered: 3, entered: 0, submitted: 0, suspicious: 0, away_now: 0 });
    expect(d.students.every((s) => s.state === 'not_entered')).toBe(true);

    // s1 and s2 open the paper (GET starts it); s1 on Windows Chrome, s2 in the iOS App.
    const paper = await (
      await call('GET', `/activities/${q.id}`, { headers: await bearer(s1) })
    ).json<{ items: { id: string; options: { id: string }[] }[] }>();
    await call('GET', `/activities/${q.id}`, { headers: await bearer(s2) });
    await report(s1, q.id, { device_id: 'w', client: 'web', os: 'windows', browser: 'chrome', events: [{ id: 'o', kind: 'open', at: 1 }] });
    await report(s2, q.id, { device_id: 'i', client: 'ios', os: 'ios', events: [{ id: 'o', kind: 'open', at: 1 }] });
    // s1 and s2 leave the paper; a page opened now still shows them away.
    await report(s1, q.id, { device_id: 'w', events: [{ id: 'a1', kind: 'away', at: 2 }] });
    await report(s2, q.id, { device_id: 'i', events: [{ id: 'a2', kind: 'away', at: 2 }] });
    d = await dashboard(lc, q.id);
    const row = (u: TestUser) => d.students.find((s) => s.user_id === u.id);
    expect(d.summary).toMatchObject({ roster: 3, not_entered: 1, entered: 2, away_now: 2 });
    expect(row(s1)).toMatchObject({ state: 'in_progress', devices: [{ client: 'web', os: 'windows', browser: 'chrome' }] });
    expect(row(s1)?.away_since).not.toBeNull();
    expect(row(s3)).toMatchObject({ state: 'not_entered', away_since: null, devices: [] });

    // s2 comes back (cleared); s1 hands in while away (cleared, submitted).
    await report(s2, q.id, { device_id: 'i', events: [{ id: 'l2', kind: 'leave', left_at: 2, returned_at: 1002 }] });
    const item = paper.items[0];
    const handIn = await call('POST', `/activities/${q.id}/submission`, {
      body: { answers: [{ item_id: item?.id, answer: { options: [item?.options[0]?.id] } }] },
      headers: { ...(await bearer(s1)), 'Idempotency-Key': crypto.randomUUID() },
    });
    expect(handIn.status).toBe(200);
    // A late "away" from a handed-in paper is not shown as away.
    await report(s1, q.id, { device_id: 'w', events: [{ id: 'a3', kind: 'away', at: 3 }] });
    d = await dashboard(lc, q.id);
    expect(d.summary).toMatchObject({ entered: 2, submitted: 1, away_now: 0 });
    expect(row(s1)).toMatchObject({ state: 'submitted', away_since: null });
    expect(row(s2)).toMatchObject({ state: 'in_progress', away_since: null });

    // After close: states from D1, nobody away.
    await closeExam(lc, q.id);
    d = await dashboard(lc, q.id);
    expect(d.status).toBe('closed');
    expect(row(s1)?.state).toBe('submitted');
    expect(row(s2)?.state).toBe('in_progress');
    expect(row(s3)?.state).toBe('not_entered');
  });

  it('a student removed after opening the paper is still listed but the counts stay over the roster', async () => {
    const lc = await liveCourse(2);
    const [s1 = lc.teacher, s2 = lc.teacher] = lc.students;
    const q = await openExam(lc);
    await call('GET', `/activities/${q.id}`, { headers: await bearer(s1) });
    await call('GET', `/activities/${q.id}`, { headers: await bearer(s2) });
    expect((await call('DELETE', `/courses/${lc.cid}/members/${s2.id}`, { headers: lc.staffHeaders })).status).toBe(204);
    const d = await dashboard(lc, q.id);
    expect(d.summary).toMatchObject({ roster: 1, not_entered: 0, entered: 1, submitted: 0 });
    expect(d.students.find((s) => s.user_id === s2.id)).toMatchObject({ state: 'in_progress', removed: true });
  });

  it('two devices opening at the same time give exactly one multi-device event; a retried first device adds none', async () => {
    const lc = await liveCourse(1);
    const [s1 = lc.teacher] = lc.students;
    const q = await openExam(lc);
    await Promise.all([
      report(s1, q.id, { device_id: 'a', events: [{ id: 'oa', kind: 'open', at: 1 }] }),
      report(s1, q.id, { device_id: 'b', events: [{ id: 'ob', kind: 'open', at: 1 }] }),
    ]);
    await report(s1, q.id, { device_id: 'a', events: [{ id: 'oa2', kind: 'open', at: 2 }] });
    const v = await view(lc, q.id);
    expect(v.events.filter((e) => e.kind === 'multi_device')).toHaveLength(1);
    expect(v.students[0]).toMatchObject({ device_count: 2, suspicious_count: 1 });
  });

  it('export: suspicious leaves only in the leave column, device types listed', async () => {
    const lc = await liveCourse(1);
    const [s1 = lc.teacher] = lc.students;
    const q = await openExam(lc);
    await report(s1, q.id, { device_id: 'a', client: 'web', os: 'macos', browser: 'safari', events: [{ id: 'o', kind: 'open', at: 1 }] });
    await report(s1, q.id, { device_id: 'b', client: 'android', os: 'android', events: [{ id: 'o2', kind: 'open', at: 1 }] });
    await report(s1, q.id, { device_id: 'a', events: [{ id: 'l', kind: 'leave', left_at: 0, returned_at: 9000 }] });
    await closeExam(lc, q.id);
    const csv = await examScoresCsv(lc, q.id);
    expect(csv).toContain('裝置類型');
    // 1 leave, 1 suspicious leave (the multi-device event is not a leave), 9 s, 2 devices, both types.
    expect(csv).toMatch(/,1,1,9,2,"?Web · macOS · Safari、Android App"?/);
    // The same stored codes render in the requesting teacher's locale: English header and list join.
    await d1.prepare(`UPDATE users SET locale = 'en' WHERE id = ?`).bind(lc.teacher.id).run();
    const enCsv = await examScoresCsv(lc, q.id);
    expect(enCsv).toContain('Device types');
    expect(enCsv).toContain('"Web · macOS · Safari, Android App"');
    expect(enCsv).not.toContain('、');
  });

  it('rejects an unknown device family', async () => {
    const lc = await liveCourse(1);
    const [s1 = lc.teacher] = lc.students;
    const q = await openExam(lc);
    const r = await report(s1, q.id, { device_id: 'a', os: 'beos', events: [{ id: 'o', kind: 'open', at: 1 }] });
    expect(r.status).toBe(400);
  });
});
