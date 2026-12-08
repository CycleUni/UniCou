/**
 * Exam proctoring (T-EXAM-09 作答監控, S-EXAM-03 離開畫面偵測回報; D-07; SDD §22.28) — a per-exam setting,
 * off by default (T-EXAM-11 防作弊設定), with a class dashboard for staff (T-EXAM-12; SDD §22.30).
 *
 * The student's App reports when the paper left the screen and when it came back, and which devices opened
 * it (with the device type as families only). Events are stored in D1 (exam_monitor_events) so staff can
 * still read them after the exam closes, and pushed to staff through the course's CourseLive DO. Recorded
 * only: nothing here ever acts on a student.
 *
 * - Only for an exam with proctoring on (409 exam.errMonitorOff) and only while it is `open`
 *   (409 exam.errMonitorClosed); the App drops what it still holds on either.
 * - The server's receive time is what counts; the client's times are kept for reference only. A leave's
 *   length is the difference of the two client times (clock skew cancels out), clamped to how long the exam
 *   has been open; longer than POLICY.EXAM_MONITOR_SUSPICIOUS_MS (5 s) is suspicious (D-07).
 * - Retries are idempotent: every event carries the client's own id (unique per activity, run and student).
 * - A device is recorded once (`device:<device_id>`). A `multi_device` event (suspicious) is added in the same
 *   D1 batch when that insert brought the student's distinct devices to two or more, so two devices opening at
 *   the same moment cannot both miss it.
 */
import { and, desc, eq, sql } from 'drizzle-orm';
import { courseMembers, createDb, examMonitorEvents, submissions, users } from '../../db';
import type { Env } from '../../env';
import { examSettingsOf } from '../../durable-objects/live/policies/exam';
import { AppError } from '../../lib/errors';
import { uuidv7 } from '../../lib/ids';
import { POLICY } from '../../lib/policy';
import { inList } from '../../lib/sql';
import { now } from '../../lib/time';
import type { MonitorEventsBody } from '../../schemas/monitor';
import { isLive, makeupUsers, type ActivityRow } from '../activities/activities';
import { liveStub, unwrap } from '../live/liveClient';
import { assertExamApp } from './appVersion';
import { activeWindows, isPending, windowStateOf } from './windows';

type EventRow = typeof examMonitorEvents.$inferInsert;

export interface MonitorStudentRef {
  user_id: string;
  display_name: string;
  seat_no: number | null;
  student_no: string | null;
}

export interface MonitorEventJson extends MonitorStudentRef {
  id: string;
  kind: 'leave' | 'multi_device';
  received_at: number;
  left_at: number | null;
  returned_at: number | null;
  duration_ms: number | null;
  suspicious: boolean;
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
}

export interface MonitorTotals {
  leave_count: number;
  /** Suspicious events: leaves over the threshold plus multi-device events. */
  suspicious_count: number;
  /** Leaves over the threshold only (export column "可疑離開次數"). */
  suspicious_leave_count: number;
  away_ms: number;
  device_count: number;
}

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
 */
async function assertMonitorWindow(env: Env, r: ActivityRow, userId: string): Promise<void> {
  const st = unwrap(await liveStub(env, r.course_id).examWindowFor({ courseId: r.course_id, activityId: r.id, userId }));
  if (st.gone) throw new AppError('exam.errMonitorClosed');
  const handedIn = st.status === 'submitted' || st.status === 'graded';
  if (!handedIn) {
    if (st.open) return;
    throw new AppError('exam.errMonitorClosed');
  }
  if (st.submitted_at !== null && now() - st.submitted_at <= POLICY.EXAM_MONITOR_POST_SUBMIT_GRACE) return;
  if (st.allow_revise && st.open) return;
  throw new AppError('exam.errMonitorSubmitted');
}

async function studentRef(env: Env, courseId: string, userId: string): Promise<MonitorStudentRef> {
  const [m] = await createDb(env.UNICOU_DB)
    .select({ display_name: users.displayName, seat_no: courseMembers.seatNo, student_no: courseMembers.studentNo })
    .from(users)
    .leftJoin(courseMembers, and(eq(courseMembers.courseId, courseId), eq(courseMembers.userId, users.id)))
    .where(eq(users.id, userId))
    .limit(1);
  return { user_id: userId, display_name: m?.display_name ?? '', seat_no: m?.seat_no ?? null, student_no: m?.student_no ?? null };
}

