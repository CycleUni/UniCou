/**
 * Exam proctoring (T-EXAM-09 proctoring while answering, S-EXAM-03 leaving-the-screen detection reports; D-07; SDD §22.28) — a per-exam setting,
 * off by default (T-EXAM-11 anti-cheating settings), with a class dashboard for staff (T-EXAM-12; SDD §22.30).
 *
 * The student's App reports when the paper left the screen and when it came back, and which devices opened
 * it (with the device type as families only). Events are stored in D1 (exam_monitor_events) so staff can
 * still read them after the exam closes, and pushed to staff through the course's CourseLive DO. Recorded
 * only: nothing here ever acts on a student.
 *
 * - Only for an exam with proctoring on (409 exam.errMonitorOff) and only while it is `open`
 *   (409 exam.errMonitorClosed); the App drops what it still holds on either. A report for another run (`run_no`) is refused
 *   (409 exam.errStaleRun); one from a student without a paper is answered and stored nowhere (a refusal stops the App).
 *   Just after the end the per-question activity of a refused report is still stored ({@link keepLastActivity}).
 * - The server's receive time is what counts; the client's times are kept for reference only. A leave's
 *   length is the difference of the two client times (clock skew cancels out), clamped to how long the exam
 *   has been open; longer than POLICY.EXAM_MONITOR_SUSPICIOUS_MS (5 s) is suspicious (D-07).
 * - One row per device and moment of leaving (client id `leave:<hash of both>`). An `away` keeps it at once as an open leave
 *   (no return, no length); its `leave` closes it, in either order of arrival, and is exempt from the cap. A second `leave`
 *   for it (two tabs) keeps the longer length.
 * - An open leave also ends when the device opens the paper again, or another device of the student opens it or sends a beat
 *   (`ended_by`, {@link endLeaves}). The device's own report then corrects the length, after another device only to a shorter
 *   one. One that nothing ended counts from the receipt of the `away` to the hand-in or the end of the student's time
 *   ({@link openLeaveRows}); until then it is only "away now".
 * - Beats and gaps: monitorData.ts. Every accepted report moves that row; a report of beats alone writes nothing else.
 * - `after_submit` is honoured only if the paper is handed in, and not for a leave (or a signal's length) that reaches back
 *   before it: then never suspicious and in no total. A client can still hold a signal without a length back and mark it.
 * - Retries are idempotent: every event carries the client's own id (unique per activity, run and student).
 * - A device is recorded once (`device:<device_id>`). A `multi_device` event (suspicious) is added in the same
 *   D1 batch when that insert brought the student's distinct devices to two or more, so two devices opening at
 *   the same moment cannot both miss it.
 * - Signals that are not a leave (migration 0001_init.sql: clipboard, fullscreen_exit, blur and the native App's multi_window /
 *   screenshot / recording, no_fullscreen, picker, print, multi_screen) go to exam_monitor_signals, folded by the App (`count`). A paste or
 *   drop, printing, leaving full screen and the native kinds are suspicious; copy, cut, a paste or drop of the paper's own text, a blurred
 *   window, several screens, time outside full screen and time in UniCou's own picker are recorded only. None is pushed: a push is a Durable
 *   Object write, and staff re-read the whole log on the next push of any student (or their refresh), which shows them.
 * - Per-question activity (`items`) is not an event: itemActivity.ts.
 */
import { and, desc, eq, getTableColumns, isNull, ne, or, sql } from 'drizzle-orm';
import {
  activityItems,
  courseMembers,
  createDb,
  examMonitorBeats,
  examMonitorEvents,
  examMonitorSignals,
  submissions,
  users,
  raw,
  runBatch,
  type Database,
  type Statement,
} from '../../db';
import type { ExamWindowFor } from '../../durable-objects/live/CourseLive';
import type { Env } from '../../env';
import { addedSecOf, examSettingsOf, ownTimeOf } from '../../durable-objects/live/policies/exam';
import { sha256Hex } from '../../lib/crypto';
import { AppError } from '../../lib/errors';
import { uuidv7 } from '../../lib/ids';
import { log } from '../../lib/log';
import { localized, type UiLocale } from '../../lib/localeText';
import { POLICY } from '../../lib/policy';
import { inList } from '../../lib/sql';
import { now } from '../../lib/time';
import type { MonitorEventsBody, MonitorSignalInput } from '../../schemas/monitor';
import { getActivityRow, isLive, makeupUsers, type ActivityRow } from '../activities/activities';
import { liveStub, unwrap } from '../live/liveClient';
import { storeItemActivity, type ItemActivityInput } from './itemActivity';
import { withoutLimitsStmt } from './limits';
import {
  beatRows,
  dataState,
  leaveEnd,
  seenUpsert,
  writableSpans,
  type BeatRow,
  type MonitorDataState,
  type MonitoredRun,
} from './monitorData';
import { activeWindows, isPending, personalOf, windowStateOf, type WindowRecord } from './windows';

type EventRow = typeof examMonitorEvents.$inferInsert;
type EventSelect = typeof examMonitorEvents.$inferSelect;
type SignalRow = typeof examMonitorSignals.$inferInsert;
type SignalKind = SignalRow['kind'];

export interface MonitorStudentRef {
  user_id: string;
  display_name: string;
  seat_no: number | null;
  student_no: string | null;
}

export interface MonitorEventJson extends MonitorStudentRef {
  id: string;
  kind: 'leave' | 'multi_device' | SignalKind;
  /** clipboard: paste / copy / cut / drop; no_fullscreen: unsupported (this browser has none); null otherwise. */
  action: (SignalRow['action'] & string) | null;
  /** A signal: how many the App folded into it; null for a leave or a second device. */
  count: number | null;
  /** A leave that began in UniCou's own picker and outlasted its allowance. */
  picker: boolean;
  received_at: number;
  left_at: number | null;
  returned_at: number | null;
  /** A leave's length, or the total length of a signal's repeats; null = not known. */
  duration_ms: number | null;
  suspicious: boolean;
  /** A leave whose return was never reported: its length runs to the hand-in or the end of the student's time. */
  no_return: boolean;
  /** After the hand-in, while revising: never suspicious, in no total. */
  after_submit: boolean;
  /** A paste or drop of what had been copied on this paper, as the App says. */
  internal: boolean;
  device_count: number | null;
  client: string | null;
}

/** A device type: client (web / ios / android / other) plus OS and browser families (web). */
export interface MonitorDevice {
  client: string | null;
  os: string | null;
  browser: string | null;
}

export type PaperState = 'not_entered' | 'in_progress' | 'submitted';

export interface MonitorStudentJson extends MonitorStudentRef {
  /** not_entered = no paper; in_progress = opened, not handed in; submitted = handed in (SDD §22.30). */
  state: PaperState;
  started_at: number | null;
  submitted_at: number | null;
  /** Their own deadline (null = none, or not started on an exam whose time counts from the start). */
  ends_at: number | null;
  /** Off the paper right now since (server time); only while the exam is open and the paper not handed in. */
  away_since: number | null;
  devices: MonitorDevice[];
  leave_count: number;
  suspicious_count: number;
  away_ms: number;
  device_count: number;
  last_event_at: number | null;
  /** Not (any more) an active student of the course, but has a paper or events in this run. */
  removed: boolean;
  /** Signals stored (0154): clipboard, full screen, blur, native; the suspicious ones are in suspicious_count. */
  signal_count: number;
  /** Whether the record is complete (monitorData.ts); `gap_ms` is the time missing, `last_seen_at` the newest report. */
  data: MonitorDataState;
  gap_ms: number;
  last_seen_at: number | null;
  /** Total length of the blurs / of the time outside full screen, as far as the App said. */
  blur_ms: number;
  no_fullscreen_ms: number;
  fullscreen_unsupported: boolean;
  /** Time in UniCou's own file or camera picker, within its allowance. */
  picker_ms: number;
  after_submit: AfterSubmit;
  /** The page's limits are lifted for them (services/exams/limits.ts); they are recorded like everyone else. */
  no_limits: boolean;
}

/** What was honoured as after the hand-in: in no other total, never suspicious. */
export interface AfterSubmit {
  leave_count: number;
  away_ms: number;
  signal_count: number;
  no_fullscreen_ms: number;
}

