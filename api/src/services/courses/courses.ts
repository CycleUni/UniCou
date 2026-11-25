/** Courses, join codes and folders (T-CRS-01～04, S-CRS-01～02). */
import type { Env } from '../../env';
import { bumpVersion, cached } from '../../lib/cache';
import { AppError } from '../../lib/errors';
import { uuidv7 } from '../../lib/ids';
import { POLICY } from '../../lib/policy';
import { now } from '../../lib/time';
import { outcomeGuard } from '../../middleware/rateLimit';
import { auditStmt, type RequestMeta } from '../admin/audit';
import { notifyRosterChanged } from '../live/liveClient';
import { activeStudentCount, bumpStatsRevStmt, isUniqueViolation, membershipOf, upsertStudentStmt } from '../roster/members';
import type { MeetingInput } from '../../schemas/courses';
import { type EffectivePeriods, type Period, parsePeriods, effectiveSchoolSql, resolvePeriods, schoolPeriodsRev } from '../periods/periods';
import { deriveMeeting, groupMeetings, MEETING_COLUMNS, MEETING_ORDER, type MeetingJson, type MeetingRow, meetingsStmt } from './meetings';
import type { CourseRole } from './membership';

export const courseNs = (cid: string) => `course:${cid}`;
export const userCoursesNs = (uid: string) => `user-courses:${uid}`;
const CACHE_TTL_S = 300;

/** 6 chars from the 32-symbol D-10 alphabet; 32 divides 256, so `byte & 31` is unbiased. */
export function generateJoinCode(): string {
  const bytes = new Uint8Array(POLICY.JOIN_CODE_LENGTH);
  crypto.getRandomValues(bytes);
  return [...bytes].map((b) => POLICY.JOIN_CODE_ALPHABET[b & 31]).join('');
}

interface CourseRow {
  id: string;
  owner_id: string;
  title: string;
  semester: string | null;
  description: string | null;
  join_code: string | null;
  join_code_enabled: number;
  visible_to_students: number;
  student_history_enabled: number;
  periods_json: string | null;
  archived_at: number | null;
  rev: number;
  created_at: number;
  updated_at: number;
}

/** A course row plus its owner's display name (null: owner missing or deleted). */
interface CourseViewRow extends CourseRow {
  owner_name: string | null;
  /** School-level table of the owner's school (own → platform default); NULL = built-in. Not part of the JSON. */
  school_periods_json: string | null;
}

/** A course's timetable: effective period table (course → owner's school → platform default → built-in) and meetings with derived times. */
export interface Timetable {
  periods: EffectivePeriods;
  meetings: MeetingJson[];
}

export function timetableOf(coursePeriodsJson: string | null, schoolPeriodsJson: string | null, rows: readonly MeetingRow[]): Timetable {
  const periods = resolvePeriods(parsePeriods(coursePeriodsJson), 'course', parsePeriods(schoolPeriodsJson));
  return { periods, meetings: rows.map((m) => deriveMeeting(m, periods.periods)) };
}

export function toCourseJson(row: CourseViewRow, role: CourseRole, { periods, meetings }: Timetable) {
  const base = {
    id: row.id,
    title: row.title,
    semester: row.semester,
    description: row.description,
    role,
    visible_to_students: row.visible_to_students === 1,
    student_history_enabled: row.student_history_enabled === 1,
    archived_at: row.archived_at,
    owner_name: row.owner_name,
    created_at: row.created_at,
    periods,
    meetings,
  };
  if (role === 'student') return base;
  return {
    ...base,
    rev: row.rev,
    join_code: row.join_code_enabled === 1 ? row.join_code : null,
    join_code_enabled: row.join_code_enabled === 1,
    updated_at: row.updated_at,
  };
}

async function readCourse(env: Env, cid: string): Promise<CourseRow | null> {
  return env.DB.prepare(`SELECT * FROM courses WHERE id = ? AND deleted_at IS NULL`).bind(cid).first<CourseRow>();
}

/** The course's own table and the school-level table it would fall back to (owner's school → platform default). */
async function readCoursePeriodsRow(
  env: Env,
  cid: string,
): Promise<{ periods_json: string | null; school_periods_json: string | null } | null> {
  return env.DB.prepare(
    `SELECT c.periods_json, ${effectiveSchoolSql('s')} AS school_periods_json FROM courses c
       LEFT JOIN users u ON u.id = c.owner_id
       LEFT JOIN schools s ON s.id = u.school_id
      WHERE c.id = ? AND c.deleted_at IS NULL`,
  )
    .bind(cid)
    .first();
}

