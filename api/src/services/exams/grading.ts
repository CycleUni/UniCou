/**
 * Manual grading (T-EXAM-05; SDD §9.2 PATCH /responses/{rid}/grade, POST /activities/{aid}/grades:bulk).
 * Only on a settled (`closed`) exam, only text / image items, score ≤ the item's points. Each grade is
 * guarded by `responses.grade_rev` (optimistic lock) and never touches `responses.rev`, which belongs to
 * the DO flush/verify. The submission's scores and status are recomputed and `stats_rev` bumped in the
 * same batch (SDD §12.2), as is the audit row; every change is audited (§11.1 graded → graded: regrade (audit)).
 */
import { itemType } from '../../db/itemType';
import { and, eq, exists, isNull, sql, type SQL } from 'drizzle-orm';
import { activities, activityItems, courses, createDb, raw, responses, submissions, users, type Database, runBatch } from '../../db';
import { read, type Read } from '../../db/read';
import type { Env } from '../../env';
import { isKeyedText, isManualType, scoreTextAnswerJson } from '../../durable-objects/live/policies/exam';
import { examScoresForSubmissions } from '../../durable-objects/live/units/examScores';
import { lockExam, versionStmt } from './versions';
import { AppError } from '../../lib/errors';
import { inList, jsonCol, jsonRows } from '../../lib/sql';
import { now } from '../../lib/time';
import type { RequestMeta } from '../admin/audit';
import { isSettling } from '../activities/activities';
import { accessStmt, visibleAccess, type CourseAccess } from '../courses/membership';
import { auditWhen } from '../courses/oneWrite';
import { bumpStatsRev } from '../roster/members';
import { notifyContent } from '../live/liveClient';
import { gradeRowTargets, staffGradingTarget, studentScoreTargets } from './liveExams';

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
  /** T-EXAM-14: set while a restricted make-up reopen runs. */
  makeup?: string | null;
  current_run: number;
  item_type: string;
  points: number | null;
  /** T-EXAM-07: the answer and the item's key, to restore the automatic score when a manual grade is cleared. */
  answer_json: string;
  correct_text: string | null;
  require_image: boolean;
  /** SDD §22.58: the run in which the item is free-points. */
  full_credit_run: number | null;
  /** Students see their scores (only then are they told their score changed, SDD 9.4.5). */
  revealed: boolean;
}

/** A response with its activity (not deleted) and item, in the GradeTarget shape. */
function targets(db: Database, where: SQL | undefined) {
  return db
    .select({
      id: responses.id,
      activity_id: responses.activityId,
      item_id: responses.itemId,
      run_no: responses.runNo,
      submission_id: responses.submissionId,
      user_id: responses.userId,
      score: responses.score,
      graded_by: responses.gradedBy,
      graded_at: responses.gradedAt,
      grade_rev: responses.gradeRev,
      course_id: activities.courseId,
      kind: activities.kind,
      status: activities.status,
      makeup: activities.makeupBaseJson,
      current_run: activities.runNo,
      item_type: itemType,
      points: activityItems.points,
      answer_json: responses.answerJson,
      correct_text: activityItems.correctText,
      require_image: activityItems.requireImage,
      full_credit_run: activityItems.fullCreditRun,
      revealed: activities.revealed,
    })
    .from(responses)
    .innerJoin(activities, and(eq(activities.id, responses.activityId), isNull(activities.deletedAt)))
    .innerJoin(activityItems, eq(activityItems.id, responses.itemId))
    .where(where);
}

async function targetOf(db: Database, rid: string): Promise<GradeTarget | undefined> {
  const [row] = await targets(db, eq(responses.id, rid));
  return row;
}

/** The response to grade and the caller's place in its course, which `requireCourseRole` asks for next; rides the sign-in check (routes/exams.ts). */
export function gradeTargetRead(
  db: Database,
  rid: string,
  userId: string,
): Read<{ target: GradeTarget | undefined; access: CourseAccess | null }> {
  const course = sql`(SELECT a.course_id FROM responses r JOIN activities a ON a.id = r.activity_id WHERE r.id = ${rid})`;
  return read([targets(db, eq(responses.id, rid)), accessStmt(db, 'courses', course, userId)], ([[target], [member]]) => ({
    target,
    access: visibleAccess(member, userId),
  }));
}

