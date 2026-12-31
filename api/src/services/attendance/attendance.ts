/**
 * Attendance (T-ATT-01～07, S-ATT-01～02; SDD §10.3.8, §11.2). D1 holds the sheet and the class-wide
 * `absent` defaults; from `open` until `closed` the CourseLive DO owns every write, and reads of live
 * sheets overlay the DO's records on the D1 page.
 */
import {
  and,
  asc,
  count,
  desc,
  eq,
  exists,
  gt,
  inArray,
  isNotNull,
  isNull,
  lt,
  ne,
  notInArray,
  or,
  sql,
  type SQLWrapper,
} from 'drizzle-orm';
import {
  attendanceRecords,
  attendanceSchedules,
  attendanceSessions,
  classSessions,
  courseMembers,
  courses,
  createDb,
  type Database,
  users,
  runBatch,
} from '../../db';
import { read, readTogether, runRead, type Read } from '../../db/read';
import type { Env } from '../../env';
import { onTimeEnd } from '../../durable-objects/live/policies/checkIn';
import type { Actor } from '../../durable-objects/live/protocol';
import { verifyAttendCode, codeBatch, type CodeSlot } from '../../lib/attendCode';
import { sha256Hex } from '../../lib/crypto';
import { type Cursor, type Page, toPage } from '../../lib/cursor';
import { assertCap, capCount, capped } from '../../lib/caps';
import { AppError } from '../../lib/errors';
import { uuidv7 } from '../../lib/ids';
import { POLICY } from '../../lib/policy';
import { inIds, inList, jsonCol, jsonRows, type Ids } from '../../lib/sql';
import { now } from '../../lib/time';
import { outcomeGuard } from '../../middleware/rateLimit';
import { attendanceDefaultsRead } from '../accounts/prefs';
import { auditInsert, type RequestMeta } from '../admin/audit';
import { localParts } from '../admin/statsTime';
import { changedTargets, liveStub, notifyContent, notifyCourseChanged, unwrap } from '../live/liveClient';
import { auditWhen, oneWrite, oneWriteRow, oneWriteRows, wrote } from '../courses/oneWrite';
import { DEFAULT_REGION, isRegion, regionZone } from '../courses/terms';
import { bumpStatsRev } from '../roster/members';
import { attendanceStmt, toRow, type AttendanceRow } from './row';

export const LIVE_STATUSES = ['open', 'closing', 'flushing', 'flush_failed'] as const;

const activeStudents = (courseId: string) =>
  and(eq(courseMembers.courseId, courseId), eq(courseMembers.courseRole, 'student'), eq(courseMembers.status, 'active'));

/** INSERT … SELECT source: one class-wide `absent` row (rev 0) per active student (all columns, table order). */
function rosterAbsentRows(db: Database, attendanceId: string, courseId: string, t: number) {
  return db
    .select({
      attendanceId: sql<string>`${attendanceId}`.as('attendance_id'),
      userId: courseMembers.userId,
      status: sql<'absent'>`'absent'`.as('status'),
      leaveType: sql<null>`NULL`.as('leave_type'),
      checkedInAt: sql<null>`NULL`.as('checked_in_at'),
      source: sql<'system'>`'system'`.as('source'),
      lat: sql<null>`NULL`.as('lat'),
      lng: sql<null>`NULL`.as('lng'),
      accuracyM: sql<null>`NULL`.as('accuracy_m'),
      distanceM: sql<null>`NULL`.as('distance_m'),
      gpsFlag: sql<'none'>`'none'`.as('gps_flag'),
      deviceId: sql<null>`NULL`.as('device_id'),
      updatedBy: sql<null>`NULL`.as('updated_by'),
      updatedAt: sql<number>`${t}`.as('updated_at'),
      rev: sql<number>`0`.as('rev'),
      mockLocation: sql<null>`NULL`.as('mock_location'),
    })
    .from(courseMembers)
    .where(activeStudents(courseId));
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
    on_time_until: r.opened_at === null ? null : onTimeEnd(r.opened_at + r.on_time_min * 60_000, r.closes_at, r.record_late === 1),
    closes_at: r.closes_at,
    closed_at: r.closed_at,
    close_reason: r.close_reason,
    record_count: r.record_count,
    show_on_home: r.show_on_home === 1,
    rev: r.rev,
    created_at: r.created_at,
  };
}

/** Open attendance sheets across courses, for db.batch (same filter, order and limit). */
export function openSheets(db: Database, courseIds: Ids, staffCourseIds: Ids, limit: number) {
  const s = attendanceSessions;
  return db
    .select({ id: s.id, course_id: s.courseId, title: s.title, status: s.status, opened_at: s.openedAt, closes_at: s.closesAt })
    .from(s)
    .where(
      and(
        inIds(s.courseId, courseIds),
        eq(s.status, 'open'),
        isNull(s.deletedAt),
        or(eq(s.showOnHome, true), inIds(s.courseId, staffCourseIds)),
      ),
    )
    .orderBy(desc(s.openedAt), desc(s.id))
    .limit(limit);
}

export async function getAttendance(env: Env, id: string): Promise<AttendanceRow | null> {
  const [r] = await attendanceStmt(createDb(env.UNICOU_DB), id);
  return r ? toRow(r) : null;
}

/** `known`: the row the sign-in check already read for this path (middleware/firstRead.ts). */
async function mustGet(env: Env, id: string, known?: AttendanceRow): Promise<AttendanceRow> {
  if (known?.id === id) return known;
  const row = await getAttendance(env, id);
  if (row === null) throw new AppError('common.errNotFound');
  return row;
}

function taipeiDate(ms: number): string {
  return new Date(ms + 8 * 3_600_000).toISOString().slice(0, 10);
}

/** `YYYY-MM-DD HH:mm` on the clock of the course's region: everyone in the class reads the same title. */
function defaultTitle(ms: number, region: string | null | undefined): string {
  const p = localParts(ms, regionZone(isRegion(region) ? region : DEFAULT_REGION));
  const two = (n: number) => String(n).padStart(2, '0');
  return `${p.year}-${two(p.month)}-${two(p.day)} ${two(p.hour)}:${two(p.minute)}`;
}

const regionStmt = (db: Database, courseId: string) =>
  db.select({ region: courses.termRegion }).from(courses).where(eq(courses.id, courseId)).limit(1);

