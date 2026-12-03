/**
 * Admin course views (docs/04-admin.md §4.2). Metadata and counts only: no join codes, no student data.
 * `schoolId` confines a school admin to courses whose owner belongs to their school (null = every school); a course
 * outside it is 404 like a missing one.
 */
import { and, desc, eq, isNotNull, isNull, lt, or, sql, type SQL } from 'drizzle-orm';
import { activities, assignments, attendanceSessions, courseMembers, courses, createDb, users, type Database } from '../../db';
import type { Env } from '../../env';
import { type Cursor, type Page, toPage } from '../../lib/cursor';
import { AppError } from '../../lib/errors';
import { setCourseArchived } from '../courses/lifecycle';
import type { RequestMeta } from './audit';

interface CourseRow {
  id: string;
  title: string;
  semester: string | null;
  owner_id: string;
  owner_name: string;
  owner_email: string;
  archived_at: number | null;
  created_at: number;
  student_count: number;
  ta_count: number;
}

const toAdminCourse = (r: CourseRow) => ({
  id: r.id,
  title: r.title,
  semester: r.semester,
  owner: { id: r.owner_id, display_name: r.owner_name, email: r.owner_email },
  archived: r.archived_at !== null,
  archived_at: r.archived_at,
  student_count: r.student_count,
  ta_count: r.ta_count,
  created_at: r.created_at,
});

const memberCount = (role: 'student' | 'ta') =>
  sql<number>`(SELECT COUNT(*) FROM ${courseMembers} WHERE ${courseMembers.courseId} = ${courses.id} AND ${courseMembers.status} = 'active' AND ${courseMembers.courseRole} = ${role})`;

/** `courses c JOIN users u` with the CourseRow shape. The two counts differ only in a bound value, so they carry aliases. */
function adminCourseQuery(db: Database) {
  return db
    .select({
      id: courses.id,
      title: courses.title,
      semester: courses.semester,
      owner_id: courses.ownerId,
      archived_at: courses.archivedAt,
      created_at: courses.createdAt,
      owner_name: users.displayName,
      owner_email: users.email,
      student_count: memberCount('student').as('student_count'),
      ta_count: memberCount('ta').as('ta_count'),
    })
    .from(courses)
    .innerJoin(users, eq(users.id, courses.ownerId));
}

const likeEscape = (s: string): string => s.replace(/[\\%_]/g, (m) => `\\${m}`);

export async function listAdminCourses(
  env: Env,
  q: { q?: string | undefined; archived?: boolean | undefined; cursor?: Cursor | undefined; limit: number },
  schoolId: string | null,
): Promise<Page<ReturnType<typeof toAdminCourse>>> {
  const where: (SQL | undefined)[] = [isNull(courses.deletedAt)];
  if (schoolId !== null) where.push(eq(users.schoolId, schoolId));
  if (q.archived !== undefined) where.push(q.archived ? isNotNull(courses.archivedAt) : isNull(courses.archivedAt));
  if (q.q) {
    const pat = `%${likeEscape(q.q.toLowerCase())}%`;
    where.push(
      sql`(lower(${courses.title}) LIKE ${pat} ESCAPE '\\' OR lower(${users.displayName}) LIKE ${pat} ESCAPE '\\' OR ${users.email} LIKE ${pat} ESCAPE '\\')`,
    );
  }
  if (q.cursor) {
    const { k, id } = q.cursor;
    where.push(or(lt(courses.createdAt, sql`${k}`), and(eq(courses.createdAt, sql`${k}`), lt(courses.id, id))));
  }
  const results: CourseRow[] = await adminCourseQuery(createDb(env.UNICOU_DB))
    .where(and(...where))
    .orderBy(desc(courses.createdAt), desc(courses.id))
    .limit(q.limit + 1);
  return toPage(results, q.limit, (r) => r.created_at, toAdminCourse);
}

export async function getAdminCourse(env: Env, cid: string, schoolId: string | null) {
  const db = createDb(env.UNICOU_DB);
  const [row] = await adminCourseQuery(db)
    .where(and(eq(courses.id, cid), isNull(courses.deletedAt), schoolId === null ? undefined : eq(users.schoolId, schoolId)))
    .limit(1);
  if (!row) throw new AppError('common.errNotFound');
  const count = sql<number>`COUNT(*)`;
  const [acts, atts, hw] = await db.batch([
    db
      .select({ n: count })
      .from(activities)
      .where(and(eq(activities.courseId, cid), isNull(activities.deletedAt))),
    db
      .select({ n: count })
      .from(attendanceSessions)
      .where(and(eq(attendanceSessions.courseId, cid), isNull(attendanceSessions.deletedAt))),
    db
      .select({ n: count })
      .from(assignments)
      .where(and(eq(assignments.courseId, cid), isNull(assignments.deletedAt))),
  ]);
  const n = (r: { n: number }[]): number => r[0]?.n ?? 0;
  return { ...toAdminCourse(row), counts: { activities: n(acts), attendance_sessions: n(atts), assignments: n(hw) } };
}

/** Idempotent like the owner endpoint. The owner-view JSON it returns is discarded (it carries the join code). */
export async function setAdminCourseArchived(
  env: Env,
  cid: string,
  archived: boolean,
  actor: { id: string; schoolId: string | null },
  meta: RequestMeta,
) {
  await getAdminCourse(env, cid, actor.schoolId);
  await setCourseArchived(env, cid, 'student', archived, actor.id, meta);
  return getAdminCourse(env, cid, actor.schoolId);
}
