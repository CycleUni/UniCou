/**
 * Weekly course meeting times (timetable, SDD §22.10). Wall-clock `HH:MM` in Asia/Taipei, weekday
 * 0 = Sunday … 6 = Saturday; part of the course (GET /courses, GET /courses/{cid}) and replaced as a
 * whole by staff (PUT /courses/{cid}/meetings, in courses.ts with the other course edits).
 */
import type { Env } from '../../env';

export interface MeetingJson {
  id: string;
  weekday: number;
  start_time: string;
  end_time: string;
  location: string | null;
}

export interface MeetingRow extends MeetingJson {
  course_id: string;
}

/** Fixed UTC+8 (Taiwan has no DST): the Asia/Taipei weekday of an instant. */
export function taipeiWeekday(ms: number): number {
  return new Date(ms + 8 * 3_600_000).getUTCDay();
}

/** Meetings of the given courses, sorted (weekday, start_time). */
export function meetingsStmt(env: Env, courseIds: readonly string[], weekday?: number): D1PreparedStatement {
  return env.DB.prepare(
    `SELECT course_id, id, weekday, start_time, end_time, location FROM course_meetings
      WHERE course_id IN (SELECT value FROM json_each(?1)) ${weekday === undefined ? '' : 'AND weekday = ?2'}
      ORDER BY weekday, start_time, sort, id`,
  ).bind(JSON.stringify(courseIds), ...(weekday === undefined ? [] : [weekday]));
}

export const toMeetingJson = (m: MeetingJson): MeetingJson => ({
  id: m.id,
  weekday: m.weekday,
  start_time: m.start_time,
  end_time: m.end_time,
  location: m.location,
});

export function groupMeetings(rows: readonly MeetingRow[]): Map<string, MeetingJson[]> {
  const out = new Map<string, MeetingJson[]>();
  for (const r of rows) out.set(r.course_id, [...(out.get(r.course_id) ?? []), toMeetingJson(r)]);
  return out;
}

export async function listMeetings(env: Env, courseId: string): Promise<MeetingJson[]> {
  const { results } = await meetingsStmt(env, [courseId]).all<MeetingRow>();
  return results.map(toMeetingJson);
}
