/**
 * T-EXAM-14 individual extensions and make-up periods (SDD §22.32.3). One row per student and run in `exam_windows`; the
 * CourseLive DO holds a copy for the open unit (`syncExamWindows`) and judges every write with `examAccess` (the one
 * judgement, policies/exam.ts). A make-up of a closed exam starts as a restricted reopen (`openMakeup`): from the per-minute
 * cron, or at once when the student opens the paper inside their period. Only students still active in the course count.
 */
import { and, asc, eq, inArray, isNotNull, isNull, lte, gt, or, sql, type SQLWrapper } from 'drizzle-orm';
import { activities, courseMembers, courses, createDb, examWindows, submissions, users, type Database, runBatch } from '../../db';
import { read, readTogether, runRead, type Read } from '../../db/read';
import type { Env } from '../../env';
import {
  examAccess,
  examSettingsOf,
  extraMsOf,
  ownTimeOf,
  type ExamWindowState,
  type PersonalWindow,
} from '../../durable-objects/live/policies/exam';
import type { ExamTimeFor, ExamWindowEvent } from '../../durable-objects/live/CourseLive';
import type { ExamWindowRow } from '../../durable-objects/live/store';
import { AppError } from '../../lib/errors';
import { uuidv7 } from '../../lib/ids';
import { log } from '../../lib/log';
import { POLICY } from '../../lib/policy';
import { now } from '../../lib/time';
import type { ExamWindowInput, ExamWindowsBulkInput } from '../../schemas/examWindows';
import { auditInsert, type RequestMeta } from '../admin/audit';
import { liveStub, unwrap } from '../live/liveClient';
import { enqueueDeliveries } from '../notify/push';
import { parseNotifyPrefs } from '../accounts/users';
import { activeStudentCount } from '../roster/members';
import { activityRowRead, found, isLive, loadActivity, makeupUsers, type ActivityRow } from '../activities/activities';
import { configOf } from '../activities/live';
import { writeCounted, writeTogether } from '../../lib/writeTogether';
import { withStudentTitles } from '../activities/titles';

export interface WindowRecord {
  id: string;
  activity_id: string;
  run_no: number;
  user_id: string;
  extra_sec: number | null;
  multiplier_pct: number | null;
  makeup_starts_at: number | null;
  makeup_ends_at: number | null;
  reason: 'accommodation' | 'leave' | 'other';
  note: string | null;
  created_by: string;
  created_at: number;
  updated_at: number;
  rev: number;
}

const w = examWindows;
const windowCols = {
  id: w.id,
  activity_id: w.activityId,
  run_no: w.runNo,
  user_id: w.userId,
  extra_sec: w.extraSec,
  multiplier_pct: w.multiplierPct,
  makeup_starts_at: w.makeupStartsAt,
  makeup_ends_at: w.makeupEndsAt,
  reason: w.reason,
  note: w.note,
  created_by: w.createdBy,
  created_at: w.createdAt,
  updated_at: w.updatedAt,
  rev: w.rev,
};

const activeStudent = (courseId: string | typeof activities.courseId) =>
  and(
    eq(courseMembers.courseId, courseId),
    eq(courseMembers.userId, w.userId),
    eq(courseMembers.courseRole, 'student'),
    eq(courseMembers.status, 'active'),
  );

/** The run's windows of students still active in the course (a dropped or removed student's window no longer counts). */
export function activeWindows(db: Database, row: Pick<ActivityRow, 'id' | 'course_id' | 'run_no'>) {
  return db
    .select(windowCols)
    .from(w)
    .innerJoin(courseMembers, activeStudent(row.course_id))
    .where(and(eq(w.activityId, row.id), eq(w.runNo, row.run_no)))
    .orderBy(asc(w.createdAt), asc(w.id));
}

export const toDoRow = (r: WindowRecord): ExamWindowRow => ({
  activity_id: r.activity_id,
  run_no: r.run_no,
  user_id: r.user_id,
  extra_sec: r.extra_sec,
  multiplier_pct: r.multiplier_pct,
  makeup_starts_at: r.makeup_starts_at,
  makeup_ends_at: r.makeup_ends_at,
});

/** The exam's state for `examAccess` as D1 shows it (the DO's own view is authoritative while it is live). */
/** The activity columns the window judgement reads (lists and home select only these). */
export type WindowActivity = Pick<
  ActivityRow,
  'status' | 'ends_at' | 'duration_sec' | 'general_ended_at' | 'makeup_base_json' | 'settings_json'
>;

const isPersonal = (row: Pick<ActivityRow, 'settings_json'>) => examSettingsOf(row.settings_json).timing === 'personal';

/** `startedAt` only matters where the time counts from the start (SDD §22.94). */
function timingOf(row: WindowActivity, t: number, startedAt: number | null) {
  const live = isLive(row.status);
  return {
    own: ownTimeOf(row, startedAt),
    phase: live ? (row.status === 'open' ? 'open' : 'closing') : row.status,
    now: t,
    endsAt: row.ends_at,
    generalEndedAt: row.general_ended_at ?? null,
    makeup: row.makeup_base_json != null,
  };
}