/** The open-path reads as statements, so callers can merge them into one round trip (runBatch/mergedSelect). */
const classSessionFind = (db: Database, courseId: string) =>
  db
    .select({ id: classSessions.id })
    .from(classSessions)
    .where(and(eq(classSessions.courseId, courseId), isNull(classSessions.endedAt)))
    .limit(1);
const rosterCountStmt = (db: Database, courseId: string) => db.select({ n: count() }).from(courseMembers).where(activeStudents(courseId));
const liveSessionStmt = (db: Database, courseId: string) =>
  db
    .select({ x: sql<number>`1` })
    .from(attendanceSessions)
    .where(and(eq(attendanceSessions.courseId, courseId), inArray(attendanceSessions.status, [...LIVE_STATUSES])))
    .limit(1);

/** Current class session (one open per course; SDD §8.3 class_sessions). */
export async function ensureClassSession(env: Env, courseId: string): Promise<string> {
  const db = createDb(env.UNICOU_DB);
  const [existing] = await classSessionFind(db, courseId);
  if (existing) return existing.id;
  const id = uuidv7();
  const [made] = await classSessionInsert(db, courseId, id).returning({ id: classSessions.id });
  // Nothing inserted: another request opened it meanwhile.
  const found = made ?? (await classSessionFind(db, courseId))[0];
  if (!found) throw new AppError('common.errInternal');
  return found.id;
}

function classSessionInsert(db: Database, courseId: string, id: string) {
  const t = now();
  return db
    .insert(classSessions)
    .values({ id, courseId, date: taipeiDate(t), startedAt: t })
    .onConflictDoNothing();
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

/** What a new sheet needs to know of the course: another live sheet, the current class session, the roster's size, its region. */
const openStateRead = (db: Database, courseId: string) =>
  read(
    [liveSessionStmt(db, courseId), classSessionFind(db, courseId), rosterCountStmt(db, courseId), regionStmt(db, courseId)],
    ([live, session, roster, course]) => ({
      live: live.length > 0,
      classSessionId: session[0]?.id,
      roster: roster[0]?.n ?? 0,
      region: course[0]?.region,
    }),
  );
type OpenState = ReturnType<ReturnType<typeof openStateRead>['of']>;

/** What POST /courses/{cid}/attendance needs beside the role: the teacher's last choices, and the state of the course. */
export const newSheetRead = (db: Database, courseId: string, userId: string) =>
  readTogether({ defaults: attendanceDefaultsRead(db, userId), open: openStateRead(db, courseId) });

export async function createAttendance(
  env: Env,
  courseId: string,
  actorId: string,
  input: CreateInput,
  meta: RequestMeta,
  /** Read with the sign-in check by the route. */
  known?: OpenState,
) {
  const openNow = input.mode !== 'manual' && input.open;
  const id = uuidv7();
  const t = now();
  const manual = input.mode === 'manual';
  const db = createDb(env.UNICOU_DB);
  // Create+open in as few round trips as the semantics allow: what the open needs comes in one read (the route's own
  // rides the sign-in check), the sheet, its records and a missing class session are written in one, and openAttendance
  // is handed the row as written instead of reading it.
  const state = known ?? (openNow || input.title === undefined ? await runRead(db, openStateRead(db, courseId)) : undefined);
  if (openNow && state?.live) throw new AppError('attendance.errAnotherOpen');
  const pre = openNow ? state : undefined;
  const audit = auditInsert(db, {
    actorId,
    courseId,
    action: 'attendance.create',
    targetType: 'attendance',
    targetId: id,
    details: { mode: input.mode },
    ...meta,
  });
  // Every column, so the row is known without reading it back.
  const values: typeof attendanceSessions.$inferSelect = {
    id,
    courseId,
    classSessionId: null,
    title: input.title ?? defaultTitle(t, state?.region),
    mode: input.mode,
    status: manual ? 'closed' : 'scheduled',
    onTimeMin: input.on_time_min,
    lateMin: input.late_min,
    recordLate: input.record_late,
    codeRequired: !manual && input.code_required,
    centerLat: null,
    centerLng: null,
    centerAccuracyM: null,
    radiusM: input.radius_m ?? POLICY.ATT_GPS_RADIUS_M,
    scheduledOpenAt: null,
    openedAt: manual ? t : null,
    closesAt: null,
    closedAt: manual ? t : null,
    closeReason: null,
    statusChangedAt: t,
    flushedAt: manual ? t : null, // manual sheets never pass through the DO (SDD §10.3.8)
    recordCount: 0,
    scheduleId: null,
    coordsPurgedAt: null,
    showOnHome: input.show_on_home,
    rev: 0,
    createdBy: actorId,
    createdAt: t,
    deletedAt: null,
  };
  const sheet = db.insert(attendanceSessions).values({ ...values, createdAt: capped('attendance_sessions', t, courseId) });
  // Whole class starts as absent, rev 0 (SDD §10.3.8).
  const records = db.insert(attendanceRecords).select(rosterAbsentRows(db, id, courseId, t));
  const newSession = pre !== undefined && pre.classSessionId === undefined ? uuidv7() : undefined;
  const written = await oneWrite(db, [
    sheet,
    records,
    audit,
    ...(manual ? [bumpStatsRev(db, courseId)] : []),
    ...(newSession === undefined ? [] : [classSessionInsert(db, courseId, newSession)]),
  ]);
  // Not inserted when another request opened it meanwhile: openAttendance then reads that one.
  if (pre !== undefined && newSession !== undefined && written.at(-1) === 1) pre.classSessionId = newSession;
  const row = toRow(values);
  if (openNow) {
    const opened = await openAttendance(env, id, { center: input.center, radius_m: input.radius_m }, { row, fresh: true, ...pre });
    await notifyCourseChanged(env, courseId, { scope: 'attendance', audience: 'both', id });
    return opened;
  }
  await notifyCourseChanged(env, courseId, { scope: 'attendance', audience: 'both', id });
  if (manual) await notifyCourseChanged(env, courseId, { scope: 'stats', audience: 'staff' });
  return toAttendanceJson(row);
}

export async function openAttendance(
  env: Env,
  id: string,
  input: {
    center?: { lat: number; lng: number; accuracy_m: number } | undefined;
    radius_m?: number | undefined;
    /** Scheduled opens only: see OpenAttendanceInput.anchorAt. */
    anchorAt?: number | undefined;
  },
  /** Create+open hands over what it already read/wrote, so the open re-reads nothing. */
  known?: { row: AttendanceRow; fresh?: boolean; classSessionId?: string | undefined; roster?: number },
) {
  const row = known?.row ?? (await mustGet(env, id));
  if ((LIVE_STATUSES as readonly string[]).includes(row.status) || row.status === 'closed') {
    if (row.status === 'open') return toAttendanceJson(row); // already open → 200
    throw new AppError('attendance.errClosed');
  }
  if (row.status !== 'scheduled' || row.mode === 'manual') throw new AppError('attendance.errNotOpenable');
  // Scheduled GPS sheets carry the schedule's fixed center (T-ATT-09); an explicit center always wins.
  const center =
    input.center ??
    (row.center_lat !== null && row.center_lng !== null
      ? { lat: row.center_lat, lng: row.center_lng, accuracy_m: row.center_accuracy_m ?? 0 }
      : undefined);
  if (row.mode === 'gps' && center === undefined)
    throw new AppError('common.errValidation', { extra: { fields: { center: 'attendance.validation.centerRequired' } } });
  // Sheets created ahead of time (schedules, open:false) take the roster as it is now: add `absent` rows for
  // students who joined since, drop untouched rows of students who left (SDD §10.3.8 class-wide defaults).
  // A sheet created in this same request already holds exactly that roster, so it skips the sync. The sync
  // and the merged session/roster reads are independent and run in parallel, not in sequence.
  const t = now();
  const db = createDb(env.UNICOU_DB);
  const ar = attendanceRecords;
  const syncRoster = async (): Promise<void> => {
    if (known?.fresh === true) return;
    // One adds rows of active students, the other drops rows of everyone else: never the same row.
    await oneWrite(db, [
      db
        .insert(ar)
        .select(rosterAbsentRows(db, id, row.course_id, t))
        .onConflictDoNothing(),
      db.delete(ar).where(
        and(
          eq(ar.attendanceId, id),
          eq(ar.rev, 0),
          notInArray(ar.userId, db.select({ userId: courseMembers.userId }).from(courseMembers).where(activeStudents(row.course_id))),
          exists(
            db
              .select({ x: sql`1` })
              .from(attendanceSessions)
              .where(and(eq(attendanceSessions.id, id), eq(attendanceSessions.status, 'scheduled'))),
          ),
        ),
      ),
    ]);
  };
  const [, merged] = await Promise.all([
    syncRoster(),
    known?.roster === undefined
      ? runBatch(db, [classSessionFind(db, row.course_id), rosterCountStmt(db, row.course_id)])
      : Promise.resolve(null),
  ]);
  const classSessionId = known?.classSessionId ?? merged?.[0][0]?.id ?? (await ensureClassSession(env, row.course_id));
  const roster = known?.roster ?? merged?.[1][0]?.n ?? 0;
  const opened = unwrap(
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
      rosterCount: roster,
      classSessionId,
      anchorAt: input.anchorAt,
    }),
  );
  // No push: attendance never notifies (D-18); students see it on Home (show_on_home) or inside the course.
  // The DO's open result plus the row already in hand is the whole response — no final re-read.
  return toAttendanceJson({
    ...row,
    status: 'open',
    class_session_id: classSessionId,
    opened_at: opened.opened_at,
    closes_at: opened.closes_at,
    radius_m: input.radius_m ?? row.radius_m,
    center_lat: row.mode === 'gps' ? (center?.lat ?? null) : row.center_lat,
    center_lng: row.mode === 'gps' ? (center?.lng ?? null) : row.center_lng,
    center_accuracy_m: row.mode === 'gps' ? (center?.accuracy_m ?? null) : row.center_accuracy_m,
  });
}

