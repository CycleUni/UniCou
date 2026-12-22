/**
 * Items (and points) per student — the denominator of every per-student statistic (T-EXAM-13, SDD §22.32.2).
 *
 * An exam with draw groups gives each student `items_per_student` = fixed items + Σ pick, the same for everyone (also for a
 * student who never opened it, so an absence still counts every item as unanswered). The SQL expresses that as a share per
 * `activity_items` row: 1 for an ordinary item, min(1, pick / |group|) for an item of a draw group, so a group's items add up
 * to `pick` and an activity's to its items per student. Any other kind has no draw group: share 1 = the plain item count.
 *
 * EVERY statistic, grade component, alert or export that counts items per student MUST use these helpers instead of
 * COUNT(activity_items) / SUM(points) (SDD §22.32.2: items per student as the denominator). policies/exam.ts paperShape() is the same rule in
 * TypeScript (a test keeps the two equal).
 */
import { sql, type SQL } from 'drizzle-orm';
import { activities, activityItems } from '../../db';
import { jsonCol, jsonColumnRows } from '../../lib/sql';

const ALIAS = /^[a-z_][a-z0-9_]*$/;

/**
 * How much one `activity_items` row (under `alias`) counts toward items per student. Only exam items carry a draw group, so
 * the JSON read never runs on another kind's settings_json (a quick question keeps a plain idempotency key there).
 */
export function itemShare(alias: string): SQL<number> {
  if (!ALIAS.test(alias)) throw new Error(`bad alias ${alias}`);
  const i = sql.raw(alias);
  return sql<number>`(CASE WHEN ${i}.draw_group IS NULL THEN 1.0 ELSE LEAST(1.0,
    COALESCE((SELECT CAST(${jsonCol('g', 'pick')} AS DOUBLE PRECISION) FROM ${activities} da, ${jsonColumnRows(sql.raw('da.settings_json'), 'g', 'draw_groups', { key: 'text', pick: 'bigint' })}
              WHERE da.id = ${i}.activity_id AND ${jsonCol('g', 'key')} = ${i}.draw_group), 0)
    / (SELECT COUNT(*) FROM ${activityItems} dgi WHERE dgi.activity_id = ${i}.activity_id AND dgi.draw_group = ${i}.draw_group)) END)`;
}

/** Σ shares as an integer count (a whole activity's shares always add up to a whole number). */
export const shareCount = (shares: SQL): SQL<number> => sql<number>`CAST(ROUND(COALESCE(${shares}, 0)) AS BIGINT)`;

/** Items per student of the activity whose id is `activityId` (a column or bound value). */
export function applicableItems(activityId: SQL | string): SQL<number> {
  return sql<number>`(SELECT ${shareCount(sql`SUM(${itemShare('ai')})`)} FROM ${activityItems} ai WHERE ai.activity_id = ${activityId})`;
}

/** Full marks per student of an exam: Σ fixed points + Σ pick × group points (2 decimals). */
export function pointsPerStudent(activityId: SQL | string): SQL<number> {
  return sql<number>`(SELECT ROUND(COALESCE(SUM(COALESCE(ai.points, 0) * ${itemShare('ai')}), 0)::numeric, 2) FROM ${activityItems} ai WHERE ai.activity_id = ${activityId})`;
}
