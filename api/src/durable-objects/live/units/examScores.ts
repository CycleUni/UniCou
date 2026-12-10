/**
 * Exam submission scores (M5-B06; SDD §8.3 submissions, §11.1 交卷子狀態). One statement recomputes
 * auto / manual / total score and the submitted ↔ graded status from responses.score:
 *  - auto_score   = Σ score set automatically (graded_at NULL): single / multi items (T-EXAM-03/04) and keyed
 *                   text items (T-EXAM-07), all computed by the DO at accept time or by a key-change regrade;
 *  - manual_score = Σ score given by hand (graded_at set, T-EXAM-05), NULL while none is;
 *  - total_score  = auto + manual;
 *  - status       = graded when no answered text / image item is still without a score, else submitted.
 * `in_progress` submissions (opened, never handed in) are left alone. Used by the flush verify batch (only
 * if the verify applied) and by grading (only while the activity is `closed`).
 */
import { itemType } from '../../../db/itemType';
import { and, eq, exists, isNull, ne, sql, type SQL } from 'drizzle-orm';
import { activities, activityItems, responses, submissions, type Database } from '../../../db';
import { inList } from '../../../lib/sql';

const sum = (where: SQL) =>
  sql`(SELECT SUM(${responses.score}) FROM ${responses} JOIN ${activityItems} ON ${activityItems.id} = ${responses.itemId} WHERE ${responses.submissionId} = ${submissions.id} AND ${where})`;

function setScores() {
  const auto = sum(sql`${responses.gradedAt} IS NULL`);
  const manual = sum(sql`${responses.gradedAt} IS NOT NULL`);
  return {
    autoScore: sql`ROUND(COALESCE(${auto}, 0), 2)`,
    manualScore: sql`ROUND(${manual}, 2)`,
    totalScore: sql`ROUND(COALESCE(${auto}, 0) + COALESCE(${manual}, 0), 2)`,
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

/** Grading: the given submissions, only while the activity is still `closed`. */
export function examScoresForSubmissions(db: Database, activityId: string, submissionIds: readonly string[]) {
  return db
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
}
