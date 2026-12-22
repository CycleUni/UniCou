/** GRD rules: answer rate, correct rate (keyless excluded from the denominator), attendance rate; only closed units; anonymous excluded per student. */
import { env } from 'cloudflare:workers';
import { describe, expect, it } from 'vitest';
import { folderStats, studentStats, summaryStats } from '../../src/services/stats/stats';
import { call } from '../helpers/app';
import {
  answer,
  checkIn,
  closeAndSettle,
  createQuestion,
  drainAlarms,
  liveCourse,
  openSheet,
  opt,
  playQuestion,
  type LiveCourse,
  type Question,
} from '../helpers/live';

async function closeQ(lc: LiveCourse, q: Question) {
  await call('POST', `/activities/${q.id}/close`, { headers: lc.staffHeaders });
  await drainAlarms(lc.stub);
}

describe('statistics formulas', () => {
  it('answer rate, correct rate and attendance rate per student', async () => {
    const lc = await liveCourse(2);
    const [a, b] = lc.students;
    // Q1 keyed (B correct); Q2 keyless; Q3 still live (excluded); Q4 anonymous (excluded per student)
    const q1 = await createQuestion(lc);
    const q2 = await createQuestion(lc, {}, { options: [{ label: 'X' }, { label: 'Y' }] });
    const q3 = await createQuestion(lc);
    const q4 = await createQuestion(lc, { anonymous: true });
    for (const q of [q1, q2, q4]) await playQuestion(lc, q);
    await answer(a ?? lc.teacher, q1, { options: [opt(q1, 'B')] }); // correct
    await answer(b ?? lc.teacher, q1, { options: [opt(q1, 'A')] }); // wrong
    await answer(a ?? lc.teacher, q2, { options: [opt(q2, 'X')] }); // keyless
    await answer(a ?? lc.teacher, q4, { options: [opt(q4, 'B')] });
    for (const q of [q1, q2, q4]) await closeQ(lc, q);
    await playQuestion(lc, q3);
    await answer(b ?? lc.teacher, q3, { options: [opt(q3, 'B')] });

    const s1 = await openSheet(lc);
    await checkIn(lc, a ?? lc.teacher, s1.id);
    await closeAndSettle(lc, s1.id);
    const s2 = await openSheet(lc);
    await closeAndSettle(lc, s2.id);

    const page = await studentStats(env, lc.cid, { limit: 10 });
    const byId = new Map(page.results.map((r) => [r.user_id, r]));
    // total items = q1 + q2 (q3 live, q4 anonymous)
    expect(byId.get(a?.id ?? '')).toMatchObject({ total_items: 2, answered: 2, correct: 1, answer_rate: 1, correct_rate: 1 }); // 1 / (2 − 1 keyless)
    expect(byId.get(b?.id ?? '')).toMatchObject({ total_items: 2, answered: 1, correct: 0, answer_rate: 0.5, correct_rate: 0 });

    const sum = await summaryStats(env, lc.cid, { limit: 10 });
    expect(sum.closed_sessions).toBe(2);
    expect(sum.results.find((r) => r.user_id === a?.id)).toMatchObject({ on_time: 1, absent: 1, attendance_rate: 0.5 });
    expect(sum.results.find((r) => r.user_id === b?.id)).toMatchObject({ on_time: 0, attendance_rate: 0 });

    const folders = await folderStats(env, lc.cid);
    expect(folders.roster_count).toBe(2);
    const today = folders.results[0];
    // folder level includes the anonymous q4: 3 items × 2 students = 6 slots, 4 responses
    expect(today).toMatchObject({ activities: 3, items: 3, responses: 4, answer_rate: 0.6667 });
    expect(today?.correct_rate).toBeCloseTo(2 / 3, 3); // q1 correct + q4 correct over (4 − 1 keyless)
  });

  it('null rates when there is nothing to divide by', async () => {
    const lc = await liveCourse(1);
    const page = await studentStats(env, lc.cid, { limit: 10 });
    expect(page.results[0]).toMatchObject({ total_items: 0, answer_rate: null, correct_rate: null });
  });
});