export function personalOf(row: Pick<ActivityRow, 'duration_sec'>, r: WindowRecord | null | undefined): PersonalWindow | null {
  if (r == null) return null;
  return { extra_ms: extraMsOf(r, row.duration_sec), makeup_starts_at: r.makeup_starts_at, makeup_ends_at: r.makeup_ends_at };
}

export interface MyWindow {
  state: ExamWindowState;
  /** The student's deadline (null = no countdown). */
  ends_at: number | null;
  /** Make-up start (pending / makeup). */
  starts_at: number | null;
  /** The extension in seconds, for the "includes an N-minute extension" label (null = none). */
  extra_sec: number | null;
}

/**
 * A student's window state now, from D1 (SDD §22.32.3, student-side display). While an exam whose time counts from the
 * start is live only the DO knows when the student began: `live` is its answer (liveExamTimes); once settled, `startedAt`.
 */
export function windowStateOf(
  row: WindowActivity,
  r: WindowRecord | null,
  t: number,
  live?: ExamTimeFor,
  startedAt: number | null = null,
): MyWindow {
  const personal = personalOf(row, r);
  const extra = personal?.extra_ms == null ? null : Math.round(personal.extra_ms / 1000);
  const starts = r?.makeup_starts_at ?? null;
  if (row.status === 'draft' || row.status === 'ready' || row.status === 'scheduled')
    return { state: starts === null ? 'class' : 'pending', ends_at: null, starts_at: starts, extra_sec: extra };
  if (live !== undefined) return { state: live.state, ends_at: live.ends_at, starts_at: starts, extra_sec: extra };
  const acc = examAccess(timingOf(row, t, startedAt), personal);
  // A closed exam whose make-up has begun but not been opened yet (the next request or the cron opens it).
  if (!acc.open && row.status === 'closed' && r?.makeup_starts_at != null && r.makeup_ends_at != null)
    if (t >= r.makeup_starts_at && t < r.makeup_ends_at)
      return { state: 'makeup', ends_at: r.makeup_ends_at, starts_at: starts, extra_sec: extra };
  // Null while the time is over only where the class's time counts; a student's own deadline is always told.
  return { state: acc.state, ends_at: acc.open || isPersonal(row) ? acc.ends_at : null, starts_at: starts, extra_sec: extra };
}

/**
 * Whether a window still has time to come (pending window, SDD §22.32.1): a make-up not yet over, or an extension of a live exam not
 * yet run out. Before the exam is played every window is pending.
 */
export function isPending(row: WindowActivity, r: WindowRecord, t: number): boolean {
  if (row.status === 'draft' || row.status === 'ready' || row.status === 'scheduled') return true;
  const grace = POLICY.LIVE_SUBMIT_GRACE_MS;
  if (r.makeup_ends_at !== null && t <= r.makeup_ends_at + grace) return true;
  if (!isLive(row.status) || row.makeup_base_json != null) return false;
  const extra = extraMsOf(r, row.duration_sec);
  if (extra === null) return false;
  const base = row.general_ended_at ?? row.ends_at;
  return base === null || t <= base + extra + grace;
}

/** What the DO says about one student's time on the `personal` exams among [rows] that are live. Errors: left out. */
export async function liveExamTimes(
  env: Env,
  rows: readonly Pick<ActivityRow, 'id' | 'course_id' | 'kind' | 'status' | 'settings_json'>[],
  userId: string,
): Promise<Map<string, ExamTimeFor>> {
  const byCourse = new Map<string, string[]>();
  for (const r of rows)
    if (r.kind === 'exam' && isLive(r.status) && isPersonal(r)) byCourse.set(r.course_id, [...(byCourse.get(r.course_id) ?? []), r.id]);
  const out = new Map<string, ExamTimeFor>();
  await Promise.all(
    [...byCourse].map(async ([courseId, activityIds]) => {
      try {
        const times = unwrap(await liveStub(env, courseId).examTimesFor({ courseId, userId, activityIds }));
        for (const [id, x] of Object.entries(times)) out.set(id, x);
      } catch (e) {
        log('warn', { msg: 'live.exam_times_failed', course_id: courseId, err: String(e) });
      }
    }),
  );
  return out;
}

/**
 * The papers of a live `personal` exam (SDD §22.94; null = not such an exam): `running` are the students whose own deadline
 * is still ahead, `extensionOver` says whether a student's extension has nothing left to give.
 */
async function ownTimes(env: Env, row: ActivityRow, t: number) {
  if (!isLive(row.status) || !isPersonal(row)) return null;
  const s = unwrap(await liveStub(env, row.course_id).examMonitorState({ courseId: row.course_id, activityId: row.id }));
  if (s.gone) return null;
  const status = new Map(s.papers.map((p) => [p.user_id, p.status]));
  const ends = new Map(s.deadlines.map((d) => [d.user_id, d.ends_at]));
  const ahead = (end: number) => t <= end + POLICY.LIVE_SUBMIT_GRACE_MS;
  return {
    running: s.deadlines.flatMap((d) =>
      d.ends_at !== null && status.get(d.user_id) === 'in_progress' && ahead(d.ends_at) ? [{ ...d, ends_at: d.ends_at }] : [],
    ),
    extensionOver: (userId: string): boolean => {
      const paper = status.get(userId);
      // Not started: with no class end there is nothing to wait for, as for everybody else who has not.
      if (paper === undefined) return s.unit_ends_at === null && s.general_ended_at === null;
      if (paper !== 'in_progress') return true;
      const end = ends.get(userId) ?? null;
      return end !== null && !ahead(end);
    },
  };
}

