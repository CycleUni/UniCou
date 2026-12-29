/**
 * Pure read path for AI changes (docs/11-mcp-server.md §8), kept apart from changes.ts so the
 * route module can batch it with the sign-in check without pulling in the gateway cycle.
 */
import { and, desc, eq, gt, isNull, or, sql } from 'drizzle-orm';
import { createDb, type Database, users } from '../db';
import { aiChangeDismissals as dismissals, aiChanges } from '../db/aiChanges';
import { read, type Read, runRead } from '../db/read';
import type { Env } from '../env';
import { POLICY } from '../lib/policy';
import { now } from '../lib/time';
import { accessStmt, isStaffOf, visibleAccess } from '../services/courses/membership';
import type { McpTarget, Row } from './rules/types';

export const isRow = (v: unknown): v is Row => typeof v === 'object' && v !== null && !Array.isArray(v);

/** The same value whatever order its keys are in: a `jsonb` column does not keep it. */
export function same(a: unknown, b: unknown): boolean {
  const x = a ?? null;
  const y = b ?? null;
  if (x === y) return true;
  if (typeof x !== 'object' || typeof y !== 'object' || x === null || y === null) return false;
  if (Array.isArray(x)) {
    if (!Array.isArray(y) || x.length !== y.length) return false;
    for (let i = 0; i < x.length; i++) if (!same(x[i], y[i])) return false;
    return true;
  }
  if (Array.isArray(y)) return false;
  const ox = x as Record<string, unknown>;
  const oy = y as Record<string, unknown>;
  let countX = 0;
  for (const k of Object.keys(ox)) {
    if (ox[k] === undefined) continue;
    countX++;
    if (!Object.prototype.hasOwnProperty.call(oy, k) || oy[k] === undefined || !same(ox[k], oy[k])) return false;
  }
  let countY = 0;
  for (const k of Object.keys(oy)) if (oy[k] !== undefined) countY++;
  return countX === countY;
}

export const fresh = () => gt(aiChanges.createdAt, new Date(now() - POLICY.AI_CHANGE_RETENTION));

export interface AiChangeJson {
  id: string;
  target: McpTarget;
  target_id: string | null;
  /** What target_id is a row of: the attendance sheet or the assignment, when target_id is a student's. */
  parent_id: string | null;
  action: 'create' | 'edit' | 'delete';
  title: string;
  by: { id: string; display_name: string };
  /** Only what differs. `before` is absent when it is not known. */
  fields: { field: string; before?: unknown; after?: unknown }[];
  can_undo: boolean;
  undone_at: number | null;
  created_at: number;
  /** The person asking has closed the notice this is in. */
  dismissed: boolean;
}

function differing(before: Row | null, after: Row | null): AiChangeJson['fields'] {
  return [...new Set([...Object.keys(before ?? {}), ...Object.keys(after ?? {})])]
    .filter((f) => !same(before?.[f], after?.[f]))
    .map((field) => ({ field, ...(before === null ? {} : { before: before[field] }), ...(after === null ? {} : { after: after[field] }) }));
}

function changesQuery(db: Database, userId: string, courseId: string | null, staffOnlyFilter: boolean | 'check') {
  return db
    .select({
      id: aiChanges.id,
      actorId: aiChanges.actorId,
      target: aiChanges.target,
      targetId: aiChanges.targetId,
      parentId: aiChanges.parentId,
      action: aiChanges.action,
      title: aiChanges.title,
      before: aiChanges.before,
      after: aiChanges.after,
      hasUndo: sql<number>`CASE WHEN ${aiChanges.undo} IS NOT NULL THEN 1 ELSE 0 END`,
      undoneAt: aiChanges.undoneAt,
      createdAt: aiChanges.createdAt,
      name: users.displayName,
      until: dismissals.dismissedUntil,
    })
    .from(aiChanges)
    .innerJoin(users, eq(users.id, aiChanges.actorId))
    .leftJoin(
      dismissals,
      and(eq(dismissals.userId, userId), eq(dismissals.courseId, courseId ?? ''), eq(dismissals.target, aiChanges.target)),
    )
    .where(
      and(
        courseId === null ? isNull(aiChanges.courseId) : eq(aiChanges.courseId, courseId),
        staffOnlyFilter === 'check' && courseId !== null
          ? or(eq(aiChanges.actorId, userId), isStaffOf(courseId, userId))
          : staffOnlyFilter === true
            ? undefined
            : eq(aiChanges.actorId, userId),
        fresh(),
      ),
    )
    .orderBy(desc(aiChanges.createdAt), desc(aiChanges.id))
    .limit(POLICY.AI_CHANGE_LIST_MAX);
}

type ChangeRow = Awaited<ReturnType<typeof changesQuery>>[number];

function mapRows(rows: readonly ChangeRow[]): { results: AiChangeJson[] } {
  return {
    results: rows.map((r) => ({
      id: r.id,
      target: r.target,
      target_id: r.targetId,
      parent_id: r.parentId,
      action: r.action,
      title: r.title,
      by: { id: r.actorId, display_name: r.name },
      fields: differing(r.before, r.after),
      can_undo: r.hasUndo === 1 && r.undoneAt === null,
      undone_at: r.undoneAt?.getTime() ?? null,
      created_at: r.createdAt.getTime(),
      dismissed: r.until !== null && r.createdAt <= r.until,
    })),
  };
}

/** Merged read for `GET /ai-changes`; returns null when a requested course is missing or hidden from the caller. */
export function aiChangesRead(db: Database, userId: string, courseId: string | undefined): Read<{ results: AiChangeJson[] } | null> {
  if (courseId === undefined) return read([changesQuery(db, userId, null, false)], ([rows]) => mapRows(rows));
  return read([accessStmt(db, 'courses', courseId, userId), changesQuery(db, userId, courseId, 'check')], ([[accessRow], rows]) =>
    visibleAccess(accessRow, userId) === null ? null : mapRows(rows),
  );
}

/** GET /ai-changes: of a course (its staff see everybody's, a student their own), or the person's own things. */
export async function listAiChanges(
  env: Env,
  userId: string,
  course: { id: string; staff: boolean } | null,
): Promise<{ results: AiChangeJson[] }> {
  const db = createDb(env.UNICOU_DB);
  return runRead(
    db,
    read([changesQuery(db, userId, course?.id ?? null, course?.staff === true)], ([rows]) => mapRows(rows)),
  );
}
