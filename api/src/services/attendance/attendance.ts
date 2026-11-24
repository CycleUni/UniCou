/**
 * Attendance (T-ATT-01～07, S-ATT-01～02; SDD §10.3.8, §11.2). D1 holds the sheet and the class-wide
 * `absent` defaults; from `open` until `closed` the CourseLive DO owns every write, and reads of live
 * sheets overlay the DO's records on the D1 page.
 */
import type { Env } from '../../env';
import type { Actor } from '../../durable-objects/live/protocol';
import { verifyAttendCode, codeExpiresInMs, attendCode, codeStep } from '../../lib/attendCode';
import { sha256Hex } from '../../lib/crypto';
import { type Cursor, type Page, toPage } from '../../lib/cursor';
import { AppError } from '../../lib/errors';
import { uuidv7 } from '../../lib/ids';
import { POLICY } from '../../lib/policy';
import { now } from '../../lib/time';
import { outcomeGuard } from '../../middleware/rateLimit';
import { auditStmt, type RequestMeta } from '../admin/audit';
import { liveStub, unwrap } from '../live/liveClient';
import { bumpStatsRevStmt } from '../roster/members';

export const LIVE_STATUSES = ['open', 'closing', 'flushing', 'flush_failed'] as const;
const SETTLING = ['closing', 'flushing', 'flush_failed'];

export interface AttendanceRow {
  id: string;
  course_id: string;
  class_session_id: string | null;
  title: string;
  mode: 'manual' | 'quick' | 'gps';
  status: 'scheduled' | 'open' | 'closing' | 'flushing' | 'flush_failed' | 'closed' | 'cancelled';
  on_time_min: number;
  late_min: number;
  record_late: number;
  code_required: number;
  center_lat: number | null;
  center_lng: number | null;
  center_accuracy_m: number | null;
  radius_m: number;
  scheduled_open_at: number | null;
  opened_at: number | null;
  closes_at: number | null;
  closed_at: number | null;
  close_reason: string | null;
  status_changed_at: number;
  flushed_at: number | null;
  record_count: number;
  schedule_id: string | null;
  coords_purged_at: number | null;
  show_on_home: number;
  rev: number;
  created_by: string;
  created_at: number;
}

export function toAttendanceJson(r: AttendanceRow) {
  return {
    id: r.id,
    course_id: r.course_id,
    title: r.title,
    mode: r.mode,
    status: r.status,
    on_time_min: r.on_time_min,
    late_min: r.late_min,
    record_late: r.record_late === 1,
    code_required: r.code_required === 1,
    radius_m: r.radius_m,
    center:
      r.center_lat !== null && r.center_lng !== null ? { lat: r.center_lat, lng: r.center_lng, accuracy_m: r.center_accuracy_m } : null,
    scheduled_open_at: r.scheduled_open_at,
    schedule_id: r.schedule_id,
    opened_at: r.opened_at,
    on_time_until: r.opened_at === null ? null : r.opened_at + r.on_time_min * 60_000,
    closes_at: r.closes_at,
    closed_at: r.closed_at,
    close_reason: r.close_reason,
    record_count: r.record_count,
    show_on_home: r.show_on_home === 1,
    rev: r.rev,
    created_at: r.created_at,
  };
}

/**
 * GET /me/home (SDD §22.10): sheets open for check-in in the given courses, newest first. In student courses a
 * sheet whose teacher unticked `show_on_home` is left out (students find it inside the course); staff courses
 * list every open sheet (the teacher's own reminder).
 */
export function openSheetsStmt(
  env: Env,
  courseIds: readonly string[],
  staffCourseIds: readonly string[],
  limit: number,
): D1PreparedStatement {
  return env.DB.prepare(
    `SELECT id, course_id, title, status, opened_at, closes_at FROM attendance_sessions
      WHERE course_id IN (SELECT value FROM json_each(?1)) AND status = 'open' AND deleted_at IS NULL
        AND (show_on_home = 1 OR course_id IN (SELECT value FROM json_each(?2)))
      ORDER BY opened_at DESC, id DESC LIMIT ?3`,
  ).bind(JSON.stringify(courseIds), JSON.stringify(staffCourseIds), limit);
}

export async function getAttendance(env: Env, id: string): Promise<AttendanceRow | null> {
  return env.DB.prepare(`SELECT * FROM attendance_sessions WHERE id = ? AND deleted_at IS NULL`).bind(id).first<AttendanceRow>();
}

