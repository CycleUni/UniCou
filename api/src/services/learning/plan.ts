/**
 * Where the review sessions before an exam or a due date go (P1-22, SDD §22.52.3). Pure: dates and the weekly
 * timetable in, sessions out. All days and hours are Asia/Taipei (UTC+8 all year).
 */
const HOUR = 3_600_000;
const DAY = 24 * HOUR;
const TAIPEI = 8 * HOUR;

/** Days before the date on which to study: denser as it gets close. */
const BEFORE_EXAM = [14, 10, 7, 5, 3, 2, 1];
const BEFORE_DEADLINE = [2, 1];
/** Hours a session may be moved to when the chosen one is taken: 08:00 up to a session ending at 22:00. */
const EARLIEST = 8;
const LATEST = 21;

export interface PlanEvent {
  id: string;
  kind: 'exam' | 'makeup' | 'assignment';
  title: string;
  at: number;
}

/** A weekly class: weekday 0 = Sunday, times `HH:MM`. */
export interface Busy {
  weekday: number;
  start_time: string;
  end_time: string;
}

export interface Session {
  start_at: number;
  end_at: number;
  event_id: string;
  title: string;
}

const dayOf = (ms: number) => Math.floor((ms + TAIPEI) / DAY);
const minutes = (hhmm: string) => Number(hhmm.slice(0, 2)) * 60 + Number(hhmm.slice(3, 5));

/** Calendar days from today to the date (0 = today). */
export const daysLeft = (at: number, from: number) => dayOf(at) - dayOf(from);

/** The first hour of `day` free of classes: the chosen one, else later that day, else earlier. */
function freeSlot(day: number, preferred: number, busy: readonly Busy[]): number | null {
  const weekday = (day + 4) % 7; // 1970-01-01 was a Thursday.
  const classes = busy.filter((b) => b.weekday === weekday);
  const later = Array.from({ length: Math.max(0, LATEST - preferred) }, (_, i) => preferred + 1 + i);
  const earlier = Array.from(
    { length: Math.max(0, Math.min(preferred, LATEST + 1) - EARLIEST) },
    (_, i) => Math.min(preferred, LATEST + 1) - 1 - i,
  );
  const hour = [preferred, ...later, ...earlier].find((h) =>
    classes.every((c) => minutes(c.end_time) <= h * 60 || minutes(c.start_time) >= (h + 1) * 60),
  );
  return hour === undefined ? null : day * DAY + hour * HOUR - TAIPEI;
}

/** One session a day at most; a day two dates want goes to the nearer one. Never after the date itself. */
export function planSessions(events: readonly PlanEvent[], busy: readonly Busy[], preferred: number, from: number): Session[] {
  const taken = new Map<number, Session>();
  for (const e of [...events].sort((a, b) => a.at - b.at)) {
    for (const before of e.kind === 'assignment' ? BEFORE_DEADLINE : BEFORE_EXAM) {
      const day = dayOf(e.at) - before;
      if (taken.has(day)) continue;
      const start = freeSlot(day, preferred, busy);
      if (start === null || start < from || start + HOUR > e.at) continue;
      taken.set(day, { start_at: start, end_at: start + HOUR, event_id: e.id, title: e.title });
    }
  }
  return [...taken.values()].sort((a, b) => a.start_at - b.start_at);
}

/** Whether `at` and `session` fall on the same Taipei day. */
export const sameDay = (a: number, b: number) => dayOf(a) === dayOf(b);
