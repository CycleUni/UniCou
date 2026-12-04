/**
 * Exam proctoring (T-EXAM-09, S-EXAM-03; D-07; SDD §22.28): students report leaving the paper and the
 * devices that opened it while the exam is open; > 5 s is suspicious; idempotent per client event id; staff
 * get live pushes and read the log (also after close); the exam_scores export carries the totals. Nothing
 * is ever done to the student automatically.
 */
import { env } from 'cloudflare:workers';
import { describe, expect, it } from 'vitest';
import { processExport } from '../../src/services/exports/exports';
import { call, errCode } from '../helpers/app';
import { bearer, type TestUser } from '../helpers/fixtures';
import { advance, connect, drainAlarms, liveCourse, playQuestion, type LiveCourse, type Question } from '../helpers/live';

const ITEMS = [{ type: 'single', prompt: 'Q', points: 1, options: [{ label: 'a', is_correct: true }, { label: 'b' }] }];

async function openExam(lc: LiveCourse): Promise<{ id: string }> {
  const res = await call('POST', `/courses/${lc.cid}/activities`, {
    body: { kind: 'exam', title: 'Quiz', items: ITEMS },
    headers: lc.staffHeaders,
  });
  expect(res.status).toBe(201);
  const q = await res.json<{ id: string }>();
  await playQuestion(lc, q as unknown as Question);
  advance(60_000); // the exam has been open for a minute (leaves are clamped to that)
  return q;
}

const report = async (s: TestUser, aid: string, body: Record<string, unknown>) =>
  call('POST', `/activities/${aid}/monitor-events`, { body, headers: await bearer(s) });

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
    expect(v.students[0]).toMatchObject({ user_id: s1.id, leave_count: 2, suspicious_count: 1, away_ms: 11_000, device_count: 2 });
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
      })
    ).json<{ id: string }>();
    expect(await processExport(env, job.id, 1)).toBe('done');
    const done = await env.UNICOU_DB.prepare(`SELECT r2_key FROM export_jobs WHERE id = ?`).bind(job.id).first<{ r2_key: string }>();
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