/**
 * Of the run's `activeWindows`, the pending ones: who, and the latest end known (null when one is open-ended). `own`: `ownTimes`;
 * null only for an exam that is not live.
 */
export function pendingOf(
  row: ActivityRow,
  windows: readonly WindowRecord[],
  own: Awaited<ReturnType<typeof ownTimes>>,
  t: number,
): { user_ids: string[]; latest_end_at: number | null } {
  const makeupAhead = (r: WindowRecord) => r.makeup_ends_at !== null && t <= r.makeup_ends_at + POLICY.LIVE_SUBMIT_GRACE_MS;
  const pending = windows.filter((r) => isPending(row, r, t) && (makeupAhead(r) || own?.extensionOver(r.user_id) !== true));
  const running = own?.running ?? [];
  const ends = pending.map((r) => {
    if (r.makeup_ends_at !== null) return r.makeup_ends_at;
    const extra = extraMsOf(r, row.duration_sec);
    const base = row.general_ended_at ?? row.ends_at;
    return extra === null || base === null ? null : base + extra;
  });
  ends.push(...running.map((d) => d.ends_at));
  return {
    user_ids: [...new Set([...pending, ...running].map((r) => r.user_id))],
    latest_end_at: ends.length === 0 || ends.some((e) => e === null) ? null : Math.max(...(ends as number[])),
  };
}

/** Reveal (and reset without confirm) waits for every pending window and running deadline: 409 `exam.errWindowsPending` with who and until when. */
export async function assertNoPendingWindows(env: Env, row: ActivityRow): Promise<void> {
  if (row.kind !== 'exam') return;
  const t = now();
  const own = await ownTimes(env, row, t);
  const p = pendingOf(row, await activeWindows(createDb(env.UNICOU_DB), row), own, t);
  if (p.user_ids.length > 0)
    throw new AppError('exam.errWindowsPending', { extra: { user_ids: p.user_ids, latest_end_at: p.latest_end_at } });
}

/** What the DO has of the student's paper and time; null = not live there. */
async function liveWindow(env: Env, row: ActivityRow, userId: string): Promise<ExamTimeFor | null> {
  if (!isLive(row.status)) return null;
  const r = unwrap(await liveStub(env, row.course_id).examWindowFor({ courseId: row.course_id, activityId: row.id, userId }));
  return r.gone ? null : r;
}

/** The student's paper status now: the DO while live, [settled] (what Postgres has) otherwise (null = never opened). */
async function paperStatus(env: Env, row: ActivityRow, userId: string, settled: string | null): Promise<string | null> {
  const live = await liveWindow(env, row, userId);
  return live === null ? settled : live.status;
}

const handedIn = (status: string | null) => status === 'submitted' || status === 'graded';

type WindowFields = Omit<ExamWindowInput, 'rev'>;

function fieldError(fields: Record<string, string>): AppError {
  return new AppError('common.errValidation', { extra: { fields } });
}

/** Shape rules that do not depend on the student (SDD §22.32.3 API errors). */
function assertShape(row: ActivityRow, input: WindowFields, existing: WindowRecord | null, t: number): void {
  const extra = input.extra_sec ?? null;
  const mult = input.multiplier_pct ?? null;
  const starts = input.makeup_starts_at ?? null;
  const ends = input.makeup_ends_at ?? null;
  if (extra !== null && mult !== null) throw fieldError({ window: 'exam.validation.windowExtra' });
  if (extra === null && mult === null && starts === null && ends === null) throw fieldError({ window: 'exam.validation.windowEmpty' });
  if (mult !== null && row.duration_sec === null) throw fieldError({ multiplier_pct: 'exam.validation.windowMultiplier' });
  if ((starts === null) !== (ends === null)) throw fieldError({ makeup_ends_at: 'exam.validation.windowRange' });
  if (starts !== null && ends !== null) {
    if (ends <= starts || ends - starts > POLICY.LIVE_DURATION_MAX || ends > t + POLICY.EXAM_MAKEUP_AHEAD_MAX)
      throw fieldError({ makeup_ends_at: 'exam.validation.windowRange' });
    const changed = existing === null || existing.makeup_starts_at !== starts || existing.makeup_ends_at !== ends;
    if (changed && starts < t - POLICY.EXAM_MAKEUP_PAST_SLACK) throw fieldError({ makeup_starts_at: 'exam.validation.windowRange' });
  }
}

