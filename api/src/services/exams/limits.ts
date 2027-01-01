/**
 * The exam page's limits (the monitor's full screen, cover and watermark) and how a teacher lifts them: all of them for one
 * student, or the cover for everyone while the exam is open. Students are sent the settings as they apply to them, so the App
 * needs no rule of its own; staff always see what is stored. Recording goes on either way.
 */
import { and, eq, isNull, sql } from 'drizzle-orm';
import { activities, createDb, examStudentRules, type Database } from '../../db';
import { read, type Read } from '../../db/read';
import type { ExamSettings } from '../../durable-objects/live/policies/exam';
import type { Env } from '../../env';
import { AppError } from '../../lib/errors';
import { typedJson } from '../../lib/sql';
import { now } from '../../lib/time';
import { firstApplied, writeCounted, writeTogether } from '../../lib/writeTogether';
import type { ActivityRow } from '../activities/activities';
import { auditInsert, auditInsertIf, type RequestMeta } from '../admin/audit';
import { notifyCourseChanged } from '../live/liveClient';
import { activeStudentIdsStmt } from './windows';

const x = examStudentRules;

/** The settings as they apply to a student: the limits act only with the monitor on, and not for one without limits. */
export function effectiveExamSettings(s: ExamSettings, noLimits: boolean): ExamSettings {
  return s.monitor && !noLimits ? s : { ...s, monitor_fullscreen: false, cover_on_blur: false, watermark: false };
}

/** Whether the limits are lifted for this student. */
export const noLimitsRead = (db: Database, activityId: string, userId: string): Read<boolean> =>
  read(
    [
      db
        .select({ no_limits: x.noLimits })
        .from(x)
        .where(and(eq(x.activityId, activityId), eq(x.userId, userId)))
        .limit(1),
    ],
    ([[row]]) => row?.no_limits === true,
  );

/** The students of an exam without limits. */
export const withoutLimitsStmt = (db: Database, activityId: string) =>
  db
    .select({ user_id: x.userId })
    .from(x)
    .where(and(eq(x.activityId, activityId), eq(x.noLimits, true)));

/** PUT /activities/{aid}/exam-students/{uid} (staff), whatever the exam's status. */
export async function putStudentRule(
  env: Env,
  row: ActivityRow,
  userId: string,
  noLimits: boolean,
  actorId: string,
  meta: RequestMeta,
): Promise<{ no_limits: boolean }> {
  if (row.kind !== 'exam') throw new AppError('exam.errNotExam');
  const db = createDb(env.UNICOU_DB);
  if ((await activeStudentIdsStmt(db, row.course_id, [userId])).length === 0) throw new AppError('common.errNotFound');
  const set = { noLimits, setBy: actorId, setAt: new Date(now()) };
  await writeTogether(db, [
    auditInsert(db, {
      actorId,
      courseId: row.course_id,
      action: 'exam.student_rule',
      targetType: 'activity',
      targetId: row.id,
      details: { user_id: userId, no_limits: noLimits },
      ...meta,
    }),
    db
      .insert(x)
      .values({ activityId: row.id, userId, ...set })
      .onConflictDoUpdate({ target: [x.activityId, x.userId], set }),
  ]);
  // A student must not hear of a draft, not even its id; there is nothing on their screen to read again either.
  if (row.status !== 'draft')
    await notifyCourseChanged(env, row.course_id, { scope: 'exam_limits', audience: `user:${userId}`, id: row.id });
  return { no_limits: noLimits };
}

/**
 * PATCH /activities/{aid}/exam-limits (staff): takes the cover off for everyone while the exam is open; it cannot be put back.
 * Only this key is written. The live channel's copy of the settings keeps the old value, which nothing there reads or writes
 * back (`playedSettingsSql`).
 */
export async function liftCover(env: Env, row: ActivityRow, actorId: string, meta: RequestMeta): Promise<{ cover_on_blur: false }> {
  if (row.kind !== 'exam') throw new AppError('exam.errNotExam');
  const db = createDb(env.UNICOU_DB);
  const lifted = await writeCounted(
    db,
    db
      .update(activities)
      .set({
        settingsJson: sql`(COALESCE(${typedJson(activities.settingsJson)}, '{}')::jsonb || '{"cover_on_blur":false}'::jsonb)::text`,
        rev: sql`${activities.rev} + 1`,
        updatedAt: now(),
      })
      .where(and(eq(activities.id, row.id), eq(activities.status, 'open'), isNull(activities.deletedAt)))
      .returning({ id: activities.id }),
    [
      auditInsertIf(
        db,
        {
          actorId,
          courseId: row.course_id,
          action: 'exam.limits',
          targetType: 'activity',
          targetId: row.id,
          details: { cover_on_blur: false },
          ...meta,
        },
        firstApplied,
      ),
    ],
  );
  if (lifted === 0) throw new AppError('common.errConflict', { extra: { reason: 'exam.notOpen' } });
  await notifyCourseChanged(env, row.course_id, { scope: 'exam_limits', audience: 'students', id: row.id });
  return { cover_on_blur: false };
}
