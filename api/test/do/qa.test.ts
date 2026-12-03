/** Anonymous Q&A wall (SDD §22.20; T-INT-05/06, S-INT-03/04, D-05, D-22): DO-only, anonymous, limits, moderation, push. */
import { env } from 'cloudflare:workers';
import { runInDurableObject } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';
import type { QaQuestion, QaView } from '../../src/durable-objects/live/units/qa';
import { POLICY } from '../../src/lib/policy';
import { call, errCode } from '../helpers/app';
import { bearer } from '../helpers/fixtures';
import { advance, clock, connect, drainAlarms, liveCourse, type LiveCourse, type TestSocket } from '../helpers/live';

type Student = LiveCourse['students'][number];

const setSwitch = (lc: LiveCourse, open: boolean) =>
  call('PUT', `/courses/${lc.cid}/live-qa`, { body: { open }, headers: lc.staffHeaders });
const clear = (lc: LiveCourse) => call('POST', `/courses/${lc.cid}/live-qa/clear`, { headers: lc.staffHeaders });
const ask = async (lc: LiveCourse, user: { id: string }, text: string) =>
  call('POST', `/courses/${lc.cid}/live-qa/questions`, { body: { text }, headers: await bearer(user) });
const vote = async (lc: LiveCourse, user: { id: string }, qid: string, up = true) =>
  call('PUT', `/courses/${lc.cid}/live-qa/questions/${qid}/vote`, { body: { up }, headers: await bearer(user) });
const moderate = (lc: LiveCourse, qid: string, body: Record<string, unknown>) =>
  call('PATCH', `/courses/${lc.cid}/live-qa/questions/${qid}`, { body, headers: lc.staffHeaders });

async function wall(lc: LiveCourse, user: { id: string }): Promise<QaView> {
  const res = await call('GET', `/courses/${lc.cid}/live`, { headers: await bearer(user) });
  return (await res.json<{ qa: QaView }>()).qa;
}

async function asked(lc: LiveCourse, user: { id: string }, text: string): Promise<QaQuestion> {
  const res = await ask(lc, user, text);
  expect(res.status).toBe(201);
  advance(POLICY.LIVE_QA_ASK_COOLDOWN); // the next question by anyone is allowed at once
  return res.json<QaQuestion>();
}

async function socketFor(lc: LiveCourse, user: { id: string }): Promise<TestSocket> {
  const { socket } = await connect(lc, user);
  if (socket === null) throw new Error('no socket');
  socket.send('hello', {});
  await socket.next('snapshot');
  return socket;
}