export async function closeAttendance(env: Env, id: string, known?: AttendanceRow): Promise<{ status: string; closed_at: number | null }> {
  const row = await mustGet(env, id, known);
  if (row.status === 'scheduled' || row.status === 'cancelled') throw new AppError('attendance.errNotStarted');
  if (row.status === 'closed') return { status: 'closed', closed_at: row.closed_at };
  // open → DO starts closing; closing or later → DO reports its current phase (idempotent; SDD §9.2).
  return unwrap(await liveStub(env, row.course_id).closeAttendance({ courseId: row.course_id, attendanceId: id, reason: 'manual' }));
}

export async function readAttendance(env: Env, id: string, known?: AttendanceRow) {
  return toAttendanceJson(await mustGet(env, id, known));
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
  known?: AttendanceRow,
) {
  const row = await mustGet(env, id, known);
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
  const s = attendanceSessions;
  const [updatedRow] = await createDb(env.UNICOU_DB)
    .update(s)
    .set({
      // Only what the body gave: a plain switch (no `rev`) must not write back a value read before someone else's edit.
      title: input.title,
      onTimeMin: input.on_time_min,
      lateMin: input.late_min,
      recordLate: input.record_late,
      codeRequired: input.code_required,
      radiusM: input.radius_m,
      showOnHome: input.show_on_home,
      rev: sql`${s.rev} + 1`,
    })
    .where(
      and(
        eq(s.id, id),
        isNull(s.deletedAt),
        input.rev === undefined ? undefined : eq(s.rev, input.rev),
        settings ? eq(s.status, 'scheduled') : undefined,
      ),
    )
    .returning();
  const updated = updatedRow ? toRow(updatedRow) : null;
  if (updated === null) {
    const cur = await mustGet(env, id);
    if (settings && cur.status !== 'scheduled') throw new AppError('attendance.errNotEditable');
    throw new AppError('common.errConflict', { extra: { current_rev: cur.rev } });
  }
  await notifyCourseChanged(env, updated.course_id, { scope: 'attendance', audience: 'both', id, rev: updated.rev });
  return toAttendanceJson(updated);
}

