/**
 * Confidence, peer instruction (two votes), transfer checks and calibration (SDD §22.49): the whole flow through the
 * API, and what staff, students and sockets never receive.
 */
import { describe, expect, it } from 'vitest';
import { d1 } from '../pg';
import { call } from '../helpers/app';
import { bearer, type TestUser } from '../helpers/fixtures';
import {
  advance,
  connect,
  createQuestion,
  drainAlarms,
  evictDurableObject,
  hello,
  liveCourse,
  opt,
  playQuestion,
  type LiveCourse,
  type Question,
} from '../helpers/live';

type Level = 'sure' | 'unsure' | 'guess';
interface Report {
  supported: boolean;
  settings: { confidence: boolean; transfer: { activity_id: string; comparable: boolean } | null };
  two_rounds: boolean;
  answered: number;
  suppressed: boolean;
  result: {
    confidence: { answered: number; quadrants: Record<string, number> } | null;
    rounds: {
      first: { answered: number; correct_count: number; option_counts: Record<string, number> };
      second: { answered: number; correct_count: number } | null;
      revoted: number | null;
      changed: number | null;
      transitions: Record<string, number> | null;
    } | null;
    verdict: string | null;
  } | null;
  transfer_result: Record<string, unknown> | null;
}

async function vote(s: TestUser, q: Question, label: string, confidence?: Level, key = crypto.randomUUID()) {
  return call('POST', `/activities/${q.id}/responses`, {
    body: { item_id: q.items[0]?.id, answer: { options: [opt(q, label)] }, ...(confidence ? { confidence } : {}) },
    headers: { ...(await bearer(s)), 'Idempotency-Key': key },
  });
}

async function ok<T>(res: Response): Promise<T> {
  if (res.status !== 200) throw new Error(`${res.status} ${await res.text()}`);
  return res.json<T>();
}

const settings = (lc: LiveCourse, q: Question, body: Record<string, unknown>) =>
  call('PUT', `/activities/${q.id}/learning`, { body, headers: lc.staffHeaders });
const rounds = (lc: LiveCourse, q: Question, body: Record<string, unknown>) =>
  call('POST', `/activities/${q.id}/rounds`, { body, headers: lc.staffHeaders });
const report = async (lc: LiveCourse, q: Question) =>
  ok<Report>(await call('GET', `/activities/${q.id}/learning`, { headers: lc.staffHeaders }));
async function close(lc: LiveCourse, q: Question) {
  await ok(await call('POST', `/activities/${q.id}/close`, { headers: lc.staffHeaders }));
  await drainAlarms(lc.stub);
}
const code = async (res: Response) => (await res.json<{ error: { code: string } }>()).error.code;

