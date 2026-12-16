/**
 * Sign-in methods and account merging (SDD §22.15).
 *
 * One account may hold one Google, one Apple and one school-SSO identity (the e-mail/password sign-in stands in
 * for school SSO until it exists). Linking a method that already belongs to another account offers a merge: the
 * caller has just proven they own that other account (a fresh provider token, or its password), so a short-lived
 * merge token lets them move it into the current one. Merging moves the other account's courses (memberships and
 * everything in them), friends, own timetable, sign-in methods and teacher applications (a teacher on either side makes
 * a teacher), then retires it. A course both are in is merged record by record (SDD §22.40, mergeShared.ts). It is
 * refused when one is staff and the other a student of the same course, when one of the other account's courses has
 * something live right now, or when both hold a different identity of the same provider.
 */
import { and, eq, gt, inArray, isNull, or, sql, type SQL } from 'drizzle-orm';
import { SQLiteAsyncDialect } from 'drizzle-orm/sqlite-core';
import {
  activities,
  announcements,
  assignmentSubmissions,
  assignments,
  attendanceRecords,
  attendanceSchedules,
  attendanceSessions,
  courseMembers,
  courses,
  createDb,
  calendarFeeds,
  deviceTokens,
  examItemAssignments,
  examMonitorEvents,
  examMonitorSignals,
  examWindows,
  exportJobs,
  files,
  friendships,
  groupMembers,
  peerReviews,
  personalTimetableEntries,
  refreshTokens,
  responses,
  rosterImports,
  submissions,
  teacherApplications,
  userIdentities,
  users,
} from '../../db';
import { scoreCorrectionChanges } from '../../db/regrade';
import { assignmentRevealReplies } from '../../db/reveal';
import { reviewStates, studyExams, studyReminders } from '../../db/review';
import type { Env } from '../../env';
import { bumpVersions } from '../../lib/cache';
import { AppError } from '../../lib/errors';
import { uuidv7 } from '../../lib/ids';
import { inList } from '../../lib/sql';
import { POLICY } from '../../lib/policy';
import { outcomeGuard } from '../../middleware/rateLimit';
import { JwtError, signJwt, verifyJwt } from '../../lib/jwt';
import { now } from '../../lib/time';
import type { RequestMeta } from '../admin/audit';
import { courseNs, userCoursesNs } from '../courses/courses';
import { bumpStatsRev } from '../roster/members';
import { verifiedAppleClaims, verifiedGoogleClaims } from './auth';
import { identityOf, identityOwner, type IdentityProvider } from './identities';
import { planSharedMerge, rekeyCourseRows } from './mergeShared';
import { dummyVerify, verifyPassword } from './passwords';
import { closeApplicationStmts, pendingIdsForMerge } from './teacherApplications';
import { deleteUserTokens } from '../notify/deviceTokens';
import { findUserByEmail, findUserById, normaliseEmail } from './users';

const MERGE_TTL_S = 600;
/** Overridden records listed in the audit row (a D1 row is capped; `overridden_count` is always the full number). */
const AUDIT_OVERRIDES_MAX = 2000;

/** GET /me/identities. */
export async function signInMethods(env: Env, userId: string) {
  const [rows, user] = await Promise.all([
    createDb(env.UNICOU_DB)
      .select({ provider: userIdentities.provider, email: userIdentities.email, created_at: userIdentities.createdAt })
      .from(userIdentities)
      .where(eq(userIdentities.userId, userId)),
    findUserById(env, userId),
  ]);
  return { identities: rows, has_password: user?.password_hash !== null && user?.password_hash !== undefined };
}

type LinkResult = { status: 'linked' | 'already_linked' };

/** What a merge would bring along, shown before the user confirms. */
async function mergeOffer(env: Env, me: string, other: string) {
  const u = await findUserById(env, other);
  const [{ n } = { n: 0 }] = await createDb(env.UNICOU_DB)
    .select({ n: sql<number>`COUNT(*)` })
    .from(courseMembers)
    .where(and(eq(courseMembers.userId, other), eq(courseMembers.status, 'active')));
  const token = await signJwt(env.SECRET_KEY, 'merge', me, { other }, { ttlSeconds: MERGE_TTL_S });
  return new AppError('auth.errIdentityTaken', {
    extra: { merge_token: token, other: { display_name: u?.display_name ?? '', email: u?.email ?? '', course_count: n } },
  });
}

