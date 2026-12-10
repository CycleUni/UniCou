/** The decision card's rules (SDD §22.57.2; decision D1): every boundary. */
import { describe, expect, it } from 'vitest';
import { decide, GLOBAL_V1, repairVerdict, SHADOW_EXPLORE, SHADOW_STRICT, type DecisionInput } from '../../src/services/learning/decision';

/** `right` of `answered` are correct; the wrong ones split between b and c. */
function input(answered: number, right: number, o: { eligible?: number; b?: number } = {}): DecisionInput {
  const wrong = answered - right;
  const b = o.b ?? Math.ceil(wrong / 2);
  return {
    eligible: o.eligible ?? answered,
    answered,
    correct: right,
    options: [
      { id: 'a', correct: true, count: right },
      { id: 'b', correct: false, count: b },
      { id: 'c', correct: false, count: wrong - b },
    ],
  };
}

describe('decide', () => {
  it('moves on only above 70% right', () => {
    expect(decide(input(100, 71)).recommendation).toBe('advance');
    expect(decide(input(100, 70)).recommendation).toBe('discuss');
  });

  it('discusses from 35% to 70% and explains again below 35%', () => {
    expect(decide(input(100, 35)).recommendation).toBe('discuss');
    expect(decide(input(100, 34)).recommendation).toBe('reteach');
    expect(decide(input(20, 7)).recommendation).toBe('discuss');
    expect(decide(input(20, 6)).recommendation).toBe('reteach');
  });

  it('calls out a wrong option from 25% of the answers, also when the class moves on', () => {
    expect(decide(input(100, 50, { b: 25 })).clustered).toBe(true);
    expect(decide(input(100, 52, { b: 24 })).clustered).toBe(false);
    expect(decide(input(100, 74, { b: 25 }))).toMatchObject({
      recommendation: 'advance',
      clustered: true,
      distractor: { option_id: 'b', count: 25 },
    });
    expect(decide(input(30, 30)).distractor).toBeNull();
  });

  it('gives no recommendation under 12 answers', () => {
    expect(decide(input(11, 11))).toMatchObject({ recommendation: 'insufficient', confidence: 'insufficient' });
    expect(decide(input(12, 12))).toMatchObject({ recommendation: 'advance', confidence: 'low' });
    expect(decide(input(14, 14)).confidence).toBe('low');
    expect(decide(input(15, 15)).confidence).toBe('medium');
    expect(decide(input(29, 29)).confidence).toBe('medium');
    expect(decide(input(30, 30)).confidence).toBe('high');
  });

  it('warns above 20% not answering and gives no recommendation above 40%', () => {
    expect(decide(input(80, 70, { eligible: 100 }))).toMatchObject({ low_participation: false, confidence: 'high' });
    expect(decide(input(79, 70, { eligible: 100 }))).toMatchObject({
      low_participation: true,
      confidence: 'medium',
      recommendation: 'advance',
    });
    expect(decide(input(60, 50, { eligible: 100 })).recommendation).toBe('advance');
    expect(decide(input(59, 50, { eligible: 100 }))).toMatchObject({ recommendation: 'insufficient', low_participation: true });
  });

  it('never counts fewer joined than answered', () => {
    expect(decide(input(20, 20, { eligible: 5 }))).toMatchObject({ recommendation: 'advance', low_participation: false });
  });

  it('shadow thresholds move the same totals differently', () => {
    const at = (right: number) => [GLOBAL_V1, SHADOW_EXPLORE, SHADOW_STRICT].map((t) => decide(input(100, right), t).recommendation);
    expect(at(68)).toEqual(['discuss', 'advance', 'discuss']);
    expect(at(72)).toEqual(['advance', 'advance', 'discuss']);
    expect(at(32)).toEqual(['reteach', 'discuss', 'reteach']);
    expect(at(37)).toEqual(['discuss', 'discuss', 'reteach']);
    expect(decide(input(100, 50, { b: 22 }), SHADOW_STRICT).clustered).toBe(true);
    expect(decide(input(100, 50, { b: 27 }), SHADOW_EXPLORE).clustered).toBe(false);
  });
});

describe('repairVerdict', () => {
  it('needs 70% right and the wrong idea under 15%', () => {
    expect(repairVerdict(100, 70, 14)).toBe('repaired');
    expect(repairVerdict(100, 69, 0)).toBe('not_repaired');
    expect(repairVerdict(100, 80, 15)).toBe('not_repaired');
  });

  it('judges on the share right alone when the idea cannot be told apart, and not at all under 12 answers', () => {
    expect(repairVerdict(100, 70, null)).toBe('repaired');
    expect(repairVerdict(11, 11, 0)).toBe('insufficient_data');
  });
});