describe('peer instruction', () => {
  it('keeps the first vote, pauses for discussion, takes one more vote and reports how answers moved', async () => {
    const lc = await liveCourse(6);
    const q = await createQuestion(lc);
    await ok(await settings(lc, q, { confidence: true }));
    await playQuestion(lc, q, { duration_sec: 60 });
    const [s1, s2, s3, s4, s5, s6] = lc.students as [TestUser, TestUser, TestUser, TestUser, TestUser, TestUser];
    const w = (await connect(lc, s6)).socket;
    await hello(w);
    if (!w) throw new Error('socket');
    // Round 1: B is right. One right, four wrong; s6 stays silent.
    for (const [s, label, c] of [
      [s1, 'B', 'sure'],
      [s2, 'A', 'sure'],
      [s3, 'A', 'unsure'],
      [s4, 'C', 'guess'],
      [s5, 'A', 'sure'],
    ] as const)
      expect((await vote(s, q, label, c)).status).toBe(200);
    expect((await report(lc, q)).result?.verdict).toBe('needs_discussion');

    const started = await ok<{ ends_at: number | null; two_round: { discussion_ends_at: number } }>(
      await rounds(lc, q, { action: 'discuss', discussion_sec: 90 }),
    );
    expect(started.ends_at).toBeNull();
    // The live event carries the countdown and no question content.
    let event = await w.next('activity.updated');
    while (!('two_round' in event.data)) event = await w.next('activity.updated');
    expect(event.data).not.toHaveProperty('items');

    const early = await vote(s1, q, 'A', 'sure');
    expect([early.status, await code(early)]).toEqual([409, 'live.errDiscussing']);
    const during = await report(lc, q);
    expect(during.result?.rounds?.second).toBeNull();
    expect(during.result?.rounds?.transitions).toBeNull();
    // Starting again changes nothing.
    await ok(await rounds(lc, q, { action: 'discuss' }));

    // Past the countdown (and past round 1's own timer): everyone may vote once more.
    advance(90_000);
    expect((await vote(s2, q, 'B', 'sure')).status).toBe(200);
    expect((await vote(s3, q, 'B', 'unsure')).status).toBe(200);
    expect((await vote(s4, q, 'B', 'unsure')).status).toBe(200);
    expect((await vote(s5, q, 'A', 'sure')).status).toBe(200);
    const twice = await vote(s2, q, 'A');
    expect([twice.status, await code(twice)]).toEqual([409, 'live.errAlreadyAnswered']);
    // s6 only joins in round 2.
    expect((await vote(s6, q, 'B')).status).toBe(200);

    const live = await report(lc, q);
    expect(live.result?.rounds).toMatchObject({
      first: { answered: 5, correct_count: 1 },
      second: { answered: 6, correct_count: 5 },
      revoted: 4,
      changed: 3,
      transitions: { right_right: 1, right_wrong: 0, wrong_right: 3, wrong_wrong: 1 },
    });
    expect(live.result?.verdict).toBe('understood_after_discussion');

    // The same after settling to D1.
    await close(lc, q);
    const settled = await report(lc, q);
    expect(settled.two_rounds).toBe(true);
    expect(settled.result).toEqual(live.result);
    // s1 never voted again: the first vote stands.
    expect(settled.result?.confidence?.quadrants).toEqual({ sure_correct: 2, sure_wrong: 1, unsure_correct: 2, unsure_wrong: 0 });

    // No per-answer output to staff carries confidence or the first vote.
    const list = await ok<{ results: unknown[] }>(await call('GET', `/activities/${q.id}/responses`, { headers: lc.staffHeaders }));
    expect(list.results).toHaveLength(6);
    expect(JSON.stringify(list)).not.toMatch(/confidence|first|revoted|sure/);
    // The student reads their own.
    const mine = await ok<{ results: { confidence?: string; answer: object }[] }>(
      await call('GET', `/activities/${q.id}/my-response`, { headers: await bearer(s2) }),
    );
    expect(mine.results[0]?.confidence).toBe('sure');
    expect(mine.results[0]?.answer).toEqual({ options: [opt(q, 'B')] });
  });

  it('tells a reconnecting student the round and whether they voted again', async () => {
    const lc = await liveCourse(1);
    const [s] = lc.students as [TestUser];
    const q = await createQuestion(lc);
    await playQuestion(lc, q);
    await vote(s, q, 'A');
    await ok(await rounds(lc, q, { action: 'discuss' }));
    await ok(await rounds(lc, q, { action: 'revote' }));
    const snap = async () => {
      const w = (await connect(lc, s)).socket;
      if (!w) throw new Error('socket');
      w.send('hello', {});
      const m = await w.next('snapshot');
      w.ws.close();
      return (m.data.activities as { two_round?: object; mine: { revoted?: boolean }[] }[])[0];
    };
    expect((await snap())?.two_round).toBeDefined();
    expect((await snap())?.mine[0]?.revoted).toBeUndefined();
    await evictDurableObject(lc.stub);
    expect((await vote(s, q, 'B')).status).toBe(200);
    expect((await snap())?.mine[0]?.revoted).toBe(true);
  });

  it('does not let anyone vote again once they saw the answer, and refuses a discussion after the reveal', async () => {
    const lc = await liveCourse(1);
    const [s] = lc.students as [TestUser];
    const q = await createQuestion(lc);
    await playQuestion(lc, q);
    await vote(s, q, 'A');
    await ok(await rounds(lc, q, { action: 'discuss', discussion_sec: 10 }));
    await ok(await call('PATCH', `/activities/${q.id}/live`, { body: { revealed: true }, headers: lc.staffHeaders }));
    advance(10_000);
    expect((await vote(s, q, 'B')).status).toBe(409);

    const other = await createQuestion(lc);
    await playQuestion(lc, other);
    await ok(await call('PATCH', `/activities/${other.id}/live`, { body: { revealed: true }, headers: lc.staffHeaders }));
    expect(await code(await rounds(lc, other, { action: 'discuss' }))).toBe('learning.errRevealed');
    expect(await code(await rounds(lc, other, { action: 'revote' }))).toBe('learning.errNoDiscussion');
  });

  it('is only for one choice question answered individually', async () => {
    const lc = await liveCourse(0);
    const q = await createQuestion(lc, {}, { type: 'text', options: [] });
    expect(await code(await settings(lc, q, { confidence: true }))).toBe('learning.errNotSupported');
    await playQuestion(lc, q);
    expect(await code(await rounds(lc, q, { action: 'discuss' }))).toBe('learning.errNotSupported');
    expect((await report(lc, q)).supported).toBe(false);
    expect((await rounds(lc, q, { action: 'discuss', discussion_sec: 5 })).status).toBe(400);
    expect((await settings(lc, q, {})).status).toBe(400);
  });
});