async function linkIdentity(env: Env, me: string, provider: IdentityProvider, subject: string, email: string | null): Promise<LinkResult> {
  const owner = await identityOwner(env, provider, subject);
  if (owner === me) return { status: 'already_linked' };
  if (owner !== null) throw await mergeOffer(env, me, owner);
  const mine = await identityOf(env, me, provider);
  if (mine !== null) throw new AppError('auth.errMergeProviderConflict');
  await createDb(env.UNICOU_DB).insert(userIdentities).values({ provider, subject, userId: me, email, createdAt: now() });
  return { status: 'linked' };
}

export async function linkGoogle(env: Env, me: string, credential: string, nonce?: string): Promise<LinkResult> {
  const c = await verifiedGoogleClaims(env, credential, nonce);
  return linkIdentity(env, me, 'google', c.sub, c.email ? normaliseEmail(c.email) : null);
}

export async function linkApple(env: Env, me: string, credential: string, nonce?: string): Promise<LinkResult> {
  const c = await verifiedAppleClaims(env, credential, nonce);
  return linkIdentity(env, me, 'apple', c.sub, c.email ? normaliseEmail(c.email) : null);
}

/**
 * Bind the school account (stand-in: an e-mail/password account). One per account: already bound → refused;
 * the same account → nothing to do; another one → a merge offer. Wrong credentials look the same whatever the reason.
 */
export async function linkPasswordAccount(env: Env, me: string, input: { email: string; password: string }): Promise<LinkResult> {
  const email = normaliseEmail(input.email);
  // Same failure lock as login, keyed by the target e-mail: this endpoint is otherwise a password-guessing channel
  // for any signed-in user (many accounts, one target).
  const guard = outcomeGuard(env, 'link-sso-fail', POLICY.LOGIN_FAIL_LIMIT, email);
  await guard.check();
  const user = await findUserByEmail(env, email);
  const ok =
    user !== null && user.activated_at !== null
      ? await verifyPassword(input.password, user.password_hash, user.password_params)
      : (await dummyVerify(input.password), false);
  if (!ok || user === null) {
    await guard.fail();
    throw new AppError('auth.errInvalidCredentials');
  }
  if (user.id === me) return { status: 'already_linked' };
  // One school account per account: unbind the current one first.
  const self = await findUserById(env, me);
  if (self?.password_hash !== null && self?.password_hash !== undefined) throw new AppError('auth.errMergeProviderConflict');
  throw await mergeOffer(env, me, user.id);
}

/**
 * DELETE /me/identities/{provider}: never the last way to sign in. `sso` is the school account, at most one per
 * account; until school SSO exists it is the e-mail/password sign-in, so unbinding it removes the password.
 */
export async function unlinkIdentity(env: Env, me: string, provider: IdentityProvider): Promise<void> {
  const { identities, has_password } = await signInMethods(env, me);
  const db = createDb(env.UNICOU_DB);
  if (provider === 'sso') {
    if (!has_password) return;
    if (identities.length === 0) throw new AppError('auth.errLastSignInMethod');
    // Every session ends (this one needs a fresh sign-in with a remaining method), and with them the devices' pushes.
    await db.batch([
      db
        .update(users)
        .set({ passwordHash: null, passwordParams: null, tokenVersion: sql`${users.tokenVersion} + 1`, updatedAt: now() })
        .where(eq(users.id, me)),
      db.delete(refreshTokens).where(eq(refreshTokens.userId, me)),
      deleteUserTokens(db, me),
    ]);
    return;
  }
  if (!identities.some((i) => i.provider === provider)) return;
  if (!has_password && identities.length <= 1) throw new AppError('auth.errLastSignInMethod');
  await db.delete(userIdentities).where(and(eq(userIdentities.userId, me), eq(userIdentities.provider, provider)));
}

/** POST /me/merge {merge_token}: move the other account into this one (see the file comment for the rules). */
export async function mergeAccounts(env: Env, me: string, token: string, meta: RequestMeta): Promise<{ moved_courses: number }> {
  let other: string;
  try {
    const claims = await verifyJwt<{ other?: string }>(env.SECRET_KEY, 'merge', token);
    if (claims.sub !== me || typeof claims.other !== 'string') throw new AppError('auth.errMergeTokenInvalid');
    other = claims.other;
  } catch (e) {
    if (e instanceof JwtError) throw new AppError('auth.errMergeTokenInvalid');
    throw e;
  }
  return mergeData(env, me, other, meta, { checkProviders: true });
}

