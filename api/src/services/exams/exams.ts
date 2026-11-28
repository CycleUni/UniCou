/**
 * Scored exams — the student's side (S-EXAM-01/02; T-EXAM-02). The student's GET of an open exam records
 * that the paper was opened (in_progress, started_at, order_seed) and returns items and options in the
 * student's own stable order. Answers carry option ids, so scoring never depends on that order.
 */
import { and, eq } from 'drizzle-orm';
import { createDb, submissions } from '../../db';
import type { Env } from '../../env';
import type { LiveAnswer } from '../../durable-objects/live/CourseLive';
import { examOrder, examSettingsOf, orderSeed } from '../../durable-objects/live/policies/exam';
import { liveStub, unwrap } from '../live/liveClient';
import type { FullActivity } from '../activities/activities';

const LIVE = ['open', 'closing', 'flushing', 'flush_failed'];

export interface MySubmission {
  submission_id: string;
  status: string;
  started_at: number | null;
  submitted_at: number | null;
  /** Only once the exam is settled and revealed (S-EXAM-02). */
  auto_score?: number | null;
  manual_score?: number | null;
  total_score?: number | null;
}

interface SubmissionScoreRow {
  id: string;
  status: string;
  started_at: number | null;
  submitted_at: number | null;
  auto_score: number | null;
  manual_score: number | null;
  total_score: number | null;
}

async function d1Submission(env: Env, a: FullActivity, userId: string): Promise<MySubmission | null> {
  const [s]: (SubmissionScoreRow | undefined)[] = await createDb(env.UNICOU_DB)
    .select({
      id: submissions.id,
      status: submissions.status,
      started_at: submissions.startedAt,
      submitted_at: submissions.submittedAt,
      auto_score: submissions.autoScore,
      manual_score: submissions.manualScore,
      total_score: submissions.totalScore,
    })
    .from(submissions)
    .where(and(eq(submissions.activityId, a.row.id), eq(submissions.runNo, a.row.run_no), eq(submissions.respondentKey, `u:${userId}`)))
    .limit(1);
  if (!s) return null;
  const showScores = a.row.revealed === 1;
  return {
    submission_id: s.id,
    status: s.status,
    started_at: s.started_at,
    submitted_at: s.submitted_at,
    ...(showScores ? { auto_score: s.auto_score, manual_score: s.manual_score, total_score: s.total_score } : {}),
  };
}

/** The student's paper: from the DO while live (optionally recording the start), from D1 once closed. */
async function mySubmission(env: Env, a: FullActivity, userId: string, create: boolean): Promise<MySubmission | null> {
  const r = a.row;
  if (LIVE.includes(r.status)) {
    const res = unwrap(
      await liveStub(env, r.course_id).startExam({
        courseId: r.course_id,
        activityId: r.id,
        actor: { userId, courseRole: 'student', displayName: '' },
        create: create && r.status === 'open',
      }),
    );
    if (!res.gone)
      return res.submission === null
        ? null
        : {
            submission_id: res.submission.submission_id,
            status: res.submission.status,
            started_at: res.submission.started_at,
            submitted_at: res.submission.submitted_at,
          };
  }
  if (r.status === 'draft' || r.status === 'ready') return null;
  return d1Submission(env, a, userId);
}

/**
 * GET /activities/{aid} for a student of an exam: `json` (the student serialisation) re-ordered per the
 * student's seed, plus `order_seed` and `my_submission`. Opening an `open` exam starts the paper.
 */
export async function examStudentView<J extends { items: { id: string; options: unknown[] }[] }>(
  env: Env,
  a: FullActivity,
  json: J,
  userId: string,
): Promise<J & { order_seed: number; my_submission: MySubmission | null }> {
  const seed = orderSeed(a.row.id, a.row.run_no, userId);
  const settings = examSettingsOf(a.row.settings_json);
  return {
    ...json,
    items: examOrder(json.items, seed, settings),
    order_seed: seed,
    my_submission: await mySubmission(env, a, userId, true),
  };
}

/** GET /my-response additions for an exam (S-EXAM-02): the paper's state and per-answer score lookup. */
export async function examMine(
  env: Env,
  a: FullActivity,
  userId: string,
  _rows: readonly LiveAnswer[],
  _source: string,
): Promise<{ submission: MySubmission | null; scoreOf: (p: LiveAnswer) => number | null }> {
  const submission = await mySubmission(env, a, userId, false);
  // Scores are final only once settled (manual grades live in D1).
  const settled = a.row.status === 'closed';
  return { submission, scoreOf: (p) => (settled ? (p.score ?? null) : null) };
}
