/** The deadline check runs on min(DO clock, Worker receive time + tolerance): queueing before the DO never makes an on-time answer late. */
import { describe, expect, it, vi } from 'vitest';
import { CourseLive } from '../../src/durable-objects/live/CourseLive';
import { deadlineClock } from '../../src/durable-objects/live/policies/receivedAt';
import { POLICY } from '../../src/lib/policy';
import { call } from '../helpers/app';
import { bearer } from '../helpers/fixtures';
import { advance, clock, createQuestion, liveCourse, opt, playQuestion } from '../helpers/live';

describe('deadlineClock', () => {
  it('is the DO clock without a stamp', () => {
    expect(deadlineClock(1000, undefined)).toBe(1000);
  });
  it('is the earlier of the DO clock and stamp + tolerance', () => {
    expect(deadlineClock(1100, 1000)).toBe(1100);
    expect(deadlineClock(2000, 1000)).toBe(1000 + POLICY.LIVE_RECEIVED_TOLERANCE_MS);
  });
  it('ignores a stamp from the future or one older than the max lag', () => {
    expect(deadlineClock(1000, 2000)).toBe(1000);
    expect(deadlineClock(100_000, 1000)).toBe(100_000);
    expect(deadlineClock(1000, Number.NaN)).toBe(1000);
  });
});

describe('answer deadline', () => {
  async function late(receivedAtOffset: number | null) {
    const lc = await liveCourse(1);
    const q = await createQuestion(lc);
    const { ends_at: endsAt } = await playQuestion(lc, q, { duration_sec: 10 });
    const ends_at = endsAt ?? 0;
    // The DO looks at the request 3 s past the end plus its grace (a cold start / queue), the Worker saw it just before the end.
    advance(ends_at - clock() + POLICY.LIVE_SUBMIT_GRACE_MS + 3000);
    const student = lc.students[0] ?? lc.teacher;
    const res = await lc.stub.submitAnswer({
      courseId: lc.cid,
      activityId: q.id,
      actor: { userId: student.id, courseRole: 'student', displayName: '' },
      itemId: q.items[0]?.id ?? '',
      answer: { options: [opt(q, 'B')] },
      idemKey: crypto.randomUUID(),
      bodyHash: 'h',
      ...(receivedAtOffset === null ? {} : { receivedAt: ends_at + receivedAtOffset }),
    });
    return res;
  }
  it('is time up when only the DO clock is available', async () => {
    expect(await late(null)).toMatchObject({ ok: false, code: 'live.errTimeUp' });
  });
  it('accepts an answer the Worker received before the end', async () => {
    expect(await late(-100)).toMatchObject({ ok: true });
  });
  it('still rejects one the Worker itself received after the end', async () => {
    expect(await late(POLICY.LIVE_SUBMIT_GRACE_MS + 1000)).toMatchObject({ ok: false, code: 'live.errTimeUp' });
  });
});

describe('whole-set deadline', () => {
  async function late(receivedAtOffset: number | null) {
    const lc = await liveCourse(1);
    const q = await createQuestion(lc, {
      kind: 'set',
      items: ['1 + 1 = ?', '2 + 2 = ?'].map((prompt) => ({
        type: 'single',
        prompt,
        options: [{ label: 'A' }, { label: 'B', is_correct: true }],
      })),
    });
    const { ends_at: endsAt } = await playQuestion(lc, q, { duration_sec: 10 });
    const ends_at = endsAt ?? 0;
    advance(ends_at - clock() + POLICY.LIVE_SUBMIT_GRACE_MS + 3000);
    const student = lc.students[0] ?? lc.teacher;
    return lc.stub.submitSet({
      courseId: lc.cid,
      activityId: q.id,
      actor: { userId: student.id, courseRole: 'student', displayName: '' },
      answers: q.items.map((i) => ({ itemId: i.id, answer: { options: [i.options[1]?.id ?? ''] } })),
      idemKey: crypto.randomUUID(),
      bodyHash: 'h',
      ...(receivedAtOffset === null ? {} : { receivedAt: ends_at + receivedAtOffset }),
    });
  }
  it('is time up when only the DO clock is available', async () => {
    expect(await late(null)).toMatchObject({ ok: false, code: 'live.errTimeUp' });
  });
  it('accepts a paper the Worker received before the end', async () => {
    expect(await late(-100)).toMatchObject({ ok: true });
  });
  it('still rejects one the Worker itself received after the end', async () => {
    expect(await late(POLICY.LIVE_SUBMIT_GRACE_MS + 1000)).toMatchObject({ ok: false, code: 'live.errTimeUp' });
  });

  it('the hand-in route stamps when it was received', async () => {
    const lc = await liveCourse(1);
    const student = lc.students[0] ?? lc.teacher;
    const sent = vi.spyOn(CourseLive.prototype, 'submitSet');
    try {
      const q = await createQuestion(lc, { kind: 'set' });
      await playQuestion(lc, q, { duration_sec: 10 });
      const res = await call('POST', `/activities/${q.id}/submission`, {
        body: { answers: [{ item_id: q.items[0]?.id, answer: { options: [opt(q, 'B')] } }] },
        headers: { ...(await bearer(student)), 'Idempotency-Key': crypto.randomUUID() },
      });
      expect(res.status).toBe(200);
      expect(sent.mock.calls[0]?.[0].receivedAt).toBe(clock());
    } finally {
      sent.mockRestore();
    }
  });
});
