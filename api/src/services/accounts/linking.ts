/**
 * Sign-in methods and account merging (SDD §22.15).
 *
 * Linking and unlinking sign-in methods is not offered here: identity management belongs to UniAuth, and in local
 * mode a method is attached by signing in with it (services/accounts/auth.ts). What remains is reading the methods
 * an account has (GET /me/identities, for re-authentication) and mergeData, which UniAuth's `account.merged` event
 * uses to move the other account's courses (memberships and everything in them), friends, own timetable, sign-in
 * methods, blocks and teacher applications into the surviving one (a teacher on either side makes a teacher), then
 * retire it. A course both are in is merged record by record (SDD §22.40, mergeShared.ts). It is refused when the
 * other account is banned or not active, when one is staff and the other a student of the same course, or when one of
 * the other account's courses has something live right now.
 */
import { and, eq, gt, inArray, isNotNull, isNull, or, sql, type SQL } from 'drizzle-orm';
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
  contentReports,
  deviceTokens,
  examItemAssignments,
  examMonitorBeats,
  examItemActivity,
  examMonitorEvents,
  examMonitorSignals,
  examWindows,
  exportJobs,
  files,
  friendships,
  groupMembers,
  notifications,
  peerReviews,
  personalTimetableEntries,
  personalTimetableHistory,
  refreshTokens,
  responses,
  rosterImports,
  submissions,
  teacherApplications,
  userBlocks,
  userIdentities,
  userNotificationPrefs,
  users,
  raw,
  runBatch,
  type Database,
  type Statement,
} from '../../db';
import { read } from '../../db/read';
import { scoreCorrectionChanges } from '../../db/regrade';
import { assignmentRevealReplies } from '../../db/reveal';
import { questionSets } from '../../db/questionSets';
import { aiChangeDismissals, aiChanges } from '../../db/aiChanges';
import { reviewStates, studyExams, studyReminders } from '../../db/review';
import type { Env } from '../../env';
import { bumpVersions } from '../../lib/cache';
import { AppError } from '../../lib/errors';
import { uuidv7 } from '../../lib/ids';
import { inList, listTable } from '../../lib/sql';
import { now } from '../../lib/time';
import type { RequestMeta } from '../admin/audit';
import { courseNs, userCoursesNs } from '../courses/courses';
import { bumpStatsRev } from '../roster/members';
import { lockRosters, type Settled, settleConflictsStmt, tellSettled } from '../roster/studentNo';
import { planSharedMerge, rekeyCourseRows, type SharedMerge } from './mergeShared';
import { closeApplicationStmts, pendingIdsForMerge } from './teacherApplications';
import { mergeSelfTeachers } from './selfTeachers';
import { findUserById } from './users';
import { lockAccounts } from './lock';

/** Overridden records listed in the audit row (a D1 row is capped; `overridden_count` is always the full number). */
const AUDIT_OVERRIDES_MAX = 2000;

/**
 * The address of an account made only to receive a merge (mergeFromEvent), until its first sign-in brings the real one: an account
 * that still has it has never been signed in to.
 */
export const mergeTargetEmail = (userId: string): string => `merged-target+${userId}@invalid.unicou`;

/** GET /me/identities. */
export function signInMethodsRead(db: Database, userId: string) {
  const identities = db
    .select({ provider: userIdentities.provider, email: userIdentities.email, created_at: userIdentities.createdAt })
    .from(userIdentities)
    .where(eq(userIdentities.userId, userId));
  const withPassword = db
    .select({ id: users.id })
    .from(users)
    .where(and(eq(users.id, userId), isNull(users.deletedAt), isNotNull(users.passwordHash)));
  return read([identities, withPassword], ([rows, password]) => ({ identities: rows, has_password: password.length > 0 }));
}