export async function attendanceCourseId(env: Env, id: string): Promise<string | null> {
  return (await getAttendance(env, id))?.course_id ?? null;
}

async function mustGet(env: Env, id: string): Promise<AttendanceRow> {
  const row = await getAttendance(env, id);
  if (row === null) throw new AppError('common.errNotFound');
  return row;
}

function taipeiDate(ms: number): string {
  return new Date(ms + 8 * 3_600_000).toISOString().slice(0, 10);
}

function defaultTitle(ms: number): string {
  return new Date(ms + 8 * 3_600_000).toISOString().slice(0, 16).replace('T', ' ');
}

/** Current class session (one open per course; SDD §8.3 class_sessions). */
export async function ensureClassSession(env: Env, courseId: string): Promise<string> {
  const find = () =>
    env.DB.prepare(`SELECT id FROM class_sessions WHERE course_id = ? AND ended_at IS NULL`).bind(courseId).first<{ id: string }>();
  const existing = await find();
  if (existing) return existing.id;
  const t = now();
  await env.DB.prepare(`INSERT INTO class_sessions (id, course_id, date, started_at) VALUES (?, ?, ?, ?) ON CONFLICT DO NOTHING`)
    .bind(uuidv7(), courseId, taipeiDate(t), t)
    .run();
  const created = await find();
  if (!created) throw new AppError('common.errInternal');
  return created.id;
}

async function rosterCount(env: Env, courseId: string): Promise<number> {
  const r = await env.DB.prepare(
    `SELECT COUNT(*) AS n FROM course_members WHERE course_id = ? AND course_role = 'student' AND status = 'active'`,
  )
    .bind(courseId)
    .first<{ n: number }>();
  return r?.n ?? 0;
}

async function liveSessionExists(env: Env, courseId: string): Promise<boolean> {
  const r = await env.DB.prepare(
    `SELECT 1 AS x FROM attendance_sessions WHERE course_id = ? AND status IN ('open', 'closing', 'flushing', 'flush_failed') LIMIT 1`,
  )
    .bind(courseId)
    .first();
  return r !== null;
}

// ── create (T-ATT-01～04) ───────────────────────────────
export interface CreateInput {
  mode: 'manual' | 'quick' | 'gps';
  title?: string | undefined;
  on_time_min: number;
  late_min: number;
  record_late: boolean;
  code_required: boolean;
  radius_m?: number | undefined;
  center?: { lat: number; lng: number; accuracy_m: number } | undefined;
  open: boolean;
  show_on_home: boolean;
}

export async function createAttendance(env: Env, courseId: string, actorId: string, input: CreateInput, meta: RequestMeta) {
  const openNow = input.mode !== 'manual' && input.open;
  if (openNow && (await liveSessionExists(env, courseId))) throw new AppError('attendance.errAnotherOpen');
  const id = uuidv7();
  const t = now();
  const manual = input.mode === 'manual';
  await env.DB.batch([
    env.DB.prepare(
      `INSERT INTO attendance_sessions (id, course_id, title, mode, status, on_time_min, late_min, record_late, code_required, radius_m, status_changed_at,
                                        opened_at, closed_at, flushed_at, show_on_home, created_by, created_at)
       VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`,
    ).bind(
      id,
      courseId,
      input.title ?? defaultTitle(t),
      input.mode,
      manual ? 'closed' : 'scheduled',
      input.on_time_min,
      input.late_min,
      Number(input.record_late),
      Number(!manual && input.code_required),
      input.radius_m ?? POLICY.ATT_GPS_RADIUS_M,
      t,
      manual ? t : null,
      manual ? t : null,
      manual ? t : null, // manual sheets never pass through the DO (SDD §10.3.8)
      Number(input.show_on_home),
      actorId,
      t,
    ),
    // Whole class starts as absent, rev 0 (SDD §10.3.8).
    env.DB.prepare(
      `INSERT INTO attendance_records (attendance_id, user_id, status, source, updated_at, rev)
       SELECT ?, user_id, 'absent', 'system', ?, 0 FROM course_members WHERE course_id = ? AND course_role = 'student' AND status = 'active'`,
    ).bind(id, t, courseId),
    ...(manual ? [bumpStatsRevStmt(env, courseId)] : []),
    auditStmt(env, {
      actorId,
      courseId,
      action: 'attendance.create',
      targetType: 'attendance',
      targetId: id,
      details: { mode: input.mode },
      ...meta,
    }),
  ]);
  if (openNow) await openAttendance(env, id, { center: input.center, radius_m: input.radius_m });
  return toAttendanceJson(await mustGet(env, id));
}