/** Course row plus its timetable, in one D1 round trip. */
export async function loadCourseView(env: Env, cid: string): Promise<({ row: CourseViewRow } & Timetable) | null> {
  const [course, meetings] = await env.DB.batch([
    env.DB.prepare(
      `SELECT c.*, u.display_name AS owner_name, ${effectiveSchoolSql('s')} AS school_periods_json FROM courses c
         LEFT JOIN users u ON u.id = c.owner_id AND u.deleted_at IS NULL
         LEFT JOIN schools s ON s.id = u.school_id
        WHERE c.id = ? AND c.deleted_at IS NULL`,
    ).bind(cid),
    meetingsStmt(env, [cid]),
  ]);
  const row = (course?.results[0] as CourseViewRow | undefined) ?? null;
  if (row === null) return null;
  return { row, ...timetableOf(row.periods_json, row.school_periods_json, (meetings?.results ?? []) as MeetingRow[]) };
}

/** Cache keys embed the school table's version: a school change re-keys every course cache (SDD §12.1). */
const timetableKey = async (env: Env, base: string) => `${base}:${await schoolPeriodsRev(env)}`;

// ── my courses (S-CRS-02) ───────────────────────────────
export interface MyCourse {
  id: string;
  title: string;
  semester: string | null;
  created_at: number;
  role: CourseRole;
  visible_to_students: boolean;
  /** SDD §22.11: null = active. */
  archived_at: number | null;
  /** Owner's display_name; null when the owner is missing or deleted. */
  owner_name: string | null;
  periods: EffectivePeriods;
  meetings: MeetingJson[];
}

/**
 * The caller's courses: active memberships of undeleted courses; students only see courses visible to
 * students (T-CRS-06). `archived` (SDD §22.11) picks the active (default) or the archived ones. The active
 * set is also the course set of GET /me/home and the week timetable, so these rules live here only.
 */
export async function listMyCourses(env: Env, userId: string, opts: { archived?: boolean } = {}): Promise<MyCourse[]> {
  const archived = opts.archived === true;
  // Cache key 'list5:<a|n>:<school rev>': entries carry `periods`, derived meeting times (SDD §22.10), archived_at and owner_name.
  return cached(env, userCoursesNs(userId), await timetableKey(env, `list5:${archived ? 'a' : 'n'}`), CACHE_TTL_S, async () => {
    const filter = `cm.user_id = ?1 AND cm.status = 'active' AND c.deleted_at IS NULL
          AND c.archived_at IS ${archived ? 'NOT NULL' : 'NULL'}
          AND (cm.course_role <> 'student' OR c.visible_to_students = 1)`;
    const mine = `SELECT c.id FROM course_members cm JOIN courses c ON c.id = cm.course_id WHERE ${filter}`;
    const [courses, meetings] = await env.DB.batch([
      env.DB.prepare(
        `SELECT c.id, c.title, c.semester, c.created_at, cm.course_role AS role, c.visible_to_students, c.archived_at, c.periods_json,
               u.display_name AS owner_name, ${effectiveSchoolSql('s')} AS school_periods_json
           FROM course_members cm JOIN courses c ON c.id = cm.course_id
           LEFT JOIN users u ON u.id = c.owner_id AND u.deleted_at IS NULL
           LEFT JOIN schools s ON s.id = u.school_id
          WHERE ${filter}
          ORDER BY ${archived ? 'c.archived_at DESC, ' : ''}c.created_at DESC, c.id DESC`,
      ).bind(userId),
      env.DB.prepare(`SELECT ${MEETING_COLUMNS} FROM course_meetings WHERE course_id IN (${mine}) ${MEETING_ORDER}`).bind(userId),
    ]);
    const byCourse = groupMeetings((meetings?.results ?? []) as MeetingRow[]);
    const rows = (courses?.results ?? []) as {
      id: string;
      title: string;
      semester: string | null;
      created_at: number;
      role: CourseRole;
      visible_to_students: number;
      archived_at: number | null;
      owner_name: string | null;
      periods_json: string | null;
      school_periods_json: string | null;
    }[];
    // T-CRS-06: staff see hidden courses marked as such.
    return rows.map(({ periods_json, school_periods_json, ...r }) => ({
      ...r,
      visible_to_students: r.visible_to_students === 1,
      ...timetableOf(periods_json, school_periods_json, byCourse.get(r.id) ?? []),
    }));
  });
}

