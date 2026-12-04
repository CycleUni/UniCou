/** Pure exam scoring and ordering (T-EXAM-02～04, D-06) and exam statistics helpers (T-EXAM-06). */
import { describe, expect, it } from 'vitest';
import {
  examOrder,
  examSettingsOf,
  examWindow,
  hasScorePrecision,
  orderSeed,
  roundScore,
  scoreAnswerJson,
  scoreChoice,
  shuffle,
} from '../../src/durable-objects/live/policies/exam';
import { distribution, median } from '../../src/services/exams/stats';

const multi = {
  type: 'multi',
  points: 4,
  options: [
    { id: 'a', is_correct: true },
    { id: 'b', is_correct: false },
    { id: 'c', is_correct: true },
    { id: 'd', is_correct: false },
  ],
};
const single = {
  type: 'single',
  points: 2.5,
  options: [
    { id: 'x', is_correct: true },
    { id: 'y', is_correct: false },
  ],
};

describe('scoreChoice (D-06)', () => {
  it('single: full points or zero', () => {
    expect(scoreChoice(single, ['x'], 'all_or_nothing')).toBe(2.5);
    expect(scoreChoice(single, ['y'], 'per_option')).toBe(0);
  });

  it('multi all_or_nothing (default): only the exact key scores', () => {
    expect(scoreChoice(multi, ['a', 'c'], 'all_or_nothing')).toBe(4);
    expect(scoreChoice(multi, ['c', 'a'], 'all_or_nothing')).toBe(4);
    expect(scoreChoice(multi, ['a'], 'all_or_nothing')).toBe(0);
    expect(scoreChoice(multi, ['a', 'b', 'c'], 'all_or_nothing')).toBe(0);
  });

  it('multi per_option: every option judged independently, never negative', () => {
    expect(scoreChoice(multi, ['a', 'c'], 'per_option')).toBe(4);
    expect(scoreChoice(multi, ['a'], 'per_option')).toBe(3);
    expect(scoreChoice(multi, ['a', 'b'], 'per_option')).toBe(2);
    expect(scoreChoice(multi, ['b', 'd'], 'per_option')).toBe(0);
    expect(scoreChoice({ ...multi, points: 1, options: multi.options.slice(0, 3) }, ['a'], 'per_option')).toBe(0.67);
  });

  it('manual items and items without points have no automatic score', () => {
    expect(scoreChoice({ type: 'text', points: 3, options: [] }, [], 'all_or_nothing')).toBeNull();
    expect(scoreChoice({ ...single, points: null }, ['x'], 'all_or_nothing')).toBeNull();
    expect(scoreAnswerJson(single, JSON.stringify({ text: 'hi' }), 'all_or_nothing')).toBeNull();
    expect(scoreAnswerJson(single, JSON.stringify({ options: ['x'] }), 'all_or_nothing')).toBe(2.5);
  });
});

describe('order (T-EXAM-02)', () => {
  const items = Array.from({ length: 10 }, (_, i) => ({ id: `i${i}`, options: ['a', 'b', 'c', 'd'].map((o) => `${i}${o}`) }));

  it('seed is stable per student, run and activity', () => {
    expect(orderSeed('A', 1, 'u1')).toBe(orderSeed('A', 1, 'u1'));
    expect(orderSeed('A', 1, 'u1')).not.toBe(orderSeed('A', 1, 'u2'));
    expect(orderSeed('A', 1, 'u1')).not.toBe(orderSeed('A', 2, 'u1'));
    expect(orderSeed('A', 1, 'u1')).toBeGreaterThan(0);
    expect(orderSeed('A', 1, 'u1')).toBeLessThan(2 ** 31);
  });

  it('shuffle is a deterministic permutation', () => {
    const xs = Array.from({ length: 20 }, (_, i) => i);
    expect(shuffle(xs, 42)).toEqual(shuffle(xs, 42));
    expect([...shuffle(xs, 42)].sort((a, b) => a - b)).toEqual(xs);
    expect(shuffle(xs, 42)).not.toEqual(xs);
  });

  it('examOrder honours the settings', () => {
    expect(examOrder(items, 7, { shuffle_items: false, shuffle_options: false })).toEqual(items);
    const both = examOrder(items, 7, { shuffle_items: true, shuffle_options: true });
    expect(both).toEqual(examOrder(items, 7, { shuffle_items: true, shuffle_options: true }));
    expect(both.map((i) => i.id)).not.toEqual(items.map((i) => i.id));
    for (const i of both) expect([...i.options].sort()).toEqual(items.find((x) => x.id === i.id)?.options);
    const onlyOptions = examOrder(items, 7, { shuffle_items: false, shuffle_options: true });
    expect(onlyOptions.map((i) => i.id)).toEqual(items.map((i) => i.id));
  });
});

describe('settings, precision, window', () => {
  it('settings default to all-or-nothing without shuffling', () => {
    expect(examSettingsOf(null)).toEqual({ shuffle_items: false, shuffle_options: false, multi_scoring: 'all_or_nothing', monitor: false });
    expect(examSettingsOf('{"idem_key":"x"}').multi_scoring).toBe('all_or_nothing');
    expect(examSettingsOf('{"multi_scoring":"per_option","shuffle_items":true}')).toMatchObject({
      multi_scoring: 'per_option',
      shuffle_items: true,
    });
    expect(examSettingsOf('not json').shuffle_options).toBe(false);
  });

  it('two decimals', () => {
    expect(hasScorePrecision(2.5)).toBe(true);
    expect(hasScorePrecision(0.01)).toBe(true);
    expect(hasScorePrecision(1.005)).toBe(false);
    expect(roundScore(1 / 3)).toBe(0.33);
    expect(roundScore(2.675)).toBe(2.68);
  });

  it('hand-in window (SDD §10.4 rules 1, 2, 5)', () => {
    const base = { phase: 'open', now: 1000, endsAt: 2000, effectiveEndAt: null, closeReason: null, handedIn: false, allowRevise: false };
    expect(examWindow(base)).toBeNull();
    expect(examWindow({ ...base, phase: 'flushing' })).toBe('live.errClosed');
    expect(examWindow({ ...base, now: 2000 + 1501 })).toBe('live.errTimeUp');
    expect(examWindow({ ...base, now: 3000, endsAt: null, phase: 'closing', effectiveEndAt: 1000, closeReason: 'timer' })).toBe(
      'live.errTimeUp',
    );
    expect(examWindow({ ...base, handedIn: true })).toBe('live.errAlreadyAnswered');
    expect(examWindow({ ...base, handedIn: true, allowRevise: true })).toBeNull();
  });
});

describe('exam statistics helpers (T-EXAM-06)', () => {
  it('median', () => {
    expect(median([])).toBeNull();
    expect(median([3, 1, 2])).toBe(2);
    expect(median([4, 1, 2, 3])).toBe(2.5);
  });

  it('ten buckets over the total; the full mark falls in the last', () => {
    const d = distribution([0, 5, 9.99, 10, 10], 10);
    expect(d).toHaveLength(10);
    expect(d[0]).toEqual({ from: 0, to: 1, count: 1 });
    expect(d[5]?.count).toBe(1);
    expect(d[9]).toEqual({ from: 9, to: 10, count: 3 });
    expect(distribution([0, 0], 0)).toEqual([{ from: 0, to: 0, count: 2 }]);
  });
});
