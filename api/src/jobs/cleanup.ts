/**
 * Daily cleanup (cron `0 19 * * *`, 03:00 Taipei, SDD §4.2; `cleanupUntilDone`): expired tokens, previews, exports, files, GPS coordinates, old audit,
 * question import Idempotency-Keys, closed teacher applications past retention, expired invitations (pending accounts never claimed by a Google / Apple sign-in, accounts/invitations.ts),
 * expired passkey challenges / second-factor marks, finished or stuck export jobs, unclaimed public-play guests,
 * student numbers past their retention (SDD §22.69), what a deleted activity leaves behind (jobs/deletedData.ts), and every deleted course whole, rows and stored files (jobs/purgeCourses.ts).
 * Every step runs on its own: one that throws is logged, reported in `failedSteps`, counts as backlog, and never stops the rest.
 */
import { aiChanges } from '../db/aiChanges';
import { and, asc, eq, inArray, lt, ne, notInArray, sql, type SQL } from 'drizzle-orm';
import type { PgTable } from 'drizzle-orm/pg-core';
import {
  activities,
  auditEvents,
  courseCopies,
  courseMembers,
  courseMessages,
  courseRosters,
  courses,
  createDb,
  deviceTokens,
  examMonitorBeats,
  examMonitorEvents,
  examMonitorSignals,
  exportJobs,
  guests,
  importRows,
  importRuns,
  learningAlerts,
  mergeRefusals,
  contentReports,
  personalTimetableHistory,
  oneTimeTokens,
  queueDedupe,
  idempotencyKeys,
  questionImportKeys,
  refreshTokens,
  responses,
  rosterImports,
  schoolRosterSyncs,
  sessionSecondFactors,
  ssoFlows,
  ssoHandoffs,
  submissions,
  teacherApplications,
  webauthnChallenges,
  type Database,
  runBatch,
  writtenRows,
  rowsOf,
} from '../db';
import { earlyWarningReviews } from '../db/earlyWarning';
import type { Env } from '../env';
import { log } from '../lib/log';
import { savedRosterLive } from '../services/roster/savedRoster';
import { POLICY } from '../lib/policy';
import { captureError } from '../lib/sentry';
import { inList } from '../lib/sql';
import { DAY, HOUR, now } from '../lib/time';
import { wakeRunner } from '../services/schools/imports/runs';
import { PUSH_TOKEN_STALE } from '../services/notify/push';
import { purgeExpiredInvitations, renewActiveCourseInvitations } from '../services/accounts/invitations';
import { purgeAttendanceCoords } from '../services/attendance/attendance';
import { expireExports } from '../services/exports/exports';
import { cleanupFiles } from '../services/files/uploads';
import { purgeSlides } from '../services/slides/slides';
import { resealSecrets } from '../services/schools/reseal';
import { sebEvents } from '../db/seb';
import { deletedActivityIds, deletedCourseIds, purgeDeletedGuests } from './deletedData';
import { expireAnswerImages, noticeExpiringImages } from '../services/activities/imageRetention';
import { expireSubmissionFiles, noticeExpiringFiles } from '../services/assignments/fileRetention';
import { purgeDeletedCourses } from './purgeCourses';
import { LIVE } from '../services/activities/activities';
import { bumpGuestCourses, deleteGuests, dropGuestPapers } from '../services/public/guestData';