/**
 * The rows of a merge that grading, a new key or a correction may be writing at this moment, taken in the order they take them: exams,
 * answers by id, papers by id (SDD §22.58.2; the courses come last, in mergeData). FOR UPDATE where rows are deleted or their
 * `respondent_key`, part of a unique index, changes: an UPDATE would ask for that lock later, on top of the weaker one.
 */
function lockScores(other: string, courseIds: readonly string[], shared: SharedMerge): SQL[] {
  const mine = sql`user_id = ${other} OR respondent_key = ${`u:${other}`}`;
  return [
    sql`SELECT COUNT(*) FROM (SELECT id FROM activities WHERE created_by = ${other} OR ${inList(sql.raw('id'), shared.activities)}
          ORDER BY id FOR NO KEY UPDATE) l`,
    sql`SELECT COUNT(*) FROM (SELECT id FROM responses WHERE ${mine} OR ${inList(sql.raw('submission_id'), shared.papers)}
          OR (graded_by = ${other} AND activity_id IN (SELECT a.id FROM activities a WHERE ${inList(sql.raw('a.course_id'), courseIds)}))
          ORDER BY id FOR UPDATE) l`,
    sql`SELECT COUNT(*) FROM (SELECT id FROM submissions WHERE ${mine} OR ${inList(sql.raw('id'), shared.papers)}
          ORDER BY id FOR UPDATE) l`,
  ];
}

/**
 * Move every row of [other] to [me] and retire [other]. Used by UniAuth's `account.merged` event, where UniAuth
 * owns the identities being merged.
 */
