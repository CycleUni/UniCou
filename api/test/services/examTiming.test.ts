import { describe, expect, it } from 'vitest';
import {
  examAccess,
  examSettingsOf,
  examWindow,
  lastMoment,
  studentDeadline,
  type ExamTiming,
  type PersonalWindow,
} from '../../src/durable-objects/live/policies/exam';
import { POLICY } from '../../src/lib/policy';

/**
 * Exam time from the start (`exam.timing = 'personal'`): the pure judgement every caller uses. T0 = the exam opened;
 * the exam lasts 30 minutes.
 */
const T0 = 1_800_000_000_000;
const MIN = 60_000;
const LEN = 30 * MIN;
const GRACE = POLICY.LIVE_SUBMIT_GRACE_MS;

const timing = (over: Partial<ExamTiming> & { started?: number | null; length?: number | null } = {}): ExamTiming => {
  const { started = null, length = LEN, ...rest } = over;
  return {
    phase: 'open',
    now: T0,
    endsAt: null,
    effectiveEndAt: null,
    closeReason: null,
    generalEndedAt: null,
    makeup: false,
    own: { started_at: started, duration_ms: length },
    ...rest,
  };
};
const extra = (min: number): PersonalWindow => ({ extra_ms: min * MIN, makeup_starts_at: null, makeup_ends_at: null });
const makeup = (from: number, to: number, extraMin: number | null = null): PersonalWindow => ({
  extra_ms: extraMin === null ? null : extraMin * MIN,
  makeup_starts_at: from,
  makeup_ends_at: to,
});

describe('exam settings: review, timing, latest_end_at, score_on_submit', () => {
  it('reads what is missing or malformed as the old behaviour', () => {
    for (const json of [null, '{}', '{"review":"x","timing":1,"latest_end_at":"soon","score_on_submit":"yes"}'])
      expect(examSettingsOf(json)).toMatchObject({ review: 'full', timing: 'class', latest_end_at: null, score_on_submit: false });
    expect(examSettingsOf('{"review":"score","timing":"personal","latest_end_at":5000,"score_on_submit":true}')).toMatchObject({
      review: 'score',
      timing: 'personal',
      latest_end_at: 5000,
      score_on_submit: true,
    });
    // A class end belongs to personal timing only.
    expect(examSettingsOf('{"timing":"class","latest_end_at":5000}').latest_end_at).toBeNull();
  });
});

