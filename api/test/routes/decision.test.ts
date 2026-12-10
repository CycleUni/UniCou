/**
 * The decision card (SDD §22.57.2; P1-30): stop a question, read one suggestion, act on it through the existing two
 * votes / verification question / reveal, and see whether the wrong idea was repaired.
 */
import { env } from 'cloudflare:workers';
import { describe, expect, it } from 'vitest';
import { POLICY } from '../../src/lib/policy';
import { call, errCode, testEnv } from '../helpers/app';
import { bearer, type TestUser } from '../helpers/fixtures';
import {
  advance,
  connect,
  createQuestion,
  drainAlarms,
  liveCourse,
  opt,
  playQuestion,
  type LiveCourse,
  type Question,
} from '../helpers/live';

interface Card {
  recommendation: string;
  confidence: string;
  joined: number;
  answered: number;
  correct_rate: number | null;
  nonresponse_rate: number;
  low_participation: boolean;
  distractor: { option_id: string; rate: number; clustered: boolean } | null;
  teacher_action: string | null;
  actions: { discuss: boolean; verify: { activity_id: string } | null };
}
interface View {
  card: Card | null;
  repair: { verdict: string | null; correct_rate?: number; cluster_rate?: number | null; source_activity_id: string } | null;
}

async function ok<T>(res: Response): Promise<T> {
  if (res.status !== 200) throw new Error(`${res.status} ${await res.text()}`);
  return res.json<T>();
}
const vote = async (s: TestUser, q: Question, label: string) =>
  call('POST', `/activities/${q.id}/responses`, {
    body: { item_id: q.items[0]?.id, answer: { options: [opt(q, label)] } },
    headers: { ...(await bearer(s)), 'Idempotency-Key': crypto.randomUUID() },
  });
/** One label per student, in order. */
async function votes(lc: LiveCourse, q: Question, labels: string) {
  for (const [i, label] of Array.from(labels).entries()) {
    const s = lc.students[i];
    if (s === undefined) throw new Error('not enough students');
    await ok(await vote(s, q, label));
  }
}
const take = async (lc: LiveCourse, q: Question) =>
  ok<View>(await call('POST', `/activities/${q.id}/decision`, { headers: lc.staffHeaders }));
const view = async (lc: LiveCourse, q: Question) =>
  ok<View>(await call('GET', `/activities/${q.id}/decision`, { headers: lc.staffHeaders }));
const act = (lc: LiveCourse, q: Question, action: string) =>
  call('POST', `/activities/${q.id}/decision/action`, { body: { action }, headers: lc.staffHeaders });
const rows = async (aid: string) =>
  (await env.UNICOU_DB.prepare(`SELECT * FROM decision_cards WHERE activity_id = ? ORDER BY run_no, closed_at, round`).bind(aid).all())
    .results;
const status = async (aid: string) =>
  (await env.UNICOU_DB.prepare(`SELECT status, revealed FROM activities WHERE id = ?`)
    .bind(aid)
    .first<{ status: string; revealed: number }>()) ?? null;

const tagged = (label = 'adds the digits') => ({
  options: [{ label: 'A', misconception: label }, { label: 'B', is_correct: true }, { label: 'C' }, { label: 'D' }],
});

