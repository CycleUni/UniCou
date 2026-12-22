/**
 * iCalendar (RFC 5545) writer for the personal calendar feed (C-FBK-03; SDD §22.29). Pure functions, no I/O.
 *  - Weekly classes are one VEVENT each with `RRULE:FREQ=WEEKLY;UNTIL=…` from the first matching day of the term (or of the
 *    event's own dates) to its end, local times in the Asia/Taipei VTIMEZONE (UTC+8 all year: Taiwan has no DST).
 *  - Assignment due dates are zero-length events at the due instant (UTC), allowed by RFC 5545 §3.6.1.
 *  - One-off sessions (study plan, SDD §22.52.3) are the same with an end.
 * Lines end with CRLF and are folded at 75 octets without splitting a UTF-8 character; text is escaped (§3.3.11).
 */

export const ICS_TZID = 'Asia/Taipei';
const TAIPEI_OFFSET_MS = 8 * 3_600_000;
const DAY_MS = 86_400_000;

export interface WeeklyEvent {
  kind: 'weekly';
  uid: string;
  summary: string;
  /** 0 = Sunday … 6 = Saturday (Asia/Taipei). */
  weekday: number;
  /** Asia/Taipei `HH:MM`. */
  start_time: string;
  end_time: string;
  /** Repeats in these dates instead of the calendar's term: [start, end) epoch ms, both Asia/Taipei midnights. */
  term?: CalendarInput['term'] | undefined;
  location?: string | null | undefined;
  description?: string | null | undefined;
}

export interface InstantEvent {
  kind: 'instant';
  uid: string;
  summary: string;
  /** Epoch ms. */
  at: number;
  /** Epoch ms; absent = a moment (a due date), which does not make anybody busy. */
  end?: number | undefined;
  description?: string | null | undefined;
}

export type CalendarEvent = WeeklyEvent | InstantEvent;

export interface CalendarInput {
  name: string;
  /** Epoch ms: DTSTAMP of every event. */
  stamp: number;
  /** The term the weekly events repeat in: [start, end) epoch ms. */
  term: { start: number; end: number };
  events: readonly CalendarEvent[];
}

/** RFC 5545 §3.3.11 TEXT escaping. */
export function escapeText(s: string): string {
  return s
    .replace(/\\/g, '\\\\')
    .replace(/;/g, '\\;')
    .replace(/,/g, '\\,')
    .replace(/\r\n|\r|\n/g, '\\n');
}

const encoder = new TextEncoder();

/** RFC 5545 §3.1: lines longer than 75 octets continue on the next line after CRLF + one space. */
export function foldLine(line: string): string {
  if (encoder.encode(line).length <= 75) return line;
  const out: string[] = [];
  let current = '';
  let bytes = 0;
  for (const ch of line) {
    const n = encoder.encode(ch).length;
    // The first line holds 75 octets; continuation lines 74 after their leading space.
    const limit = out.length === 0 ? 75 : 74;
    if (bytes + n > limit) {
      out.push(current);
      current = '';
      bytes = 0;
    }
    current += ch;
    bytes += n;
  }
  out.push(current);
  return out.join('\r\n ');
}

const pad = (n: number, w = 2) => String(n).padStart(w, '0');

/** `YYYYMMDDTHHMMSSZ` of an instant. */
export function utcStamp(ms: number): string {
  const d = new Date(ms);
  return `${pad(d.getUTCFullYear(), 4)}${pad(d.getUTCMonth() + 1)}${pad(d.getUTCDate())}T${pad(d.getUTCHours())}${pad(d.getUTCMinutes())}${pad(d.getUTCSeconds())}Z`;
}

/** `YYYYMMDD` of the first Asia/Taipei day on `weekday`, counting from the local day `ms` falls in. */
export function firstLocalDate(ms: number, weekday: number): string {
  const local = new Date(ms + TAIPEI_OFFSET_MS);
  // That local day's midnight, as a UTC-fields date.
  let day = Date.UTC(local.getUTCFullYear(), local.getUTCMonth(), local.getUTCDate());
  const shift = (weekday - new Date(day).getUTCDay() + 7) % 7;
  day += shift * DAY_MS;
  const d = new Date(day);
  return `${pad(d.getUTCFullYear(), 4)}${pad(d.getUTCMonth() + 1)}${pad(d.getUTCDate())}`;
}

const HHMM = /^([01]\d|2[0-3]):([0-5]\d)$/;

function localTime(hhmm: string): string | null {
  const m = HHMM.exec(hhmm);
  return m ? `${m[1]}${m[2]}00` : null;
}

function weeklyLines(e: WeeklyEvent, term: CalendarInput['term']): string[] | null {
  const start = localTime(e.start_time);
  const end = localTime(e.end_time);
  if (start === null || end === null || end <= start || e.weekday < 0 || e.weekday > 6) return null;
  const date = firstLocalDate(term.start, e.weekday);
  // DTSTART is an occurrence whatever UNTIL says: dates with no such weekday in them hold no class.
  if (date >= firstLocalDate(term.end, new Date(term.end + TAIPEI_OFFSET_MS).getUTCDay())) return null;
  return [
    `DTSTART;TZID=${ICS_TZID}:${date}T${start}`,
    `DTEND;TZID=${ICS_TZID}:${date}T${end}`,
    // UNTIL is UTC when DTSTART carries a TZID (RFC 5545 §3.3.10); the last second of the term.
    `RRULE:FREQ=WEEKLY;UNTIL=${utcStamp(term.end - 1000)}`,
    ...(e.location ? [`LOCATION:${escapeText(e.location)}`] : []),
  ];
}

/** The whole VCALENDAR document. Events that cannot be placed (no times) are left out. */
export function buildCalendar(input: CalendarInput): string {
  const lines = [
    'BEGIN:VCALENDAR',
    'VERSION:2.0',
    'PRODID:-//UniCou//Timetable//EN',
    'CALSCALE:GREGORIAN',
    'METHOD:PUBLISH',
    `X-WR-CALNAME:${escapeText(input.name)}`,
    `X-WR-TIMEZONE:${ICS_TZID}`,
    // Hints for subscribing apps (Apple / Outlook honour them; Google polls on its own schedule).
    'REFRESH-INTERVAL;VALUE=DURATION:PT6H',
    'X-PUBLISHED-TTL:PT6H',
    'BEGIN:VTIMEZONE',
    `TZID:${ICS_TZID}`,
    'BEGIN:STANDARD',
    'DTSTART:19700101T000000',
    'TZOFFSETFROM:+0800',
    'TZOFFSETTO:+0800',
    'TZNAME:CST',
    'END:STANDARD',
    'END:VTIMEZONE',
  ];
  const stamp = utcStamp(input.stamp);
  for (const e of input.events) {
    const body =
      e.kind === 'weekly'
        ? weeklyLines(e, e.term ?? input.term)
        : [`DTSTART:${utcStamp(e.at)}`, e.end === undefined ? 'TRANSP:TRANSPARENT' : `DTEND:${utcStamp(e.end)}`];
    if (body === null) continue;
    lines.push(
      'BEGIN:VEVENT',
      `UID:${e.uid}`,
      `DTSTAMP:${stamp}`,
      `SUMMARY:${escapeText(e.summary)}`,
      ...body,
      ...(e.description ? [`DESCRIPTION:${escapeText(e.description)}`] : []),
      'END:VEVENT',
    );
  }
  lines.push('END:VCALENDAR');
  return lines.map(foldLine).join('\r\n') + '\r\n';
}
