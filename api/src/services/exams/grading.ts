/**
 * Manual grading (T-EXAM-05; SDD §9.2 PATCH /responses/{rid}/grade, POST /activities/{aid}/grades:bulk).
 * Only on a settled (`closed`) exam, only text / image items, score ≤ the item's points. Each grade is
 * guarded by `responses.grade_rev` (optimistic lock) and never touches `responses.rev`, which belongs to
 * the DO flush/verify. The submission's scores and status are recomputed and `stats_rev` bumped in the
 * same batch (SDD §12.2); every change is audited (§11.1 graded → graded: 改分（audit）).
 */
import type { Env } from '../../env';
import { isManualType } from '../../durable-objects/live/policies/exam';
import { examScoresForSubmissionsStmt } from '../../durable-objects/live/units/examScores';
import { AppError } from '../../lib/errors';
import { now } from '../../lib/time';
import { auditStmt, type RequestMeta } from '../admin/audit';
import { isSettling } from '../activities/activities';
import { bumpStatsRevStmt } from '../roster/members';

interface GradeTarget {
  id: string;
  activity_id: string;
  item_id: string;
  run_no: number;
  submission_id: string;
  user_id: string;
  score: number | null;
  graded_by: string | null;
  graded_at: number | null;
  grade_rev: number;
  course_id: string;
  kind: string;
  status: string;
  current_run: number;
  item_type: string;
  points: number | null;
}

const TARGET_SQL = `SELECT r.id, r.activity_id, r.item_id, r.run_no, r.submission_id, r.user_id, r.score, r.graded_by, r.graded_at, r.grade_rev,
        a.course_id, a.kind, a.status, a.run_no AS current_run, i.type AS item_type, i.points
   FROM responses r JOIN activities a ON a.id = r.activity_id AND a.deleted_at IS NULL JOIN activity_items i ON i.id = r.item_id`;

/** Course of a response (authorisation lookup for /responses/{rid}). */
export async function responseCourseId(env: Env, rid: string): Promise<string | null> {
  const r = await env.DB.prepare(
    `SELECT a.course_id FROM responses r JOIN activities a ON a.id = r.activity_id AND a.deleted_at IS NULL WHERE r.id = ?`,
  )
    .bind(rid)
    .first<{ course_id: string }>();
  return r?.course_id ?? null;
}

/** Grading needs a settled exam (409 live.errSettling otherwise, SDD §9.2) — and the current run. */
function assertGradable(t: Pick<GradeTarget, 'kind' | 'status' | 'run_no' | 'current_run'>): void {
  if (t.kind !== 'exam') throw new AppError('exam.errNotExam');
  if (t.status !== 'closed') throw new AppError(isSettling(t.status) || t.status === 'open' ? 'live.errSettling' : 'live.errNotClosed');
  if (t.run_no !== t.current_run) throw new AppError('exam.errStaleRun');
}

function assertScore(t: Pick<GradeTarget, 'item_type' | 'points'>, score: number | null, field: string): void {
  if (!isManualType(t.item_type)) throw new AppError('exam.errAutoScored');
  if (score !== null && score > (t.points ?? 0))
    throw new AppError('common.errValidation', { extra: { fields: { [field]: 'exam.validation.scoreAbovePoints' }, points: t.points } });
}

function gradeStmt(env: Env, rid: string, score: number | null, expectedRev: number, actorId: string, t: number, activityId: string) {
  return env.DB.prepare(
    `UPDATE responses SET score = ?1, graded_by = CASE WHEN ?1 IS NULL THEN NULL ELSE ?2 END, graded_at = CASE WHEN ?1 IS NULL THEN NULL ELSE ?3 END,
            grade_rev = grade_rev + 1
      WHERE id = ?4 AND grade_rev = ?5 AND EXISTS (SELECT 1 FROM activities WHERE id = ?6 AND status = 'closed' AND deleted_at IS NULL)`,
  ).bind(score, actorId, t, rid, expectedRev, activityId);
}

const gradeJson = (
  r: Pick<GradeTarget, 'id' | 'item_id' | 'user_id' | 'score' | 'graded_by' | 'graded_at' | 'grade_rev' | 'submission_id'>,
) => ({
  response_id: r.id,
  item_id: r.item_id,
  user_id: r.user_id,
  submission_id: r.submission_id,
  score: r.score,
  graded_by: r.graded_by,
  graded_at: r.graded_at,
  grade_rev: r.grade_rev,
});

async function submissionJson(env: Env, sid: string) {
  return env.DB.prepare(`SELECT id AS submission_id, status, auto_score, manual_score, total_score FROM submissions WHERE id = ?`)
    .bind(sid)
    .first<{ submission_id: string; status: string; auto_score: number | null; manual_score: number | null; total_score: number | null }>();
}

