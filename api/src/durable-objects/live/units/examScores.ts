/**
 * Exam submission scores (M5-B06; SDD §8.3 submissions, §11.1 submission states). One statement recomputes
 * auto / manual / total score and the submitted ↔ graded status from responses.score:
 *  - auto_score   = Σ score set automatically (graded_at NULL): single / multi items (T-EXAM-03/04) and keyed
 *                   text items (T-EXAM-07), all computed by the DO at accept time or by a key-change regrade;
 *                   Plus the points of a free-points item (SDD §22.58) the paper left blank;
 *  - manual_score = Σ score given by hand (graded_at set, T-EXAM-05), NULL while none is;
 *  - total_score  = auto + manual;
 *  - status       = graded when no answered text / image item is still without a score, else submitted.
 * `in_progress` submissions (opened, never handed in) are left alone. Used by the flush verify batch (only
 * if the verify applied) and by grading (only while the activity is `closed`).
 */
import { itemType } from '../../../db/itemType';
import { and, eq, exists, isNull, ne, sql, type SQL } from 'drizzle-orm';
import { activities, activityItems, raw, responses, submissions, type Database } from '../../../db';
import { inList, jsonColumnRows, jsonValue } from '../../../lib/sql';

const sum = (where: SQL) =>
  sql`(SELECT SUM(${responses.score}) FROM ${responses} JOIN ${activityItems} ON ${activityItems.id} = ${responses.itemId} WHERE ${responses.submissionId} = ${submissions.id} AND ${where})`;

/** Full points for the whole item (SDD §22.58) for a paper that left the item blank: an answered one carries the points on its response. */
const blankCredit = sql`(SELECT SUM(fc.points) FROM activity_items fc
  WHERE fc.activity_id = ${submissions.activityId} AND fc.full_credit_run = ${submissions.runNo}
    AND (fc.draw_group IS NULL OR EXISTS (SELECT 1 FROM ${jsonColumnRows(submissions.assignedJson, 'd')} WHERE ${jsonValue('d')} = fc.id))
    AND NOT EXISTS (SELECT 1 FROM responses fr WHERE fr.submission_id = ${submissions.id} AND fr.item_id = fc.id))`;

function setScores() {
  const auto = sql`COALESCE(${sum(sql`${responses.gradedAt} IS NULL`)}, 0) + COALESCE(${blankCredit}, 0)`;
  const manual = sum(sql`${responses.gradedAt} IS NOT NULL`);
  return {
    autoScore: sql`ROUND((${auto})::numeric, 2)`,
    manualScore: sql`ROUND((${manual})::numeric, 2)`,
    totalScore: sql`ROUND((${auto} + COALESCE(${manual}, 0))::numeric, 2)`,
    status: sql`CASE WHEN EXISTS (SELECT 1 FROM ${responses} JOIN ${activityItems} ON ${activityItems.id} = ${responses.itemId}
                                WHERE ${responses.submissionId} = ${submissions.id} AND ${itemType} IN ('text', 'image') AND ${responses.score} IS NULL)
                     THEN 'submitted' ELSE 'graded' END`,
  };
}

/** Verify batch: every handed-in submission of the run, only if the verify statement just closed it. */
export function examScores(db: Database, f: { activityId: string; runNo: number; verifiedAt: number }) {
  return db
    .update(submissions)
    .set(setScores())
    .where(
      and(
        eq(submissions.activityId, f.activityId),
        eq(submissions.runNo, f.runNo),
        ne(submissions.status, 'in_progress'),
        exists(
          db
            .select({ one: sql`1` })
            .from(activities)
            .where(
              and(
                eq(activities.id, f.activityId),
                eq(activities.runNo, f.runNo),
                eq(activities.status, 'closed'),
                eq(activities.flushedAt, f.verifiedAt),
              ),
            ),
        ),
      ),
    );
}

/** Make-up verify batch (SDD §22.32.3): the make-up students' handed-in submissions only, if the verify just applied. */
export function examScoresForKeys(db: Database, f: { activityId: string; runNo: number; verifiedAt: number; keys: readonly string[] }) {
  return db
    .update(submissions)
    .set(setScores())
    .where(
      and(
        eq(submissions.activityId, f.activityId),
        eq(submissions.runNo, f.runNo),
        ne(submissions.status, 'in_progress'),
        inList(submissions.respondentKey, f.keys),
        exists(
          db
            .select({ one: sql`1` })
            .from(activities)
            .where(
              and(
                eq(activities.id, f.activityId),
                eq(activities.runNo, f.runNo),
                eq(activities.status, 'closed'),
                eq(activities.flushedAt, f.verifiedAt),
              ),
            ),
        ),
      ),
    );
}

/**
 * Grading: the given submissions, only while the activity is still `closed`. TWO statements, both for the batch that wrote the scores
 * and after them: `[lock, update]`.
 * The update adds up `responses` as they were when it started. If it had to wait for another grader's lock itself, it would go on with
 * the scores from before that grader's commit and leave theirs out of the total; so the papers are locked first, in a statement of
 * its own. By id, as every grading write takes its rows (activities → responses → submissions → courses, SDD §22.58.2): no deadlock.
 */
export function examScoresForSubmissions(db: Database, activityId: string, submissionIds: readonly string[]) {
  const lock = raw(
    sql`SELECT COUNT(*) FROM (SELECT id FROM submissions WHERE ${inList(sql.raw('id'), submissionIds)} ORDER BY id FOR NO KEY UPDATE) l`,
  );
  const update = db
    .update(submissions)
    .set(setScores())
    .where(
      and(
        inList(submissions.id, submissionIds),
        eq(submissions.activityId, activityId),
        ne(submissions.status, 'in_progress'),
        exists(
          db
            .select({ one: sql`1` })
            .from(activities)
            .where(and(eq(activities.id, activityId), eq(activities.status, 'closed'), isNull(activities.deletedAt))),
        ),
      ),
    );
  return [lock, update] as const;
}
