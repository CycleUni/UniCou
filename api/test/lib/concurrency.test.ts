import { describe, expect, it } from 'vitest';
import { forEachLimit } from '../../src/lib/concurrency';

describe('forEachLimit', () => {
  it('visits every item once with at most `limit` in flight', async () => {
    let inFlight = 0;
    let peak = 0;
    const seen: number[] = [];
    await forEachLimit([...Array(20).keys()], 5, async (i) => {
      inFlight++;
      peak = Math.max(peak, inFlight);
      await new Promise((r) => setTimeout(r, (i % 3) + 1));
      seen.push(i);
      inFlight--;
    });
    expect(seen.sort((a, b) => a - b)).toEqual([...Array(20).keys()]);
    expect(peak).toBe(5);
  });

  it('handles an empty list and a limit above the item count', async () => {
    await forEachLimit([], 3, () => Promise.reject(new Error('never')));
    let n = 0;
    await forEachLimit([1, 2], 10, () => {
      n++;
      return Promise.resolve();
    });
    expect(n).toBe(2);
  });
});