/** GET /responses/{rid}/grade: whose answer it is and its grade, without the answer. */
export async function readGrade(env: Env, t: GradeTarget) {
  const [more] = await createDb(env.UNICOU_DB)
    .select({
      display_name: users.displayName,
      activity_title: activities.title,
      item_no: sql<number>`(SELECT COUNT(*) FROM activity_items i WHERE i.activity_id = ${t.activity_id}
        AND (i.sort, i.id) <= (${activityItems.sort}, ${activityItems.id}))`,
    })
    .from(activityItems)
    .innerJoin(activities, eq(activities.id, activityItems.activityId))
    .innerJoin(users, eq(users.id, t.user_id))
    .where(eq(activityItems.id, t.item_id))
    .limit(1);
  if (more === undefined) throw new AppError('common.errNotFound');
  return { ...gradeJson(t), rev: t.grade_rev, course_id: t.course_id, points: t.points, graded_by_hand: t.graded_at !== null, ...more };
}

/** `activities.id = aid AND status = 'closed' AND deleted_at IS NULL` as an EXISTS guard. */
const closedActivity = (db: Database, activityId: string) =>
  exists(
    db
      .select({ one: sql`1` })
      .from(activities)
      .where(and(eq(activities.id, activityId), eq(activities.status, 'closed'), isNull(activities.deletedAt))),
  );

/** Grading needs a settled exam (409 live.errSettling otherwise, SDD §9.2) — and the current run. */
function assertGradable(t: Pick<GradeTarget, 'kind' | 'status' | 'run_no' | 'current_run' | 'makeup'>): void {
  if (t.kind !== 'exam') throw new AppError('exam.errNotExam');
  // Q1 (SDD §22.32.3): no grading while a make-up runs (its students' rows are in the DO).
  if (t.makeup != null) throw new AppError('exam.errMakeupOpen');
  if (t.status !== 'closed') throw new AppError(isSettling(t.status) || t.status === 'open' ? 'live.errSettling' : 'live.errNotClosed');
  if (t.run_no !== t.current_run) throw new AppError('exam.errStaleRun');
}

function assertScore(t: Pick<GradeTarget, 'item_type' | 'points'>, score: number | null, field: string): void {
  if (!isManualType(t.item_type)) throw new AppError('exam.errAutoScored');
  if (score !== null && score > (t.points ?? 0))
    throw new AppError('common.errValidation', { extra: { fields: { [field]: 'exam.validation.scoreAbovePoints' }, points: t.points } });
}

/**
 * What a grade writes. A manual score marks the response graded by hand (graded_at set), and on a keyed text
 * item (T-EXAM-07) also sets is_correct to "full points". Clearing (null) a keyed text item restores its
 * automatic score and mark; clearing any other item leaves it ungraded, unless the item is free-points (SDD §22.58),
 * which restores its full points.
 */
export function gradeValues(
  t: Pick<GradeTarget, 'item_type' | 'points' | 'answer_json' | 'correct_text' | 'require_image' | 'run_no' | 'full_credit_run'>,
  score: number | null,
): { score: number | null; manual: boolean; isCorrect?: boolean | null } {
  const full = t.full_credit_run === t.run_no;
  const item = { type: t.item_type, points: t.points, require_image: t.require_image, correct_text: t.correct_text, full_credit: full };
  if (!isKeyedText(item)) return score === null && full ? { score: t.points, manual: false } : { score, manual: score !== null };
  if (score !== null) return { score, manual: true, isCorrect: t.points !== null && score >= t.points };
  const auto = scoreTextAnswerJson(item, t.answer_json);
  return { score: auto.score, manual: false, isCorrect: auto.isCorrect === null ? null : auto.isCorrect === 1 };
}

/**
 * The grades of one activity's responses, each only where its `grade_rev` is still the expected one: ONE UPDATE however many
 * there are. All of one item, so either every one sets `is_correct` or none does. Returns the ids written.
 */
