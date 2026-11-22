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
import { groupMeetings, listMeetings, type MeetingJson, type MeetingRow, meetingsStmt } from './meetings';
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
  rev: number;
  created_at: number;
  updated_at: number;
}

export function toCourseJson(row: CourseRow, role: CourseRole, meetings: MeetingJson[]) {
  const base = {
    id: row.id,
    title: row.title,
    semester: row.semester,
    description: row.description,
    role,
    visible_to_students: row.visible_to_students === 1,
    student_history_enabled: row.student_history_enabled === 1,
    created_at: row.created_at,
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

// ── my courses (S-CRS-02) ───────────────────────────────
export interface MyCourse {
  id: string;
  title: string;
  semester: string | null;
  created_at: number;
  role: CourseRole;
  visible_to_students: boolean;
  meetings: MeetingJson[];
}

/**
 * The caller's courses: active memberships of undeleted courses; students only see courses visible to
 * students (T-CRS-06). Also the course set of GET /me/home, so these rules live here only.
 */
export async function listMyCourses(env: Env, userId: string): Promise<MyCourse[]> {
  // Cache key 'list2': entries carry `meetings` (SDD §22.10); older 'list' entries are never read again.
  return cached(env, userCoursesNs(userId), 'list2', CACHE_TTL_S, async () => {
    const mine = `SELECT c.id FROM course_members cm JOIN courses c ON c.id = cm.course_id
        WHERE cm.user_id = ?1 AND cm.status = 'active' AND c.deleted_at IS NULL
          AND (cm.course_role <> 'student' OR c.visible_to_students = 1)`;
    const [courses, meetings] = await env.DB.batch([
      env.DB.prepare(
        `SELECT c.id, c.title, c.semester, c.created_at, cm.course_role AS role, c.visible_to_students
           FROM course_members cm JOIN courses c ON c.id = cm.course_id
          WHERE cm.user_id = ?1 AND cm.status = 'active' AND c.deleted_at IS NULL
            AND (cm.course_role <> 'student' OR c.visible_to_students = 1)
          ORDER BY c.created_at DESC, c.id DESC`,
      ).bind(userId),
      env.DB.prepare(
        `SELECT course_id, id, weekday, start_time, end_time, location FROM course_meetings
          WHERE course_id IN (${mine}) ORDER BY weekday, start_time, sort, id`,
      ).bind(userId),
    ]);
    const byCourse = groupMeetings((meetings?.results ?? []) as MeetingRow[]);
    const rows = (courses?.results ?? []) as {
      id: string;
      title: string;
      semester: string | null;
      created_at: number;
      role: CourseRole;
      visible_to_students: number;
    }[];
    // T-CRS-06: staff see hidden courses marked as such.
    return rows.map((r) => ({ ...r, visible_to_students: r.visible_to_students === 1, meetings: byCourse.get(r.id) ?? [] }));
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
  const row = await readCourse(env, id);
  if (row === null) throw new AppError('common.errInternal');
  return toCourseJson(row, 'owner', []);
}

// ── detail / edit (T-CRS-02) ────────────────────────────
export async function getCourseDetail(env: Env, cid: string, role: CourseRole) {
  // Cache key 'detail2': the entry carries the meetings (SDD §22.10).
  const hit = await cached(env, courseNs(cid), 'detail2', CACHE_TTL_S, async () => {
    const [course, meetings] = await env.DB.batch([
      env.DB.prepare(`SELECT * FROM courses WHERE id = ? AND deleted_at IS NULL`).bind(cid),
      meetingsStmt(env, [cid]),
    ]);
    const row = (course?.results[0] as CourseRow | undefined) ?? null;
    return row === null ? null : { row, meetings: groupMeetings((meetings?.results ?? []) as MeetingRow[]).get(cid) ?? [] };
  });
  if (hit === null) throw new AppError('common.errNotFound');
  return toCourseJson(hit.row, role, hit.meetings);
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
  return toCourseJson(row, role, await listMeetings(env, cid));
}

// ── meeting times (timetable, SDD §22.10) ───────────────
/** Replace the whole set (validated by putMeetingsBody: times, overlaps, count). */
export async function replaceMeetings(
  env: Env,
  cid: string,
  actorId: string,
  meetings: { weekday: number; start_time: string; end_time: string; location: string | null }[],
  meta: RequestMeta,
): Promise<{ meetings: MeetingJson[] }> {
  const t = now();
  const rows = [...meetings]
    .sort((a, b) => a.weekday - b.weekday || a.start_time.localeCompare(b.start_time))
    .map((m, i) => ({ id: uuidv7(), ...m, sort: i }));
  const res = await env.DB.batch([
    // Guarded on the course still existing, so a concurrent delete cannot leave orphan rows.
    env.DB.prepare(`DELETE FROM course_meetings WHERE course_id = ?`).bind(cid),
    env.DB.prepare(
      `INSERT INTO course_meetings (id, course_id, weekday, start_time, end_time, location, sort, created_at)
       SELECT json_extract(value, '$.id'), ?1, json_extract(value, '$.weekday'), json_extract(value, '$.start_time'),
              json_extract(value, '$.end_time'), json_extract(value, '$.location'), json_extract(value, '$.sort'), ?3
         FROM json_each(?2) WHERE EXISTS (SELECT 1 FROM courses WHERE id = ?1 AND deleted_at IS NULL)`,
    ).bind(cid, JSON.stringify(rows), t),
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
  // Same caches as a course edit, plus every member's "my courses" list (it carries the meetings).
  await bumpVersion(env, courseNs(cid));
  await bumpMemberCourseLists(env, cid);
  return { meetings: rows.map(({ id, weekday, start_time, end_time, location }) => ({ id, weekday, start_time, end_time, location })) };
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
  // Global ta accounts may not use the student side (C-AUTH-03); teachers/admins are not students either.
  if (user.role !== 'student') throw new AppError('courses.errNotStudentAccount');
  const guard = outcomeGuard(env, 'join-code-fail', POLICY.JOIN_CODE_FAIL_LIMIT, user.id);
  await guard.check();

  const course = await env.DB.prepare(`SELECT id FROM courses WHERE join_code = ? AND join_code_enabled = 1 AND deleted_at IS NULL`)
    .bind(code)
    .first<{ id: string }>();
  if (course === null) {
    await guard.fail();
    throw new AppError('courses.errJoinCodeInvalid');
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
