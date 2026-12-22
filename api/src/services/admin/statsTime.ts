/**
 * Calendar arithmetic for the admin statistics (ported from UniBooks server/src/services/admin/statsTime.ts): period
 * starts, chart buckets and academic terms in the platform's time zone. UniCou stores epoch milliseconds, so every
 * bound here is a number of milliseconds (UniBooks compares ISO strings).
 */

/** UniCou serves Taiwanese schools; every "day" in the statistics is a day in Taipei. */
export const STATS_TZ = 'Asia/Taipei';
/** 1 is "today" (from local midnight); 0 is all time (charts then show the last year). */
export const ALLOWED_DAYS = [1, 7, 30, 90, 365, 0] as const;
export const DEFAULT_DAYS = 30;
export const MAX_SERIES_DAYS = 365;
const DAY_MS = 86_400_000;

const formatters = new Map<string, Intl.DateTimeFormat>();

function formatter(tz: string): Intl.DateTimeFormat {
  let f = formatters.get(tz);
  if (!f) {
    f = new Intl.DateTimeFormat('en-US', {
      timeZone: tz,
      hourCycle: 'h23',
      year: 'numeric',
      month: '2-digit',
      day: '2-digit',
      hour: '2-digit',
      minute: '2-digit',
      second: '2-digit',
    });
    formatters.set(tz, f);
  }
  return f;
}

export interface LocalParts {
  year: number;
  month: number; // 1..12
  day: number;
  hour: number;
  minute: number;
  second: number;
}

export function localParts(ms: number, tz = STATS_TZ): LocalParts {
  const out: Record<string, number> = {};
  for (const p of formatter(tz).formatToParts(new Date(ms))) {
    if (p.type !== 'literal') out[p.type] = Number(p.value);
  }
  return {
    year: out.year ?? 1970,
    month: out.month ?? 1,
    day: out.day ?? 1,
    hour: (out.hour ?? 0) % 24,
    minute: out.minute ?? 0,
    second: out.second ?? 0,
  };
}

/** Milliseconds the zone is ahead of UTC at instant `ms`. */
function tzOffsetMs(ms: number, tz: string): number {
  const p = localParts(ms, tz);
  return Date.UTC(p.year, p.month - 1, p.day, p.hour, p.minute, p.second) - Math.floor(ms / 1000) * 1000;
}

/** The UTC instant (ms) of local midnight on y-m-d in `tz`. */
export function zonedMidnight(year: number, month: number, day: number, tz = STATS_TZ): number {
  const guess = Date.UTC(year, month - 1, day);
  const off = tzOffsetMs(guess, tz);
  let t = guess - off;
  const off2 = tzOffsetMs(t, tz);
  if (off2 !== off) t = guess - off2;
  return t;
}

const pad = (n: number, w = 2) => String(n).padStart(w, '0');

function isoDay(utcMidnight: number): string {
  const d = new Date(utcMidnight);
  return `${pad(d.getUTCFullYear(), 4)}-${pad(d.getUTCMonth() + 1)}-${pad(d.getUTCDate())}`;
}

function midnightOfUtcDay(utcDay: number, tz: string): number {
  const d = new Date(utcDay);
  return zonedMidnight(d.getUTCFullYear(), d.getUTCMonth() + 1, d.getUTCDate(), tz);
}

/** Start (ms) of the first local day in the window; null for all time. */
export function periodStart(days: number, now = Date.now(), tz = STATS_TZ): number | null {
  if (!days) return null;
  const p = localParts(now, tz);
  return midnightOfUtcDay(Date.UTC(p.year, p.month - 1, p.day) - (days - 1) * DAY_MS, tz);
}

export interface Bucket {
  label: string;
  start: number;
  end: number;
}

/**
 * The chart's buckets: the hours of today up to the current one for days=1, else one per local day (zero-filled, at
 * most a year). `label` is each point's `date` (HH:00 or YYYY-MM-DD).
 */
export class SeriesBuckets {
  readonly unit: 'hour' | 'day';
  readonly buckets: Bucket[];
  readonly start: number;
  readonly end: number;

