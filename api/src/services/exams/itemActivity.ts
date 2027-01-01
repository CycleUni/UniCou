/**
 * Per-question activity (exam_item_activity): how long each question of an exam was worked on and how often its answer
 * changed. The App sends its running totals in the monitor's `items` event; one row per run, student and device, not
 * counted towards the monitor's per-student cap. Recorded only: never suspicious, never pushed.
 */
import { and, eq, sql } from 'drizzle-orm';
import { examItemActivity, type Database, type Statement } from '../../db';
import { inList } from '../../lib/sql';

export interface ItemActivityInput {
  item_id: string;
  ms: number;
  changes: number;
}

/** A device's totals so far; kept only if higher (time, then changes) than what is stored, as an older report may come late. */
export function storeItemActivity(
  db: Database,
  key: { activityId: string; runNo: number; userId: string; deviceId: string },
  items: readonly ItemActivityInput[],
  receivedAt: number,
): Statement {
  const row = {
    totals: Object.fromEntries(items.map((i): [string, [number, number]] => [i.item_id, [i.ms, i.changes]])),
    totalMs: items.reduce((n, i) => n + i.ms, 0),
    totalChanges: items.reduce((n, i) => n + i.changes, 0),
    receivedAt: new Date(receivedAt),
  };
  const t = examItemActivity;
  return db
    .insert(t)
    .values({ ...key, ...row })
    .onConflictDoUpdate({
      target: [t.activityId, t.runNo, t.userId, t.deviceId],
      set: row,
      setWhere: sql`(excluded.total_ms, excluded.total_changes) > (${t.totalMs}, ${t.totalChanges})`,
    });
}

/** The activity of these students in one run, keyed `<user id>:<item id>`, summed over devices. */
export async function itemActivityOf(
  db: Database,
  activityId: string,
  runNo: number,
  userIds: readonly string[],
): Promise<Map<string, { active_ms: number; changes: number }>> {
  const t = examItemActivity;
  const rows = await db
    .select({ user_id: t.userId, totals: t.totals })
    .from(t)
    .where(and(eq(t.activityId, activityId), eq(t.runNo, runNo), inList(t.userId, userIds)));
  const out = new Map<string, { active_ms: number; changes: number }>();
  for (const r of rows) {
    for (const [itemId, [ms, changes]] of Object.entries(r.totals)) {
      const key = `${r.user_id}:${itemId}`;
      const sum = out.get(key);
      out.set(key, { active_ms: (sum?.active_ms ?? 0) + ms, changes: (sum?.changes ?? 0) + changes });
    }
  }
  return out;
}