// ── create (T-CRS-01) ───────────────────────────────────
export async function createCourse(
  env: Env,
  ownerId: string,
  input: { title: string; semester?: string | undefined; description?: string | undefined },
  meta: RequestMeta,
) {
  const id = uuidv7();
  const t = now();
  for (let attempt = 0; ; attempt++) {
    const code = generateJoinCode();
    try {
      await env.DB.batch([
        env.DB.prepare(
          `INSERT INTO courses (id, owner_id, title, semester, description, join_code, created_at, updated_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?)`,
        ).bind(id, ownerId, input.title, input.semester ?? null, input.description ?? null, code, t, t),
        env.DB.prepare(
          `INSERT INTO course_members (course_id, user_id, course_role, joined_via, created_at) VALUES (?, ?, 'owner', 'owner', ?)`,
        ).bind(id, ownerId, t),
        auditStmt(env, { actorId: ownerId, courseId: id, action: 'course.create', targetType: 'course', targetId: id, ...meta }),
      ]);
      break;
    } catch (e) {
      if (attempt < 5 && isUniqueViolation(e, 'join_code')) continue;
      throw e;
    }
  }
  await bumpVersion(env, userCoursesNs(ownerId));
  const view = await loadCourseView(env, id);
  if (view === null) throw new AppError('common.errInternal');
  return toCourseJson(view.row, 'owner', view);
}

// ── detail / edit (T-CRS-02) ────────────────────────────
export async function getCourseDetail(env: Env, cid: string, role: CourseRole) {
  // Cache key 'detail4:<school rev>': the entry carries `periods`, derived meeting times (SDD §22.10) and `owner_name`.
  const hit = await cached(env, courseNs(cid), await timetableKey(env, 'detail4'), CACHE_TTL_S, () => loadCourseView(env, cid));
  if (hit === null) throw new AppError('common.errNotFound');
  return toCourseJson(hit.row, role, hit);
}

export async function updateCourse(
  env: Env,
  cid: string,
  role: CourseRole,
  input: {
    rev: number;
    title?: string | undefined;
    semester?: string | null | undefined;
    description?: string | null | undefined;
    visible_to_students?: boolean | undefined;
    student_history_enabled?: boolean | undefined;
  },
  actorId?: string,
  meta: RequestMeta = {},
) {
  const sets: string[] = [];
  const args: unknown[] = [];
  if (input.title !== undefined) {
    sets.push('title = ?');
    args.push(input.title);
  }
  if (input.semester !== undefined) {
    sets.push('semester = ?');
    args.push(input.semester);
  }
  if (input.description !== undefined) {
    sets.push('description = ?');
    args.push(input.description);
  }
  if (input.visible_to_students !== undefined) {
    sets.push('visible_to_students = ?');
    args.push(Number(input.visible_to_students));
  }
  if (input.student_history_enabled !== undefined) {
    sets.push('student_history_enabled = ?');
    args.push(Number(input.student_history_enabled));
  }
  const before = await readCourse(env, cid);
  const row = await env.DB.prepare(
    `UPDATE courses SET ${sets.join(', ')}, rev = rev + 1, updated_at = ? WHERE id = ? AND rev = ? AND deleted_at IS NULL RETURNING *`,
  )
    .bind(...args, now(), cid, input.rev)
    .first<CourseRow>();
  if (row === null) {
    const current = await readCourse(env, cid);
    if (current === null) throw new AppError('common.errNotFound');
    throw new AppError('common.errConflict', { extra: { current_rev: current.rev } });
  }
  const visibilityChanged = before !== null && before.visible_to_students !== row.visible_to_students;
  const historyChanged = before !== null && before.student_history_enabled !== row.student_history_enabled;
  if ((visibilityChanged || historyChanged) && actorId !== undefined) {
    await auditStmt(env, {
      actorId,
      courseId: cid,
      action: 'course.settings',
      targetType: 'course',
      targetId: cid,
      details: { visible_to_students: row.visible_to_students === 1, student_history_enabled: row.student_history_enabled === 1 },
      ...meta,
    }).run();
  }
  await bumpVersion(env, courseNs(cid));
  // Students' "my courses" lists filter on visibility (T-CRS-06).
  if (visibilityChanged) await bumpMemberCourseLists(env, cid, 'student');
  const view = await loadCourseView(env, cid);
  if (view === null) throw new AppError('common.errNotFound');
  return toCourseJson(view.row, role, view);
}