describe('a student deadline that counts from their start', () => {
  it('has none until they start, then start + length, whatever the others do', () => {
    expect(examAccess(timing(), null)).toEqual({ open: true, ends_at: null, state: 'class' });
    const at = (now: number) => examAccess(timing({ now, started: T0 + 10 * MIN }), null);
    expect(at(T0 + 11 * MIN)).toEqual({ open: true, ends_at: T0 + 40 * MIN, state: 'class' });
    expect(at(T0 + 40 * MIN + GRACE).open).toBe(true);
    expect(at(T0 + 40 * MIN + GRACE + 1)).toEqual({ open: false, ends_at: T0 + 40 * MIN, state: 'ended' });
  });

  it('is cut by the class end; a late starter gets what is left and nobody starts after it', () => {
    const E = T0 + 60 * MIN;
    expect(examAccess(timing({ now: T0 + 50 * MIN, started: T0 + 45 * MIN, endsAt: E }), null).ends_at).toBe(E);
    expect(examAccess(timing({ now: E - 1, endsAt: E }), null).open).toBe(true);
    // No grace for a start: the grace is for a paper on its way.
    expect(examAccess(timing({ now: E + 1, endsAt: E }), null).open).toBe(false);
  });

  it('adds the extension to the length and to the class end', () => {
    const E = T0 + 60 * MIN;
    expect(examAccess(timing({ now: T0 + 1, started: T0, endsAt: E }), extra(10)).ends_at).toBe(T0 + 40 * MIN);
    expect(examAccess(timing({ now: T0 + 50 * MIN, started: T0 + 50 * MIN, endsAt: E }), extra(10)).ends_at).toBe(E + 10 * MIN);
    // An extension also lets them start later than the class.
    expect(examAccess(timing({ now: E + 5 * MIN, endsAt: E }), extra(10)).open).toBe(true);
    expect(examAccess(timing({ now: T0 + 35 * MIN, started: T0, endsAt: E }), extra(10)).state).toBe('extended');
  });

  it('without a length, ends at the class end plus their extra, or never', () => {
    const E = T0 + 60 * MIN;
    expect(examAccess(timing({ now: T0 + 1, started: T0, length: null, endsAt: E }), extra(5)).ends_at).toBe(E + 5 * MIN);
    expect(examAccess(timing({ now: T0 + 99 * MIN, started: T0, length: null }), null)).toEqual({
      open: true,
      ends_at: null,
      state: 'class',
    });
  });

  it('make-up: a start inside counts from the start, an earlier start gets the whole window, both end with it', () => {
    const [from, to] = [T0 + 100 * MIN, T0 + 145 * MIN];
    const run = (now: number, started: number | null) =>
      examAccess(timing({ now, started, makeup: true, generalEndedAt: T0 + 60 * MIN }), makeup(from, to));
    expect(run(from, null)).toEqual({ open: true, ends_at: null, state: 'makeup' });
    expect(run(from + 6 * MIN, from + 5 * MIN).ends_at).toBe(from + 35 * MIN);
    expect(run(from + 31 * MIN, from + 30 * MIN).ends_at).toBe(to);
    expect(run(from + 1, T0).ends_at).toBe(to);
    expect(run(to + 1, null).open).toBe(false);
    expect(examAccess(timing({ now: from + 1, started: from, makeup: true }), makeup(from, to, 10)).ends_at).toBe(from + 40 * MIN);
  });

  it('after the class end only an extension goes on, and never past the own length', () => {
    const E = T0 + 20 * MIN; // the teacher ended the exam
    const go = (started: number, x: PersonalWindow | null, now = E + 3 * MIN) => examAccess(timing({ now, started, generalEndedAt: E }), x);
    expect(go(T0, null).open).toBe(false);
    expect(go(T0 + 10 * MIN, extra(5)).ends_at).toBe(E + 5 * MIN);
    expect(go(T0 - 14 * MIN, extra(5)).open).toBe(false);
    expect(go(T0 - 14 * MIN, extra(5), E + 30_000).ends_at).toBe(T0 + 21 * MIN);
  });
});

describe('the moment to send papers after the end', () => {
  const E = T0 + 40 * MIN;
  const send = (started: number | null, over: Partial<ExamTiming>) =>
    examWindow({ ...timing({ now: E + 4000, started, ...over }), handedIn: false, allowRevise: false, personal: null });

  it('is for those who were still writing, not for a student whose own time had run out', () => {
    const closing = { phase: 'closing', effectiveEndAt: E, closeReason: 'manual' };
    expect(send(T0 + 20 * MIN, closing)).toBeNull();
    expect(send(T0, closing)).toBe('live.errTimeUp');
    const extension = { generalEndedAt: E, generalEndReason: 'manual' };
    expect(send(T0 + 20 * MIN, extension)).toBeNull();
    expect(send(T0, extension)).toBe('live.errTimeUp');
  });
});

describe('the deadline itself, also when it has passed', () => {
  it('stays known after it, and a student who never started has only the last moment to start', () => {
    const late = timing({ now: T0 + 99 * MIN, started: T0, endsAt: T0 + 200 * MIN });
    expect(studentDeadline(late, null)).toBe(T0 + 30 * MIN);
    expect(lastMoment(late, null)).toBe(T0 + 30 * MIN);
    const absent = timing({ now: T0, endsAt: T0 + 60 * MIN });
    expect(studentDeadline(absent, extra(5))).toBeNull();
    expect(lastMoment(absent, extra(5))).toBe(T0 + 65 * MIN);
  });

  it('is the class end for class timing', () => {
    const c = { ...timing({ endsAt: T0 + 60 * MIN }), own: undefined };
    expect(studentDeadline(c, null)).toBe(T0 + 60 * MIN);
    expect(studentDeadline(c, extra(5))).toBe(T0 + 65 * MIN);
  });
});
