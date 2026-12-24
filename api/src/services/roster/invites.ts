/** A course's unclaimed invitations: what is about to lapse, and renewal by staff (accounts/invitations.ts). */
import { and, eq, isNotNull, isNull, sql, type SQL } from 'drizzle-orm';
import { courseMembers, createDb, users, type Database } from '../../db';
import { read, type Read } from '../../db/read';
import type { Env } from '../../env';
import { AppError } from '../../lib/errors';
import { POLICY } from '../../lib/policy';
import { now } from '../../lib/time';
import { renewInvites } from '../accounts/invitations';
import { audit, type RequestMeta } from '../admin/audit';
import { notifyRosterChanged } from '../live/liveClient';
import { membershipOf } from './members';

/** Active members (students and TAs) still waiting to claim an invitation that has an end. */
const pending = (courseId: string): SQL => sql`FROM course_members m JOIN users u ON u.id = m.user_id
  WHERE m.course_id = ${courseId} AND m.status = 'active' AND u.activated_at IS NULL AND u.deleted_at IS NULL
    AND u.invite_expires_at IS NOT NULL`;

export interface InviteSummary {
  pending: number;
  /** Of those, how many lapse within `warning_days`. */
  expiring_soon: number;
  earliest_expires_at: number | null;
  warning_days: number;
}

/** `when`: an extra condition; nothing is counted unless it holds. */
export function inviteSummary(db: Database, courseId: string, when?: SQL): Read<InviteSummary> {
  const until = users.inviteExpiresAt;
  const counts = db
    .select({
      pending: sql<number>`COUNT(*)`,
      soon: sql<number>`COUNT(*) FILTER (WHERE ${until} < ${now() + POLICY.INVITE_EXPIRY_WARNING})`,
      earliest: sql<number | null>`MIN(${until})`,
    })
    .from(courseMembers)
    .innerJoin(users, eq(users.id, courseMembers.userId))
    .where(
      and(
        eq(courseMembers.courseId, courseId),
        eq(courseMembers.status, 'active'),
        isNull(users.activatedAt),
        isNull(users.deletedAt),
        isNotNull(until),
        when,
      ),
    );
  return read([counts], ([[row]]) => ({
    pending: row?.pending ?? 0,
    expiring_soon: row?.soon ?? 0,
    earliest_expires_at: row?.earliest ?? null,
    warning_days: POLICY.INVITE_EXPIRY_WARNING / 86_400_000,
  }));
}

/** Staff renew every unclaimed invitation of the course, or the one of [userId]. */
export async function renewCourseInvites(env: Env, courseId: string, actorId: string, meta: RequestMeta, userId?: string) {
  const results = await createDb(env.UNICOU_DB).execute<{ id: string }>(
    sql`SELECT u.id ${pending(courseId)} AND (${userId ?? null}::text IS NULL OR u.id = ${userId ?? null})`,
  );
  if (userId !== undefined && results.length === 0) {
    if ((await membershipOf(env, courseId, userId))?.status !== 'active') throw new AppError('common.errNotFound');
    throw new AppError('roster.errInviteNotPending');
  }
  const ids = results.map((r) => r.id);
  const r = await renewInvites(env, ids);
  if (r.renewed.length > 0) await notifyRosterChanged(env, courseId);
  await audit(env, {
    actorId,
    courseId,
    action: 'roster.invite_renew',
    targetType: userId === undefined ? 'course' : 'user',
    targetId: userId ?? courseId,
    details: { renewed: r.renewed.length },
    ...meta,
  });
  return {
    renewed: r.renewed.length,
    /** Signed in meanwhile: no longer an invitation. */
    activated: r.activated.length,
    /** The account service no longer knows these (import them again once they have lapsed). */
    not_renewed: ids.length - r.renewed.length - r.activated.length,
    invite_expires_at: r.renewed.length > 0 ? r.expiresAt : null,
  };
}
