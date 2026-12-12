/**
 * Hourly cleanup (cron `17 * * * *`, SDD §4.2): expired tokens, previews, exports, files, GPS coordinates, old audit,
 * and expired invitations (pending accounts never claimed by a Google / Apple sign-in, accounts/invitations.ts).
 */
import { asc, inArray, lt, sql, type SQL } from 'drizzle-orm';
import type { SQLiteTable } from 'drizzle-orm/sqlite-core';
import {
  auditEvents,
  courseMembers,
  courses,
  createDb,
  oneTimeTokens,
  queueDedupe,
  refreshTokens,
  rosterImports,
  ssoFlows,
  ssoHandoffs,
  type Database,
} from '../db';
import type { Env } from '../env';
import { POLICY } from '../lib/policy';
import { inList } from '../lib/sql';
import { now } from '../lib/time';
import { purgeExpiredInvitations } from '../services/accounts/invitations';
import { purgeAttendanceCoords } from '../services/attendance/attendance';
import { expireExports } from '../services/exports/exports';
import { cleanupFiles } from '../services/files/uploads';

export interface CleanupReport {
  queueDedupe: number;
  exportsExpired: number;
  filesDeleted: number;
  /** Closed sheets whose GPS coordinates were cleared (ATT_GPS_RETENTION_DAYS). */
  coordsPurged: number;
  /** Expired refresh tokens (each refresh rotates, so a live session leaves ~one row per access TTL). */
  refreshTokens: number;
  /** Expired one-time tokens (legacy activation / verify-email / reset links; no new ones are issued). */
  oneTimeTokens: number;
  /** Expired school sign-in flows and native hand-off codes (SDD §22.20). */
  ssoFlows: number;
  /** Roster-import previews past expiry + ROSTER_IMPORT_RETENTION (student numbers and names). */
  rosterImports: number;
  /** Audit events older than AUDIT_RETENTION_DAYS. */
  auditEvents: number;
  /** Expired invitations deleted (never-activated accounts past invite_expires_at, with their enrolments). */
  invitesExpired: number;
  /** Student numbers cleared by the retention rules (removed members, deleted / archived courses). */
  studentNosCleared: number;
  /** True when the batch limit was hit and rows remain for the next run. */
  backlog: boolean;
}

/**
 * Delete at most CRON_BATCH_LIMIT rows of [table] matching [where]; the rest wait for the next hourly run.
 * Returns the count and whether the limit was hit.
 */
async function purgeBefore(db: Database, table: SQLiteTable, where: SQL | undefined): Promise<{ n: number; more: boolean }> {
  const res = await db
    .delete(table)
    .where(
      inArray(
        sql`rowid`,
        db
          .select({ r: sql`rowid` })
          .from(table)
          .where(where)
          .limit(POLICY.CRON_BATCH_LIMIT),
      ),
    )
    .run();
  const n = res.meta.changes;
  return { n, more: n >= POLICY.CRON_BATCH_LIMIT };
}

/**
 * G2/G3 (docs/05 §15.1): clear the student number of members past their retention, at most CRON_BATCH_LIMIT rows per rule.
 * Three set-based rules, each bumping stats_rev of the courses it touches first (same batch; the cutoff rows are picked by rowid
 * so both statements see the same rows): a member removed or left > STUDENT_NO_REMOVED_RETENTION_DAYS ago; any member of a course
 * deleted > STUDENT_NO_DELETED_COURSE_RETENTION_DAYS ago; any member of a course archived > STUDENT_NO_ARCHIVED_COURSE_RETENTION_DAYS ago.
 */
