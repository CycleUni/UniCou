/**
 * Single choice with "Other" + free answer (T-QST-13, SDD §22.27): definition checks, answering, live and
 * settled stats (`other_count`), the texts in the answer list (anonymous without names, D-05), the export
 * cell, and exams where "Other" never scores.
 */
import { describe, expect, it } from 'vitest';
import { env } from 'cloudflare:workers';
import { POLICY } from '../../src/lib/policy';
import { answerCell } from '../../src/services/exports/generators';
import { call, errCode } from '../helpers/app';
import { bearer, type TestUser } from '../helpers/fixtures';
import { answer, createQuestion, drainAlarms, liveCourse, opt, playQuestion, type LiveCourse, type Question } from '../helpers/live';

const other = (s: TestUser, q: Question, text: string) => answer(s, q, { other: text } as unknown as { text: string });

async function fields(res: Response): Promise<Record<string, string>> {
  return (await res.clone().json<{ error: { fields?: Record<string, string> } }>()).error.fields ?? {};
}

async function settle(lc: LiveCourse, q: { id: string }) {
  expect((await call('POST', `/activities/${q.id}/close`, { headers: lc.staffHeaders })).status).toBe(200);
  await drainAlarms(lc.stub);
}

type Stats = { stats: { items: { option_counts: Record<string, number>; other_count?: number; correct_count: number | null }[] } };

