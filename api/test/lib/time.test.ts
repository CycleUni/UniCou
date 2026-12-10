import { afterEach, describe, expect, it } from 'vitest';
import { DAY, HOUR, MINUTE, SECOND, now, nowSeconds, setClock, toIso } from '../../src/lib/time';

let restore: (() => void) | null = null;
afterEach(() => {
  restore?.();
  restore = null;
});

describe('time constants', () => {
  it('are exact multiples in milliseconds', () => {
    expect([SECOND, MINUTE, HOUR, DAY]).toEqual([1000, 60_000, 3_600_000, 86_400_000]);
  });
});

describe('clock', () => {
  it('now() follows the real clock until replaced', () => {
    const before = Date.now();
    const t = now();
    expect(t).toBeGreaterThanOrEqual(before);
    expect(t).toBeLessThanOrEqual(Date.now());
  });

  it('setClock replaces now() / nowSeconds() and the returned function restores the previous clock', () => {
    restore = setClock(() => 1_790_000_123_999);
    expect(now()).toBe(1_790_000_123_999);
    expect(nowSeconds()).toBe(1_790_000_123); // floored, never rounded up
    const inner = setClock(() => 5000);
    expect(now()).toBe(5000);
    inner();
    expect(now()).toBe(1_790_000_123_999);
  });

  it('toIso renders UTC with milliseconds', () => {
    expect(toIso(0)).toBe('1970-01-01T00:00:00.000Z');
    expect(toIso(Date.UTC(2026, 11, 9, 12, 30, 45, 7))).toBe('2026-12-09T12:30:45.007Z');
  });
});
