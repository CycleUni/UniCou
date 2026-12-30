/** How the positions of one period table map onto another (SDD §22.10): meetings store positions. */
import { describe, expect, it } from 'vitest';
import { keepCodes, remapPeriods } from '../../src/services/periods/remap';

const p = (label: string, hour: number, code?: string) => ({
  label,
  start_time: `${String(hour).padStart(2, '0')}:00`,
  end_time: `${String(hour).padStart(2, '0')}:50`,
  ...(code === undefined ? {} : { code }),
});
const old = [p('1', 8), p('2', 9), p('3', 10)];

describe('remapPeriods', () => {
  it('follows the periods past one inserted in front, in the middle, or past a removed last one', () => {
    expect(remapPeriods(old, [p('0', 7), ...old])).toEqual({ to: [1, 2, 3], replaced: false });
    expect(remapPeriods(old, [p('1', 8), p('1a', 7), p('2', 9), p('3', 10)])).toEqual({ to: [0, 2, 3], replaced: false });
    expect(remapPeriods(old, old.slice(0, 2))).toEqual({ to: [0, 1, null], replaced: false });
  });

  it('matches by code first, then by times, then by position in a table of the same length', () => {
    // Coded period renamed and moved in time.
    expect(remapPeriods([p('1', 8, 'a'), p('2', 9)], [p('0', 7), p('X', 13, 'a'), p('2', 14)])).toEqual({ to: [1, 2], replaced: false });
    // Times moved, labels kept.
    expect(remapPeriods(old, [p('1', 9), p('2', 10), p('3', 11)])).toEqual({ to: [0, 1, 2], replaced: false });
    // Labels changed, times kept.
    expect(remapPeriods(old, [p('A', 8), p('B', 9)])).toEqual({ to: [0, 1, null], replaced: false });
    // One renamed with new times: the same place in a table as long.
    expect(remapPeriods(old, [p('1', 8), p('noon', 12), p('3', 13)])).toEqual({ to: [0, 1, 2], replaced: false });
  });

  it('never lets matches cross: swapped labels are a rename in place', () => {
    expect(remapPeriods([p('1', 8), p('2', 9)], [p('2', 8), p('1', 9)])).toEqual({ to: [0, 1], replaced: false });
    // A later step cannot cross an earlier match either.
    expect(remapPeriods([p('a', 8), p('b', 9)], [p('b', 7), p('x', 8)])).toEqual({ to: [null, 0], replaced: false });
  });

  it('keeps positions when not one period matches', () => {
    expect(remapPeriods(old, [p('A', 13), p('B', 14)])).toEqual({ to: [0, 1, null], replaced: true });
    expect(remapPeriods(old.slice(0, 1), [p('A', 13), p('B', 14)])).toEqual({ to: [0], replaced: true });
  });
});

describe('keepCodes', () => {
  it('gives a period without a code the stored code of its label, unless the new table uses it', () => {
    const stored = [p('1', 8, 'P1'), p('2', 9, 'P2'), p('3', 10)];
    expect(keepCodes([p('0', 7), p('1', 8), p('2', 9, 'new'), p('3', 10)], stored)).toEqual([
      p('0', 7),
      p('1', 8, 'P1'),
      p('2', 9, 'new'),
      p('3', 10),
    ]);
    expect(keepCodes([p('1', 8), p('x', 9, 'P1')], stored)).toEqual([p('1', 8), p('x', 9, 'P1')]);
    expect(keepCodes([p('1', 8), p('P1', 9)], stored)).toEqual([p('1', 8), p('P1', 9)]);
    expect(keepCodes([p('1', 8)], null)).toEqual([p('1', 8)]);
  });
});
