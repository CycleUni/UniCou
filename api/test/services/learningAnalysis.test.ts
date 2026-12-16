/** The counting behind SDD §22.49: quadrants (every combination) and the three class verdicts. */
import { describe, expect, it } from 'vitest';
import { quadrantOf, verdictOf, type VoteSummary } from '../../src/services/learning/analysis';
import { markFirst, storedAnswer, withoutLearning } from '../../src/durable-objects/live/units/learning';

describe('confidence quadrants', () => {
  it.each([
    ['sure', true, 'sure_correct'],
    ['sure', false, 'sure_wrong'],
    ['unsure', true, 'unsure_correct'],
    ['unsure', false, 'unsure_wrong'],
    ['guess', true, 'unsure_correct'],
    ['guess', false, 'unsure_wrong'],
  ] as const)('%s + right=%s → %s', (c, right, want) => {
    expect(quadrantOf(c, right)).toBe(want);
  });
});

describe('class verdict', () => {
  const v = (answered: number, correct: number | null): VoteSummary => ({ answered, correct_count: correct, option_counts: {} });
  it.each([
    [v(10, 7), null, 'understood'],
    [v(10, 6), null, 'needs_discussion'],
    [v(10, 6), v(10, 7), 'understood_after_discussion'],
    [v(10, 3), v(10, 6), 'not_understood'],
    [v(4, 4), null, 'insufficient_data'],
    [v(10, null), null, null],
  ])('%o then %o → %s', (first, second, want) => {
    expect(verdictOf(first, second)).toBe(want);
  });
});

describe('stored answer', () => {
  it('carries the first vote into the second and strips both from output', () => {
    const first = storedAnswer('{"options":["a"]}', 'guess', null);
    const marked = markFirst(first);
    const again = storedAnswer('{"options":["b"]}', 'sure', marked);
    expect(JSON.parse(again)).toEqual({
      options: ['b'],
      confidence: 'sure',
      first: { options: ['a'], confidence: 'guess' },
      revoted: true,
    });
    // A second discussion starts a new pair.
    expect(JSON.parse(markFirst(again))).toEqual({ options: ['b'], confidence: 'sure', first: { options: ['b'], confidence: 'sure' } });
    expect(withoutLearning(JSON.parse(again) as object)).toEqual({ options: ['b'] });
    expect(storedAnswer('{"options":["a"]}', undefined, null)).toBe('{"options":["a"]}');
  });
});
