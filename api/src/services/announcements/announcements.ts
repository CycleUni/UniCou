/**
 * Course announcements (T-FBK-01, S-FBK-01, C-FBK-01; SDD §8.3, §9.2 公告, §13).
 * Staff post a title, body and up to ANNOUNCEMENT_ATTACH_MAX attachments (committed `announcement`
 * uploads of the same course, each attached to one announcement only). Posting enqueues a push to the
 * course's students (D-18). Every member sees `is_read`; reading is explicit (PUT …/read), and the
 * list carries the viewer's unread count. Attachments removed by an edit, or belonging to a deleted
 * announcement, become `orphaned` and the cleanup cron deletes them.
 */
import type { Env } from '../../env';
import { type Cursor, type Page, toPage } from '../../lib/cursor';
import { AppError } from '../../lib/errors';
import { uuidv7 } from '../../lib/ids';
import { now } from '../../lib/time';
import { auditStmt, type RequestMeta } from '../admin/audit';
import { enqueuePush } from '../notify/push';

interface AnnouncementRow {
  id: string;
  course_id: string;
  title: string;
  body: string;
  author_id: string;
  rev: number;
  published_at: number;
  updated_at: number;
}

export interface AttachmentJson {
  file_id: string;
  name: string | null;
  content_type: string;
  size_bytes: number;
}

async function attachmentsOf(env: Env, ids: string[]): Promise<Map<string, AttachmentJson[]>> {
  const out = new Map<string, AttachmentJson[]>();
  if (ids.length === 0) return out;
  const { results } = await env.DB.prepare(
    `SELECT a.owner_id, f.id AS file_id, f.original_name AS name, f.content_type, f.size_bytes FROM attachments a JOIN files f ON f.id = a.file_id
      WHERE a.owner_type = 'announcement' AND a.owner_id IN (SELECT value FROM json_each(?)) ORDER BY a.sort`,
  )
    .bind(JSON.stringify(ids))
    .all<AttachmentJson & { owner_id: string }>();
  for (const { owner_id, ...a } of results) out.set(owner_id, [...(out.get(owner_id) ?? []), a]);
  return out;
}

function toJson(
  a: AnnouncementRow & { author_name?: string | null; is_read?: number | null },
  attachments: AttachmentJson[],
  staff: boolean,
) {
  return {
    id: a.id,
    course_id: a.course_id,
    title: a.title,
    body: a.body,
    author: { id: a.author_id, display_name: a.author_name ?? null },
    published_at: a.published_at,
    updated_at: a.updated_at,
    edited: a.updated_at > a.published_at,
    is_read: a.is_read === 1,
    attachments,
    ...(staff ? { rev: a.rev } : {}),
  };
}
export type AnnouncementJson = ReturnType<typeof toJson>;

async function mustGet(env: Env, id: string): Promise<AnnouncementRow> {
  const a = await env.DB.prepare(`SELECT * FROM announcements WHERE id = ? AND deleted_at IS NULL`).bind(id).first<AnnouncementRow>();
  if (a === null) throw new AppError('common.errNotFound');
  return a;
}

async function readOne(env: Env, id: string, viewerId: string, staff: boolean): Promise<AnnouncementJson> {
  const a = await env.DB.prepare(
    `SELECT n.*, u.display_name AS author_name,
            EXISTS (SELECT 1 FROM announcement_reads r WHERE r.announcement_id = n.id AND r.user_id = ?2) AS is_read
       FROM announcements n LEFT JOIN users u ON u.id = n.author_id WHERE n.id = ?1 AND n.deleted_at IS NULL`,
  )
    .bind(id, viewerId)
    .first<AnnouncementRow & { author_name: string | null; is_read: number }>();
  if (a === null) throw new AppError('common.errNotFound');
  return toJson(a, (await attachmentsOf(env, [id])).get(id) ?? [], staff);
}

export async function announcementCourseId(env: Env, id: string): Promise<string | null> {
  return (
    (
      await env.DB.prepare(`SELECT course_id FROM announcements WHERE id = ? AND deleted_at IS NULL`)
        .bind(id)
        .first<{ course_id: string }>()
    )?.course_id ?? null
  );
}

/**
 * Replace the attachment set. Files must be committed `announcement` uploads of this course and not
 * attached to another announcement. Files dropped from the set become `orphaned`. With `afterRev`, every
 * statement only applies when the announcement already carries that rev (i.e. the guarded UPDATE in the
 * same batch succeeded), so a lost optimistic-lock race leaves the attachments untouched.
 */
