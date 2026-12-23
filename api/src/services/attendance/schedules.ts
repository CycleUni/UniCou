/**
 * Scheduled attendance (T-ATT-09; SDD §8.3 attendance_schedules, §10.5, §11.2). Creating a schedule expands it
 * at once into `scheduled` attendance_sessions (≤ ATT_SCHEDULE_MAX_SESSIONS). Auto-open is opt-in (SDD §22.17):
 * only while the schedule's `auto_open` is on does the per-minute cron (jobs/scheduledAttendance.ts) open each sheet
 * through the CourseLive DO exactly like a manual open; otherwise the sheets wait for the teacher to open them. Deleting a
 * schedule cancels only the sheets that have not started; opened or settled sheets keep their records.
 */
import { notifyCourseChanged } from '../live/liveClient';
import { and, desc, eq, isNotNull, isNull, ne, sql } from 'drizzle-orm';
import { attendanceSchedules, attendanceSessions, createDb, runBatch, writtenRows } from '../../db';
import type { Env } from '../../env';
import { capped } from '../../lib/caps';
import { AppError } from '../../lib/errors';
import { uuidv7 } from '../../lib/ids';
import { POLICY } from '../../lib/policy';
import { now } from '../../lib/time';
import { auditInsert, type RequestMeta } from '../admin/audit';
import { jsonCol, jsonRows } from '../../lib/sql';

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
  code_required: boolean;
  radius_m?: number | undefined;
  center?: { lat: number; lng: number; accuracy_m: number } | undefined;
  show_on_home: boolean;
  auto_open: boolean;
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
  code_required: number;
  radius_m: number;
  center_lat: number | null;
  center_lng: number | null;
  center_accuracy_m: number | null;
  show_on_home: number;
  auto_open: number;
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

/** A drizzle attendance_schedules row in the original snake_case, 0/1 shape. */
function toScheduleRow(r: typeof attendanceSchedules.$inferSelect): ScheduleRow {
  return {
    id: r.id,
    course_id: r.courseId,
    mode: r.mode,
    start_date: r.startDate,
    end_date: r.endDate,
    weekdays: r.weekdays,
    time_of_day: r.timeOfDay,
    timezone: r.timezone,
    on_time_min: r.onTimeMin,
    late_min: r.lateMin,
    record_late: r.recordLate ? 1 : 0,
    code_required: r.codeRequired ? 1 : 0,
    radius_m: r.radiusM,
    center_lat: r.centerLat,
    center_lng: r.centerLng,
    center_accuracy_m: r.centerAccuracyM,
    show_on_home: r.showOnHome ? 1 : 0,
    auto_open: r.autoOpen ? 1 : 0,
    created_by: r.createdBy,
    created_at: r.createdAt,
  };
}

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
    code_required: r.code_required === 1,
    radius_m: r.radius_m,
    center:
      r.center_lat !== null && r.center_lng !== null ? { lat: r.center_lat, lng: r.center_lng, accuracy_m: r.center_accuracy_m } : null,
    show_on_home: r.show_on_home === 1,
    auto_open: r.auto_open === 1,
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
  const [r] = await createDb(env.UNICOU_DB)
    .select({ course_id: attendanceSchedules.courseId })
    .from(attendanceSchedules)
    .where(and(eq(attendanceSchedules.id, sid), isNull(attendanceSchedules.deletedAt)))
    .limit(1);
  return r?.course_id ?? null;
}

async function countsFor(env: Env, courseId: string): Promise<Map<string, ScheduleCounts>> {
  const s = attendanceSessions;
  const results = await createDb(env.UNICOU_DB)
    .select({
      schedule_id: s.scheduleId,
      scheduled: sql<number>`SUM(CASE WHEN ${s.status} = 'scheduled' THEN 1 ELSE 0 END)`,
      started: sql<number>`SUM(CASE WHEN ${s.status} NOT IN ('scheduled', 'cancelled') THEN 1 ELSE 0 END)`,
      cancelled: sql<number>`SUM(CASE WHEN ${s.status} = 'cancelled' THEN 1 ELSE 0 END)`,
      next_open_at: sql<number | null>`MIN(CASE WHEN ${s.status} = 'scheduled' THEN ${s.scheduledOpenAt} END)`,
    })
    .from(s)
    .where(and(eq(s.courseId, courseId), isNotNull(s.scheduleId)))
    .groupBy(s.scheduleId);
  return new Map(results.map((r) => [r.schedule_id as string, r]));
}

