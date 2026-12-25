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
 *   (409 exam.errMonitorClosed); the App drops what it still holds on either.
 * - The server's receive time is what counts; the client's times are kept for reference only. A leave's
 *   length is the difference of the two client times (clock skew cancels out), clamped to how long the exam
 *   has been open; longer than POLICY.EXAM_MONITOR_SUSPICIOUS_MS (5 s) is suspicious (D-07).
 * - Retries are idempotent: every event carries the client's own id (unique per activity, run and student).
 * - A device is recorded once (`device:<device_id>`). A `multi_device` event (suspicious) is added in the same
 *   D1 batch when that insert brought the student's distinct devices to two or more, so two devices opening at
 *   the same moment cannot both miss it.
 * - Signals that are not a leave (migration 0001_init.sql: clipboard, fullscreen_exit, blur and the native App's multi_window /
 *   screenshot / recording) go to exam_monitor_signals, folded by the App (`count`). A paste, leaving full screen and
 *   the native kinds are suspicious; copy, cut and a blurred window are recorded only. None is pushed: a push is a Durable
 *   Object write, and staff re-read the whole log on the next push of any student (or their refresh), which shows them.
 */
import { and, desc, eq, sql, type SQL } from 'drizzle-orm';
import {
  activities,
  courseMembers,
  createDb,
  examMonitorEvents,
  examMonitorSignals,
  submissions,
  users,
  raw,
  runBatch,
  type Database,
  type Statement,
} from '../../db';
import { read, readTogether } from '../../db/read';
import type { Env } from '../../env';
import { examSettingsOf } from '../../durable-objects/live/policies/exam';
import { AppError } from '../../lib/errors';
import { uuidv7 } from '../../lib/ids';
import { localized, type UiLocale } from '../../lib/localeText';
import { POLICY } from '../../lib/policy';
import { inList } from '../../lib/sql';
import { now } from '../../lib/time';
import type { MonitorEventsBody, MonitorSignalInput } from '../../schemas/monitor';
import { activityRowRead, isLive, makeupUsers, type ActivityRow } from '../activities/activities';
import { liveStub, unwrap } from '../live/liveClient';
import { assertExamApp } from './appVersion';
import { activeWindows, isPending, windowStateOf } from './windows';

type EventRow = typeof examMonitorEvents.$inferInsert;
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
  /** clipboard: paste / copy / cut; null otherwise. */
  action: 'paste' | 'copy' | 'cut' | null;
  /** A signal: how many the App folded into it; null for a leave or a second device. */
  count: number | null;
  /** A leave that began in UniCou's own picker and outlasted its allowance. */
  picker: boolean;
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
  /** Signals stored (0154): clipboard, full screen, blur, native; the suspicious ones are in suspicious_count. */
  signal_count: number;
}

export interface MonitorTotals {
  leave_count: number;
  /** Suspicious events: leaves over the threshold, multi-device events and suspicious signals. */
  suspicious_count: number;
  /** Leaves over the threshold only (the suspicious-leaves export column). */
  suspicious_leave_count: number;
  away_ms: number;
  device_count: number;
  /** Signals by kind (and clipboard action), repeats included (the other-records export column). */
  signals: { kind: SignalKind; action: string | null; count: number }[];
}

/** Paste, leaving full screen and the native App's kinds are suspicious; copy, cut and a blurred window never are. */
export const signalSuspicious = (e: Pick<MonitorSignalInput, 'kind' | 'action'>): boolean =>
  e.kind === 'clipboard' ? e.action === 'paste' : e.kind !== 'blur';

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

const studentRefStmt = (db: Database, courseId: SQL, userId: string) =>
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
  duration_ms: null,
  suspicious: r.suspicious === 1,
  device_count: null,
  client: r.client,
});

interface MonitorLog {
  /** Events and signals stored for the student in this run: the per-student cap counts them together. */
  stored: number;
  /** `client_id` of the devices that opened the paper. */
  devices: (string | null)[];
  me: MonitorStudentRefRow | undefined;
}
type MonitorStudentRefRow = Awaited<ReturnType<typeof studentRefStmt>>[number];

/** The exam a report is about and what is stored of the student in its current run; rides the sign-in check (routes/exams.ts). */
export function monitorReportRead(db: Database, activityId: string, userId: string) {
  const of = (column: SQL) => sql`(SELECT ${column} FROM ${activities} WHERE ${activities.id} = ${activityId})`;
  const runNo = of(sql`${activities.runNo}`);
  const e = examMonitorEvents;
  const s = examMonitorSignals;
  const events = and(eq(e.activityId, activityId), eq(e.runNo, runNo), eq(e.userId, userId));
  return readTogether({
    activity: activityRowRead(db, activityId),
    log: read(
      [
        db
          .select({ n: sql<number>`count(*)` })
          .from(e)
          .where(events),
        db
          .select({ n: sql<number>`count(*)` })
          .from(s)
          .where(and(eq(s.activityId, activityId), eq(s.runNo, runNo), eq(s.userId, userId))),
        db
          .select({ id: e.clientId })
          .from(e)
          .where(and(events, eq(e.kind, 'device'))),
        studentRefStmt(db, of(sql`${activities.courseId}`), userId),
      ],
      ([[n], [signals], devices, [me]]): MonitorLog => ({
        stored: (n?.n ?? 0) + (signals?.n ?? 0),
        devices: devices.map((d) => d.id),
        me,
      }),
    ),
  });
}

