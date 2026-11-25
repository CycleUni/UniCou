/** Admin overview (docs/04-admin.md §4.3): aggregate counts only, never per-user or per-answer data. */
import type { Env } from '../../env';
import { now } from '../../lib/time';

const DAY = 86_400_000;

export async function adminOverview(env: Env) {
  const since = now() - 7 * DAY;
  const [roles, banned, pending, courses, acts, att, newUsers] = await env.DB.batch([
    env.DB.prepare(`SELECT role, admin_scope, COUNT(*) AS n FROM users WHERE deleted_at IS NULL GROUP BY role, admin_scope`),
    env.DB.prepare(`SELECT COUNT(*) AS n FROM users WHERE deleted_at IS NULL AND is_banned = 1`),
    env.DB.prepare(`SELECT COUNT(*) AS n FROM users WHERE deleted_at IS NULL AND teacher_status = 'pending'`),
    env.DB.prepare(
      `SELECT SUM(archived_at IS NULL) AS active, SUM(archived_at IS NOT NULL) AS archived FROM courses WHERE deleted_at IS NULL`,
    ),
    env.DB.prepare(`SELECT COUNT(*) AS n FROM activities WHERE deleted_at IS NULL AND created_at >= ?`).bind(since),
    env.DB.prepare(`SELECT COUNT(*) AS n FROM attendance_sessions WHERE deleted_at IS NULL AND created_at >= ?`).bind(since),
    env.DB.prepare(`SELECT COUNT(*) AS n FROM users WHERE deleted_at IS NULL AND created_at >= ?`).bind(since),
  ]);
  const n = (r: D1Result | undefined): number => (r?.results[0] as { n?: number } | undefined)?.n ?? 0;
  const users = { total: 0, student: 0, ta: 0, teacher: 0, school_admin: 0, admin: 0, banned: n(banned) };
  for (const r of (roles?.results ?? []) as { role: keyof typeof users; admin_scope: string; n: number }[]) {
    users.total += r.n;
    if (r.role === 'admin') users[r.admin_scope === 'school' ? 'school_admin' : 'admin'] += r.n;
    else users[r.role] += r.n;
  }
  const c = (courses?.results[0] ?? {}) as { active?: number | null; archived?: number | null };
  return {
    users,
    pending_teachers: n(pending),
    courses: { active: c.active ?? 0, archived: c.archived ?? 0 },
    last_7d: { activities: n(acts), attendance_sessions: n(att), new_users: n(newUsers) },
    generated_at: now(),
  };
}