  constructor(days: number, now = Date.now(), tz = STATS_TZ) {
    const p = localParts(now, tz);
    const today = Date.UTC(p.year, p.month - 1, p.day);
    if (days === 1) {
      this.unit = 'hour';
      const midnight = zonedMidnight(p.year, p.month, p.day, tz);
      this.buckets = Array.from({ length: p.hour + 1 }, (_, h) => ({
        label: `${pad(h)}:00`,
        start: midnight + h * 3_600_000,
        end: midnight + (h + 1) * 3_600_000,
      }));
    } else {
      this.unit = 'day';
      const n = days && days <= MAX_SERIES_DAYS ? days : MAX_SERIES_DAYS;
      this.buckets = Array.from({ length: n }, (_, i) => {
        const day = today - (n - 1 - i) * DAY_MS;
        return { label: isoDay(day), start: midnightOfUtcDay(day, tz), end: midnightOfUtcDay(day + DAY_MS, tz) };
      });
    }
    this.start = this.buckets[0]?.start ?? now;
    this.end = this.buckets[this.buckets.length - 1]?.end ?? now;
  }

  get labels(): string[] {
    return this.buckets.map((b) => b.label);
  }
}

/** The last `count` calendar months (oldest first), labeled YYYY-MM. */
export function calendarMonthBounds(count = 3, now = Date.now(), tz = STATS_TZ): Bucket[] {
  const p = localParts(now, tz);
  const out: Bucket[] = [];
  for (let i = count - 1; i >= 0; i--) {
    let year = p.year;
    let month = p.month - i;
    while (month < 1) {
      month += 12;
      year -= 1;
    }
    const nextYear = month === 12 ? year + 1 : year;
    const nextMonth = month === 12 ? 1 : month + 1;
    out.push({
      label: `${pad(year, 4)}-${pad(month)}`,
      start: zonedMidnight(year, month, 1, tz),
      end: zonedMidnight(nextYear, nextMonth, 1, tz),
    });
  }
  return out;
}

/**
 * The academic term an instant falls in (Taiwanese semesters, as in UniBooks): the first semester from August to
 * January, the second from February to July. Index = year * 2 + (1 for the first semester).
 */
export function termIndex(ms: number, tz = STATS_TZ): number {
  const { year, month } = localParts(ms, tz);
  if (month >= 8) return year * 2 + 1;
  if (month === 1) return (year - 1) * 2 + 1;
  return year * 2;
}

/** The instant (ms) term `index` starts (local midnight on 1 August or 1 February); it ends where `index + 1` starts. */
export function termStart(index: number, tz = STATS_TZ): number {
  return index % 2 ? zonedMidnight((index - 1) / 2, 8, 1, tz) : zonedMidnight(index / 2, 2, 1, tz);
}

/**
 * `year` is the calendar year the term starts in; `roc_year` / `semester` are how Taiwanese schools name it
 * (academic year 113, semester 1, starts in August 2024; its second semester in February 2025).
 */
export function termLabel(index: number) {
  const first = index % 2 === 1;
  const year = Math.floor(index / 2);
  const academicStart = first ? year : year - 1;
  return { year, season: first ? 'autumn' : 'spring', roc_year: academicStart - 1911, semester: first ? 1 : 2 };
}

/** Python round(): halves to even. */
export function roundHalfEven(x: number, digits = 0): number {
  const f = 10 ** digits;
  const v = x * f;
  const r = Math.round(v);
  const isHalf = Math.abs(v - Math.trunc(v)) === 0.5;
  return (isHalf && r % 2 !== 0 ? r - 1 : r) / f;
}

export function ratio(num: number, den: number, digits = 4): number | null {
  return den ? roundHalfEven(num / den, digits) : null;
}

export function median(values: number[]): number | null {
  if (values.length === 0) return null;
  const s = [...values].sort((a, b) => a - b);
  const mid = Math.floor(s.length / 2);
  return s.length % 2 ? (s[mid] ?? 0) : ((s[mid - 1] ?? 0) + (s[mid] ?? 0)) / 2;
}
