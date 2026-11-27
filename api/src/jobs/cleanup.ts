/** Hourly cleanup (cron `17 * * * *`, SDD §4.2): expired tokens, previews, exports, files, GPS coordinates, old audit. */
import type { Env } from '../env';
import { POLICY } from '../lib/policy';
import { now } from '../lib/time';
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
  /** Expired activation / verify-email / reset tokens. */
  oneTimeTokens: number;
  /** Roster-import previews past expiry + ROSTER_IMPORT_RETENTION (student numbers and names). */
  rosterImports: number;
  /** Audit events older than AUDIT_RETENTION_DAYS. */
  auditEvents: number;
  /** True when the batch limit was hit and rows remain for the next run. */
  backlog: boolean;
}

/**
 * Delete at most CRON_BATCH_LIMIT rows of [table] matching [where] (bound to [cutoff]); the rest wait for the
 * next hourly run. Returns the count and whether the limit was hit.
 */
async function purgeBefore(env: Env, table: string, where: string, cutoff: number): Promise<{ n: number; more: boolean }> {
  const res = await env.DB.prepare(`DELETE FROM ${table} WHERE rowid IN (SELECT rowid FROM ${table} WHERE ${where} LIMIT ?2)`)
    .bind(cutoff, POLICY.CRON_BATCH_LIMIT)
    .run();
  const n = res.meta.changes;
  return { n, more: n >= POLICY.CRON_BATCH_LIMIT };
}

export async function cleanup(env: Env): Promise<CleanupReport> {
  const cutoff = now() - POLICY.QUEUE_DEDUPE_TTL;
  // Fetch limit + 1 keys to learn whether a backlog remains (承襲 UniBooks), delete at most `limit`.
  const { results } = await env.DB.prepare(`SELECT key FROM queue_dedupe WHERE created_at < ? ORDER BY created_at LIMIT ?`)
    .bind(cutoff, POLICY.CRON_BATCH_LIMIT + 1)
    .all<{ key: string }>();
  const keys = results.slice(0, POLICY.CRON_BATCH_LIMIT).map((r) => r.key);
  if (keys.length > 0) {
    await env.DB.prepare(`DELETE FROM queue_dedupe WHERE key IN (SELECT value FROM json_each(?))`).bind(JSON.stringify(keys)).run();
  }
  const files = await cleanupFiles(env);
  const coords = await purgeAttendanceCoords(env);
  const t = now();
  // A rotated or revoked row is still needed for replay detection until the token itself expires.
  const refresh = await purgeBefore(env, 'refresh_tokens', 'expires_at < ?1', t);
  const ott = await purgeBefore(env, 'one_time_tokens', 'expires_at < ?1', t);
  const imports = await purgeBefore(env, 'roster_imports', 'expires_at < ?1', t - POLICY.ROSTER_IMPORT_RETENTION);
  const audit = await purgeBefore(env, 'audit_events', 'created_at < ?1', t - POLICY.AUDIT_RETENTION_DAYS * 24 * 60 * 60 * 1000);
  return {
    queueDedupe: keys.length,
    exportsExpired: await expireExports(env),
    filesDeleted: files.pending + files.orphaned,
    coordsPurged: coords.sheets,
    refreshTokens: refresh.n,
    oneTimeTokens: ott.n,
    rosterImports: imports.n,
    auditEvents: audit.n,
    backlog: results.length > POLICY.CRON_BATCH_LIMIT || coords.backlog || refresh.more || ott.more || imports.more || audit.more,
  };
}
