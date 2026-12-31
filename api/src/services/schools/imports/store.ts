/** Small pieces the run routes and the steps share (SDD §22.116). */
import { sql, type SQL } from 'drizzle-orm';
import { uuidv7 } from '../../../lib/ids';
import { now } from '../../../lib/time';
import type { RequestMeta } from '../../admin/audit';

/** A run of a school in these states is unfinished; there is one at most (ux_import_runs_open). */
export const OPEN_STATES = sql`('collecting', 'checking', 'ready', 'held', 'applying')`;

/**
 * The audit entry of a run's change, written by the statement that makes it: only if [from] (the CTE of the change) wrote a row.
 * Counts and codes only, never a name or an address.
 */
export function auditFrom(
  from: SQL,
  e: { actorId: string | null; schoolId: string; runId: string; action: string; details: Record<string, unknown> } & RequestMeta,
): SQL {
  return sql`INSERT INTO audit_events (id, actor_id, action, target_type, target_id, details_json, ip, ua, created_at, school_id)
    SELECT ${uuidv7()}, ${e.actorId}, ${e.action}, 'import_run', ${e.runId}, ${JSON.stringify(e.details)}, ${e.ip ?? null},
      ${e.ua?.slice(0, 200) ?? null}, ${now()}, ${e.schoolId}
    FROM ${from}`;
}