export async function openAttendance(
  env: Env,
  id: string,
  input: { center?: { lat: number; lng: number; accuracy_m: number } | undefined; radius_m?: number | undefined },
) {
  const row = await mustGet(env, id);
  if ((LIVE_STATUSES as readonly string[]).includes(row.status) || row.status === 'closed') {
    if (row.status === 'open') return toAttendanceJson(row); // already open → 200
    throw new AppError('attendance.errClosed');
  }
  if (row.status !== 'scheduled' || row.mode === 'manual') throw new AppError('attendance.errNotOpenable');
  // Scheduled GPS sheets carry the schedule's fixed centre (T-ATT-09); an explicit centre always wins.
  const center =
    input.center ??
    (row.center_lat !== null && row.center_lng !== null
      ? { lat: row.center_lat, lng: row.center_lng, accuracy_m: row.center_accuracy_m ?? 0 }
      : undefined);
  if (row.mode === 'gps' && center === undefined)
    throw new AppError('common.errValidation', { extra: { fields: { center: 'attendance.validation.centerRequired' } } });
  // Sheets created ahead of time (schedules, open:false) take the roster as it is now: add `absent` rows for
  // students who joined since, drop untouched rows of students who left (SDD §10.3.8 class-wide defaults).
  const t = now();
  await env.DB.batch([
    env.DB.prepare(
      `INSERT INTO attendance_records (attendance_id, user_id, status, source, updated_at, rev)
       SELECT ?1, user_id, 'absent', 'system', ?3, 0 FROM course_members WHERE course_id = ?2 AND course_role = 'student' AND status = 'active'
       ON CONFLICT DO NOTHING`,
    ).bind(id, row.course_id, t),
    env.DB.prepare(
      `DELETE FROM attendance_records WHERE attendance_id = ?1 AND rev = 0
          AND user_id NOT IN (SELECT user_id FROM course_members WHERE course_id = ?2 AND course_role = 'student' AND status = 'active')
          AND EXISTS (SELECT 1 FROM attendance_sessions WHERE id = ?1 AND status = 'scheduled')`,
    ).bind(id, row.course_id),
  ]);
  const classSessionId = await ensureClassSession(env, row.course_id);
  unwrap(
    await liveStub(env, row.course_id).openAttendance({
      courseId: row.course_id,
      attendanceId: id,
      title: row.title,
      mode: row.mode,
      onTimeMin: row.on_time_min,
      lateMin: row.late_min,
      recordLate: row.record_late === 1,
      codeRequired: row.code_required === 1,
      radiusM: input.radius_m ?? row.radius_m,
      center: row.mode === 'gps' ? (center ?? null) : null,
      rosterCount: await rosterCount(env, row.course_id),
      classSessionId,
    }),
  );
  // No push: attendance never notifies (D-18); students see it on Home (show_on_home) or inside the course.
  return toAttendanceJson(await mustGet(env, id));
}

export async function closeAttendance(env: Env, id: string): Promise<{ status: string; closed_at: number | null }> {
  const row = await mustGet(env, id);
  if (row.status === 'scheduled' || row.status === 'cancelled') throw new AppError('attendance.errNotStarted');
  if (row.status === 'closed') return { status: 'closed', closed_at: row.closed_at };
  // open → DO starts closing; closing or later → DO reports its current phase (idempotent; SDD §9.2).
  return unwrap(await liveStub(env, row.course_id).closeAttendance({ courseId: row.course_id, attendanceId: id, reason: 'manual' }));
}

export async function readAttendance(env: Env, id: string) {
  return toAttendanceJson(await mustGet(env, id));
}

/**
 * PATCH /attendance/{atid}. Window/mode settings are editable only while `scheduled`; `show_on_home` alone may be
 * toggled in any status (also while open, SDD §22.10) and then `rev` is optional (a plain switch, last write wins).
 */