/**
 * Move every row of [other] to [me] and retire [other] (see mergeAccounts). Used by the token flow and by UniAuth's
 * `account.merged` event (where UniAuth owns identities, so the provider check is off).
 */
export async function mergeData(
  env: Env,
  me: string,
  other: string,
  meta: RequestMeta,
  opts: { checkProviders: boolean },
): Promise<{ moved_courses: number }> {
  const db = createDb(env.UNICOU_DB);
  const src = await findUserById(env, other);
  if (src === null || other === me) throw new AppError('auth.errMergeTokenInvalid');

  const memberCourses = async (uid: string) =>
    (await db.select({ c: courseMembers.courseId }).from(courseMembers).where(eq(courseMembers.userId, uid))).map((r) => r.c);
  const [mineCourses, theirCourses] = await Promise.all([memberCourses(me), memberCourses(other)]);
  const shared = theirCourses.filter((c) => mineCourses.includes(c));
  // Courses both are in (SDD §22.40): refuses a staff / student mix, else says which records to drop.
  const sharedMerge = await planSharedMerge(env, me, other);
  if (theirCourses.length > 0) {
    const live = await db.batch([
      db
        .select({ id: activities.id })
        .from(activities)
        .where(and(inArray(activities.courseId, theirCourses), inArray(activities.status, ['open', 'closing', 'flushing', 'flush_failed'])))
        .limit(1),
      db
        .select({ id: attendanceSessions.id })
        .from(attendanceSessions)
        .where(
          and(
            inArray(attendanceSessions.courseId, theirCourses),
            inArray(attendanceSessions.status, ['open', 'closing', 'flushing', 'flush_failed']),
          ),
        )
        .limit(1),
    ]);
    if (live.some((rows) => rows.length > 0)) throw new AppError('auth.errMergeBusy');
  }
  // T-EXAM-14 (SDD §22.32.8): not while the absorbed account still has an exam window to come (not yet played, or a
  // make-up not over). In a shared course this account's windows are merged too, so they count as well.
  const [pendingWindow] = await db
    .select({ id: examWindows.id })
    .from(examWindows)
    .innerJoin(activities, and(eq(activities.id, examWindows.activityId), eq(activities.runNo, examWindows.runNo)))
    .where(
      and(
        or(eq(examWindows.userId, other), and(eq(examWindows.userId, me), inList(activities.courseId, shared))),
        isNull(activities.deletedAt),
        or(inArray(activities.status, ['draft', 'ready', 'scheduled']), gt(examWindows.makeupEndsAt, now())),
      ),
    )
    .limit(1);
  if (pendingWindow !== undefined) throw new AppError('auth.errMergeBusy');
  const [mineIds, theirIds] = await Promise.all([
    db.select({ p: userIdentities.provider, s: userIdentities.subject }).from(userIdentities).where(eq(userIdentities.userId, me)),
    db.select({ p: userIdentities.provider, s: userIdentities.subject }).from(userIdentities).where(eq(userIdentities.userId, other)),
  ]);
  if (opts.checkProviders && theirIds.some((t) => mineIds.some((m) => m.p === t.p))) throw new AppError('auth.errMergeProviderConflict');

  const t = now();
  const uKey = (u: string) => `u:${u}`;
  // Friend pairs: drop the pair between the two and any pair the target already has, re-key the rest (lo < hi).
  const pairsOf = (uid: string) => or(eq(friendships.userLo, uid), eq(friendships.userHi, uid));
  const theirPairs = await db.select().from(friendships).where(pairsOf(other));
  const myFriends = new Set((await db.select().from(friendships).where(pairsOf(me))).map((r) => (r.userLo === me ? r.userHi : r.userLo)));
  const moved = theirPairs
    .map((r) => ({ ...r, friend: r.userLo === other ? r.userHi : r.userLo }))
    .filter((r) => r.friend !== me && !myFriends.has(r.friend));

  // Teacher (SDD §22.33): either account a teacher → the merged one is. Pending applications: closed when it is a
  // teacher; otherwise one survives (this account's first), the other's is closed before its rows move here.
  const target = await findUserById(env, me);
  if (target === null) throw new AppError('auth.errMergeTokenInvalid');
  // A global TA here is promoted like the roster sync does; an admin is left alone.
  const becomesTeacher = src.role === 'teacher' && (target.role === 'student' || target.role === 'ta');
  const isTeacher = becomesTeacher || target.role === 'teacher';
  const pending = await pendingIdsForMerge(env, me, other);
  const closeApps = [
    ...(isTeacher && pending.mine !== null
      ? closeApplicationStmts(db, pending.mine, { userId: me, outcome: 'approved', via: 'merge', actorId: me, t })
      : []),
    ...(pending.theirs !== null && (isTeacher || pending.mine !== null)
      ? closeApplicationStmts(db, pending.theirs, {
          userId: other,
          outcome: isTeacher ? 'approved' : 'withdrawn',
          via: 'merge',
          actorId: me,
          t,
        })
      : []),
  ];

  const details = {
    courses: theirCourses.length,
    ...(becomesTeacher ? { became_teacher: true } : {}),
    // Which account counted as the school one, and which records of which account were dropped (ids only).
    ...(sharedMerge.courses.length === 0
      ? {}
      : {
          shared: sharedMerge.courses,
          overridden_count: sharedMerge.overridden.length,
          overridden: sharedMerge.overridden.slice(0, AUDIT_OVERRIDES_MAX),
        }),
  };

  // The D1 binding's batch (one transaction) rather than drizzle's, which cannot bind parameters of raw statements.
  const dialect = new SQLiteAsyncDialect();
  const statements: (SQL | { getSQL(): SQL })[] = [
    // First, and the batch's guard: audit_events.id is NOT NULL, so if another delivery retired [other] since it was read,
    // the whole batch fails and writes nothing (the retry then finds the account gone and just acknowledges).
    sql`INSERT INTO audit_events (id, actor_id, action, target_type, target_id, details_json, ip, ua, created_at)
      SELECT CASE WHEN EXISTS (SELECT 1 FROM users WHERE id = ${other} AND deleted_at IS NULL) THEN ${uuidv7()} END,
             ${me}, 'account.merge', 'user', ${other}, ${JSON.stringify(details)}, ${meta.ip ?? null},
             ${meta.ua?.slice(0, 200) ?? null}, ${t}`,
    db.update(userIdentities).set({ userId: me }).where(eq(userIdentities.userId, other)),
    // Close before moving: two pending rows for one user would break ux_teacher_apps_pending.
    ...closeApps,
    db.update(teacherApplications).set({ userId: me }).where(eq(teacherApplications.userId, other)),
    // School sign-in details (SDD §22.42): this account's own win; an admin's "not a teacher" survives from either.
    sql`INSERT INTO user_school_identities (user_id, uniauth_school_id, student_no, affiliation, verified_at, auto_teacher_blocked_at)
      SELECT ${me}, uniauth_school_id, student_no, affiliation, verified_at, auto_teacher_blocked_at
        FROM user_school_identities WHERE user_id = ${other}
      ON CONFLICT (user_id) DO UPDATE SET
        auto_teacher_blocked_at = COALESCE(auto_teacher_blocked_at, excluded.auto_teacher_blocked_at)`,
    sql`DELETE FROM user_school_identities WHERE user_id = ${other}`,
    ...(becomesTeacher
      ? [
          db
            .update(users)
            .set({ role: 'teacher', updatedAt: t })
            .where(and(eq(users.id, me), inArray(users.role, ['student', 'ta']))),
        ]
      : []),
    // Shared courses: drop the losing rows before anything is re-keyed onto them.
    ...sharedMerge.resolve,
    db.update(courseMembers).set({ userId: me }).where(eq(courseMembers.userId, other)),
    db.update(courses).set({ ownerId: me }).where(eq(courses.ownerId, other)),
    db.update(attendanceRecords).set({ userId: me }).where(eq(attendanceRecords.userId, other)),
    db.update(submissions).set({ userId: me }).where(eq(submissions.userId, other)),
    db
      .update(submissions)
      .set({ respondentKey: uKey(me) })
      .where(eq(submissions.respondentKey, uKey(other))),
    db.update(responses).set({ userId: me }).where(eq(responses.userId, other)),
    db
      .update(responses)
      .set({ respondentKey: uKey(me) })
      .where(eq(responses.respondentKey, uKey(other))),
    db.update(assignmentSubmissions).set({ userId: me }).where(eq(assignmentSubmissions.userId, other)),
    db.update(assignmentRevealReplies).set({ userId: me }).where(eq(assignmentRevealReplies.userId, other)),
    db.update(examMonitorEvents).set({ userId: me }).where(eq(examMonitorEvents.userId, other)),
    db.update(examMonitorSignals).set({ userId: me }).where(eq(examMonitorSignals.userId, other)),
    // T-EXAM-13 / 14: drawn items and windows follow the paper (`submissions.assigned_json` moves with its row).
    db.update(examItemAssignments).set({ userId: me }).where(eq(examItemAssignments.userId, other)),
    db.update(examWindows).set({ userId: me }).where(eq(examWindows.userId, other)),
    db.update(examWindows).set({ createdBy: me }).where(eq(examWindows.createdBy, other)),
    db.update(groupMembers).set({ userId: me }).where(eq(groupMembers.userId, other)),
    ...rekeyCourseRows(me, other, theirCourses),
    // Score corrections (§22.58) follow the papers they are about.
    db.update(scoreCorrectionChanges).set({ userId: me }).where(eq(scoreCorrectionChanges.userId, other)),
    db.update(peerReviews).set({ reviewerId: me }).where(eq(peerReviews.reviewerId, other)),
    db.update(peerReviews).set({ targetUserId: me }).where(eq(peerReviews.targetUserId, other)),
    db.update(files).set({ ownerId: me }).where(eq(files.ownerId, other)),
    db.update(activities).set({ createdBy: me }).where(eq(activities.createdBy, other)),
    db.update(assignments).set({ createdBy: me }).where(eq(assignments.createdBy, other)),
    db.update(attendanceSessions).set({ createdBy: me }).where(eq(attendanceSessions.createdBy, other)),
    db.update(attendanceSchedules).set({ createdBy: me }).where(eq(attendanceSchedules.createdBy, other)),
    db.update(announcements).set({ authorId: me }).where(eq(announcements.authorId, other)),
    db.update(rosterImports).set({ createdBy: me }).where(eq(rosterImports.createdBy, other)),
    db.update(exportJobs).set({ requestedBy: me }).where(eq(exportJobs.requestedBy, other)),
    db.update(personalTimetableEntries).set({ userId: me }).where(eq(personalTimetableEntries.userId, other)),
    // Review dates are derived from the answers, which move; the other account's progress and reminder hour go.
    db.delete(reviewStates).where(eq(reviewStates.userId, other)),
    db.delete(studyReminders).where(eq(studyReminders.userId, other)),
    db.update(studyExams).set({ userId: me }).where(eq(studyExams.userId, other)),
    // Saved export layouts (§22.43): where both saved one for the same course and kind, this account's stays.
    sql`UPDATE OR IGNORE export_layouts SET user_id = ${me} WHERE user_id = ${other}`,
    sql`DELETE FROM export_layouts WHERE user_id = ${other}`,
    db.delete(friendships).where(pairsOf(other)),
    ...moved.map((r) => {
      const [lo, hi] = me < r.friend ? [me, r.friend] : [r.friend, me];
      return db
        .insert(friendships)
        .values({
          userLo: lo,
          userHi: hi,
          requestedBy: r.requestedBy === other ? me : r.requestedBy,
          status: r.status,
          createdAt: r.createdAt,
          acceptedAt: r.acceptedAt,
        })
        .onConflictDoNothing();
    }),
    db.delete(deviceTokens).where(eq(deviceTokens.userId, other)),
    db.delete(calendarFeeds).where(eq(calendarFeeds.userId, other)),
    db.delete(refreshTokens).where(eq(refreshTokens.userId, other)),
    // Retire the old account: its address is freed (a placeholder keeps the unique index), every session ends.
    db
      .update(users)
      .set({
        deletedAt: t,
        email: `merged+${other}@invalid.unicou`,
        passwordHash: null,
        passwordParams: null,
        username: null,
        tokenVersion: sql`${users.tokenVersion} + 1`,
        updatedAt: t,
      })
      .where(and(eq(users.id, other), isNull(users.deletedAt))),
    ...sharedMerge.recount,
    ...theirCourses.map((cid) => bumpStatsRev(db, cid)),
  ];
  await env.UNICOU_DB.batch(
    statements.map((s) => {
      const q = dialect.sqlToQuery(s.getSQL());
      return env.UNICOU_DB.prepare(q.sql).bind(...q.params);
    }),
  );
  await bumpVersions(env, [userCoursesNs(me), userCoursesNs(other), ...theirCourses.map(courseNs)]);
  return { moved_courses: theirCourses.length };
}
