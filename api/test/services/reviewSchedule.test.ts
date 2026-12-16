/** The spaced-review schedule and the session order (SDD §22.52). */
import { describe, expect, it } from 'vitest';
import { isVocabulary, orderSession, tagSimilarity } from '../../src/services/learning/interleave';
import { afterReview, firstSchedule } from '../../src/services/learning/schedule';

const DAY = 86_400_000;

describe('schedule', () => {
  it('queues mistakes after a day, doubted right answers after three, and nothing else', () => {
    const at = (correct: boolean, confidence?: 'sure' | 'unsure' | 'guess') => firstSchedule({ correct, confidence, submitted_at: 0 });
    expect(at(false, 'sure')).toEqual({ reason: 'sure_wrong', step: 0, due_at: DAY });
    expect(at(false)).toEqual({ reason: 'wrong', step: 0, due_at: DAY });
    expect(at(false, 'guess')).toMatchObject({ reason: 'wrong' });
    expect(at(true, 'guess')).toEqual({ reason: 'unsure_correct', step: 1, due_at: 3 * DAY });
    expect(at(true, 'sure')).toBeNull();
    expect(at(true)).toBeNull();
  });

  it('spaces right answers 1 → 3 → 7 days and then stops; a mistake starts over', () => {
    expect(afterReview(0, true, 0)).toEqual({ step: 1, due_at: 3 * DAY });
    expect(afterReview(1, true, 0)).toEqual({ step: 2, due_at: 7 * DAY });
    expect(afterReview(2, true, 0)).toEqual({ step: 3, due_at: null });
    expect(afterReview(2, false, 0)).toEqual({ step: 0, due_at: DAY });
  });
});

const q = (id: string, tag: string) => ({ id, tags: [tag], activity_id: tag });
const ids = (list: { id: string }[]) => list.map((x) => x.id).join(' ');

describe('interleaving', () => {
  it('alternates look-alike concepts and leaves unrelated ones together', () => {
    expect(tagSimilarity('正比關係', '反比關係')).toBeGreaterThanOrEqual(0.4);
    expect(tagSimilarity('正比關係', '光合作用')).toBe(0);
    const order = orderSession([q('a1', '正比關係'), q('a2', '正比關係'), q('p1', '光合作用'), q('b1', '反比關係'), q('b2', '反比關係')]);
    expect(ids(order)).toBe('a1 b1 a2 b2 p1');
  });

  it('keeps vocabulary together, however alike the tags are', () => {
    expect(isVocabulary(['英文單字 L1'])).toBe(true);
    expect(isVocabulary(['Vocabulary 2'])).toBe(true);
    expect(isVocabulary(['力學'])).toBe(false);
    const order = orderSession([q('a1', '單字第一課'), q('b1', '單字第二課'), q('a2', '單字第一課'), q('b2', '單字第二課')]);
    expect(ids(order)).toBe('a1 a2 b1 b2');
  });

  it('keeps every question exactly once', () => {
    const items = ['x', 'y', 'x', 'x', 'z'].map((t, i) => q(String(i), t));
    expect(
      orderSession(items)
        .map((i) => i.id)
        .sort(),
    ).toEqual(['0', '1', '2', '3', '4']);
  });
});