/**
 * POST /activities/{aid}/monitor-events (a student of the course). Stores new `leave` / `multi_device` /
 * `device` rows (duplicates ignored), then pushes them — and `away` signals, which are never stored — to
 * staff. Returns how many events were newly stored.
 */
export async function recordMonitorEvents(
  env: Env,
  r: ActivityRow,
  log: MonitorLog,
  userId: string,
  body: MonitorEventsBody,
  app: string | null = null,
): Promise<{ stored: number; suspicious_after_ms: number }> {
  assertMonitorable(r);
  assertExamApp(env, app, true);
  await assertMonitorWindow(env, r, userId);
  const db = createDb(env.UNICOU_DB);
  const t = now();
  const { me } = log;
  const known = log.devices.includes(`device:${body.device_id}`);
  const room = POLICY.EXAM_MONITOR_MAX_PER_USER - log.stored;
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
  const signals: SignalRow[] = [];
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
        picker: e.picker === true ? 1 : null,
      });
      continue;
    }
    if (e.kind !== 'open') {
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
        suspicious: signalSuspicious(e) ? 1 : 0,
        receivedAt: t,
      });
      continue;
    }
    // open: a device seen for the first time on this paper (once per request).
    if (known || deviceRowId !== null) continue;
    deviceRowId = uuidv7(t);
    rows.push({ ...base, id: deviceRowId, kind: 'device', clientId: `device:${body.device_id}`, deviceId: body.device_id });
  }
  // The per-student cap counts the multi-device row too; the device row is kept first when room is short, signals last.
  const kept = rows.slice(0, Math.max(0, room - (deviceRowId === null ? 0 : 1)));
  const keptSignals = signals.slice(0, Math.max(0, room - (deviceRowId === null ? 0 : 1) - kept.length));
  let stored: (typeof examMonitorEvents.$inferSelect)[] = [];
  let storedSignals: (typeof examMonitorSignals.$inferSelect)[] = [];
  if (kept.length > 0 || keptSignals.length > 0) {
    const inserts: Statement[] = kept.length > 0 ? [db.insert(examMonitorEvents).values(kept).onConflictDoNothing().returning()] : [];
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
                       ${base.client}, NULL, NULL, NULL, ${devices}, 1, ${t}, ${base.os}, ${base.browser}, NULL
                 WHERE ${devices} >= 2
                   AND EXISTS (SELECT 1 FROM ${examMonitorEvents} x WHERE x.id = ${device.id})`,
          )
          .onConflictDoNothing()
          .returning(),
      );
    }
    const nEvents = inserts.length;
    if (keptSignals.length > 0) inserts.push(db.insert(examMonitorSignals).values(keptSignals).onConflictDoNothing().returning());
    const [first, ...rest] = inserts;
    if (first !== undefined) {
      // One student's new devices run one after another (a device row and the count of devices must see each other: READ
      // COMMITTED). Leaves and signals count nothing, so a report without a new device takes no lock.
      const lock = raw(sql`SELECT pg_advisory_xact_lock(hashtextextended(${`monitor:${r.id}:${userId}`}, 0))`);
      const out =
        device === undefined
          ? ((await runBatch(db, [first, ...rest])) as unknown[][])
          : ((await runBatch(db, [lock, first, ...rest])) as unknown[][]).slice(1);
      stored = out.slice(0, nEvents).flat() as typeof stored;
      storedSignals = out.slice(nEvents).flat() as typeof storedSignals;
    }
  }
  const shown = stored.filter((s) => s.kind !== 'device');
  if (shown.length > 0 || away !== null || back) {
    const who: MonitorStudentRef = {
      user_id: userId,
      display_name: me?.display_name ?? '',
      seat_no: me?.seat_no ?? null,
      student_no: me?.student_no ?? null,
    };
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
  return { stored: stored.length + storedSignals.length, suspicious_after_ms: POLICY.EXAM_MONITOR_SUSPICIOUS_MS };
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

/** Per student and signal kind (and clipboard action) of one run: rows, suspicious rows, repeats, newest receive time. */
function signalsByKind(db: ReturnType<typeof createDb>, activityId: string, runNo: number) {
  return db
    .select({
      user_id: examMonitorSignals.userId,
      kind: examMonitorSignals.kind,
      action: examMonitorSignals.action,
      rows: sql<number>`count(*)`,
      suspicious: sql<number>`sum(${examMonitorSignals.suspicious})`,
      count: sql<number>`sum(${examMonitorSignals.count})`,
      last_at: sql<number>`max(${examMonitorSignals.receivedAt})`,
    })
    .from(examMonitorSignals)
    .where(and(eq(examMonitorSignals.activityId, activityId), eq(examMonitorSignals.runNo, runNo)))
    .groupBy(examMonitorSignals.userId, examMonitorSignals.kind, examMonitorSignals.action);
}

type SignalTotals = { rows: number; suspicious: number; last_at: number | null; kinds: MonitorTotals['signals'] };

const SIGNAL_ORDER: readonly string[] = [
  'clipboard:paste',
  'clipboard:copy',
  'clipboard:cut',
  'fullscreen_exit',
  'blur',
  'multi_window',
  'screenshot',
  'recording',
];
const signalKey = (k: { kind: string; action: string | null }) => (k.action === null ? k.kind : `${k.kind}:${k.action}`);

function signalTotalsOf(rows: Awaited<ReturnType<typeof signalsByKind>>): Map<string, SignalTotals> {
  const out = new Map<string, SignalTotals>();
  for (const r of rows) {
    const t = out.get(r.user_id) ?? { rows: 0, suspicious: 0, last_at: null, kinds: [] };
    t.rows += r.rows;
    t.suspicious += r.suspicious;
    t.last_at = Math.max(t.last_at ?? 0, r.last_at);
    t.kinds.push({ kind: r.kind, action: r.action, count: r.count });
    out.set(r.user_id, t);
  }
  for (const t of out.values()) t.kinds.sort((a, b) => SIGNAL_ORDER.indexOf(signalKey(a)) - SIGNAL_ORDER.indexOf(signalKey(b)));
  return out;
}

/** The device types that opened one run's papers, per student, in the order they first opened it. */
async function devicesOf(env: Env, activityId: string, runNo: number): Promise<Map<string, MonitorDevice[]>> {
  return devicesByUser(await deviceRows(createDb(env.UNICOU_DB), activityId, runNo));
}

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

/** Per-student totals and device types of one run (exam_scores export). */
export async function monitorTotals(
  env: Env,
  activityId: string,
  runNo: number,
): Promise<Map<string, MonitorTotals & { devices: MonitorDevice[] }>> {
  const db = createDb(env.UNICOU_DB);
  const [rows, signalRows, devices] = await Promise.all([
    db
      .select(totalsCols)
      .from(examMonitorEvents)
      .where(and(eq(examMonitorEvents.activityId, activityId), eq(examMonitorEvents.runNo, runNo)))
      .groupBy(examMonitorEvents.userId),
    signalsByKind(db, activityId, runNo),
    devicesOf(env, activityId, runNo),
  ]);
  const sig = signalTotalsOf(signalRows);
  const users = new Set([...rows.map((r) => r.user_id), ...sig.keys()]);
  const byUser = new Map(rows.map((r) => [r.user_id, r]));
  return new Map(
    [...users].map((u) => {
      const r = byUser.get(u);
      const g = sig.get(u);
      return [
        u,
        {
          leave_count: r?.leave_count ?? 0,
          suspicious_count: (r?.suspicious_count ?? 0) + (g?.suspicious ?? 0),
          suspicious_leave_count: r?.suspicious_leave_count ?? 0,
          away_ms: r?.away_ms ?? 0,
          device_count: r?.device_count ?? 0,
          signals: g?.kinds ?? [],
          devices: devices.get(u) ?? [],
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
  const [[events, signalFeed, totals, roster, deviceRead, windowRows, signalRows], live] = await Promise.all([
    runBatch(db, [
      db
        .select({ e: examMonitorEvents, ...who })
        .from(examMonitorEvents)
        .innerJoin(users, eq(users.id, examMonitorEvents.userId))
        .leftJoin(courseMembers, and(eq(courseMembers.courseId, r.course_id), eq(courseMembers.userId, examMonitorEvents.userId)))
        .where(and(run, sql`${examMonitorEvents.kind} <> 'device'`))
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
    ]),
    papersOf(env, r),
  ]);
  const devices = devicesByUser(deviceRead);
  const sig = signalTotalsOf(signalRows);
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
  const paperOf = new Map(live.papers.map((p) => [p.user_id, p]));
  const open = r.status === 'open';
  const students: MonitorStudentJson[] = [...refs.values()]
    .map((ref) => {
      const t = totalOf.get(ref.user_id);
      const g = sig.get(ref.user_id);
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
        suspicious_count: (t?.suspicious_count ?? 0) + (g?.suspicious ?? 0),
        signal_count: g?.rows ?? 0,
        away_ms: t?.away_ms ?? 0,
        device_count: t?.device_count ?? 0,
        last_event_at: Math.max(t?.last_event_at ?? 0, g?.last_at ?? 0) || null,
        window: (() => {
          const w = windowOf.get(ref.user_id);
          if (w === undefined) return null;
          const st = windowStateOf(r, w, tNow);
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
  const feed = [...events.map((x) => toJson(x.e, ref(x, x.e.userId))), ...signalFeed.map((x) => signalJson(x.e, ref(x, x.e.userId)))].sort(
    (a, b) => b.received_at - a.received_at || (a.id < b.id ? 1 : a.id > b.id ? -1 : 0),
  );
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
    events: feed.slice(0, POLICY.EXAM_MONITOR_FEED_LIMIT),
    truncated: feed.length > POLICY.EXAM_MONITOR_FEED_LIMIT,
  };
}