export interface MonitorTotals {
  leave_count: number;
  /** Suspicious events: leaves over the threshold, multi-device events and suspicious signals. */
  suspicious_count: number;
  /** Leaves over the threshold only (the suspicious-leaves export column). */
  suspicious_leave_count: number;
  away_ms: number;
  device_count: number;
  /** Leaves (in `leave_count`) that never came back. */
  no_return_count: number;
  /** Signals by kind (and action), repeats included (the other-records export column). */
  signals: { kind: SignalKind; action: string | null; internal: boolean; count: number; duration_ms: number | null }[];
}

/**
 * Paste, drop, printing, leaving full screen and the native App's kinds are suspicious; copy, cut, a paste or drop of the paper's
 * own text, a blurred window, several screens, time outside full screen and time in UniCou's own picker never are.
 */
const NEUTRAL_KINDS: readonly SignalKind[] = ['blur', 'no_fullscreen', 'picker', 'multi_screen'];
export const signalSuspicious = (e: Pick<MonitorSignalInput, 'kind' | 'action' | 'internal'>): boolean =>
  e.kind === 'clipboard' ? (e.action === 'paste' || e.action === 'drop') && e.internal !== true : !NEUTRAL_KINDS.includes(e.kind);

const MAX_LEAVE_MS = 24 * 3_600_000;

/** Whether an exam takes proctoring events now; 409s otherwise. */
export function assertMonitorable(r: ActivityRow): void {
  if (r.kind !== 'exam') throw new AppError('exam.errNotExam');
  if (!examSettingsOf(r.settings_json).monitor) throw new AppError('exam.errMonitorOff');
  if (r.status !== 'open') throw new AppError('exam.errMonitorClosed');
}

/**
 * SDD §22.32.5 #3: events are taken while the student may write (inside their own time), for EXAM_MONITOR_POST_SUBMIT_GRACE
 * after the hand-in (the last leave before it), and while a revisable paper is being revised; otherwise
 * `exam.errMonitorSubmitted` (handed in) or `exam.errMonitorClosed` (their time is over, or the DO no longer holds it).
 * Null for a student without a paper.
 */
async function assertMonitorWindow(env: Env, r: ActivityRow, userId: string) {
  const st = unwrap(await liveStub(env, r.course_id).examWindowFor({ courseId: r.course_id, activityId: r.id, userId }));
  if (st.gone) throw new AppError('exam.errMonitorClosed');
  if (st.status === null) return null;
  const handedIn = st.status === 'submitted' || st.status === 'graded';
  if (!handedIn) {
    if (st.open) return { ...st, handedInAt: null };
    throw new AppError('exam.errMonitorClosed');
  }
  // The newest hand-in: a revision moves it, so the first one noted in exam_monitor_beats comes before it.
  const known = { ...st, handedInAt: st.submitted_at ?? now() };
  if (st.submitted_at !== null && now() - st.submitted_at <= POLICY.EXAM_MONITOR_POST_SUBMIT_GRACE) return known;
  if (st.allow_revise && st.open) return known;
  throw new AppError('exam.errMonitorSubmitted');
}

/** A leave kept from its `away`, whose return has not been reported. */
const stillOpen = and(eq(examMonitorEvents.kind, 'leave'), isNull(examMonitorEvents.durationMs));

/**
 * Ends the student's open leaves that this report shows are over, with the length up to now: those of this device from before
 * `openedAt`, and those of other devices (for a beat only if this device is not away itself). Not one the device's next leave
 * has shown to be over already (its length is not known), nor one from an earlier part of the student's time (`from`).
 */
function endLeaves(
  db: Database,
  x: {
    activityId: string;
    runNo: number;
    userId: string;
    deviceId: string;
    at: number;
    from: number;
    openedAt: number | null;
    others: boolean;
  },
) {
  const e = examMonitorEvents;
  const length = sql`(${x.at}::bigint - ${e.receivedAt})`;
  const mine = eq(e.deviceId, x.deviceId);
  const sameStudent = sql`l.activity_id = ${x.activityId} AND l.run_no = ${x.runNo} AND l.user_id = ${x.userId} AND l.kind = 'leave'`;
  const here = sql`NOT EXISTS (SELECT 1 FROM exam_monitor_events l WHERE ${sameStudent} AND l.device_id = ${x.deviceId} AND l.duration_ms IS NULL)`;
  return db
    .update(e)
    .set({
      returnedAt: sql`${e.leftAt} + ${length}`,
      durationMs: length,
      suspicious: sql`CASE WHEN ${length} > ${POLICY.EXAM_MONITOR_SUSPICIOUS_MS}::bigint THEN 1 ELSE 0 END`,
      receivedAt: x.at,
      endedBy: sql`CASE WHEN ${mine} THEN 'open' ELSE 'device' END`,
    })
    .where(
      and(
        eq(e.activityId, x.activityId),
        eq(e.runNo, x.runNo),
        eq(e.userId, x.userId),
        stillOpen,
        sql`${e.receivedAt} >= ${x.from}::bigint`,
        or(
          x.openedAt === null ? sql`false` : and(mine, sql`${e.leftAt} <= ${x.openedAt}::bigint`),
          x.others ? and(ne(e.deviceId, x.deviceId), x.openedAt === null ? here : undefined) : sql`false`,
        ),
        sql`NOT EXISTS (SELECT 1 FROM exam_monitor_events l WHERE ${sameStudent} AND l.device_id = ${e.deviceId} AND l.left_at > ${e.leftAt})`,
      ),
    )
    .returning();
}

/** Staff see it at once. Stored is what matters: if the push fails they see it on the next read. */
async function pushMonitor(
  env: Env,
  r: ActivityRow,
  who: MonitorStudentRef,
  shown: EventSelect[],
  awayNow: { away: boolean; at: number } | null,
): Promise<void> {
  const of = { activity_id: r.id, run_no: r.run_no };
  const pushes: { type: string; data: unknown }[] = [];
  if (awayNow !== null) pushes.push({ type: 'monitor.away', data: { ...of, ...who, ...awayNow } });
  for (const s of shown) pushes.push({ type: 'monitor.event', data: { ...of, event: toJson(s, who) } });
  try {
    unwrap(
      await liveStub(env, r.course_id).monitorPush({
        courseId: r.course_id,
        pushes,
        ...(awayNow !== null ? { away: { activityId: r.id, runNo: r.run_no, userId: who.user_id, ...awayNow } } : {}),
      }),
    );
  } catch (err) {
    console.warn(JSON.stringify({ level: 'warn', msg: 'exam.monitor_push_failed', activity_id: r.id, err: String(err) }));
  }
}

const studentRefStmt = (db: Database, courseId: string, userId: string) =>
  db
    .select({ display_name: users.displayName, seat_no: courseMembers.seatNo, student_no: courseMembers.studentNo })
    .from(users)
    .leftJoin(courseMembers, and(eq(courseMembers.courseId, courseId), eq(courseMembers.userId, users.id)))
    .where(eq(users.id, userId))
    .limit(1);

const toJson = (r: typeof examMonitorEvents.$inferSelect, who: MonitorStudentRef): MonitorEventJson => ({
  ...who,
  id: r.id,
  kind: r.kind === 'multi_device' ? 'multi_device' : 'leave',
  action: null,
  count: null,
  picker: r.picker === 1,
  received_at: r.receivedAt,
  left_at: r.leftAt,
  returned_at: r.returnedAt,
  duration_ms: r.durationMs,
  suspicious: r.suspicious === 1,
  no_return: false,
  after_submit: r.afterSubmit === 1,
  internal: false,
  device_count: r.deviceCount,
  client: r.client,
});

/** A signal in the feed: its id is the row's identity number, prefixed so it never meets an event's. */
const signalJson = (r: typeof examMonitorSignals.$inferSelect, who: MonitorStudentRef): MonitorEventJson => ({
  ...who,
  id: `s${r.id}`,
  kind: r.kind,
  action: r.action,
  count: r.count,
  picker: false,
  received_at: r.receivedAt,
  left_at: null,
  returned_at: null,
  duration_ms: r.durationMs,
  suspicious: r.suspicious === 1,
  no_return: false,
  after_submit: r.afterSubmit === 1,
  internal: r.internal === 1,
  device_count: null,
  client: r.client,
});

type StudentTime = Extract<ExamWindowFor, { gone: false }>;

/** When this student may write, for the gaps in their data (monitorData.ts). */
const spansFor = (r: ActivityRow, st: StudentTime, t: number) =>
  writableSpans(
    { ...r, ends_at: st.makeup ? r.ends_at : st.unit_ends_at, general_ended_at: st.general_ended_at ?? r.general_ended_at },
    st.personal,
    t,
    examSettingsOf(r.settings_json).timing === 'personal'
      ? { started_at: st.started_at, duration_ms: st.duration_sec === null ? null : st.duration_sec * 1000 }
      : undefined,
  );

