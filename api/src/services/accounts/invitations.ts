/**
 * Invitations (roster import / add by e-mail / add TA) now that no e-mail is sent. Inviting an unknown address still
 * pre-creates the account, unactivated (activated_at NULL, no password), with its enrollment or TA seat; nothing is
 * mailed. The invitee claims it by signing in with Google or Apple under the same verified address
 * (accounts/auth.ts providerSignIn), which activates it and clears invite_expires_at. An invitation expires after
 * POLICY.INVITE_TTL; re-inviting, staff renewal and a course being taught extend it. The hourly cleanup job then
 * deletes the account and everything keyed to it (enrollments, group seats, attendance marks, …). An activated account
 * is never deleted here.
 */
import { callAuth } from '../../lib/uniauthCall';
import { and, eq, isNotNull, isNull, lt, or, sql, type SQL } from 'drizzle-orm';
import { assignmentRevealReplies } from '../../db/reveal';
import {
  announcementReads,
  assignmentSubmissions,
  courseMembers,
  createDb,
  calendarFeeds,
  deviceTokens,
  friendships,
  groupMembers,
  notifications,
  oneTimeTokens,
  peerReviews,
  personalTimetableEntries,
  personalTimetableHistory,
  refreshTokens,
  responses,
  sessionSecondFactors,
  submissions,
  userConsents,
  userIdentities,
  userNotificationPrefs,
  userPasskeys,
  users,
  webauthnChallenges,
  raw,
  runBatch,
  writtenRows,
  type Statement,
} from '../../db';
import type { Env } from '../../env';
import { bumpVersions } from '../../lib/cache';
import { POLICY } from '../../lib/policy';
import { inList, listTable } from '../../lib/sql';
import { now } from '../../lib/time';
import { audit } from '../admin/audit';
import { courseNs } from '../courses/courses';
import { activateInvited, uniauthEnabled, unwrapAuth } from './uniauth';
import { bumpStatsRev } from '../roster/members';
import { coursesWithNumberOf, lockRosters, type Settled, settleConflictsStmt, tellSettled } from '../roster/studentNo';

/** When an invitation made (or renewed) at [t] expires. */
export const inviteExpiry = (t: number): number => t + POLICY.INVITE_TTL;

/** UniAuth's extendInvites takes at most this many ids. */
const EXTEND_CHUNK = 500;

export interface Renewal {
  /** Pending accounts that now run to at least `expiresAt`. */
  renewed: string[];
  /** Claimed through UniAuth meanwhile: marked activated here. */
  activated: string[];
  expiresAt: number;
}

/** Never shortens: a date already further away stays. */
async function extendLocal(env: Env, userIds: readonly string[], expiresAt: number): Promise<string[]> {
  if (userIds.length === 0) return [];
  const rows = await createDb(env.UNICOU_DB)
    .update(users)
    .set({ inviteExpiresAt: sql`GREATEST(COALESCE(${users.inviteExpiresAt}, 0), ${expiresAt}::bigint)` })
    .where(and(inList(users.id, userIds), isNull(users.activatedAt), isNull(users.deletedAt)))
    .returning({ id: users.id });
  return rows.map((r) => r.id);
}

/**
 * (Re-)invite: still-pending accounts run INVITE_TTL from now. No-op for activated accounts. With UniAuth on, UniAuth
 * is extended first and only what it confirms is extended here, so it never deletes an invitation before UniCou does;
 * an id it does not know is left to expire.
 */
export async function renewInvites(env: Env, userIds: readonly string[]): Promise<Renewal> {
  const expiresAt = inviteExpiry(now());
  if (!uniauthEnabled(env)) return { renewed: await extendLocal(env, userIds, expiresAt), activated: [], expiresAt };
  const renewed: string[] = [];
  const activated: string[] = [];
  for (let i = 0; i < userIds.length; i += EXTEND_CHUNK) {
    const r = unwrapAuth(
      await callAuth(() => env.UNICOU_AUTH.extendInvites({ userIds: userIds.slice(i, i + EXTEND_CHUNK), expiresAt }), {
        name: 'extendInvites',
      }),
    );
    // UniAuth may hold a later date than asked (another product's invite): group so both sides store the same one.
    const byExpiry = new Map<number, string[]>();
    for (const v of r.invites) byExpiry.set(v.expiresAt, [...(byExpiry.get(v.expiresAt) ?? []), v.userId]);
    for (const [at, ids] of byExpiry) renewed.push(...(await extendLocal(env, ids, at)));
    await activateInvited(env, new Set(r.activated));
    activated.push(...r.activated);
  }
  return { renewed, activated, expiresAt };
}