// ── timetable: meetings and the course's period table (SDD §22.10) ──
/** Every meeting must fit the table: 400 fields.meetings.<i>.period_from|period_to = meetingPeriodRange. */
function checkMeetingsFit(meetings: readonly MeetingInput[], length: number, prefix = 'meetings'): void {
  const fields: Record<string, string> = {};
  meetings.forEach((m, i) => {
    if (m.period_from >= length) fields[`${prefix}.${i}.period_from`] = 'courses.validation.meetingPeriodRange';
    else if (m.period_to >= length) fields[`${prefix}.${i}.period_to`] = 'courses.validation.meetingPeriodRange';
  });
  if (Object.keys(fields).length > 0) throw new AppError('common.errValidation', { extra: { fields } });
}

function meetingRows(meetings: readonly MeetingInput[]) {
  return [...meetings]
    .sort((a, b) => a.weekday - b.weekday || a.period_from - b.period_from)
    .map((m, i) => ({ id: uuidv7(), ...m, sort: i }));
}

function replaceMeetingsStmts(env: Env, cid: string, rows: ReturnType<typeof meetingRows>, t: number): D1PreparedStatement[] {
  return [
    env.DB.prepare(`DELETE FROM course_meetings WHERE course_id = ?`).bind(cid),
    // Guarded on the course still existing, so a concurrent delete cannot leave orphan rows.
    env.DB.prepare(
      `INSERT INTO course_meetings (id, course_id, weekday, period_from, period_to, location, sort, created_at)
       SELECT json_extract(value, '$.id'), ?1, json_extract(value, '$.weekday'), json_extract(value, '$.period_from'),
              json_extract(value, '$.period_to'), json_extract(value, '$.location'), json_extract(value, '$.sort'), ?3
         FROM json_each(?2) WHERE EXISTS (SELECT 1 FROM courses WHERE id = ?1 AND deleted_at IS NULL)`,
    ).bind(cid, JSON.stringify(rows), t),
  ];
}

/** Course caches + every member's "my courses" list (both carry the timetable). */
async function bumpTimetable(env: Env, cid: string): Promise<void> {
  await bumpVersion(env, courseNs(cid));
  await bumpMemberCourseLists(env, cid);
}

async function readTimetable(env: Env, cid: string): Promise<Timetable> {
  const view = await loadCourseView(env, cid);
  if (view === null) throw new AppError('common.errNotFound');
  return { periods: view.periods, meetings: view.meetings };
}

/** PUT /courses/{cid}/meetings: replace the whole set (shape, overlaps and count checked by zod; indices here). */
export async function replaceMeetings(
  env: Env,
  cid: string,
  actorId: string,
  meetings: MeetingInput[],
  meta: RequestMeta,
): Promise<Timetable> {
  const row = await readCoursePeriodsRow(env, cid);
  if (row === null) throw new AppError('common.errNotFound');
  checkMeetingsFit(
    meetings,
    resolvePeriods(parsePeriods(row.periods_json), 'course', parsePeriods(row.school_periods_json)).periods.length,
  );

  const t = now();
  const rows = meetingRows(meetings);
  const res = await env.DB.batch([
    ...replaceMeetingsStmts(env, cid, rows, t),
    env.DB.prepare(`UPDATE courses SET updated_at = ? WHERE id = ? AND deleted_at IS NULL`).bind(t, cid),
    auditStmt(env, {
      actorId,
      courseId: cid,
      action: 'course.meetings',
      targetType: 'course',
      targetId: cid,
      details: { count: rows.length },
      ...meta,
    }),
  ]);
  if ((res[2]?.meta.changes ?? 0) === 0) throw new AppError('common.errNotFound');
  await bumpTimetable(env, cid);
  return readTimetable(env, cid);
}

/**
 * PUT (periods) / DELETE (null) /courses/{cid}/periods. Existing meetings must fit the new effective table:
 * either the request also sends replacement `meetings` (validated against the new table and written in the
 * same batch), or every stored meeting must already fit — otherwise 400 fields.periods =
 * courses.validation.periodsMeetingOutOfRange. The fit check is part of the UPDATE, so it is race-free.
 */
