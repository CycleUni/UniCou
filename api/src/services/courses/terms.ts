/**
 * Course terms (學年期, SDD §22.62). A course names the term it belongs to as "<ROC academic year>-<1|2>", e.g.
 * "115-1" (August 2026 – January 2027) and "115-2" (February – July 2027): the same Taiwanese semesters, starting
 * at local midnight on 1 August / 1 February in Asia/Taipei, as the admin statistics and the calendar feed
 * (admin/statsTime.ts). A teacher picks the current term or the next one; a course of a term that has not begun
 * is left out of every timetable (the App's week, today's classes, a friend's week, the calendar feed) until it
 * does. Courses the school's roster sync creates keep the school's own term string; "1151" is read like "115-1".
 */
import { termIndex, termLabel, termStart } from '../admin/statsTime';

/** "115-1" for the term index (statsTime.termIndex) it names. */
export function termCode(index: number): string {
  const { roc_year, semester } = termLabel(index);
  return `${roc_year}-${semester}`;
}

/** Term index of "115-1" (or a school's "1151"); null for anything else, which then names no term. */
export function parseTerm(code: string | null | undefined): number | null {
  if (code === null || code === undefined) return null;
  const m = /^(\d{2,3})-([12])$/.exec(code) ?? /^(\d{3})([12])$/.exec(code);
  if (m === null) return null;
  const academicStart = Number(m[1]) + 1911;
  return m[2] === '1' ? academicStart * 2 + 1 : (academicStart + 1) * 2;
}

/** The terms a teacher may put a course in at [at]: the current one (the default) and the next. */
export function selectableTerms(at: number): { current: string; next: string } {
  const index = termIndex(at);
  return { current: termCode(index), next: termCode(index + 1) };
}

/** When the course's term begins (ms), or null when its semester names no term. */
export function termStartsAt(semester: string | null): number | null {
  const index = parseTerm(semester);
  return index === null ? null : termStart(index);
}

/** Whether a course with this start belongs on a timetable at [at]: its term has begun, or it names none. */
export const onTimetable = (c: { starts_at: number | null }, at: number) => c.starts_at === null || c.starts_at <= at;
