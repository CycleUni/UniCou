/**
 * iCalendar (RFC 5545) writer for the personal calendar feed (C-FBK-03; SDD §22.29). Pure functions, no I/O.
 *  - Weekly classes are one VEVENT each with `RRULE:FREQ=WEEKLY;UNTIL=…` from the first matching day of the term (or of the
 *    event's own dates) to its end, in the event's own VTIMEZONE (`tz`, defaulting to Asia/Taipei; unknown zones fall back
 *    to Asia/Taipei). Asia/Taipei's VTIMEZONE is always emitted first, followed by one block per other used zone in a
 *    fixed order.
 *  - Assignment due dates are zero-length events at the due instant (UTC), allowed by RFC 5545 §3.6.1.
 *  - One-off sessions (study plan, SDD §22.52.3) are the same with an end.
 * Lines end with CRLF and are folded at 75 octets without splitting a UTF-8 character; text is escaped (§3.3.11).
 */
import { localParts } from '../admin/statsTime';

export const ICS_TZID = 'Asia/Taipei';
const DAY_MS = 86_400_000;

interface DstRule {
  dtstart: string;
  rrule: string;
  from: string;
  to: string;
  tzname: string;
}

function fixedVtimezone(tzid: string, offset: string, tzname: string): readonly string[] {
  return [
    'BEGIN:VTIMEZONE',
    `TZID:${tzid}`,
    'BEGIN:STANDARD',
    'DTSTART:19700101T000000',
    `TZOFFSETFROM:${offset}`,
    `TZOFFSETTO:${offset}`,
    `TZNAME:${tzname}`,
    'END:STANDARD',
    'END:VTIMEZONE',
  ];
}

function dstVtimezone(tzid: string, daylight: DstRule, standard: DstRule): readonly string[] {
  return [
    'BEGIN:VTIMEZONE',
    `TZID:${tzid}`,
    'BEGIN:DAYLIGHT',
    `DTSTART:${daylight.dtstart}`,
    `RRULE:FREQ=YEARLY;${daylight.rrule}`,
    `TZOFFSETFROM:${daylight.from}`,
    `TZOFFSETTO:${daylight.to}`,
    `TZNAME:${daylight.tzname}`,
    'END:DAYLIGHT',
    'BEGIN:STANDARD',
    `DTSTART:${standard.dtstart}`,
    `RRULE:FREQ=YEARLY;${standard.rrule}`,
    `TZOFFSETFROM:${standard.from}`,
    `TZOFFSETTO:${standard.to}`,
    `TZNAME:${standard.tzname}`,
    'END:STANDARD',
    'END:VTIMEZONE',
  ];
}

const TAIPEI_VTIMEZONE = fixedVtimezone(ICS_TZID, '+0800', 'CST');

const OTHER_VTIMEZONES: readonly (readonly [string, readonly string[]])[] = [
  ['Asia/Hong_Kong', fixedVtimezone('Asia/Hong_Kong', '+0800', 'HKT')],
  ['Asia/Shanghai', fixedVtimezone('Asia/Shanghai', '+0800', 'CST')],
  ['Asia/Tokyo', fixedVtimezone('Asia/Tokyo', '+0900', 'JST')],
  ['Asia/Seoul', fixedVtimezone('Asia/Seoul', '+0900', 'KST')],
  [
    'America/New_York',
    dstVtimezone(
      'America/New_York',
      { dtstart: '20070311T020000', rrule: 'BYMONTH=3;BYDAY=2SU', from: '-0500', to: '-0400', tzname: 'EDT' },
      { dtstart: '20071104T020000', rrule: 'BYMONTH=11;BYDAY=1SU', from: '-0400', to: '-0500', tzname: 'EST' },
    ),
  ],
  [
    'Australia/Sydney',
    dstVtimezone(
      'Australia/Sydney',
      { dtstart: '20081005T020000', rrule: 'BYMONTH=10;BYDAY=1SU', from: '+1000', to: '+1100', tzname: 'AEDT' },
      { dtstart: '20080406T030000', rrule: 'BYMONTH=4;BYDAY=1SU', from: '+1100', to: '+1000', tzname: 'AEST' },
    ),
  ],
  [
    'Europe/London',
    dstVtimezone(
      'Europe/London',
      { dtstart: '19960331T010000', rrule: 'BYMONTH=3;BYDAY=-1SU', from: '+0000', to: '+0100', tzname: 'BST' },
      { dtstart: '19961027T020000', rrule: 'BYMONTH=10;BYDAY=-1SU', from: '+0100', to: '+0000', tzname: 'GMT' },
    ),
  ],
];

