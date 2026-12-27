/**
 * Submitted homework files expire (SDD §12.6): POLICY.HW_FILE_RETENTION_DAYS after the due date (the creation date when
 * there is none), unless staff keep them another year (once; POLICY.HW_FILE_MAX_KEEP_DAYS in all). Staff are told
 * POLICY.HW_FILE_NOTICE_DAYS before. Only the files go; grades, feedback and the submission rows stay.
 *
 * The stored objects are deleted by the daily cleanup itself (expireSubmissionFiles); the file rows stay as `expired`.
 */
import { notifyCourseChanged } from '../live/liveClient';
import { and, eq, isNull, sql, type SQL } from 'drizzle-orm';
import { assignmentFileRetention, assignmentSubmissions, assignments, courses, createDb, files, type Database } from '../../db';
import { read } from '../../db/read';
import type { Env } from '../../env';
import { AppError } from '../../lib/errors';
import { POLICY } from '../../lib/policy';
import { inList } from '../../lib/sql';
import { DAY, now } from '../../lib/time';
import { pushStaffExpiry } from '../notify/staffExpiry';
import { auditInsert, type RequestMeta } from '../admin/audit';
import { oneWrite } from '../courses/oneWrite';
import { among, type AssignmentIds } from './reveal';

const RETAIN = POLICY.HW_FILE_RETENTION_DAYS * DAY;
const NOTICE = POLICY.HW_FILE_NOTICE_DAYS * DAY;
const MAX_KEEP = POLICY.HW_FILE_MAX_KEEP_DAYS * DAY;
/** Assignments handled per cleanup run (the rest wait for the next one). */
const BATCH = 50;
/** Keys one R2 delete takes. */
const R2_DELETE_MAX = 1000;

/** When the files of an assignment are due to be removed. */
export function filesExpireAt(a: { due_at: number | null; created_at: number }, keepUntil: number | null): number {
  return keepUntil ?? (a.due_at ?? a.created_at) + RETAIN;
}

export function retentionRows(db: Database, ids: AssignmentIds) {
  const r = assignmentFileRetention;
  return db.select({ id: r.assignmentId, keep_until: r.keepUntil, expired_at: r.expiredAt }).from(r).where(among(r.assignmentId, ids));
}

export const retentionMap = (rows: readonly { id: string; keep_until: number | null; expired_at: number | null }[]) =>
  new Map(rows.map((x) => [x.id, x]));

/** `files_expire_at` / `files_expired` for an assignment's JSON. */
export function retentionJson(
  a: { due_at: number | null; created_at: number },
  row: { keep_until: number | null; expired_at: number | null } | undefined,
) {
  return { files_expire_at: filesExpireAt(a, row?.keep_until ?? null), files_expired: row?.expired_at != null };
}

/** An assignment's dates and what became of its files; rides the sign-in check (POST …/keep-files). */
export function keepRead(db: Database, id: string) {
  const r = assignmentFileRetention;
  const row = db
    .select({ due_at: assignments.dueAt, created_at: assignments.createdAt, keep_until: r.keepUntil, expired_at: r.expiredAt })
    .from(assignments)
    .leftJoin(r, eq(r.assignmentId, assignments.id))
    .where(and(eq(assignments.id, id), isNull(assignments.deletedAt)))
    .limit(1);
  return read([row], ([[found]]) => found);
}

/** Staff: keep the submitted files another year (once, never beyond the maximum). */
export async function keepFiles(
  env: Env,
  id: string,
  courseId: string,
  a: ReturnType<ReturnType<typeof keepRead>['of']>,
  actorId: string,
  meta: RequestMeta,
) {
  if (a === undefined) throw new AppError('common.errNotFound');
  if (a.expired_at !== null) throw new AppError('hw.errFilesExpired');
  const base = a.due_at ?? a.created_at;
  const current = filesExpireAt(a, a.keep_until);
  const next = Math.min(current + RETAIN, base + MAX_KEEP);
  if (next <= current) throw new AppError('hw.errKeepMax');
  const r = assignmentFileRetention;
  const db = createDb(env.UNICOU_DB);
  await oneWrite(db, [
    db
      .insert(r)
      .values({ assignmentId: id, keepUntil: next, notifiedAt: null })
      .onConflictDoUpdate({ target: r.assignmentId, set: { keepUntil: next, notifiedAt: null } }),
    auditInsert(db, {
      actorId,
      courseId,
      action: 'assignment.keep_files',
      targetType: 'assignment',
      targetId: id,
      details: { files_expire_at: next },
      ...meta,
    }),
  ]);
  await notifyCourseChanged(env, courseId, { scope: 'assignments', audience: 'staff', id });
  return { files_expire_at: next, files_expired: false };
}