export interface CleanupReport {
  queueDedupe: number;
  exportsExpired: number;
  filesDeleted: number;
  /** Closed sheets whose GPS coordinates were cleared (ATT_GPS_RETENTION_DAYS). */
  coordsPurged: number;
  /** Expired refresh tokens (each refresh rotates, so a live session leaves ~one row per access TTL). */
  refreshTokens: number;
  /** Push device tokens the app has not registered again for PUSH_TOKEN_STALE (docs/runbook-push.md §7). */
  staleDeviceTokens: number;
  /** Expired one-time tokens (legacy activation / verify-email / reset links; no new ones are issued). */
  oneTimeTokens: number;
  /** Expired school sign-in flows and native hand-off codes (SDD §22.20). */
  ssoFlows: number;
  /** Roster-import previews past expiry + ROSTER_IMPORT_RETENTION (student numbers and names). */
  rosterImports: number;
  /** Class lists staff kept that may no longer be used (SDD §22.89). */
  savedRosters: number;
  /** Audit events older than AUDIT_RETENTION_DAYS. */
  auditEvents: number;
  /** Question import Idempotency-Keys past IDEMPOTENCY_TTL (SDD §22.27). */
  questionImportKeys: number;
  idempotencyKeys: number;
  /** Course copy jobs past IDEMPOTENCY_TTL (SDD §22.34). */
  courseCopies: number;
  /** Closed teacher applications past TEACHER_APPLICATION_RETENTION (SDD §22.33; pending ones are kept). */
  teacherApplications: number;
  /** Student numbers cleared: removed students, archived and deleted courses (SDD §22.69). */
  studentNosCleared: number;
  /** Refused account merges past MERGE_REFUSAL_RETENTION. */
  mergeRefusals: number;
  /** School roster sync summaries past ROSTER_SYNC_RETENTION (addresses of the rows that failed). */
  rosterSyncs: number;
  /** School imports: runs left unfinished, now cancelled; staged rows deleted; runs whose step was lost, woken again. */
  importsCancelled: number;
  importRows: number;
  importsWoken: number;
  /** Handled reports past REPORT_RETENTION (SDD §22.63; open ones are kept). */
  reports: number;
  timetable: number;
  aiChange: number;
  /** Pending invitations extended because their course is being taught. */
  invitesRenewed: number;
  /** Expired invitations deleted (never-activated accounts past invite_expires_at, with their enrollments). */
  invitesExpired: number;
  /** Expired passkey challenges and second-factor marks of sessions older than any refresh token. */
  passkeyRows: number;
  /** Failed / expired export_jobs rows past EXPORT_JOB_RETENTION. */
  exportJobsDeleted: number;
  /** Queued / running exports older than EXPORT_STUCK_AFTER, marked failed. */
  exportsStuck: number;
  /** Unclaimed public-play guests (and their users rows, answers included) past GUEST_RETENTION. */
  guestsDeleted: number;
  /** Exam monitor events of deleted activities / courses. */
  monitorEventsDeleted: number;
  /** Exam monitor signals (0154: clipboard, full screen, blur, native) of deleted activities / courses. */
  monitorSignalsDeleted: number;
  /** Exam monitor data state (exam_monitor_beats) of deleted activities / courses. */
  monitorBeatsDeleted: number;
  /** SEB page events (blocked attempts, ways in, the retired browser reports) of deleted activities / courses. */
  sebEventsDeleted: number;
  /** Public-play guests of deleted activities / courses, answered or not. */
  deletedActivityGuests: number;
  /** Learning alerts of deleted courses. */
  courseAlertsDeleted: number;
  /** Private messages of deleted courses. */
  courseMessagesDeleted: number;
  /** Stored secrets re-sealed under the new SECRET_KEY (only while SECRET_KEY_PREVIOUS is set). */
  secretsResealed: number;
  /** Deleted courses removed with all their rows and stored files (jobs/purgeCourses.ts). */
  /** Assignments whose submitted files were marked for removal (SDD §12.6), and how many files. */
  hwFilesExpiredAssignments: number;
  hwFilesExpired: number;
  /** Assignments whose staff were told their files expire soon. */
  hwFilesNoticed: number;
  /** Photo answers removed past their retention, and activities whose staff were told (SDD §12.6). */
  answerImagesExpired: number;
  answerImagesNoticed: number;
  coursesPurged: number;
  /** Stored objects those courses held, deleted from R2. */
  courseObjectsDeleted: number;
  /** Names of the steps that threw this run (their work is retried next hour). */
  failedSteps: string[];
  /** True when the batch limit was hit and rows remain for the next run. */
  backlog: boolean;
}

/**
 * Delete at most [limit] rows of [table] matching [where]; the rest wait for the next round.
 * Returns the count and whether the limit was hit.
 */