/** Shortening or removing only (allowed after a reveal): no more extra time, no make-up outside the old one. */
function onlyShrinks(row: ActivityRow, input: WindowFields, existing: WindowRecord | null): boolean {
  if (existing === null) return false;
  const next = extraMsOf({ extra_sec: input.extra_sec ?? null, multiplier_pct: input.multiplier_pct ?? null }, row.duration_sec);
  const prev = extraMsOf(existing, row.duration_sec);
  if (next !== null && (prev === null || next > prev)) return false;
  const s = input.makeup_starts_at ?? null;
  const e = input.makeup_ends_at ?? null;
  if (s === null || e === null) return true;
  return (
    existing.makeup_starts_at !== null && existing.makeup_ends_at !== null && s >= existing.makeup_starts_at && e <= existing.makeup_ends_at
  );
}

const addsExtension = (row: ActivityRow, input: WindowFields, existing: WindowRecord | null) => {
  const next = extraMsOf({ extra_sec: input.extra_sec ?? null, multiplier_pct: input.multiplier_pct ?? null }, row.duration_sec);
  if (next === null) return false;
  const prev = existing === null ? null : extraMsOf(existing, row.duration_sec);
  return prev === null || next > prev;
};

function assertExam(row: ActivityRow): void {
  if (row.kind !== 'exam') throw new AppError('exam.errNotExam');
}

export const activeStudentIdsStmt = (db: Database, courseId: string, ids: readonly string[]) =>
  db
    .select({ id: courseMembers.userId })
    .from(courseMembers)
    .where(
      and(
        eq(courseMembers.courseId, courseId),
        inArray(courseMembers.userId, [...ids]),
        eq(courseMembers.courseRole, 'student'),
        eq(courseMembers.status, 'active'),
      ),
    );

/** What a change of these students' windows is judged by: who is an active student, their windows and their settled papers. */
async function studentsNow(db: Database, row: ActivityRow, ids: string[]) {
  const [students, ws, papers] = await runBatch(db, [
    activeStudentIdsStmt(db, row.course_id, ids),
    windowsStmt(db, row, ids),
    db
      .select({ user_id: submissions.userId, status: submissions.status })
      .from(submissions)
      .where(
        and(
          eq(submissions.activityId, row.id),
          eq(submissions.runNo, row.run_no),
          inArray(
            submissions.respondentKey,
            ids.map((id) => `u:${id}`),
          ),
        ),
      ),
  ]);
  return {
    active: new Set(students.map((r) => r.id)),
    windows: new Map(ws.map((r) => [r.user_id, r])),
    papers: new Map<string, string>(papers.map((p) => [p.user_id, p.status])),
  };
}

/** Rules that depend on the student and the run (SDD §22.32.3, special cases). */
async function assertAllowed(
  env: Env,
  row: ActivityRow,
  userId: string,
  input: WindowFields,
  existing: WindowRecord | null,
  settled: string | null,
  t: number,
) {
  const shrink = onlyShrinks(row, input, existing);
  if (row.first_revealed_at != null && !shrink) throw new AppError('exam.errEverRevealed', { extra: { user_id: userId } });
  if (!shrink && row.allow_revise !== 1 && handedIn(await paperStatus(env, row, userId, settled)))
    throw new AppError('exam.errAlreadySubmitted', { extra: { user_id: userId } });
  if (row.status === 'closed' && addsExtension(row, input, existing))
    throw new AppError('exam.errWindowExpired', { extra: { user_id: userId } });
  // A `personal` exam is never cut short by the idle cap, so its class end may be further away than that (SDD §22.94).
  if (isLive(row.status) && row.makeup_base_json == null && !isPersonal(row)) {
    const extra = extraMsOf({ extra_sec: input.extra_sec ?? null, multiplier_pct: input.multiplier_pct ?? null }, row.duration_sec);
    const base = row.general_ended_at ?? row.ends_at;
    if (extra !== null && base !== null && base + extra > t + POLICY.LIVE_IDLE_CLOSE) throw new AppError('live.errExtendBeyondCap');
  }
}

function windowValues(input: WindowFields) {
  return {
    extraSec: input.extra_sec ?? null,
    multiplierPct: input.multiplier_pct ?? null,
    makeupStartsAt: input.makeup_starts_at ?? null,
    makeupEndsAt: input.makeup_ends_at ?? null,
    reason: input.reason,
    note: input.note ?? null,
  };
}

/** The window as the API returns it (staff only: the reason and note never reach students). */
export function windowJson(row: ActivityRow, r: WindowRecord, t: number, own?: ExamTimeFor, startedAt: number | null = null) {
  const st = windowStateOf(row, r, t, own, startedAt);
  return {
    user_id: r.user_id,
    run_no: r.run_no,
    extra_sec: r.extra_sec,
    multiplier_pct: r.multiplier_pct,
    makeup_starts_at: r.makeup_starts_at,
    makeup_ends_at: r.makeup_ends_at,
    reason: r.reason,
    note: r.note,
    rev: r.rev,
    created_by: r.created_by,
    created_at: r.created_at,
    updated_at: r.updated_at,
    state: st.state,
    my_ends_at: st.ends_at,
    pending: isPending(row, r, t),
  };
}

