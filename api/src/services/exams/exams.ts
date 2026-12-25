/**
 * Scored exams — the student's side (S-EXAM-01/02; T-EXAM-02). The student's GET of an open exam records
 * that the paper was opened (in_progress, started_at, order_seed) and returns items and options in the
 * student's own stable order. Answers carry option ids, so scoring never depends on that order.
 */
import { and, eq, exists, sql } from 'drizzle-orm';
import { activities, activityItems, createDb, itemOptions, submissions, type Database } from '../../db';
import { read, runRead, type Read } from '../../db/read';
import type { Env } from '../../env';
import { examOrder, examSettingsOf, orderSeed, type ExamSettings } from '../../durable-objects/live/policies/exam';
import { AppError } from '../../lib/errors';
import { now } from '../../lib/time';
import { liveStub, unwrap } from '../live/liveClient';
import { loadActivity, readsLive, type ActivityRow, type FullActivity } from '../activities/activities';
import { windowStateOf, type MyWindow, type WindowRecord } from './windows';

const LIVE = ['open', 'closing', 'flushing', 'flush_failed'];

export interface MySubmission {
  submission_id: string;
  /** As in the answer to a hand-in: whose answers count when two devices handed in. */
  rev: number;
  status: string;
  started_at: number | null;
  submitted_at: number | null;
  /** Only once the exam is settled and revealed (S-EXAM-02). */
  auto_score?: number | null;
  manual_score?: number | null;
  total_score?: number | null;
}

type SettledPaper = { submission: MySubmission; assigned: string[] | null };

/**
 * The student's paper of the activity's current run as Postgres has it (null: never opened): made with the activity's row, which
 * says what of the scores they may see.
 */
export function settledPaperRead(
  db: Database,
  activityId: string,
  userId: string,
): Read<(r: Pick<ActivityRow, 'revealed' | 'settings_json'>) => SettledPaper | null> {
  return read(
    [
      db
        .select({
          assigned_json: submissions.assignedJson,
          id: submissions.id,
          rev: submissions.rev,
          status: submissions.status,
          started_at: submissions.startedAt,
          submitted_at: submissions.submittedAt,
          auto_score: submissions.autoScore,
          manual_score: submissions.manualScore,
          total_score: submissions.totalScore,
        })
        .from(submissions)
        .innerJoin(activities, and(eq(activities.id, submissions.activityId), eq(activities.runNo, submissions.runNo)))
        .where(and(eq(submissions.activityId, activityId), eq(submissions.respondentKey, `u:${userId}`)))
        .limit(1),
    ],
    ([[s]]) =>
      (r) =>
        s === undefined
          ? null
          : {
              submission: {
                submission_id: s.id,
                rev: s.rev,
                status: s.status,
                started_at: s.started_at,
                submitted_at: s.submitted_at,
                // `exam.review = 'score'`: the total only (SDD §22.94).
                ...(r.revealed === 1
                  ? examSettingsOf(r.settings_json).review === 'score'
                    ? { total_score: s.total_score }
                    : { auto_score: s.auto_score, manual_score: s.manual_score, total_score: s.total_score }
                  : {}),
              },
              assigned: s.assigned_json === null ? null : (JSON.parse(s.assigned_json) as string[]),
            },
  );
}

interface MyPaper {
  submission: MySubmission | null;
  /** T-EXAM-13: the student's items (null = every item: no draw groups, or nothing drawn yet). */
  assigned: string[] | null;
  /** T-EXAM-14: the student's window now (null = none to show). */
  window: MyWindow | null;
  /** Whether the student may write now (live and inside their time). */
  open: boolean;
  /** Live: the exam's length in this run (added time included, their extra not) and `personal` the latest end for this student, as the DO has them. */
  time?: { duration_sec: number | null; latest_end_at: number | null };
  /** Live: for how long the paper just taken from the draft may still get the other device's answers (absent = final). */
  replaceable_ms?: number;
}

