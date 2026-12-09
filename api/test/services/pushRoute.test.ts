import { describe, expect, it } from 'vitest';
import { pushRoute } from '../../src/services/notify/push';

describe('push deep links', () => {
  it('a make-up opens the exam’s own page; an opened activity opens the live tab, which lists exams as cards', () => {
    expect(pushRoute('makeup', 'c1', 'a1')).toBe('/courses/c1/exam/a1');
    expect(pushRoute('activity', 'c1', 'a1')).toBe('/courses/c1/live');
  });
});