async function purgeBefore(db: Database, table: PgTable, where: SQL | undefined, limit: number): Promise<{ n: number; more: boolean }> {
  const res = await db.delete(table).where(
    inArray(
      sql`ctid`,
      db
        .select({ r: sql`ctid` })
        .from(table)
        .where(where)
        .limit(limit),
    ),
  );
  const n = writtenRows(res);
  return { n, more: n >= limit };
}

/**
 * School imports (SDD §22.116): a run left collecting, ready or held for SCHOOL_IMPORT_UNFINISHED_TTL is cancelled, and one that should be
 * working but has not moved for an hour is handed to its runner again.
 */
async function tidyImports(env: Env, db: Database, t: number): Promise<{ cancelled: number; woken: number }> {
  const stale = await db.execute(sql`UPDATE ${importRuns} SET status = 'cancelled', ended_at = ${t}, updated_at = ${t}
    WHERE status IN ('collecting', 'ready', 'held') AND updated_at <= ${t - POLICY.SCHOOL_IMPORT_UNFINISHED_TTL}`);
  const lost = await rowsOf<{ id: string }>(
    db,
    sql`SELECT id FROM ${importRuns} WHERE status IN ('checking', 'applying') AND updated_at <= ${t - HOUR}
      AND (lease_until IS NULL OR lease_until <= ${t}) LIMIT ${POLICY.CRON_BATCH_LIMIT}`,
  );
  for (const run of lost) await wakeRunner(env, run.id);
  return { cancelled: writtenRows(stale), woken: lost.length };
}

/**
 * Mark queued / running exports older than EXPORT_STUCK_AFTER failed (a lost queue message or a crashed consumer leaves
 * them there forever; processExport only claims `queued`). The user can request the export again.
 */
async function failStuckExports(db: Database, t: number): Promise<{ n: number; more: boolean }> {
  const res = await db
    .update(exportJobs)
    .set({ status: 'failed', errorCode: 'common.errInternal', finishedAt: t })
    .where(
      inArray(
        sql`ctid`,
        db
          .select({ r: sql`ctid` })
          .from(exportJobs)
          .where(and(inArray(exportJobs.status, ['queued', 'running']), lt(exportJobs.createdAt, t - POLICY.EXPORT_STUCK_AFTER)))
          .limit(POLICY.CRON_BATCH_LIMIT),
      ),
    );
  const n = writtenRows(res);
  return { n, more: n >= POLICY.CRON_BATCH_LIMIT };
}

/**
 * Delete the public-play guests nobody claimed within GUEST_RETENTION, answers included: the settled activity's counts follow.
 * One whose activity is live waits (its answers are still in the Durable Object). Deleted activities: jobs/deletedData.ts.
 */
async function purgeGuests(db: Database, t: number): Promise<{ n: number; more: boolean }> {
  const rows = await db
    .select({ id: guests.id })
    .from(guests)
    .innerJoin(activities, eq(activities.id, guests.activityId))
    .where(and(lt(guests.createdAt, t - POLICY.GUEST_RETENTION), notInArray(activities.status, [...LIVE])))
    .orderBy(asc(guests.createdAt))
    .limit(POLICY.CRON_BATCH_LIMIT + 1);
  const ids = rows.slice(0, POLICY.CRON_BATCH_LIMIT).map((r) => r.id);
  if (ids.length === 0) return { n: 0, more: false };
  const due = sql`SELECT id FROM guests WHERE ${inList(guests.id, ids)}`;
  await runBatch(db, [
    dropGuestPapers(sql`SELECT id FROM submissions WHERE ${inList(submissions.userId, ids)}`),
    // Answers without a submission (none are written so) would otherwise outlive their author.
    db.delete(responses).where(inList(responses.userId, ids)),
    bumpGuestCourses(due),
    deleteGuests(due),
  ]);
  return { n: ids.length, more: rows.length > ids.length };
}

/**
 * SDD §22.69: clear the student numbers (those that were taken at joining too) past their retention, at most CRON_BATCH_LIMIT rows
 * per rule: a student removed or left STUDENT_NO_REMOVED_RETENTION ago, every member of a course archived STUDENT_NO_ARCHIVED_RETENTION ago, every member of
 * a deleted course. The members first, then their courses by id (stats and export caches), as whoever changes a class list takes
 * them; a member somebody is changing at this moment waits for the next run.
 */
