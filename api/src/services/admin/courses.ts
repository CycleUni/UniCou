/** Admin course views (docs/04-admin.md §4.2). Metadata and counts only: no join codes, no student data. */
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

const SELECT = `SELECT c.id, c.title, c.semester, c.owner_id, c.archived_at, c.created_at,
       u.display_name AS owner_name, u.email AS owner_email,
       (SELECT COUNT(*) FROM course_members m WHERE m.course_id = c.id AND m.status = 'active' AND m.course_role = 'student') AS student_count,
       (SELECT COUNT(*) FROM course_members m WHERE m.course_id = c.id AND m.status = 'active' AND m.course_role = 'ta') AS ta_count
  FROM courses c JOIN users u ON u.id = c.owner_id`;

const likeEscape = (s: string): string => s.replace(/[\\%_]/g, (m) => `\\${m}`);

export async function listAdminCourses(
  env: Env,
  q: { q?: string | undefined; archived?: boolean | undefined; cursor?: Cursor | undefined; limit: number },
): Promise<Page<ReturnType<typeof toAdminCourse>>> {
  const where = ['c.deleted_at IS NULL'];
  const args: unknown[] = [];
  if (q.archived !== undefined) where.push(q.archived ? 'c.archived_at IS NOT NULL' : 'c.archived_at IS NULL');
  if (q.q) {
    const pat = `%${likeEscape(q.q.toLowerCase())}%`;
    where.push(`(lower(c.title) LIKE ? ESCAPE '\\' OR lower(u.display_name) LIKE ? ESCAPE '\\' OR u.email LIKE ? ESCAPE '\\')`);
    args.push(pat, pat, pat);
  }
  if (q.cursor) {
    where.push('(c.created_at < ? OR (c.created_at = ? AND c.id < ?))');
    args.push(q.cursor.k, q.cursor.k, q.cursor.id);
  }
  const { results } = await env.DB.prepare(`${SELECT} WHERE ${where.join(' AND ')} ORDER BY c.created_at DESC, c.id DESC LIMIT ?`)
    .bind(...args, q.limit + 1)
    .all<CourseRow>();
  return toPage(results, q.limit, (r) => r.created_at, toAdminCourse);
}

export async function getAdminCourse(env: Env, cid: string) {
  const row = await env.DB.prepare(`${SELECT} WHERE c.id = ? AND c.deleted_at IS NULL`).bind(cid).first<CourseRow>();
  if (row === null) throw new AppError('common.errNotFound');
  const [acts, atts, hw] = await env.DB.batch([
    env.DB.prepare(`SELECT COUNT(*) AS n FROM activities WHERE course_id = ? AND deleted_at IS NULL`).bind(cid),
    env.DB.prepare(`SELECT COUNT(*) AS n FROM attendance_sessions WHERE course_id = ? AND deleted_at IS NULL`).bind(cid),
    env.DB.prepare(`SELECT COUNT(*) AS n FROM assignments WHERE course_id = ? AND deleted_at IS NULL`).bind(cid),
  ]);
  const n = (r: D1Result | undefined): number => (r?.results[0] as { n?: number } | undefined)?.n ?? 0;
  return { ...toAdminCourse(row), counts: { activities: n(acts), attendance_sessions: n(atts), assignments: n(hw) } };
}

/** Idempotent like the owner endpoint. The owner-view JSON it returns is discarded (it carries the join code). */
export async function setAdminCourseArchived(env: Env, cid: string, archived: boolean, actorId: string, meta: RequestMeta) {
  await getAdminCourse(env, cid);
  await setCourseArchived(env, cid, 'student', archived, actorId, meta);
  return getAdminCourse(env, cid);
}
