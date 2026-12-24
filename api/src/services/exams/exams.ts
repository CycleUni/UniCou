/**
 * Scored exams — the student's side (S-EXAM-01/02; T-EXAM-02). The student's GET of an open exam records
 * that the paper was opened (in_progress, started_at, order_seed) and returns items and options in the
 * student's own stable order. Answers carry option ids, so scoring never depends on that order.
 */
import { and, eq, exists, or, sql } from 'drizzle-orm';
import { activityItems, createDb, itemOptions, submissions } from '../../db';
import type { Env } from '../../env';
import type { LiveAnswer } from '../../durable-objects/live/CourseLive';
import { examOrder, examSettingsOf, orderSeed } from '../../durable-objects/live/policies/exam';
import { AppError } from '../../lib/errors';
import { now } from '../../lib/time';
import { liveStub, unwrap } from '../live/liveClient';
import { loadActivity, readsLive, type FullActivity } from '../activities/activities';
import { myWindowRow, windowStateOf, type MyWindow, type WindowRecord } from './windows';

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

async function d1Submission(env: Env, a: FullActivity, userId: string): Promise<(MySubmission & { assigned: string[] | null }) | null> {
  const [s]: ((SubmissionScoreRow & { assigned_json: string | null }) | undefined)[] = await createDb(env.UNICOU_DB)
    .select({
      assigned_json: submissions.assignedJson,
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
    assigned: s.assigned_json === null ? null : (JSON.parse(s.assigned_json) as string[]),
  };
}

interface MyPaper {
  submission: MySubmission | null;
  /** T-EXAM-13: the student's items (null = every item: no draw groups, or nothing drawn yet). */
  assigned: string[] | null;
  /** T-EXAM-14: the student's window now (null = none to show). */
  window: MyWindow | null;
  /** Whether the student may write now (live and inside their time). */
  open: boolean;
}

const OPEN_STATES = ['class', 'extended', 'makeup'];

/** The student's paper: from the DO while live (optionally recording the start), from D1 once closed. `known`: their window row, when the caller has just read it. */
async function myPaper(
  env: Env,
  a: FullActivity,
  userId: string,
  create: boolean,
  known?: { window: WindowRecord | null },
): Promise<MyPaper> {
  const r = a.row;
  const t = now();
  const row = known ? known.window : r.kind === 'exam' ? await myWindowRow(env, r, userId) : null;
  // During a make-up the DO holds only its students' papers; everybody else's is the D1 base (T-EXAM-14).
  if (readsLive(r, userId)) {
    const res = unwrap(
      await liveStub(env, r.course_id).startExam({
        courseId: r.course_id,
        activityId: r.id,
        actor: { userId, courseRole: 'student', displayName: '' },
        create: create && r.status === 'open',
      }),
    );
    if (!res.gone) {
      const extra = row === null ? null : windowStateOf(r, row, t);
      const open = OPEN_STATES.includes(res.window.state);
      return {
        submission:
          res.submission === null
            ? null
            : {
                submission_id: res.submission.submission_id,
                status: res.submission.status,
                started_at: res.submission.started_at,
                submitted_at: res.submission.submitted_at,
              },
        assigned: res.assigned,
        window: {
          state: res.window.state,
          ends_at: open ? res.window.ends_at : null,
          starts_at: extra?.starts_at ?? null,
          extra_sec: extra?.extra_sec ?? null,
        },
        open,
      };
    }
  }
  if (r.status === 'draft' || r.status === 'ready' || r.status === 'scheduled')
    return { submission: null, assigned: null, window: null, open: false };
  const s = await d1Submission(env, a, userId);
  const window = row !== null || LIVE.includes(r.status) ? windowStateOf(r, row, t) : null;
  if (s === null) return { submission: null, assigned: null, window, open: false };
  const { assigned, ...submission } = s;
  return { submission, assigned, window, open: false };
}

/** The student's paper (S-EXAM-01): `my_submission` and the items drawn for them. */
async function mySubmission(env: Env, a: FullActivity, userId: string, create: boolean): Promise<MySubmission | null> {
  return (await myPaper(env, a, userId, create)).submission;
}

/**
 * GET /activities/{aid} for a student of an exam: `json` (the student serialisation) re-ordered per the
 * student's seed, plus `order_seed` and `my_submission`. Opening an `open` exam starts the paper (inside the student's time).
 *
 * T-EXAM-13: only the items drawn for the student (none before the paper is drawn, or while their time has not come).
 * T-EXAM-14 (SDD §22.32.3, student-side display): the student's own status — a live exam whose time is over for them reads `closed`,
 * `ended_reason: 'time_up'`, `results_pending: true` — and `my_window` / `my_ends_at`.
 */
export async function examStudentView<J extends { status: string; revealed: boolean; items: { id: string; options: unknown[] }[] }>(
  env: Env,
  a: FullActivity,
  json: J,
  userId: string,
  known?: { window: WindowRecord | null },
): Promise<
  J & {
    order_seed: number;
    my_submission: MySubmission | null;
    my_window?: MyWindow;
    my_ends_at?: number | null;
    ended_reason?: string;
    results_pending?: boolean;
  }
> {
  const r = a.row;
  const seed = orderSeed(r.id, r.run_no, userId);
  const settings = examSettingsOf(r.settings_json);
  const paper = await myPaper(env, a, userId, true, known);
  const live = LIVE.includes(r.status);
  const draws = settings.draw_groups.length > 0;
  const pending = paper.window?.state === 'pending';
  let items = json.items;
  if (paper.assigned !== null) {
    const mine = new Set(paper.assigned);
    items = items.filter((i) => mine.has(i.id));
  } else if ((draws && r.status !== 'draft' && r.status !== 'ready') || pending || (live && !paper.open)) items = [];
  // Students never see the pool behind a drawn paper, nor a paper whose time has not come / has gone.
  if (live && !paper.open && paper.assigned === null) items = [];
  const ended = (live && !paper.open) || r.status === 'closed';
  return {
    ...json,
    ...(live && !paper.open ? { status: 'closed', ended_reason: 'time_up' } : {}),
    ...(ended ? { results_pending: live || r.revealed !== 1 } : {}),
    items: examOrder(items, seed, settings),
    order_seed: seed,
    my_submission: paper.submission,
    ...(paper.window !== null ? { my_window: paper.window, my_ends_at: paper.window.ends_at } : {}),
  };
}

/**
 * T-EXAM-13 (SDD §22.32.2, answering and leak prevention): a picture or explanation file used only by draw-group items reaches a student only
 * when one of those items was drawn for them. Files used by any other item (or none) follow the usual course rule.
 */
export async function fileDrawnFor(env: Env, fileId: string, userId: string): Promise<boolean> {
  const db = createDb(env.UNICOU_DB);
  const i = activityItems;
  const refs = await db
    .select({ item_id: i.id, activity_id: i.activityId, draw_group: i.drawGroup })
    .from(i)
    .where(
      or(
        eq(i.mediaFileId, fileId),
        eq(i.explanationFileId, fileId),
        exists(
          db
            .select({ x: sql`1` })
            .from(itemOptions)
            .where(and(eq(itemOptions.itemId, i.id), eq(itemOptions.mediaFileId, fileId))),
        ),
      ),
    );
  if (refs.length === 0 || refs.some((r) => r.draw_group === null)) return true;
  for (const aid of new Set(refs.map((r) => r.activity_id))) {
    // Only "this activity is gone" is skipped; a database or live-store failure must surface, not read as "no access".
    const a = await loadActivity(env, aid).catch((e: unknown) => {
      if (e instanceof AppError && e.code === 'common.errNotFound') return null;
      throw e;
    });
    if (a === null) continue;
    const mine = await myAssigned(env, a, userId);
    if (mine === null || refs.some((r) => r.activity_id === aid && mine.includes(r.item_id))) return true;
  }
  return false;
}

/** The student's drawn items of this run (null = every item), for my-response and reviews. */
export async function myAssigned(env: Env, a: FullActivity, userId: string): Promise<string[] | null> {
  if (a.row.kind !== 'exam' || examSettingsOf(a.row.settings_json).draw_groups.length === 0) return null;
  return (await myPaper(env, a, userId, false)).assigned ?? [];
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
