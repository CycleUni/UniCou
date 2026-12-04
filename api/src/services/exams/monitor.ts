/**
 * Exam proctoring (T-EXAM-09 作答監控, S-EXAM-03 離開畫面偵測回報; D-07; SDD §22.28).
 *
 * The student's App reports when the paper left the screen and when it came back, and which devices opened
 * it. Events are stored in D1 (exam_monitor_events) so staff can still read them after the exam closes, and
 * pushed to staff through the course's CourseLive DO. Recorded only: nothing here ever acts on a student.
 *
 * - Only while the exam is `open` (409 exam.errMonitorClosed otherwise; the App drops what it still holds).
 * - The server's receive time is what counts; the client's times are kept for reference only. A leave's
 *   length is the difference of the two client times (clock skew cancels out), clamped to how long the exam
 *   has been open; longer than POLICY.EXAM_MONITOR_SUSPICIOUS_MS (5 s) is suspicious (D-07).
 * - Retries are idempotent: every event carries the client's own id (unique per activity, run and student).
 * - A device is recorded once (`device:<device_id>`); the second distinct device adds a `multi_device` event.
 */
import { and, desc, eq, sql } from 'drizzle-orm';
import { courseMembers, createDb, examMonitorEvents, users } from '../../db';
import type { Env } from '../../env';
import { AppError } from '../../lib/errors';
import { uuidv7 } from '../../lib/ids';
import { POLICY } from '../../lib/policy';
import { now } from '../../lib/time';
import type { MonitorEventsBody } from '../../schemas/monitor';
import type { ActivityRow } from '../activities/activities';
import { liveStub, unwrap } from '../live/liveClient';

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

export interface MonitorStudentJson extends MonitorStudentRef {
  leave_count: number;
  suspicious_count: number;
  away_ms: number;
  device_count: number;
  last_event_at: number | null;
}

export interface MonitorTotals {
  leave_count: number;
  suspicious_count: number;
  away_ms: number;
  device_count: number;
}

const MAX_LEAVE_MS = 24 * 3_600_000;