describe('confidence', () => {
  it('is ignored unless switched on, can be switched on while open, and is part of the request identity', async () => {
    const lc = await liveCourse(2);
    const [s1, s2] = lc.students as [TestUser, TestUser];
    const q = await createQuestion(lc);
    await playQuestion(lc, q);
    expect((await vote(s1, q, 'B', 'sure')).status).toBe(200);
    expect((await report(lc, q)).result?.confidence).toBeNull();

    await ok(await settings(lc, q, { confidence: true }));
    const key = crypto.randomUUID();
    expect((await vote(s2, q, 'A', 'sure', key)).status).toBe(200);
    expect((await vote(s2, q, 'A', 'sure', key)).status).toBe(200);
    expect(await code(await vote(s2, q, 'A', 'guess', key))).toBe('common.errIdempotencyMismatch');
    expect((await report(lc, q)).result?.confidence?.quadrants.sure_wrong).toBe(1);
    expect((await vote(s2, q, 'A', 'certain' as Level)).status).toBe(400);
  });

  it('shows no breakdown of an anonymous question with only a few answers', async () => {
    const lc = await liveCourse(5);
    const q = await createQuestion(lc, { anonymous: true });
    await ok(await settings(lc, q, { confidence: true }));
    await playQuestion(lc, q);
    for (const s of lc.students.slice(0, 4)) await vote(s, q, 'A', 'sure');
    expect(await report(lc, q)).toMatchObject({ suppressed: true, result: null, answered: 4 });
    await vote(lc.students[4] as TestUser, q, 'A', 'sure');
    expect(await report(lc, q)).toMatchObject({ suppressed: false, answered: 5 });
  });

  it('holds confidence and vote changes of an anonymous question until it is closed', async () => {
    const lc = await liveCourse(5);
    const q = await createQuestion(lc, { anonymous: true });
    await ok(await settings(lc, q, { confidence: true }));
    await playQuestion(lc, q);
    for (const s of lc.students) await vote(s, q, 'A', 'sure');
    await ok(await rounds(lc, q, { action: 'discuss' }));
    await ok(await rounds(lc, q, { action: 'revote' }));
    await vote(lc.students[0] as TestUser, q, 'B', 'guess');
    const open = (await report(lc, q)).result;
    expect(open?.confidence).toBeNull();
    expect(open?.rounds).toMatchObject({
      first: { answered: 5 },
      second: { answered: 5 },
      revoted: null,
      changed: null,
      transitions: null,
    });
    await close(lc, q);
    const closed = (await report(lc, q)).result;
    expect(closed?.confidence?.answered).toBe(5);
    expect(closed?.rounds).toMatchObject({ revoted: 1, changed: 1 });
  });
});

describe('transfer question', () => {
  it('is pushed without showing the answer and compared over the same students', async () => {
    const lc = await liveCourse(3);
    const [s1, s2, s3] = lc.students as [TestUser, TestUser, TestUser];
    const q = await createQuestion(lc);
    const t = await createQuestion(lc, { title: 'variant' });
    expect(await code(await call('POST', `/activities/${q.id}/transfer/push`, { headers: lc.staffHeaders }))).toBe(
      'learning.errNoTransfer',
    );
    await ok(await settings(lc, q, { transfer_activity_id: t.id }));
    await playQuestion(lc, q);
    await vote(s1, q, 'B');
    await vote(s2, q, 'A');
    await vote(s3, q, 'A');
    await ok(await rounds(lc, q, { action: 'discuss' }));
    await ok(await rounds(lc, q, { action: 'revote' }));
    await vote(s2, q, 'B');
    await vote(s3, q, 'B');
    await ok(await call('POST', `/activities/${q.id}/transfer/push`, { headers: lc.staffHeaders }));
    // The default horizon settles the source question and stops short of the 24-hour purge alarm;
    // draining to it would jump the fake clock a day and expire every token minted before the push.
    await drainAlarms(lc.stub);
    const source = await ok<{ revealed: boolean }>(await call('GET', `/activities/${q.id}`, { headers: lc.staffHeaders }));
    expect(source.revealed).toBe(false);
    expect((await vote(s1, t, 'B')).status).toBe(200);
    expect((await vote(s2, t, 'B')).status).toBe(200);
    expect((await vote(s3, t, 'C')).status).toBe(200);
    expect((await report(lc, q)).transfer_result).toEqual({
      matched: 3,
      first_correct: 1,
      second_correct: 3,
      transfer_correct: 2,
      conformity: { base: 3, wrong: 1 },
      gained: { base: 2, wrong: 1 },
    });
    await close(lc, t);
    expect(await code(await call('POST', `/activities/${q.id}/transfer/push`, { headers: lc.staffHeaders }))).toBe(
      'learning.errTransferNotReady',
    );
  });

  it('must be another keyed choice question of the course with the same anonymity; deleting it unlinks it', async () => {
    const lc = await liveCourse(0);
    const elsewhere = await liveCourse(0);
    const q = await createQuestion(lc);
    const bad = [
      q.id,
      (await createQuestion(elsewhere)).id,
      (await createQuestion(lc, { anonymous: true })).id,
      (await createQuestion(lc, {}, { type: 'text', options: [] })).id,
      (await createQuestion(lc, {}, { options: [{ label: 'A' }, { label: 'B' }] })).id,
    ];
    for (const id of bad) expect((await settings(lc, q, { transfer_activity_id: id })).status).toBe(400);
    const t = await createQuestion(lc);
    await ok(await settings(lc, q, { transfer_activity_id: t.id }));
    expect((await report(lc, q)).settings.transfer?.activity_id).toBe(t.id);
    expect((await call('DELETE', `/activities/${t.id}`, { headers: lc.staffHeaders })).status).toBe(204);
    expect((await report(lc, q)).settings.transfer).toBeNull();
  });
});

