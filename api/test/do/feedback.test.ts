import { d1 } from '../pg';
/** Class feedback (SDD §22.18; T-FBK-03, S-FBK-02, D-17): DO-only votes, anonymous shares, trend, expiry, throttle. */
import { runInDurableObject } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';
import type { FeedbackMine, FeedbackStats } from '../../src/durable-objects/live/units/feedback';
import { POLICY } from '../../src/lib/policy';
import { call, errCode } from '../helpers/app';
import { bearer } from '../helpers/fixtures';
import { advance, clock, connect, drainAlarms, evictDurableObject, liveCourse, type LiveCourse, type TestSocket } from '../helpers/live';

const setSwitch = (lc: LiveCourse, open: boolean) =>
  call('PUT', `/courses/${lc.cid}/live-feedback`, { body: { open }, headers: lc.staffHeaders });
const reset = (lc: LiveCourse) => call('POST', `/courses/${lc.cid}/live-feedback/reset`, { headers: lc.staffHeaders });
const vote = async (lc: LiveCourse, user: { id: string }, choice: string | null) =>
  call('PUT', `/courses/${lc.cid}/live-feedback/mine`, { body: { choice }, headers: await bearer(user) });

async function snapshot(lc: LiveCourse, user: { id: string }) {
  const res = await call('GET', `/courses/${lc.cid}/live`, { headers: await bearer(user) });
  return (await res.json<{ feedback: FeedbackStats & FeedbackMine }>()).feedback;
}

async function socketFor(lc: LiveCourse, user: { id: string }): Promise<TestSocket> {
  const { socket } = await connect(lc, user);
  if (socket === null) throw new Error('no socket');
  socket.send('hello', {});
  await socket.next('snapshot');
  return socket;
}