async function purgeStudentNumbers(db: Database, t: number): Promise<{ n: number; more: boolean }> {
  const rules: SQL[] = [
    sql`${courseMembers.status} = 'removed' AND ${courseMembers.removedAt} < ${t - POLICY.STUDENT_NO_REMOVED_RETENTION}`,
    sql`${courseMembers.courseId} IN (SELECT ${courses.id} FROM ${courses} WHERE ${courses.archivedAt} < ${t - POLICY.STUDENT_NO_ARCHIVED_RETENTION})`,
    inArray(courseMembers.courseId, deletedCourseIds(db)),
  ];
  const dueOf = (rule: SQL, limit: number) =>
    db
      .select({ r: sql`ctid` })
      .from(courseMembers)
      .where(and(sql`(${courseMembers.studentNo} IS NOT NULL OR ${courseMembers.studentNoTaken} IS NOT NULL)`, rule))
      .limit(limit);
  // One read first: on most days no rule has a row.
  const found = await runBatch(
    db,
    rules.map((rule) => dueOf(rule, 1)),
  );
  let n = 0;
  let more = false;
  for (const [i, rule] of rules.entries()) {
    if (found[i]?.length === 0) continue;
    const [row] = (await db.execute(sql`
      WITH due (r) AS MATERIALIZED (${dueOf(rule, POLICY.CRON_BATCH_LIMIT).for('no key update', { skipLocked: true })}),
        cleared AS (UPDATE course_members SET student_no = NULL, student_no_state = NULL, student_no_from_roster = NULL,
            student_no_taken = NULL
          WHERE ctid IN (SELECT r FROM due) RETURNING course_id),
        held AS MATERIALIZED (SELECT id FROM courses WHERE id IN (SELECT course_id FROM cleared) ORDER BY id FOR NO KEY UPDATE),
        bumped AS (UPDATE courses SET stats_rev = stats_rev + 1 WHERE id IN (SELECT id FROM held))
      SELECT COUNT(*) AS n FROM cleared`)) as unknown as { n: number }[];
    const cleared = row?.n ?? 0;
    n += cleared;
    more ||= cleared >= POLICY.CRON_BATCH_LIMIT;
  }
  return { n, more };
}

/**
 * The daily run: a full `cleanup` round, then rounds of only the steps that reported a backlog, until none does, a step fails (it
 * would fail again), or the budget runs out. (A round is about 50 statements, so one long table must not repeat the other steps.)
 * Returns the last round's report (0 for a step that round left out) and how many rounds ran.
 */
export async function cleanupUntilDone(env: Env): Promise<CleanupReport & { rounds: number }> {
  const started = Date.now();
  let rounds = 0;
  let report: CleanupReport;
  let unfinished: ReadonlySet<string> | undefined;
  do {
    ({ report, unfinished } = await cleanupRound(env, unfinished));
    rounds++;
  } while (
    report.backlog &&
    report.failedSteps.length === 0 &&
    rounds < POLICY.CLEANUP_MAX_ROUNDS &&
    Date.now() - started < POLICY.CLEANUP_BUDGET
  );
  return { ...report, rounds };
}

/** One full round: every step once. */
export async function cleanup(env: Env): Promise<CleanupReport> {
  return (await cleanupRound(env)).report;
}