/** Whether an exam takes proctoring events now; 409s otherwise. */
export function assertMonitorable(r: ActivityRow): void {
  if (r.kind !== 'exam') throw new AppError('exam.errNotExam');
  if (r.status !== 'open') throw new AppError('exam.errMonitorClosed');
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
): Promise<{ stored: number; suspicious_after_ms: number }> {
  assertMonitorable(r);
  const db = createDb(env.UNICOU_DB);
  const t = now();
  const scope = and(eq(examMonitorEvents.activityId, r.id), eq(examMonitorEvents.runNo, r.run_no), eq(examMonitorEvents.userId, userId));
  const [counted, known] = await db.batch([
    db
      .select({ n: sql<number>`count(*)` })
      .from(examMonitorEvents)
      .where(scope),
    db
      .select({ device_id: examMonitorEvents.deviceId })
      .from(examMonitorEvents)
      .where(and(scope, eq(examMonitorEvents.kind, 'device'))),
  ]);
  const room = POLICY.EXAM_MONITOR_MAX_PER_USER - (counted[0]?.n ?? 0);
  const devices = new Set(known.flatMap((d) => (d.device_id === null ? [] : [d.device_id])));
  const openFor = r.opened_at === null ? MAX_LEAVE_MS : Math.max(0, t - r.opened_at);
  const base = { activityId: r.id, runNo: r.run_no, userId, client: body.client ?? null, receivedAt: t };
  const rows: EventRow[] = [];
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
    // open: a device seen for the first time on this paper.
    if (devices.has(body.device_id)) continue;
    devices.add(body.device_id);
    rows.push({ ...base, id: uuidv7(t), kind: 'device', clientId: `device:${body.device_id}`, deviceId: body.device_id });
    if (devices.size >= 2)
      rows.push({
        ...base,
        id: uuidv7(t),
        kind: 'multi_device',
        clientId: `multi:${body.device_id}`,
        deviceId: body.device_id,
        deviceCount: devices.size,
      });
  }
  const kept = rows.slice(0, Math.max(0, room));
  let stored: (typeof examMonitorEvents.$inferSelect)[] = [];
  if (kept.length > 0) {
    const inserts = kept.map((row) => db.insert(examMonitorEvents).values(row).onConflictDoNothing().returning());
    const [first, ...rest] = inserts;
    if (first !== undefined) stored = (await db.batch([first, ...rest])).flat();
  }
  const shown = stored.filter((s) => s.kind !== 'device');
  if (shown.length > 0 || away !== null || back) {
    const who = await studentRef(env, r.course_id, userId);
    const pushes: { type: string; data: unknown }[] = [];
    if (away !== null)
      pushes.push({ type: 'monitor.away', data: { activity_id: r.id, run_no: r.run_no, ...who, away: true, at: away.at } });
    else if (back) pushes.push({ type: 'monitor.away', data: { activity_id: r.id, run_no: r.run_no, ...who, away: false, at: t } });
    for (const s of shown) pushes.push({ type: 'monitor.event', data: { activity_id: r.id, run_no: r.run_no, event: toJson(s, who) } });
    try {
      unwrap(await liveStub(env, r.course_id).monitorPush({ courseId: r.course_id, pushes }));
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
  suspicious_count: sql<number>`sum(${examMonitorEvents.suspicious})`,
  away_ms: sql<number>`coalesce(sum(CASE WHEN ${examMonitorEvents.kind} = 'leave' THEN ${examMonitorEvents.durationMs} END), 0)`,
  device_count: sql<number>`count(DISTINCT CASE WHEN ${examMonitorEvents.kind} = 'device' THEN ${examMonitorEvents.deviceId} END)`,
  last_event_at: sql<number | null>`max(CASE WHEN ${examMonitorEvents.kind} <> 'device' THEN ${examMonitorEvents.receivedAt} END)`,
};

/** Per-student totals of one run (exam_scores export). */
export async function monitorTotals(env: Env, activityId: string, runNo: number): Promise<Map<string, MonitorTotals>> {
  const rows = await createDb(env.UNICOU_DB)
    .select(totalsCols)
    .from(examMonitorEvents)
    .where(and(eq(examMonitorEvents.activityId, activityId), eq(examMonitorEvents.runNo, runNo)))
    .groupBy(examMonitorEvents.userId);
  return new Map(
    rows.map((r) => [
      r.user_id,
      {
        leave_count: r.leave_count,
        suspicious_count: r.suspicious_count,
        away_ms: r.away_ms,
        device_count: r.device_count,
      },
    ]),
  );
}

/**
 * GET /activities/{aid}/monitor (staff; open or closed): the current run's feed (newest first, server
 * receive time) and per-student totals (only students with any event). Works for every exam status, so the
 * log stays readable after the exam closes.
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
  const [events, totals] = await db.batch([
    db
      .select({ e: examMonitorEvents, ...who })
      .from(examMonitorEvents)
      .innerJoin(users, eq(users.id, examMonitorEvents.userId))
      .leftJoin(courseMembers, and(eq(courseMembers.courseId, r.course_id), eq(courseMembers.userId, examMonitorEvents.userId)))
      .where(and(run, sql`${examMonitorEvents.kind} <> 'device'`))
      .orderBy(desc(examMonitorEvents.receivedAt), desc(examMonitorEvents.id))
      .limit(POLICY.EXAM_MONITOR_FEED_LIMIT + 1),
    db
      .select({ ...totalsCols, ...who })
      .from(examMonitorEvents)
      .innerJoin(users, eq(users.id, examMonitorEvents.userId))
      .leftJoin(courseMembers, and(eq(courseMembers.courseId, r.course_id), eq(courseMembers.userId, examMonitorEvents.userId)))
      .where(run)
      .groupBy(examMonitorEvents.userId),
  ]);
  const students: MonitorStudentJson[] = totals
    .map((s) => ({
      user_id: s.user_id,
      display_name: s.display_name,
      seat_no: s.seat_no,
      student_no: s.student_no,
      leave_count: s.leave_count,
      suspicious_count: s.suspicious_count,
      away_ms: s.away_ms,
      device_count: s.device_count,
      last_event_at: s.last_event_at ?? null,
    }))
    .sort((a, b) => b.suspicious_count - a.suspicious_count || b.away_ms - a.away_ms || (a.seat_no ?? 1e9) - (b.seat_no ?? 1e9));
  return {
    activity_id: r.id,
    run_no: r.run_no,
    status: r.status,
    suspicious_after_ms: POLICY.EXAM_MONITOR_SUSPICIOUS_MS,
    students,
    events: events
      .slice(0, POLICY.EXAM_MONITOR_FEED_LIMIT)
      .map((x) => toJson(x.e, { user_id: x.e.userId, display_name: x.display_name, seat_no: x.seat_no, student_no: x.student_no })),
    truncated: events.length > POLICY.EXAM_MONITOR_FEED_LIMIT,
  };
}
