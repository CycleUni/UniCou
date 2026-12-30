/**
 * Which courses are a school's, in one place (docs/04-admin.md §4.4): the admin pages, the statistics and the alert report must agree.
 * A course imported for a school is that school's, whoever teaches it; any other course is its owner's school's.
 */
import { sql, type SQL } from 'drizzle-orm';

/**
 * [course] (the table's name or alias) is [schoolId]'s; null = every school. The two cases are apart, and the owners a list, so that
 * Postgres reads the school's people once instead of looking up the owner of every course.
 */
export function courseOfSchool(course: SQL, schoolId: string | null): SQL {
  if (schoolId === null) return sql`TRUE`;
  return sql`(${course}.school_id = ${schoolId}
    OR (${course}.school_id IS NULL AND ${course}.owner_id IN (SELECT so.id FROM users so WHERE so.school_id = ${schoolId})))`;
}

/** Such a course that statistics count: not deleted, and not a sample somebody only tried things out in. */
export const countedCourse = (course: SQL, schoolId: string | null): SQL =>
  sql`(${course}.deleted_at IS NULL AND ${course}.is_sample = 0 AND ${courseOfSchool(course, schoolId)})`;