/** The student's paper: from the DO while live (optionally recording the start), from D1 once closed. `row`: their window, which only `window` in the answer depends on. */
async function myPaper(env: Env, a: FullActivity, userId: string, create: boolean, row: WindowRecord | null): Promise<MyPaper> {
  const r = a.row;
  const t = now();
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
      return {
        submission:
          res.submission === null
            ? null
            : {
                submission_id: res.submission.submission_id,
                rev: res.submission.rev,
                status: res.submission.status,
                started_at: res.submission.started_at,
                submitted_at: res.submission.submitted_at,
              },
        assigned: res.assigned,
        window: {
          state: res.window.state,
          ends_at: res.window.ends_at,
          starts_at: extra?.starts_at ?? null,
          extra_sec: extra?.extra_sec ?? null,
        },
        open: res.open,
        time: { duration_sec: res.duration_sec, latest_end_at: res.latest_end_at },
        replaceable_ms: res.replaceable_ms,
      };
    }
  }
  if (r.status === 'draft' || r.status === 'ready' || r.status === 'scheduled')
    return { submission: null, assigned: null, window: null, open: false };
  const db = createDb(env.UNICOU_DB);
  const s = (await runRead(db, settledPaperRead(db, r.id, userId)))(r);
  const window = row !== null || LIVE.includes(r.status) ? windowStateOf(r, row, t, undefined, s?.submission.started_at ?? null) : null;
  if (s === null) return { submission: null, assigned: null, window, open: false };
  return { ...s, window, open: false };
}

/** The student's paper as it is: looking never starts it (the entry page, exams/entry.ts). */
export const myPaperUnopened = (env: Env, a: FullActivity, userId: string, window: WindowRecord | null) =>
  myPaper(env, a, userId, false, window);

/** `exam.review = 'score'`: nothing of the questions once the student handed in or their time is over (SDD §22.94). */
export const questionsWithheld = (settings: ExamSettings, paper: Pick<MyPaper, 'submission' | 'open'>): boolean =>
  settings.review === 'score' && !(paper.open && (paper.submission === null || paper.submission.status === 'in_progress'));

/**
 * GET /activities/{aid} for a student of an exam: `json` (the student serialisation) re-ordered per the
 * student's seed, plus `order_seed` and `my_submission`. Opening an `open` exam starts the paper (inside the student's time).
 *
 * T-EXAM-13: only the items drawn for the student (none before the paper is drawn, or while their time has not come).
 * T-EXAM-14 (SDD §22.32.3, student-side display): the student's own status — a live exam whose time is over for them reads `closed`,
 * `ended_reason: 'time_up'`, `results_pending: true` — and `my_window` / `my_ends_at`.
 */
export async function examStudentView<
  J extends { status: string; revealed: boolean; items: { id: string; section?: string; options: unknown[] }[] },
