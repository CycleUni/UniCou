/**
 * Scheduled attendance (T-ATT-09; SDD §8.3 attendance_schedules, §10.5, §11.2). Creating a schedule expands it
 * at once into `scheduled` attendance_sessions (≤ ATT_SCHEDULE_MAX_SESSIONS); the per-minute cron
 * (jobs/scheduledAttendance.ts) opens each one through the CourseLive DO exactly like a manual open. Deleting a
 * schedule cancels only the sheets that have not started; opened or settled sheets keep their records.
 */
import type { Env } from '../../env';
import { AppError } from '../../lib/errors';
import { uuidv7 } from '../../lib/ids';
import { POLICY } from '../../lib/policy';
import { now } from '../../lib/time';
import { auditStmt, type RequestMeta } from '../admin/audit';

export interface ScheduleInput {
  mode: 'quick' | 'gps';
  start_date: string;
  end_date: string;
  /** 0 = Sunday … 6 = Saturday (stored as the bitmask Σ 1 << d). */
  weekdays: number[];
  time_of_day: string;
  timezone: string;
  on_time_min: number;
  late_min: number;
  record_late: boolean;
  radius_m?: number | undefined;
  center?: { lat: number; lng: number; accuracy_m: number } | undefined;
  show_on_home: boolean;
}

interface ScheduleRow {
  id: string;
  course_id: string;
  mode: 'quick' | 'gps';
  start_date: string;
  end_date: string;
  weekdays: number;
  time_of_day: string;
  timezone: string;
  on_time_min: number;
  late_min: number;
  record_late: number;
  radius_m: number;
  center_lat: number | null;
  center_lng: number | null;
  center_accuracy_m: number | null;
  show_on_home: number;
  created_by: string;
  created_at: number;
}

interface ScheduleCounts {
  scheduled: number;
  started: number;
  cancelled: number;
  next_open_at: number | null;
}

const NO_COUNTS: ScheduleCounts = { scheduled: 0, started: 0, cancelled: 0, next_open_at: null };

function toScheduleJson(r: ScheduleRow, counts: ScheduleCounts) {
  return {
    id: r.id,
    course_id: r.course_id,
    mode: r.mode,
    start_date: r.start_date,
    end_date: r.end_date,
    weekdays: [0, 1, 2, 3, 4, 5, 6].filter((d) => (r.weekdays & (1 << d)) !== 0),
    time_of_day: r.time_of_day,
    timezone: r.timezone,
    on_time_min: r.on_time_min,
    late_min: r.late_min,
    record_late: r.record_late === 1,
    radius_m: r.radius_m,
    center:
      r.center_lat !== null && r.center_lng !== null ? { lat: r.center_lat, lng: r.center_lng, accuracy_m: r.center_accuracy_m } : null,
    show_on_home: r.show_on_home === 1,
    sessions: { scheduled: counts.scheduled, started: counts.started, cancelled: counts.cancelled },
    next_open_at: counts.next_open_at,
    created_at: r.created_at,
  };
}

// ── time zones ──────────────────────────────────────────
/** Offset (ms) of `tz` from UTC at instant `ms`. */
function tzOffset(tz: string, ms: number): number {
  const parts = new Intl.DateTimeFormat('en-US', {
    timeZone: tz,
    hourCycle: 'h23',
    year: 'numeric',
    month: '2-digit',
    day: '2-digit',
    hour: '2-digit',
    minute: '2-digit',
    second: '2-digit',
  }).formatToParts(new Date(ms));
  const n = (t: string) => Number(parts.find((p) => p.type === t)?.value ?? 0);
  return Date.UTC(n('year'), n('month') - 1, n('day'), n('hour'), n('minute'), n('second')) - Math.floor(ms / 1000) * 1000;
}

/** Wall-clock `date time` in `tz` → epoch ms (DST-safe: re-check the offset at the candidate instant). */
export function zonedTime(date: string, time: string, tz: string): number {
  const [y = 0, m = 1, d = 1] = date.split('-').map(Number);
  const [hh = 0, mm = 0] = time.split(':').map(Number);
  const wall = Date.UTC(y, m - 1, d, hh, mm);
  const first = wall - tzOffset(tz, wall);
  const second = wall - tzOffset(tz, first);
  return second;
}

/** Every `YYYY-MM-DD` from start to end (inclusive) whose weekday is in the mask. */
export function expandDates(start: string, end: string, mask: number): string[] {
  const out: string[] = [];
  const endMs = Date.parse(`${end}T00:00:00Z`);
  for (let t = Date.parse(`${start}T00:00:00Z`); t <= endMs; t += 86_400_000) {
    if ((mask & (1 << new Date(t).getUTCDay())) !== 0) out.push(new Date(t).toISOString().slice(0, 10));
  }
  return out;
}

const invalid = (field: string, key: string, extra: Record<string, unknown> = {}) =>
  new AppError('common.errValidation', { extra: { fields: { [field]: key }, ...extra } });

// ── CRUD ────────────────────────────────────────────────
export async function scheduleCourseId(env: Env, sid: string): Promise<string | null> {
  const r = await env.DB.prepare(`SELECT course_id FROM attendance_schedules WHERE id = ? AND deleted_at IS NULL`)
    .bind(sid)
    .first<{ course_id: string }>();
  return r?.course_id ?? null;
}