const windowsStmt = (db: Database, row: ActivityRow, userIds: string[]) =>
  db
    .select(windowCols)
    .from(w)
    .where(and(eq(w.activityId, row.id), eq(w.runNo, row.run_no), inArray(w.userId, userIds)));

function auditDetails(userId: string, input: WindowFields | null, op: 'put' | 'delete') {
  // The note is never audited (SDD §22.32.3).
  return input === null
    ? { op, user_id: userId }
    : {
        op,
        user_id: userId,
        extra_sec: input.extra_sec ?? null,
        multiplier_pct: input.multiplier_pct ?? null,
        makeup_starts_at: input.makeup_starts_at ?? null,
        makeup_ends_at: input.makeup_ends_at ?? null,
        reason: input.reason,
      };
}

// ── API ─────────────────────────────────────────────────
const windowListStmt = (db: Database, activityId: string) =>
  db
    .select({
      ...windowCols,
      display_name: users.displayName,
      seat_no: courseMembers.seatNo,
      student_no: courseMembers.studentNo,
      member_status: courseMembers.status,
      course_role: courseMembers.courseRole,
      paper: submissions.status,
      started_at: submissions.startedAt,
    })
    .from(w)
    .innerJoin(activities, and(eq(activities.id, w.activityId), eq(activities.runNo, w.runNo)))
    .innerJoin(users, eq(users.id, w.userId))
    .leftJoin(courseMembers, and(eq(courseMembers.courseId, activities.courseId), eq(courseMembers.userId, w.userId)))
    .leftJoin(
      submissions,
      and(
        eq(submissions.activityId, w.activityId),
        eq(submissions.runNo, w.runNo),
        eq(submissions.respondentKey, sql`'u:' || ${w.userId}`),
      ),
    )
    .where(eq(w.activityId, activityId))
    .orderBy(asc(courseMembers.seatNo), asc(w.createdAt));

/** The exam and the windows of its current run; rides the sign-in check. */
export const windowListRead = (db: Database, activityId: string) =>
  readTogether({ row: activityRowRead(db, activityId), windows: read([windowListStmt(db, activityId)], ([rows]) => rows) });

/** GET /activities/{aid}/windows (staff). */
export async function listWindows(env: Env, own: ReturnType<ReturnType<typeof windowListRead>['of']>) {
  const row = found(own.row);
  assertExam(row);
  const t = now();
  const rows = own.windows;
  const personal = isPersonal(row);
  const papers = await Promise.all(
    rows.map(async (r) => {
      try {
        const live = await liveWindow(env, row, r.user_id);
        return live === null ? { status: r.paper } : { status: live.status, own: personal ? live : undefined };
      } catch {
        return { status: null };
      }
    }),
  );
  const results = rows.map((r, i) => {
    const active = r.member_status === 'active' && r.course_role === 'student';
    const base = windowJson(row, r, t, papers[i]?.own, r.started_at);
    return {
      ...base,
      display_name: r.display_name,
      seat_no: r.seat_no,
      student_no: r.student_no,
      active,
      pending: active && base.pending,
      submission_status: papers[i]?.status ?? null,
    };
  });
  return {
    activity_id: row.id,
    run_no: row.run_no,
    status: row.status,
    general_ended_at: row.general_ended_at ?? null,
    makeup_open: row.makeup_base_json != null,
    first_revealed_at: row.first_revealed_at ?? null,
    pending_count: results.filter((r) => r.pending).length,
    active_count: results.filter(
      (r) => r.active && (r.state === 'extended' || r.state === 'makeup' || r.state === 'class') && isLive(row.status),
    ).length,
    results,
  };
}

const savedRead = (db: Database, row: ActivityRow, userIds: string[]) =>
  readTogether({ row: activityRowRead(db, row.id), windows: read([windowsStmt(db, row, userIds)], ([rows]) => rows) });

/** PUT /activities/{aid}/windows/{uid} (staff): create or change one student's window. */
export async function putWindow(env: Env, row: ActivityRow, userId: string, input: ExamWindowInput, actorId: string, meta: RequestMeta) {
  assertExam(row);
  const db = createDb(env.UNICOU_DB);
  const t = now();
  const student = await studentsNow(db, row, [userId]);
  if (!student.active.has(userId)) throw new AppError('exam.errNotStudent');
  const existing = student.windows.get(userId) ?? null;
  if (existing !== null && input.rev !== undefined && input.rev !== existing.rev)
    throw new AppError('common.errConflict', { extra: { current_rev: existing.rev } });
  assertShape(row, input, existing, t);
  await assertAllowed(env, row, userId, input, existing, student.papers.get(userId) ?? null, t);
  const v = windowValues(input);
  const log_ = auditInsert(db, {
    actorId,
    courseId: row.course_id,
    action: 'exam.window',
    targetType: 'activity',
    targetId: row.id,
    details: auditDetails(userId, input, 'put'),
    ...meta,
  });
  const write =
    existing === null
      ? db
          .insert(w)
          .values({
            id: uuidv7(),
            activityId: row.id,
            runNo: row.run_no,
            userId,
            ...v,
            createdBy: actorId,
            createdAt: t,
            updatedAt: t,
            rev: 1,
          })
          .onConflictDoNothing()
          .returning({ id: w.id })
      : db
          .update(w)
          .set({ ...v, updatedAt: t, rev: existing.rev + 1 })
          .where(and(eq(w.id, existing.id), eq(w.rev, existing.rev)))
          .returning({ id: w.id });
  if ((await writeCounted(db, write, [log_])) === 0) {
    const [cur] = await windowsStmt(db, row, [userId]);
    throw new AppError('common.errConflict', { extra: { current_rev: cur?.rev ?? 0 } });
  }
  await afterChange(env, row, [userId]);
  // Read again: a make-up that began just now has changed the activity.
  const fresh = await runRead(db, savedRead(db, row, [userId]));
  const [saved] = fresh.windows;
  if (saved === undefined) throw new AppError('common.errInternal');
  const at = fresh.row ?? row;
  return windowJson(at, saved, now(), (await liveExamTimes(env, [at], userId)).get(at.id));
}

