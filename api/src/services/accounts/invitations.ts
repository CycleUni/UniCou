/**
 * Invitations (roster import / add by e-mail / add TA) now that no e-mail is sent. Inviting an unknown address still
 * pre-creates the account, unactivated (activated_at NULL, no password), with its enrolment or TA seat; nothing is
 * mailed. The invitee claims it by signing in with Google or Apple under the same verified address
 * (accounts/auth.ts providerSignIn), which activates it and clears invite_expires_at. An invitation expires after
 * POLICY.INVITE_TTL (each re-invite extends it); the hourly cleanup job then deletes the account and everything keyed
 * to it (enrolments, group seats, attendance marks, …). An activated account is never deleted here.
 */
import { and, eq, isNotNull, isNull, lt, or, sql, type SQL } from 'drizzle-orm';
import type { BatchItem } from 'drizzle-orm/batch';
import {
  announcementReads,
  assignmentSubmissions,
  attendanceRecords,
  courseMembers,
  createDb,
  type Database,
  calendarFeeds,
  deviceTokens,
  friendships,
  groupMembers,
  oneTimeTokens,
  peerReviews,
  personalTimetableEntries,
  refreshTokens,
  responses,
  sessionSecondFactors,
  submissions,
  userConsents,
  userIdentities,
  userPasskeys,
  users,
  webauthnChallenges,
} from '../../db';
import type { Env } from '../../env';
import { bumpVersion } from '../../lib/cache';
import { POLICY } from '../../lib/policy';
import { inList } from '../../lib/sql';
import { now } from '../../lib/time';
import { audit } from '../admin/audit';
import { courseNs } from '../courses/courses';
import { bumpStatsRev } from '../roster/members';

/** When an invitation made (or renewed) at [t] expires. */
export const inviteExpiry = (t: number): number => t + POLICY.INVITE_TTL;

/** (Re-)invite: a still-pending account's invitation runs INVITE_TTL from now. No-op for activated accounts. */
export function renewInviteQuery(db: Database, userIds: readonly string[], t: number) {
  return db
    .update(users)
    .set({ inviteExpiresAt: inviteExpiry(t) })
    .where(and(inList(users.id, userIds), isNull(users.activatedAt), isNull(users.deletedAt)));
}

export async function renewInvites(env: Env, userIds: readonly string[]): Promise<void> {
  if (userIds.length === 0) return;
  await renewInviteQuery(createDb(env.UNICOU_DB), userIds, now()).run();
}

/** Pending, never activated, and past its invitation: the only accounts this module may delete. */
function expiredPending(userId: string, t: number): SQL {
  return sql`EXISTS (SELECT 1 FROM users WHERE id = ${userId} AND activated_at IS NULL AND deleted_at IS NULL
                       AND invite_expires_at IS NOT NULL AND invite_expires_at < ${t})`;
}

export type InviteDeletion = 'deleted' | 'kept';

/**
 * Delete one expired invitation: the account and everything keyed to it, in one batch. Every statement re-checks that
 * the account is still pending and expired inside the transaction, so an account claimed meanwhile loses nothing.
 * 'kept' = not expired-pending any more, or something else still references it (a foreign key refuses the delete).
 */