export async function setCoursePeriods(
  env: Env,
  cid: string,
  actorId: string,
  periods: Period[] | null,
  meetings: MeetingInput[] | undefined,
  meta: RequestMeta,
): Promise<Timetable> {
  const row = await readCoursePeriodsRow(env, cid);
  if (row === null) throw new AppError('common.errNotFound');
  const length = periods?.length ?? resolvePeriods(null, 'course', parsePeriods(row.school_periods_json)).periods.length;
  if (meetings !== undefined) checkMeetingsFit(meetings, length);
  const t = now();
  const json = periods === null ? null : JSON.stringify(periods);
  const rows = meetings === undefined ? undefined : meetingRows(meetings);
  const stmts: D1PreparedStatement[] = [
    rows === undefined
      ? env.DB.prepare(
          `UPDATE courses SET periods_json = ?1, updated_at = ?2 WHERE id = ?3 AND deleted_at IS NULL
             AND NOT EXISTS (SELECT 1 FROM course_meetings WHERE course_id = ?3 AND period_to >= ?4)`,
        ).bind(json, t, cid, length)
      : env.DB.prepare(`UPDATE courses SET periods_json = ?1, updated_at = ?2 WHERE id = ?3 AND deleted_at IS NULL`).bind(json, t, cid),
  ];
  if (rows !== undefined) stmts.push(...replaceMeetingsStmts(env, cid, rows, t));
  const res = await env.DB.batch(stmts);
  if ((res[0]?.meta.changes ?? 0) === 0) {
    if ((await readCourse(env, cid)) === null) throw new AppError('common.errNotFound');
    throw new AppError('common.errValidation', { extra: { fields: { periods: 'courses.validation.periodsMeetingOutOfRange' } } });
  }
  await auditStmt(env, {
    actorId,
    courseId: cid,
    action: 'course.periods',
    targetType: 'course',
    targetId: cid,
    details: { ...(periods === null ? { cleared: true } : { count: periods.length }), ...(rows ? { meetings: rows.length } : {}) },
    ...meta,
  }).run();
  await bumpTimetable(env, cid);
  return readTimetable(env, cid);
}

/** Invalidate the "my courses" cache of a course's active members (all, or one course role). Best effort. */
export async function bumpMemberCourseLists(env: Env, cid: string, role?: CourseRole): Promise<void> {
  const { results } = await env.DB.prepare(
    `SELECT user_id FROM course_members WHERE course_id = ? AND status = 'active' ${role ? 'AND course_role = ?' : ''}`,
  )
    .bind(...(role ? [cid, role] : [cid]))
    .all<{ user_id: string }>();
  for (let i = 0; i < results.length; i += 50) {
    const settled = await Promise.allSettled(results.slice(i, i + 50).map((r) => bumpVersion(env, userCoursesNs(r.user_id))));
    for (const s of settled)
      if (s.status === 'rejected')
        console.warn(JSON.stringify({ level: 'warn', msg: 'kv version bump failed', course_id: cid, err: String(s.reason) }));
  }
}

// ── join codes (T-CRS-03) ───────────────────────────────
export async function resetJoinCode(env: Env, cid: string, actorId: string, meta: RequestMeta): Promise<{ join_code: string }> {
  for (let attempt = 0; ; attempt++) {
    const code = generateJoinCode();
    try {
      await env.DB.batch([
        env.DB.prepare(`UPDATE courses SET join_code = ?, join_code_enabled = 1, updated_at = ? WHERE id = ? AND deleted_at IS NULL`).bind(
          code,
          now(),
          cid,
        ),
        auditStmt(env, { actorId, courseId: cid, action: 'course.join_code_reset', targetType: 'course', targetId: cid, ...meta }),
      ]);
      await bumpVersion(env, courseNs(cid));
      return { join_code: code };
    } catch (e) {
      if (attempt < 5 && isUniqueViolation(e, 'join_code')) continue;
      throw e;
    }
  }
}

export async function disableJoinCode(env: Env, cid: string, actorId: string, meta: RequestMeta): Promise<void> {
  await env.DB.batch([
    env.DB.prepare(`UPDATE courses SET join_code = NULL, join_code_enabled = 0, updated_at = ? WHERE id = ? AND deleted_at IS NULL`).bind(
      now(),
      cid,
    ),
    auditStmt(env, { actorId, courseId: cid, action: 'course.join_code_disable', targetType: 'course', targetId: cid, ...meta }),
  ]);
  await bumpVersion(env, courseNs(cid));
}

