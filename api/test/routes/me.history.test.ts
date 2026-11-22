/** S-ATT-03 own attendance, S-GRD-01 own statistics; gated by student_history_enabled (T-CRS-08, D-19). */
import { describe, expect, it } from 'vitest';
import { call, errCode } from '../helpers/app';
import { addMember, bearer, createUser } from '../helpers/fixtures';
import { answer, checkIn, closeAndSettle, createQuestion, drainAlarms, liveCourse, openSheet, opt, playQuestion } from '../helpers/live';

async function settledCourse() {
  const lc = await liveCourse(2);
  const [s1, s2] = lc.students;
  if (!s1 || !s2) throw new Error('fixture');
  // two settled sheets: s1 on time in both; s2 checks in only in the first
  const a1 = await openSheet(lc);
  expect((await checkIn(lc, s1, a1.id)).status).toBe(200);
  expect((await checkIn(lc, s2, a1.id)).status).toBe(200);
  await closeAndSettle(lc, a1.id);
  const a2 = await openSheet(lc);
  expect((await checkIn(lc, s1, a2.id)).status).toBe(200);
  await closeAndSettle(lc, a2.id);
  // two settled questions: s1 answers both (one right, one wrong); s2 answers none
  for (const label of ['B', 'A']) {
    const q = await createQuestion(lc);
    await playQuestion(lc, q);
    expect((await answer(s1, q, { options: [opt(q, label)] })).status).toBe(200);
    await call('POST', `/activities/${q.id}/close`, { headers: lc.staffHeaders });
    await drainAlarms(lc.stub);
  }
  return { lc, s1, s2, sheets: [a1.id, a2.id] };
}

describe('GET /courses/{cid}/me/attendance (S-ATT-03)', () => {
  it('lists own records for settled sheets, newest first, with a summary and no coordinates', async () => {
    const { lc, s1, s2, sheets } = await settledCourse();
    const r1 = await call('GET', `/courses/${lc.cid}/me/attendance`, { headers: await bearer(s1) });
    expect(r1.status).toBe(200);
    expect(r1.headers.get('Cache-Control')).toBe('private, no-store');
    const b1 = await r1.json<{ summary: Record<string, unknown>; results: Record<string, unknown>[] }>();
    expect(b1.summary).toEqual({ closed_sessions: 2, on_time: 2, late: 0, absent: 0, leave: 0, attendance_rate: 1 });
    expect(b1.results.map((r) => r.attendance_id)).toEqual([...sheets].reverse());
    expect(b1.results[0]).toMatchObject({ status: 'on_time', mode: 'quick' });
    expect(Object.keys(b1.results[0] ?? {})).not.toContain('lat');

    const b2 = await (
      await call('GET', `/courses/${lc.cid}/me/attendance`, { headers: await bearer(s2) })
    ).json<{
      summary: Record<string, unknown>;
    }>();
    expect(b2.summary).toMatchObject({ closed_sessions: 2, on_time: 1, absent: 1, attendance_rate: 0.5 });
  });
});

describe('GET /courses/{cid}/me/stats (S-GRD-01)', () => {
  it('returns own answer / correct / attendance rates, overall and per folder', async () => {
    const { lc, s1, s2 } = await settledCourse();
    const res = await call('GET', `/courses/${lc.cid}/me/stats`, { headers: await bearer(s1) });
    expect(res.status).toBe(200);
    expect(res.headers.get('Cache-Control')).toBe('private, no-store');
    const body = await res.json<Record<string, unknown>>();
    expect(body).toMatchObject({
      total_items: 2,
      answered: 2,
      correct: 1,
      answer_rate: 1,
      correct_rate: 0.5,
      closed_sessions: 2,
      on_time: 2,
      attendance_rate: 1,
    });
    expect(body.folders).toEqual([expect.objectContaining({ total_items: 2, answered: 2, answer_rate: 1 })]);

    const other = await (await call('GET', `/courses/${lc.cid}/me/stats`, { headers: await bearer(s2) })).json();
    expect(other).toMatchObject({ total_items: 2, answered: 0, answer_rate: 0, correct_rate: null, attendance_rate: 0.5 });
  });
});

describe('access (T-CRS-08 / D-19)', () => {
  it('course students only; history switch off → 403 courses.errHistoryDisabled', async () => {
    const lc = await liveCourse(1);
    const st = lc.students[0] ?? lc.teacher;
    const sh = await bearer(st);
    const ta = await createUser({ role: 'ta' });
    await addMember(lc.cid, ta, 'ta');
    const outsider = await createUser();
    for (const path of ['attendance', 'stats']) {
      expect((await call('GET', `/courses/${lc.cid}/me/${path}`, { headers: sh })).status).toBe(200);
      expect((await call('GET', `/courses/${lc.cid}/me/${path}`, { headers: lc.staffHeaders })).status).toBe(403);
      expect((await call('GET', `/courses/${lc.cid}/me/${path}`, { headers: await bearer(ta) })).status).toBe(403);
      expect((await call('GET', `/courses/${lc.cid}/me/${path}`, { headers: await bearer(outsider) })).status).toBe(404);
    }
    const { rev } = await (await call('GET', `/courses/${lc.cid}`, { headers: lc.staffHeaders })).json<{ rev: number }>();
    await call('PATCH', `/courses/${lc.cid}`, { headers: lc.staffHeaders, body: { rev, student_history_enabled: false } });
    for (const path of ['attendance', 'stats']) {
      const res = await call('GET', `/courses/${lc.cid}/me/${path}`, { headers: sh });
      expect(res.status).toBe(403);
      expect(await errCode(res)).toBe('courses.errHistoryDisabled');
    }
  });
});