const refOf = (
  userId: string,
  me: { display_name: string; seat_no: number | null; student_no: string | null } | undefined,
): MonitorStudentRef => ({
  user_id: userId,
  display_name: me?.display_name ?? '',
  seat_no: me?.seat_no ?? null,
  student_no: me?.student_no ?? null,
});

/** A beat and nothing else, before the hand-in: one statement; only one that did end another device's leave costs more. */
async function recordBeat(env: Env, r: ActivityRow, userId: string, deviceId: string, st: StudentTime, t: number): Promise<void> {
  const db = createDb(env.UNICOU_DB);
  const spans = spansFor(r, st, t);
  const seen = seenUpsert({ activityId: r.id, runNo: r.run_no, userId, at: t, beat: true, handedInAt: null }, spans);
  const ending = {
    activityId: r.id,
    runNo: r.run_no,
    userId,
    deviceId,
    at: t,
    from: spans.findLast((s) => s.from <= t)?.from ?? t,
  };
  const ended = db.$with('ended').as(endLeaves(db, { ...ending, openedAt: null, others: true }));
  const rows = await db.with(db.$with('seen', {}).as(seen), ended).select().from(ended);
  if (rows.length === 0) return;
  const [me] = await studentRefStmt(db, r.course_id, userId);
  await pushMonitor(env, r, refOf(userId, me), rows, { away: false, at: t });
}

/**
 * The beat that came with a draft (services/exams/draft.ts), under the same rules as one of its own. False: it was not taken, for
 * whatever reason; the App then reports it by itself and hears why.
 */
export async function beatWithDraft(
  env: Env,
  activityId: string,
  userId: string,
  deviceId: string,
  st: ExamWindowFor,
  preloaded?: ActivityRow,
): Promise<boolean> {
  if (st.gone || !st.open || st.status !== 'in_progress') return false;
  try {
    const r = preloaded ?? (await getActivityRow(env, activityId));
    if (r?.run_no !== st.run_no) return false;
    assertMonitorable(r);
    await recordBeat(env, r, userId, deviceId, st, now());
    return true;
  } catch (e) {
    if (!(e instanceof AppError)) log('warn', { msg: 'exam.draft_beat_failed', activity_id: activityId, err: String(e) });
    return false;
  }
}

/** Which of the reported questions are on this exam's paper. */
const paperItemsStmt = (db: Database, activityId: string, body: MonitorEventsBody) =>
  db
    .select({ id: activityItems.id })
    .from(activityItems)
    .where(
      and(
        eq(activityItems.activityId, activityId),
        inList(
          activityItems.id,
          body.events.flatMap((e) => (e.kind === 'items' ? e.items.map((i) => i.item_id) : [])),
        ),
      ),
    );

/** Each `items` event carries the device's totals: of several in one report the highest stands. An unknown question is left out. */
function latestActivity(body: MonitorEventsBody, paperItems: readonly { id: string }[]): ItemActivityInput[] | null {
  const onPaper = new Set(paperItems.map((i) => i.id));
  let best: { items: ItemActivityInput[]; ms: number; changes: number } | null = null;
  for (const e of body.events) {
    if (e.kind !== 'items') continue;
    const items = e.items.filter((i) => onPaper.has(i.item_id));
    const ms = items.reduce((n, i) => n + i.ms, 0);
    const changes = items.reduce((n, i) => n + i.changes, 0);
    if (items.length > 0 && (best === null || ms > best.ms || (ms === best.ms && changes > best.changes))) best = { items, ms, changes };
  }
  return best?.items ?? null;
}

/**
 * When the time of a student with a paper of this run ended, by the server's clock; null = no paper, not over, or not known.
 * The course's object knows it: their own last moment, or the close for everybody if that came first. Once it no longer holds
 * the exam, the closed row tells it. Only the early close of a make-up is in no column: there the moment it settled stands in.
 */
async function timeOverAt(env: Env, db: Database, r: ActivityRow, userId: string, t: number): Promise<number | null> {
  const st = unwrap(await liveStub(env, r.course_id).examWindowFor({ courseId: r.course_id, activityId: r.id, userId }));
  if (!st.gone) {
    if (st.run_no !== r.run_no || st.status === null || (st.open && st.closed_at === null)) return null;
    const ends = [st.last_moment, st.closed_at].filter((x) => x !== null);
    return ends.length === 0 ? null : Math.min(...ends);
  }
  if (r.status !== 'closed') return null;
  const [[paper], windows] = await runBatch(db, [
    db
      .select({ started_at: submissions.startedAt })
      .from(submissions)
      .where(and(eq(submissions.activityId, r.id), eq(submissions.runNo, r.run_no), eq(submissions.userId, userId)))
      .limit(1),
    activeWindows(db, r),
  ]);
  if (paper === undefined) return null;
  const personal = personalOf(
    r,
    windows.find((w) => w.user_id === userId),
  );
  return writableSpans(r, personal, t, ownTimeOf(r, paper.started_at)).findLast((s) => s.from <= t)?.to ?? null;
}

/**
 * The per-question activity of a report refused because the student's time is over: the App sends its last totals only then,
 * so for EXAM_MONITOR_POST_SUBMIT_GRACE after that end they are stored. Best effort: the report is refused either way.
 */
async function keepLastActivity(env: Env, r: ActivityRow, userId: string, body: MonitorEventsBody): Promise<void> {
  if (!body.events.some((e) => e.kind === 'items')) return;
  try {
    const db = createDb(env.UNICOU_DB);
    const t = now();
    const end = await timeOverAt(env, db, r, userId, t);
    if (end === null || t - end > POLICY.EXAM_MONITOR_POST_SUBMIT_GRACE) return;
    const items = latestActivity(body, await paperItemsStmt(db, r.id, body));
    if (items === null) return;
    await storeItemActivity(db, { activityId: r.id, runNo: r.run_no, userId, deviceId: body.device_id }, items, t);
  } catch (e) {
    log('warn', { msg: 'exam.last_activity_failed', activity_id: r.id, err: String(e) });
  }
}

/**
 * POST /activities/{aid}/monitor-events (a student of the course). Stores new `leave` / `multi_device` /
 * `device` rows (duplicates ignored; a leave known already is corrected in its row) and signals, then pushes the leaves, second devices and `away` to staff. Returns how
 * many events were newly stored; a beat and a leave still open are not counted, nor is an `items` event, though its totals are stored.
 * Up to POLICY.EXAM_MONITOR_POST_SUBMIT_GRACE after the student's time ended, the `items` of a report are stored although it is
 * refused (409 exam.errMonitorClosed / exam.errMonitorSubmitted); nothing else in it is.
 */
