/**
 * Account self-deletion (SDD §22.15; App Store 5.1.1(v), UniBooks DELETE /auth/me). The personal data goes:
 * e-mail, name, password, sign-in methods (passkeys included), friends, own timetable, question sets and export layouts, devices,
 * links and sessions, the notification inbox and its push switch, the student number in every course they were ever
 * in (SDD §22.69), the e-mail and student number kept in roster difference reports, the e-mail in the errors of school
 * synchronisations, and the early-warning
 * decisions about them with the teacher's note (§22.60). Course records
 * (answers, attendance, submissions) stay for the course's grades, under a deleted-user placeholder name, and so does the class
 * list staff chose to keep (§22.89). A primary teacher must
 * first delete their courses or hand them over, so no course is left without its owner. The exception is a CycleUni
 * account deleted at the account center, which cannot be refused: its courses are archived first (SDD §22.39).
 */
import { and, asc, eq, isNull, or, type SQL, sql } from 'drizzle-orm';
import {
  calendarFeeds,
  courseMembers,
  courses,
  createDb,
  deviceTokens,
  exportLayouts,
  files,
  friendships,
  notifications,
  userBlocks,
  userNotificationPrefs,
  contentReports,
  oneTimeTokens,
  personalTimetableEntries,
  personalTimetableHistory,
  refreshTokens,
  rosterDiffs,
  schoolRosterSyncs,
  importRows,
  selfTeachers,
  sessionSecondFactors,
  ssoHandoffs,
  userSchoolIdentities,
  userIdentities,
  userPasskeys,
  users,
  webauthnChallenges,
  raw,
  runBatch,
} from '../../db';
import { earlyWarningReviews } from '../../db/earlyWarning';
import { aiChangeDismissals, aiChanges } from '../../db/aiChanges';
import { questionSets } from '../../db/questionSets';
import { reviewStates, studyExams, studyReminders } from '../../db/review';
import type { Env } from '../../env';
import { bumpVersions } from '../../lib/cache';
import { AppError } from '../../lib/errors';
import { defaultDisplayNameText } from '../../lib/defaultNames';
import { now } from '../../lib/time';
import { audit, type RequestMeta } from '../admin/audit';
import { courseNs, userCoursesNs } from '../courses/courses';
import { kickUserLiveIfOpen } from '../live/homePresence';
import { coursesWithNumberOf, lockRosters, type Settled, settleConflictsStmt, tellSettled } from '../roster/studentNo';
import type { DiffEntry } from '../roster/enrolment';
import type { SyncSummary } from '../schools/rosterSync';
import { evictFiles } from '../files/uploads';
import { closePendingApplication } from './teacherApplications';
import { lockAccount } from './lock';

/**
 * Two kinds of record name a student by e-mail address without a link to the account: a frozen roster's difference reports
 * (§22.43), where the entry becomes the bare account id, and the errors of the school's synchronisations (§22.20), where the
 * entry and its error stay and only the address goes. The updates that do so, each table's in the order of its ids.
 */
async function forgetAddress(db: ReturnType<typeof createDb>, userId: string) {
  const [account] = await db.select({ email: users.email }).from(users).where(eq(users.id, userId)).limit(1);
  if (account === undefined) return [];
  const email = account.email.toLowerCase();
  const isTheirs = (address: string) => address.toLowerCase() === email;
  const names = (json: SQL) => sql`position(${email} IN lower(${json})) > 0`;
  const t = rosterDiffs;
  // Rows staged for a school import (§22.116): the address, name and number go, and the apply step skips the row.
  const staged = db.update(importRows).set({ email: '', name: null, studentNo: null }).where(eq(importRows.email, email));
  const y = schoolRosterSyncs;
  const diffs = await db
    .select()
    .from(t)
    .where(names(sql`${t.addedJson} || ${t.removedJson} || ${t.missingJson}`))
    .orderBy(asc(t.id));
  const syncs = await db
    .select({ id: y.id, json: y.summaryJson })
    .from(y)
    .where(names(sql`${y.summaryJson}`))
    .orderBy(asc(y.id));
  const forget = (json: string) =>
    JSON.stringify((JSON.parse(json) as DiffEntry[]).map((e) => ('email' in e && isTheirs(e.email) ? { user_id: userId } : e)));
  // Only a run with results names anybody: one that failed as a whole stores an error code.
  const forgetErrors = (json: string) => {
    const summary = JSON.parse(json) as SyncSummary;
    const results = summary.results.map((r) => ({
      ...r,
      errors: r.errors.map((e) => (isTheirs(e.email) ? { ...e, email: '' } : e)),
    }));
    return JSON.stringify({ ...summary, results });
  };
  return [
    staged,
    ...diffs.map((r) =>
      db
        .update(t)
        .set({ addedJson: forget(r.addedJson), removedJson: forget(r.removedJson), missingJson: forget(r.missingJson) })
        .where(eq(t.id, r.id)),
    ),
    ...syncs.map((r) =>
      db
        .update(y)
        .set({ summaryJson: forgetErrors(r.json) })
        .where(eq(y.id, r.id)),
    ),
  ];
}