const toJson = (r: typeof examMonitorEvents.$inferSelect, who: MonitorStudentRef): MonitorEventJson => ({
  ...who,
  id: r.id,
  kind: r.kind === 'multi_device' ? 'multi_device' : 'leave',
  received_at: r.receivedAt,
  left_at: r.leftAt,
  returned_at: r.returnedAt,
  duration_ms: r.durationMs,
  suspicious: r.suspicious === 1,
  device_count: r.deviceCount,
  client: r.client,
});

/**
 * POST /activities/{aid}/monitor-events (a student of the course). Stores new `leave` / `multi_device` /
 * `device` rows (duplicates ignored), then pushes them — and `away` signals, which are never stored — to
 * staff. Returns how many events were newly stored.
 */
export async function recordMonitorEvents(
  env: Env,
  r: ActivityRow,
  userId: string,
  body: MonitorEventsBody,
  app: string | null = null,
): Promise<{ stored: number; suspicious_after_ms: number }> {
  assertMonitorable(r);
  assertExamApp(env, app, true);
  await assertMonitorWindow(env, r, userId);
  const db = createDb(env.UNICOU_DB);
  const t = now();
  const scope = and(eq(examMonitorEvents.activityId, r.id), eq(examMonitorEvents.runNo, r.run_no), eq(examMonitorEvents.userId, userId));
  const [counted, known] = await db.batch([
    db
      .select({ n: sql<number>`count(*)` })
      .from(examMonitorEvents)
      .where(scope),
    db
      .select({ id: examMonitorEvents.id })
      .from(examMonitorEvents)
      .where(and(scope, eq(examMonitorEvents.clientId, `device:${body.device_id}`)))
      .limit(1),
  ]);
  const room = POLICY.EXAM_MONITOR_MAX_PER_USER - (counted[0]?.n ?? 0);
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
  const rows: EventRow[] = [];
  let deviceRowId: string | null = null;
  let away: { at: number } | null = null;
  let back = false;
  for (const e of body.events) {
    if (e.kind === 'away') {
      away = { at: t };
      back = false;
      continue;
    }
    if (e.kind === 'leave') {
      back = true;
      away = null;
      const duration = Math.min(e.returned_at - e.left_at, openFor, MAX_LEAVE_MS);
      rows.push({
        ...base,
        id: uuidv7(t),
        kind: 'leave',
        clientId: `leave:${e.id}`,
        deviceId: body.device_id,
        leftAt: e.left_at,
        returnedAt: e.returned_at,
        durationMs: duration,
        suspicious: duration > POLICY.EXAM_MONITOR_SUSPICIOUS_MS ? 1 : 0,
      });
      continue;
    }
    // open: a device seen for the first time on this paper (once per request).
    if (known.length > 0 || deviceRowId !== null) continue;
    deviceRowId = uuidv7(t);
    rows.push({ ...base, id: deviceRowId, kind: 'device', clientId: `device:${body.device_id}`, deviceId: body.device_id });
  }
  // The per-student cap counts the multi-device row too; the device row is kept first when room is short.
  const kept = rows.slice(0, Math.max(0, room - (deviceRowId === null ? 0 : 1)));
  let stored: (typeof examMonitorEvents.$inferSelect)[] = [];
  if (kept.length > 0) {
    const inserts = kept.map((row) => db.insert(examMonitorEvents).values(row).onConflictDoNothing().returning());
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
                       ${base.client}, NULL, NULL, NULL, ${devices}, 1, ${t}, ${base.os}, ${base.browser}
                 WHERE ${devices} >= 2
                   AND EXISTS (SELECT 1 FROM ${examMonitorEvents} x WHERE x.id = ${device.id})`,
          )
          .onConflictDoNothing()
          .returning(),
      );
    }
    const [first, ...rest] = inserts;
    if (first !== undefined) stored = (await db.batch([first, ...rest])).flat();
  }
  const shown = stored.filter((s) => s.kind !== 'device');
  if (shown.length > 0 || away !== null || back) {
    const who = await studentRef(env, r.course_id, userId);
    const pushes: { type: string; data: unknown }[] = [];
    const awayNow = away !== null ? { away: true, at: away.at } : back ? { away: false, at: t } : null;
    if (awayNow !== null) pushes.push({ type: 'monitor.away', data: { activity_id: r.id, run_no: r.run_no, ...who, ...awayNow } });
    for (const s of shown) pushes.push({ type: 'monitor.event', data: { activity_id: r.id, run_no: r.run_no, event: toJson(s, who) } });
    try {
      unwrap(
        await liveStub(env, r.course_id).monitorPush({
          courseId: r.course_id,
          pushes,
          ...(awayNow !== null ? { away: { activityId: r.id, runNo: r.run_no, userId, ...awayNow } } : {}),
        }),
      );
    } catch (err) {
      // Stored is what matters; staff see it on the next read.
      console.warn(JSON.stringify({ level: 'warn', msg: 'exam.monitor_push_failed', activity_id: r.id, err: String(err) }));
    }
  }
  return { stored: stored.length, suspicious_after_ms: POLICY.EXAM_MONITOR_SUSPICIOUS_MS };
}

const totalsCols = {
  user_id: examMonitorEvents.userId,
  leave_count: sql<number>`sum(CASE WHEN ${examMonitorEvents.kind} = 'leave' THEN 1 ELSE 0 END)`,
  suspicious_count: sql<number>`sum(CASE WHEN ${examMonitorEvents.kind} <> 'device' THEN ${examMonitorEvents.suspicious} ELSE 0 END)`,
  suspicious_leave_count: sql<number>`sum(CASE WHEN ${examMonitorEvents.kind} = 'leave' THEN ${examMonitorEvents.suspicious} ELSE 0 END)`,
  away_ms: sql<number>`coalesce(sum(CASE WHEN ${examMonitorEvents.kind} = 'leave' THEN ${examMonitorEvents.durationMs} END), 0)`,
  device_count: sql<number>`count(DISTINCT CASE WHEN ${examMonitorEvents.kind} = 'device' THEN ${examMonitorEvents.deviceId} END)`,
  last_event_at: sql<number | null>`max(CASE WHEN ${examMonitorEvents.kind} <> 'device' THEN ${examMonitorEvents.receivedAt} END)`,
  last_leave_at: sql<number | null>`max(CASE WHEN ${examMonitorEvents.kind} = 'leave' THEN ${examMonitorEvents.receivedAt} END)`,
  row_count: sql<number>`count(*)`,
};

/** The device types that opened one run's papers, per student, in the order they first opened it. */
async function devicesOf(env: Env, activityId: string, runNo: number): Promise<Map<string, MonitorDevice[]>> {
  const rows = await createDb(env.UNICOU_DB)
    .select({
      user_id: examMonitorEvents.userId,
      client: examMonitorEvents.client,
      os: examMonitorEvents.os,
      browser: examMonitorEvents.browser,
    })
    .from(examMonitorEvents)
    .where(and(eq(examMonitorEvents.activityId, activityId), eq(examMonitorEvents.runNo, runNo), eq(examMonitorEvents.kind, 'device')))
    .orderBy(examMonitorEvents.receivedAt, examMonitorEvents.id);
  const out = new Map<string, MonitorDevice[]>();
  for (const r of rows) {
    const list = out.get(r.user_id) ?? [];
    list.push({ client: r.client, os: r.os, browser: r.browser });
    out.set(r.user_id, list);
  }
  return out;
}

const OS_NAMES: Record<string, string> = {
  windows: 'Windows',
  macos: 'macOS',
  linux: 'Linux',
  chromeos: 'ChromeOS',
  ios: 'iOS',
  android: 'Android',
};
const BROWSER_NAMES: Record<string, string> = {
  chrome: 'Chrome',
  edge: 'Edge',
  firefox: 'Firefox',
  safari: 'Safari',
  opera: 'Opera',
  samsung: 'Samsung Internet',
};

/** "Web · Windows · Chrome", "iOS App", "Android App" (product names; the same in every language). */
export function deviceLabel(d: MonitorDevice): string {
  if (d.client === 'ios') return 'iOS App';
  if (d.client === 'android') return 'Android App';
  if (d.client === 'web')
    return [
      'Web',
      ...(d.os !== null && OS_NAMES[d.os] ? [OS_NAMES[d.os]] : []),
      ...(d.browser !== null && BROWSER_NAMES[d.browser] ? [BROWSER_NAMES[d.browser]] : []),
    ].join(' · ');
  return '—';
}

/** Per-student totals and device types of one run (exam_scores export). */
export async function monitorTotals(
  env: Env,
  activityId: string,
  runNo: number,
): Promise<Map<string, MonitorTotals & { devices: MonitorDevice[] }>> {
  const [rows, devices] = await Promise.all([
    createDb(env.UNICOU_DB)
      .select(totalsCols)
      .from(examMonitorEvents)
      .where(and(eq(examMonitorEvents.activityId, activityId), eq(examMonitorEvents.runNo, runNo)))
      .groupBy(examMonitorEvents.userId),
    devicesOf(env, activityId, runNo),
  ]);
  return new Map(
    rows.map((r) => [
      r.user_id,
      {
        leave_count: r.leave_count,
        suspicious_count: r.suspicious_count,
        suspicious_leave_count: r.suspicious_leave_count,
        away_ms: r.away_ms,
        device_count: r.device_count,
        devices: devices.get(r.user_id) ?? [],
      },
    ]),
  );
}

interface Paper {
  user_id: string;
  status: string;
  started_at: number | null;
  submitted_at: number | null;
}

/** The run's papers and who is off the paper now: from the DO while live, from D1 once settled. */
async function papersOf(env: Env, r: ActivityRow): Promise<{ papers: Paper[]; away: Map<string, number> }> {
  let live: { papers: Paper[]; away: Map<string, number> } | null = null;
  if (isLive(r.status)) {
    const s = unwrap(await liveStub(env, r.course_id).examMonitorState({ courseId: r.course_id, activityId: r.id }));
    if (!s.gone && s.run_no === r.run_no) live = { papers: s.papers, away: new Map(s.away.map((a) => [a.user_id, a.at])) };
  }
  const inMakeup = makeupUsers(r);
  if (live !== null && inMakeup === null) return live;
  if (r.status === 'draft' || r.status === 'ready' || r.status === 'scheduled') return { papers: [], away: new Map() };
  const base = await d1Papers(env, r);
  if (live === null) return { papers: base, away: new Map() };
  // T-EXAM-14 make-up: the D1 base for everybody, the DO's papers for the make-up students.
  const mine = new Set(live.papers.map((p) => p.user_id));
  return { papers: [...base.filter((p) => !mine.has(p.user_id)), ...live.papers], away: live.away };
}

async function d1Papers(env: Env, r: ActivityRow): Promise<Paper[]> {
  return createDb(env.UNICOU_DB)
    .select({
      user_id: submissions.userId,
      status: submissions.status,
      started_at: submissions.startedAt,
      submitted_at: submissions.submittedAt,
    })
    .from(submissions)
    .where(and(eq(submissions.activityId, r.id), eq(submissions.runNo, r.run_no)));
}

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
  const [[events, totals, roster], devices, live, windowRows] = await Promise.all([
    db.batch([
      db
        .select({ e: examMonitorEvents, ...who })
        .from(examMonitorEvents)
        .innerJoin(users, eq(users.id, examMonitorEvents.userId))
        .leftJoin(courseMembers, and(eq(courseMembers.courseId, r.course_id), eq(courseMembers.userId, examMonitorEvents.userId)))
        .where(and(run, sql`${examMonitorEvents.kind} <> 'device'`))
        .orderBy(desc(examMonitorEvents.receivedAt), desc(examMonitorEvents.id))
        .limit(POLICY.EXAM_MONITOR_FEED_LIMIT + 1),
      db.select(totalsCols).from(examMonitorEvents).where(run).groupBy(examMonitorEvents.userId),
      db
        .select({ user_id: courseMembers.userId, ...who })
        .from(courseMembers)
        .innerJoin(users, eq(users.id, courseMembers.userId))
        .where(and(eq(courseMembers.courseId, r.course_id), eq(courseMembers.courseRole, 'student'), eq(courseMembers.status, 'active'))),
    ]),
    devicesOf(env, r.id, r.run_no),
    papersOf(env, r),
    activeWindows(db, r),
  ]);
  // T-EXAM-14 (SDD §22.32.3 #9): each student's window, and how many are running / still to come.
  const tNow = now();
  const windowOf = new Map(windowRows.map((w) => [w.user_id, w]));
  const refs = new Map<string, MonitorStudentRef & { removed: boolean }>(
    roster.map((m) => [
      m.user_id,
      { user_id: m.user_id, display_name: m.display_name, seat_no: m.seat_no, student_no: m.student_no, removed: false },
    ]),
  );
  // Left the course (or never in the roster) but answered or reported in this run: still listed.
  const missing = [...new Set([...totals.map((t) => t.user_id), ...live.papers.map((p) => p.user_id)])].filter((id) => !refs.has(id));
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
  const paperOf = new Map(live.papers.map((p) => [p.user_id, p]));
  const open = r.status === 'open';
  const students: MonitorStudentJson[] = [...refs.values()]
    .map((ref) => {
      const t = totalOf.get(ref.user_id);
      const p = paperOf.get(ref.user_id);
      const state: PaperState = p === undefined ? 'not_entered' : p.status === 'in_progress' ? 'in_progress' : 'submitted';
      // A leave stored after the "away" (its push to the DO failed) means the student is back.
      const since = live.away.get(ref.user_id) ?? null;
      const back = since !== null && (t?.last_leave_at ?? null) !== null && (t?.last_leave_at ?? 0) > since;
      return {
        ...ref,
        state,
        started_at: p?.started_at ?? null,
        submitted_at: p?.submitted_at ?? null,
        away_since: open && state !== 'submitted' && !back ? since : null,
        devices: devices.get(ref.user_id) ?? [],
        leave_count: t?.leave_count ?? 0,
        suspicious_count: t?.suspicious_count ?? 0,
        away_ms: t?.away_ms ?? 0,
        device_count: t?.device_count ?? 0,
        last_event_at: t?.last_event_at ?? null,
        window: (() => {
          const w = windowOf.get(ref.user_id);
          if (w === undefined) return null;
          const st = windowStateOf(r, w, tNow);
          return { state: st.state, ends_at: st.ends_at, starts_at: st.starts_at, extra_sec: st.extra_sec };
        })(),
        capped: (t?.row_count ?? 0) >= POLICY.EXAM_MONITOR_MAX_PER_USER,
      };
    })
    .sort((a, b) => b.suspicious_count - a.suspicious_count || b.away_ms - a.away_ms || (a.seat_no ?? 1e9) - (b.seat_no ?? 1e9));
  // Paper counts are over the roster only (they add up: roster = not entered + entered); suspicious events and
  // away-now count everyone listed.
  const active = students.filter((s) => !s.removed);
  return {
    activity_id: r.id,
    run_no: r.run_no,
    status: r.status,
    enabled: examSettingsOf(r.settings_json).monitor,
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
          const st = windowStateOf(r, w, tNow).state;
          return isLive(r.status) && (st === 'extended' || st === 'makeup');
        }).length,
        pending: windowRows.filter((w) => isPending(r, w, tNow) && windowStateOf(r, w, tNow).state === 'pending').length,
      },
    },
    students,
    events: events
      .slice(0, POLICY.EXAM_MONITOR_FEED_LIMIT)
      .map((x) => toJson(x.e, { user_id: x.e.userId, display_name: x.display_name, seat_no: x.seat_no, student_no: x.student_no })),
    truncated: events.length > POLICY.EXAM_MONITOR_FEED_LIMIT,
  };
}