export async function recordMonitorEvents(
  env: Env,
  r: ActivityRow,
  userId: string,
  body: MonitorEventsBody,
): Promise<{ stored: number; suspicious_after_ms: number }> {
  const nothing = { stored: 0, suspicious_after_ms: POLICY.EXAM_MONITOR_SUSPICIOUS_MS };
  if (r.kind === 'exam' && body.run_no !== undefined && body.run_no !== r.run_no) throw new AppError('exam.errStaleRun');
  let st: Awaited<ReturnType<typeof assertMonitorWindow>>;
  try {
    assertMonitorable(r);
    st = await assertMonitorWindow(env, r, userId);
  } catch (e) {
    // The App sends its last totals once the time is over, when the paper is on its way: they are kept, the refusal stands.
    if (e instanceof AppError && (e.code === 'exam.errMonitorClosed' || e.code === 'exam.errMonitorSubmitted'))
      await keepLastActivity(env, r, userId, body);
    throw e;
  }
  if (st === null) return nothing;
  const db = createDb(env.UNICOU_DB);
  const t = now();
  if (st.handedInAt === null && body.events.every((e) => e.kind === 'beat')) {
    await recordBeat(env, r, userId, body.device_id, st, t);
    return nothing;
  }
  const spans = spansFor(r, st, t);
  const beat = body.events.some((e) => e.kind === 'beat');
  const seen = seenUpsert({ activityId: r.id, runNo: r.run_no, userId, at: t, beat, handedInAt: st.handedInAt }, spans);
  const seenCte = db.$with('seen', {}).as(seen);
  const ending = {
    activityId: r.id,
    runNo: r.run_no,
    userId,
    deviceId: body.device_id,
    at: t,
    from: spans.findLast((s) => s.from <= t)?.from ?? t,
  };
  if (body.events.every((e) => e.kind === 'beat')) {
    await db.execute(seen);
    return nothing;
  }
  /** A leave's one row, by device and moment of leaving. */
  const leaveKey = async (at: number) => `leave:${await sha256Hex(`${body.device_id}:${at}`)}`;
  const keys = new Map<number, string>();
  for (const e of body.events) {
    if (e.kind === 'leave') keys.set(e.left_at, await leaveKey(e.left_at));
    if (e.kind === 'away') keys.set(e.at, await leaveKey(e.at));
  }
  /** A leave the release before kept under the App's own id: the retry of one is no second leave. */
  const ownIds = body.events.flatMap((e) => (e.kind === 'leave' ? [`leave:${e.id}`] : []));
  const scope = and(eq(examMonitorEvents.activityId, r.id), eq(examMonitorEvents.runNo, r.run_no), eq(examMonitorEvents.userId, userId));
  const signalScope = and(
    eq(examMonitorSignals.activityId, r.id),
    eq(examMonitorSignals.runNo, r.run_no),
    eq(examMonitorSignals.userId, userId),
  );
  // The per-student cap counts events and signals together.
  const [counted, countedSignals, known, [me], [noted], leaveRows, paperItems] = await runBatch(db, [
    db
      .select({ n: sql<number>`count(*)` })
      .from(examMonitorEvents)
      .where(scope),
    db
      .select({ n: sql<number>`count(*)` })
      .from(examMonitorSignals)
      .where(signalScope),
    db
      .select({ id: examMonitorEvents.id })
      .from(examMonitorEvents)
      .where(and(scope, eq(examMonitorEvents.clientId, `device:${body.device_id}`)))
      .limit(1),
    studentRefStmt(db, r.course_id, userId),
    db
      .select({ at: examMonitorBeats.handedInAt })
      .from(examMonitorBeats)
      .where(and(eq(examMonitorBeats.activityId, r.id), eq(examMonitorBeats.runNo, r.run_no), eq(examMonitorBeats.userId, userId)))
      .limit(1),
    // The leaves this report is about, and every open one.
    db
      .select({
        client_id: examMonitorEvents.clientId,
        device_id: examMonitorEvents.deviceId,
        left_at: examMonitorEvents.leftAt,
        duration_ms: examMonitorEvents.durationMs,
      })
      .from(examMonitorEvents)
      .where(
        and(
          scope,
          eq(examMonitorEvents.kind, 'leave'),
          or(isNull(examMonitorEvents.durationMs), inList(examMonitorEvents.clientId, [...keys.values(), ...ownIds])),
        ),
      ),
    paperItemsStmt(db, r.id, body),
  ]);
  const room = POLICY.EXAM_MONITOR_MAX_PER_USER - (counted[0]?.n ?? 0) - (countedSignals[0]?.n ?? 0);
  const openFor = r.opened_at === null ? MAX_LEAVE_MS : Math.max(0, t - r.opened_at);
  const base = {
    activityId: r.id,
    runNo: r.run_no,
    userId,
    client: body.client ?? null,
    os: body.os ?? null,
    browser: body.browser ?? null,
    receivedAt: t,
  };
  const handedInAt = noted?.at ?? st.handedInAt;
  /** `after_submit` as claimed, if the paper is handed in and what lasted `ms` until now began after it. */
  const after = (claimed: true | undefined, ms: number) =>
    claimed === true && st.handedInAt !== null && handedInAt !== null && t - ms >= handedInAt;
  const held = new Set(leaveRows.map((x) => x.client_id));
  /** This report's leaves by their key: two of one leave in it are one, the longer. */
  const leaves = new Map<string, EventRow>();
  const leftOpen = new Map<number, string>();
  let openedAt: number | null = null;
  const rows: EventRow[] = [];
  const signals: SignalRow[] = [];
  let deviceRowId: string | null = null;
  let away: { at: number } | null = null;
  let back = false;
  for (const e of body.events) {
    if (e.kind === 'beat' || e.kind === 'items') continue;
    if (e.kind === 'away') {
      away = { at: t };
      back = false;
      leftOpen.set(e.at, keys.get(e.at) ?? '');
      continue;
    }
    if (e.kind === 'leave') {
      back = true;
      away = null;
      const duration = Math.min(e.returned_at - e.left_at, openFor, MAX_LEAVE_MS);
      const key = keys.get(e.left_at) ?? '';
      leftOpen.delete(e.left_at);
      if (held.has(`leave:${e.id}`) || duration <= (leaves.get(key)?.durationMs ?? -1)) continue;
      const late = after(e.after_submit, duration);
      const row: EventRow = {
        ...base,
        id: uuidv7(t),
        kind: 'leave',
        clientId: key,
        deviceId: body.device_id,
        leftAt: e.left_at,
        returnedAt: e.returned_at,
        durationMs: duration,
        suspicious: !late && duration > POLICY.EXAM_MONITOR_SUSPICIOUS_MS ? 1 : 0,
        picker: e.picker === true ? 1 : null,
        afterSubmit: late ? 1 : null,
      };
      leaves.set(key, row);
      continue;
    }
    if (e.kind !== 'open') {
      const length = e.duration_ms === undefined ? null : Math.min(e.duration_ms, openFor);
      const late = after(e.after_submit, length ?? 0);
      signals.push({
        activityId: r.id,
        runNo: r.run_no,
        userId,
        kind: e.kind,
        action: e.action ?? null,
        clientId: e.id,
        deviceId: body.device_id,
        client: base.client,
        at: e.at,
        count: e.count ?? 1,
        suspicious: !late && signalSuspicious(e) ? 1 : 0,
        receivedAt: t,
        durationMs: length,
        internal: e.internal === true ? 1 : null,
        afterSubmit: late ? 1 : null,
      });
      continue;
    }
    openedAt = Math.max(openedAt ?? 0, e.at);
    // open: a device seen for the first time on this paper (once per request).
    if (known.length > 0 || deviceRowId !== null) continue;
    deviceRowId = uuidv7(t);
    rows.push({ ...base, id: deviceRowId, kind: 'device', clientId: `device:${body.device_id}`, deviceId: body.device_id });
  }
  rows.unshift(...leaves.values());
  const activity = latestActivity(body, paperItems);
  // The per-student cap counts the multi-device row too; the device row is kept first when room is short, signals last.
  const roomForRows = Math.max(0, room - (deviceRowId === null ? 0 : 1));
  let used = 0;
  // A leave already held takes no more room: it is stored whatever the cap says.
  const kept = rows.filter((row) => held.has(row.clientId) || used++ < roomForRows);
  used = Math.min(used, roomForRows);
  const keptSignals = signals.slice(0, Math.max(0, roomForRows - used));
  const roomForOpen = roomForRows - used - keptSignals.length;
  let stored: (typeof examMonitorEvents.$inferSelect)[] = [];
  let storedSignals: (typeof examMonitorSignals.$inferSelect)[] = [];
  let ended: (typeof examMonitorEvents.$inferSelect)[] = [];
  const bothAfter = sql`exam_monitor_events.after_submit = 1 AND excluded.after_submit = 1`;
  {
    // Every report starts with the data state: its row, one per student, also makes a transaction wait for the one before it
    // (a second device must see the first).
    const inserts: Statement[] = [];
    /** The next statement, which carries `seen` if it is the first one. */
    const lead = () => (inserts.length === 0 ? db.with(seenCte) : db);
    if (kept.length > 0)
      inserts.push(
        lead()
          .insert(examMonitorEvents)
          .values(kept)
          .onConflictDoUpdate({
            target: [examMonitorEvents.activityId, examMonitorEvents.runNo, examMonitorEvents.userId, examMonitorEvents.clientId],
            set: {
              returnedAt: sql`excluded.returned_at`,
              durationMs: sql`excluded.duration_ms`,
              suspicious: sql`CASE WHEN ${bothAfter} THEN 0 WHEN excluded.duration_ms > ${POLICY.EXAM_MONITOR_SUSPICIOUS_MS}::bigint THEN 1 ELSE 0 END`,
              picker: sql`excluded.picker`,
              receivedAt: sql`excluded.received_at`,
              // What was away before the hand-in, or was once not marked, stays before it.
              afterSubmit: sql`CASE WHEN ${bothAfter} THEN 1 END`,
              endedBy: sql`CASE WHEN exam_monitor_events.ended_by = 'device' THEN 'device' END`,
            },
            setWhere: sql`exam_monitor_events.kind = 'leave' AND CASE
              WHEN exam_monitor_events.duration_ms IS NULL OR exam_monitor_events.ended_by = 'open' THEN true
              WHEN exam_monitor_events.ended_by = 'device' THEN excluded.duration_ms < exam_monitor_events.duration_ms
              ELSE excluded.duration_ms > exam_monitor_events.duration_ms END`,
          })
          .returning(),
      );
    const device = kept.find((row) => row.id === deviceRowId);
    if (device !== undefined) {
      // Same batch (one D1 transaction): only if this request's device row went in and it made 2+ devices.
      const devices = sql`(SELECT count(DISTINCT d.device_id) FROM ${examMonitorEvents} d
        WHERE d.activity_id = ${r.id} AND d.run_no = ${r.run_no} AND d.user_id = ${userId} AND d.kind = 'device')`;
      inserts.push(
        db
          .insert(examMonitorEvents)
          .select(
            sql`SELECT ${uuidv7(t)}, ${r.id}, ${r.run_no}, ${userId}, 'multi_device', ${`multi:${body.device_id}`}, ${body.device_id},
                       ${base.client}, NULL, NULL, NULL, ${devices}, 1, ${t}, ${base.os}, ${base.browser}, NULL, NULL, NULL
                 WHERE ${devices} >= 2
                   AND EXISTS (SELECT 1 FROM ${examMonitorEvents} x WHERE x.id = ${device.id})`,
          )
          .onConflictDoNothing()
          .returning(),
      );
    }
    const nEvents = inserts.length;
    // Back on the paper without a report of the return (the App was killed, or the student goes on elsewhere).
    const others = openedAt !== null || (beat && away === null);
    const over = leaveRows.some(
      (x) =>
        x.duration_ms === null &&
        !leaves.has(x.client_id) &&
        (x.device_id === body.device_id ? openedAt !== null && (x.left_at ?? 0) <= openedAt : others),
    );
    if (st.handedInAt === null && over) {
      if (inserts.length === 0) inserts.push(raw(seen));
      inserts.push(endLeaves(db, { ...ending, openedAt, others }));
    }
    const nEnded = inserts.length;
    if (keptSignals.length > 0) inserts.push(lead().insert(examMonitorSignals).values(keptSignals).onConflictDoNothing().returning());
    const nSignals = inserts.length;
    // An away is kept as an open leave, unless its leave came first (the same row), or the paper is handed in.
    if (st.handedInAt === null)
      for (const [at, key] of [...leftOpen].slice(0, Math.max(0, roomForOpen)))
        inserts.push(
          raw(sql`${inserts.length === 0 ? sql`WITH seen AS (${seen}) ` : sql``}INSERT INTO exam_monitor_events
              (id, activity_id, run_no, user_id, kind, client_id, device_id, client, left_at, suspicious, received_at, os, browser)
            SELECT ${uuidv7(t)}, ${r.id}, ${r.run_no}::bigint, ${userId}, 'leave', ${key}, ${body.device_id}, ${base.client}::text,
                   ${at}::bigint, 0, ${t}::bigint, ${base.os}::text, ${base.browser}::text
            ON CONFLICT DO NOTHING`),
        );
    if (inserts.length === 0) inserts.push(raw(seen));
    if (activity !== null)
      inserts.push(storeItemActivity(db, { activityId: r.id, runNo: r.run_no, userId, deviceId: body.device_id }, activity, t));
    const out = (await runBatch(db, inserts)) as unknown[][];
    stored = out.slice(0, nEvents).flat() as typeof stored;
    ended = out.slice(nEvents, nEnded).flat() as typeof ended;
    storedSignals = out.slice(nEnded, nSignals).flat() as typeof storedSignals;
  }
  if (ended.length > 0 && away === null) back = true;
  const shown = [...stored.filter((s) => s.kind !== 'device'), ...ended];
  const awayNow = away !== null ? { away: true, at: away.at } : back ? { away: false, at: t } : null;
  if (shown.length > 0 || awayNow !== null) await pushMonitor(env, r, refOf(userId, me), shown, awayNow);
  return { stored: stored.length + storedSignals.length, suspicious_after_ms: POLICY.EXAM_MONITOR_SUSPICIOUS_MS };
}