const KNOWN_ZONES = new Map<string, readonly string[]>([[ICS_TZID, TAIPEI_VTIMEZONE], ...OTHER_VTIMEZONES]);

function resolveZone(tz?: string): string {
  return tz !== undefined && KNOWN_ZONES.has(tz) ? tz : ICS_TZID;
}

export interface WeeklyEvent {
  kind: 'weekly';
  uid: string;
  summary: string;
  /** 0 = Sunday … 6 = Saturday in `tz` (default Asia/Taipei). */
  weekday: number;
  /** `HH:MM` in `tz` (default Asia/Taipei). */
  start_time: string;
  end_time: string;
  /** IANA time zone of `weekday`, `start_time`, `end_time` and `term` (absent or unknown = Asia/Taipei). */
  tz?: string | undefined;
  /** Repeats in these dates instead of the calendar's term: [start, end) epoch ms, both midnights in `tz`. */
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

/** `YYYYMMDD` of the first `tz` day on `weekday`, counting from the local day `ms` falls in. */
export function firstLocalDate(ms: number, weekday: number, tz = ICS_TZID): string {
  const p = localParts(ms, tz);
  // That local day's midnight, as a UTC-fields date, so adding days ignores DST shifts.
  let day = Date.UTC(p.year, p.month - 1, p.day);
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

function weeklyLines(e: WeeklyEvent, term: CalendarInput['term'], tz: string): string[] | null {
  const start = localTime(e.start_time);
  const end = localTime(e.end_time);
  if (start === null || end === null || end <= start || e.weekday < 0 || e.weekday > 6) return null;
  const date = firstLocalDate(term.start, e.weekday, tz);
  const endParts = localParts(term.end, tz);
  const endDate = `${pad(endParts.year, 4)}${pad(endParts.month)}${pad(endParts.day)}`;
  // DTSTART is an occurrence whatever UNTIL says: dates with no such weekday in them hold no class.
  if (date >= endDate) return null;
  return [
    `DTSTART;TZID=${tz}:${date}T${start}`,
    `DTEND;TZID=${tz}:${date}T${end}`,
    // UNTIL is UTC when DTSTART carries a TZID (RFC 5545 §3.3.10); the last second of the term.
    `RRULE:FREQ=WEEKLY;UNTIL=${utcStamp(term.end - 1000)}`,
    ...(e.location ? [`LOCATION:${escapeText(e.location)}`] : []),
  ];
}

/** The whole VCALENDAR document. Events that cannot be placed (no times) are left out. */
export function buildCalendar(input: CalendarInput): string {
  const header = [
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
  ];
  const stamp = utcStamp(input.stamp);
  const usedZones = new Set<string>();
  const eventLines: string[] = [];
  for (const e of input.events) {
    let body: string[] | null;
    if (e.kind === 'weekly') {
      const tz = resolveZone(e.tz);
      body = weeklyLines(e, e.term ?? input.term, tz);
      if (body !== null) usedZones.add(tz);
    } else {
      body = [`DTSTART:${utcStamp(e.at)}`, e.end === undefined ? 'TRANSP:TRANSPARENT' : `DTEND:${utcStamp(e.end)}`];
    }
    if (body === null) continue;
    eventLines.push(
      'BEGIN:VEVENT',
      `UID:${e.uid}`,
      `DTSTAMP:${stamp}`,
      `SUMMARY:${escapeText(e.summary)}`,
      ...body,
      ...(e.description ? [`DESCRIPTION:${escapeText(e.description)}`] : []),
      'END:VEVENT',
    );
  }
  const lines = [...header, ...TAIPEI_VTIMEZONE];
  for (const [tzid, tzLines] of OTHER_VTIMEZONES) {
    if (usedZones.has(tzid)) lines.push(...tzLines);
  }
  lines.push(...eventLines, 'END:VCALENDAR');
  return lines.map(foldLine).join('\r\n') + '\r\n';
}
