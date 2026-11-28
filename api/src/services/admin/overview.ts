/** Admin overview (docs/04-admin.md §4.3): aggregate counts only, never per-user or per-answer data. */
import { and, eq, gte, isNull, notInArray, sql } from 'drizzle-orm';
import { activities, attendanceSessions, courses, createDb, guests, users } from '../../db';
import type { Env } from '../../env';
import { now } from '../../lib/time';

const DAY = 86_400_000;

export async function adminOverview(env: Env) {
  const since = now() - 7 * DAY;
  const db = createDb(env.UNICOU_DB);
  const count = sql<number>`COUNT(*)`;
  // Public-play guests are not accounts.
  const realUser = and(isNull(users.deletedAt), notInArray(users.id, db.select({ id: guests.id }).from(guests)));
  const [roles, banned, courseRows, acts, att, newUsers] = await db.batch([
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
        active: sql<number | null>`SUM(${courses.archivedAt} IS NULL)`,
        archived: sql<number | null>`SUM(${courses.archivedAt} IS NOT NULL)`,
      })
      .from(courses)
      .where(isNull(courses.deletedAt)),
    db
      .select({ n: count })
      .from(activities)
      .where(and(isNull(activities.deletedAt), gte(activities.createdAt, since))),
    db
      .select({ n: count })
      .from(attendanceSessions)
      .where(and(isNull(attendanceSessions.deletedAt), gte(attendanceSessions.createdAt, since))),
    db
      .select({ n: count })
      .from(users)
      .where(and(realUser, gte(users.createdAt, since))),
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
    courses: { active: c.active ?? 0, archived: c.archived ?? 0 },
    last_7d: { activities: n(acts), attendance_sessions: n(att), new_users: n(newUsers) },
    generated_at: now(),
  };
}
