/** "Recently deleted": what staff of a course can still put back, each through its own restore route (SDD §9.2). */
import { sql, type SQL } from 'drizzle-orm';
import { createDb } from '../../db';
import type { Env } from '../../env';
import { toPage, type Cursor, type Page } from '../../lib/cursor';
import { POLICY } from '../../lib/policy';
import { DAY, MINUTE, now } from '../../lib/time';
import type { UiLocale } from '../../lib/localeText';
import { viewerTitle } from '../activities/titles';

export type DeletedKind = 'activity' | 'assignment' | 'attendance' | 'schedule' | 'folder' | 'announcement' | 'discussion' | 'reply';

export interface DeletedJson {
  kind: DeletedKind;
  id: string;
  /** The topic of a reply; null otherwise. */
  parent_id: string | null;
  /** Empty for an attendance schedule or sheet without one. A reply's is how its text starts. */
  title: string;
  deleted_at: number;
  expires_at: number;
  /** Null when the log does not say (folders are not logged). */
  deleted_by: string | null;
}

interface Row extends Record<string, unknown> {
  kind: DeletedKind;
  id: string;
  parent_id: string | null;
  title: string;
  title_kind: string | null;
  title_arg: string | null;
  deleted_at: string | number;
  deleted_by: string | null;
  locale: UiLocale;
}

/** A deletion that settles in the background stamps the row after the log line. */
const LOG_BEFORE = DAY;
const LOG_AFTER = MINUTE;

/**
 * One statement: each kind gives its newest [limit + 1] through its course index, and the page is cut from those. Who deleted it comes
 * from the audit log (ix_audit_course, the day up to the deletion). A sheet that its schedule's deletion cancelled comes back with the
 * schedule; one whose opening time has passed cannot come back (restoreAttendance); neither is listed.
 */
export async function listDeleted(
  env: Env,
  courseId: string,
  userId: string,
  q: { cursor?: Cursor | undefined; limit: number },
): Promise<Page<DeletedJson>> {
  const t = now();
  const since = t - POLICY.DELETED_RESTORE_WINDOW;
  const n = q.limit + 1;
  const before = q.cursor === undefined ? undefined : sql`(${Number(q.cursor.k)}::bigint, ${q.cursor.id})`;
  /** The newest deletions of one kind; [id] and [at] are columns of [from]. */
  const newest = (kind: DeletedKind, cols: SQL, from: SQL, at: SQL, id: SQL, where: SQL) => sql`
    (SELECT ${kind}::text AS kind, ${id} AS id, ${cols}, ${at} AS deleted_at FROM ${from}
      WHERE ${where} AND ${at} > ${since}${before === undefined ? sql`` : sql` AND (${at}, ${id}) < ${before}`}
      ORDER BY ${at} DESC, ${id} DESC LIMIT ${n})`;
  const plain = (title: SQL) => sql`NULL::text AS parent_id, ${title} AS title, NULL::text AS title_kind, NULL::text AS title_arg`;
  const own = sql`course_id = ${courseId}`;
  const byDeletion = sql`deleted_at`;
  const kinds = [
    newest('activity', sql`NULL::text AS parent_id, title, title_kind, title_arg`, sql`activities`, byDeletion, sql`id`, own),
    newest('assignment', plain(sql`title`), sql`assignments`, byDeletion, sql`id`, own),
    newest(
      'attendance',
      plain(sql`s.title`),
      sql`attendance_sessions s`,
      sql`s.deleted_at`,
      sql`s.id`,
      sql`s.course_id = ${courseId}
        AND NOT EXISTS (SELECT 1 FROM attendance_schedules p WHERE p.id = s.schedule_id AND p.deleted_at = s.deleted_at)
        AND NOT (s.status = 'cancelled' AND s.status_changed_at = s.deleted_at AND COALESCE(s.scheduled_open_at <= ${t}, FALSE))`,
    ),
    newest(
      'schedule',
      plain(sql`start_date || ' – ' || end_date || ' ' || time_of_day`),
      sql`attendance_schedules`,
      byDeletion,
      sql`id`,
      own,
    ),
    newest('folder', plain(sql`name`), sql`folders`, byDeletion, sql`id`, own),
    newest('announcement', plain(sql`title`), sql`announcements`, byDeletion, sql`id`, own),
    newest('discussion', plain(sql`title`), sql`discussion_topics`, byDeletion, sql`id`, own),
    // A reply of a deleted topic cannot be put back until the topic is.
    newest(
      'reply',
      sql`d.id AS parent_id, left(r.body, 120) AS title, NULL::text AS title_kind, NULL::text AS title_arg`,
      sql`discussion_topics d JOIN discussion_replies r ON r.topic_id = d.id`,
      sql`r.deleted_at`,
      sql`r.id`,
      sql`d.course_id = ${courseId} AND d.deleted_at IS NULL`,
    ),
  ];
  const rows = await createDb(env.UNICOU_DB).execute<Row>(sql`
    WITH page AS (
      SELECT * FROM (${sql.join(kinds, sql` UNION ALL `)}) gone ORDER BY deleted_at DESC, id DESC LIMIT ${n}
    )
    SELECT page.*, u.display_name AS deleted_by, (SELECT locale FROM users WHERE id = ${userId}) AS locale
      FROM page
      LEFT JOIN LATERAL (
        SELECT a.actor_id FROM audit_events a
         WHERE a.course_id = ${courseId} AND a.created_at > page.deleted_at - ${LOG_BEFORE} AND a.created_at <= page.deleted_at + ${LOG_AFTER}
           AND a.target_id = page.id
           AND a.action IN ('activity.delete', 'assignment.delete', 'attendance.delete', 'attendance.schedule.delete',
                            'announcement.delete', 'discussion.delete', 'discussion.reply_delete')
         ORDER BY a.created_at DESC LIMIT 1
      ) who ON TRUE
      LEFT JOIN users u ON u.id = who.actor_id
     ORDER BY page.deleted_at DESC, page.id DESC`);
  return toPage(
    [...rows],
    q.limit,
    (r) => Number(r.deleted_at),
    (r) => ({
      kind: r.kind,
      id: r.id,
      parent_id: r.parent_id,
      title:
        r.kind === 'activity'
          ? viewerTitle('staff', { kind: '', title: r.title, title_kind: r.title_kind, title_arg: r.title_arg }, [], r.locale)
          : r.title,
      deleted_at: Number(r.deleted_at),
      expires_at: Number(r.deleted_at) + POLICY.DELETED_RESTORE_WINDOW,
      deleted_by: r.deleted_by,
    }),
  );
}
