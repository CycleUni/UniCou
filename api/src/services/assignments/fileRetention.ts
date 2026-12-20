/**
 * Submitted homework files expire (SDD §12.6): POLICY.HW_FILE_RETENTION_DAYS after the due date (the creation date when
 * there is none), unless staff keep them another year (once; POLICY.HW_FILE_MAX_KEEP_DAYS in all). Staff are told
 * POLICY.HW_FILE_NOTICE_DAYS before. Only the files go; grades, feedback and the submission rows stay.
 *
 * The stored objects are deleted by the daily cleanup itself (expireSubmissionFiles); the file rows stay as `expired`.
 */
import { notifyCourseChanged } from '../live/liveClient';
import { and, eq, inArray, isNull, sql } from 'drizzle-orm';
import {
  assignmentFileRetention,
  assignmentSubmissions,
  assignments,
  courseMembers,
  courses,
  createDb,
  deviceTokens,
  files,
  users,
} from '../../db';
import type { Env } from '../../env';
import { AppError } from '../../lib/errors';
import { POLICY } from '../../lib/policy';
import { inList } from '../../lib/sql';
import { DAY, now } from '../../lib/time';
import { enqueueDeliveries } from '../notify/push';
import { auditInsert, type RequestMeta } from '../admin/audit';

const RETAIN = POLICY.HW_FILE_RETENTION_DAYS * DAY;
const NOTICE = POLICY.HW_FILE_NOTICE_DAYS * DAY;
const MAX_KEEP = POLICY.HW_FILE_MAX_KEEP_DAYS * DAY;
/** Assignments handled per cleanup run (the rest wait for the next one). */
const BATCH = 50;

/** When the files of an assignment are due to be removed. */
export function filesExpireAt(a: { due_at: number | null; created_at: number }, keepUntil: number | null): number {
  return keepUntil ?? (a.due_at ?? a.created_at) + RETAIN;
}

/** The retention rows of [ids] by assignment. */
export async function retentionOf(env: Env, ids: string[]) {
  const out = new Map<string, { keep_until: number | null; expired_at: number | null }>();
  if (ids.length === 0) return out;
  const r = assignmentFileRetention;
  const rows = await createDb(env.UNICOU_DB)
    .select({ id: r.assignmentId, keep_until: r.keepUntil, expired_at: r.expiredAt })
    .from(r)
    .where(inArray(r.assignmentId, ids));
  for (const x of rows) out.set(x.id, x);
  return out;
}

/** `files_expire_at` / `files_expired` for an assignment's JSON. */
export function retentionJson(
  a: { due_at: number | null; created_at: number },
  row: { keep_until: number | null; expired_at: number | null } | undefined,
) {
  return { files_expire_at: filesExpireAt(a, row?.keep_until ?? null), files_expired: row?.expired_at != null };
}

/** Staff: keep the submitted files another year (once, never beyond the maximum). */
export async function keepFiles(env: Env, id: string, actorId: string, meta: RequestMeta) {
  const db = createDb(env.UNICOU_DB);
  const [a] = await db
    .select({ id: assignments.id, course_id: assignments.courseId, due_at: assignments.dueAt, created_at: assignments.createdAt })
    .from(assignments)
    .where(and(eq(assignments.id, id), isNull(assignments.deletedAt)))
    .limit(1);
  if (!a) throw new AppError('common.errNotFound');
  const row = (await retentionOf(env, [id])).get(id);
  if (row?.expired_at != null) throw new AppError('hw.errFilesExpired');
  const base = a.due_at ?? a.created_at;
  const current = filesExpireAt(a, row?.keep_until ?? null);
  const next = Math.min(current + RETAIN, base + MAX_KEEP);
  if (next <= current) throw new AppError('hw.errKeepMax');
  const r = assignmentFileRetention;
  await db
    .insert(r)
    .values({ assignmentId: id, keepUntil: next, notifiedAt: null })
    .onConflictDoUpdate({ target: r.assignmentId, set: { keepUntil: next, notifiedAt: null } });
  await auditInsert(db, {
    actorId,
    courseId: a.course_id,
    action: 'assignment.keep_files',
    targetType: 'assignment',
    targetId: id,
    details: { files_expire_at: next },
    ...meta,
  });
  await notifyCourseChanged(env, a.course_id, { scope: 'assignments', audience: 'staff', id });
  return { files_expire_at: next, files_expired: false };
}