export async function mergeData(env: Env, me: string, other: string, meta: RequestMeta): Promise<{ moved_courses: number }> {
  const db = createDb(env.UNICOU_DB);
  const src = await findUserById(env, other);
  if (src === null || other === me) throw new AppError('auth.errMergeTokenInvalid');
  // Its courses and role would come back through the surviving account.
  if (src.is_banned === 1 || src.is_active === 0) throw new AppError('auth.errMergeSuspended');

  const bothCourses = await db
    .select({ u: courseMembers.userId, c: courseMembers.courseId })
    .from(courseMembers)
    .where(inArray(courseMembers.userId, [me, other]));
  const mineCourses = bothCourses.filter((r) => r.u === me).map((r) => r.c);
  const theirCourses = bothCourses.filter((r) => r.u === other).map((r) => r.c);
  const shared = theirCourses.filter((c) => mineCourses.includes(c));
  // Courses both are in (SDD §22.40): refuses a staff / student mix, else says which records to drop.
  const sharedMerge = await planSharedMerge(env, me, other);
  if (theirCourses.length > 0) {
    const live = await runBatch(db, [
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
  // An account made for this merge also takes an admin's or a global TA's role; one somebody has signed in to does not.
  const carriesRole =
    target.email === mergeTargetEmail(me) &&
    ((src.role === 'admin' && target.role !== 'admin') || (src.role === 'ta' && target.role === 'student'));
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
    ...(carriesRole ? { role_carried: src.role } : {}),
    // Which account counted as the school one, and which records of which account were dropped (ids only).
    ...(sharedMerge.courses.length === 0
      ? {}
      : {
          shared: sharedMerge.courses,
          overridden_count: sharedMerge.overridden.length,
          overridden: sharedMerge.overridden.slice(0, AUDIT_OVERRIDES_MAX),
        }),
  };

  // In a course both are in, one of two student numbers may be given up, or a conflict between the two accounts be over (SDD §22.69).
  const sharedCourses = sharedMerge.courses.map((c) => c.course_id);
  const settle =
    sharedCourses.length === 0
      ? undefined
      : settleConflictsStmt({
          course: sql`SELECT value FROM ${listTable(sharedCourses)}`,
        });
  const statements: (SQL | { getSQL(): SQL } | Statement)[] = [
    // Not while one of the two is being deleted (deletion.ts): whoever comes second waits here, holding nothing.
    ...lockAccounts(me, other),
    ...(settle === undefined ? [] : [lockRosters(sql`SELECT value AS course_id FROM ${listTable(sharedCourses)}`)]),
    // The batch's guard: audit_events.id is NOT NULL, so if another delivery retired [other] since it was read, or it was
    // banned, the whole batch fails and writes nothing (the retry then finds the account gone and just acknowledges, or refuses).
    sql`INSERT INTO audit_events (id, actor_id, action, target_type, target_id, details_json, ip, ua, created_at)
      SELECT CASE WHEN EXISTS (SELECT 1 FROM users WHERE id = ${other} AND deleted_at IS NULL AND is_banned = 0 AND is_active = 1)
                  THEN ${uuidv7()} END,
             ${me}, 'account.merge', 'user', ${other}, ${JSON.stringify(details)}, ${meta.ip ?? null},
             ${meta.ua?.slice(0, 200) ?? null}, ${t}`,
    ...lockScores(other, theirCourses, sharedMerge),
    db.update(userIdentities).set({ userId: me }).where(eq(userIdentities.userId, other)),
    // Close before moving: two pending rows for one user would break ux_teacher_apps_pending.
    ...closeApps,
    db.update(teacherApplications).set({ userId: me }).where(eq(teacherApplications.userId, other)),
    // School sign-in details (SDD §22.42): this account's own win; an admin's "not a teacher" survives from either.
    sql`INSERT INTO user_school_identities (user_id, uniauth_school_id, student_no, affiliation, verified_at, auto_teacher_blocked_at)
      SELECT ${me}, uniauth_school_id, student_no, affiliation, verified_at, auto_teacher_blocked_at
        FROM user_school_identities WHERE user_id = ${other}
      ON CONFLICT (user_id) DO UPDATE SET
        auto_teacher_blocked_at = COALESCE(user_school_identities.auto_teacher_blocked_at, excluded.auto_teacher_blocked_at)`,
    sql`DELETE FROM user_school_identities WHERE user_id = ${other}`,
    // Whether the person still has to prove that they teach (SDD §22.108), read from both roles as they were.
    ...mergeSelfTeachers(me, other),
    ...(becomesTeacher
      ? [
          db
            .update(users)
            .set({ role: 'teacher', updatedAt: t })
            .where(and(eq(users.id, me), inArray(users.role, ['student', 'ta']))),
        ]
      : []),
    // Role and scope as the source row has them now, and only while nobody has signed in to the target.
    ...(carriesRole
      ? [
          sql`UPDATE users SET role = s.role,
                admin_scope = CASE WHEN s.role = 'admin' THEN s.admin_scope ELSE users.admin_scope END,
                school_id = CASE WHEN s.role = 'admin' THEN s.school_id ELSE users.school_id END,
                updated_at = ${t}
              FROM users s
             WHERE users.id = ${me} AND users.email = ${mergeTargetEmail(me)} AND s.id = ${other} AND s.deleted_at IS NULL
               AND ((s.role = 'admin' AND users.role <> 'admin') OR (s.role = 'ta' AND users.role = 'student'))`,
        ]
      : []),
    // An invitation nobody has claimed yet holds somebody's records from here on: it no longer expires, or the clean-up would delete them.
    db
      .update(users)
      .set({ inviteExpiresAt: null })
      .where(and(eq(users.id, me), isNotNull(users.inviteExpiresAt))),
    // Shared courses: drop the losing rows before anything is re-keyed onto them.
    ...sharedMerge.resolve,
    db.update(courseMembers).set({ userId: me }).where(eq(courseMembers.userId, other)),
    ...(settle === undefined ? [] : [settle]),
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
    db.update(examMonitorBeats).set({ userId: me }).where(eq(examMonitorBeats.userId, other)),
    db.update(examItemActivity).set({ userId: me }).where(eq(examItemActivity.userId, other)),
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
    db.update(personalTimetableHistory).set({ userId: me }).where(eq(personalTimetableHistory.userId, other)),
    db.update(aiChanges).set({ actorId: me }).where(eq(aiChanges.actorId, other)),
    db.delete(aiChangeDismissals).where(eq(aiChangeDismissals.userId, other)),
    // Own question sets with their results (§22.72); together they may pass the caps, which only stops additions.
    // Their share links keep working, and reports of them follow the owner (§22.82). A notice that a set will be cleared went to the
    // other account's inbox, which goes: it starts over (§22.97).
    db.update(questionSets).set({ ownerId: me, clearNotifiedAt: null }).where(eq(questionSets.ownerId, other)),
    db.update(contentReports).set({ ownerId: me }).where(eq(contentReports.ownerId, other)),
    // Review dates are derived from the answers, which move; the other account's progress and reminder hour go.
    db.delete(reviewStates).where(eq(reviewStates.userId, other)),
    db.delete(studyReminders).where(eq(studyReminders.userId, other)),
    db.update(studyExams).set({ userId: me }).where(eq(studyExams.userId, other)),
    // Saved export layouts (§22.43): where both saved one for the same course and kind, this account's stays.
    sql`UPDATE export_layouts SET user_id = ${me} WHERE user_id = ${other}
      AND NOT EXISTS (SELECT 1 FROM export_layouts b WHERE b.user_id = ${me} AND b.course_id = export_layouts.course_id AND b.kind = export_layouts.kind)`,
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
    // Blocks, made by the account and against it; a block between the two would be the person blocking themselves.
    sql`INSERT INTO user_blocks (blocker_id, blocked_id, created_at)
      SELECT ${me}, blocked_id, created_at FROM user_blocks WHERE blocker_id = ${other} AND blocked_id <> ${me}
      ON CONFLICT DO NOTHING`,
    sql`INSERT INTO user_blocks (blocker_id, blocked_id, created_at)
      SELECT blocker_id, ${me}, created_at FROM user_blocks WHERE blocked_id = ${other} AND blocker_id <> ${me}
      ON CONFLICT DO NOTHING`,
    db.delete(userBlocks).where(or(eq(userBlocks.blockerId, other), eq(userBlocks.blockedId, other))),
    // Blocking someone ends the friendship (§22.63): one account's friend may be blocked by, or have blocked, the other.
    sql`DELETE FROM friendships f USING user_blocks b
      WHERE (f.user_lo = ${me} OR f.user_hi = ${me})
        AND ((b.blocker_id = f.user_lo AND b.blocked_id = f.user_hi) OR (b.blocker_id = f.user_hi AND b.blocked_id = f.user_lo))`,
    db.delete(deviceTokens).where(eq(deviceTokens.userId, other)),
    db.delete(notifications).where(eq(notifications.userId, other)),
    db.delete(userNotificationPrefs).where(eq(userNotificationPrefs.userId, other)),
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
        avatarUrl: null,
        tokenVersion: sql`${users.tokenVersion} + 1`,
        updatedAt: t,
      })
      .where(and(eq(users.id, other), isNull(users.deletedAt))),
    ...sharedMerge.recount,
    // The courses last and by id: whoever writes scores or attendance takes the course after its rows.
    sql`SELECT COUNT(*) FROM (SELECT id FROM courses WHERE owner_id = ${other} OR ${inList(sql.raw('id'), theirCourses)}
          ORDER BY id FOR NO KEY UPDATE) l`,
    db.update(courses).set({ ownerId: me }).where(eq(courses.ownerId, other)),
    ...theirCourses.map((cid) => bumpStatsRev(db, cid)),
  ];
  const results = await runBatch(
    db,
    statements.map((s) => ('getSQL' in s ? raw(s.getSQL()) : s)),
  );
  await bumpVersions(env, [userCoursesNs(me), userCoursesNs(other), ...theirCourses.map(courseNs)]);
  if (settle !== undefined) await tellSettled(env, results[statements.indexOf(settle)] as Settled[]);
  return { moved_courses: theirCourses.length };
}