export async function deleteAttendance(env: Env, id: string, actorId: string, meta: RequestMeta, known?: AttendanceRow): Promise<void> {
  const row = await mustGet(env, id, known);
  if ((LIVE_STATUSES as readonly string[]).includes(row.status)) {
    // Live in D1: the DO decides. Settling (or closed there while D1 lags) records/applies a delete intent
    // behind the verify and answers now; still `open` there is refused with the same errSettling as before.
    const res = unwrap(await liveStub(env, row.course_id).requestDeleteUnit({ courseId: row.course_id, unitId: id, kind: 'attendance' }));
    await auditInsert(createDb(env.UNICOU_DB), {
      actorId,
      courseId: row.course_id,
      action: 'attendance.delete',
      targetType: 'attendance',
      targetId: id,
      ...(res.pending ? { details: { pending_settle: true } } : {}),
      ...meta,
    });
    return;
  }
  const t = now();
  const db = createDb(env.UNICOU_DB);
  const s = attendanceSessions;
  const audit = auditInsert(db, {
    actorId,
    courseId: row.course_id,
    action: 'attendance.delete',
    targetType: 'attendance',
    targetId: id,
    ...meta,
  });
  if (row.status === 'scheduled') {
    await oneWrite(db, [
      db
        .update(s)
        .set({ status: 'cancelled', statusChangedAt: t, deletedAt: t })
        .where(and(eq(s.id, id), eq(s.status, 'scheduled'))),
      audit,
    ]);
    await notifyCourseChanged(env, row.course_id, { scope: 'attendance', audience: 'both', id });
    return;
  }
  const softDelete = db
    .update(s)
    .set({ deletedAt: t })
    .where(and(eq(s.id, id), isNull(s.deletedAt)));
  await oneWrite(db, row.status === 'closed' ? [softDelete, bumpStatsRev(db, row.course_id), audit] : [softDelete, audit]);
  await notifyCourseChanged(env, row.course_id, { scope: 'attendance', audience: 'both', id });
  if (row.status === 'closed') await notifyCourseChanged(env, row.course_id, { scope: 'stats', audience: 'staff' });
}

/** How many records of a sheet have each status. */
type StatusCounts = Record<'on_time' | 'late' | 'absent' | 'leave', number>;
/** `counts`: over all records of a closed sheet; null for any other, whose records are not settled. */
type SheetListItem = ReturnType<typeof toAttendanceJson> & { counts: StatusCounts | null };

/**
 * `recent`: sorted by when each sheet opened or will open, newest first, with only the scheduled sheets of the next day:
 * one schedule makes a term's sheets at once, which would bury today's. `upcoming`: every sheet still to open, the next first.
 */
export function attendanceListRead(
  db: Database,
  courseId: string,
  q: { cursor?: Cursor | undefined; limit: number; view: 'recent' | 'upcoming' },
): Read<Page<SheetListItem>> {
  const s = attendanceSessions;
  const ar = attendanceRecords;
  const c = q.cursor;
  const upcoming = q.view === 'upcoming';
  const at = (r: AttendanceRow) => r.opened_at ?? r.scheduled_open_at ?? r.created_at;
  const key = sql`coalesce(${s.openedAt}, ${s.scheduledOpenAt}, ${s.createdAt})`;
  const after = upcoming ? sql`>` : sql`<`;
  const listed = and(
    eq(s.courseId, courseId),
    isNull(s.deletedAt),
    upcoming ? eq(s.status, 'scheduled') : or(ne(s.status, 'scheduled'), lt(s.scheduledOpenAt, now() + POLICY.ATT_UPCOMING_WINDOW)),
    c ? sql`(${key} ${after} ${c.k} OR (${key} = ${c.k} AND ${s.id} ${after} ${c.id}))` : undefined,
  );
  const order = upcoming ? [asc(key), asc(s.id)] : [desc(key), desc(s.id)];
  const rows = db
    .select()
    .from(s)
    .where(listed)
    .orderBy(...order)
    .limit(q.limit + 1);
  // The closed sheets of this page once more, for their counts in the same statement: one grouped read, not one per sheet.
  const page = db
    .select({ id: s.id, status: s.status })
    .from(s)
    .where(listed)
    .orderBy(...order)
    .limit(q.limit)
    .as('page');
  const tallies = db
    .select({ id: ar.attendanceId, status: ar.status, n: count() })
    .from(ar)
    .where(inIds(ar.attendanceId, db.select({ id: page.id }).from(page).where(eq(page.status, 'closed'))))
    .groupBy(ar.attendanceId, ar.status);
  const withCounts = (counted: Awaited<typeof tallies>) => (r: AttendanceRow) => {
    if (r.status !== 'closed') return { ...toAttendanceJson(r), counts: null };
    const counts: StatusCounts = { on_time: 0, late: 0, absent: 0, leave: 0 };
    for (const t of counted) if (t.id === r.id) counts[t.status] = t.n;
    return { ...toAttendanceJson(r), counts };
  };
  // A sheet still to open is never closed: nothing to count.
  if (upcoming) return read([rows], ([found]) => toPage(found.map(toRow), q.limit, at, withCounts([])));
  return read([rows, tallies], ([found, counted]) => toPage(found.map(toRow), q.limit, at, withCounts(counted)));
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
  mock_location: number | null;
  /** Another student of the same sheet checked in from the same device. */
  shared_device: boolean;
  /** Still an active student of the course; one who left keeps the record, and is not among those marked together. */
  in_class: boolean;
}

/** Why staff should look at a record (empty = nothing). Confirmed by staff = reviewed, so nothing is left. */
export function reviewReasons(r: Pick<RecordRow, 'gps_flag' | 'mock_location' | 'shared_device'>): string[] {
  if (r.gps_flag === 'confirmed') return [];
  const reasons: string[] = [];
  if (r.gps_flag === 'out_of_range' || r.gps_flag === 'low_accuracy') reasons.push(r.gps_flag);
  if (r.mock_location === 1) reasons.push('mock_location');
  if (r.shared_device) reasons.push('shared_device');
  return reasons;
}

export function toRecordJson(r: RecordRow) {
  const review_reasons = reviewReasons(r);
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
    needs_review: review_reasons.length > 0,
    review_reasons,
    in_class: Boolean(r.in_class), // the database driver gives 0 or 1
    rev: r.rev,
  };
}

const seatKey = sql<number>`COALESCE(${courseMembers.seatNo}, 1000000000)`;

