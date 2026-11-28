/**
 * CourseLive with scored exams (M5-B06): storage columns, adoption of an orphaned exam, scores surviving
 * restarts between hand-in and settle, and the verify batch writing submission scores (SDD §10.3.4–§10.3.7).
 */
import { env } from 'cloudflare:workers';
import { runInDurableObject } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';
import { ensureExamColumns } from '../../src/durable-objects/live/units/examStore';
import { unwrap } from '../../src/services/live/liveClient';
import { call } from '../helpers/app';
import { bearer, type TestUser } from '../helpers/fixtures';
import { drainAlarms, evictDurableObject, liveCourse, playQuestion, unitPhase, type LiveCourse, type Question } from '../helpers/live';

async function createExam(lc: LiveCourse, over: Record<string, unknown> = {}): Promise<Question> {
  const res = await call('POST', `/courses/${lc.cid}/activities`, {
    body: {
      kind: 'exam',
      title: 'Quiz',
      exam: { multi_scoring: 'per_option' },
      items: [
        {
          type: 'multi',
          prompt: 'Primes',
          points: 3,
          options: [{ label: '2', is_correct: true }, { label: '3', is_correct: true }, { label: '4' }],
        },
        { type: 'text', prompt: 'Why?', points: 2 },
      ],
      ...over,
    },
    headers: lc.staffHeaders,
  });
  if (res.status !== 201) throw new Error(`createExam ${res.status} ${await res.text()}`);
  return res.json();
}

const opt = (q: Question, label: string) => q.items[0]?.options.find((o) => o.label === label)?.id ?? '';

async function handIn(s: TestUser, q: Question, answers: unknown[]) {
  return call('POST', `/activities/${q.id}/submission`, {
    body: { answers },
    headers: { ...(await bearer(s)), 'Idempotency-Key': crypto.randomUUID() },
  });
}

describe('CourseLive exam storage and settle', () => {
  it('adds the score / order_seed columns idempotently', async () => {
    const lc = await liveCourse(0);
    const cols = await runInDurableObject(lc.stub, (_i, state) => {
      ensureExamColumns(state.storage.sql);
      ensureExamColumns(state.storage.sql);
      const names = (t: string) =>
        state.storage.sql
          .exec<{ name: string }>(`SELECT name FROM pragma_table_info(?)`, t)
          .toArray()
          .map((r) => r.name);
      return { answers: names('live_answers'), subs: names('live_submissions') };
    });
    expect(cols.answers).toContain('score');
    expect(cols.subs).toContain('order_seed');
  });

  it('scores are stored with the answer and survive restarts before settle', async () => {
    const lc = await liveCourse(2);
    const [s1 = lc.teacher, s2 = lc.teacher] = lc.students;
    const q = await createExam(lc);
    await playQuestion(lc, q);
    expect((await handIn(s1, q, [{ item_id: q.items[0]?.id, answer: { options: [opt(q, '2')] } }])).status).toBe(200);
    expect(
      (
        await handIn(s2, q, [
          { item_id: q.items[0]?.id, answer: { options: [opt(q, '2'), opt(q, '3')] } },
          { item_id: q.items[1]?.id, answer: { text: 'because' } },
        ])
      ).status,
    ).toBe(200);
    const live = await runInDurableObject(lc.stub, (_i, state) =>
      state.storage.sql.exec<{ user_id: string; score: number | null }>(`SELECT user_id, score FROM live_answers ORDER BY lseq`).toArray(),
    );
    expect(live.map((r) => r.score)).toEqual([2, 3, null]); // per_option: 2 of 3 options right → 2
    await evictDurableObject(lc.stub);
    expect((await call('POST', `/activities/${q.id}/close`, { headers: lc.staffHeaders })).status).toBe(200);
    await evictDurableObject(lc.stub);
    await drainAlarms(lc.stub);
    expect(await unitPhase(lc.stub, q.id)).toBe('closed');
    const subs = await env.UNICOU_DB.prepare(
      `SELECT user_id, status, auto_score, manual_score, total_score, order_seed FROM submissions WHERE activity_id = ? ORDER BY user_id`,
    )
      .bind(q.id)
      .all<Record<string, number | string | null>>();
    const by = new Map(subs.results.map((r) => [r.user_id, r]));
    expect(by.get(s1.id)).toMatchObject({ status: 'graded', auto_score: 2, manual_score: null, total_score: 2 });
    expect(by.get(s2.id)).toMatchObject({ status: 'submitted', auto_score: 3, total_score: 3 });
    expect(by.get(s1.id)?.order_seed).toEqual(expect.any(Number));
  });

  it('an orphaned exam (DO storage lost) is adopted with its kind, settings and points', async () => {
    const lc = await liveCourse(1);
    const s = lc.students[0] ?? lc.teacher;
    const q = await createExam(lc);
    await playQuestion(lc, q);
    await runInDurableObject(lc.stub, (_i, state) => {
      state.storage.sql.exec(`DELETE FROM live_units WHERE unit_id = ?`, q.id);
    });
    unwrap(await lc.stub.settle({ courseId: lc.cid, unitId: q.id, kind: 'activity' }));
    const cfg = await runInDurableObject(
      lc.stub,
      (_i, state) =>
        JSON.parse(
          state.storage.sql.exec<{ config_json: string }>(`SELECT config_json FROM live_units WHERE unit_id = ?`, q.id).one().config_json,
        ) as { kind: string; exam: { multi_scoring: string }; items: { points: number }[] },
    );
    expect(cfg).toMatchObject({ kind: 'exam', exam: { multi_scoring: 'per_option' } });
    expect(cfg.items.map((i) => i.points)).toEqual([3, 2]);
    expect((await handIn(s, q, [{ item_id: q.items[0]?.id, answer: { options: [opt(q, '2'), opt(q, '3')] } }])).status).toBe(200);
    await call('POST', `/activities/${q.id}/close`, { headers: lc.staffHeaders });
    await drainAlarms(lc.stub);
    const sub = await env.UNICOU_DB.prepare(`SELECT status, total_score FROM submissions WHERE activity_id = ?`).bind(q.id).first();
    expect(sub).toMatchObject({ status: 'graded', total_score: 3 });
  });

  it('exams outlive the class session (SDD §10.3.2)', async () => {
    const lc = await liveCourse(0);
    const q = await createExam(lc);
    await playQuestion(lc, q);
    const res = await call('POST', `/courses/${lc.cid}/class-sessions/current/end`, { headers: lc.staffHeaders });
    expect(await res.json()).toMatchObject({ closed: [] });
    expect(await unitPhase(lc.stub, q.id)).toBe('open');
  });
});
