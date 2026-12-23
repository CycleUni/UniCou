/**
 * Photo answers expire (SDD §12.6), like submitted homework files (services/assignments/fileRetention.ts, same periods):
 * POLICY.HW_FILE_RETENTION_DAYS after the activity closes, unless staff keep them longer (POLICY.HW_FILE_MAX_KEEP_DAYS in
 * all). Staff are told POLICY.HW_FILE_NOTICE_DAYS before. Only the pictures go; answers, notes and marks stay.
 *
 * The cleanup decides per picture, not per activity: a stored picture older than the retention goes unless an answer of an
 * existing activity's current run still keeps it. So pictures nobody handed in, of a cleared run or of a deleted activity go too.
 */
import { and, asc, eq, isNull, lt, sql, type SQL } from 'drizzle-orm';
import { activities, activityImageRetention, activityItems, courses, createDb, files, responses } from '../../db';
import type { Env } from '../../env';
import { AppError } from '../../lib/errors';
import { POLICY } from '../../lib/policy';
import { inList } from '../../lib/sql';
import { DAY, now } from '../../lib/time';
import { auditInsert, type RequestMeta } from '../admin/audit';
import { notifyCourseChanged } from '../live/liveClient';
import { pushStaffExpiry } from '../notify/staffExpiry';

const RETAIN = POLICY.HW_FILE_RETENTION_DAYS * DAY;
const NOTICE = POLICY.HW_FILE_NOTICE_DAYS * DAY;
const MAX_KEEP = POLICY.HW_FILE_MAX_KEEP_DAYS * DAY;
/** Activities noticed per run, and pictures deleted per run (one R2 call takes at most 1,000 keys). */
const NOTICE_BATCH = 50;
const FILE_BATCH = 500;

interface Closed {
  id: string;
  status: string;
  closed_at: number | null;
}

/** When the pictures of a closed activity go. A later close (played again, make-up) counts from that close. */
const expiresAt = (closedAt: number, keepUntil: number | null): number => Math.max(closedAt + RETAIN, keepUntil ?? 0);

const expirySql = sql<number>`GREATEST(${activities.closedAt} + ${RETAIN}, COALESCE(${activityImageRetention.keepUntil}, 0))`;

async function keptUntil(env: Env, id: string): Promise<number | null> {
  const r = activityImageRetention;
  const [row] = await createDb(env.UNICOU_DB).select({ keep_until: r.keepUntil }).from(r).where(eq(r.activityId, id)).limit(1);
  return row?.keep_until ?? null;
}

/** Whether the activity's pictures are past their time. Reads the database only when that is possible at all. */
export async function imagesExpired(env: Env, a: Closed): Promise<boolean> {
  if (a.status !== 'closed' || a.closed_at === null || a.closed_at + RETAIN > now()) return false;
  return expiresAt(a.closed_at, await keptUntil(env, a.id)) <= now();
}

/** `images_expire_at` / `images_expired` for the staff JSON of a closed activity that takes photo answers, else nothing. */
export async function imageRetentionJson(env: Env, a: Closed, items: readonly { type: string; require_image: number }[]) {
  if (a.status !== 'closed' || a.closed_at === null || !items.some((i) => i.type === 'image' || i.require_image === 1)) return {};
  const at = expiresAt(a.closed_at, await keptUntil(env, a.id));
  return { images_expire_at: at, images_expired: at <= now() };
}

/** Staff: keep the pictures another year, never beyond the maximum. */
export async function keepImages(env: Env, id: string, actorId: string, meta: RequestMeta) {
  const db = createDb(env.UNICOU_DB);
  const [a] = await db
    .select({ course_id: activities.courseId, status: activities.status, closed_at: activities.closedAt })
    .from(activities)
    .where(and(eq(activities.id, id), isNull(activities.deletedAt)))
    .limit(1);
  if (!a) throw new AppError('common.errNotFound');
  if (a.status !== 'closed' || a.closed_at === null) throw new AppError('live.errNotClosed');
  const current = expiresAt(a.closed_at, await keptUntil(env, id));
  if (current <= now()) throw new AppError('live.errImagesExpired');
  const next = Math.min(current + RETAIN, a.closed_at + MAX_KEEP);
  if (next <= current) throw new AppError('live.errImagesKeepMax');
  const r = activityImageRetention;
  await db
    .insert(r)
    .values({ activityId: id, keepUntil: next, notifiedAt: null })
    .onConflictDoUpdate({ target: r.activityId, set: { keepUntil: next, notifiedAt: null } });
  await auditInsert(db, {
    actorId,
    courseId: a.course_id,
    action: 'activity.keep_images',
    targetType: 'activity',
    targetId: id,
    details: { images_expire_at: next },
    ...meta,
  });
  await notifyCourseChanged(env, a.course_id, { scope: 'activities', audience: 'staff', id });
  return { images_expire_at: next, images_expired: false };
}