async function attachmentStmts(
  env: Env,
  courseId: string,
  id: string,
  fileIds: string[] | undefined,
  afterRev?: number,
): Promise<D1PreparedStatement[]> {
  if (fileIds === undefined) return [];
  const unique = [...new Set(fileIds)];
  if (unique.length > 0) {
    const ok = await env.DB.prepare(
      `SELECT COUNT(*) AS n FROM files f WHERE f.id IN (SELECT value FROM json_each(?1)) AND f.course_id = ?2 AND f.purpose = 'announcement'
          AND f.status = 'committed'
          AND NOT EXISTS (SELECT 1 FROM attachments a WHERE a.file_id = f.id AND NOT (a.owner_type = 'announcement' AND a.owner_id = ?3))`,
    )
      .bind(JSON.stringify(unique), courseId, id)
      .first<{ n: number }>();
    if ((ok?.n ?? 0) !== unique.length) throw new AppError('announce.errFileInvalid');
  }
  const keep = JSON.stringify(unique);
  const guard = afterRev === undefined ? '' : `AND EXISTS (SELECT 1 FROM announcements WHERE id = ?1 AND rev = ${Math.trunc(afterRev)})`;
  return [
    env.DB.prepare(
      `UPDATE files SET status = 'orphaned' WHERE status = 'committed' AND id IN
         (SELECT file_id FROM attachments WHERE owner_type = 'announcement' AND owner_id = ?1 AND file_id NOT IN (SELECT value FROM json_each(?2))) ${guard}`,
    ).bind(id, keep),
    env.DB.prepare(`DELETE FROM attachments WHERE owner_type = 'announcement' AND owner_id = ?1 ${guard}`).bind(id),
    ...(unique.length > 0
      ? [
          env.DB.prepare(
            `INSERT INTO attachments (owner_type, owner_id, file_id, sort) SELECT 'announcement', ?1, value, CAST(key AS INTEGER) FROM json_each(?2) WHERE 1 ${guard}`,
          ).bind(id, keep),
        ]
      : []),
  ];
}

// ── staff ───────────────────────────────────────────────
export async function createAnnouncement(
  env: Env,
  courseId: string,
  actorId: string,
  input: { title: string; body: string; attachment_ids?: string[] | undefined },
  meta: RequestMeta,
): Promise<AnnouncementJson> {
  const id = uuidv7();
  const t = now();
  await env.DB.batch([
    env.DB.prepare(
      `INSERT INTO announcements (id, course_id, title, body, author_id, published_at, updated_at) VALUES (?, ?, ?, ?, ?, ?, ?)`,
    ).bind(id, courseId, input.title, input.body, actorId, t, t),
    ...(await attachmentStmts(env, courseId, id, input.attachment_ids)),
    // The author has read their own announcement.
    env.DB.prepare(`INSERT INTO announcement_reads (announcement_id, user_id, read_at) VALUES (?, ?, ?)`).bind(id, actorId, t),
    auditStmt(env, { actorId, courseId, action: 'announcement.create', targetType: 'announcement', targetId: id, ...meta }),
  ]);
  await enqueuePush(env, { event: 'announcement', course_id: courseId, ref_id: id, actor_id: actorId });
  return readOne(env, id, actorId, true);
}

export async function updateAnnouncement(
  env: Env,
  id: string,
  actorId: string,
  input: { rev: number; title?: string | undefined; body?: string | undefined; attachment_ids?: string[] | undefined },
  meta: RequestMeta,
): Promise<AnnouncementJson> {
  const a = await mustGet(env, id);
  const res = await env.DB.batch([
    env.DB.prepare(
      `UPDATE announcements SET title = COALESCE(?, title), body = COALESCE(?, body), rev = rev + 1, updated_at = ?
        WHERE id = ? AND rev = ? AND deleted_at IS NULL`,
    ).bind(input.title ?? null, input.body ?? null, now(), id, input.rev),
    ...(await attachmentStmts(env, a.course_id, id, input.attachment_ids, input.rev + 1)),
    auditStmt(env, { actorId, courseId: a.course_id, action: 'announcement.update', targetType: 'announcement', targetId: id, ...meta }),
  ]);
  if ((res[0]?.meta.changes ?? 0) === 0) throw new AppError('common.errConflict', { extra: { current_rev: a.rev } });
  return readOne(env, id, actorId, true);
}

export async function deleteAnnouncement(env: Env, id: string, actorId: string, meta: RequestMeta): Promise<void> {
  const a = await mustGet(env, id);
  const t = now();
  await env.DB.batch([
    env.DB.prepare(`UPDATE announcements SET deleted_at = ?, updated_at = ? WHERE id = ? AND deleted_at IS NULL`).bind(t, t, id),
    env.DB.prepare(
      `UPDATE files SET status = 'orphaned' WHERE status = 'committed' AND id IN (SELECT file_id FROM attachments WHERE owner_type = 'announcement' AND owner_id = ?)`,
    ).bind(id),
    env.DB.prepare(`DELETE FROM attachments WHERE owner_type = 'announcement' AND owner_id = ?`).bind(id),
    env.DB.prepare(`DELETE FROM announcement_reads WHERE announcement_id = ?`).bind(id),
    auditStmt(env, { actorId, courseId: a.course_id, action: 'announcement.delete', targetType: 'announcement', targetId: id, ...meta }),
  ]);
}