/** A leave honoured as after the hand-in. */
const lateLeave = sql`${examMonitorEvents.kind} = 'leave' AND ${examMonitorEvents.afterSubmit} = 1`;
/** A finished leave from before the hand-in. An open one is added by {@link openLeaveRows}. */
const countedLeave = sql`${examMonitorEvents.kind} = 'leave' AND ${examMonitorEvents.durationMs} IS NOT NULL AND ${examMonitorEvents.afterSubmit} IS NULL`;

const totalsCols = {
  user_id: examMonitorEvents.userId,
  leave_count: sql<number>`sum(CASE WHEN ${countedLeave} THEN 1 ELSE 0 END)`,
  suspicious_count: sql<number>`sum(CASE WHEN ${examMonitorEvents.kind} <> 'device' THEN ${examMonitorEvents.suspicious} ELSE 0 END)`,
  suspicious_leave_count: sql<number>`sum(CASE WHEN ${examMonitorEvents.kind} = 'leave' THEN ${examMonitorEvents.suspicious} ELSE 0 END)`,
  away_ms: sql<number>`coalesce(sum(CASE WHEN ${countedLeave} THEN ${examMonitorEvents.durationMs} END), 0)`,
  late_leave_count: sql<number>`sum(CASE WHEN ${lateLeave} THEN 1 ELSE 0 END)`,
  late_away_ms: sql<number>`coalesce(sum(CASE WHEN ${lateLeave} THEN ${examMonitorEvents.durationMs} END), 0)`,
  device_count: sql<number>`count(DISTINCT CASE WHEN ${examMonitorEvents.kind} = 'device' THEN ${examMonitorEvents.deviceId} END)`,
  last_event_at: sql<
    number | null
  >`max(CASE WHEN ${examMonitorEvents.kind} <> 'device' AND NOT (${stillOpen}) THEN ${examMonitorEvents.receivedAt} END)`,
  last_leave_at: sql<
    number | null
  >`max(CASE WHEN ${examMonitorEvents.kind} = 'leave' AND ${examMonitorEvents.durationMs} IS NOT NULL THEN ${examMonitorEvents.receivedAt} END)`,
  /** Any row, the first opening of a device included. */
  last_row_at: sql<number>`max(${examMonitorEvents.receivedAt})`,
  row_count: sql<number>`count(*)`,
};

/** Per student and signal kind (and action) of one run: rows, suspicious rows, repeats, length, newest receive time. */
function signalsByKind(db: ReturnType<typeof createDb>, activityId: string, runNo: number) {
  return db
    .select({
      user_id: examMonitorSignals.userId,
      kind: examMonitorSignals.kind,
      action: examMonitorSignals.action,
      internal: examMonitorSignals.internal,
      after_submit: examMonitorSignals.afterSubmit,
      rows: sql<number>`count(*)`,
      suspicious: sql<number>`sum(${examMonitorSignals.suspicious})`,
      count: sql<number>`sum(${examMonitorSignals.count})`,
      duration_ms: sql<number | null>`sum(${examMonitorSignals.durationMs})`,
      last_at: sql<number>`max(${examMonitorSignals.receivedAt})`,
    })
    .from(examMonitorSignals)
    .where(and(eq(examMonitorSignals.activityId, activityId), eq(examMonitorSignals.runNo, runNo)))
    .groupBy(
      examMonitorSignals.userId,
      examMonitorSignals.kind,
      examMonitorSignals.action,
      examMonitorSignals.internal,
      examMonitorSignals.afterSubmit,
    );
}

/**
 * `rows`: all of them (the cap); `counted`: signals from before the hand-in, without the note that a browser has no full screen
 * and the time in UniCou's own picker; `late`: the same from after it.
 */
interface SignalTotals {
  rows: number;
  counted: number;
  suspicious: number;
  last_at: number | null;
  kinds: MonitorTotals['signals'];
  late: Pick<AfterSubmit, 'signal_count' | 'no_fullscreen_ms'>;
}

const SIGNAL_ORDER: readonly string[] = [
  'clipboard:paste',
  'clipboard:paste:internal',
  'clipboard:drop',
  'clipboard:drop:internal',
  'clipboard:copy',
  'clipboard:cut',
  'print',
  'fullscreen_exit',
  'blur',
  'no_fullscreen',
  'no_fullscreen:unsupported',
  'picker',
  'multi_screen',
  'multi_window',
  'screenshot',
  'recording',
];
/** The export's name of a signal: kind, action, and `internal` for a paste or drop of the paper's own text. */
export const signalKey = (k: { kind: string; action: string | null; internal: boolean }) =>
  [k.kind, ...(k.action === null ? [] : [k.action]), ...(k.internal ? ['internal'] : [])].join(':');

