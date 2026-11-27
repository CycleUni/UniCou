/**
 * Weekly course meetings (timetable, SDD §22.10) as class-period ranges: weekday 0 = Sunday … 6 = Saturday,
 * `period_from`／`period_to` are 0-based inclusive indices into the course's effective period table
 * (course → school → built-in, services/periods). Times and labels are derived on read, so editing a table
 * moves every meeting that uses it. Part of the course (GET /courses, GET /courses/{cid}); replaced as a whole
 * by staff (PUT /courses/{cid}/meetings, in courses.ts with the other course edits).
 */
import { asc } from 'drizzle-orm';
import { courseMeetings, type Database } from '../../db';
import { inList } from '../../lib/sql';
import type { Period } from '../periods/periods';

export interface MeetingJson {
  id: string;
  weekday: number;
  period_from: number;
  period_to: number;
  /** Derived from the course's effective table (Asia/Taipei `HH:MM`). */
  start_time: string;
  end_time: string;
  from_label: string;
  to_label: string;
  location: string | null;
}

export interface MeetingRow {
  course_id: string;
  id: string;
  weekday: number;
  period_from: number;
  period_to: number;
  location: string | null;
}

/** Fixed UTC+8 (Taiwan has no DST): the Asia/Taipei weekday of an instant. */
export function taipeiWeekday(ms: number): number {
  return new Date(ms + 8 * 3_600_000).getUTCDay();
}

/** Selected meeting columns (snake_case keys, the MeetingRow shape). */
export const meetingCols = {
  course_id: courseMeetings.courseId,
  id: courseMeetings.id,
  weekday: courseMeetings.weekday,
  period_from: courseMeetings.periodFrom,
  period_to: courseMeetings.periodTo,
  location: courseMeetings.location,
};
export const meetingOrder = [asc(courseMeetings.weekday), asc(courseMeetings.periodFrom), asc(courseMeetings.sort), asc(courseMeetings.id)];

/** Meetings of the given courses, sorted (weekday, period_from), for db.batch. */
export function meetingsQuery(db: Database, courseIds: readonly string[]) {
  return db
    .select(meetingCols)
    .from(courseMeetings)
    .where(inList(courseMeetings.courseId, courseIds))
    .orderBy(...meetingOrder);
}

/**
 * Derive times and labels. Writes keep indices inside the table (meetings are validated against it and table
 * changes are rejected when a meeting would fall outside); indices are clamped anyway so a race never breaks reads.
 */
export function deriveMeeting(m: Omit<MeetingRow, 'course_id'>, periods: readonly Period[]): MeetingJson {
  const last = Math.max(periods.length - 1, 0);
  const from = periods[Math.min(m.period_from, last)];
  const to = periods[Math.min(Math.max(m.period_to, m.period_from), last)];
  return {
    id: m.id,
    weekday: m.weekday,
    period_from: m.period_from,
    period_to: m.period_to,
    start_time: from?.start_time ?? '',
    end_time: to?.end_time ?? '',
    from_label: from?.label ?? '',
    to_label: to?.label ?? '',
    location: m.location,
  };
}

export function groupMeetings(rows: readonly MeetingRow[]): Map<string, MeetingRow[]> {
  const out = new Map<string, MeetingRow[]>();
  for (const r of rows) out.set(r.course_id, [...(out.get(r.course_id) ?? []), r]);
  return out;
}
