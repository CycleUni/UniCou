/** GET /activities/{aid}/item-analysis (SDD §22.35) on a really played exam and live question. Formulas: test/services. */
import { env } from 'cloudflare:workers';
import { describe, expect, it } from 'vitest';
import { call, errCode } from '../helpers/app';
import { addMember, bearer, createUser, type TestUser } from '../helpers/fixtures';
import { answer, createQuestion, drainAlarms, liveCourse, opt, playQuestion, type LiveCourse, type Question } from '../helpers/live';

interface Analysis {
  respondent_count: number;
  items: {
    item_id: string;
    status: string;
    respondent_count: number;
    correct_rate: number | null;
    discrimination: number | null;
    flags: string[];
    options: { label: string; count: number | null; upper_share: number | null }[];
  }[];
}

async function settle(lc: LiveCourse, q: { id: string }) {
  expect((await call('POST', `/activities/${q.id}/close`, { headers: lc.staffHeaders })).status).toBe(200);
  await drainAlarms(lc.stub);
  const row = await env.UNICOU_DB.prepare(`SELECT status FROM activities WHERE id = ?`).bind(q.id).first<{ status: string }>();
  expect(row?.status).toBe('closed');
}

const analysis = async (q: { id: string }, headers: Record<string, string>) =>
  call('GET', `/activities/${q.id}/item-analysis`, { headers });

describe('item analysis', () => {
  it('a closed exam: rates agree with exam statistics, groups separate, nobody is identifiable; TAs may read, students not', async () => {
    const lc = await liveCourse(20);
    const created = await call('POST', `/courses/${lc.cid}/activities`, {
      headers: lc.staffHeaders,
      body: {
        kind: 'exam',
        title: 'Quiz',
        items: Array.from({ length: 4 }, (_, k) => ({
          type: 'single',
          prompt: `Q${k}`,
          points: 1,
          options: [{ label: 'right', is_correct: true }, { label: 'wrong' }, { label: 'never' }],
        })),
      },
    });
    expect(created.status).toBe(201);
    const q = await created.json<Question>();
    expect(await errCode(await analysis(q, lc.staffHeaders))).toBe('live.errNotClosed');
    await playQuestion(lc, q);
    expect(await errCode(await analysis(q, lc.staffHeaders))).toBe('live.errStillOpen');
    // The first ten get everything right, the rest everything wrong.
    for (const [n, s] of lc.students.entries()) {
      const answers = q.items.map((i) => ({
        item_id: i.id,
        answer: { options: [i.options.find((o) => o.label === (n < 10 ? 'right' : 'wrong'))?.id] },
      }));
      const res = await call('POST', `/activities/${q.id}/submission`, {
        body: { answers },
        headers: { ...(await bearer(s)), 'Idempotency-Key': crypto.randomUUID() },
      });
      expect(res.status).toBe(200);
    }
    await settle(lc, q);

    const res = await analysis(q, lc.staffHeaders);
    expect(res.status).toBe(200);
    const text = await res.text();
    for (const s of lc.students) expect(text).not.toContain(s.id);
    const body = JSON.parse(text) as Analysis;
    expect(body.respondent_count).toBe(20);
    expect(body.items).toHaveLength(4);
    expect(body.items[0]).toMatchObject({
      status: 'ok',
      respondent_count: 20,
      correct_rate: 0.5,
      discrimination: 1,
      flags: ['unused_distractor'],
    });
    expect(body.items[0]?.options.map((o) => [o.label, o.count, o.upper_share])).toEqual([
      ['right', 10, 1],
      ['wrong', 10, 0],
      ['never', 0, 0],
    ]);
    const stats = await (
      await call('GET', `/activities/${q.id}/exam-stats`, { headers: lc.staffHeaders })
    ).json<{ items: { item_id: string; correct_rate: number }[] }>();
    expect(body.items.map((i) => i.correct_rate)).toEqual(stats.items.map((i) => i.correct_rate));

    const ta: TestUser = await createUser();
    await addMember(lc.cid, ta, 'ta');
    expect((await analysis(q, await bearer(ta))).status).toBe(200);
    expect((await analysis(q, await bearer(lc.students[0] as TestUser))).status).toBe(403);
    expect((await analysis(q, await bearer(await createUser()))).status).toBe(404);
  });

  it('a live question with few answers says so instead of giving a rate', async () => {
    const lc = await liveCourse(3);
    const q = await createQuestion(lc);
    await playQuestion(lc, q);
    for (const s of lc.students) expect((await answer(s, q, { options: [opt(q, 'B')] })).status).toBe(200);
    await settle(lc, q);
    const body = await (await analysis(q, lc.staffHeaders)).json<Analysis>();
    expect(body.items[0]).toMatchObject({ status: 'insufficient_data', respondent_count: 3, correct_rate: null, flags: [] });
  });
});