function signalTotalsOf(rows: Awaited<ReturnType<typeof signalsByKind>>): Map<string, SignalTotals> {
  const out = new Map<string, SignalTotals>();
  for (const r of rows) {
    const t = out.get(r.user_id) ?? {
      rows: 0,
      counted: 0,
      suspicious: 0,
      last_at: null,
      kinds: [],
      late: { signal_count: 0, no_fullscreen_ms: 0 },
    };
    out.set(r.user_id, t);
    t.rows += r.rows;
    t.suspicious += r.suspicious;
    t.last_at = Math.max(t.last_at ?? 0, r.last_at);
    const counts = r.action !== 'unsupported' && r.kind !== 'picker' ? r.rows : 0;
    if (r.after_submit === 1) {
      t.late.signal_count += counts;
      if (r.kind === 'no_fullscreen') t.late.no_fullscreen_ms += r.duration_ms ?? 0;
      continue;
    }
    t.counted += counts;
    t.kinds.push({ kind: r.kind, action: r.action, internal: r.internal === 1, count: r.count, duration_ms: r.duration_ms });
  }
  for (const t of out.values()) t.kinds.sort((a, b) => SIGNAL_ORDER.indexOf(signalKey(a)) - SIGNAL_ORDER.indexOf(signalKey(b)));
  return out;
}

const lengthOf = (g: SignalTotals | undefined, kind: SignalKind): number =>
  (g?.kinds ?? []).reduce((n, k) => n + (k.kind === kind ? (k.duration_ms ?? 0) : 0), 0);

const afterSubmitOf = (t: { late_leave_count: number; late_away_ms: number } | undefined, g: SignalTotals | undefined): AfterSubmit => ({
  leave_count: t?.late_leave_count ?? 0,
  away_ms: t?.late_away_ms ?? 0,
  signal_count: g?.late.signal_count ?? 0,
  no_fullscreen_ms: g?.late.no_fullscreen_ms ?? 0,
});

/**
 * The run's leaves without a return, each with the `newest` moment its device left. One pass over the run's leaves: a
 * look-up per open leave took seconds for a class with many (SDD §22.28).
 */
const openLeaveRows = (db: Database, activityId: string, runNo: number) => {
  const e = examMonitorEvents;
  const l = db
    .select({
      ...getTableColumns(e),
      newest: sql<number>`max(${e.leftAt}) OVER (PARTITION BY ${e.userId}, ${e.deviceId})`.mapWith(Number).as('newest'),
      // The release before kept a leave under the App's own id: it can stand beside the row of its away.
      finished: sql<boolean>`bool_or(${e.durationMs} IS NOT NULL) OVER (PARTITION BY ${e.userId}, ${e.deviceId}, ${e.leftAt})`.as(
        'finished',
      ),
    })
    .from(e)
    .where(and(eq(e.activityId, activityId), eq(e.runNo, runNo), eq(e.kind, 'leave')))
    .as('l');
  const { finished: _finished, ...cols } = l._.selectedFields;
  return db
    .select(cols)
    .from(l)
    .where(and(isNull(l.durationMs), sql`NOT ${l.finished}`));
};

type OpenLeave = EventSelect & { newest: number };

/** What one student's monitoring rows come to: the finished leaves of the totals and the open ones as they stand now. */
interface StudentRecord {
  spans: ReturnType<typeof writableSpans>;
  leaves: { row: EventSelect; no_return: boolean }[];
  data: ReturnType<typeof dataState>;
}

/**
 * Per student: whether the data is complete, and the open leaves that count by now. One without a return ends with the
 * hand-in or the student's time, from the server's receipt of its `away`; one that a later leave shows had ended has no
 * length and is not suspicious. While the paper can still be written on, the last open leave is only "away now".
 */
function recordsOf(
  r: MonitoredRun,
  t: number,
  x: {
    enabled: boolean;
    generalEndedAt: number | null;
    papers: Paper[];
    windows: WindowRecord[];
    beats: BeatRow[];
    open: OpenLeave[];
    lastAt: (userId: string) => number | null;
  },
): Map<string, StudentRecord> {
  const paperOf = new Map(x.papers.map((p) => [p.user_id, p]));
  const windowOf = new Map(x.windows.map((w) => [w.user_id, w]));
  const beatOf = new Map(x.beats.map((b) => [b.userId, b]));
  const openOf = new Map<string, typeof x.open>();
  for (const o of x.open) openOf.set(o.userId, [...(openOf.get(o.userId) ?? []), o]);
  const run = { ...r, general_ended_at: x.generalEndedAt ?? r.general_ended_at };
  return new Map(
    [...new Set([...paperOf.keys(), ...beatOf.keys(), ...openOf.keys()])].map((u) => {
      const p = paperOf.get(u);
      const row = beatOf.get(u);
      const spans = writableSpans(run, personalOf(r, windowOf.get(u)), t, ownTimeOf(r, p?.started_at ?? null));
      // Without the note: a paper handed in while the exam runs has its time; a settled one may be a draft's last save.
      const handedInAt = row?.handedInAt ?? (r.status === 'open' && p !== undefined && p.status !== 'in_progress' ? p.submitted_at : null);
      const leaves = (openOf.get(u) ?? []).flatMap(({ newest, ...e }) => {
        // The same device left again later, so it had come back.
        if (newest > (e.leftAt ?? 0)) return [{ row: e, no_return: false }];
        const end = leaveEnd(spans, e.receivedAt, handedInAt, r, t);
        if (end === null) return [];
        const durationMs = Math.min(end - e.receivedAt, MAX_LEAVE_MS);
        return [{ row: { ...e, durationMs, suspicious: durationMs > POLICY.EXAM_MONITOR_SUSPICIOUS_MS ? 1 : 0 }, no_return: true }];
      });
      const data = x.enabled
        ? dataState({ spans, startedAt: p?.started_at ?? null, handedInAt, row, lastEventAt: x.lastAt(u), now: t })
        : { data: 'unknown' as const, gap_ms: 0, last_seen_at: null };
      return [u, { spans, leaves, data }];
    }),
  );
}

const NO_RECORD: Pick<StudentRecord, 'leaves' | 'data'> = { leaves: [], data: { data: 'ok', gap_ms: 0, last_seen_at: null } };

/** The totals of the finished leaves plus the open ones that count by now. */
function leaveTotals(
  t: { leave_count: number; suspicious_count: number; suspicious_leave_count: number; away_ms: number } | undefined,
  rec: Pick<StudentRecord, 'leaves'>,
) {
  const suspicious = rec.leaves.reduce((n, l) => n + l.row.suspicious, 0);
  return {
    leave_count: (t?.leave_count ?? 0) + rec.leaves.length,
    suspicious_count: (t?.suspicious_count ?? 0) + suspicious,
    suspicious_leave_count: (t?.suspicious_leave_count ?? 0) + suspicious,
    away_ms: (t?.away_ms ?? 0) + rec.leaves.reduce((n, l) => n + (l.row.durationMs ?? 0), 0),
  };
}

/** The device types that opened one run's papers, per student, in the order they first opened it. */
function deviceRows(db: Database, activityId: string, runNo: number) {
  return db
    .select({
      user_id: examMonitorEvents.userId,
      client: examMonitorEvents.client,
      os: examMonitorEvents.os,
      browser: examMonitorEvents.browser,
    })
    .from(examMonitorEvents)
    .where(and(eq(examMonitorEvents.activityId, activityId), eq(examMonitorEvents.runNo, runNo), eq(examMonitorEvents.kind, 'device')))
    .orderBy(examMonitorEvents.receivedAt, examMonitorEvents.id);
}

function devicesByUser(rows: Awaited<ReturnType<typeof deviceRows>>): Map<string, MonitorDevice[]> {
  const out = new Map<string, MonitorDevice[]>();
  for (const r of rows) {
    const list = out.get(r.user_id) ?? [];
    list.push({ client: r.client, os: r.os, browser: r.browser });
    out.set(r.user_id, list);
  }
  return out;
}

/**
 * Device-type labels paired by viewer locale. The stored codes stay as they are; only this display
 * rendering is localized. Client, OS and browser families are product names, spelled the same in
 * Chinese and English (the historical Chinese output), so the paired tables differ only in the
 * unknown-device fallback. An unknown OS or browser family (`other`, or a code this build does not
 * know) is left out rather than shown raw.
 */