export async function updateAttendance(
  env: Env,
  id: string,
  input: {
    rev?: number | undefined;
    title?: string | undefined;
    on_time_min?: number | undefined;
    late_min?: number | undefined;
    record_late?: boolean | undefined;
    code_required?: boolean | undefined;
    radius_m?: number | undefined;
    show_on_home?: boolean | undefined;
  },
) {
  const row = await mustGet(env, id);
  const settings =
    input.title !== undefined ||
    input.on_time_min !== undefined ||
    input.late_min !== undefined ||
    input.record_late !== undefined ||
    input.code_required !== undefined ||
    input.radius_m !== undefined;
  if (settings && row.status !== 'scheduled') throw new AppError('attendance.errNotEditable');
  const onTime = input.on_time_min ?? row.on_time_min;
  const late = input.late_min ?? row.late_min;
  if (settings && (onTime + late < 1 || onTime + late > POLICY.ATT_WINDOW_MAX_MIN))
    throw new AppError('common.errValidation', { extra: { fields: { late_min: 'attendance.validation.windowRange' } } });
  const updated = await env.DB.prepare(
    `UPDATE attendance_sessions SET title = ?1, on_time_min = ?2, late_min = ?3, record_late = ?4, code_required = ?5, radius_m = ?6,
            show_on_home = ?7, rev = rev + 1
      WHERE id = ?8 AND deleted_at IS NULL AND (?9 IS NULL OR rev = ?9) AND (?10 = 0 OR status = 'scheduled') RETURNING *`,
  )
    .bind(
      input.title ?? row.title,
      onTime,
      late,
      input.record_late === undefined ? row.record_late : Number(input.record_late),
      input.code_required === undefined ? row.code_required : Number(input.code_required),
      input.radius_m ?? row.radius_m,
      input.show_on_home === undefined ? row.show_on_home : Number(input.show_on_home),
      id,
      input.rev ?? null,
      Number(settings),
    )
    .first<AttendanceRow>();
  if (updated === null) {
    const cur = await mustGet(env, id);
    if (settings && cur.status !== 'scheduled') throw new AppError('attendance.errNotEditable');
    throw new AppError('common.errConflict', { extra: { current_rev: cur.rev } });
  }
  return toAttendanceJson(updated);
}

export async function deleteAttendance(env: Env, id: string, actorId: string, meta: RequestMeta): Promise<void> {
  const row = await mustGet(env, id);
  if ((LIVE_STATUSES as readonly string[]).includes(row.status)) throw new AppError('attendance.errSettling');
  const t = now();
  const stmts =
    row.status === 'scheduled'
      ? [
          env.DB.prepare(
            `UPDATE attendance_sessions SET status = 'cancelled', status_changed_at = ?, deleted_at = ? WHERE id = ? AND status = 'scheduled'`,
          ).bind(t, t, id),
        ]
      : [
          env.DB.prepare(`UPDATE attendance_sessions SET deleted_at = ? WHERE id = ? AND deleted_at IS NULL`).bind(t, id),
          ...(row.status === 'closed' ? [bumpStatsRevStmt(env, row.course_id)] : []),
        ];
  await env.DB.batch([
    ...stmts,
    auditStmt(env, { actorId, courseId: row.course_id, action: 'attendance.delete', targetType: 'attendance', targetId: id, ...meta }),
  ]);
}

export async function listAttendance(
  env: Env,
  courseId: string,
  q: { cursor?: Cursor | undefined; limit: number },
): Promise<Page<ReturnType<typeof toAttendanceJson>>> {
  const { results } = await env.DB.prepare(
    `SELECT * FROM attendance_sessions WHERE course_id = ?1 AND deleted_at IS NULL ${q.cursor ? 'AND (created_at < ?3 OR (created_at = ?3 AND id < ?4))' : ''}
      ORDER BY created_at DESC, id DESC LIMIT ?2`,
  )
    .bind(courseId, q.limit + 1, ...(q.cursor ? [q.cursor.k, q.cursor.id] : []))
    .all<AttendanceRow>();
  return toPage(results, q.limit, (r) => r.created_at, toAttendanceJson);
}

// ── records (T-ATT-02, T-ATT-05, T-ATT-06) ──────────────
interface RecordRow {
  id: string;
  user_id: string;
  display_name: string;
  student_no: string | null;
  seat_no: number | null;
  status: string;
  leave_type: string | null;
  checked_in_at: number | null;
  source: string;
  lat: number | null;
  lng: number | null;
  accuracy_m: number | null;
  distance_m: number | null;
  gps_flag: string;
  rev: number;
}

