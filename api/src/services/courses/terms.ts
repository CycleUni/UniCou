/**
 * Course terms by region (academic terms, SDD §22.62). Schools in different places split the year differently and name the
 * parts differently: Taiwan's "115-1" (ROC academic year 115, first semester) means nothing elsewhere. A region here
 * is a preset term calendar: where each term begins (local midnight in the region's time zone, a date in the break
 * before it) and how its terms are written. The course keeps its region, its term code and the term's start and end,
 * so a later change of the school's or the teacher's region leaves existing courses as they are.
 *
 * A term runs from its start to the next term's start. A course of a term that has not begun is on no timetable (the
 * App's week, today's classes, a friend's week, the calendar feed), and neither is one whose term has ended: both are
 * checked when the timetable is read, with no write. The course itself is archived by the daily job
 * (lifecycle.archiveEndedTerms), unless its teacher took it out of the archive after its term.
 *
 * A course may also have dates picked by hand or no end (`date_mode`, SDD §22.71): the same two bounds, at local midnight
 * in its region, and no term code.
 */
import { localParts, zonedMidnight } from '../admin/statsTime';

export const REGION_IDS = ['tw', 'hk', 'cn', 'jp', 'kr', 'us', 'au', 'uk'] as const;
export type RegionId = (typeof REGION_IDS)[number];
/** UniCou serves Taiwanese schools first: the region of a teacher with no choice and no school's. */
export const DEFAULT_REGION: RegionId = 'tw';

export const isRegion = (v: unknown): v is RegionId => typeof v === 'string' && (REGION_IDS as readonly string[]).includes(v);

/** The IANA time zone of [region]. */
export function regionZone(region: RegionId): string {
  return REGIONS[region].tz;
}

/** How a course's dates are set (SDD §22.71). */
export const DATE_MODES = ['term', 'range', 'open'] as const;
export type DateMode = (typeof DATE_MODES)[number];

interface Region {
  tz: string;
  /** Month and day each term of an academic year begins, in order. The year is named by the calendar year of the first. */
  starts: readonly (readonly [month: number, day: number])[];
  /** The term's code (also what the App shows): academic [year], term [n] (1-based). */
  code(year: number, n: number): string;
  /** [year, n] of a code, or null. */
  parse(code: string): readonly [year: number, n: number] | null;
}

const num = (m: RegExpExecArray | null, i: number) => Number(m?.[i]);
const yearDash = (re: RegExp) => (code: string) => {
  const m = re.exec(code);
  return m === null ? null : ([num(m, 1), num(m, 2)] as const);
};
const named = (names: readonly string[]) => ({
  // A named term carries the calendar year it begins in: Fall 2026, then Spring 2027 of the same academic year.
  code: (year: number, n: number) => `${names[n - 1]} ${n === 1 ? year : year + 1}`,
  parse: (code: string) => {
    const m = /^([A-Za-z]+) (\d{4})$/.exec(code);
    const n = names.indexOf(m?.[1] ?? '') + 1;
    if (m === null || n === 0) return null;
    return [n === 1 ? num(m, 2) : num(m, 2) - 1, n] as const;
  },
});

const REGIONS: Record<RegionId, Region> = {
  // Semester 1 from Aug 1, semester 2 from Feb 1 (same as admin/statsTime); "115-1", and a school's "1151" also parses.
  tw: {
    tz: 'Asia/Taipei',
    starts: [
      [8, 1],
      [2, 1],
    ],
    code: (y, n) => `${y - 1911}-${n}`,
    parse: (code) => {
      const m = /^(\d{2,3})-?([12])$/.exec(code);
      return m === null ? null : ([num(m, 1) + 1911, num(m, 2)] as const);
    },
  },
  // Semester 1 from September, semester 2 from mid-January: "2026-27 S1".
  hk: {
    tz: 'Asia/Hong_Kong',
    starts: [
      [8, 1],
      [1, 1],
    ],
    code: (y, n) => `${y}-${String((y + 1) % 100).padStart(2, '0')} S${n}`,
    parse: (code) => {
      const m = /^(\d{4})-(\d{2}) S([12])$/.exec(code);
      if (m === null || (num(m, 1) + 1) % 100 !== num(m, 2)) return null;
      return [num(m, 1), num(m, 3)] as const;
    },
  },
  // Semester 1 starts in September, semester 2 in late February or March: "2026-2027-1".
  cn: {
    tz: 'Asia/Shanghai',
    starts: [
      [8, 1],
      [2, 1],
    ],
    code: (y, n) => `${y}-${y + 1}-${n}`,
    parse: (code) => {
      const m = /^(\d{4})-(\d{4})-([12])$/.exec(code);
      if (m === null || num(m, 1) + 1 !== num(m, 2)) return null;
      return [num(m, 1), num(m, 3)] as const;
    },
  },
  // First term from April, second term from late September: "2026-1", "2026-2" (the year is the April year).
  jp: {
    tz: 'Asia/Tokyo',
    starts: [
      [4, 1],
      [9, 1],
    ],
    code: (y, n) => `${y}-${n}`,
    parse: yearDash(/^(\d{4})-([12])$/),
  },
  // Semester 1 from March, semester 2 from September: "2026-1", "2026-2".
  kr: {
    tz: 'Asia/Seoul',
    starts: [
      [2, 1],
      [8, 1],
    ],
    code: (y, n) => `${y}-${n}`,
    parse: yearDash(/^(\d{4})-([12])$/),
  },
  // Fall from late August, spring from January: "Fall 2026", "Spring 2027".
  us: {
    tz: 'America/New_York',
    starts: [
      [8, 1],
      [1, 1],
    ],
    ...named(['Fall', 'Spring']),
  },
  // Semester 1 from late February, semester 2 from late July; the academic year is the calendar year: "2026 S1".
  au: {
    tz: 'Australia/Sydney',
    starts: [
      [1, 1],
      [7, 1],
    ],
    code: (y, n) => `${y} S${n}`,
    parse: (code) => {
      const m = /^(\d{4}) S([12])$/.exec(code);
      return m === null ? null : ([num(m, 1), num(m, 2)] as const);
    },
  },
  // Three terms: Autumn from September, Spring from January, Summer from April: "Autumn 2026", "Spring 2027".
  uk: {
    tz: 'Europe/London',
    starts: [
      [9, 1],
      [1, 1],
      [4, 1],
    ],
    ...named(['Autumn', 'Spring', 'Summer']),
  },
};