// ── members ─────────────────────────────────────────────
/** Newest first; cursor key = published_at. */
export async function listAnnouncements(
  env: Env,
  courseId: string,
  viewer: { userId: string; staff: boolean },
  q: { cursor?: Cursor | undefined; limit: number },
): Promise<Page<AnnouncementJson> & { unread_count: number }> {
  const [list, unread] = await env.DB.batch([
    env.DB.prepare(
      `SELECT n.*, u.display_name AS author_name,
              EXISTS (SELECT 1 FROM announcement_reads r WHERE r.announcement_id = n.id AND r.user_id = ?2) AS is_read
         FROM announcements n LEFT JOIN users u ON u.id = n.author_id
        WHERE n.course_id = ?1 AND n.deleted_at IS NULL ${q.cursor ? 'AND (n.published_at < ?4 OR (n.published_at = ?4 AND n.id < ?5))' : ''}
        ORDER BY n.published_at DESC, n.id DESC LIMIT ?3`,
    ).bind(courseId, viewer.userId, q.limit + 1, ...(q.cursor ? [q.cursor.k, q.cursor.id] : [])),
    env.DB.prepare(
      `SELECT COUNT(*) AS n FROM announcements n WHERE n.course_id = ? AND n.deleted_at IS NULL
          AND NOT EXISTS (SELECT 1 FROM announcement_reads r WHERE r.announcement_id = n.id AND r.user_id = ?)`,
    ).bind(courseId, viewer.userId),
  ]);
  const rows = (list?.results ?? []) as (AnnouncementRow & { author_name: string | null; is_read: number })[];
  const att = await attachmentsOf(
    env,
    rows.slice(0, q.limit).map((r) => r.id),
  );
  const page = toPage(
    rows,
    q.limit,
    (r) => r.published_at,
    (r) => toJson(r, att.get(r.id) ?? [], viewer.staff),
  );
  return { ...page, unread_count: (unread?.results[0] as { n: number } | undefined)?.n ?? 0 };
}

export async function getAnnouncement(env: Env, id: string, viewer: { userId: string; staff: boolean }): Promise<AnnouncementJson> {
  return readOne(env, id, viewer.userId, viewer.staff);
}

/** GET /me/home (SDD §22.10): latest announcements across courses, unread first, then newest. */
export function latestAcrossStmt(env: Env, courseIds: readonly string[], userId: string, limit: number): D1PreparedStatement {
  return env.DB.prepare(
    `SELECT * FROM (
       SELECT n.id, n.course_id, n.title, n.published_at,
              EXISTS (SELECT 1 FROM announcement_reads r WHERE r.announcement_id = n.id AND r.user_id = ?2) AS is_read
         FROM announcements n WHERE n.course_id IN (SELECT value FROM json_each(?1)) AND n.deleted_at IS NULL)
      ORDER BY is_read, published_at DESC, id DESC LIMIT ?3`,
  ).bind(JSON.stringify(courseIds), userId, limit);
}

/** Unread count across courses (the per-course list's `unread_count`, summed). */
export function unreadAcrossStmt(env: Env, courseIds: readonly string[], userId: string): D1PreparedStatement {
  return env.DB.prepare(
    `SELECT COUNT(*) AS n FROM announcements n WHERE n.course_id IN (SELECT value FROM json_each(?1)) AND n.deleted_at IS NULL
        AND NOT EXISTS (SELECT 1 FROM announcement_reads r WHERE r.announcement_id = n.id AND r.user_id = ?2)`,
  ).bind(JSON.stringify(courseIds), userId);
}

/** S-FBK-01 unread marks. Idempotent. */
export async function markRead(env: Env, id: string, userId: string): Promise<void> {
  await env.DB.prepare(`INSERT OR IGNORE INTO announcement_reads (announcement_id, user_id, read_at) VALUES (?, ?, ?)`)
    .bind(id, userId, now())
    .run();
}

/** Marks every current announcement of the course read for the user. */
export async function markAllRead(env: Env, courseId: string, userId: string): Promise<void> {
  await env.DB.prepare(
    `INSERT OR IGNORE INTO announcement_reads (announcement_id, user_id, read_at)
     SELECT id, ?2, ?3 FROM announcements WHERE course_id = ?1 AND deleted_at IS NULL`,
  )
    .bind(courseId, userId, now())
    .run();
}