export function toRecordJson(r: RecordRow) {
  return {
    user_id: r.user_id,
    display_name: r.display_name,
    student_no: r.student_no,
    seat_no: r.seat_no,
    status: r.status,
    leave_type: r.leave_type,
    checked_in_at: r.checked_in_at,
    source: r.source,
    gps: r.lat === null ? null : { lat: r.lat, lng: r.lng, accuracy_m: r.accuracy_m, distance_m: r.distance_m },
    gps_flag: r.gps_flag,
    rev: r.rev,
  };
}

export async function listRecords(env: Env, id: string, q: { cursor?: Cursor | undefined; limit: number }) {
  const row = await mustGet(env, id);
  // Order by seat (NULL seats last via 1e9), user id tiebreak.
  const key = 'COALESCE(cm.seat_no, 1000000000)';
  const { results } = await env.DB.prepare(
    `SELECT ar.user_id AS id, ar.user_id, u.display_name, cm.student_no, cm.seat_no, ar.status, ar.leave_type, ar.checked_in_at, ar.source,
            ar.lat, ar.lng, ar.accuracy_m, ar.distance_m, ar.gps_flag, ar.rev
       FROM attendance_records ar JOIN users u ON u.id = ar.user_id
       LEFT JOIN course_members cm ON cm.course_id = ?1 AND cm.user_id = ar.user_id
      WHERE ar.attendance_id = ?2 ${q.cursor ? `AND (${key} > ?4 OR (${key} = ?4 AND ar.user_id > ?5))` : ''}
      ORDER BY ${key}, ar.user_id LIMIT ?3`,
  )
    .bind(row.course_id, id, q.limit + 1, ...(q.cursor ? [q.cursor.k, q.cursor.id] : []))
    .all<RecordRow>();

  let phase: string = row.status;
  let counts: Record<string, number> | null = null;
  if ((LIVE_STATUSES as readonly string[]).includes(row.status)) {
    const page = results.slice(0, q.limit);
    const live = unwrap(
      await liveStub(env, row.course_id).readAttendance({ courseId: row.course_id, attendanceId: id, userIds: page.map((r) => r.user_id) }),
    );
    if (live.gone) {
      console.error(JSON.stringify({ level: 'error', msg: 'live.statusLag', attendance_id: id, d1_status: row.status }));
    } else {
      phase = live.phase;
      counts = live.counts;
      const byUser = new Map(live.records.map((r) => [r.user_id, r]));
      for (const r of results) {
        const o = byUser.get(r.user_id);
        if (o)
          Object.assign(r, {
            status: o.status,
            leave_type: o.leave_type,
            checked_in_at: o.checked_in_at,
            source: o.source,
            lat: o.lat,
            lng: o.lng,
            accuracy_m: o.accuracy_m,
            distance_m: o.distance_m,
            gps_flag: o.gps_flag,
            rev: o.rev,
          });
      }
    }
  }
  return {
    ...toPage(results, q.limit, (r) => r.seat_no ?? 1_000_000_000, toRecordJson),
    phase,
    counts,
    source: counts === null ? 'd1' : 'live',
  };
}

