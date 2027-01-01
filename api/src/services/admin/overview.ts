/**
 * Admin overview (docs/04-admin.md §4.3): aggregate counts only, never per-user or per-answer data.
 * `schoolId` narrows every count to one school (people by users.school_id, courses and their activity by
 * courseScope.ts, as in platformStats; pending teacher applications by the school they name); null counts the whole platform.
 */
import { and, type Column, eq, gte, inArray, isNull, notInArray, sql } from 'drizzle-orm';
import { activities, attendanceSessions, contentReports, courses, createDb, guests, teacherApplications, users, runBatch } from '../../db';
import type { Env } from '../../env';
import { POLICY } from '../../lib/policy';
import { now } from '../../lib/time';
import { countedCourse } from './courseScope';

const DAY = 86_400_000;

/**
 * [imports]: the person may import for [schoolId], so its last import is named when a person has to look at it (held, or failed).
 */
export async function adminOverview(env: Env, schoolId: string | null, imports = false) {
  const t = now();
  const since = t - 7 * DAY;
  // Read along with the applications, so the page costs no statement more.
  const importRun =
    imports && schoolId !== null
      ? sql<string | null>`(SELECT jsonb_build_object('id', x.id, 'status', x.status)::text
          FROM (SELECT id, status, updated_at, ended_at FROM import_runs WHERE school_id = ${schoolId}
            ORDER BY created_at DESC, id DESC LIMIT 1) x
          WHERE (x.status = 'held' AND x.updated_at > ${t - POLICY.SCHOOL_IMPORT_UNFINISHED_TTL})
            OR (x.status = 'failed' AND x.ended_at > ${t - POLICY.SCHOOL_IMPORT_ROWS_RETENTION}))`
      : sql<string | null>`NULL`;
  const db = createDb(env.UNICOU_DB);
  const count = sql<number>`COUNT(*)`;
  // Public-play guests are not accounts.
  const realUser = and(
    isNull(users.deletedAt),
    notInArray(users.id, db.select({ id: guests.id }).from(guests)),
    schoolId === null ? undefined : eq(users.schoolId, schoolId),
  );
  const counted = countedCourse(sql`courses`, schoolId);
  const courseHere = (col: Column) => inArray(col, db.select({ id: courses.id }).from(courses).where(counted));
  const [roles, banned, courseRows, acts, att, newUsers, pending, reports] = await runBatch(db, [
    db
      .select({ role: users.role, admin_scope: users.adminScope, n: count })
      .from(users)
      .where(realUser)
      .groupBy(users.role, users.adminScope),
    db
      .select({ n: count })
      .from(users)
      .where(and(realUser, eq(users.isBanned, true))),
    db
      .select({
        active: sql<number | null>`SUM(CASE WHEN ${courses.archivedAt} IS NULL THEN 1 ELSE 0 END)`,
        archived: sql<number | null>`SUM(CASE WHEN ${courses.archivedAt} IS NOT NULL THEN 1 ELSE 0 END)`,
      })
      .from(courses)
      .where(counted),
    db
      .select({ n: count })
      .from(activities)
      .where(and(isNull(activities.deletedAt), gte(activities.createdAt, since), courseHere(activities.courseId))),
    db
      .select({ n: count })
      .from(attendanceSessions)
      .where(and(isNull(attendanceSessions.deletedAt), gte(attendanceSessions.createdAt, since), courseHere(attendanceSessions.courseId))),
    db
      .select({ n: count })
      .from(users)
      .where(and(realUser, gte(users.createdAt, since))),
    // Teacher applications waiting for review (SDD §22.33): a school admin's are those naming their school.
    db
      .select({ n: count, run: importRun })
      .from(teacherApplications)
      .where(and(eq(teacherApplications.status, 'pending'), schoolId === null ? undefined : eq(teacherApplications.schoolId, schoolId))),
    // Reports waiting (SDD §22.63): platform admins only, so a school admin's query reads none.
    db
      .select({ n: count })
      .from(contentReports)
      .where(schoolId === null ? eq(contentReports.status, 'open') : sql`false`),
  ]);
  const n = (r: { n: number }[]): number => r[0]?.n ?? 0;
  const out = { total: 0, student: 0, ta: 0, teacher: 0, school_admin: 0, admin: 0, banned: n(banned) };
  for (const r of roles) {
    out.total += r.n;
    if (r.role === 'admin') out[r.admin_scope === 'school' ? 'school_admin' : 'admin'] += r.n;
    else out[r.role] += r.n;
  }
  const c = courseRows[0] ?? { active: null, archived: null };
  return {
    users: out,
    pending_teachers: n(pending),
    import_run: JSON.parse(pending[0]?.run ?? 'null') as { id: string; status: 'held' | 'failed' } | null,
    /** Null for a school admin: reports are not theirs to see. */
    open_reports: schoolId === null ? n(reports) : null,
    courses: { active: c.active ?? 0, archived: c.archived ?? 0 },
    last_7d: { activities: n(acts), attendance_sessions: n(att), new_users: n(newUsers) },
    generated_at: now(),
  };
}