describe('Q&A wall', () => {
  it('is off by default; a question while off is refused with qa.errClosed', async () => {
    const lc = await liveCourse(1);
    const [a] = lc.students as [Student];
    expect(await wall(lc, a)).toEqual({ open: false, opened_at: null, questions: [] });
    const res = await ask(lc, a, 'hello?');
    expect(res.status).toBe(409);
    expect(await errCode(res)).toBe('qa.errClosed');
  });

  it('posts anonymously, counts one upvote per student, sorts pinned → votes → time, and never exposes who', async () => {
    const lc = await liveCourse(3);
    const [a, b, c] = lc.students as [Student, Student, Student];
    expect((await setSwitch(lc, true)).status).toBe(200);

    const q1 = await asked(lc, a, '  第一題：期中考範圍？  ');
    expect(q1).toMatchObject({ text: '第一題：期中考範圍？', votes: 0, answered: false, pinned: false, mine: true, voted: false });
    const q2 = await asked(lc, b, 'Second question');

    expect(await (await vote(lc, b, q1.id)).json<QaQuestion>()).toMatchObject({ votes: 1, voted: true, mine: false });
    await vote(lc, b, q1.id); // idempotent
    await vote(lc, c, q1.id);
    await vote(lc, c, q2.id);
    expect(await (await vote(lc, c, q2.id, false)).json<QaQuestion>()).toMatchObject({ votes: 0, voted: false });

    const own = await vote(lc, a, q1.id);
    expect(own.status).toBe(409);
    expect(await errCode(own)).toBe('qa.errOwnQuestion');

    const staff = await wall(lc, lc.teacher);
    expect(staff.questions.map((q) => [q.id, q.votes])).toEqual([
      [q1.id, 2],
      [q2.id, 0],
    ]);
    expect(staff.questions[0]).not.toHaveProperty('mine');
    expect(staff.questions[0]?.hidden).toBe(false);
    const raw = JSON.stringify(staff) + JSON.stringify(await wall(lc, c));
    for (const s of [a, b, c]) expect(raw).not.toContain(s.id);

    // Pinned first regardless of votes.
    expect((await moderate(lc, q2.id, { pinned: true })).status).toBe(200);
    expect((await wall(lc, c)).questions.map((q) => q.id)).toEqual([q2.id, q1.id]);
    expect((await wall(lc, a)).questions.find((q) => q.id === q1.id)).toMatchObject({ mine: true });
    expect((await wall(lc, b)).questions.find((q) => q.id === q1.id)).toMatchObject({ mine: false, voted: true });
  });

  it('validates the text and enforces the cooldown, the per-student cap and the switch', async () => {
    const lc = await liveCourse(1);
    const [a] = lc.students as [Student];
    await setSwitch(lc, true);
    expect((await ask(lc, a, '   ')).status).toBe(400);
    expect((await ask(lc, a, 'x'.repeat(POLICY.LIVE_QA_MAX_CHARS + 1))).status).toBe(400);
    expect((await ask(lc, a, '問'.repeat(POLICY.LIVE_QA_MAX_CHARS))).status).toBe(201);

    const fast = await ask(lc, a, 'again');
    expect(fast.status).toBe(429);
    expect(await errCode(fast)).toBe('qa.errTooFast');

    advance(POLICY.LIVE_QA_ASK_COOLDOWN);
    for (let i = 1; i < POLICY.LIVE_QA_MAX_PER_USER; i++) await asked(lc, a, `q${i}`);
    const full = await ask(lc, a, 'one too many');
    expect(full.status).toBe(409);
    expect(await errCode(full)).toBe('qa.errFull');

    // Withdrawing one frees a slot.
    const mine = (await wall(lc, a)).questions[0];
    expect((await call('DELETE', `/courses/${lc.cid}/live-qa/questions/${mine?.id}`, { headers: await bearer(a) })).status).toBe(204);
    expect((await ask(lc, a, 'now fits')).status).toBe(201);

    // Off: no new questions or votes, but the list stays.
    advance(POLICY.LIVE_QA_ASK_COOLDOWN);
    await setSwitch(lc, false);
    expect(await errCode(await ask(lc, a, 'late'))).toBe('qa.errClosed');
    const off = await wall(lc, a);
    expect(off.open).toBe(false);
    expect(off.questions).toHaveLength(POLICY.LIVE_QA_MAX_PER_USER);
  });

  it('staff mark answered, hide and unhide; students never see hidden questions or votes on them', async () => {
    const lc = await liveCourse(2);
    const [a, b] = lc.students as [Student, Student];
    await setSwitch(lc, true);
    const q = await asked(lc, a, 'spam');
    expect(await (await moderate(lc, q.id, { answered: true })).json<QaQuestion>()).toMatchObject({ answered: true, hidden: false });
    expect(await (await moderate(lc, q.id, { hidden: true })).json<QaQuestion>()).toMatchObject({ hidden: true });
    expect((await wall(lc, a)).questions).toEqual([]);
    expect((await wall(lc, lc.teacher)).questions[0]).toMatchObject({ id: q.id, hidden: true });
    expect(await errCode(await vote(lc, b, q.id))).toBe('qa.errNotFound');
    await moderate(lc, q.id, { hidden: false });
    expect((await wall(lc, b)).questions.map((x) => x.id)).toEqual([q.id]);

    expect((await moderate(lc, q.id, {})).status).toBe(400);
    expect((await moderate(lc, '01890000-0000-7000-8000-000000000000', { pinned: true })).status).toBe(404);
  });

  it('pushes questions to everyone, hides from students only, throttles vote counts, and tells only the voter', async () => {
    const lc = await liveCourse(2);
    const [a, b] = lc.students as [Student, Student];
    const staff = await socketFor(lc, lc.teacher);
    const sa = await socketFor(lc, a);
    const sb = await socketFor(lc, b);

    await setSwitch(lc, true);
    expect((await sb.next('qa.state')).data).toMatchObject({ open: true });
    await sa.next('qa.state');
    await staff.next('qa.state');

    const q = await asked(lc, a, 'pushed?');
    const pushed = (await sb.next('qa.question')).data;
    expect(pushed).toMatchObject({ id: q.id, text: 'pushed?', votes: 0 });
    expect(pushed).not.toHaveProperty('hidden');
    expect((await sa.next('qa.mine')).data).toEqual({ id: q.id, mine: true });
    expect(sb.messages.some((m) => m.type === 'qa.mine')).toBe(false);
    await staff.next('qa.question');

    await vote(lc, b, q.id);
    expect((await sb.next('qa.voted')).data).toEqual({ id: q.id, voted: true });
    await drainAlarms(lc.stub, { until: clock() + POLICY.LIVE_STATS_THROTTLE_MS });
    expect((await sa.next('qa.votes')).data).toEqual({ votes: [{ id: q.id, votes: 1 }] });
    expect(sa.messages.some((m) => m.type === 'qa.voted')).toBe(false);

    await moderate(lc, q.id, { hidden: true });
    expect((await sb.next('qa.removed')).data).toEqual({ id: q.id });
    expect((await staff.next('qa.question')).data).toMatchObject({ id: q.id, hidden: true });
    expect(staff.messages.some((m) => m.type === 'qa.removed')).toBe(false);

    await clear(lc);
    expect((await sa.next('qa.state')).data).toMatchObject({ open: false, cleared: true });
    for (const s of [staff, sa, sb]) s.ws.close();
  });

  it('keeps everything in the DO and clears with the class, after LIVE_IDLE_CLOSE, and when archived', async () => {
    const lc = await liveCourse(1);
    const [a] = lc.students as [Student];
    await setSwitch(lc, true);
    await asked(lc, a, 'q');
    const tables = await env.UNICOU_DB.prepare(`SELECT name FROM sqlite_master WHERE type = 'table' AND name LIKE '%qa%'`).all();
    expect(tables.results).toEqual([]);

    expect(await (await clear(lc)).json<QaView>()).toEqual({ open: false, opened_at: null, questions: [] });
    const left = await runInDurableObject(lc.stub, (_i, state) => ({
      q: state.storage.sql.exec<{ n: number }>(`SELECT COUNT(*) AS n FROM live_qa_question`).one().n,
      v: state.storage.sql.exec<{ n: number }>(`SELECT COUNT(*) AS n FROM live_qa_vote`).one().n,
    }));
    expect(left).toEqual({ q: 0, v: 0 });

    await setSwitch(lc, true);
    await asked(lc, a, 'q');
    expect((await call('POST', `/courses/${lc.cid}/class-sessions/current/end`, { headers: lc.staffHeaders })).status).toBe(200);
    expect(await wall(lc, lc.teacher)).toEqual({ open: false, opened_at: null, questions: [] });

    await setSwitch(lc, true);
    await asked(lc, a, 'q');
    await setSwitch(lc, false); // off keeps the list, but it still goes when idle
    advance(POLICY.LIVE_IDLE_CLOSE);
    await drainAlarms(lc.stub, { until: clock() + 1 });
    lc.staffHeaders = await bearer(lc.teacher); // the earlier token expired with the clock
    expect((await wall(lc, lc.teacher)).questions).toEqual([]);

    await setSwitch(lc, true);
    expect((await call('POST', `/courses/${lc.cid}/archive`, { headers: lc.staffHeaders })).status).toBe(200);
    expect((await wall(lc, lc.teacher)).open).toBe(false);
    expect(await errCode(await setSwitch(lc, true))).toBe('courses.errArchived');
    expect(await errCode(await ask(lc, a, 'archived?'))).toBe('courses.errArchived');
  });

  it('staff cannot ask or vote; students cannot switch, clear or moderate', async () => {
    const lc = await liveCourse(1);
    const [a] = lc.students as [Student];
    await setSwitch(lc, true);
    const q = await asked(lc, a, 'q');
    expect((await call('POST', `/courses/${lc.cid}/live-qa/questions`, { body: { text: 'x' }, headers: lc.staffHeaders })).status).toBe(
      403,
    );
    expect(
      (await call('PUT', `/courses/${lc.cid}/live-qa/questions/${q.id}/vote`, { body: { up: true }, headers: lc.staffHeaders })).status,
    ).toBe(403);
    const h = await bearer(a);
    expect((await call('PUT', `/courses/${lc.cid}/live-qa`, { body: { open: false }, headers: h })).status).toBe(403);
    expect((await call('POST', `/courses/${lc.cid}/live-qa/clear`, { headers: h })).status).toBe(403);
    expect((await call('PATCH', `/courses/${lc.cid}/live-qa/questions/${q.id}`, { body: { hidden: true }, headers: h })).status).toBe(403);
  });
});
