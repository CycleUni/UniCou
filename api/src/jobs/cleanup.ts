/**
 * Hourly cleanup (cron `17 * * * *`, SDD §4.2): expired tokens, previews, exports, files, GPS coordinates, old audit,
 * question import Idempotency-Keys, closed teacher applications past retention, and expired invitations (pending accounts never claimed by a Google / Apple sign-in, accounts/invitations.ts).
 */
import { and, asc, inArray, lt, ne, sql, type SQL } from 'drizzle-orm';
import type { SQLiteTable } from 'drizzle-orm/sqlite-core';
import {
  auditEvents,
  createDb,
  oneTimeTokens,
  queueDedupe,
  questionImportKeys,
  refreshTokens,
  rosterImports,
  ssoFlows,
  ssoHandoffs,
  teacherApplications,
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
  /** Question import Idempotency-Keys past IDEMPOTENCY_TTL (SDD §22.27). */
  questionImportKeys: number;
  /** Closed teacher applications past TEACHER_APPLICATION_RETENTION (SDD §22.33; pending ones are kept). */
  teacherApplications: number;
  /** Expired invitations deleted (never-activated accounts past invite_expires_at, with their enrolments). */
  invitesExpired: number;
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
  const importKeys = await purgeBefore(db, questionImportKeys, lt(questionImportKeys.createdAt, t - POLICY.IDEMPOTENCY_TTL));
  // Closed (anything but pending) for TEACHER_APPLICATION_RETENTION: the row goes, the audit event of the decision stays.
  // `reviewed_at` is the closing time of every closed row; `updated_at` only covers a row that somehow lacks it.
  const teacherApps = await purgeBefore(
    db,
    teacherApplications,
    and(
      ne(teacherApplications.status, 'pending'),
      lt(sql`coalesce(${teacherApplications.reviewedAt}, ${teacherApplications.updatedAt})`, t - POLICY.TEACHER_APPLICATION_RETENTION),
    ),
  );
  const invites = await purgeExpiredInvitations(env);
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
    questionImportKeys: importKeys.n,
    teacherApplications: teacherApps.n,
    invitesExpired: invites.deleted,
    backlog:
      results.length > POLICY.CRON_BATCH_LIMIT ||
      coords.backlog ||
      refresh.more ||
      ott.more ||
      flows.more ||
      handoffs.more ||
      imports.more ||
      audit.more ||
      importKeys.more ||
      teacherApps.more ||
      invites.backlog,
  };
}