const DEVICE_TEXT = {
  'zh-TW': {
    web: 'Web',
    iosApp: 'iOS App',
    androidApp: 'Android App',
    unknown: '—',
    os: {
      windows: 'Windows',
      macos: 'macOS',
      linux: 'Linux',
      chromeos: 'ChromeOS',
      ios: 'iOS',
      android: 'Android',
    } as Record<string, string>,
    browser: {
      chrome: 'Chrome',
      edge: 'Edge',
      firefox: 'Firefox',
      safari: 'Safari',
      opera: 'Opera',
      samsung: 'Samsung Internet',
    } as Record<string, string>,
  },
  en: {
    web: 'Web',
    iosApp: 'iOS App',
    androidApp: 'Android App',
    unknown: 'Unknown device',
    os: {
      windows: 'Windows',
      macos: 'macOS',
      linux: 'Linux',
      chromeos: 'ChromeOS',
      ios: 'iOS',
      android: 'Android',
    } as Record<string, string>,
    browser: {
      chrome: 'Chrome',
      edge: 'Edge',
      firefox: 'Firefox',
      safari: 'Safari',
      opera: 'Opera',
      samsung: 'Samsung Internet',
    } as Record<string, string>,
  },
};

/** "Web · Windows · Chrome", "iOS App", "macOS App" in the viewer's locale (Chinese by default). */
export function deviceLabel(d: MonitorDevice, locale: UiLocale = 'zh-TW'): string {
  const t = localized(locale, DEVICE_TEXT['zh-TW'], DEVICE_TEXT.en);
  if (d.client === 'ios') return t.iosApp;
  if (d.client === 'android') return t.androidApp;
  if (d.client === 'web')
    return [
      t.web,
      ...(d.os !== null && t.os[d.os] ? [t.os[d.os]] : []),
      ...(d.browser !== null && t.browser[d.browser] ? [t.browser[d.browser]] : []),
    ].join(' · ');
  // The desktop apps: no client name of their own in the table, told apart by the system.
  if (d.os === 'macos' || d.os === 'windows') return `${t.os[d.os]} App`;
  return t.unknown;
}

export type MonitorExportRow = MonitorTotals & {
  devices: MonitorDevice[];
  data: MonitorDataState;
  gap_ms: number;
  after_submit: AfterSubmit;
};

/** Per-student totals, device types and data state of one settled, monitored run (exam_scores export). */
export async function monitorTotals(env: Env, run: MonitoredRun, windows: WindowRecord[]): Promise<Map<string, MonitorExportRow>> {
  const db = createDb(env.UNICOU_DB);
  const [rows, signalRows, deviceRead, beats, open, papers] = await runBatch(db, [
    db
      .select(totalsCols)
      .from(examMonitorEvents)
      .where(and(eq(examMonitorEvents.activityId, run.id), eq(examMonitorEvents.runNo, run.run_no)))
      .groupBy(examMonitorEvents.userId),
    signalsByKind(db, run.id, run.run_no),
    deviceRows(db, run.id, run.run_no),
    beatRows(db, run.id, run.run_no),
    openLeaveRows(db, run.id, run.run_no),
    paperRows(db, run),
  ]);
  const devices = devicesByUser(deviceRead);
  const sig = signalTotalsOf(signalRows);
  const byUser = new Map(rows.map((r) => [r.user_id, r]));
  const records = recordsOf(run, now(), {
    enabled: true,
    generalEndedAt: null,
    papers,
    windows,
    beats,
    open,
    lastAt: (u) => Math.max(byUser.get(u)?.last_row_at ?? 0, sig.get(u)?.last_at ?? 0) || null,
  });
  const users = new Set([...rows.map((r) => r.user_id), ...sig.keys(), ...records.keys()]);
  return new Map(
    [...users].map((u) => {
      const r = byUser.get(u);
      const g = sig.get(u);
      const rec = records.get(u) ?? NO_RECORD;
      const leaves = leaveTotals(r, rec);
      return [
        u,
        {
          ...leaves,
          suspicious_count: leaves.suspicious_count + (g?.suspicious ?? 0),
          no_return_count: rec.leaves.filter((l) => l.no_return).length,
          device_count: r?.device_count ?? 0,
          signals: g?.kinds ?? [],
          devices: devices.get(u) ?? [],
          data: rec.data.data,
          gap_ms: rec.data.gap_ms,
          after_submit: afterSubmitOf(r, g),
        },
      ];
    }),
  );
}

interface Paper {
  user_id: string;
  status: string;
  started_at: number | null;
  submitted_at: number | null;
}

interface LivePapers {
  papers: Paper[];
  away: Map<string, number>;
  /** The class period's end as the DO knows it; null = as in the activity's row. */
  general_ended_at: number | null;
}

const paperRows = (db: Database, r: Pick<ActivityRow, 'id' | 'run_no'>) =>
  db
    .select({
      user_id: submissions.userId,
      status: submissions.status,
      started_at: submissions.startedAt,
      submitted_at: submissions.submittedAt,
    })
    .from(submissions)
    .where(and(eq(submissions.activityId, r.id), eq(submissions.runNo, r.run_no)));

/**
 * GET /activities/{aid}/monitor (staff; any status, so the log stays readable after the exam closes):
 * `enabled` (T-EXAM-11), dashboard counts, the current run's feed (newest first, server receive time) and
 * one row per student — every active student of the course plus anyone else with a paper or an event in
 * this run (SDD §22.30).
 */