describe('class feedback', () => {
  it('is off by default; a vote while off is refused with feedback.errClosed', async () => {
    const lc = await liveCourse(1);
    const [s] = lc.students as [LiveCourse['students'][number]];
    expect(await snapshot(lc, lc.teacher)).toMatchObject({ open: false, responders: 0, trend: [] });
    expect(await snapshot(lc, s)).toEqual({ open: false, opened_at: null, round: 0, mine: null });
    const res = await vote(lc, s, 'lost');
    expect(res.status).toBe(409);
    expect(await errCode(res)).toBe('feedback.errClosed');
    const r = await reset(lc);
    expect(r.status).toBe(409);
    expect(await errCode(r)).toBe('feedback.errClosed');
  });

  it('counts each student once (latest wins), withdraws with null, and never exposes who voted', async () => {
    const lc = await liveCourse(3);
    const [a, b, c] = lc.students as [LiveCourse['students'][number], LiveCourse['students'][number], LiveCourse['students'][number]];
    expect((await setSwitch(lc, true)).status).toBe(200);

    expect(await (await vote(lc, a, 'lost')).json<FeedbackMine>()).toMatchObject({
      open: true,
      round: 1,
      mine: { choice: 'lost', expires_at: clock() + POLICY.LIVE_FEEDBACK_TTL },
    });
    await vote(lc, a, 'fast');
    await vote(lc, a, 'ok'); // a burst: only the last one counts
    await vote(lc, b, 'slow');
    await vote(lc, c, 'lost');
    expect((await (await vote(lc, c, null)).json<FeedbackMine>()).mine).toBeNull();

    const staff = await snapshot(lc, lc.teacher);
    expect(staff).toMatchObject({ open: true, round: 1, counts: { ok: 1, lost: 0, fast: 0, slow: 1 }, responders: 2 });
    expect(JSON.stringify(staff)).not.toContain(a.id);
    expect(staff.trend.at(-1)?.counts).toEqual({ ok: 1, lost: 0, fast: 0, slow: 1 });
    expect((await snapshot(lc, a)).mine?.choice).toBe('ok');

    const bad = await vote(lc, a, 'bored');
    expect(bad.status).toBe(400);
  });

  it('keeps everything in the DO: no D1 writes, nothing left after switching off', async () => {
    const lc = await liveCourse(2);
    const [a] = lc.students as [LiveCourse['students'][number]];
    await setSwitch(lc, true);
    const before = await d1
      .prepare(`SELECT tablename AS name FROM pg_tables WHERE schemaname = 'public' AND tablename LIKE '%feedback%'`)
      .all();
    expect(before.results).toEqual([]);
    await vote(lc, a, 'lost');
    expect((await setSwitch(lc, false)).status).toBe(200);
    const left = await runInDurableObject(lc.stub, (_i, state) => ({
      votes: state.storage.sql.exec<{ n: number }>(`SELECT COUNT(*) AS n FROM live_feedback`).one().n,
      trend: state.storage.sql.exec<{ n: number }>(`SELECT COUNT(*) AS n FROM live_feedback_trend`).one().n,
    }));
    expect(left).toEqual({ votes: 0, trend: 0 });
    // Reopening is a new round, starting empty.
    const reopened = await (await setSwitch(lc, true)).json<FeedbackStats>();
    expect(reopened).toMatchObject({ open: true, round: 2, responders: 0, trend: [] });
  });

  it('survives eviction while open', async () => {
    const lc = await liveCourse(1);
    const [a] = lc.students as [LiveCourse['students'][number]];
    await setSwitch(lc, true);
    await vote(lc, a, 'fast');
    await evictDurableObject(lc.stub);
    expect((await snapshot(lc, lc.teacher)).counts.fast).toBe(1);
  });

  it('pushes state to everyone, throttled shares to staff only, and the own choice to the student’s devices', async () => {
    const lc = await liveCourse(2);
    const [a, b] = lc.students as [LiveCourse['students'][number], LiveCourse['students'][number]];
    const staff = await socketFor(lc, lc.teacher);
    const sa = await socketFor(lc, a);
    const sb = await socketFor(lc, b);

    await setSwitch(lc, true);
    expect((await sb.next('feedback.state')).data).toMatchObject({ open: true, round: 1 });
    expect((await staff.next('feedback.state')).data).toMatchObject({ open: true });
    await sa.next('feedback.state');

    await vote(lc, a, 'lost');
    await vote(lc, b, 'lost');
    await vote(lc, b, 'slow');
    expect((await sa.next('feedback.mine')).data).toMatchObject({ round: 1, mine: { choice: 'lost' } });
    // One coalesced update after the throttle window.
    await drainAlarms(lc.stub, { until: clock() + POLICY.LIVE_STATS_THROTTLE_MS });
    const up = await staff.next('feedback.update');
    expect(up.data).toMatchObject({ counts: { ok: 0, lost: 1, fast: 0, slow: 1 }, responders: 2 });
    expect(staff.messages.filter((m) => m.type === 'feedback.update')).toHaveLength(1);
    expect(sb.messages.some((m) => m.type === 'feedback.update')).toBe(false);
    // Each student hears only about their own choice.
    expect(sa.messages.filter((m) => m.type === 'feedback.mine')).toHaveLength(1);
    expect(sb.messages.filter((m) => m.type === 'feedback.mine').map((m) => (m.data.mine as { choice: string }).choice)).toEqual([
      'lost',
      'slow',
    ]);

    // Reset: a new round for everyone, shares back to zero.
    const r = await (await reset(lc)).json<FeedbackStats>();
    expect(r).toMatchObject({ round: 2, responders: 0 });
    expect((await sa.next('feedback.state')).data).toMatchObject({ open: true, round: 2 });
    expect((await staff.next('feedback.update')).data).toMatchObject({ round: 2, responders: 0 });
    expect((await snapshot(lc, a)).mine).toBeNull();

    await setSwitch(lc, false);
    expect((await sa.next('feedback.state')).data).toMatchObject({ open: false });
    for (const s of [staff, sa, sb]) s.ws.close();
  });

  it('expires votes after the TTL and records the trend per minute', async () => {
    const lc = await liveCourse(2);
    const [a, b] = lc.students as [LiveCourse['students'][number], LiveCourse['students'][number]];
    await setSwitch(lc, true);
    await vote(lc, a, 'lost');
    advance(2 * 60_000);
    await vote(lc, b, 'ok');
    let s = await snapshot(lc, lc.teacher);
    expect(s.trend.map((p) => p.counts)).toEqual([
      { ok: 0, lost: 1, fast: 0, slow: 0 },
      { ok: 1, lost: 1, fast: 0, slow: 0 },
    ]);
    expect((s.trend[1]?.at ?? 0) - (s.trend[0]?.at ?? 0)).toBe(2 * 60_000);

    // a's vote expires first; the alarm drops it and pushes the change.
    await drainAlarms(lc.stub, { until: clock() + POLICY.LIVE_FEEDBACK_TTL - 60_000 });
    s = await snapshot(lc, lc.teacher);
    expect(s.counts).toEqual({ ok: 1, lost: 0, fast: 0, slow: 0 });
    expect((await snapshot(lc, a)).mine).toBeNull();
    expect((await snapshot(lc, b)).mine?.choice).toBe('ok');
  });

  it('closes with the class, after LIVE_IDLE_CLOSE without a vote, and when the course is archived', async () => {
    const lc = await liveCourse(1);
    const [a] = lc.students as [LiveCourse['students'][number]];
    await setSwitch(lc, true);
    await vote(lc, a, 'ok');
    expect((await call('POST', `/courses/${lc.cid}/class-sessions/current/end`, { headers: lc.staffHeaders })).status).toBe(200);
    expect((await snapshot(lc, lc.teacher)).open).toBe(false);

    await setSwitch(lc, true);
    advance(POLICY.LIVE_IDLE_CLOSE);
    await drainAlarms(lc.stub, { until: clock() + 1 });
    expect((await snapshot(lc, lc.teacher)).open).toBe(false);
    lc.staffHeaders = await bearer(lc.teacher); // the earlier token expired with the clock

    await setSwitch(lc, true);
    expect((await call('POST', `/courses/${lc.cid}/archive`, { headers: lc.staffHeaders })).status).toBe(200);
    expect((await snapshot(lc, lc.teacher)).open).toBe(false);
    const res = await setSwitch(lc, true);
    expect(await errCode(res)).toBe('courses.errArchived');
  });

  it('staff cannot vote; students cannot switch or reset', async () => {
    const lc = await liveCourse(1);
    const [a] = lc.students as [LiveCourse['students'][number]];
    await setSwitch(lc, true);
    expect((await call('PUT', `/courses/${lc.cid}/live-feedback/mine`, { body: { choice: 'ok' }, headers: lc.staffHeaders })).status).toBe(
      403,
    );
    expect((await call('PUT', `/courses/${lc.cid}/live-feedback`, { body: { open: false }, headers: await bearer(a) })).status).toBe(403);
    expect((await call('POST', `/courses/${lc.cid}/live-feedback/reset`, { headers: await bearer(a) })).status).toBe(403);
  });
});