/** Every step once, or only the steps named in [only]; `unfinished` names the steps that left rows behind. */
async function cleanupRound(env: Env, only?: ReadonlySet<string>): Promise<{ report: CleanupReport; unfinished: ReadonlySet<string> }> {
  const db = createDb(env.UNICOU_DB);
  const failedSteps: string[] = [];
  const unfinished = new Set<string>();
  /** Run one step (skipped when not in [only]); a throw is logged and reported, counts as backlog, and yields [fallback] so later steps still run. */
  const safe = async <T>(name: string, fn: () => Promise<T>, fallback: T): Promise<T> => {
    if (only && !only.has(name)) return fallback;
    try {
      return await fn();
    } catch (e) {
      failedSteps.push(name);
      unfinished.add(name);
      log('error', { msg: 'cleanup.step_failed', step: name, err: e instanceof Error ? e.message : String(e) });
      captureError(e, { route: `cron:cleanup:${name}` });
      return fallback;
    }
  };
  const purge = async (name: string, table: PgTable, where: SQL | undefined, limit: number = POLICY.CRON_BATCH_LIMIT): Promise<number> => {
    const r = await safe(name, () => purgeBefore(db, table, where, limit), { n: 0, more: false });
    if (r.more) unfinished.add(name);
    return r.n;
  };

  // Fetch limit + 1 keys to learn whether a backlog remains (following UniBooks), delete at most `limit`.
  const queueDedupeN = await safe(
    'queueDedupe',
    async () => {
      const results = await db
        .select({ key: queueDedupe.key })
        .from(queueDedupe)
        .where(lt(queueDedupe.createdAt, now() - POLICY.QUEUE_DEDUPE_TTL))
        .orderBy(asc(queueDedupe.createdAt))
        .limit(POLICY.CRON_BATCH_LIMIT + 1);
      const keys = results.slice(0, POLICY.CRON_BATCH_LIMIT).map((r) => r.key);
      if (keys.length > 0) await db.delete(queueDedupe).where(inList(queueDedupe.key, keys));
      if (results.length > POLICY.CRON_BATCH_LIMIT) unfinished.add('queueDedupe');
      return keys.length;
    },
    0,
  );
  const files = await safe('files', () => cleanupFiles(env), { pending: 0, orphaned: 0, more: false });
  if (files.more) unfinished.add('files');
  await safe('slides', () => purgeSlides(env), 0);
  const coords = await safe('coords', () => purgeAttendanceCoords(env), { sheets: 0, schedules: 0, backlog: false });
  if (coords.backlog) unfinished.add('coords');
  const t = now();
  // A rotated or revoked row is still needed for replay detection until the token itself expires.
  const refresh = await purge('refreshTokens', refreshTokens, lt(refreshTokens.expiresAt, t), POLICY.CLEANUP_TOKEN_BATCH);
  // iOS never expires an unused push token and Android only after 270 days; the app re-registers weekly while used.
  const staleDevices = await purge('deviceTokens', deviceTokens, lt(deviceTokens.updatedAt, t - PUSH_TOKEN_STALE));
  const ott = await purge('oneTimeTokens', oneTimeTokens, lt(oneTimeTokens.expiresAt, t));
  // School sign-ins in flight live ≤ 10 minutes, used or not (services/accounts/schoolSso.ts).
  const flows = await purge('ssoFlows', ssoFlows, lt(ssoFlows.expiresAt, t));
  const handoffs = await purge('ssoHandoffs', ssoHandoffs, lt(ssoHandoffs.expiresAt, t));
  const imports = await purge('rosterImports', rosterImports, lt(rosterImports.expiresAt, t - POLICY.ROSTER_IMPORT_RETENTION));
  const savedRosters = await purge(
    'savedRosters',
    courseRosters,
    sql`NOT EXISTS (SELECT 1 FROM ${courses} WHERE ${courses.id} = ${courseRosters.courseId} AND ${savedRosterLive(t)})`,
  );
  const importKeys = await purge('questionImportKeys', questionImportKeys, lt(questionImportKeys.createdAt, t - POLICY.IDEMPOTENCY_TTL));
  const restKeys = await purge('idempotencyKeys', idempotencyKeys, lt(idempotencyKeys.expiresAt, new Date(t)));
  // Their uncommitted files are pending uploads, removed by the files step above.
  const copies = await purge('courseCopies', courseCopies, lt(courseCopies.createdAt, t - POLICY.IDEMPOTENCY_TTL));
  // Closed (anything but pending) for TEACHER_APPLICATION_RETENTION: the row goes, the audit event of the decision stays.
  // `reviewed_at` is the closing time of every closed row; `updated_at` only covers a row that somehow lacks it.
  const teacherApps = await purge(
    'teacherApplications',
    teacherApplications,
    and(
      ne(teacherApplications.status, 'pending'),
      lt(sql`coalesce(${teacherApplications.reviewedAt}, ${teacherApplications.updatedAt})`, t - POLICY.TEACHER_APPLICATION_RETENTION),
    ),
  );
  const numbers = await safe('studentNos', () => purgeStudentNumbers(db, t), { n: 0, more: false });
  if (numbers.more) unfinished.add('studentNos');
  const refusals = await purge('mergeRefusals', mergeRefusals, lt(mergeRefusals.createdAt, t - POLICY.MERGE_REFUSAL_RETENTION));
  const rosterSyncs = await purge('rosterSyncs', schoolRosterSyncs, lt(schoolRosterSyncs.createdAt, t - POLICY.ROSTER_SYNC_RETENTION));
  const schoolImports = await safe('imports', () => tidyImports(env, db, t), { cancelled: 0, woken: 0 });
  // Names, addresses and numbers staged for a run, SCHOOL_IMPORT_ROWS_RETENTION after it ended.
  const ended = sql`SELECT id FROM import_runs WHERE ended_at IS NOT NULL AND rows_purged = 0 AND ended_at < ${t - POLICY.SCHOOL_IMPORT_ROWS_RETENTION}`;
  const stagedRows = await purge('importRows', importRows, sql`${importRows.runId} IN (${ended})`);
  await safe(
    'importRunsPurged',
    () =>
      db.execute(sql`UPDATE ${importRuns} SET rows_purged = 1 WHERE id IN (${ended})
        AND NOT EXISTS (SELECT 1 FROM import_rows w WHERE w.run_id = ${importRuns.id})`),
    undefined,
  );
  const timetable = await purge(
    'timetableHistory',
    personalTimetableHistory,
    lt(personalTimetableHistory.removedAt, new Date(t - POLICY.TIMETABLE_HISTORY_RETENTION)),
  );
  const aiChange = await purge('aiChanges', aiChanges, lt(aiChanges.createdAt, new Date(t - POLICY.AI_CHANGE_RETENTION)));
  const reports = await purge(
    'reports',
    contentReports,
    and(eq(contentReports.status, 'resolved'), lt(contentReports.resolvedAt, t - POLICY.REPORT_RETENTION)),
  );
  // Before the purge, so a course that just started teaching again keeps its invitations.
  const renewals = await safe('inviteRenewal', () => renewActiveCourseInvitations(env), { renewed: 0, backlog: false });
  if (renewals.backlog) unfinished.add('inviteRenewal');
  const invites = await safe('invitations', () => purgeExpiredInvitations(env), { deleted: 0, kept: 0, backlog: false });
  if (invites.backlog) unfinished.add('invitations');
  const audit = await purge('auditEvents', auditEvents, lt(auditEvents.createdAt, t - POLICY.AUDIT_RETENTION_DAYS * DAY));
  // Passkey ceremonies live WEBAUTHN_CHALLENGE_TTL; a second-factor mark is bound to a refresh family, so none outlives REFRESH_TTL.
  const challenges = await purge('webauthnChallenges', webauthnChallenges, lt(webauthnChallenges.expiresAt, t));
  const factors = await purge('sessionSecondFactors', sessionSecondFactors, lt(sessionSecondFactors.verifiedAt, t - POLICY.REFRESH_TTL));
  const exportsExpired = await safe('exportsExpire', () => expireExports(env), 0);
  const stuck = await safe('exportsStuck', () => failStuckExports(db, now()), { n: 0, more: false });
  if (stuck.more) unfinished.add('exportsStuck');
  // Failed / expired: `expires_at` for an expired export, else when it failed (`finished_at`), else when it was requested.
  const exportRows = await purge(
    'exportJobs',
    exportJobs,
    and(
      inArray(exportJobs.status, ['failed', 'expired']),
      lt(sql`coalesce(${exportJobs.expiresAt}, ${exportJobs.finishedAt}, ${exportJobs.createdAt})`, t - POLICY.EXPORT_JOB_RETENTION),
    ),
  );
  const guestRes = await safe('guests', () => purgeGuests(db, t), { n: 0, more: false });
  if (guestRes.more) unfinished.add('guests');
  // Deleted by the teacher (no grace period: restoring an activity does not bring these back); archived courses and reset activities keep everything.
  const monitorEvents = await purge('monitorEvents', examMonitorEvents, inArray(examMonitorEvents.activityId, deletedActivityIds(db)));
  const monitorSignals = await purge('monitorSignals', examMonitorSignals, inArray(examMonitorSignals.activityId, deletedActivityIds(db)));
  const monitorBeats = await purge('monitorBeats', examMonitorBeats, inArray(examMonitorBeats.activityId, deletedActivityIds(db)));
  const sebEventsN = await purge('sebEvents', sebEvents, inArray(sebEvents.activityId, deletedActivityIds(db)));
  const deletedGuests = await safe('deletedGuests', () => purgeDeletedGuests(db), { n: 0, more: false });
  if (deletedGuests.more) unfinished.add('deletedGuests');
  const courseAlerts =
    (await purge('courseAlerts', learningAlerts, inArray(learningAlerts.courseId, deletedCourseIds(db)))) +
    (await purge('earlyWarningReviews', earlyWarningReviews, inArray(earlyWarningReviews.courseId, deletedCourseIds(db))));
  const messages = await purge('courseMessages', courseMessages, inArray(courseMessages.courseId, deletedCourseIds(db)));
  // Submitted homework files past their retention: objects deleted, rows kept as `expired` (SDD §12.6).
  const hwExpired = await safe('hwFilesExpire', () => expireSubmissionFiles(env), { assignments: 0, files: 0, backlog: false });
  if (hwExpired.backlog) unfinished.add('hwFilesExpire');
  const hwNotice = await safe('hwFilesNotice', () => noticeExpiringFiles(env), { assignments: 0, pushed: 0 });
  const images = await safe('answerImagesExpire', () => expireAnswerImages(env), { files: 0, backlog: false });
  if (images.backlog) unfinished.add('answerImagesExpire');
  const imagesNotice = await safe('answerImagesNotice', () => noticeExpiringImages(env), { activities: 0, pushed: 0 });
  // The deleted courses go whole (rows, files, objects); what they leave for the steps above is nothing.
  const purged = await safe('purgeCourses', () => purgeDeletedCourses(env), { courses: 0, objects: 0, backlog: false });
  if (purged.backlog) unfinished.add('purgeCourses');
  const resealed = await safe('reseal', () => resealSecrets(env), 0);
  const report: CleanupReport = {
    queueDedupe: queueDedupeN,
    exportsExpired,
    filesDeleted: files.pending + files.orphaned,
    coordsPurged: coords.sheets,
    refreshTokens: refresh,
    staleDeviceTokens: staleDevices,
    oneTimeTokens: ott,
    ssoFlows: flows + handoffs,
    rosterImports: imports,
    savedRosters,
    auditEvents: audit,
    questionImportKeys: importKeys,
    idempotencyKeys: restKeys,
    courseCopies: copies,
    teacherApplications: teacherApps,
    studentNosCleared: numbers.n,
    mergeRefusals: refusals,
    rosterSyncs,
    importsCancelled: schoolImports.cancelled,
    importRows: stagedRows,
    importsWoken: schoolImports.woken,
    reports,
    timetable,
    aiChange,
    invitesRenewed: renewals.renewed,
    invitesExpired: invites.deleted,
    passkeyRows: challenges + factors,
    exportJobsDeleted: exportRows,
    exportsStuck: stuck.n,
    guestsDeleted: guestRes.n,
    monitorEventsDeleted: monitorEvents,
    monitorSignalsDeleted: monitorSignals,
    monitorBeatsDeleted: monitorBeats,
    sebEventsDeleted: sebEventsN,
    deletedActivityGuests: deletedGuests.n,
    courseAlertsDeleted: courseAlerts,
    courseMessagesDeleted: messages,
    hwFilesExpiredAssignments: hwExpired.assignments,
    hwFilesExpired: hwExpired.files,
    hwFilesNoticed: hwNotice.assignments,
    answerImagesExpired: images.files,
    answerImagesNoticed: imagesNotice.activities,
    coursesPurged: purged.courses,
    courseObjectsDeleted: purged.objects,
    secretsResealed: resealed,
    failedSteps,
    backlog: unfinished.size > 0,
  };
  return { report, unfinished };
}