describe('"Other" on single choice (T-QST-13)', () => {
  it('is only allowed on single-choice items, and round-trips through edit and duplicate', async () => {
    const lc = await liveCourse(0);
    for (const type of ['multi', 'text'] as const) {
      const res = await call('POST', `/courses/${lc.cid}/activities`, {
        body: { items: [{ type, prompt: 'p', allow_other: true, options: type === 'text' ? [] : [{ label: 'A' }, { label: 'B' }] }] },
        headers: lc.staffHeaders,
      });
      expect(res.status).toBe(400);
      expect(await fields(res)).toMatchObject({ 'items.0.allow_other': 'activities.validation.allowOtherType' });
    }
    const q = await createQuestion(lc, {}, { allow_other: true });
    expect(q.items[0]).toMatchObject({ allow_other: true });
    const dup = await (await call('POST', `/activities/${q.id}/duplicate`, { headers: lc.staffHeaders })).json<Question>();
    expect(dup.items[0]).toMatchObject({ allow_other: true });
    const plain = await createQuestion(lc);
    expect(plain.items[0]).toMatchObject({ allow_other: false });
  });

  it('accepts a trimmed free answer only where allowed; it is never correct', async () => {
    const lc = await liveCourse(3);
    const [s0, s1, s2] = lc.students as [TestUser, TestUser, TestUser];
    const plain = await createQuestion(lc);
    await playQuestion(lc, plain);
    const refused = await other(s0, plain, 'mine');
    expect(await errCode(refused)).toBe('live.errInvalidAnswer');
    expect(await fields(refused)).toEqual({ answer: 'live.validation.otherNotAllowed' });
    await settle(lc, plain);

    const q = await createQuestion(lc, {}, { allow_other: true });
    await playQuestion(lc, q);
    expect(await fields(await other(s0, q, '   '))).toEqual({ 'answer.other': 'live.validation.otherText' });
    expect(await fields(await other(s0, q, 'x'.repeat(POLICY.OTHER_TEXT_MAX_CHARS + 1)))).toEqual({
      'answer.other': 'live.validation.otherText',
    });
    expect((await other(s0, q, '  my own idea  ')).status).toBe(200);
    expect((await answer(s1, q, { options: [opt(q, 'B')] })).status).toBe(200);
    expect((await other(s2, q, 'another')).status).toBe(200);

    // Live stats count "Other" as a choice; the key is B, so only s1 is correct.
    const live = await (await call('GET', `/activities/${q.id}/stats`, { headers: lc.staffHeaders })).json<Stats>();
    expect(live.stats.items[0]).toMatchObject({ other_count: 2, correct_count: 1 });
    expect(live.stats.items[0]?.option_counts[opt(q, 'B')]).toBe(1);

    await settle(lc, q);
    const rows = await env.UNICOU_DB.prepare(`SELECT answer_json, is_correct FROM responses WHERE activity_id = ? ORDER BY submitted_at`)
      .bind(q.id)
      .all<{ answer_json: string; is_correct: number | null }>();
    expect(rows.results[0]).toEqual({ answer_json: JSON.stringify({ options: [], other: 'my own idea' }), is_correct: 0 });
    const settled = await (await call('GET', `/activities/${q.id}/stats`, { headers: lc.staffHeaders })).json<Stats>();
    expect(settled.stats.items[0]).toMatchObject({ other_count: 2, correct_count: 1 });
    // Plain items carry no other_count.
    const plainStats = await (await call('GET', `/activities/${plain.id}/stats`, { headers: lc.staffHeaders })).json<Stats>();
    expect(plainStats.stats.items[0]?.other_count).toBeUndefined();
  });

  it('lists the texts with the answers; anonymous questions carry no names (D-05)', async () => {
    const lc = await liveCourse(1);
    const s0 = lc.students[0] as TestUser;
    const q = await createQuestion(lc, { anonymous: true }, { allow_other: true, options: [{ label: 'A' }, { label: 'B' }] });
    await playQuestion(lc, q);
    await other(s0, q, 'secret thought');
    for (const view of ['console', 'projector']) {
      const list = await (
        await call('GET', `/activities/${q.id}/responses?view=${view}`, { headers: lc.staffHeaders })
      ).json<{ results: Record<string, unknown>[] }>();
      expect(list.results).toHaveLength(1);
      expect(list.results[0]?.answer).toEqual({ options: [], other: 'secret thought' });
      expect(list.results[0]).not.toHaveProperty('user_id');
      expect(list.results[0]).not.toHaveProperty('display_name');
    }
    // A student sees their own answer back.
    const mine = await (
      await call('GET', `/activities/${q.id}/my-response`, { headers: await bearer(s0) })
    ).json<{
      results: { answer: unknown }[];
    }>();
    expect(mine.results[0]?.answer).toEqual({ options: [], other: 'secret thought' });
  });

  it('exports 其他：<text>', () => {
    const labels = new Map([['o1', 'A']]);
    expect(answerCell(JSON.stringify({ options: [], other: '自己的想法' }), labels)).toBe('其他：自己的想法');
    expect(answerCell(JSON.stringify({ options: ['o1'] }), labels)).toBe('A');
  });

  it('is refused on exams (create and edit); one stored before the rule scores 0', async () => {
    const lc = await liveCourse(1);
    const s0 = lc.students[0] as TestUser;
    const item = { type: 'single', prompt: 'p', points: 5, options: [{ label: 'A', is_correct: true }, { label: 'B' }] };
    const refused = await call('POST', `/courses/${lc.cid}/activities`, {
      body: { kind: 'exam', title: 'Quiz', status: 'draft', items: [{ ...item, allow_other: true }] },
      headers: lc.staffHeaders,
    });
    expect(refused.status).toBe(400);
    expect(await fields(refused)).toEqual({ 'items.0.allow_other': 'exam.validation.noOther' });
    const res = await call('POST', `/courses/${lc.cid}/activities`, {
      body: { kind: 'exam', title: 'Quiz', items: [item] },
      headers: lc.staffHeaders,
    });
    const exam = await res.json<Question & { rev: number }>();
    const edit = await call('PUT', `/activities/${exam.id}`, {
      body: { rev: exam.rev, items: [{ ...item, allow_other: true }] },
      headers: lc.staffHeaders,
    });
    expect(await fields(edit)).toEqual({ 'items.0.allow_other': 'exam.validation.noOther' });
    // An exam saved with "Other" before the rule is left as it is and still plays.
    await env.UNICOU_DB.prepare(`UPDATE activity_items SET allow_other = 1 WHERE activity_id = ?`).bind(exam.id).run();
    await playQuestion(lc, exam);
    const hand = await call('POST', `/activities/${exam.id}/submission`, {
      body: { answers: [{ item_id: exam.items[0]?.id, answer: { other: 'A, obviously' } }] },
      headers: { ...(await bearer(s0)), 'Idempotency-Key': crypto.randomUUID() },
    });
    expect(hand.status).toBe(200);
    await settle(lc, exam);
    const row = await env.UNICOU_DB.prepare(`SELECT score, is_correct FROM responses WHERE activity_id = ?`)
      .bind(exam.id)
      .first<{ score: number | null; is_correct: number | null }>();
    expect(row).toEqual({ score: 0, is_correct: 0 });
  });
});