/** An answer that still keeps the picture: current run of an existing activity, not closed yet or not past its time. */
const stillKept = (t: number): SQL => sql`EXISTS (
  SELECT 1 FROM ${responses}
    JOIN ${activities} ON ${activities.id} = ${responses.activityId} AND ${activities.runNo} = ${responses.runNo}
    LEFT JOIN ${activityImageRetention} ON ${activityImageRetention.activityId} = ${activities.id}
   WHERE ${responses.userId} = ${files.ownerId} AND position(${files.id} IN ${responses.answerJson}) > 0
     AND ${activities.deletedAt} IS NULL
     AND (${activities.status} <> 'closed' OR ${activities.closedAt} IS NULL OR ${expirySql} > ${t}))`;

/**
 * Deletes the stored pictures past their time and marks the rows `expired` (the answer keeps naming the file). A failed
 * delete throws before anything is marked, so the next run tries again.
 */
export async function expireAnswerImages(env: Env): Promise<{ files: number; backlog: boolean }> {
  const db = createDb(env.UNICOU_DB);
  const t = now();
  const rows = await db
    .select({ id: files.id, r2_key: files.r2Key })
    .from(files)
    .where(
      and(eq(files.purpose, 'answer_image'), eq(files.status, 'committed'), lt(files.committedAt, t - RETAIN), sql`NOT ${stillKept(t)}`),
    )
    .orderBy(asc(files.committedAt))
    .limit(FILE_BATCH + 1);
  const due = rows.slice(0, FILE_BATCH);
  if (due.length === 0) return { files: 0, backlog: false };
  await env.UNICOU_R2_FILES.delete(due.map((f) => f.r2_key));
  await db
    .update(files)
    .set({ status: 'expired' })
    .where(
      and(
        inList(
          files.id,
          due.map((f) => f.id),
        ),
        eq(files.status, 'committed'),
      ),
    );
  return { files: due.length, backlog: rows.length > FILE_BATCH };
}

/** Tells the course staff (a push to those with a device), once per close or extension, that the pictures go within the notice period. */
export async function noticeExpiringImages(env: Env): Promise<{ activities: number; pushed: number }> {
  const db = createDb(env.UNICOU_DB);
  const t = now();
  const r = activityImageRetention;
  const due = await db
    .select({ id: activities.id, course_id: activities.courseId, title: activities.title, course_title: courses.title })
    .from(activities)
    .innerJoin(courses, and(eq(courses.id, activities.courseId), isNull(courses.deletedAt)))
    .leftJoin(r, eq(r.activityId, activities.id))
    .where(
      and(
        isNull(activities.deletedAt),
        eq(activities.status, 'closed'),
        lt(activities.closedAt, t + NOTICE - RETAIN),
        sql`${expirySql} > ${t} AND ${expirySql} < ${t + NOTICE}`,
        // A notice from before the last close was about an earlier run.
        sql`COALESCE(${r.notifiedAt}, 0) < ${activities.closedAt}`,
        sql`EXISTS (SELECT 1 FROM ${responses} JOIN ${activityItems} ON ${activityItems.id} = ${responses.itemId}
             WHERE ${responses.activityId} = ${activities.id} AND ${responses.runNo} = ${activities.runNo}
               AND (${activityItems.type} = 'image' OR ${activityItems.requireImage} = 1))`,
      ),
    )
    .orderBy(asc(activities.closedAt))
    .limit(NOTICE_BATCH);
  let pushed = 0;
  for (const a of due) {
    pushed += await pushStaffExpiry(env, 'answerimages', a);
    await db
      .insert(r)
      .values({ activityId: a.id, notifiedAt: t })
      .onConflictDoUpdate({ target: r.activityId, set: { notifiedAt: t } });
  }
  return { activities: due.length, pushed };
}