// ── join by code (S-CRS-01) ─────────────────────────────
export async function joinByCode(
  env: Env,
  user: { id: string; role: string },
  code: string,
): Promise<{ course_id: string; already_member: boolean }> {
  // Students and teachers may join as students (a teacher can also take someone else's course);
  // global ta accounts may not use the student side (C-AUTH-03), and admins are not students either.
  if (user.role !== 'student' && user.role !== 'teacher') throw new AppError('courses.errNotStudentAccount');
  const guard = outcomeGuard(env, 'join-code-fail', POLICY.JOIN_CODE_FAIL_LIMIT, user.id);
  await guard.check();

  const course = await env.DB.prepare(
    `SELECT id, archived_at FROM courses WHERE join_code = ? AND join_code_enabled = 1 AND deleted_at IS NULL`,
  )
    .bind(code)
    .first<{ id: string; archived_at: number | null }>();
  if (course === null) {
    await guard.fail();
    throw new AppError('courses.errJoinCodeInvalid');
  }
  // SDD §22.11: an archived course keeps its join code but refuses new members (existing ones are unaffected).
  if (course.archived_at !== null) {
    if ((await membershipOf(env, course.id, user.id))?.status === 'active') return { course_id: course.id, already_member: true };
    throw new AppError('courses.errArchived');
  }
  const existing = await membershipOf(env, course.id, user.id);
  if (existing?.status === 'active') return { course_id: course.id, already_member: true };
  if ((await activeStudentCount(env, course.id)) >= POLICY.ROSTER_MAX) throw new AppError('courses.errRosterFull');

  const profile = await env.DB.prepare(`SELECT default_student_no FROM users WHERE id = ?`)
    .bind(user.id)
    .first<{ default_student_no: string | null }>();
  const write = (studentNo: string | null) =>
    env.DB.batch([upsertStudentStmt(env, course.id, user.id, studentNo, 'join_code'), bumpStatsRevStmt(env, course.id)]);
  try {
    await write(profile?.default_student_no ?? null);
  } catch (e) {
    // Someone in the course already holds this student number: join without it; staff can fix it later.
    if (!isUniqueViolation(e, 'student_no')) throw e;
    await write(null);
  }
  await Promise.all([bumpVersion(env, userCoursesNs(user.id)), bumpVersion(env, courseNs(course.id)), notifyRosterChanged(env, course.id)]);
  return { course_id: course.id, already_member: false };
}

// ── folders (T-CRS-04) ──────────────────────────────────
interface FolderRow {
  id: string;
  course_id: string;
  name: string;
  sort: number;
  auto_date: string | null;
  created_at: number;
}
const toFolderJson = (f: FolderRow) => ({
  id: f.id,
  course_id: f.course_id,
  name: f.name,
  sort: f.sort,
  auto_date: f.auto_date,
  created_at: f.created_at,
});

export async function listFolders(env: Env, cid: string) {
  const { results } = await env.DB.prepare(`SELECT * FROM folders WHERE course_id = ? AND deleted_at IS NULL ORDER BY sort, created_at, id`)
    .bind(cid)
    .all<FolderRow>();
  return results.map(toFolderJson);
}

export async function createFolder(env: Env, cid: string, input: { name: string; sort?: number | undefined }) {
  const id = uuidv7();
  const row = await env.DB.prepare(
    `INSERT INTO folders (id, course_id, name, sort, created_at)
     VALUES (?1, ?2, ?3, COALESCE(?4, (SELECT COALESCE(MAX(sort), -1) + 1 FROM folders WHERE course_id = ?2 AND deleted_at IS NULL)), ?5) RETURNING *`,
  )
    .bind(id, cid, input.name, input.sort ?? null, now())
    .first<FolderRow>();
  if (row === null) throw new AppError('common.errInternal');
  return toFolderJson(row);
}

export async function updateFolder(env: Env, fid: string, input: { name?: string | undefined; sort?: number | undefined }) {
  const row = await env.DB.prepare(
    `UPDATE folders SET name = COALESCE(?, name), sort = COALESCE(?, sort) WHERE id = ? AND deleted_at IS NULL RETURNING *`,
  )
    .bind(input.name ?? null, input.sort ?? null, fid)
    .first<FolderRow>();
  if (row === null) throw new AppError('common.errNotFound');
  return toFolderJson(row);
}

/** Soft delete. Activities keep their folder_id and appear unfiled (M3). Idempotent. */
export async function deleteFolder(env: Env, fid: string): Promise<void> {
  await env.DB.prepare(`UPDATE folders SET deleted_at = ? WHERE id = ? AND deleted_at IS NULL`).bind(now(), fid).run();
}