/**
 * Every table with a foreign key to `users`, sorted into what deleteAccount erases and what stays under the deleted-user placeholder (the user row
 * is soft-deleted, so a foreign key never blocks it). test/db/deleteCoverage.test.ts reads the schema against these two lists, so a
 * new table that points at a user has to be put in one of them on purpose.
 */
export const ERASED_USER_TABLES: readonly string[] = [
  'ai_change_dismissals',
  'ai_changes',
  'calendar_feeds',
  'course_members', // student number cleared, memberships ended
  'device_tokens',
  'friendships',
  'notifications',
  'one_time_tokens',
  'personal_timetable_entries',
  'personal_timetable_history',
  'question_sets',
  'refresh_tokens',
  'review_states',
  'self_teachers',
  'session_second_factors',
  'sso_handoffs',
  'study_exams',
  'study_reminders',
  'user_identities',
  'user_notification_prefs',
  'user_passkeys',
  'user_school_identities',
  'webauthn_challenges',
];
export const RETAINED_USER_TABLES: readonly string[] = [
  // Course records stay for the course's grades (header above).
  'activities',
  'announcement_reads',
  'announcements',
  'assignment_submissions',
  'assignments',
  'attendance_records',
  'attendance_schedules',
  'attendance_sessions',
  'course_messages',
  'courses',
  'discussion_replies',
  'discussion_topics',
  'exam_monitor_events',
  'exam_monitor_signals',
  'exam_monitor_beats',
  'export_jobs',
  'files', // but the pictures of their question sets go
  'group_members',
  'guests',
  'learning_alerts',
  'responses',
  'roster_imports',
  'submissions',
  // Teacher applications are closed as withdrawn (closePendingApplication); user_consents is the terms-acceptance record (version, time).
  'teacher_applications',
  // Who made a school's invitation link: the row is the school's and names only the (scrubbed) account.
  'teacher_invites',
  'user_consents',
];

