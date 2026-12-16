/** A course's unclaimed invitations: what is about to lapse, and renewal by staff (accounts/invitations.ts). */
import type { Env } from '../../env';
import { AppError } from '../../lib/errors';
import { POLICY } from '../../lib/policy';
import { now } from '../../lib/time';
import { renewInvites } from '../accounts/invitations';
import { audit, type RequestMeta } from '../admin/audit';
import { membershipOf } from './members';

/** Active members (students and TAs) still waiting to claim an invitation that has an end. */
const PENDING = `FROM course_members m JOIN users u ON u.id = m.user_id
  WHERE m.course_id = ?1 AND m.status = 'active' AND u.activated_at IS NULL AND u.deleted_at IS NULL
    AND u.invite_expires_at IS NOT NULL`;

export interface InviteSummary {
  pending: number;
  /** Of those, how many lapse within `warning_days`. */
  expiring_soon: number;
  earliest_expires_at: number | null;
  warning_days: number;
}

export async function inviteSummary(env: Env, courseId: string): Promise<InviteSummary> {
  const row = await env.UNICOU_DB.prepare(
    `SELECT COUNT(*) AS pending, COALESCE(SUM(u.invite_expires_at < ?2), 0) AS soon, MIN(u.invite_expires_at) AS earliest ${PENDING}`,
  )
    .bind(courseId, now() + POLICY.INVITE_EXPIRY_WARNING)
    .first<{ pending: number; soon: number; earliest: number | null }>();
  return {
    pending: row?.pending ?? 0,
    expiring_soon: row?.soon ?? 0,
    earliest_expires_at: row?.earliest ?? null,
    warning_days: POLICY.INVITE_EXPIRY_WARNING / 86_400_000,
  };
}

/** Staff renew every unclaimed invitation of the course, or the one of [userId]. */
export async function renewCourseInvites(env: Env, courseId: string, actorId: string, meta: RequestMeta, userId?: string) {
  if (userId !== undefined && (await membershipOf(env, courseId, userId))?.status !== 'active') throw new AppError('common.errNotFound');
  const { results } = await env.UNICOU_DB.prepare(`SELECT u.id ${PENDING} AND (?2 IS NULL OR u.id = ?2)`)
    .bind(courseId, userId ?? null)
    .all<{ id: string }>();
  if (userId !== undefined && results.length === 0) throw new AppError('roster.errInviteNotPending');
  const ids = results.map((r) => r.id);
  const r = await renewInvites(env, ids);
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