/** Candidate assignments: expiry (kept or by default) before [before], nothing removed yet, course alive. */
function expiringBefore(db: ReturnType<typeof createDb>, before: number) {
  const r = assignmentFileRetention;
  const expiry = sql<number>`COALESCE(${r.keepUntil}, COALESCE(${assignments.dueAt}, ${assignments.createdAt}) + ${RETAIN})`;
  return db
    .select({
      id: assignments.id,
      course_id: assignments.courseId,
      title: assignments.title,
      notified_at: r.notifiedAt,
    })
    .from(assignments)
    .innerJoin(courses, and(eq(courses.id, assignments.courseId), isNull(courses.deletedAt)))
    .leftJoin(r, eq(r.assignmentId, assignments.id))
    .where(
      and(
        isNull(assignments.deletedAt),
        isNull(r.expiredAt),
        sql`${expiry} < ${before}`,
        sql`EXISTS (SELECT 1 FROM ${assignmentSubmissions} s WHERE s.assignment_id = ${assignments.id})`,
      ),
    )
    .limit(BATCH + 1);
}

/**
 * Removes the stored objects of the submitted files of every assignment past its expiry and marks the rows `expired`.
 * A row stays: the submission still points at it (a foreign key), and the name shows what was handed in. A failed
 * delete throws before anything is marked, so the next run tries again.
 */
export async function expireSubmissionFiles(env: Env): Promise<{ assignments: number; files: number; backlog: boolean }> {
  const db = createDb(env.UNICOU_DB);
  const t = now();
  const due = await expiringBefore(db, t);
  let filesRemoved = 0;
  for (const a of due.slice(0, BATCH)) {
    const rows = (await db.execute(sql`
      SELECT f.id, f.r2_key FROM files f
       WHERE f.purpose = 'assignment_submission' AND f.status = 'committed'
         AND f.id IN (SELECT s.file_id FROM assignment_submissions s WHERE s.assignment_id = ${a.id}
                      UNION SELECT j.value FROM assignment_submissions s, jsonb_array_elements_text(s.file_ids_json::jsonb) AS j(value)
                       WHERE s.assignment_id = ${a.id})`)) as unknown as { id: string; r2_key: string }[];
    if (rows.length > 0) {
      await env.UNICOU_R2_FILES.delete(rows.map((r) => r.r2_key));
      await db
        .update(files)
        .set({ status: 'expired' })
        .where(
          and(
            inList(
              files.id,
              rows.map((r) => r.id),
            ),
            eq(files.status, 'committed'),
          ),
        );
    }
    filesRemoved += rows.length;
    const r = assignmentFileRetention;
    await db
      .insert(r)
      .values({ assignmentId: a.id, expiredAt: t })
      .onConflictDoUpdate({ target: r.assignmentId, set: { expiredAt: t } });
  }
  return { assignments: Math.min(due.length, BATCH), files: filesRemoved, backlog: due.length > BATCH };
}

/** Tells the course staff (a push to those with a device), once per assignment, that its files go within the notice period. */
export async function noticeExpiringFiles(env: Env): Promise<{ assignments: number; pushed: number }> {
  const db = createDb(env.UNICOU_DB);
  const t = now();
  const due = (await expiringBefore(db, t + NOTICE)).slice(0, BATCH).filter((a) => a.notified_at === null);
  let pushed = 0;
  for (const a of due) {
    const [course] = await db.select({ title: courses.title }).from(courses).where(eq(courses.id, a.course_id)).limit(1);
    const staff = env.FCM_SERVICE_ACCOUNT
      ? await db
          .select({ id: users.id, locale: users.locale })
          .from(courseMembers)
          .innerJoin(users, eq(users.id, courseMembers.userId))
          .where(
            and(
              eq(courseMembers.courseId, a.course_id),
              inArray(courseMembers.courseRole, ['owner', 'ta']),
              eq(courseMembers.status, 'active'),
              isNull(users.deletedAt),
              eq(users.isActive, true),
              sql`EXISTS (SELECT 1 FROM ${deviceTokens} WHERE ${deviceTokens.userId} = ${users.id})`,
            ),
          )
      : [];
    const ok = await enqueueDeliveries(
      env,
      staff.map((u) => ({
        dedupe_key: `push:hwfiles:${a.id}:${u.id}`,
        event: 'hwfiles' as const,
        user_id: u.id,
        course_id: a.course_id,
        ref_id: a.id,
        locale: u.locale === 'en' ? ('en' as const) : ('zh-TW' as const),
        course_title: course?.title ?? '',
        ref_title: a.title,
      })),
    );
    if (ok) pushed += staff.length;
    const r = assignmentFileRetention;
    await db
      .insert(r)
      .values({ assignmentId: a.id, notifiedAt: t })
      .onConflictDoUpdate({ target: r.assignmentId, set: { notifiedAt: t } });
  }
  return { assignments: due.length, pushed };
}
