/** The spaced-review schedule (SDD §22.52). */
import { describe, expect, it } from 'vitest';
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