export async function patchRecord(
  env: Env,
  id: string,
  userId: string,
  actor: Actor,
  input: {
    rev: number;
    status?: 'on_time' | 'late' | 'absent' | 'leave' | undefined;
    leave_type?: string | null | undefined;
    gps_flag?: 'confirmed' | undefined;
  },
  meta: RequestMeta,
) {
  const row = await mustGet(env, id);
  if (row.status === 'scheduled' || row.status === 'cancelled') throw new AppError('attendance.errNotStarted');
  if (SETTLING.includes(row.status)) throw new AppError('attendance.errSettling');
  if (row.status === 'open') {
    const rec = unwrap(
      await liveStub(env, row.course_id).overrideAttendance({
        courseId: row.course_id,
        attendanceId: id,
        userId,
        expectedRev: input.rev,
        ...(input.status !== undefined ? { status: input.status } : {}),
        ...(input.leave_type !== undefined ? { leaveType: input.leave_type } : {}),
        ...(input.gps_flag !== undefined ? { gpsFlag: input.gps_flag } : {}),
        actor,
      }),
    );
    return { ...rec, source_of_truth: 'live' as const };
  }
  // closed: write D1 directly and bump stats_rev (SDD §10.3.8).
  const t = now();
  const updated = await env.DB.prepare(
    `UPDATE attendance_records
        SET status = COALESCE(?1, status),
            leave_type = CASE WHEN COALESCE(?1, status) = 'leave' THEN COALESCE(?2, leave_type) ELSE NULL END,
            gps_flag = COALESCE(?3, gps_flag),
            checked_in_at = CASE WHEN COALESCE(?1, status) IN ('on_time', 'late') THEN COALESCE(checked_in_at, ?4) ELSE checked_in_at END,
            source = 'staff', updated_by = ?5, updated_at = ?4, rev = rev + 1
      WHERE attendance_id = ?6 AND user_id = ?7 AND rev = ?8 RETURNING *`,
  )
    .bind(input.status ?? null, input.leave_type ?? null, input.gps_flag ?? null, t, actor.userId, id, userId, input.rev)
    .first<{ user_id: string; status: string; leave_type: string | null; gps_flag: string; rev: number; checked_in_at: number | null }>();
  if (updated === null) {
    const cur = await env.DB.prepare(`SELECT rev FROM attendance_records WHERE attendance_id = ? AND user_id = ?`)
      .bind(id, userId)
      .first<{ rev: number }>();
    if (cur === null) throw new AppError('common.errNotFound');
    throw new AppError('common.errConflict', { extra: { current_rev: cur.rev } });
  }
  await env.DB.batch([
    bumpStatsRevStmt(env, row.course_id),
    auditStmt(env, {
      actorId: actor.userId,
      courseId: row.course_id,
      action: 'attendance.override',
      targetType: 'user',
      targetId: userId,
      details: { attendance_id: id, status: updated.status, gps_flag: updated.gps_flag },
      ...meta,
    }),
  ]);
  return { ...updated, source_of_truth: 'd1' as const };
}

// ── check-in (S-ATT-01, S-ATT-02) ───────────────────────
export async function checkIn(
  env: Env,
  id: string,
  actor: Actor,
  input: {
    lat?: number | undefined;
    lng?: number | undefined;
    accuracy_m?: number | undefined;
    code?: string | undefined;
    device_id?: string | undefined;
  },
  idemKey: string,
) {
  const row = await mustGet(env, id);
  if (row.code_required === 1) {
    const guard = outcomeGuard(env, 'attend-code-fail', POLICY.ATTEND_CODE_FAIL_LIMIT, actor.userId);
    await guard.check();
    if (input.code === undefined || !(await verifyAttendCode(env.SECRET_KEY, id, input.code, now()))) {
      await guard.fail();
      throw new AppError('attendance.errCodeInvalid');
    }
  }
  const geo =
    input.lat !== undefined && input.lng !== undefined
      ? { lat: input.lat, lng: input.lng, accuracy_m: input.accuracy_m ?? POLICY.ATT_GPS_MAX_ACCURACY_M + 1 }
      : undefined;
  // The code is excluded from the hash: it legitimately differs on a retry across a 30 s rotation.
  const bodyHash = await sha256Hex(
    JSON.stringify({
      lat: input.lat ?? null,
      lng: input.lng ?? null,
      accuracy_m: input.accuracy_m ?? null,
      device_id: input.device_id ?? null,
    }),
  );
  return unwrap(
    await liveStub(env, row.course_id).checkIn({
      courseId: row.course_id,
      attendanceId: id,
      actor,
      ...(geo ? { geo } : {}),
      deviceId: input.device_id ?? null,
      idemKey,
      bodyHash,
    }),
  );
}

export async function currentCode(env: Env, id: string): Promise<{ code: string; expires_in_ms: number }> {
  const row = await mustGet(env, id);
  if (row.code_required !== 1 || row.status !== 'open') throw new AppError('attendance.errCodeNotEnabled');
  const t = now();
  return { code: await attendCode(env.SECRET_KEY, id, codeStep(t)), expires_in_ms: codeExpiresInMs(t) };
}

// ── GPS map review (T-ATT-08) ───────────────────────────
/**
 * Every check-in that carries coordinates, in one response (a map needs all pins at once; at most ROSTER_MAX).
 * Live sheets overlay the DO's records like listRecords(). After ATT_GPS_RETENTION_DAYS the coordinates are
 * purged and `purged` is true.
 */