export async function purgeStudentNumbers(db: Database, t: number): Promise<{ n: number; more: boolean }> {
  const day = 24 * 60 * 60 * 1000;
  const rules: SQL[] = [
    sql`${courseMembers.status} = 'removed' AND ${courseMembers.removedAt} < ${t - POLICY.STUDENT_NO_REMOVED_RETENTION_DAYS * day}`,
    sql`${courseMembers.courseId} IN (SELECT ${courses.id} FROM ${courses} WHERE ${courses.deletedAt} IS NOT NULL AND ${courses.deletedAt} < ${t - POLICY.STUDENT_NO_DELETED_COURSE_RETENTION_DAYS * day})`,
    sql`${courseMembers.courseId} IN (SELECT ${courses.id} FROM ${courses} WHERE ${courses.archivedAt} IS NOT NULL AND ${courses.archivedAt} < ${t - POLICY.STUDENT_NO_ARCHIVED_COURSE_RETENTION_DAYS * day})`,
  ];
  let n = 0;
  let more = false;
  for (const rule of rules) {
    const due = db
      .select({ r: sql`rowid` })
      .from(courseMembers)
      .where(sql`${courseMembers.studentNo} IS NOT NULL AND ${rule}`)
      .orderBy(sql`rowid`)
      .limit(POLICY.CRON_BATCH_LIMIT);
    const [, res] = await db.batch([
      db
        .update(courses)
        .set({ statsRev: sql`${courses.statsRev} + 1` })
        .where(
          inArray(
            courses.id,
            db
              .select({ c: courseMembers.courseId })
              .from(courseMembers)
              .where(inArray(sql`rowid`, due)),
          ),
        ),
      db
        .update(courseMembers)
        .set({ studentNo: null, studentNoState: null })
        .where(inArray(sql`rowid`, due)),
    ]);
    const changed = res.meta.changes;
    n += changed;
    more ||= changed >= POLICY.CRON_BATCH_LIMIT;
  }
  return { n, more };
}

export async function cleanup(env: Env): Promise<CleanupReport> {
  const cutoff = now() - POLICY.QUEUE_DEDUPE_TTL;
  // Fetch limit + 1 keys to learn whether a backlog remains (承襲 UniBooks), delete at most `limit`.
  const db = createDb(env.UNICOU_DB);
  const results = await db
    .select({ key: queueDedupe.key })
    .from(queueDedupe)
    .where(lt(queueDedupe.createdAt, cutoff))
    .orderBy(asc(queueDedupe.createdAt))
    .limit(POLICY.CRON_BATCH_LIMIT + 1);
  const keys = results.slice(0, POLICY.CRON_BATCH_LIMIT).map((r) => r.key);
  if (keys.length > 0) {
    await db.delete(queueDedupe).where(inList(queueDedupe.key, keys));
  }
  const files = await cleanupFiles(env);
  const coords = await purgeAttendanceCoords(env);
  const t = now();
  // A rotated or revoked row is still needed for replay detection until the token itself expires.
  const refresh = await purgeBefore(db, refreshTokens, lt(refreshTokens.expiresAt, t));
  const ott = await purgeBefore(db, oneTimeTokens, lt(oneTimeTokens.expiresAt, t));
  // School sign-ins in flight live ≤ 10 minutes, used or not (services/accounts/schoolSso.ts).
  const flows = await purgeBefore(db, ssoFlows, lt(ssoFlows.expiresAt, t));
  const handoffs = await purgeBefore(db, ssoHandoffs, lt(ssoHandoffs.expiresAt, t));
  const imports = await purgeBefore(db, rosterImports, lt(rosterImports.expiresAt, t - POLICY.ROSTER_IMPORT_RETENTION));
  const invites = await purgeExpiredInvitations(env);
  const numbers = await purgeStudentNumbers(db, t);
  const audit = await purgeBefore(db, auditEvents, lt(auditEvents.createdAt, t - POLICY.AUDIT_RETENTION_DAYS * 24 * 60 * 60 * 1000));
  return {
    queueDedupe: keys.length,
    exportsExpired: await expireExports(env),
    filesDeleted: files.pending + files.orphaned,
    coordsPurged: coords.sheets,
    refreshTokens: refresh.n,
    oneTimeTokens: ott.n,
    ssoFlows: flows.n + handoffs.n,
    rosterImports: imports.n,
    auditEvents: audit.n,
    invitesExpired: invites.deleted,
    studentNosCleared: numbers.n,
    backlog:
      results.length > POLICY.CRON_BATCH_LIMIT ||
      coords.backlog ||
      refresh.more ||
      ott.more ||
      flows.more ||
      handoffs.more ||
      imports.more ||
      audit.more ||
      invites.backlog ||
      numbers.more,
  };
}