async function countsFor(env: Env, courseId: string): Promise<Map<string, ScheduleCounts>> {
  const { results } = await env.DB.prepare(
    `SELECT schedule_id,
            SUM(status = 'scheduled') AS scheduled,
            SUM(status NOT IN ('scheduled', 'cancelled')) AS started,
            SUM(status = 'cancelled') AS cancelled,
            MIN(CASE WHEN status = 'scheduled' THEN scheduled_open_at END) AS next_open_at
       FROM attendance_sessions WHERE course_id = ? AND schedule_id IS NOT NULL GROUP BY schedule_id`,
  )
    .bind(courseId)
    .all<ScheduleCounts & { schedule_id: string }>();
  return new Map(results.map((r) => [r.schedule_id, r]));
}

export async function listSchedules(env: Env, courseId: string) {
  const [{ results }, counts] = await Promise.all([
    env.DB.prepare(`SELECT * FROM attendance_schedules WHERE course_id = ? AND deleted_at IS NULL ORDER BY created_at DESC, id DESC`)
      .bind(courseId)
      .all<ScheduleRow>(),
    countsFor(env, courseId),
  ]);
  return { results: results.map((r) => toScheduleJson(r, counts.get(r.id) ?? NO_COUNTS)) };
}

export async function createSchedule(env: Env, courseId: string, actorId: string, input: ScheduleInput, meta: RequestMeta) {
  const mask = input.weekdays.reduce((m, d) => m | (1 << d), 0);
  const t = now();
  const times = expandDates(input.start_date, input.end_date, mask)
    .map((date) => ({ date, at: zonedTime(date, input.time_of_day, input.timezone) }))
    .filter((x) => x.at > t); // occurrences already past are skipped
  if (times.length === 0) throw invalid('start_date', 'attendance.validation.scheduleEmpty');
  if (times.length > POLICY.ATT_SCHEDULE_MAX_SESSIONS)
    throw invalid('end_date', 'attendance.validation.scheduleTooMany', { max_sessions: POLICY.ATT_SCHEDULE_MAX_SESSIONS });

  const id = uuidv7();
  const radius = input.radius_m ?? POLICY.ATT_GPS_RADIUS_M;
  const center = input.mode === 'gps' ? (input.center ?? null) : null;
  const sessions = times.map((x) => ({ id: uuidv7(), title: `${x.date} ${input.time_of_day}`, at: x.at }));
  await env.DB.batch([
    env.DB.prepare(
      `INSERT INTO attendance_schedules (id, course_id, mode, start_date, end_date, weekdays, time_of_day, timezone, on_time_min, late_min, record_late,
                                         radius_m, center_lat, center_lng, center_accuracy_m, show_on_home, created_by, created_at)
       VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`,
    ).bind(
      id,
      courseId,
      input.mode,
      input.start_date,
      input.end_date,
      mask,
      input.time_of_day,
      input.timezone,
      input.on_time_min,
      input.late_min,
      Number(input.record_late),
      radius,
      center?.lat ?? null,
      center?.lng ?? null,
      center?.accuracy_m ?? null,
      Number(input.show_on_home),
      actorId,
      t,
    ),
    // Records are not created here: openAttendance() fills the class-wide `absent` rows from the roster at open time.
    env.DB.prepare(
      `INSERT INTO attendance_sessions (id, course_id, title, mode, status, on_time_min, late_min, record_late, code_required, center_lat, center_lng,
                                        center_accuracy_m, radius_m, scheduled_open_at, status_changed_at, schedule_id, show_on_home, created_by, created_at)
       SELECT json_extract(value, '$.id'), ?1, json_extract(value, '$.title'), ?2, 'scheduled', ?3, ?4, ?5, 0, ?6, ?7, ?8, ?9,
              json_extract(value, '$.at'), ?10, ?11, ?14, ?12, ?10
         FROM json_each(?13)`,
    ).bind(
      courseId,
      input.mode,
      input.on_time_min,
      input.late_min,
      Number(input.record_late),
      center?.lat ?? null,
      center?.lng ?? null,
      center?.accuracy_m ?? null,
      radius,
      t,
      id,
      actorId,
      JSON.stringify(sessions),
      Number(input.show_on_home),
    ),
    auditStmt(env, {
      actorId,
      courseId,
      action: 'attendance.schedule.create',
      targetType: 'attendance_schedule',
      targetId: id,
      details: { sessions: sessions.length, mode: input.mode },
      ...meta,
    }),
  ]);
  const row = await env.DB.prepare(`SELECT * FROM attendance_schedules WHERE id = ?`).bind(id).first<ScheduleRow>();
  if (row === null) throw new AppError('common.errInternal');
  return {
    ...toScheduleJson(row, { scheduled: sessions.length, started: 0, cancelled: 0, next_open_at: sessions[0]?.at ?? null }),
    created_sessions: sessions.map((s) => ({ id: s.id, title: s.title, scheduled_open_at: s.at })),
  };
}

/** Soft-deletes the schedule and cancels its not-yet-started sheets (conditional on `scheduled`, so a sheet the cron opens concurrently stays open). */
export async function deleteSchedule(env: Env, sid: string, actorId: string, meta: RequestMeta): Promise<{ cancelled: number }> {
  const courseId = await scheduleCourseId(env, sid);
  if (courseId === null) throw new AppError('common.errNotFound');
  const t = now();
  const [cancel] = await env.DB.batch([
    env.DB.prepare(
      `UPDATE attendance_sessions SET status = 'cancelled', status_changed_at = ?1, deleted_at = ?1 WHERE schedule_id = ?2 AND status = 'scheduled'`,
    ).bind(t, sid),
    env.DB.prepare(`UPDATE attendance_schedules SET deleted_at = ? WHERE id = ? AND deleted_at IS NULL`).bind(t, sid),
    auditStmt(env, { actorId, courseId, action: 'attendance.schedule.delete', targetType: 'attendance_schedule', targetId: sid, ...meta }),
  ]);
  return { cancelled: cancel?.meta.changes ?? 0 };
}