export async function deleteAccount(
  env: Env,
  userId: string,
  meta: RequestMeta,
  opts: { ownedCoursesArchived?: boolean } = {},
): Promise<void> {
  const db = createDb(env.UNICOU_DB);
  const [{ n } = { n: 0 }] = await db
    .select({ n: sql<number>`COUNT(*)` })
    .from(courses)
    .where(and(eq(courses.ownerId, userId), isNull(courses.deletedAt)));
  if (n > 0 && opts.ownedCoursesArchived !== true) throw new AppError('auth.errDeleteOwnsCourses', { extra: { course_count: n } });
  const memberships = (
    await db
      .select({ c: courseMembers.courseId })
      .from(courseMembers)
      .where(and(eq(courseMembers.userId, userId), eq(courseMembers.status, 'active')))
  ).map((r) => r.c);
  const forgetAddresses = await forgetAddress(db, userId);
  // The placeholder name is marked (0012) and stored as the Chinese canonical text on the user row
  // (display_name is NOT NULL); it renders in each viewer's locale.
  const [account] = await db.select({ homeLiveUntil: users.homeLiveUntil }).from(users).where(eq(users.id, userId)).limit(1);
  const placeholder = defaultDisplayNameText('deleted', 'zh-TW');
  const t = now();
  // Every course they were ever in, removed rows included.
  const theirs = sql`${courses.id} IN (SELECT ${courseMembers.courseId} FROM ${courseMembers} WHERE ${courseMembers.userId} = ${userId})`;
  const [, , pictures, , , settled] = await runBatch(db, [
    // Not while a merge of the account runs: one of the two waits for the other here, holding nothing.
    raw(lockAccount(userId)),
    // Their class lists, for the numbers given up below; before any row is held.
    lockRosters(coursesWithNumberOf(userId)),
    // The pictures of their question sets (SDD §22.95): no new link to them from here, and the cleanup removes the objects.
    db
      .update(files)
      .set({ status: 'orphaned', originalName: null })
      .where(and(eq(files.ownerId, userId), eq(files.purpose, 'set_media')))
      .returning({ id: files.id }),
    // The student number, and one that was taken when they joined, goes in EVERY course they were ever in, removed rows included
    // (SDD §22.69).
    db
      .update(courseMembers)
      .set({ studentNo: null, studentNoState: null, studentNoFromRoster: null, studentNoTaken: null })
      .where(eq(courseMembers.userId, userId)),
    db
      .update(courseMembers)
      .set({ status: 'removed', removedAt: t })
      .where(and(eq(courseMembers.userId, userId), eq(courseMembers.status, 'active'))),
    // Whoever shared a number with them may now be the only one holding it.
    settleConflictsStmt({ course: sql`SELECT course_id FROM course_members WHERE user_id = ${userId}` }),
    db.delete(userIdentities).where(eq(userIdentities.userId, userId)),
    db.delete(friendships).where(or(eq(friendships.userLo, userId), eq(friendships.userHi, userId))),
    db.delete(userBlocks).where(or(eq(userBlocks.blockerId, userId), eq(userBlocks.blockedId, userId))),
    // The reports they made, and reports of them as a person or of their question sets, text included (moot once the account is gone).
    db
      .delete(contentReports)
      .where(
        or(
          eq(contentReports.reporterId, userId),
          eq(contentReports.ownerId, userId),
          and(eq(contentReports.kind, 'user'), eq(contentReports.targetId, userId)),
        ),
      ),
    db.delete(personalTimetableEntries).where(eq(personalTimetableEntries.userId, userId)),
    db.delete(personalTimetableHistory).where(eq(personalTimetableHistory.userId, userId)),
    db.delete(aiChanges).where(eq(aiChanges.actorId, userId)),
    db.delete(aiChangeDismissals).where(eq(aiChangeDismissals.userId, userId)),
    db.delete(reviewStates).where(eq(reviewStates.userId, userId)),
    db.delete(questionSets).where(eq(questionSets.ownerId, userId)),
    db.delete(studyReminders).where(eq(studyReminders.userId, userId)),
    db.delete(studyExams).where(eq(studyExams.userId, userId)),
    db.delete(deviceTokens).where(eq(deviceTokens.userId, userId)),
    // The inbox snapshots and their push switch are personal data, not course records.
    db.delete(notifications).where(eq(notifications.userId, userId)),
    db.delete(userNotificationPrefs).where(eq(userNotificationPrefs.userId, userId)),
    db.delete(calendarFeeds).where(eq(calendarFeeds.userId, userId)),
    db.delete(oneTimeTokens).where(eq(oneTimeTokens.userId, userId)),
    db.delete(refreshTokens).where(eq(refreshTokens.userId, userId)),
    db.delete(userPasskeys).where(eq(userPasskeys.userId, userId)),
    db.delete(webauthnChallenges).where(eq(webauthnChallenges.userId, userId)),
    db.delete(sessionSecondFactors).where(eq(sessionSecondFactors.userId, userId)),
    db.delete(ssoHandoffs).where(eq(ssoHandoffs.userId, userId)),
    // Only their own layouts; the course's shared one has user_id ''.
    db.delete(exportLayouts).where(eq(exportLayouts.userId, userId)),
    ...forgetAddresses,
    // The early-warning decisions about them, the teacher's note for the tutor included (SDD §22.60).
    db.delete(earlyWarningReviews).where(eq(earlyWarningReviews.userId, userId)),
    // Student number and affiliation from a school sign-in (SDD §22.42).
    db.delete(userSchoolIdentities).where(eq(userSchoolIdentities.userId, userId)),
    db.delete(selfTeachers).where(eq(selfTeachers.userId, userId)),
    db
      .update(users)
      .set({
        deletedAt: t,
        email: `deleted+${userId}@invalid.unicou`,
        displayName: placeholder,
        displayNameKind: 'deleted',
        avatarUrl: null,
        defaultStudentNo: null,
        passwordHash: null,
        passwordParams: null,
        username: null,
        notifyPrefsJson: null,
        dismissedHintsJson: null,
        periodsJson: null,
        homeLiveUntil: null,
        tokenVersion: sql`${users.tokenVersion} + 1`,
        updatedAt: t,
      })
      .where(and(eq(users.id, userId), isNull(users.deletedAt))),
    // Those courses' stats / export caches (keyed by stats_rev) move on, so no staff view or export shows them again. Last and by
    // id: whoever changes a class list, scores or attendance takes the course after its rows (SDD §22.58.2).
    raw(sql`SELECT COUNT(*) FROM (SELECT ${courses.id} FROM ${courses} WHERE ${theirs} ORDER BY ${courses.id} FOR NO KEY UPDATE) l`),
    db
      .update(courses)
      .set({ statsRev: sql`${courses.statsRev} + 1` })
      .where(theirs),
  ]);
  await evictFiles(
    env,
    pictures.map((f) => f.id),
  );
  await closePendingApplication(env, userId, { outcome: 'withdrawn', via: 'delete', actorId: userId });
  await kickUserLiveIfOpen(env, userId, account?.homeLiveUntil, 4003);
  await bumpVersions(env, [userCoursesNs(userId), ...memberships.map(courseNs)]);
  await tellSettled(env, settled as Settled[]);
  await audit(env, {
    actorId: userId,
    action: 'account.delete',
    targetType: 'user',
    targetId: userId,
    details: { courses_left: memberships.length },
    ...meta,
  });
}