export async function listSchedules(env: Env, courseId: string) {
  const t = attendanceSchedules;
  const [rows, counts] = await Promise.all([
    createDb(env.UNICOU_DB)
      .select()
      .from(t)
      .where(and(eq(t.courseId, courseId), isNull(t.deletedAt)))
      .orderBy(desc(t.createdAt), desc(t.id)),
    countsFor(env, courseId),
  ]);
  return { results: rows.map((r) => toScheduleJson(toScheduleRow(r), counts.get(r.id) ?? NO_COUNTS)) };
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
  const db = createDb(env.UNICOU_DB);
  const ss = attendanceSessions;
  await runBatch(db, [
    db.insert(attendanceSchedules).values({
      id,
      courseId,
      mode: input.mode,
      startDate: input.start_date,
      endDate: input.end_date,
      weekdays: mask,
      timeOfDay: input.time_of_day,
      timezone: input.timezone,
      onTimeMin: input.on_time_min,
      lateMin: input.late_min,
      recordLate: input.record_late,
      codeRequired: input.code_required,
      radiusM: radius,
      centerLat: center?.lat ?? null,
      centerLng: center?.lng ?? null,
      centerAccuracyM: center?.accuracy_m ?? null,
      showOnHome: input.show_on_home,
      autoOpen: input.auto_open,
      createdBy: actorId,
      createdAt: capped('attendance_schedules', t, courseId),
    }),
    // Records are not created here: openAttendance() fills the class-wide `absent` rows from the roster at open time.
    // INSERT … SELECT FROM json_each: as a multi-row VALUES insert, up to ATT_SCHEDULE_MAX_SESSIONS rows would exceed
    // D1's 100-parameter cap. insert().select(sql) lists every column in table order, so the SELECT supplies each one
    // (columns the original left to their DEFAULT get the same default here: record_count 0, rev 0, the rest NULL).
    db.insert(ss).select(
      sql`SELECT ${jsonCol('j', 'id')}, ${courseId}, NULL, ${jsonCol('j', 'title')}, ${input.mode}, 'scheduled',
                 ${input.on_time_min}, ${input.late_min}, ${Number(input.record_late)}, ${Number(input.code_required)}, ${center?.lat ?? null}, ${center?.lng ?? null},
                 ${center?.accuracy_m ?? null}, ${radius}, ${jsonCol('j', 'at')}, NULL, NULL, NULL, NULL, ${t}, NULL, 0, ${id}, 0,
                 ${actorId}, ${capped('attendance_sessions', t, courseId, { extra: sessions.length })}, NULL, NULL, ${Number(input.show_on_home)}
            FROM ${jsonRows(JSON.stringify(sessions), 'j', ['at', 'id', 'title'])}`,
    ),
    auditInsert(db, {
      actorId,
      courseId,
      action: 'attendance.schedule.create',
      targetType: 'attendance_schedule',
      targetId: id,
      details: { sessions: sessions.length, mode: input.mode, auto_open: input.auto_open, code_required: input.code_required },
      ...meta,
    }),
  ]);
  await notifyCourseChanged(env, courseId, { scope: 'attendance', audience: 'both' });
  const [created] = await db.select().from(attendanceSchedules).where(eq(attendanceSchedules.id, id)).limit(1);
  if (!created) throw new AppError('common.errInternal');
  const row = toScheduleRow(created);
  return {
    ...toScheduleJson(row, { scheduled: sessions.length, started: 0, cancelled: 0, next_open_at: sessions[0]?.at ?? null }),
    created_sessions: sessions.map((s) => ({ id: s.id, title: s.title, scheduled_open_at: s.at })),
  };
}

/** PATCH /attendance-schedules/{sid} {auto_open}: turns automatic opening on or off for the sheets not yet opened. */
export async function updateSchedule(env: Env, sid: string, actorId: string, input: { auto_open: boolean }, meta: RequestMeta) {
  const courseId = await scheduleCourseId(env, sid);
  if (courseId === null) throw new AppError('common.errNotFound');
  const db = createDb(env.UNICOU_DB);
  const t = attendanceSchedules;
  const res = await db
    .update(t)
    .set({ autoOpen: input.auto_open })
    .where(and(eq(t.id, sid), isNull(t.deletedAt), ne(t.autoOpen, input.auto_open)));
  if (writtenRows(res) === 1)
    await auditInsert(db, {
      actorId,
      courseId,
      action: 'attendance.schedule.update',
      targetType: 'attendance_schedule',
      targetId: sid,
      details: { auto_open: input.auto_open },
      ...meta,
    });
  await notifyCourseChanged(env, courseId, { scope: 'attendance', audience: 'staff' });
  const [row] = await db.select().from(t).where(eq(t.id, sid)).limit(1);
  if (!row || row.deletedAt !== null) throw new AppError('common.errNotFound');
  return toScheduleJson(toScheduleRow(row), (await countsFor(env, courseId)).get(sid) ?? NO_COUNTS);
}

/** Soft-deletes the schedule and cancels its not-yet-started sheets (conditional on `scheduled`, so a sheet the cron opens concurrently stays open). */
export async function deleteSchedule(env: Env, sid: string, actorId: string, meta: RequestMeta): Promise<{ cancelled: number }> {
  const courseId = await scheduleCourseId(env, sid);
  if (courseId === null) throw new AppError('common.errNotFound');
  const t = now();
  const db = createDb(env.UNICOU_DB);
  const [cancel] = await runBatch(db, [
    db
      .update(attendanceSessions)
      .set({ status: 'cancelled', statusChangedAt: t, deletedAt: t })
      .where(and(eq(attendanceSessions.scheduleId, sid), eq(attendanceSessions.status, 'scheduled'))),
    db
      .update(attendanceSchedules)
      .set({ deletedAt: t })
      .where(and(eq(attendanceSchedules.id, sid), isNull(attendanceSchedules.deletedAt))),
    auditInsert(db, { actorId, courseId, action: 'attendance.schedule.delete', targetType: 'attendance_schedule', targetId: sid, ...meta }),
  ]);
  await notifyCourseChanged(env, courseId, { scope: 'attendance', audience: 'both' });
  return { cancelled: writtenRows(cancel) };
}