export async function deleteExpiredInvitation(env: Env, userId: string, reason: 'cron' | 'sign_in'): Promise<InviteDeletion> {
  const db = createDb(env.UNICOU_DB);
  const t = now();
  const guard = expiredPending(userId, t);
  const memberships = (await db.select({ c: courseMembers.courseId }).from(courseMembers).where(eq(courseMembers.userId, userId))).map(
    (r) => r.c,
  );
  const queries: [BatchItem<'sqlite'>, ...BatchItem<'sqlite'>[]] = [
    // Course-side records of an account that never signed in (staff-made marks, group seats, enrolments).
    db.delete(attendanceRecords).where(and(eq(attendanceRecords.userId, userId), guard)),
    db.delete(submissions).where(and(eq(submissions.userId, userId), guard)),
    db.delete(responses).where(and(eq(responses.userId, userId), guard)),
    db.delete(assignmentSubmissions).where(and(eq(assignmentSubmissions.userId, userId), guard)),
    db.delete(peerReviews).where(and(or(eq(peerReviews.reviewerId, userId), eq(peerReviews.targetUserId, userId)), guard)),
    db.delete(announcementReads).where(and(eq(announcementReads.userId, userId), guard)),
    db.delete(groupMembers).where(and(eq(groupMembers.userId, userId), guard)),
    db.delete(courseMembers).where(and(eq(courseMembers.userId, userId), guard)),
    // Account-side rows (normally none for a pending account).
    db.delete(userIdentities).where(and(eq(userIdentities.userId, userId), guard)),
    db.delete(friendships).where(and(or(eq(friendships.userLo, userId), eq(friendships.userHi, userId)), guard)),
    db.delete(personalTimetableEntries).where(and(eq(personalTimetableEntries.userId, userId), guard)),
    db.delete(deviceTokens).where(and(eq(deviceTokens.userId, userId), guard)),
    db.delete(calendarFeeds).where(and(eq(calendarFeeds.userId, userId), guard)),
    db.delete(oneTimeTokens).where(and(eq(oneTimeTokens.userId, userId), guard)),
    db.delete(refreshTokens).where(and(eq(refreshTokens.userId, userId), guard)),
    db.delete(userPasskeys).where(and(eq(userPasskeys.userId, userId), guard)),
    db.delete(webauthnChallenges).where(and(eq(webauthnChallenges.userId, userId), guard)),
    db.delete(sessionSecondFactors).where(and(eq(sessionSecondFactors.userId, userId), guard)),
    db.delete(userConsents).where(and(eq(userConsents.userId, userId), guard)),
    ...memberships.map((cid) => bumpStatsRev(db, cid)),
    db
      .delete(users)
      .where(
        and(
          eq(users.id, userId),
          isNull(users.activatedAt),
          isNull(users.deletedAt),
          isNotNull(users.inviteExpiresAt),
          lt(users.inviteExpiresAt, t),
        ),
      ),
  ];
  let results: unknown[];
  try {
    results = await db.batch(queries);
  } catch (e) {
    // Referenced elsewhere (e.g. it owns something): keep it rather than break the reference, stop its expiry so the
    // job does not retry it every hour, and log it for a look.
    console.warn(JSON.stringify({ level: 'warn', msg: 'invite.delete_refused', user_id: userId, err: String(e) }));
    await db
      .update(users)
      .set({ inviteExpiresAt: null })
      .where(and(eq(users.id, userId), isNull(users.activatedAt)));
    return 'kept';
  }
  const last = results[results.length - 1] as D1Result | undefined;
  if ((last?.meta.changes ?? 0) === 0) return 'kept';
  await Promise.all(memberships.map((cid) => bumpVersion(env, courseNs(cid))));
  await audit(env, {
    actorId: null,
    action: 'account.invite_expired',
    targetType: 'user',
    targetId: userId,
    details: { reason, courses: memberships.length },
  });
  return 'deleted';
}

/**
 * Cleanup job step: delete up to CRON_BATCH_LIMIT expired invitations (oldest expiry first).
 * `backlog` = more may remain for the next run.
 */
export async function purgeExpiredInvitations(env: Env): Promise<{ deleted: number; kept: number; backlog: boolean }> {
  const t = now();
  const rows = await createDb(env.UNICOU_DB)
    .select({ id: users.id })
    .from(users)
    .where(and(isNull(users.activatedAt), isNull(users.deletedAt), isNotNull(users.inviteExpiresAt), lt(users.inviteExpiresAt, t)))
    .orderBy(users.inviteExpiresAt)
    .limit(POLICY.CRON_BATCH_LIMIT);
  let deleted = 0;
  let kept = 0;
  for (const r of rows) {
    if ((await deleteExpiredInvitation(env, r.id, 'cron')) === 'deleted') deleted++;
    else kept++;
  }
  return { deleted, kept, backlog: rows.length >= POLICY.CRON_BATCH_LIMIT };
}