>(
  env: Env,
  a: FullActivity,
  json: J,
  userId: string,
  window: WindowRecord | null,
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
  const paper = await myPaper(env, a, userId, true, window);
  const live = LIVE.includes(r.status);
  const draws = settings.draw_groups.length > 0;
  const pending = paper.window?.state === 'pending';
  let items = json.items;
  if (paper.assigned !== null) {
    const mine = new Set(paper.assigned);
    items = items.filter((i) => mine.has(i.id));
  } else if ((draws && r.status !== 'draft' && r.status !== 'ready') || pending) items = [];
  // Students never see the pool behind a drawn paper, nor a paper whose time has not come. One whose time is over stays, as
  // a drawn one does: what is left of it then is for `exam.review` to say (SDD §22.94).
  // Nor any question of an exam they have no paper of in this run, also once it is closed or revealed (SDD §22.28).
  if (paper.submission === null) items = [];
  if (questionsWithheld(settings, paper)) items = [];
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

/** The items that show the file (as their picture, their explanation or an option's picture): three index lookups, not one scan. */
export const fileItemsStmt = (db: Database, fileId: string) => {
  const i = activityItems;
  const using = db
    .select({ id: i.id })
    .from(i)
    .where(eq(i.mediaFileId, fileId))
    .unionAll(db.select({ id: i.id }).from(i).where(eq(i.explanationFileId, fileId)))
    .unionAll(db.select({ id: itemOptions.itemId }).from(itemOptions).where(eq(itemOptions.mediaFileId, fileId)));
  const asOption = exists(
    db
      .select({ x: sql`1` })
      .from(itemOptions)
      .where(and(eq(itemOptions.itemId, i.id), eq(itemOptions.mediaFileId, fileId))),
  );
  return db
    .select({
      item_id: i.id,
      activity_id: i.activityId,
      draw_group: i.drawGroup,
      picture: sql<boolean>`(${i.mediaFileId} IS NOT DISTINCT FROM ${fileId} OR ${asOption})`,
      kind: activities.kind,
      status: activities.status,
      settings_json: activities.settingsJson,
      deleted_at: activities.deletedAt,
    })
    .from(i)
    .innerJoin(activities, eq(activities.id, i.activityId))
    .where(sql`${i.id} = ANY(ARRAY(${using}))`);
};

/**
 * T-EXAM-13 (SDD §22.32.2, answering and leak prevention): a picture or explanation file used only by draw-group items reaches a student only
 * when one of those items was drawn for them. SDD §22.94: a file of an exam with `review = 'score'` only while the student
 * writes, and an explanation of one that keeps its key never. Files used by any other item (or none) follow the usual
 * course rule. `refs`: the file's items (`fileItemsStmt`).
 */
export async function fileDrawnFor(env: Env, refs: Awaited<ReturnType<typeof fileItemsStmt>>, userId: string): Promise<boolean> {
  const reviewOf = (r: (typeof refs)[number]) => (r.kind === 'exam' ? examSettingsOf(r.settings_json).review : 'full');
  const withheld = (r: (typeof refs)[number]) => reviewOf(r) === 'score' || (reviewOf(r) === 'paper' && !r.picture);
  const anyWithheld = refs.some(withheld);
  if (!anyWithheld && (refs.length === 0 || refs.some((r) => r.draw_group === null))) return true;
  // A copy nobody has been given yet does not hand out what the played exam keeps.
  const given = (r: (typeof refs)[number]) => !['draft', 'ready', 'scheduled'].includes(r.status) && r.deleted_at === null;
  if (anyWithheld && refs.some((r) => r.draw_group === null && !withheld(r) && given(r))) return true;
  // Of a `score` exam only its pictures, and only while it runs.
  const maybe = refs.filter((r) => !withheld(r) || (r.picture && LIVE.includes(r.status)));
  for (const aid of new Set(maybe.filter((r) => !anyWithheld || given(r)).map((r) => r.activity_id))) {
    // Only "this activity is gone" is skipped; a database or live-store failure must surface, not read as "no access".
    const a = await loadActivity(env, aid).catch((e: unknown) => {
      if (e instanceof AppError && e.code === 'common.errNotFound') return null;
      throw e;
    });
    if (a === null) continue;
    const settings = examSettingsOf(a.row.settings_json);
    const paper = a.row.kind === 'exam' ? await myPaper(env, a, userId, false, null) : null;
    if (paper !== null && questionsWithheld(settings, paper)) continue;
    if (paper === null || settings.draw_groups.length === 0) return true;
    if (maybe.some((r) => r.activity_id === aid && (r.draw_group === null || (paper.assigned ?? []).includes(r.item_id)))) return true;
  }
  return false;
}

/** The student's drawn items of this run (null = every item), for my-response and reviews. */
export async function myAssigned(env: Env, a: FullActivity, userId: string): Promise<string[] | null> {
  if (a.row.kind !== 'exam' || examSettingsOf(a.row.settings_json).draw_groups.length === 0) return null;
  return (await myPaper(env, a, userId, false, null)).assigned ?? [];
}
