import { describe, expect, it } from 'vitest';
import { createScheduleBody } from '../../src/schemas/attendance';
import { expandDates, zonedTime } from '../../src/services/attendance/schedules';

const ALL = 0b1111111;
const days = (n: number) => 86_400_000 * n;

describe('zonedTime', () => {
  it('converts a wall clock to epoch ms for fixed-offset and DST zones', () => {
    expect(zonedTime('2026-03-02', '08:10', 'Asia/Taipei')).toBe(Date.UTC(2026, 2, 2, 0, 10));
    expect(zonedTime('2026-07-01', '09:00', 'America/New_York')).toBe(Date.UTC(2026, 6, 1, 13, 0));
    expect(zonedTime('2026-01-05', '09:00', 'America/New_York')).toBe(Date.UTC(2026, 0, 5, 14, 0));
    expect(zonedTime('2026-06-01', '12:00', 'UTC')).toBe(Date.UTC(2026, 5, 1, 12, 0));
  });

  it('keeps the wall clock across the DST change (spring forward 2026-03-08, fall back 2026-11-01)', () => {
    expect(zonedTime('2026-03-07', '09:00', 'America/New_York')).toBe(Date.UTC(2026, 2, 7, 14, 0)); // EST
    expect(zonedTime('2026-03-09', '09:00', 'America/New_York')).toBe(Date.UTC(2026, 2, 9, 13, 0)); // EDT
    expect(zonedTime('2026-10-31', '09:00', 'America/New_York')).toBe(Date.UTC(2026, 9, 31, 13, 0)); // EDT
    expect(zonedTime('2026-11-02', '09:00', 'America/New_York')).toBe(Date.UTC(2026, 10, 2, 14, 0)); // EST
  });

  it('handles a zone east of the date line (the UTC day is the day before)', () => {
    expect(zonedTime('2026-03-02', '00:30', 'Asia/Taipei')).toBe(Date.UTC(2026, 2, 1, 16, 30));
    expect(zonedTime('2026-03-02', '07:00', 'Pacific/Auckland')).toBe(Date.UTC(2026, 2, 1, 18, 0)); // NZDT, UTC+13
  });
});

describe('expandDates', () => {
  it('lists the days whose weekday is in the mask, both ends inclusive', () => {
    // 2026-03-02 is a Monday.
    expect(expandDates('2026-03-02', '2026-03-15', (1 << 1) | (1 << 3))).toEqual(['2026-03-02', '2026-03-04', '2026-03-09', '2026-03-11']);
    expect(expandDates('2026-03-02', '2026-03-02', 1 << 1)).toEqual(['2026-03-02']);
    expect(expandDates('2026-03-02', '2026-03-04', ALL)).toEqual(['2026-03-02', '2026-03-03', '2026-03-04']);
  });

  it('is empty for an empty mask or an end before the start', () => {
    expect(expandDates('2026-03-02', '2026-03-15', 0)).toEqual([]);
    expect(expandDates('2026-03-10', '2026-03-02', ALL)).toEqual([]);
  });

  it('crosses month, year and leap-day boundaries without skipping or repeating a day', () => {
    expect(expandDates('2027-12-30', '2028-01-02', ALL)).toEqual(['2027-12-30', '2027-12-31', '2028-01-01', '2028-01-02']);
    expect(expandDates('2028-02-28', '2028-03-01', ALL)).toEqual(['2028-02-28', '2028-02-29', '2028-03-01']);
  });

  it('is linear in the span: a full year expands in one pass', () => {
    const all = expandDates('2026-01-01', '2026-12-31', ALL);
    expect(all).toHaveLength(365);
    expect(new Set(all).size).toBe(365);
  });
});

describe('schedule date range (schema)', () => {
  const base = { mode: 'quick', weekdays: [1], time_of_day: '08:10' } as const;
  const parse = (start: string, end: string) => createScheduleBody.safeParse({ ...base, start_date: start, end_date: end });

  it('caps the span at 366 days, so expandDates never sees an unbounded range', () => {
    const start = '2026-01-01';
    const within = new Date(Date.parse(`${start}T00:00:00Z`) + days(366)).toISOString().slice(0, 10);
    const beyond = new Date(Date.parse(`${start}T00:00:00Z`) + days(367)).toISOString().slice(0, 10);
    expect(parse(start, within).success).toBe(true);
    expect(parse(start, beyond).success).toBe(false);
    expect(parse('2026-03-10', '2026-03-02').success).toBe(false);
    expect(parse('2026-02-30', '2026-03-02').success).toBe(false);
  });
});
