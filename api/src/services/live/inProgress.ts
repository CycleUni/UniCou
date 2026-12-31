/** Whether anything of a course is still running or being settled: statistics, tables and files of the course leave it out and say so. */
import { and, eq, exists, inArray, sql } from 'drizzle-orm';
import { activities, attendanceSessions, courses, createDb, type Database } from '../../db';
import { read, runRead, type Read } from '../../db/read';
import type { Env } from '../../env';
import { localized, type UiLocale } from '../../lib/localeText';

const LIVE = ['open', 'closing', 'flushing', 'flush_failed'] as const;

/** The line at the top of a file that leaves such units out. */
export const inProgressNote = (locale: UiLocale): string =>
  localized(
    locale,
    '註：進行中或結算中的活動與點名未納入',
    'Note: activities and attendance sheets in progress or being settled are not included',
  );

export function liveUnitsRead(db: Database, courseId: string): Read<boolean> {
  const running = [
    db
      .select({ one: sql`1` })
      .from(activities)
      .where(and(eq(activities.courseId, courseId), inArray(activities.status, LIVE))),
    db
      .select({ one: sql`1` })
      .from(attendanceSessions)
      .where(and(eq(attendanceSessions.courseId, courseId), inArray(attendanceSessions.status, LIVE))),
  ] as const;
  const stmt = db
    .select({ live: sql<number>`(${exists(running[0])} OR ${exists(running[1])})`.as('live') })
    .from(courses)
    .where(eq(courses.id, courseId))
    .limit(1);
  return read([stmt], ([[row]]) => row?.live === 1);
}

export async function hasLiveUnits(env: Env, courseId: string): Promise<boolean> {
  const db = createDb(env.UNICOU_DB);
  return runRead(db, liveUnitsRead(db, courseId));
}
