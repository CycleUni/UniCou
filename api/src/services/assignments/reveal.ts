/**
 * Who may see a score (SDD §22.61, feedback-first). Every student-facing read of an assignment grade goes through
 * `scoreVisible`; without a row in `assignment_reveals` it is exactly `scores_released` (§22.26), as before.
 * With one, a student also sees their own score once they have responded to the feedback, or once the response
 * deadline has passed (computed on read, no cron). A response keeps the score visible after the switch is off; the
 * deadline cannot be moved or the switch turned off once it has passed, so a score once shown stays shown. The coursework grade is not touched: it counts an assignment only once the
 * teacher releases it.
 */
import { and, type AnyColumn, eq, notExists, or, sql, type SQL, type SQLWrapper } from 'drizzle-orm';
import type { Database } from '../../db';
import { assignmentSubmissions, files } from '../../db';
import { assignmentRevealReplies, assignmentReveals } from '../../db/reveal';
import { inList } from '../../lib/sql';
import { now } from '../../lib/time';

export interface Gate {
  until: number;
  allow_revision: boolean;
}

export interface Reply {
  opened_at: number;
  responded_at: number | null;
  point: string | null;
  note: string;
  revision_file_id: string | null;
  revision_file_name: string | null;
  result: 'accepted' | 'rejected' | null;
}

export function scoreVisible(released: boolean, gate: Gate | undefined, reply: Reply | undefined, at: number): boolean {
  if (released) return true;
  // A score a student has already been shown is not taken back, even once the teacher switches the feature off.
  if ((reply?.responded_at ?? null) !== null) return true;
  if (gate === undefined) return false;
  return at >= gate.until;
}

/** Assignments: their ids, or a sub-select of them (every assignment of a course), so a read need not wait for the ids. */
export type AssignmentIds = readonly string[] | { of: SQLWrapper };

/** An array, so that Postgres looks the few ids up instead of reading a whole small table. */
export const among = (column: SQLWrapper, ids: AssignmentIds): SQL =>
  'of' in ids ? sql`${column} = ANY(ARRAY(${ids.of}))` : inList(column, ids);

export function gateRows(db: Database, ids: AssignmentIds) {
  return db.select().from(assignmentReveals).where(among(assignmentReveals.assignmentId, ids));
}

export function gateMap(rows: readonly (typeof assignmentReveals.$inferSelect)[]): Map<string, Gate> {
  return new Map(rows.map((r) => [r.assignmentId, { until: r.untilAt, allow_revision: r.allowRevision }]));
}

/** One student's own rows. */
export function replyRows(db: Database, userId: string, ids: AssignmentIds) {
  const r = assignmentRevealReplies;
  return db
    .select({
      assignment_id: r.assignmentId,
      opened_at: r.openedAt,
      responded_at: r.respondedAt,
      point: r.point,
      note: r.note,
      revision_file_id: r.revisionFileId,
      revision_file_name: files.originalName,
      result: r.result,
    })
    .from(r)
    .leftJoin(files, eq(files.id, r.revisionFileId))
    .where(and(eq(r.userId, userId), among(r.assignmentId, ids)));
}

function replyMap(rows: readonly ({ assignment_id: string } & Reply)[]): Map<string, Reply> {
  return new Map(rows.map(({ assignment_id, ...x }) => [assignment_id, x]));
}

/**
 * One student's feedback-first state, as their assignment list and data download read it, from the `gateRows` and `replyRows` of the
 * same assignments. Their replies count for the switched-on ones and for `withReplies` (where a reply still matters with the switch off:
 * an unreleased score it revealed, or the reply itself in the download); elsewhere a reply changes nothing.
 */
export function myReveals(
  gateRowsRead: Parameters<typeof gateMap>[0],
  replyRowsRead: Parameters<typeof replyMap>[0],
  withReplies: readonly string[] = [],
) {
  const wanted = new Set(withReplies);
  const gates = gateMap(gateRowsRead);
  const replies = replyMap(replyRowsRead.filter((r) => wanted.has(r.assignment_id) || gates.has(r.assignment_id)));
  const at = now();
  return {
    gates,
    replies,
    visible: (id: string, released: boolean) => scoreVisible(released, gates.get(id), replies.get(id), at),
  };
}

/**
 * SQL condition: nothing the student handed in for another assignment (a submission, or a response's originals and revision) is this file.
 * One file belongs to one assignment: replacing it there, or its expiry, would otherwise take it from the other one too.
 */
export function notInOtherAssignment(assignmentId: string, userId: string, fileId: SQLWrapper): SQL {
  return sql`(NOT EXISTS (SELECT 1 FROM ${assignmentSubmissions} os WHERE os.user_id = ${userId} AND os.assignment_id <> ${assignmentId}
      AND (os.file_id = ${fileId} OR position(${fileId} IN os.file_ids_json) > 0))
    AND NOT EXISTS (SELECT 1 FROM ${assignmentRevealReplies} rr WHERE rr.user_id = ${userId} AND rr.assignment_id <> ${assignmentId}
      AND (rr.original_file_id = ${fileId} OR rr.revision_file_id = ${fileId} OR position(${fileId} IN rr.original_file_ids_json) > 0)))`;
}

/** SQL condition: no response record of the student points at this file (a column), so a resubmission may orphan it (the original version is kept). */
export function notKeptByReply(db: Database, userId: string, fileId: AnyColumn) {
  const r = assignmentRevealReplies;
  return notExists(
    db
      .select({ id: r.assignmentId })
      .from(r)
      .where(
        and(
          eq(r.userId, userId),
          or(eq(r.originalFileId, fileId), eq(r.revisionFileId, fileId), sql`position(${fileId} IN ${r.originalFileIdsJson}) > 0`),
        ),
      ),
  );
}