describe('calibration', () => {
  it('gives staff class totals with the overconfident concept, and a student their own once the answer is shown', async () => {
    const lc = await liveCourse(10);
    const q = await createQuestion(
      lc,
      { tags: ['力學'] },
      {
        options: [
          { label: 'A', misconception: '質量＝重量' },
          { label: 'B', is_correct: true },
        ],
      },
    );
    await ok(await settings(lc, q, { confidence: true }));
    await playQuestion(lc, q);
    for (const [i, s] of lc.students.entries()) await vote(s, q, i < 4 ? 'A' : 'B', i < 3 ? 'sure' : i < 6 ? 'guess' : 'sure');
    const [wrongSure, , , wrongGuess, rightGuess] = lc.students;
    const my = async (s: TestUser) =>
      ok<{ answered: number; reviews: { reason: string; due_at: number }[]; trend: unknown[] }>(
        await call('GET', `/courses/${lc.cid}/my-calibration`, { headers: await bearer(s) }),
      );
    await close(lc, q);
    // Not shown yet: nothing that would give away right or wrong.
    expect((await my(wrongSure as TestUser)).answered).toBe(0);
    await ok(await call('PATCH', `/activities/${q.id}/live`, { body: { revealed: true }, headers: lc.staffHeaders }));

    const a = await my(wrongSure as TestUser);
    expect(a.answered).toBe(1);
    expect(a.reviews.map((r) => r.reason)).toEqual(['sure_wrong']);
    expect((await my(wrongGuess as TestUser)).reviews).toEqual([]);
    expect((await my(rightGuess as TestUser)).reviews.map((r) => r.reason)).toEqual(['unsure_correct']);

    const staff = await ok<{ status: string; respondent_count: number; overconfident: unknown[] }>(
      await call('GET', `/courses/${lc.cid}/calibration`, { headers: lc.staffHeaders }),
    );
    expect(staff).toMatchObject({
      status: 'ok',
      respondent_count: 10,
      overconfident: [{ activity_id: q.id, answered: 10, sure_wrong: 3, share: 0.3, concepts: ['質量＝重量'] }],
    });
    for (const s of lc.students) expect(JSON.stringify(staff)).not.toContain(s.id);
  });

  it('still answers when a reason holds text that JSON can hold and Postgres cannot', async () => {
    const lc = await liveCourse(1);
    const [s] = lc.students as [TestUser];
    const q = await createQuestion(lc);
    await ok(await settings(lc, q, { confidence: true }));
    await playQuestion(lc, q);
    await ok(await vote(s, q, 'A', 'sure'));
    await close(lc, q);
    await ok(await call('PATCH', `/activities/${q.id}/live`, { body: { revealed: true }, headers: lc.staffHeaders }));
    await d1
      .prepare('UPDATE responses SET answer_json = ? WHERE item_id = ?')
      .bind(JSON.stringify({ options: [opt(q, 'A')], confidence: 'sure', reason: '\0 \ud800' }), q.items[0]?.id)
      .run();

    const headers = await bearer(s);
    expect(await ok(await call('GET', `/courses/${lc.cid}/my-calibration`, { headers }))).toMatchObject({ answered: 1 });
    expect(await ok(await call('GET', `/courses/${lc.cid}/calibration`, { headers: lc.staffHeaders }))).toMatchObject({ answered: 1 });
  });
});