/**
 * Renewal after a (re-)invite whose own write is already committed: a UniAuth failure is logged, not reported as a
 * failed invite. The roster shows each expiry date and staff can renew from there.
 */
export async function renewInvitesQuietly(env: Env, userIds: readonly string[]): Promise<void> {
  try {
    await renewInvites(env, userIds);
  } catch (e) {
    console.warn(JSON.stringify({ level: 'warn', msg: 'invite.renew_failed', count: userIds.length, err: String(e) }));
  }
}

/**
 * Cleanup job step, run before the purge: courses that are being taught keep their unclaimed invitations alive (a
 * student may turn up weeks into term). Teaching = an activity or a roll call opened within INVITE_ACTIVITY_WINDOW.
 * Only invitations not renewed for INVITE_RENEW_EVERY are touched, so a busy course costs one write a week.
 */
export async function renewActiveCourseInvitations(env: Env): Promise<{ renewed: number; backlog: boolean }> {
  const t = now();
  const since = t - POLICY.INVITE_ACTIVITY_WINDOW;
  const staleBefore = inviteExpiry(t) - POLICY.INVITE_RENEW_EVERY;
  const results = await createDb(env.UNICOU_DB).execute<{ id: string }>(
    sql`SELECT u.id FROM users u
      WHERE u.activated_at IS NULL AND u.deleted_at IS NULL AND u.invite_expires_at IS NOT NULL AND u.invite_expires_at < ${staleBefore}
        AND EXISTS (SELECT 1 FROM course_members m JOIN courses c ON c.id = m.course_id
                     WHERE m.user_id = u.id AND m.status = 'active' AND c.deleted_at IS NULL AND c.archived_at IS NULL
                       AND (EXISTS (SELECT 1 FROM activities a WHERE a.course_id = c.id AND a.opened_at >= ${since})
                         OR EXISTS (SELECT 1 FROM attendance_sessions s WHERE s.course_id = c.id AND s.opened_at >= ${since})))
      ORDER BY u.invite_expires_at
      LIMIT ${POLICY.INVITE_RENEW_BATCH}`,
  );
  if (results.length === 0) return { renewed: 0, backlog: false };
  const r = await renewInvites(
    env,
    results.map((x) => x.id),
  );
  return { renewed: r.renewed.length, backlog: results.length >= POLICY.INVITE_RENEW_BATCH };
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
  // Whoever typed the invited student's number may now be the only one holding it (SDD §22.69).
  const settle = settleConflictsStmt({ course: sql`SELECT value FROM ${listTable(memberships)}` });
  const queries: [Statement, ...Statement[]] = [
    lockRosters(coursesWithNumberOf(userId)),
    // Answers, papers and (below) courses by id, as every write that touches scores takes them (SDD §22.58.2): no deadlock with one.
    raw(sql`SELECT COUNT(*) FROM (SELECT id FROM responses WHERE user_id = ${userId} AND ${guard} ORDER BY id FOR UPDATE) l`),
    raw(sql`SELECT COUNT(*) FROM (SELECT id FROM submissions WHERE user_id = ${userId} AND ${guard} ORDER BY id FOR UPDATE) l`),
    // Course-side records of an account that never signed in (staff-made marks, group seats, enrollments).
    // A closed sheet's record_count is its records with rev >= 1; one still live is counted when it settles.
    raw(sql`WITH gone AS (DELETE FROM attendance_records WHERE user_id = ${userId} AND ${guard} RETURNING attendance_id, rev)
            UPDATE attendance_sessions SET record_count = record_count - 1
             WHERE status = 'closed' AND id IN (SELECT attendance_id FROM gone WHERE rev >= 1)`),
    // Answers before their papers (foreign key).
    db.delete(responses).where(and(eq(responses.userId, userId), guard)),
    db.delete(submissions).where(and(eq(submissions.userId, userId), guard)),
    db.delete(assignmentSubmissions).where(and(eq(assignmentSubmissions.userId, userId), guard)),
    db.delete(assignmentRevealReplies).where(and(eq(assignmentRevealReplies.userId, userId), guard)),
    db.delete(peerReviews).where(and(or(eq(peerReviews.reviewerId, userId), eq(peerReviews.targetUserId, userId)), guard)),
    db.delete(announcementReads).where(and(eq(announcementReads.userId, userId), guard)),
    db.delete(groupMembers).where(and(eq(groupMembers.userId, userId), guard)),
    db.delete(courseMembers).where(and(eq(courseMembers.userId, userId), guard)),
    settle,
    // Account-side rows (normally none for a pending account).
    db.delete(userIdentities).where(and(eq(userIdentities.userId, userId), guard)),
    db.delete(friendships).where(and(or(eq(friendships.userLo, userId), eq(friendships.userHi, userId)), guard)),
    db.delete(personalTimetableEntries).where(and(eq(personalTimetableEntries.userId, userId), guard)),
    db.delete(personalTimetableHistory).where(and(eq(personalTimetableHistory.userId, userId), guard)),
    db.delete(deviceTokens).where(and(eq(deviceTokens.userId, userId), guard)),
    db.delete(notifications).where(and(eq(notifications.userId, userId), guard)),
    db.delete(userNotificationPrefs).where(and(eq(userNotificationPrefs.userId, userId), guard)),
    db.delete(calendarFeeds).where(and(eq(calendarFeeds.userId, userId), guard)),
    db.delete(oneTimeTokens).where(and(eq(oneTimeTokens.userId, userId), guard)),
    db.delete(refreshTokens).where(and(eq(refreshTokens.userId, userId), guard)),
    db.delete(userPasskeys).where(and(eq(userPasskeys.userId, userId), guard)),
    db.delete(webauthnChallenges).where(and(eq(webauthnChallenges.userId, userId), guard)),
    db.delete(sessionSecondFactors).where(and(eq(sessionSecondFactors.userId, userId), guard)),
    db.delete(userConsents).where(and(eq(userConsents.userId, userId), guard)),
    raw(sql`SELECT COUNT(*) FROM (SELECT id FROM courses WHERE ${inList(sql.raw('id'), memberships)} ORDER BY id FOR NO KEY UPDATE) l`),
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
    results = await runBatch(db, queries);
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
  if (writtenRows(last) === 0) return 'kept';
  await bumpVersions(env, memberships.map(courseNs));
  await tellSettled(env, results[queries.indexOf(settle)] as Settled[]);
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
 * With UniAuth on, a person can claim their account there (password reset, e-mail confirmation) long before they open
 * UniCou, and the row here still looks pending. Ask before deleting: extendInvites with a date that is already past
 * extends nothing and lists who has activated. A failed call throws, so nothing is deleted until UniAuth answers.
 */
async function activateClaimedAtUniauth(env: Env, userIds: readonly string[], t: number): Promise<void> {
  if (!uniauthEnabled(env)) return;
  for (let i = 0; i < userIds.length; i += EXTEND_CHUNK) {
    const r = unwrapAuth(
      await callAuth(() => env.UNICOU_AUTH.extendInvites({ userIds: userIds.slice(i, i + EXTEND_CHUNK), expiresAt: t }), {
        name: 'extendInvites',
      }),
    );
    await activateInvited(env, new Set(r.activated));
  }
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
  await activateClaimedAtUniauth(
    env,
    rows.map((r) => r.id),
    t,
  );
  let deleted = 0;
  let kept = 0;
  for (const r of rows) {
    if ((await deleteExpiredInvitation(env, r.id, 'cron')) === 'deleted') deleted++;
    else kept++;
  }
  return { deleted, kept, backlog: rows.length >= POLICY.CRON_BATCH_LIMIT };
}