/** Records of one sheet joined with names and seats (course_members LEFT JOIN: students who left keep their row). */
function recordsQuery(db: Database, attendanceId: string, cursor?: Cursor, userId?: string) {
  const ar = attendanceRecords;
  const cm = courseMembers;
  const courseId = db.select({ id: attendanceSessions.courseId }).from(attendanceSessions).where(eq(attendanceSessions.id, attendanceId));
  return db
    .select({
      // Aliased: two unnamed result columns both called user_id would collapse in D1 raw().
      id: sql<string>`${ar.userId}`.as('id'),
      user_id: ar.userId,
      display_name: users.displayName,
      student_no: cm.studentNo,
      seat_no: cm.seatNo,
      status: ar.status,
      leave_type: ar.leaveType,
      checked_in_at: ar.checkedInAt,
      source: ar.source,
      lat: ar.lat,
      lng: ar.lng,
      accuracy_m: ar.accuracyM,
      distance_m: ar.distanceM,
      gps_flag: ar.gpsFlag,
      rev: ar.rev,
      mock_location: ar.mockLocation,
      shared_device:
        sql<boolean>`(${ar.deviceId} IS NOT NULL AND EXISTS (SELECT 1 FROM ${attendanceRecords} o WHERE o.attendance_id = ${ar.attendanceId} AND o.device_id = ${ar.deviceId} AND o.user_id <> ${ar.userId}))`.as(
          'shared_device',
        ),
      in_class: sql<boolean>`COALESCE(${cm.courseRole} = 'student' AND ${cm.status} = 'active', FALSE)`.as('in_class'),
    })
    .from(ar)
    .innerJoin(users, eq(users.id, ar.userId))
    .leftJoin(cm, and(eq(cm.courseId, courseId), eq(cm.userId, ar.userId)))
    .where(
      and(
        eq(ar.attendanceId, attendanceId),
        userId === undefined ? undefined : eq(ar.userId, userId),
        cursor ? or(gt(seatKey, sql`${cursor.k}`), and(eq(seatKey, sql`${cursor.k}`), gt(ar.userId, cursor.id))) : undefined,
      ),
    )
    .orderBy(seatKey, asc(ar.userId));
}

/** The records of a sheet: one page and the row after it, or all of them. Rides the sign-in check, which reads the sheet itself. */
export function recordsRead(db: Database, id: string, q?: { cursor?: Cursor | undefined; limit: number }): Read<RecordRow[]> {
  const records = recordsQuery(db, id, q?.cursor);
  return read([q === undefined ? records : records.limit(q.limit + 1)], ([rows]) => rows);
}

