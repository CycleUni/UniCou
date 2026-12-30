/**
 * Where the periods of one table are in another (SDD §22.10). Meetings store positions, so without this a period inserted
 * in front would move every later class by one, silently.
 */
import type { Period } from '../../schemas/periods';

export interface PeriodMap {
  /** `to[i]`: the new position of old period `i`, null when it is gone. */
  to: (number | null)[];
  /** Not one period matched: a replacement, not an edit. Positions are kept and must fit. */
  replaced: boolean;
}

const codeOf = (p: Period): string => p.code ?? p.label;

/** A period without a code keeps the stored one of its label (today's App and console do not send codes). */
export function keepCodes(next: Period[], stored: Period[] | null): Period[] {
  const used = new Set(next.map(codeOf));
  return next.map((p) => {
    const code = p.code === undefined ? stored?.find((s) => s.label === p.label)?.code : undefined;
    return code === undefined || used.has(code) ? p : { ...p, code };
  });
}

/** By code, then by start and end, then by position in a table of the same length. Matches keep the order of both tables. */
export function remapPeriods(old: readonly Period[], next: readonly Period[]): PeriodMap {
  const to = old.map((): number | null => null);
  const taken = new Set<number>();
  const rules: ((o: Period, n: Period, i: number, j: number) => boolean)[] = [
    (o, n) => codeOf(o) === codeOf(n),
    (o, n) => o.start_time === n.start_time && o.end_time === n.end_time,
    (_o, _n, i, j) => old.length === next.length && i === j,
  ];
  const crosses = ([i, j]: [number, number], [a, b]: [number, number]) => a < i !== b < j;
  for (const same of rules) {
    const found: [number, number][] = [];
    old.forEach((o, i) => {
      if (to[i] !== null) return;
      const j = next.findIndex((n, k) => !taken.has(k) && same(o, n, i, k));
      if (j >= 0) found.push([i, j]);
    });
    const before = to.flatMap((j, i): [number, number][] => (j === null ? [] : [[i, j]]));
    for (const pair of found) {
      // A crossing pair counts as unmatched, and so does a match across one already made.
      if ([...before, ...found].some((other) => other[0] !== pair[0] && crosses(pair, other))) continue;
      to[pair[0]] = pair[1];
      taken.add(pair[1]);
    }
  }
  const replaced = taken.size === 0;
  return { to: replaced ? old.map((_, i) => (i < next.length ? i : null)) : to, replaced };
}