export interface Term {
  code: string;
  starts_at: number;
  ends_at: number;
}

/** Term index: year × terms per year + (n − 1). */
function startOf(r: Region, index: number): number {
  const k = r.starts.length;
  const year = Math.floor(index / k);
  const [month, day] = r.starts[index % k] ?? [1, 1];
  const [firstMonth] = r.starts[0] ?? [1];
  return zonedMidnight(month < firstMonth ? year + 1 : year, month, day, r.tz);
}

function termAt(r: Region, index: number): Term {
  const k = r.starts.length;
  return { code: r.code(Math.floor(index / k), (index % k) + 1), starts_at: startOf(r, index), ends_at: startOf(r, index + 1) };
}

function indexAt(r: Region, at: number): number {
  // The academic year that began in last calendar year has begun by now; walk forward to the latest start ≤ at.
  let index = (localParts(at, r.tz).year - 1) * r.starts.length;
  while (startOf(r, index + 1) <= at) index++;
  return index;
}

/** The terms a teacher may put a course in at [at]: the current one (the default) and the next. */
export function selectableTerms(region: RegionId, at: number): { current: Term; next: Term } {
  const r = REGIONS[region];
  const index = indexAt(r, at);
  return { current: termAt(r, index), next: termAt(r, index + 1) };
}

let calendars: { from: number; until: number; list: ({ id: RegionId } & ReturnType<typeof selectableTerms>)[] } | null = null;
/**
 * Every region's current and next term at [at]: `terms` of GET /config, so the App names the terms of a timetable without
 * a request of its own (SDD §22.75). Kept per isolate until the first of them ends.
 */
export function termCalendars(at: number) {
  if (calendars === null || at < calendars.from || at >= calendars.until) {
    const list = REGION_IDS.map((id) => ({ id, ...selectableTerms(id, at) }));
    calendars = {
      from: Math.max(...list.map((r) => r.current.starts_at)),
      until: Math.min(...list.map((r) => r.current.ends_at)),
      list,
    };
  }
  return calendars.list;
}

/** The term [code] names in [region] (null: it names none). A school's own spelling is accepted where the region reads it. */
export function termOf(region: RegionId, code: string | null | undefined): Term | null {
  if (code === null || code === undefined) return null;
  const r = REGIONS[region];
  const p = r.parse(code.trim());
  if (p === null) return null;
  const [year, n] = p;
  if (n < 1 || n > r.starts.length) return null;
  return { ...termAt(r, year * r.starts.length + n - 1), code: code.trim() };
}

/** Whether [code] is a term written the way [region] writes it ("115-1", not "1151"). */
export function isTermCode(region: RegionId, code: string): boolean {
  const r = REGIONS[region];
  const p = r.parse(code);
  return p !== null && p[1] >= 1 && p[1] <= r.starts.length && r.code(p[0], p[1]) === code;
}

/** Local midnight in [region] of a `YYYY-MM-DD`, or of the day after it: an end date is the last day, kept as the instant it is over. */
export function dayStart(region: RegionId, date: string, after = 0): number {
  const [y = 1970, m = 1, d = 1] = date.split('-').map(Number);
  return zonedMidnight(y, m, d + after, REGIONS[region].tz);
}

/** The same calendar date at another zone's midnight: a bound of a course, for a calendar written in that zone. */
export function sameDayIn(region: RegionId, at: number, tz: string): number {
  const p = localParts(at, REGIONS[region].tz);
  return zonedMidnight(p.year, p.month, p.day, tz);
}

/** Whether a course belongs on a timetable at [at]: inside its term, or it names none. */
export const onTimetable = (c: { starts_at: number | null; ends_at: number | null }, at: number) =>
  (c.starts_at === null || c.starts_at <= at) && (c.ends_at === null || at < c.ends_at);