export async function listRecords(env: Env, id: string, results: RecordRow[], q: { limit: number }, known?: AttendanceRow) {
  const row = await mustGet(env, id, known);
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
      const shared = new Set(live.shared_device_user_ids);
      for (const r of results) {
        const o = byUser.get(r.user_id);
        if (o)
          Object.assign(r, {
            mock_location: o.mock_location,
            shared_device: shared.has(r.user_id),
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

/** One student's record of a sheet; rides the sign-in check, which reads the sheet itself. */
export const recordRead = (db: Database, id: string, userId: string) =>
  read([recordsQuery(db, id, undefined, userId)], ([[found]]): RecordRow | undefined => found);

/** One student's record, without the coordinates: what is read before and after a change of it. */
export async function readRecord(env: Env, id: string, userId: string, found: RecordRow | undefined, known?: AttendanceRow) {
  const row = await mustGet(env, id, known);
  if (found === undefined) throw new AppError('common.errNotFound');
  if ((LIVE_STATUSES as readonly string[]).includes(row.status)) {
    const live = unwrap(
      await liveStub(env, row.course_id).readAttendance({ courseId: row.course_id, attendanceId: id, userIds: [userId] }),
    );
    const now_ = live.gone ? undefined : live.records.find((r) => r.user_id === userId);
    if (now_ !== undefined)
      Object.assign(found, {
        status: now_.status,
        leave_type: now_.leave_type,
        checked_in_at: now_.checked_in_at,
        source: now_.source,
        gps_flag: now_.gps_flag,
        mock_location: now_.mock_location,
        rev: now_.rev,
        shared_device: !live.gone && live.shared_device_user_ids.includes(userId),
      });
  }
  const { gps: _gps, ...record } = toRecordJson(found);
  return record;
}

/** The course of a deleted sheet, which the role check's own lookup leaves out. */
export async function deletedAttendanceCourse(env: Env, id: string): Promise<string | null> {
  const s = attendanceSessions;
  const [row] = await createDb(env.UNICOU_DB)
    .select({ course_id: s.courseId })
    .from(s)
    .where(and(eq(s.id, id), isNotNull(s.deletedAt)))
    .limit(1);
  return row?.course_id ?? null;
}

/**
 * POST /attendance/{atid}/restore: a deleted sheet with its records, for POLICY.DELETED_RESTORE_WINDOW. One that had not started
 * comes back only while its opening time is still ahead: otherwise the cron would open or cancel it at once.
 */
export async function restoreAttendance(env: Env, courseId: string, id: string, actorId: string, meta: RequestMeta) {
  const db = createDb(env.UNICOU_DB);
  const s = attendanceSessions;
  const t = now();
  const [[sheet], [counted]] = await runBatch(db, [
    db.select().from(s).where(eq(s.id, id)).limit(1),
    db
      .select({ n: capCount('attendance_sessions', courseId) })
      .from(courses)
      .where(eq(courses.id, courseId)),
  ]);
  if (!sheet || sheet.deletedAt === null || sheet.deletedAt < t - POLICY.DELETED_RESTORE_WINDOW) throw new AppError('common.errNotFound');
  // Deleting a sheet that had not started cancels it in the same write; one missed earlier keeps the time it was missed.
  const pending = sheet.status === 'cancelled' && sheet.statusChangedAt === sheet.deletedAt;
  if (pending && sheet.scheduledOpenAt !== null && sheet.scheduledOpenAt <= t) throw new AppError('attendance.errNotOpenable');
  assertCap('attendance_sessions', counted?.n ?? 0, 1);
  const restore = db
    .update(s)
    .set({ deletedAt: null, ...(pending ? { status: 'scheduled' as const, statusChangedAt: t } : {}) })
    .where(and(eq(s.id, id), isNotNull(s.deletedAt)));
  const audit = auditInsert(db, {
    actorId,
    courseId,
    action: 'attendance.restore',
    targetType: 'attendance',
    targetId: id,
    ...meta,
  });
  await oneWrite(db, sheet.status === 'closed' ? [restore, bumpStatsRev(db, courseId), audit] : [restore, audit]);
  await notifyCourseChanged(env, courseId, { scope: 'attendance', audience: 'both', id });
  if (sheet.status === 'closed') await notifyCourseChanged(env, courseId, { scope: 'stats', audience: 'staff' });
  return readAttendance(env, id);
}

/**
 * A staff override of one record: the other staff (records page, summary) and that student (my attendance) re-read once. Two
 * targets, one RPC; students never hear about each other's records. The statistics go in a call of their own: of one call a
 * socket hears each type once, so staff would miss the second scope.
 */
async function recordChanged(env: Env, courseId: string, attendanceId: string, userId: string, stats = false): Promise<void> {
  await notifyContent(env, courseId, 'course.changed', [
    ...changedTargets(courseId, { scope: 'attendance', audience: 'staff', id: attendanceId }),
    ...changedTargets(courseId, { scope: 'attendance', audience: `user:${userId}`, id: attendanceId }),
  ]);
  if (stats) await notifyCourseChanged(env, courseId, { scope: 'stats', audience: 'staff' });
}

type OverriddenRecord = Omit<
  RecordRow,
  'id' | 'display_name' | 'student_no' | 'seat_no' | 'mock_location' | 'shared_device' | 'in_class'
> & {
  attendance_id: string;
  device_id: string | null;
  updated_by: string | null;
  updated_at: number;
};

/** Whether a person has a record on the sheet in the database, or is an active student of its course; rides the sign-in check. */
export function onRosterRead(db: Database, id: string, userId: string): Read<boolean> {
  const s = attendanceSessions;
  const ar = attendanceRecords;
  const cm = courseMembers;
  const record = db
    .select({ x: sql`1` })
    .from(ar)
    .where(and(eq(ar.attendanceId, id), eq(ar.userId, userId)));
  const member = db
    .select({ x: sql`1` })
    .from(cm)
    .innerJoin(s, eq(s.courseId, cm.courseId))
    .where(and(eq(s.id, id), eq(cm.userId, userId), eq(cm.courseRole, 'student'), eq(cm.status, 'active')));
  const stmt = db
    .select({ known: sql<number>`(${exists(record)} OR ${exists(member)})`.as('known') })
    .from(s)
    .where(eq(s.id, id))
    .limit(1);
  return read([stmt], ([[row]]) => row?.known === 1);
}

/** Refuses a change of the settled records of a sheet that is not closed (yet). */
function mustBeClosed(row: AttendanceRow): void {
  if (row.status === 'scheduled' || row.status === 'cancelled') throw new AppError('attendance.errNotStarted');
  if (row.status !== 'closed') throw new AppError('attendance.errSettling');
}

/**
 * What goes with a write to the records of a closed sheet, when that is write 0 of the statement and returns `rev`: the sheet's
 * record_count (rows with rev >= 1, so each row that just got its first rev) and the version of the course's statistics. Added to,
 * not counted again: two edits at once would each miss the other's row. Records, sheet, course: every writer takes them in this order.
 */
const recordsChanged = (db: Database, row: AttendanceRow) => [
  db
    .update(attendanceSessions)
    .set({ recordCount: sql`${attendanceSessions.recordCount} + (SELECT COUNT(*) FROM w0 WHERE w0.rev = 1)` })
    .where(and(eq(attendanceSessions.id, row.id), sql`EXISTS (SELECT 1 FROM w0 WHERE w0.rev = 1)`)),
  db
    .update(courses)
    .set({ statsRev: sql`${courses.statsRev} + 1` })
    .where(and(eq(courses.id, row.course_id), wrote(0))),
];

/** `checked_in_at` of a record staff set to on time or late: a manual sheet has the time of marking, any other only a real check-in. */
const markedAt = (row: AttendanceRow, t: number) =>
  row.mode === 'manual' ? sql`COALESCE(${attendanceRecords.checkedInAt}, ${t})` : sql`${attendanceRecords.checkedInAt}`;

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
  /** onRosterRead: a record is never made for somebody who is neither on the sheet nor in the class. */
  onRoster: boolean,
  known?: AttendanceRow,
) {
  const row = await mustGet(env, id, known);
  if (row.status !== 'open') mustBeClosed(row);
  else {
    const rec = unwrap(
      await liveStub(env, row.course_id).overrideAttendance({
        courseId: row.course_id,
        attendanceId: id,
        userId,
        expectedRev: input.rev,
        known: onRoster,
        ...(input.status !== undefined ? { status: input.status } : {}),
        ...(input.leave_type !== undefined ? { leaveType: input.leave_type } : {}),
        ...(input.gps_flag !== undefined ? { gpsFlag: input.gps_flag } : {}),
        actor,
      }),
    );
    await recordChanged(env, row.course_id, id, userId);
    return { ...rec, source_of_truth: 'live' as const };
  }
  // closed: write D1 directly and bump stats_rev (SDD §10.3.8).
  const t = now();
  const db = createDb(env.UNICOU_DB);
  const ar = attendanceRecords;
  const newStatus = sql`COALESCE(${input.status ?? null}, ${ar.status})`;
  const override = db
    .update(ar)
    .set({
      status: newStatus,
      leaveType: sql`CASE WHEN ${newStatus} = 'leave' THEN COALESCE(${input.leave_type ?? null}, ${ar.leaveType}) ELSE NULL END`,
      gpsFlag: sql`COALESCE(${input.gps_flag ?? null}, ${ar.gpsFlag})`,
      checkedInAt: sql`CASE WHEN ${newStatus} IN ('on_time', 'late') THEN ${markedAt(row, t)} ELSE ${ar.checkedInAt} END`,
      source: 'staff',
      updatedBy: actor.userId,
      updatedAt: t,
      rev: sql`${ar.rev} + 1`,
    })
    .where(and(eq(ar.attendanceId, id), eq(ar.userId, userId), eq(ar.rev, input.rev)));
  const audit = auditWhen(
    { actorId: actor.userId, courseId: row.course_id, action: 'attendance.override', targetType: 'user', targetId: userId, ...meta },
    wrote(0),
    sql`(SELECT json_build_object('attendance_id', w0.attendance_id, 'status', w0.status, 'gps_flag', w0.gps_flag)::text FROM w0)`,
  );
  const updated = await oneWriteRow<OverriddenRecord>(
    db,
    [override, ...recordsChanged(db, row), audit],
    sql`attendance_id, user_id, status, leave_type, checked_in_at, source, lat, lng, accuracy_m, distance_m, gps_flag, device_id,
        updated_by, updated_at, rev`,
  );
  if (!updated) {
    const [cur] = await db
      .select({ rev: ar.rev })
      .from(ar)
      .where(and(eq(ar.attendanceId, id), eq(ar.userId, userId)))
      .limit(1);
    if (!cur) throw new AppError('common.errNotFound');
    throw new AppError('common.errConflict', { extra: { current_rev: cur.rev } });
  }
  await recordChanged(env, row.course_id, id, userId, true);
  return { ...updated, source_of_truth: 'd1' as const };
}

/**
 * One write to several records of a closed sheet, with all that goes with it: one audit row, one version of the statistics and one
 * hint for the sheet and for the statistics, or none of them when no row was hit. Answers the rows that were, with their new rev.
 */
async function writeRecords(
  env: Env,
  row: AttendanceRow,
  actorId: string,
  meta: RequestMeta,
  write: SQLWrapper,
  details: Record<string, string>,
): Promise<{ user_id: string; rev: number }[]> {
  const db = createDb(env.UNICOU_DB);
  const audit = auditWhen(
    { actorId, courseId: row.course_id, action: 'attendance.override', targetType: 'attendance', targetId: row.id, ...meta },
    wrote(0),
    sql`(${JSON.stringify(details)}::jsonb || jsonb_build_object('count', (SELECT COUNT(*) FROM w0)))::text`,
  );
  const { rows } = await oneWriteRows(db, [write, ...recordsChanged(db, row), audit], sql`user_id, rev`);
  if (rows.length > 0) {
    // Two calls: of one call a socket hears each type once, so staff would miss the second scope.
    await notifyCourseChanged(env, row.course_id, { scope: 'attendance', audience: 'both', id: row.id });
    await notifyCourseChanged(env, row.course_id, { scope: 'stats', audience: 'staff' });
  }
  return rows as { user_id: string; rev: number }[];
}

/**
 * POST /attendance/{atid}/records:bulk: on time for every active student nobody has marked: still the `absent` the sheet began
 * with. What a student or staff wrote stays, also when it is being written at this moment: the rows are locked first (by user, so
 * that two of these never wait for each other in a circle) and looked at again as they are then.
 */
export async function bulkMarkRecords(env: Env, id: string, actorId: string, meta: RequestMeta, known?: AttendanceRow) {
  const row = await mustGet(env, id, known);
  mustBeClosed(row);
  const db = createDb(env.UNICOU_DB);
  const ar = attendanceRecords;
  const t = now();
  const write = db
    .update(ar)
    .set({
      status: 'on_time',
      checkedInAt: markedAt(row, t),
      source: 'staff',
      updatedBy: actorId,
      updatedAt: t,
      rev: sql`${ar.rev} + 1`,
    })
    .from(
      sql`(SELECT l.user_id AS uid FROM attendance_records l
            WHERE l.attendance_id = ${id} AND l.source = 'system' AND l.status = 'absent'
              AND ${inIds(sql`l.user_id`, db.select({ userId: courseMembers.userId }).from(courseMembers).where(activeStudents(row.course_id)))}
            ORDER BY l.user_id FOR NO KEY UPDATE) AS g`,
    )
    .where(and(eq(ar.attendanceId, id), sql`${ar.userId} = g.uid`, eq(ar.source, 'system'), eq(ar.status, 'absent')));
  return { changed: await writeRecords(env, row, actorId, meta, write, { op: 'bulk', status: 'on_time' }) };
}

/** POST /attendance/{atid}/records:bulk-undo: back to an untouched absence, for the rows that are still exactly as the bulk mark left them. */
export async function undoBulkMark(
  env: Env,
  id: string,
  actorId: string,
  records: readonly { user_id: string; rev: number }[],
  meta: RequestMeta,
  known?: AttendanceRow,
) {
  const row = await mustGet(env, id, known);
  mustBeClosed(row);
  const db = createDb(env.UNICOU_DB);
  const ar = attendanceRecords;
  const marked = jsonRows(JSON.stringify(records), 'j', ['user_id:text', 'rev:bigint']);
  const write = db
    .update(ar)
    .set({ status: 'absent', checkedInAt: null, source: 'system', updatedBy: actorId, updatedAt: now(), rev: sql`${ar.rev} + 1` })
    .from(
      sql`(SELECT l.user_id AS uid, l.rev AS at_rev FROM ${marked} JOIN attendance_records l
              ON l.attendance_id = ${id} AND l.user_id = ${jsonCol('j', 'user_id')} AND l.rev = ${jsonCol('j', 'rev')}
            ORDER BY l.user_id FOR NO KEY UPDATE OF l) AS g`,
    )
    .where(
      and(
        eq(ar.attendanceId, id),
        sql`${ar.userId} = g.uid`,
        sql`${ar.rev} = g.at_rev`,
        eq(ar.source, 'staff'),
        eq(ar.status, 'on_time'),
        // A check-in staff changed is not a bulk mark: its device, and on a sheet students check in on its time, would be lost.
        isNull(ar.deviceId),
        row.mode === 'manual' ? undefined : isNull(ar.checkedInAt),
      ),
    );
  return { reverted: (await writeRecords(env, row, actorId, meta, write, { op: 'bulk_undo' })).length };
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
    mock_location?: boolean | undefined;
  },
  idemKey: string,
  /** The session row when the route's course resolver already read it (same id): skips the second read. */
  known?: AttendanceRow,
  /** Epoch ms the Worker received the request; the DO's deadline check never counts time before it. */
  receivedAt: number = now(),
) {
  const row = await mustGet(env, id, known);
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
  // The code is excluded from the hash: it legitimately differs on a retry across a code rotation.
  const bodyHash = await sha256Hex(
    JSON.stringify({
      lat: input.lat ?? null,
      lng: input.lng ?? null,
      accuracy_m: input.accuracy_m ?? null,
      device_id: input.device_id ?? null,
      ...(input.mock_location === undefined ? {} : { mock_location: input.mock_location }),
    }),
  );
  return unwrap(
    await liveStub(env, row.course_id).checkIn({
      courseId: row.course_id,
      attendanceId: id,
      actor,
      ...(geo ? { geo } : {}),
      deviceId: input.device_id ?? null,
      mockLocation: input.mock_location,
      idemKey,
      bodyHash,
      receivedAt,
    }),
  );
}

/**
 * The projector's codes (SDD §10.11): the current one and the next few, with the server clock, so the screen
 * switches on time by itself and fetches again only when the batch runs low. Stateless: no write and no DO call, and
 * the sheet comes with the sign-in check.
 */
export async function currentCode(
  env: Env,
  id: string,
  known?: AttendanceRow,
): Promise<{ server_now: number; step_ms: number; grace_ms: number; codes: CodeSlot[] }> {
  const row = await mustGet(env, id, known);
  if (row.code_required !== 1 || row.status !== 'open') throw new AppError('attendance.errCodeNotEnabled');
  const t = now();
  return {
    server_now: t,
    step_ms: POLICY.ATT_CODE_STEP,
    grace_ms: POLICY.ATT_CODE_GRACE_MS,
    codes: await codeBatch(env.SECRET_KEY, id, t, row.closes_at),
  };
}

// ── GPS map review (T-ATT-08) ───────────────────────────
/**
 * Every check-in that carries coordinates, in one response (a map needs all pins at once; at most ROSTER_MAX).
 * Live sheets overlay the DO's records like listRecords(). After ATT_GPS_RETENTION_DAYS the coordinates are
 * purged and `purged` is true.
 */
export async function listLocations(env: Env, id: string, results: RecordRow[], known?: AttendanceRow) {
  const row = await mustGet(env, id, known);
  let phase: string = row.status;
  if ((LIVE_STATUSES as readonly string[]).includes(row.status)) {
    const live = unwrap(await liveStub(env, row.course_id).readAttendance({ courseId: row.course_id, attendanceId: id }));
    if (!live.gone) {
      phase = live.phase;
      const byUser = new Map(live.records.map((r) => [r.user_id, r]));
      const shared = new Set(live.shared_device_user_ids);
      for (const r of results) {
        const o = byUser.get(r.user_id);
        if (o)
          Object.assign(r, {
            mock_location: o.mock_location,
            shared_device: shared.has(r.user_id),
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
        needs_review: reviewReasons(r).length > 0,
        review_reasons: reviewReasons(r),
        rev: r.rev,
      })),
  };
}

// ── coordinate retention (ATT_GPS_RETENTION_DAYS, R-14) ─
/** Statuses a sheet never leaves: only these may be purged (a live sheet's coordinates are still read). */
const PURGEABLE_STATUSES = ['closed', 'cancelled', 'flush_failed'] as const;

/**
 * Clears check-in and center coordinates of every sheet that ended (closed, cancelled, or stuck in flush_failed) more
 * than ATT_GPS_RETENTION_DAYS ago, whatever the rest of its course is doing, plus the fixed center point of schedules
 * that were deleted or whose end date is that far back. Statuses and flags stay, and nothing reads the coordinates
 * afterwards (only the map review, which says they were cleared). At most CRON_BATCH_LIMIT sheets and schedules per
 * run; `backlog` says more remain.
 */
export async function purgeAttendanceCoords(env: Env): Promise<{ sheets: number; schedules: number; backlog: boolean }> {
  const cutoff = now() - POLICY.ATT_GPS_RETENTION_DAYS * 86_400_000;
  const db = createDb(env.UNICOU_DB);
  const s = attendanceSessions;
  const results = await db
    .select({ id: s.id })
    .from(s)
    .where(
      and(
        inArray(s.status, [...PURGEABLE_STATUSES]),
        isNull(s.coordsPurgedAt),
        // A cancelled sheet has no closed_at; its status change is the end of it.
        sql`COALESCE(${s.closedAt}, ${s.flushedAt}, ${s.statusChangedAt}, ${s.createdAt}) < ${cutoff}`,
      ),
    )
    .limit(POLICY.CRON_BATCH_LIMIT + 1);
  const ids = results.slice(0, POLICY.CRON_BATCH_LIMIT).map((r) => r.id);
  if (ids.length > 0) {
    const t = now();
    const ar = attendanceRecords;
    await runBatch(db, [
      db
        .update(ar)
        .set({ lat: null, lng: null, accuracyM: null, distanceM: null })
        .where(and(inList(ar.attendanceId, ids), or(isNotNull(ar.lat), isNotNull(ar.lng), isNotNull(ar.distanceM)))),
      db
        .update(s)
        .set({ centerLat: null, centerLng: null, centerAccuracyM: null, coordsPurgedAt: t })
        .where(and(inList(s.id, ids), inArray(s.status, [...PURGEABLE_STATUSES]), isNull(s.coordsPurgedAt))),
    ]);
  }
  // The schedule's fixed center is a classroom location the teacher typed; it is not needed once the schedule is over.
  const sc = attendanceSchedules;
  const endCutoff = new Date(cutoff).toISOString().slice(0, 10);
  const schedRows = await db
    .select({ id: sc.id })
    .from(sc)
    .where(
      and(
        or(isNotNull(sc.centerLat), isNotNull(sc.centerLng), isNotNull(sc.centerAccuracyM)),
        or(lt(sc.endDate, endCutoff), and(isNotNull(sc.deletedAt), lt(sc.deletedAt, cutoff))),
      ),
    )
    .limit(POLICY.CRON_BATCH_LIMIT + 1);
  const schedIds = schedRows.slice(0, POLICY.CRON_BATCH_LIMIT).map((r) => r.id);
  if (schedIds.length > 0) {
    await db.update(sc).set({ centerLat: null, centerLng: null, centerAccuracyM: null }).where(inList(sc.id, schedIds));
  }
  return {
    sheets: ids.length,
    schedules: schedIds.length,
    backlog: results.length > POLICY.CRON_BATCH_LIMIT || schedRows.length > POLICY.CRON_BATCH_LIMIT,
  };
}