/** Candidate assignments: expiry (kept or by default) before [before], nothing removed yet, course alive. Deleted ones too: their files are still stored. */
function expiringBefore(db: ReturnType<typeof createDb>, before: number, more?: SQL) {
  const r = assignmentFileRetention;
  const expiry = sql<number>`COALESCE(${r.keepUntil}, COALESCE(${assignments.dueAt}, ${assignments.createdAt}) + ${RETAIN})`;
  return db
    .select({
      id: assignments.id,
      course_id: assignments.courseId,
      title: assignments.title,
      course_title: courses.title,
    })
    .from(assignments)
    .innerJoin(courses, and(eq(courses.id, assignments.courseId), isNull(courses.deletedAt)))
    .leftJoin(r, eq(r.assignmentId, assignments.id))
    .where(
      and(
        more,
        isNull(r.expiredAt),
        sql`${expiry} < ${before}`,
        // Links alone leave nothing to remove (SDD §22.101); a response may still hold the files of an earlier hand-in.
        sql`(EXISTS (SELECT 1 FROM ${assignmentSubmissions} s WHERE s.assignment_id = ${assignments.id} AND s.file_id IS NOT NULL)
          OR EXISTS (SELECT 1 FROM assignment_reveal_replies v WHERE v.assignment_id = ${assignments.id}
            AND (v.original_file_id IS NOT NULL OR v.revision_file_id IS NOT NULL)))`,
      ),
    )
    .limit(BATCH + 1);
}

/** One assignment's files: what was handed in, and the originals and revisions its feedback-first responses hold (SDD §22.61). */
async function expireOne(env: Env, db: Database, id: string, t: number): Promise<number> {
  const rows = (await db.execute(sql`
    SELECT f.id, f.r2_key FROM files f
     WHERE f.purpose = 'assignment_submission' AND f.status = 'committed'
       AND f.id IN (SELECT s.file_id FROM assignment_submissions s WHERE s.assignment_id = ${id}
                    UNION SELECT j.value FROM assignment_submissions s, jsonb_array_elements_text(s.file_ids_json::jsonb) AS j(value)
                     WHERE s.assignment_id = ${id}
                    UNION SELECT v.id FROM assignment_reveal_replies r, unnest(ARRAY[r.original_file_id, r.revision_file_id]) AS v(id)
                     WHERE r.assignment_id = ${id} AND v.id IS NOT NULL
                    UNION SELECT w.id FROM assignment_reveal_replies r, regexp_split_to_table(r.original_file_ids_json, '[^0-9A-Za-z_-]+') AS w(id)
                     WHERE r.assignment_id = ${id})`)) as unknown as { id: string; r2_key: string }[];
  for (let i = 0; i < rows.length; i += R2_DELETE_MAX)
    await env.UNICOU_R2_FILES.delete(rows.slice(i, i + R2_DELETE_MAX).map((r) => r.r2_key));
  const ids = rows.map((r) => r.id);
  const r = assignmentFileRetention;
  await oneWrite(db, [
    db
      .insert(r)
      .values({ assignmentId: id, expiredAt: t })
      .onConflictDoUpdate({ target: r.assignmentId, set: { expiredAt: t } }),
    ...(ids.length > 0
      ? [
          db
            .update(files)
            .set({ status: 'expired' })
            .where(and(inList(files.id, ids), eq(files.status, 'committed'))),
        ]
      : []),
  ]);
  return rows.length;
}

/**
 * Removes the stored objects of the submitted files of every assignment past its expiry and marks the rows `expired`.
 * A row stays: the submission still points at it (a foreign key), and the name shows what was handed in. A failed
 * delete leaves that assignment unmarked, so the next run tries it again; the others go on, and the first failure is thrown at the end.
 */
export async function expireSubmissionFiles(env: Env): Promise<{ assignments: number; files: number; backlog: boolean }> {
  const db = createDb(env.UNICOU_DB);
  const t = now();
  const due = await expiringBefore(db, t);
  let filesRemoved = 0;
  const failures: unknown[] = [];
  for (const a of due.slice(0, BATCH)) {
    try {
      filesRemoved += await expireOne(env, db, a.id, t);
    } catch (e) {
      failures.push(e);
    }
  }
  if (failures.length > 0) throw failures[0];
  return { assignments: Math.min(due.length, BATCH), files: filesRemoved, backlog: due.length > BATCH };
}

/** Tells the course staff (a push to those with a device), once per assignment, that its files go within the notice period. */
export async function noticeExpiringFiles(env: Env): Promise<{ assignments: number; pushed: number }> {
  const db = createDb(env.UNICOU_DB);
  const t = now();
  const due = (await expiringBefore(db, t + NOTICE, and(isNull(assignmentFileRetention.notifiedAt), isNull(assignments.deletedAt)))).slice(
    0,
    BATCH,
  );
  let pushed = 0;
  for (const a of due) {
    pushed += await pushStaffExpiry(env, 'hwfiles', a);
    const r = assignmentFileRetention;
    await db
      .insert(r)
      .values({ assignmentId: a.id, notifiedAt: t })
      .onConflictDoUpdate({ target: r.assignmentId, set: { notifiedAt: t } });
  }
  return { assignments: due.length, pushed };
}