describe('decision card', () => {
  it('stops the question without ending it, suggests discussing, and the discussion button runs the second vote', async () => {
    const lc = await liveCourse(15);
    const q = await createQuestion(lc, {}, tagged());
    await playQuestion(lc, q, { duration_sec: 60 });
    const [last] = lc.students.slice(-1) as [TestUser];
    const phone = (await connect(lc, lc.students[13] as TestUser)).socket;
    if (!phone) throw new Error('socket');
    // 13 answer (7 right, 5 on A, 1 on C); one more is connected and silent; one never joined.
    await votes(lc, q, 'BBBBBBBAAAAAC');

    const { card } = await take(lc, q);
    expect(card).toMatchObject({
      recommendation: 'discuss',
      confidence: 'low',
      answered: 13,
      joined: 14,
      low_participation: false,
      distractor: { option_id: opt(q, 'A'), clustered: true },
      actions: { discuss: true, verify: null },
    });
    expect(card?.correct_rate).toBeCloseTo(7 / 13);
    // Still up (not ended), no longer taking answers, and its timer cannot end it behind the teacher's back.
    expect(await status(q.id)).toMatchObject({ status: 'open' });
    let event = await phone.next('activity.updated');
    while (event.data.held !== true) event = await phone.next('activity.updated');
    expect(JSON.stringify(event.data)).not.toContain('adds the digits');
    advance(POLICY.LIVE_SUBMIT_GRACE_MS + 1);
    const late = await vote(last, q, 'B');
    expect([late.status, await errCode(late)]).toEqual([409, 'live.errHeld']);
    advance(120_000);
    await drainAlarms(lc.stub);
    expect(await status(q.id)).toMatchObject({ status: 'open' });
    lc.staffHeaders = await bearer(lc.teacher);

    expect((await act(lc, q, 'discuss')).status).toBe(200);
    advance(90_000);
    lc.staffHeaders = await bearer(lc.teacher);
    expect((await vote(lc.students[7] as TestUser, q, 'B')).status).toBe(200);
    expect(await rows(q.id)).toMatchObject([
      {
        round: 1,
        recommendation_effective: 'discuss',
        teacher_action: 'accepted',
        teacher_chosen_action: 'discuss',
        thresholds_version: 'global_v1',
        n_eligible: 14,
        n_roster: 15,
        n_answered: 13,
        n_correct: 7,
      },
    ]);
    // The same card cannot be acted on twice; the second vote gets its own, which cannot start a third.
    expect(await errCode(await act(lc, q, 'advance'))).toBe('learning.errNoCard');
    const second = await take(lc, q);
    expect(second.card?.actions.discuss).toBe(false);
    expect(await rows(q.id)).toHaveLength(2);
    phone.ws.close();
  });

  it('gives no suggestion when too few answered, and "move on" reveals and ends', async () => {
    const lc = await liveCourse(3);
    const q = await createQuestion(lc);
    await playQuestion(lc, q);
    await votes(lc, q, 'BB');
    expect((await take(lc, q)).card).toMatchObject({ recommendation: 'insufficient', confidence: 'insufficient' });
    expect((await act(lc, q, 'advance')).status).toBe(200);
    await drainAlarms(lc.stub);
    expect(await status(q.id)).toEqual({ status: 'closed', revealed: 1 });
    expect(await rows(q.id)).toMatchObject([{ teacher_action: 'changed', teacher_chosen_action: 'advance' }]);
    const reason = await call('PUT', `/activities/${q.id}/decision/reason`, { body: { reason: 'no_time' }, headers: lc.staffHeaders });
    expect(reason.status).toBe(200);
    expect(await rows(q.id)).toMatchObject([{ override_reason: 'no_time' }]);
  });

  it('after a reteach it opens the linked question and says whether the wrong idea is gone', async () => {
    const lc = await liveCourse(12);
    const q = await createQuestion(lc, {}, tagged('Adds the digits'));
    const check = await createQuestion(lc, { title: 'Q1b' }, tagged('adds the  digits'));
    const other = await createQuestion(lc, { title: 'unrelated' });
    const suggested = await ok<{ suggestions: { activity_id: string; shared_misconceptions: number }[] }>(
      await call('GET', `/activities/${q.id}/transfer/suggestions`, { headers: lc.staffHeaders }),
    );
    expect(suggested.suggestions[0]).toMatchObject({ activity_id: check.id, shared_misconceptions: 1 });
    expect(suggested.suggestions.map((s) => s.activity_id)).not.toContain(q.id);
    await ok(await call('PUT', `/activities/${q.id}/learning`, { body: { transfer_activity_id: check.id }, headers: lc.staffHeaders }));
    expect(other.id).not.toBe(check.id);

    await playQuestion(lc, q);
    await votes(lc, q, 'BBBAAAAAAAAA');
    const { card } = await take(lc, q);
    expect(card).toMatchObject({ recommendation: 'reteach', actions: { verify: { activity_id: check.id } } });
    expect(await ok(await act(lc, q, 'verify'))).toEqual({ action: 'verify', verify_activity_id: check.id });
    await drainAlarms(lc.stub);
    // The first question ended without showing its answer.
    expect(await status(q.id)).toEqual({ status: 'closed', revealed: 0 });
    expect((await view(lc, check)).repair).toMatchObject({ source_activity_id: q.id, verdict: null });

    // 10 of 12 right and only 1 still on the idea (8%).
    await votes(lc, check, 'BBBBBBBBBBAC');
    await ok(await call('POST', `/activities/${check.id}/close`, { headers: lc.staffHeaders }));
    await drainAlarms(lc.stub);
    const { repair } = await view(lc, check);
    expect(repair).toMatchObject({ verdict: 'repaired' });
    expect(repair?.cluster_rate).toBeCloseTo(1 / 12);
    expect(await rows(q.id)).toMatchObject([{ teacher_action: 'accepted', verify_activity_id: check.id, repair_verdict: 'repaired' }]);
  });

  it('gives a new card when the question is re-opened, and keeps the earlier record', async () => {
    const lc = await liveCourse(13);
    const q = await createQuestion(lc);
    await playQuestion(lc, q);
    await votes(lc, q, 'BBBBBBBBBBBB');
    await take(lc, q);
    expect((await act(lc, q, 'ignore')).status).toBe(200);
    await drainAlarms(lc.stub);

    advance(1_000);
    await playQuestion(lc, q);
    expect((await view(lc, q)).card).toBeNull();
    await ok(await vote(lc.students[12] as TestUser, q, 'A'));
    expect((await take(lc, q)).card).toMatchObject({ answered: 13, teacher_action: null });
    expect(await rows(q.id)).toMatchObject([
      { teacher_action: 'ignored', n_answered: 12 },
      { teacher_action: null, n_answered: 13 },
    ]);
  });

  it('computes the card after the countdown ended the question; discussing is no longer possible', async () => {
    const lc = await liveCourse(12);
    const q = await createQuestion(lc);
    await playQuestion(lc, q, { duration_sec: 30 });
    await votes(lc, q, 'BBBBBBBBBBBA');
    advance(40_000);
    await drainAlarms(lc.stub);
    lc.staffHeaders = await bearer(lc.teacher);
    const { card } = await take(lc, q);
    expect(card).toMatchObject({ recommendation: 'advance', joined: 12, actions: { discuss: false } });
    expect(await errCode(await act(lc, q, 'discuss'))).toBe('live.errClosed');
  });

  it('keeps no breakdown for an anonymous question with under five answers, and holds no user ids', async () => {
    const lc = await liveCourse(3);
    const q = await createQuestion(lc, { anonymous: true });
    await playQuestion(lc, q);
    await votes(lc, q, 'AAB');
    const { card } = await take(lc, q);
    expect(card).toMatchObject({ answered: 3, correct_rate: null, distractor: null });
    const stored = JSON.stringify(await rows(q.id));
    for (const s of lc.students) expect(stored).not.toContain(s.id);
  });

  it('is for staff and for choice questions with a key', async () => {
    const lc = await liveCourse(1);
    const poll = await createQuestion(lc, {}, { options: [{ label: 'A' }, { label: 'B' }] });
    await playQuestion(lc, poll);
    expect(await errCode(await call('POST', `/activities/${poll.id}/decision`, { headers: lc.staffHeaders }))).toBe(
      'learning.errNotSupported',
    );
    const student = await bearer(lc.students[0] as TestUser);
    expect((await call('GET', `/activities/${poll.id}/decision`, { headers: student })).status).toBe(403);
  });

  it('computes the card for 300 answers well within a second', async () => {
    const lc = await liveCourse(300);
    const q = await createQuestion(lc);
    await playQuestion(lc, q);
    for (let i = 0; i < 300; i++) await ok(await vote(lc.students[i] as TestUser, q, i % 2 ? 'A' : 'B'));
    const from = performance.now();
    const { card } = await take(lc, q);
    const ms = performance.now() - from;
    console.log(`decision card, 300 answers: ${ms.toFixed(0)} ms`);
    expect(card?.answered).toBe(300);
    expect(ms).toBeLessThan(1000);
  }, 60_000);

  it('switched off: every route is 404, config says so, and answering still works', async () => {
    const lc = await liveCourse(1);
    const q = await createQuestion(lc);
    await playQuestion(lc, q);
    const off = testEnv({ DECISION_CARD_ENABLED: '0' });
    const opts = { headers: lc.staffHeaders, env: off };
    expect(await (await call('GET', '/config', { env: off })).json()).toMatchObject({ decision_card_enabled: false });
    expect((await call('GET', `/activities/${q.id}/decision`, opts)).status).toBe(404);
    expect((await call('POST', `/activities/${q.id}/decision`, opts)).status).toBe(404);
    expect((await call('GET', `/activities/${q.id}/transfer/suggestions`, opts)).status).toBe(404);
    expect((await vote(lc.students[0] as TestUser, q, 'B')).status).toBe(200);
  });
});