export async function listLocations(env: Env, id: string) {
  const row = await mustGet(env, id);
  const { results } = await env.DB.prepare(
    `SELECT ar.user_id AS id, ar.user_id, u.display_name, cm.student_no, cm.seat_no, ar.status, ar.leave_type, ar.checked_in_at, ar.source,
            ar.lat, ar.lng, ar.accuracy_m, ar.distance_m, ar.gps_flag, ar.rev
       FROM attendance_records ar JOIN users u ON u.id = ar.user_id
       LEFT JOIN course_members cm ON cm.course_id = ?1 AND cm.user_id = ar.user_id
      WHERE ar.attendance_id = ?2
      ORDER BY COALESCE(cm.seat_no, 1000000000), ar.user_id`,
  )
    .bind(row.course_id, id)
    .all<RecordRow>();
  let phase: string = row.status;
  if ((LIVE_STATUSES as readonly string[]).includes(row.status)) {
    const live = unwrap(await liveStub(env, row.course_id).readAttendance({ courseId: row.course_id, attendanceId: id }));
    if (!live.gone) {
      phase = live.phase;
      const byUser = new Map(live.records.map((r) => [r.user_id, r]));
      for (const r of results) {
        const o = byUser.get(r.user_id);
        if (o)
          Object.assign(r, {
            status: o.status,
            checked_in_at: o.checked_in_at,
            lat: o.lat,
            lng: o.lng,
            accuracy_m: o.accuracy_m,
            distance_m: o.distance_m,
            gps_flag: o.gps_flag,
            rev: o.rev,
          });
      }
    }
  }
  return {
    attendance_id: row.id,
    mode: row.mode,
    phase,
    radius_m: row.radius_m,
    center:
      row.center_lat !== null && row.center_lng !== null
        ? { lat: row.center_lat, lng: row.center_lng, accuracy_m: row.center_accuracy_m }
        : null,
    purged: row.coords_purged_at !== null,
    results: results
      .filter((r) => r.lat !== null && r.lng !== null)
      .map((r) => ({
        user_id: r.user_id,
        display_name: r.display_name,
        student_no: r.student_no,
        seat_no: r.seat_no,
        status: r.status,
        checked_in_at: r.checked_in_at,
        lat: r.lat as number,
        lng: r.lng as number,
        accuracy_m: r.accuracy_m,
        distance_m: r.distance_m,
        gps_flag: r.gps_flag,
        rev: r.rev,
      })),
  };
}

// ── coordinate retention (ATT_GPS_RETENTION_DAYS, R-14) ─
/**
 * Clears check-in and centre coordinates of closed sheets in courses whose most recent attendance closed more
 * than ATT_GPS_RETENTION_DAYS ago ("課程最後一次點名後 30 天"). Statuses and flags stay. At most
 * CRON_BATCH_LIMIT sheets per run; `backlog` says more remain.
 */
export async function purgeAttendanceCoords(env: Env): Promise<{ sheets: number; backlog: boolean }> {
  const cutoff = now() - POLICY.ATT_GPS_RETENTION_DAYS * 86_400_000;
  const { results } = await env.DB.prepare(
    `SELECT s.id FROM attendance_sessions s
      WHERE s.status = 'closed' AND s.coords_purged_at IS NULL
        AND NOT EXISTS (SELECT 1 FROM attendance_sessions x WHERE x.course_id = s.course_id AND x.status <> 'cancelled' AND x.deleted_at IS NULL
                          AND (x.status <> 'closed' OR COALESCE(x.closed_at, x.flushed_at, x.created_at) >= ?1)
                          AND x.status <> 'scheduled')
      LIMIT ?2`,
  )
    .bind(cutoff, POLICY.CRON_BATCH_LIMIT + 1)
    .all<{ id: string }>();
  const ids = results.slice(0, POLICY.CRON_BATCH_LIMIT).map((r) => r.id);
  if (ids.length > 0) {
    const json = JSON.stringify(ids);
    const t = now();
    await env.DB.batch([
      env.DB.prepare(
        `UPDATE attendance_records SET lat = NULL, lng = NULL, accuracy_m = NULL, distance_m = NULL
          WHERE attendance_id IN (SELECT value FROM json_each(?)) AND (lat IS NOT NULL OR lng IS NOT NULL OR distance_m IS NOT NULL)`,
      ).bind(json),
      env.DB.prepare(
        `UPDATE attendance_sessions SET center_lat = NULL, center_lng = NULL, center_accuracy_m = NULL, coords_purged_at = ?
          WHERE id IN (SELECT value FROM json_each(?)) AND status = 'closed' AND coords_purged_at IS NULL`,
      ).bind(t, json),
    ]);
  }
  return { sheets: ids.length, backlog: results.length > POLICY.CRON_BATCH_LIMIT };
}