/** DELETE /activities/{aid}/windows/{uid} (staff): a running window ends at once. */
export async function deleteWindow(env: Env, row: ActivityRow, userId: string, actorId: string, meta: RequestMeta): Promise<void> {
  assertExam(row);
  const db = createDb(env.UNICOU_DB);
  const [existing] = await windowsStmt(db, row, [userId]);
  if (existing === undefined) throw new AppError('common.errNotFound');
  await writeTogether(db, [
    db.delete(w).where(eq(w.id, existing.id)),
    auditInsert(db, {
      actorId,
      courseId: row.course_id,
      action: 'exam.window',
      targetType: 'activity',
      targetId: row.id,
      details: auditDetails(userId, null, 'delete'),
      ...meta,
    }),
  ]);
  await afterChange(env, row, [userId]);
}

/** POST /activities/{aid}/windows:bulk (staff): one window for many students, all or none (replaces theirs). */
export async function bulkWindows(env: Env, row: ActivityRow, input: ExamWindowsBulkInput, actorId: string, meta: RequestMeta) {
  assertExam(row);
  const db = createDb(env.UNICOU_DB);
  const t = now();
  const { user_ids, ...fields } = input;
  const { active, windows: existing, papers } = await studentsNow(db, row, user_ids);
  const notStudent = user_ids.find((id) => !active.has(id));
  if (notStudent !== undefined) throw new AppError('exam.errNotStudent', { extra: { user_id: notStudent } });
  for (const uid of user_ids) {
    const ex = existing.get(uid) ?? null;
    assertShape(row, fields, ex, t);
    await assertAllowed(env, row, uid, fields, ex, papers.get(uid) ?? null, t);
  }
  const v = windowValues(fields);
  // One statement for them all (13 values a row, far below Postgres' 65,535).
  const write = db
    .insert(w)
    .values(
      user_ids.map((uid) => ({
        id: uuidv7(),
        activityId: row.id,
        runNo: row.run_no,
        userId: uid,
        ...v,
        createdBy: actorId,
        createdAt: t,
        updatedAt: t,
        rev: 1,
      })),
    )
    .onConflictDoUpdate({
      target: [w.activityId, w.runNo, w.userId],
      set: { ...v, updatedAt: t, rev: sql`${w.rev} + 1` },
    });
  const { op: _op, user_id: _uid, ...details } = auditDetails('', fields, 'put');
  await writeTogether(db, [
    auditInsert(db, {
      actorId,
      courseId: row.course_id,
      action: 'exam.window',
      targetType: 'activity',
      targetId: row.id,
      details: { op: 'bulk', user_ids, ...details },
      ...meta,
    }),
    write,
  ]);
  await afterChange(env, row, user_ids);
  const fresh = await runRead(db, savedRead(db, row, user_ids));
  return { results: fresh.windows.map((r) => windowJson(fresh.row ?? row, r, now())) };
}

/**
 * After a change: the DO gets the run's full set (it re-arms its deadline) and `exam.window` goes to staff and each changed
 * student; a make-up that has begun on a closed exam opens now.
 */
async function afterChange(env: Env, row: ActivityRow, changed: readonly string[]): Promise<void> {
  const db = createDb(env.UNICOU_DB);
  const t = now();
  const ws = await activeWindows(db, row);
  const byUser = new Map(ws.map((r) => [r.user_id, r]));
  const events: ExamWindowEvent[] = changed.map((uid) => {
    const st = windowStateOf(row, byUser.get(uid) ?? null, t);
    return { activity_id: row.id, run_no: row.run_no, user_id: uid, state: st.state, my_ends_at: st.ends_at };
  });
  unwrap(
    await liveStub(env, row.course_id).syncExamWindows({
      courseId: row.course_id,
      activityId: row.id,
      runNo: row.run_no,
      windows: ws.map(toDoRow),
      events,
    }),
  );
  const startedMakeup = changed.some((uid) => {
    const r = byUser.get(uid);
    return r?.makeup_starts_at != null && r.makeup_ends_at != null && r.makeup_starts_at <= t && t < r.makeup_ends_at;
  });
  if (startedMakeup && (row.status === 'closed' || row.makeup_base_json != null)) await startMakeup(env, row.id);
}