/** PATCH /responses/{rid}/grade. */
export async function gradeResponse(
  env: Env,
  rid: string,
  input: { score: number | null; rev: number },
  actorId: string,
  meta: RequestMeta,
) {
  const target = await env.DB.prepare(`${TARGET_SQL} WHERE r.id = ?`).bind(rid).first<GradeTarget>();
  if (target === null) throw new AppError('common.errNotFound');
  assertGradable(target);
  assertScore(target, input.score, 'score');
  const t = now();
  const res = await env.DB.batch([
    gradeStmt(env, rid, input.score, input.rev, actorId, t, target.activity_id),
    // Idempotent recompute of the submission; the stats version moves only if the grade applied.
    examScoresForSubmissionsStmt(env.DB, target.activity_id, [target.submission_id]),
    env.DB.prepare(
      `UPDATE courses SET stats_rev = stats_rev + 1 WHERE id = ? AND EXISTS (SELECT 1 FROM responses WHERE id = ? AND grade_rev = ?)`,
    ).bind(target.course_id, rid, input.rev + 1),
  ]);
  if ((res[0]?.meta.changes ?? 0) !== 1) {
    const cur = await env.DB.prepare(`${TARGET_SQL} WHERE r.id = ?`).bind(rid).first<GradeTarget>();
    if (cur === null) throw new AppError('common.errNotFound');
    assertGradable(cur);
    throw new AppError('common.errConflict', { extra: { current_rev: cur.grade_rev } });
  }
  await auditStmt(env, {
    actorId,
    courseId: target.course_id,
    action: 'exam.grade',
    targetType: 'response',
    targetId: rid,
    details: { activity_id: target.activity_id, item_id: target.item_id, user_id: target.user_id, from: target.score, to: input.score },
    ...meta,
  }).run();
  const fresh = await env.DB.prepare(`${TARGET_SQL} WHERE r.id = ?`).bind(rid).first<GradeTarget>();
  if (fresh === null) throw new AppError('common.errNotFound');
  return { ...gradeJson(fresh), points: fresh.points, submission: await submissionJson(env, fresh.submission_id) };
}

/**
 * POST /activities/{aid}/grades:bulk — one item for the whole class (一次批改全班某題). Every row is checked
 * first (belongs to this item and run, score ≤ points); then all rows apply in one transaction, each under
 * its own grade_rev guard. Rows whose rev no longer matches are reported in `conflicts` and left unchanged.
 */
export async function bulkGrade(
  env: Env,
  activityId: string,
  input: { item_id: string; grades: { response_id: string; score: number | null; rev: number }[] },
  actorId: string,
  meta: RequestMeta,
) {
  const a = await env.DB.prepare(
    `SELECT a.course_id, a.kind, a.status, a.run_no, a.run_no AS current_run, i.type AS item_type, i.points
       FROM activities a JOIN activity_items i ON i.activity_id = a.id AND i.id = ?2 WHERE a.id = ?1 AND a.deleted_at IS NULL`,
  )
    .bind(activityId, input.item_id)
    .first<Pick<GradeTarget, 'course_id' | 'kind' | 'status' | 'run_no' | 'current_run' | 'item_type' | 'points'>>();
  if (a === null) throw new AppError('common.errValidation', { extra: { fields: { item_id: 'exam.validation.itemNotInExam' } } });
  assertGradable(a);
  if (!isManualType(a.item_type)) throw new AppError('exam.errAutoScored');
  const fields: Record<string, string> = {};
  input.grades.forEach((g, i) => {
    if (g.score !== null && g.score > (a.points ?? 0)) fields[`grades.${i}.score`] = 'exam.validation.scoreAbovePoints';
  });
  if (Object.keys(fields).length > 0) throw new AppError('common.errValidation', { extra: { fields, points: a.points } });

  const { results: before } = await env.DB.prepare(
    `${TARGET_SQL} WHERE r.id IN (SELECT value FROM json_each(?1)) AND r.activity_id = ?2 AND r.item_id = ?3 AND r.run_no = ?4`,
  )
    .bind(JSON.stringify(input.grades.map((g) => g.response_id)), activityId, input.item_id, a.run_no)
    .all<GradeTarget>();
  const byId = new Map(before.map((r) => [r.id, r]));
  input.grades.forEach((g, i) => {
    if (!byId.has(g.response_id)) fields[`grades.${i}.response_id`] = 'exam.validation.responseNotInItem';
  });
  if (Object.keys(fields).length > 0) throw new AppError('common.errValidation', { extra: { fields } });

  const t = now();
  const res = await env.DB.batch([
    ...input.grades.map((g) => gradeStmt(env, g.response_id, g.score, g.rev, actorId, t, activityId)),
    examScoresForSubmissionsStmt(env.DB, activityId, [...new Set(before.map((r) => r.submission_id))]),
    bumpStatsRevStmt(env, a.course_id),
  ]);
  const applied = new Set(input.grades.filter((_, i) => (res[i]?.meta.changes ?? 0) === 1).map((g) => g.response_id));
  if (applied.size > 0)
    await auditStmt(env, {
      actorId,
      courseId: a.course_id,
      action: 'exam.grade_bulk',
      targetType: 'activity',
      targetId: activityId,
      details: { item_id: input.item_id, count: applied.size },
      ...meta,
    }).run();
  const { results: after } = await env.DB.prepare(`${TARGET_SQL} WHERE r.id IN (SELECT value FROM json_each(?1))`)
    .bind(JSON.stringify(input.grades.map((g) => g.response_id)))
    .all<GradeTarget>();
  return {
    item_id: input.item_id,
    points: a.points,
    updated: applied.size,
    results: after.filter((r) => applied.has(r.id)).map(gradeJson),
    conflicts: after.filter((r) => !applied.has(r.id)).map((r) => ({ response_id: r.id, current_rev: r.grade_rev })),
  };
}
