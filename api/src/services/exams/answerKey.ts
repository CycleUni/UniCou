/**
 * T-EXAM-07 (SDD §22.31): change the key of an exam text item outside the editor — after it was played
 * (closed, or ready again after a reset) — and rescore the current run. Only automatic scores move: a
 * response graded by hand (graded_at set) keeps its score. Refused while the exam is open or settling (the
 * DO holds the key of the running paper; it is rebuilt from D1 at every open / re-open).
 * One D1 batch: key + rev (guarded) → rescored responses → submission totals → stats_rev → audit.
 */
import { and, eq, exists, inArray, isNull, sql } from 'drizzle-orm';
import { activities, activityItems, createDb, responses, runBatch, writtenRows, type Statement } from '../../db';
import type { Env } from '../../env';
import { normalizeTextKey, scoreTextAnswerJson } from '../../durable-objects/live/policies/exam';
import { examScoresForSubmissions } from '../../durable-objects/live/units/examScores';
import { AppError } from '../../lib/errors';
import { jsonCol, jsonRows } from '../../lib/sql';
import { now } from '../../lib/time';
import { auditInsert, type RequestMeta } from '../admin/audit';
import { getActivityRow, isSettling, loadActivity, toActivityJson } from '../activities/activities';
import { bumpStatsRev } from '../roster/members';
import { notifyContent } from '../live/liveClient';
import { staffGradingTarget, studentScoreTargets } from './liveExams';

/** Statuses whose key can change here: no DO holds the paper (draft / ready / scheduled re-read D1 at open). */
const KEY_EDITABLE = ['draft', 'ready', 'scheduled', 'closed'] as const;

export async function setTextKey(
  env: Env,
  activityId: string,
  itemId: string,
  input: { correct_text: string | null; rev: number },
  actorId: string,
  meta: RequestMeta,
) {
  const a = await loadActivity(env, activityId);
  const r = a.row;
  if (r.kind !== 'exam') throw new AppError('exam.errNotExam');
  if (r.makeup_base_json != null) throw new AppError('exam.errMakeupOpen');
  if (isSettling(r.status)) throw new AppError('live.errSettling');
  if (!(KEY_EDITABLE as readonly string[]).includes(r.status)) throw new AppError('exam.errKeyWhileOpen');
  const item = a.items.find((i) => i.id === itemId);
  if (item === undefined) throw new AppError('common.errNotFound');
  if (item.type !== 'text' || item.require_image === 1)
    throw new AppError('common.errValidation', { extra: { fields: { correct_text: 'exam.validation.keyTextOnly' } } });
  const key = normalizeTextKey(input.correct_text);

  const db = createDb(env.UNICOU_DB);
  const t = now();
  // Current run only: earlier runs are frozen (grading them is refused with exam.errStaleRun).
  const rows =
    r.status === 'closed'
      ? await db
          .select({ id: responses.id, answer_json: responses.answerJson, submission_id: responses.submissionId })
          .from(responses)
          .where(and(eq(responses.activityId, activityId), eq(responses.itemId, itemId), eq(responses.runNo, r.run_no)))
      : [];
  // A free-points item (SDD §22.58) keeps its full points; only the right / wrong marks follow the new key.
  const scoring = {
    type: item.type,
    points: item.points,
    require_image: false,
    correct_text: key,
    full_credit: item.full_credit_run === r.run_no,
  };
  const rescored = rows.map((x) => {
    const s = scoreTextAnswerJson(scoring, x.answer_json);
    return { id: x.id, sc: s.score, ok: s.isCorrect };
  });
  const applied = exists(
    db
      .select({ one: sql`1` })
      .from(activities)
      .where(and(eq(activities.id, activityId), eq(activities.rev, input.rev + 1), eq(activities.updatedAt, t))),
  );
  const stmts: [Statement, ...Statement[]] = [
    db
      .update(activities)
      .set({ rev: sql`${activities.rev} + 1`, updatedAt: t })
      .where(
        and(eq(activities.id, activityId), eq(activities.rev, input.rev), eq(activities.status, r.status), isNull(activities.deletedAt)),
      ),
    db
      .update(activityItems)
      .set({ correctText: key })
      .where(and(eq(activityItems.id, itemId), applied)),
  ];
  if (rescored.length > 0) {
    const json = JSON.stringify(rescored);
    const pick = (col: string) =>
      sql`(SELECT ${jsonCol('j', col)} FROM ${jsonRows(json, 'j', ['id'])} WHERE ${jsonCol('j', 'id')} = ${responses.id})`;
    // Hand-graded responses (graded_at set) are left alone, also when graded between the read and this batch.
    stmts.push(
      db
        .update(responses)
        .set({ score: pick('sc'), isCorrect: pick('ok'), gradeRev: sql`${responses.gradeRev} + 1` })
        .where(
          and(
            inArray(
              responses.id,
              rescored.map((x) => x.id),
            ),
            isNull(responses.gradedAt),
            applied,
          ),
        ),
      examScoresForSubmissions(db, activityId, [...new Set(rows.map((x) => x.submission_id))]),
    );
  }
  if (r.status === 'closed') stmts.push(bumpStatsRev(db, r.course_id));
  const res = await runBatch(db, stmts);
  if (writtenRows(res[0]) === 0) {
    const cur = await getActivityRow(env, activityId);
    if (cur === null) throw new AppError('common.errNotFound');
    if (cur.status !== r.status) throw new AppError(isSettling(cur.status) ? 'live.errSettling' : 'exam.errKeyWhileOpen');
    throw new AppError('common.errConflict', { extra: { current_rev: cur.rev } });
  }
  const regraded = rescored.length > 0 ? writtenRows(res[2]) : 0;
  await auditInsert(db, {
    actorId,
    courseId: r.course_id,
    action: 'exam.key_update',
    targetType: 'activity',
    targetId: activityId,
    details: { item_id: itemId, from: item.correct_text, to: key, run_no: r.run_no, regraded },
    ...meta,
  });
  // Closed: staff read the rows and statistics again; the students whose automatic scores moved, if they see scores.
  if (r.status === 'closed')
    await notifyContent(env, r.course_id, 'course.changed', [
      ...staffGradingTarget(r.course_id, activityId),
      ...studentScoreTargets(r.course_id, activityId, r.revealed === 1, regraded > 0 ? 'all' : []),
    ]);
  return { activity: toActivityJson(await loadActivity(env, activityId), 'staff'), regraded, kept_manual: rescored.length - regraded };
}