// ── make-up start ───────────────────────────────────────
/**
 * Open the make-up of every student whose period runs now (SDD §22.32.3, make-up: limited reopening). Idempotent: the DO adds students to
 * a running make-up, the D1 conditional UPDATE opens a closed run once. Null when nothing is due (or it may not open).
 */
export async function startMakeup(env: Env, aid: string): Promise<{ opened: boolean; added: string[] } | null> {
  const a = await loadActivity(env, aid);
  const r = a.row;
  if (r.kind !== 'exam' || r.first_revealed_at != null) return null;
  const makeupOpen = r.status === 'open' && r.makeup_base_json != null;
  if (r.status !== 'closed' && !makeupOpen) return null;
  const db = createDb(env.UNICOU_DB);
  const [course] = await db
    .select({ archived_at: courses.archivedAt, deleted_at: courses.deletedAt })
    .from(courses)
    .where(eq(courses.id, r.course_id))
    .limit(1);
  if (course === undefined || course.archived_at !== null || course.deleted_at !== null) return null;
  const t = now();
  const ws = await activeWindows(db, r);
  let due = ws.filter((x) => x.makeup_starts_at !== null && x.makeup_ends_at !== null && x.makeup_starts_at <= t && t < x.makeup_ends_at);
  if (r.allow_revise !== 1 && due.length > 0) {
    // A paper handed in (and not revisable) has nothing left to write.
    const done = await db
      .select({ key: submissions.respondentKey })
      .from(submissions)
      .where(
        and(
          eq(submissions.activityId, r.id),
          eq(submissions.runNo, r.run_no),
          inArray(
            submissions.respondentKey,
            due.map((x) => `u:${x.user_id}`),
          ),
          inArray(submissions.status, ['submitted', 'graded']),
        ),
      );
    const doneKeys = new Set(done.map((d) => d.key));
    due = due.filter((x) => !doneKeys.has(`u:${x.user_id}`));
  }
  if (due.length === 0) return null;
  const roster = await activeStudentCount(env, r.course_id);
  const res = unwrap(
    await liveStub(env, r.course_id).openMakeup({
      courseId: r.course_id,
      activityId: r.id,
      runNo: r.run_no,
      config: configOf(a, {}, r.class_session_id ?? '', roster),
      userIds: due.map((x) => x.user_id),
      windows: ws.map(toDoRow),
      generalEndedAt: r.general_ended_at ?? r.closed_at ?? t,
      openedAt: r.opened_at ?? t,
      endsAt: r.ends_at,
    }),
  );
  if (res.added.length > 0)
    await notifyMakeup(
      env,
      r,
      due.filter((x) => res.added.includes(x.user_id)),
    );
  return res;
}

/** Q9: one push to each make-up student as the period starts (their `exam_makeup` preference); never the class. */
async function notifyMakeup(env: Env, r: ActivityRow, due: readonly WindowRecord[]): Promise<void> {
  if (!env.FCM_SERVICE_ACCOUNT || due.length === 0) return;
  try {
    const db = createDb(env.UNICOU_DB);
    const [course] = await db.select({ title: courses.title }).from(courses).where(eq(courses.id, r.course_id)).limit(1);
    const people = await db
      .select({ id: users.id, locale: users.locale, prefs: users.notifyPrefsJson })
      .from(users)
      .where(
        inArray(
          users.id,
          due.map((x) => x.user_id),
        ),
      );
    const starts = new Map(due.map((x) => [x.user_id, x.makeup_starts_at ?? 0]));
    const title = (await withStudentTitles(db, [r]))[0]?.title ?? r.title;
    await enqueueDeliveries(
      env,
      people
        .filter((p) => parseNotifyPrefs(p.prefs).exam_makeup)
        .map((p) => ({
          dedupe_key: `push:makeup:${r.id}:${r.run_no}:${starts.get(p.id) ?? 0}:${p.id}`,
          event: 'makeup' as const,
          user_id: p.id,
          course_id: r.course_id,
          ref_id: r.id,
          locale: p.locale === 'en' ? ('en' as const) : ('zh-TW' as const),
          course_title: course?.title ?? '',
          ref_title: title,
        })),
    );
  } catch (e) {
    log('warn', { msg: 'exam.makeup_push_failed', activity_id: r.id, err: String(e) });
  }
}

