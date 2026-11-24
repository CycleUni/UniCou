/** Hourly cleanup (cron `17 * * * *`, SDD §4.2). More tables join as their features land. */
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
  /** True when the batch limit was hit and rows remain for the next run. */
  backlog: boolean;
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
  return {
    queueDedupe: keys.length,
    exportsExpired: await expireExports(env),
    filesDeleted: files.pending + files.orphaned,
    coordsPurged: coords.sheets,
    backlog: results.length > POLICY.CRON_BATCH_LIMIT || coords.backlog,
  };
}