function gradeUpdate(
  db: Database,
  grades: readonly { id: string; rev: number; v: ReturnType<typeof gradeValues> }[],
  actorId: string,
  t: number,
  activityId: string,
) {
  const rows = grades.map(({ id, rev, v }) => ({
    id,
    rev,
    score: v.score,
    by: v.manual ? actorId : null,
    at: v.manual ? t : null,
    ok: v.isCorrect ?? null,
  }));
  const c = (key: string) => jsonCol('g', key);
  const sent = jsonRows(JSON.stringify(rows), 'g', [
    'id:text',
    'rev:bigint',
    'score:double precision',
    'by:text',
    'at:bigint',
    'ok:bigint',
  ]);
  return (
    db
      .update(responses)
      .set({
        score: c('score'),
        gradedBy: c('by'),
        gradedAt: c('at'),
        ...(grades.some((g) => g.v.isCorrect !== undefined) ? { isCorrect: c('ok') } : {}),
        gradeRev: sql`${responses.gradeRev} + 1`,
      })
      // Locked by id first, as a correction takes the whole run (corrections.ts): in any other order the two could wait for each other.
      .from(sql`(SELECT g.* FROM ${sent} JOIN responses gl ON gl.id = ${c('id')} ORDER BY gl.id FOR NO KEY UPDATE OF gl) AS g`)
      .where(and(eq(responses.id, c('id')), eq(responses.gradeRev, c('rev')), closedActivity(db, activityId)))
      .returning({
        id: responses.id,
        score: responses.score,
        graded_by: responses.gradedBy,
        graded_at: responses.gradedAt,
        grade_rev: responses.gradeRev,
      })
  );
}

/**
 * Of these responses, the ones this very transaction graded, for its audit row. `grade_rev` cannot tell: after a lost race it is
 * just as high, written by the other grader.
 */
const gradedHere = (ids: readonly string[]) =>
  sql`FROM ${responses} WHERE ${inList(responses.id, ids)} AND ${responses}.xmin = pg_current_xact_id()::xid`;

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

const paperCols = {
  submission_id: submissions.id,
  status: submissions.status,
  auto_score: submissions.autoScore,
  manual_score: submissions.manualScore,
  total_score: submissions.totalScore,
};

/** PATCH /responses/{rid}/grade. */
export async function gradeResponse(
  env: Env,
  target: GradeTarget,
  input: { score: number | null; rev: number },
  actorId: string,
  meta: RequestMeta,
) {
  const db = createDb(env.UNICOU_DB);
  const rid = target.id;
  assertGradable(target);
  assertScore(target, input.score, 'score');
  const t = now();
  const [lockPaper, scorePaper] = examScoresForSubmissions(db, target.activity_id, [target.submission_id]);
  const [, [written], , [scored]] = await runBatch(db, [
    lockExam(target.activity_id),
    gradeUpdate(db, [{ id: rid, rev: input.rev, v: gradeValues(target, input.score) }], actorId, t, target.activity_id),
    // Idempotent recompute of the submission; the stats version moves only if the grade applied.
    lockPaper,
    scorePaper.returning(paperCols),
    versionStmt({ activityId: target.activity_id, reason: 'corrected', actorId, at: t, submissionIds: [target.submission_id] }),
    db
      .update(courses)
      .set({ statsRev: sql`${courses.statsRev} + 1` })
      .where(
        and(
          eq(courses.id, target.course_id),
          exists(
            db
              .select({ one: sql`1` })
              .from(responses)
              .where(and(eq(responses.id, rid), eq(responses.gradeRev, input.rev + 1))),
          ),
        ),
      ),
    raw(
      auditWhen(
        {
          actorId,
          courseId: target.course_id,
          action: 'exam.grade',
          targetType: 'response',
          targetId: rid,
          details: {
            activity_id: target.activity_id,
            item_id: target.item_id,
            user_id: target.user_id,
            from: target.score,
            to: input.score,
          },
          ...meta,
        },
        sql`EXISTS (SELECT 1 ${gradedHere([rid])})`,
      ),
    ),
  ]);
  if (written === undefined) {
    const cur = await targetOf(db, rid);
    if (!cur) throw new AppError('common.errNotFound');
    assertGradable(cur);
    throw new AppError('common.errConflict', { extra: { current_rev: cur.grade_rev } });
  }
  const fresh = { ...target, ...written };
  // Only a paper still in progress is left as it was.
  const submission =
    scored ?? (await db.select(paperCols).from(submissions).where(eq(submissions.id, target.submission_id)).limit(1))[0] ?? null;
  // Co-graders see the grade at once (staff only); the student only when the exam shows them scores, and then as a hint.
  await notifyContent(env, fresh.course_id, 'grade.changed', [
    ...gradeRowTargets(fresh.course_id, fresh.activity_id, [{ ...fresh, total_score: submission?.total_score ?? null }], actorId),
    ...studentScoreTargets(fresh.course_id, fresh.activity_id, fresh.revealed, [fresh.user_id]),
  ]);
  return { ...gradeJson(fresh), points: fresh.points, submission };
}