/** Per-minute cron (jobs/scheduledActivities.ts): exams with a make-up period that has begun and is not open yet. */
export async function scheduledMakeups(env: Env): Promise<{ due: number; opened: number; failed: number }> {
  const t = now();
  const db = createDb(env.UNICOU_DB);
  const a = activities;
  const rows = await db
    .select({ id: a.id, user_id: w.userId, makeup_base_json: a.makeupBaseJson })
    .from(w)
    .innerJoin(a, and(eq(a.id, w.activityId), eq(a.runNo, w.runNo)))
    .where(
      and(
        isNotNull(w.makeupStartsAt),
        lte(w.makeupStartsAt, t),
        gt(w.makeupEndsAt, t),
        eq(a.kind, 'exam'),
        isNull(a.deletedAt),
        isNull(a.firstRevealedAt),
        or(eq(a.status, 'closed'), and(eq(a.status, 'open'), isNotNull(a.makeupBaseJson))),
      ),
    )
    .limit(POLICY.CRON_BATCH_LIMIT);
  const ids = new Set<string>();
  for (const r of rows) {
    const inside = r.makeup_base_json === null ? [] : ((JSON.parse(r.makeup_base_json) as { user_ids?: string[] }).user_ids ?? []);
    if (!inside.includes(r.user_id)) ids.add(r.id);
  }
  const report = { due: ids.size, opened: 0, failed: 0 };
  for (const id of ids) {
    try {
      const res = await startMakeup(env, id);
      if (res !== null && res.added.length > 0) report.opened++;
    } catch (e) {
      report.failed++;
      log('error', { msg: 'exam.makeup_open_failed', activity_id: id, err: String(e) });
    }
  }
  return report;
}

/** Whether the student's make-up period runs now. */
function makeupDue(r: WindowRecord): boolean {
  const t = now();
  return r.makeup_starts_at !== null && r.makeup_ends_at !== null && r.makeup_starts_at <= t && t < r.makeup_ends_at;
}

/**
 * Whether the student's make-up period runs and still has to be opened for them: the exam is closed, or a make-up runs that
 * they are not in yet. Their read of the paper then calls startMakeup, which may still refuse.
 */
export function makeupToOpen(row: Pick<ActivityRow, 'status' | 'makeup_base_json'>, r: WindowRecord): boolean {
  const inMakeup = makeupUsers(row);
  return (row.status === 'closed' || (inMakeup !== null && !inMakeup.includes(r.user_id))) && makeupDue(r);
}

/** The student's own window of the activity's current run (or null), for the student views. */
export const myWindowRead = (db: Database, activityId: string, userId: string): Read<WindowRecord | null> =>
  read(
    [
      db
        .select(windowCols)
        .from(w)
        .innerJoin(activities, and(eq(activities.id, w.activityId), eq(activities.runNo, w.runNo)))
        .innerJoin(courseMembers, activeStudent(activities.courseId))
        .where(and(eq(w.activityId, activityId), eq(w.userId, userId)))
        .limit(1),
    ],
    ([rows]) => rows[0] ?? null,
  );

/**
 * The student's view of a live or closed exam in lists and on home (SDD §22.32.3, student-side display): `open` while inside their time,
 * otherwise `closed` / `time_up` / results pending, with `my_window` when they have one. Null = shown as stored.
 */
export function studentExamStatus(
  row: WindowActivity & Pick<ActivityRow, 'kind' | 'revealed'>,
  r: WindowRecord | null,
  t: number,
  /** The DO's answer for a live exam whose time counts from the start (liveExamTimes). */
  own?: ExamTimeFor,
): { status: string; ended_reason?: string; results_pending?: boolean; my_window?: MyWindow; my_ends_at?: number | null } | null {
  if (row.kind !== 'exam') return null;
  const live = isLive(row.status);
  if (!live && row.status !== 'closed') return null;
  const st = windowStateOf(row, r, t, own);
  const mine = {
    ...(r === null ? {} : { my_window: st }),
    ...(own !== undefined ? { my_ends_at: own.ends_at } : {}),
  };
  if (live && (st.state === 'class' || st.state === 'extended' || st.state === 'makeup'))
    return { status: row.status, ...mine, my_ends_at: st.ends_at };
  return { status: 'closed', ...(live ? { ended_reason: 'time_up' } : {}), results_pending: live || row.revealed !== 1, ...mine };
}

/** Window rows of one student over several activities (lists and home). */
export async function myWindowRows(
  env: Env,
  rows: readonly Pick<ActivityRow, 'id' | 'run_no'>[],
  userId: string,
): Promise<Map<string, WindowRecord>> {
  if (rows.length === 0) return new Map();
  const db = createDb(env.UNICOU_DB);
  return windowsOfRuns(
    rows,
    await myWindowsSelect(
      db,
      userId,
      rows.map((r) => r.id),
    ),
  );
}

/** One student's windows of any run; `activityIds`: the ids, or a select of them. */
export const myWindowsSelect = (db: Database, userId: string, activityIds: string[] | SQLWrapper) =>
  db
    .select(windowCols)
    .from(w)
    .where(and(eq(w.userId, userId), inArray(w.activityId, activityIds)));

/** The windows that belong to the current run of their activity, by activity. */
export function windowsOfRuns(
  rows: readonly Pick<ActivityRow, 'id' | 'run_no'>[],
  found: readonly WindowRecord[],
): Map<string, WindowRecord> {
  const runs = new Map(rows.map((r) => [r.id, r.run_no]));
  return new Map(found.filter((r) => runs.get(r.activity_id) === r.run_no).map((r) => [r.activity_id, r]));
}