export async function monitorView(env: Env, r: ActivityRow) {
  if (r.kind !== 'exam') throw new AppError('exam.errNotExam');
  const db = createDb(env.UNICOU_DB);
  const run = and(eq(examMonitorEvents.activityId, r.id), eq(examMonitorEvents.runNo, r.run_no));
  const who = {
    display_name: users.displayName,
    seat_no: courseMembers.seatNo,
    student_no: courseMembers.studentNo,
  };
  const needsBasePapers =
    r.status !== 'draft' && r.status !== 'ready' && r.status !== 'scheduled' && (!isLive(r.status) || makeupUsers(r) !== null);
  const batchPromise = runBatch(db, [
    db
      .select({ e: examMonitorEvents, ...who })
      .from(examMonitorEvents)
      .innerJoin(users, eq(users.id, examMonitorEvents.userId))
      .leftJoin(courseMembers, and(eq(courseMembers.courseId, r.course_id), eq(courseMembers.userId, examMonitorEvents.userId)))
      .where(and(run, sql`${examMonitorEvents.kind} <> 'device' AND NOT (${stillOpen})`))
      .orderBy(desc(examMonitorEvents.receivedAt), desc(examMonitorEvents.id))
      .limit(POLICY.EXAM_MONITOR_FEED_LIMIT + 1),
    db
      .select({ e: examMonitorSignals, ...who })
      .from(examMonitorSignals)
      .innerJoin(users, eq(users.id, examMonitorSignals.userId))
      .leftJoin(courseMembers, and(eq(courseMembers.courseId, r.course_id), eq(courseMembers.userId, examMonitorSignals.userId)))
      .where(and(eq(examMonitorSignals.activityId, r.id), eq(examMonitorSignals.runNo, r.run_no)))
      .orderBy(desc(examMonitorSignals.receivedAt), desc(examMonitorSignals.id))
      .limit(POLICY.EXAM_MONITOR_FEED_LIMIT + 1),
    db.select(totalsCols).from(examMonitorEvents).where(run).groupBy(examMonitorEvents.userId),
    db
      .select({ user_id: courseMembers.userId, ...who })
      .from(courseMembers)
      .innerJoin(users, eq(users.id, courseMembers.userId))
      .where(and(eq(courseMembers.courseId, r.course_id), eq(courseMembers.courseRole, 'student'), eq(courseMembers.status, 'active'))),
    deviceRows(db, r.id, r.run_no),
    activeWindows(db, r),
    signalsByKind(db, r.id, r.run_no),
    beatRows(db, r.id, r.run_no),
    openLeaveRows(db, r.id, r.run_no),
    withoutLimitsStmt(db, r.id),
    ...(needsBasePapers ? [paperRows(db, r)] : []),
  ]);
  const [batch, liveState] = await Promise.all([
    batchPromise,
    isLive(r.status) ? liveStub(env, r.course_id).examMonitorState({ courseId: r.course_id, activityId: r.id }).then(unwrap) : null,
  ]);
  const [events, signalFeed, totals, roster, deviceRead, windowRows, signalRows, beats, openRows, lifted, basePapers] = batch;
  const doLive: LivePapers | null =
    liveState !== null && !liveState.gone && liveState.run_no === r.run_no
      ? {
          papers: liveState.papers,
          away: new Map(liveState.away.map((a) => [a.user_id, a.at])),
          general_ended_at: liveState.general_ended_at,
        }
      : null;
  const inMakeup = makeupUsers(r);
  const live: LivePapers =
    doLive !== null && inMakeup === null
      ? doLive
      : await (async () => {
          const base =
            (basePapers as Paper[] | undefined) ??
            (r.status === 'draft' || r.status === 'ready' || r.status === 'scheduled' ? [] : await paperRows(db, r));
          if (doLive === null) return { papers: base, away: new Map(), general_ended_at: null };
          const mine = new Set(doLive.papers.map((p) => p.user_id));
          return {
            papers: [...base.filter((p) => !mine.has(p.user_id)), ...doLive.papers],
            away: doLive.away,
            general_ended_at: doLive.general_ended_at,
          };
        })();
  const devices = devicesByUser(deviceRead);
  const sig = signalTotalsOf(signalRows);
  // T-EXAM-14 (SDD §22.32.3 #9): each student's window, and how many are running / still to come.
  const tNow = now();
  const windowOf = new Map(windowRows.map((w) => [w.user_id, w]));
  const withoutLimits = new Set(lifted.map((l) => l.user_id));
  const refs = new Map<string, MonitorStudentRef & { removed: boolean }>(
    roster.map((m) => [
      m.user_id,
      { user_id: m.user_id, display_name: m.display_name, seat_no: m.seat_no, student_no: m.student_no, removed: false },
    ]),
  );
  // Left the course (or never in the roster) but answered or reported in this run: still listed.
  const missing = [...new Set([...totals.map((t) => t.user_id), ...sig.keys(), ...live.papers.map((p) => p.user_id)])].filter(
    (id) => !refs.has(id),
  );
  if (missing.length > 0) {
    const extra = await db
      .select({ user_id: users.id, ...who })
      .from(users)
      .leftJoin(courseMembers, and(eq(courseMembers.courseId, r.course_id), eq(courseMembers.userId, users.id)))
      .where(inList(users.id, missing));
    for (const m of extra)
      refs.set(m.user_id, {
        user_id: m.user_id,
        display_name: m.display_name,
        seat_no: m.seat_no,
        student_no: m.student_no,
        removed: true,
      });
  }
  const totalOf = new Map(totals.map((t) => [t.user_id, t]));
  const enabled = examSettingsOf(r.settings_json).monitor;
  const records = recordsOf(r, tNow, {
    enabled,
    generalEndedAt: live.general_ended_at,
    papers: live.papers,
    windows: windowRows,
    beats,
    open: openRows,
    lastAt: (u) => Math.max(totalOf.get(u)?.last_row_at ?? 0, sig.get(u)?.last_at ?? 0) || null,
  });
  const paperOf = new Map(live.papers.map((p) => [p.user_id, p]));
  const now_ = { ...r, general_ended_at: live.general_ended_at ?? r.general_ended_at };
  const settings = examSettingsOf(r.settings_json);
  const personal = settings.timing === 'personal';
  const open = r.status === 'open';
  const students: MonitorStudentJson[] = [...refs.values()]
    .map((ref) => {
      const t = totalOf.get(ref.user_id);
      const g = sig.get(ref.user_id);
      const p = paperOf.get(ref.user_id);
      const rec = records.get(ref.user_id) ?? NO_RECORD;
      const leaves = leaveTotals(t, rec);
      const state: PaperState = p === undefined ? 'not_entered' : p.status === 'in_progress' ? 'in_progress' : 'submitted';
      // A leave stored after the "away" (its push to the DO failed) means the student is back.
      const since = live.away.get(ref.user_id) ?? null;
      const back = since !== null && (t?.last_leave_at ?? null) !== null && (t?.last_leave_at ?? 0) > since;
      return {
        ...ref,
        state,
        started_at: p?.started_at ?? null,
        submitted_at: p?.submitted_at ?? null,
        ends_at: windowStateOf(now_, windowOf.get(ref.user_id) ?? null, tNow, undefined, p?.started_at ?? null).ends_at,
        away_since: open && state !== 'submitted' && !back ? since : null,
        devices: devices.get(ref.user_id) ?? [],
        leave_count: leaves.leave_count,
        suspicious_count: leaves.suspicious_count + (g?.suspicious ?? 0),
        signal_count: g?.counted ?? 0,
        away_ms: leaves.away_ms,
        device_count: t?.device_count ?? 0,
        last_event_at: Math.max(t?.last_event_at ?? 0, g?.last_at ?? 0, ...rec.leaves.map((l) => l.row.receivedAt)) || null,
        ...rec.data,
        blur_ms: lengthOf(g, 'blur'),
        no_fullscreen_ms: lengthOf(g, 'no_fullscreen'),
        fullscreen_unsupported: (g?.kinds ?? []).some((k) => k.action === 'unsupported'),
        picker_ms: lengthOf(g, 'picker'),
        after_submit: afterSubmitOf(t, g),
        no_limits: withoutLimits.has(ref.user_id),
        window: (() => {
          const w = windowOf.get(ref.user_id);
          if (w === undefined) return null;
          const st = windowStateOf(now_, w, tNow, undefined, p?.started_at ?? null);
          return { state: st.state, ends_at: st.ends_at, starts_at: st.starts_at, extra_sec: st.extra_sec };
        })(),
        capped: (t?.row_count ?? 0) + (g?.rows ?? 0) >= POLICY.EXAM_MONITOR_MAX_PER_USER,
      };
    })
    .sort((a, b) => b.suspicious_count - a.suspicious_count || b.away_ms - a.away_ms || (a.seat_no ?? 1e9) - (b.seat_no ?? 1e9));
  // Paper counts are over the roster only (they add up: roster = not entered + entered); suspicious events and
  // away-now count everyone listed.
  const active = students.filter((s) => !s.removed);
  // Events and signals in one feed, newest first by the server's receive time.
  const ref = (x: { display_name: string; seat_no: number | null; student_no: string | null }, userId: string) => ({
    user_id: userId,
    display_name: x.display_name,
    seat_no: x.seat_no,
    student_no: x.student_no,
  });
  const unreturned = [...records].flatMap(([u, rec]) => {
    const who = refs.get(u);
    return who === undefined ? [] : rec.leaves.map((l) => ({ ...toJson(l.row, ref(who, u)), no_return: l.no_return }));
  });
  const feed = [
    ...events.map((x) => toJson(x.e, ref(x, x.e.userId))),
    ...unreturned,
    ...signalFeed.map((x) => signalJson(x.e, ref(x, x.e.userId))),
  ].sort((a, b) => b.received_at - a.received_at || (a.id < b.id ? 1 : a.id > b.id ? -1 : 0));
  return {
    activity_id: r.id,
    run_no: r.run_no,
    status: r.status,
    enabled,
    // SDD §22.94: how the time runs; the length has what was added in this run, not a student's extension.
    timing: settings.timing,
    duration_sec: r.duration_sec === null ? null : r.duration_sec + (personal ? addedSecOf(r.settings_json) : 0),
    latest_end_at: personal ? (r.ends_at ?? (r.opened_at === null ? settings.latest_end_at : null)) : null,
    suspicious_after_ms: POLICY.EXAM_MONITOR_SUSPICIOUS_MS,
    summary: {
      roster: active.length,
      not_entered: active.filter((s) => s.state === 'not_entered').length,
      entered: active.filter((s) => s.state !== 'not_entered').length,
      submitted: active.filter((s) => s.state === 'submitted').length,
      suspicious: students.reduce((n, s) => n + s.suspicious_count, 0),
      away_now: students.filter((s) => s.away_since !== null).length,
      windows: {
        active: windowRows.filter((w) => {
          const st = windowStateOf(now_, w, tNow, undefined, paperOf.get(w.user_id)?.started_at ?? null).state;
          return isLive(r.status) && (st === 'extended' || st === 'makeup');
        }).length,
        pending: windowRows.filter((w) => isPending(r, w, tNow) && windowStateOf(r, w, tNow).state === 'pending').length,
      },
    },
    students,
    events: feed.slice(0, POLICY.EXAM_MONITOR_FEED_LIMIT),
    truncated: feed.length > POLICY.EXAM_MONITOR_FEED_LIMIT,
  };
}