/**
 * POST /activities/{aid}/grades:bulk — one item for the whole class at once. Every row is checked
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
  const db = createDb(env.UNICOU_DB);
  const ids = input.grades.map((g) => g.response_id);
  const item = db
    .select({
      course_id: activities.courseId,
      kind: activities.kind,
      status: activities.status,
      makeup: activities.makeupBaseJson,
      run_no: activities.runNo,
      // Same column twice: alias it, or the two result columns collapse into one (D1 raw()).
      current_run: sql<number>`${activities.runNo}`.as('current_run'),
      item_type: itemType,
      points: activityItems.points,
      revealed: activities.revealed,
    })
    .from(activities)
    .innerJoin(activityItems, and(eq(activityItems.activityId, activities.id), eq(activityItems.id, input.item_id)))
    .where(and(eq(activities.id, activityId), isNull(activities.deletedAt)))
    .limit(1);
  const [[a], before] = await runBatch(db, [
    item,
    targets(
      db,
      and(
        inList(responses.id, ids),
        eq(responses.activityId, activityId),
        eq(responses.itemId, input.item_id),
        eq(responses.runNo, activities.runNo),
      ),
    ),
  ]);
  if (!a) throw new AppError('common.errValidation', { extra: { fields: { item_id: 'exam.validation.itemNotInExam' } } });
  assertGradable(a);
  if (!isManualType(a.item_type)) throw new AppError('exam.errAutoScored');
  const fields: Record<string, string> = {};
  input.grades.forEach((g, i) => {
    if (g.score !== null && g.score > (a.points ?? 0)) fields[`grades.${i}.score`] = 'exam.validation.scoreAbovePoints';
  });
  if (Object.keys(fields).length > 0) throw new AppError('common.errValidation', { extra: { fields, points: a.points } });

  const byId = new Map(before.map((r) => [r.id, r]));
  input.grades.forEach((g, i) => {
    if (!byId.has(g.response_id)) fields[`grades.${i}.response_id`] = 'exam.validation.responseNotInItem';
  });
  if (Object.keys(fields).length > 0) throw new AppError('common.errValidation', { extra: { fields } });

  const t = now();
  const grades = input.grades.map((g) => {
    const row = byId.get(g.response_id);
    if (row === undefined) throw new AppError('common.errNotFound');
    return { id: g.response_id, rev: g.rev, v: gradeValues(row, g.score) };
  });
  const paperIds = [...new Set(before.map((r) => r.submission_id))];
  const [, written] = await runBatch(db, [
    lockExam(activityId),
    gradeUpdate(db, grades, actorId, t, activityId),
    ...examScoresForSubmissions(db, activityId, paperIds),
    versionStmt({ activityId, reason: 'corrected', actorId, at: t, submissionIds: paperIds }),
    bumpStatsRev(db, a.course_id),
    raw(
      auditWhen(
        { actorId, courseId: a.course_id, action: 'exam.grade_bulk', targetType: 'activity', targetId: activityId, ...meta },
        sql`EXISTS (SELECT 1 ${gradedHere(ids)})`,
        sql`json_build_object('item_id', ${input.item_id}::text, 'count', (SELECT COUNT(*) ${gradedHere(ids)}))::text`,
      ),
    ),
  ]);
  const applied = new Map(written.map((r) => [r.id, r]));
  const graded = before.flatMap((r) => {
    const grade = applied.get(r.id);
    return grade === undefined ? [] : [{ ...r, ...grade }];
  });
  // Someone else's grades: read as they are now, for their `current_rev`.
  const lost = before.filter((r) => !applied.has(r.id)).map((r) => r.id);
  const conflicts = lost.length === 0 ? [] : await targets(db, inList(responses.id, lost));
  // One hint however many rows: staff read once (the App spreads and throttles it); students only if they see scores.
  if (applied.size > 0)
    await notifyContent(env, a.course_id, 'course.changed', [
      ...staffGradingTarget(a.course_id, activityId),
      ...studentScoreTargets(
        a.course_id,
        activityId,
        a.revealed,
        graded.map((r) => r.user_id),
      ),
    ]);
  return {
    item_id: input.item_id,
    points: a.points,
    updated: applied.size,
    results: graded.map(gradeJson),
    conflicts: conflicts.map((r) => ({ response_id: r.id, current_rev: r.grade_rev })),
  };
}
