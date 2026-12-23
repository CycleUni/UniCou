/** The push that tells a course's staff that students' files will be removed soon (SDD §12.6). */
import { and, eq, inArray, isNull, sql } from 'drizzle-orm';
import { courseMembers, createDb, deviceTokens, users } from '../../db';
import type { Env } from '../../env';
import { enqueueDeliveries } from './push';

/** Returns how many staff members were sent one (those with a device). */
export async function pushStaffExpiry(
  env: Env,
  event: 'hwfiles' | 'answerimages',
  target: { id: string; course_id: string; title: string; course_title: string },
): Promise<number> {
  if (!env.FCM_SERVICE_ACCOUNT) return 0;
  const staff = await createDb(env.UNICOU_DB)
    .select({ id: users.id, locale: users.locale })
    .from(courseMembers)
    .innerJoin(users, eq(users.id, courseMembers.userId))
    .where(
      and(
        eq(courseMembers.courseId, target.course_id),
        inArray(courseMembers.courseRole, ['owner', 'ta']),
        eq(courseMembers.status, 'active'),
        isNull(users.deletedAt),
        eq(users.isActive, true),
        sql`EXISTS (SELECT 1 FROM ${deviceTokens} WHERE ${deviceTokens.userId} = ${users.id})`,
      ),
    );
  const ok = await enqueueDeliveries(
    env,
    staff.map((u) => ({
      dedupe_key: `push:${event}:${target.id}:${u.id}`,
      event,
      user_id: u.id,
      course_id: target.course_id,
      ref_id: target.id,
      locale: u.locale === 'en' ? ('en' as const) : ('zh-TW' as const),
      course_title: target.course_title,
      ref_title: target.title,
    })),
  );
  return ok ? staff.length : 0;
}
