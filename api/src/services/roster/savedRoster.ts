/**
 * The class list staff chose to keep (SDD §22.89): student numbers, names and groups only, so that students who join later
 * can be compared without the file. It is only ever input for a comparison (matchImport.ts): it confirms nobody, and nothing
 * tells a student whether a number is on it.
 */
import { and, eq, type SQL, sql } from 'drizzle-orm';
import { courseRosters, courses, createDb, type Database } from '../../db';
import { read } from '../../db/read';
import type { Env } from '../../env';
import { AppError } from '../../lib/errors';
import { POLICY } from '../../lib/policy';
import { now } from '../../lib/time';
import type { SavedRosterRow } from '../../schemas/roster';
import { auditInsert, type RequestMeta } from '../admin/audit';
import { auditWhen, oneWrite, wrote } from '../courses/oneWrite';
import type { FileRow } from './convert/table';
import { activeStudentsStmt, compareRows } from './matchImport';
import { parseImportSource } from './importParse';

/**
 * When a list may still be used, for a query that joins `courses`: the course is neither archived nor deleted, its term has not
 * ended since the list was saved, and SAVED_ROSTER_RETENTION has not passed. Worked out here so that every way a course ends
 * (by hand, at the end of its term, a shorter term) counts at once; jobs/cleanup.ts deletes what fails it.
 */
export const savedRosterLive = (t: number): SQL => {
  const at = sql`to_timestamp(${t}::float8 / 1000)`;
  const termEnd = sql`to_timestamp(${courses.termEndsAt}::float8 / 1000)`;
  return sql`(${courses.archivedAt} IS NULL AND ${courses.deletedAt} IS NULL
    AND ${courseRosters.savedAt} > ${at} - make_interval(secs => ${POLICY.SAVED_ROSTER_RETENTION / 1000}::float8)
    AND (${courses.termEndsAt} IS NULL OR ${termEnd} > ${at} OR ${termEnd} <= ${courseRosters.savedAt}))`;
};

const liveStmt = (db: Database, cid: string) =>
  db
    .select({ rows: courseRosters.rows, saved_at: courseRosters.savedAt })
    .from(courseRosters)
    .innerJoin(courses, eq(courses.id, courseRosters.courseId))
    .where(and(eq(courseRosters.courseId, cid), savedRosterLive(now())));

const fileRows = (rows: readonly SavedRosterRow[]): FileRow[] => rows.map((r, i) => ({ line: i + 1, account: '', ...r }));

/** The kept rows as if a file had just been read; 404 when there is no list, or no longer. */
export async function savedRows(env: Env, cid: string): Promise<FileRow[]> {
  const [list] = await liveStmt(createDb(env.UNICOU_DB), cid);
  if (!list) throw new AppError('common.errNotFound');
  return fileRows(list.rows);
}

export const savedRosterRead = (db: Database, cid: string) =>
  read([liveStmt(db, cid), activeStudentsStmt(db, cid)], ([[list], students]) => {
    if (!list) return { saved: false as const };
    const { rows } = compareRows(parseImportSource({ rows: fileRows(list.rows), match: true }).rows, students);
    return {
      saved: true as const,
      rows: rows.length,
      saved_at: list.saved_at.getTime(),
      /** Members whose number is on the list and not confirmed yet. */
      to_confirm: rows.filter((r) => r.status === 'confirm' || r.status === 'name_differs').length,
    };
  });

export async function saveRoster(env: Env, cid: string, actorId: string, rows: SavedRosterRow[], meta: RequestMeta) {
  const db = createDb(env.UNICOU_DB);
  const savedAt = new Date(now());
  await oneWrite(db, [
    db
      .insert(courseRosters)
      .values({ courseId: cid, rows, savedAt })
      .onConflictDoUpdate({ target: courseRosters.courseId, set: { rows, savedAt } }),
    // Counts only: never the numbers.
    auditInsert(db, {
      actorId,
      courseId: cid,
      action: 'roster.list_save',
      targetType: 'course',
      targetId: cid,
      details: { rows: rows.length },
      ...meta,
    }),
  ]);
}

export async function deleteSavedRoster(env: Env, cid: string, actorId: string, meta: RequestMeta) {
  const db = createDb(env.UNICOU_DB);
  await oneWrite(db, [
    db.delete(courseRosters).where(eq(courseRosters.courseId, cid)),
    auditWhen({ actorId, courseId: cid, action: 'roster.list_delete', targetType: 'course', targetId: cid, ...meta }, wrote(0)),
  ]);
}
