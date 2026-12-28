/**
 * Assignments (T-HW-01, S-HW-01; SDD §11.3, D-15). A published assignment is effectively `closed` once
 * due_at passes (no cron needed); uploads after that are 403 hw.errPastDue. Resubmitting replaces the
 * previous file (version + 1); the replaced file becomes `orphaned` and the cleanup cron deletes it.
 *
 * Grading (T-HW-03, S-HW-02; SDD §22.26): an assignment may carry full marks (`max_score`, optional). Staff give
 * each submission a score (0..max_score, 2 decimals; only when max_score is set) and/or written feedback, and may
 * change it at any time; a resubmission keeps the grade. Students see their own score and feedback only once staff
 * release the assignment's scores (`scores_released`, like an exam's `revealed`).
 */
import { and, desc, eq, exists, gt, inArray, isNotNull, isNull, ne, notExists, or, sql, type SQLWrapper } from 'drizzle-orm';
import { assignments, assignmentSubmissions, attachments, courseMembers, createDb, type Database, files, users, firstRow } from '../../db';
import { assignmentReveals } from '../../db/reveal';
import { read, readTogether } from '../../db/read';
import type { Env } from '../../env';
import { type Cursor, type Page, toPage } from '../../lib/cursor';
import { capped } from '../../lib/caps';
import { AppError } from '../../lib/errors';
import { uuidv7 } from '../../lib/ids';
import { inList, jsonIndex, jsonRows, jsonValue, notInList, outer } from '../../lib/sql';
import { now } from '../../lib/time';
import { validationError } from '../../middleware/validate';
import { auditInsert, type RequestMeta } from '../admin/audit';
import { isStaffOf, restorable } from '../courses/membership';
import { auditWhen, oneWrite, oneWriteRow, wrote } from '../courses/oneWrite';
import { retentionJson, retentionMap, retentionRows } from './fileRetention';
import { countedStudents } from '../roster/counted';
import { among, type AssignmentIds, gateMap, gateRows, myReveals, notInOtherAssignment, notKeptByReply, replyRows } from './reveal';
import { changedTargets, homeSpec, notifyContent, notifyCourseChanged, sized } from '../live/liveClient';
import type { ContentTarget } from '../../durable-objects/live/protocol';
import { notifyCourseStudents } from '../notify/inbox';

export interface AssignmentRow {
  id: string;
  course_id: string;
  title: string;
  body: string;
  due_at: number | null;
  status: 'draft' | 'published' | 'closed';
  rev: number;
  max_score: number | null;
  scores_released: boolean;
  created_by: string;
  created_at: number;
  updated_at: number;
}

/** `SELECT *` as AssignmentRow (snake_case keys). */
const assignmentCols = {
  id: assignments.id,
  course_id: assignments.courseId,
  title: assignments.title,
  body: assignments.body,
  due_at: assignments.dueAt,
  status: assignments.status,
  rev: assignments.rev,
  max_score: assignments.maxScore,
  scores_released: assignments.scoresReleased,
  created_by: assignments.createdBy,
  created_at: assignments.createdAt,
  updated_at: assignments.updatedAt,
};

/** The same as RETURNING of a write, and the row it gives back through JSON (flags come as 0 / 1). */
const returned = sql`id, course_id, title, body, due_at, status, rev, max_score, scores_released, created_by, created_at, updated_at`;
type ReturnedRow = Omit<AssignmentRow, 'scores_released'> & { scores_released: number };
const fromReturned = (row: ReturnedRow): AssignmentRow => ({ ...row, scores_released: row.scores_released !== 0 });

export function effectiveStatus(a: Pick<AssignmentRow, 'status' | 'due_at'>, at: number): AssignmentRow['status'] {
  return a.status === 'published' && a.due_at !== null && a.due_at <= at ? 'closed' : a.status;
}

/** Student to-do list across courses, for db.batch (same filter, order and limit). */
export function studentTodo(db: Database, courseIds: readonly string[], userId: string, at: number, limit: number) {
  const a = assignments;
  const s = assignmentSubmissions;
  return db
    .select({ id: a.id, course_id: a.courseId, title: a.title, due_at: a.dueAt })
    .from(a)
    .where(
      and(
        inList(a.courseId, courseIds),
        isNull(a.deletedAt),
        eq(a.status, 'published'),
        or(isNull(a.dueAt), gt(a.dueAt, at)),
        notExists(
          db
            .select({ one: sql`1` })
            .from(s)
            .where(and(eq(s.assignmentId, a.id), eq(s.userId, userId))),
        ),
      ),
    )
    .orderBy(sql`COALESCE(${a.dueAt}, 9e15)`, a.createdAt, a.id)
    .limit(limit);
}

/** Staff review list across courses, for db.batch (same filter, counts, order and limit). */
export function staffTodo(db: Database, courseIds: readonly string[], since: number, limit: number) {
  const a = assignments;
  const s = assignmentSubmissions;
  const cm = courseMembers;
  // Counted students only: an auditing student's hand-in is in the grading list but not in these numbers (SDD §22.43).
  const activeStudent = countedStudents(outer(a.courseId));
  const submitted = db
    .select({ n: sql<number>`COUNT(*)` })
    .from(s)
    .innerJoin(cm, and(activeStudent, eq(cm.userId, s.userId)))
    .where(eq(s.assignmentId, outer(a.id)));
  const roster = db
    .select({ n: sql<number>`COUNT(*)` })
    .from(cm)
    .where(activeStudent);
  return db
    .select({
      id: a.id,
      course_id: a.courseId,
      title: a.title,
      due_at: a.dueAt,
      submitted_count: sql<number>`${submitted}`.as('submitted_count'),
      roster_count: sql<number>`${roster}`.as('roster_count'),
    })
    .from(a)
    .where(
      and(
        inList(a.courseId, courseIds),
        isNull(a.deletedAt),
        ne(a.status, 'draft'),
        or(isNull(a.dueAt), gt(a.dueAt, since)),
        exists(
          db
            .select({ one: sql`1` })
            .from(s)
            .where(eq(s.assignmentId, a.id)),
        ),
      ),
    )
    .orderBy(sql`COALESCE(${a.dueAt}, 9e15)`, desc(a.createdAt), a.id)
    .limit(limit);
}

interface BriefFile {
  file_id: string;
  name: string | null;
  content_type: string;
}

function attachmentRows(db: Database, ids: AssignmentIds) {
  return db
    .select({ owner_id: attachments.ownerId, file_id: files.id, name: files.originalName, content_type: files.contentType })
    .from(attachments)
    .innerJoin(files, eq(files.id, attachments.fileId))
    .where(and(eq(attachments.ownerType, 'assignment'), among(attachments.ownerId, ids)))
    .orderBy(attachments.sort);
}

function attachmentMap(rows: Awaited<ReturnType<typeof attachmentRows>>) {
  const out = new Map<string, BriefFile[]>();
  for (const r of rows)
    out.set(r.owner_id, [...(out.get(r.owner_id) ?? []), { file_id: r.file_id, name: r.name, content_type: r.content_type }]);
  return out;
}

function toJson(a: AssignmentRow, at: number, attachments: BriefFile[], staff: boolean) {
  return {
    id: a.id,
    course_id: a.course_id,
    title: a.title,
    body: a.body,
    due_at: a.due_at,
    status: effectiveStatus(a, at),
    max_score: a.max_score,
    scores_released: a.scores_released,
    attachments,
    created_at: a.created_at,
    // Students get the revision too (not the stored status): a pushed row is only applied when it is newer than theirs.
    rev: a.rev,
    updated_at: a.updated_at,
    ...(staff ? { stored_status: a.status } : {}),
  };
}

/**
 * The files of a new brief, in its order: committed `assignment_brief` files of the same course. Undefined: the request does not touch
 * the attachments.
 */
async function filesToAttach(db: Database, courseId: string, fileIds: string[] | undefined): Promise<BriefFile[] | undefined> {
  if (fileIds === undefined) return undefined;
  const unique = [...new Set(fileIds)];
  if (unique.length === 0) return [];
  const rows = await db
    .select({ file_id: files.id, name: files.originalName, content_type: files.contentType })
    .from(files)
    .where(
      and(inList(files.id, unique), eq(files.courseId, courseId), eq(files.purpose, 'assignment_brief'), eq(files.status, 'committed')),
    );
  const byId = new Map(rows.map((r) => [r.file_id, r]));
  const found = unique.flatMap((x) => byId.get(x) ?? []);
  if (found.length !== unique.length) throw new AppError('hw.errFileInvalid');
  return found;
}

/**
 * Writes making `list` the attachments of the assignment, for `oneWrite` after the assignment's own write; they apply only when that one
 * hit. Rows that stay are updated, never deleted and inserted again: the parts of one statement run in no fixed order.
 */
function attachmentWrites(db: Database, id: string, list: BriefFile[] | undefined): SQLWrapper[] {
  if (list === undefined) return [];
  const keep = list.map((f) => f.file_id);
  return [
    db
      .delete(attachments)
      .where(and(eq(attachments.ownerType, 'assignment'), eq(attachments.ownerId, id), notInList(attachments.fileId, keep), wrote(0))),
    ...(keep.length > 0
      ? [
          // insert().select(sql) lists every column in table order: owner_type, owner_id, file_id, sort.
          db
            .insert(attachments)
            .select(
              sql`SELECT 'assignment', ${id}, ${jsonValue()}, CAST(${jsonIndex()} AS BIGINT) FROM ${jsonRows(JSON.stringify(keep))} WHERE ${wrote(0)}`,
            )
            .onConflictDoUpdate({
              target: [attachments.ownerType, attachments.ownerId, attachments.fileId],
              set: { sort: sql`excluded.sort` },
            }),
        ]
      : []),
  ];
}

// ── staff ───────────────────────────────────────────────
export async function createAssignment(
  env: Env,
  courseId: string,
  actorId: string,
  input: {
    title: string;
    body: string;
    due_at?: number | null | undefined;
    status: 'draft' | 'published';
    attachment_ids?: string[] | undefined;
    max_score?: number | null | undefined;
  },
  meta: RequestMeta,
) {
  const id = uuidv7();
  const t = now();
  const db = createDb(env.UNICOU_DB);
  const atts = (await filesToAttach(db, courseId, input.attachment_ids)) ?? [];
  const row = await oneWriteRow<ReturnedRow>(
    db,
    [
      db.insert(assignments).values({
        id,
        courseId,
        title: input.title,
        body: input.body,
        dueAt: input.due_at ?? null,
        status: input.status,
        maxScore: input.max_score ?? null,
        createdBy: actorId,
        createdAt: capped('assignments', t, courseId),
        updatedAt: t,
      }),
      ...attachmentWrites(db, id, atts.length > 0 ? atts : undefined),
      auditInsert(db, { actorId, courseId, action: 'assignment.create', targetType: 'assignment', targetId: id, ...meta }),
    ],
    returned,
  );
  if (row === undefined) throw new AppError('common.errInternal');
  const a = fromReturned(row);
  await notifyAssignment(env, null, a, atts, actorId);
  return toJson(a, t, atts, true);
}

/**
 * The course's open sockets hear that an assignment was created, edited, published, re-timed, unpublished or deleted (docs/02-SDD.md
 * 9.4.3), in ONE Durable Object call after the write committed. `before` is null for a create, `after` null for a delete.
 *  - Staff hear everything (a draft too) with the staff row. Students hear only what they can see: a draft says nothing, a
 *    publish is `create`, an unpublish is `delete`.
 *  - The row is the REST list's, minus what differs per viewer (my_submission, feedback_first, files_expire*): the App keeps its
 *    own. Over LIVE_CONTENT_MAX_BYTES it is a hint (title and due date only).
 *  - A change that alters what a student's own row shows (full marks, release of scores) cannot be pushed as content: students
 *    also get a `course.changed` hint and read their list once.
 * Students outside the course socket get the Home hint for a publish or a new due date, as before.
 */
async function notifyAssignment(
  env: Env,
  before: AssignmentRow | null,
  after: AssignmentRow | null,
  atts: BriefFile[],
  actorId?: string,
): Promise<void> {
  const a = after ?? before;
  if (a === null) return;
  const t = now();
  const wasShown = before !== null && before.status !== 'draft';
  const isShown = after !== null && after.status !== 'draft';
  const op = after === null ? 'delete' : before === null ? 'create' : a.due_at !== before.due_at ? 'due' : 'update';
  const base = {
    course_id: a.course_id,
    id: a.id,
    op,
    rev: after === null ? a.rev + 1 : a.rev,
    updated_at: t,
    title: a.title,
    due_at: a.due_at,
    ...(actorId === undefined ? {} : { author_id: actorId }),
  };
  const targets: ContentTarget[] = [{ to: 'staff', data: after === null ? base : sized(base, { item: toJson(after, t, atts, true) }) }];
  let home: ReturnType<typeof homeSpec>[] = [];
  if (isShown || wasShown) {
    // What a student's list does with it: appears (publish), changes, or goes (unpublish, delete).
    const sop = !wasShown ? 'create' : !isShown ? 'delete' : op === 'create' ? 'update' : op;
    const sbase = { ...base, op: sop };
    targets.push({ to: 'students', data: after === null || !isShown ? sbase : sized(sbase, { item: toJson(after, t, atts, false) }) });
    if (isShown && (sop === 'create' || sop === 'due'))
      home = [homeSpec({ kind: 'assignment', to: 'students', op: sop, id: a.id, title: a.title, dueAt: a.due_at })];
  }
  if (isShown && before !== null && (before.max_score !== after.max_score || before.scores_released !== after.scores_released))
    targets.push(...changedTargets(a.course_id, { scope: 'assignments', audience: 'students', id: a.id, rev: a.rev }));
  await notifyContent(env, a.course_id, 'assignment.changed', targets, home);
  // Notification center (inbox; the 24 h due reminder is the push): publish, a moved deadline, released scores.
  if (after !== null && isShown && !wasShown)
    await notifyCourseStudents(env, a.course_id, {
      kind: 'assignment_published',
      refId: a.id,
      text: { template: 'assignment_published', name: a.title },
      dedupeKey: `assignment_published:${a.id}:${a.rev}`,
      actorId,
    });
  else if (after !== null && isShown && wasShown && before.due_at !== after.due_at)
    await notifyCourseStudents(env, a.course_id, {
      kind: 'assignment_due_changed',
      refId: a.id,
      text: { template: 'assignment_due_changed', name: a.title },
      dedupeKey: `assignment_due_changed:${a.id}:${after.due_at ?? 'none'}`,
      actorId,
    });
  if (after !== null && before !== null && !before.scores_released && after.scores_released)
    await notifyCourseStudents(env, a.course_id, {
      kind: 'grade_published',
      refId: a.id,
      text: { template: 'grade_published', name: a.title },
      // The kind's own link is an exam's.
      link: `/courses/${a.course_id}/assignments/${a.id}`,
      dedupeKey: `grade_published:assignment:${a.id}:${a.rev}`,
      actorId,
    });
}

/** What an edit starts from: the row, its attachments and the highest score given. Rides the sign-in check (PATCH). */
export function editRead(db: Database, id: string) {
  const row = db
    .select({
      ...assignmentCols,
      top: sql<number | null>`(SELECT MAX(s.score) FROM assignment_submissions s WHERE s.assignment_id = ${id})`,
    })
    .from(assignments)
    .where(and(eq(assignments.id, id), isNull(assignments.deletedAt)))
    .limit(1);
  return read([row, attachmentRows(db, [id])], ([[a], atts]) => (a === undefined ? null : { a, atts: attachmentMap(atts).get(id) ?? [] }));
}

export async function updateAssignment(
  env: Env,
  id: string,
  found: ReturnType<ReturnType<typeof editRead>['of']>,
  input: {
    rev: number;
    title?: string | undefined;
    body?: string | undefined;
    due_at?: number | null | undefined;
    status?: 'draft' | 'published' | 'closed' | undefined;
    attachment_ids?: string[] | undefined;
    max_score?: number | null | undefined;
    scores_released?: boolean | undefined;
  },
) {
  if (found === null) throw new AppError('common.errNotFound');
  const { a } = found;
  const t = now();
  const db = createDb(env.UNICOU_DB);
  // Lowering full marks below a score already given would leave that score out of range.
  if (typeof input.max_score === 'number' && a.top !== null && a.top > input.max_score)
    throw validationError({ max_score: 'hw.validation.maxBelowScores' });
  const attached = await filesToAttach(db, a.course_id, input.attachment_ids);
  if (a.rev !== input.rev) throw new AppError('common.errConflict', { extra: { current_rev: a.rev } });
  // Undefined fields are left out of SET (= keep); due_at: null clears it.
  const update = db
    .update(assignments)
    .set({
      title: input.title,
      body: input.body,
      dueAt: input.due_at,
      status: input.status,
      maxScore: input.max_score,
      scoresReleased: input.scores_released,
      rev: sql`${assignments.rev} + 1`,
      updatedAt: t,
    })
    .where(and(eq(assignments.id, id), eq(assignments.rev, input.rev), isNull(assignments.deletedAt)));
  const row = await oneWriteRow<ReturnedRow>(db, [update, ...attachmentWrites(db, id, attached)], returned);
  if (row === undefined) {
    // Edited or deleted since the sign-in check read it.
    const current = await db
      .select({ rev: assignments.rev })
      .from(assignments)
      .where(and(eq(assignments.id, id), isNull(assignments.deletedAt)))
      .limit(1)
      .then(firstRow);
    if (current === undefined) throw new AppError('common.errNotFound');
    throw new AppError('common.errConflict', { extra: { current_rev: current.rev } });
  }
  const fresh = fromReturned(row);
  const atts = attached ?? found.atts;
  await notifyAssignment(env, a, fresh, atts);
  return toJson(fresh, t, atts, true);
}

export async function deleteAssignment(env: Env, id: string, courseId: string, actorId: string, meta: RequestMeta): Promise<void> {
  const row = await oneWriteRow<ReturnedRow>(
    createDb(env.UNICOU_DB),
    [
      createDb(env.UNICOU_DB)
        .update(assignments)
        .set({ deletedAt: now(), updatedAt: now() })
        .where(and(eq(assignments.id, id), isNull(assignments.deletedAt))),
      auditWhen({ actorId, courseId, action: 'assignment.delete', targetType: 'assignment', targetId: id, ...meta }, wrote(0)),
    ],
    returned,
  );
  // Somebody else deleted it a moment ago, and told the course.
  if (row === undefined) return;
  await notifyAssignment(env, fromReturned(row), null, []);
}

/** What a deleted assignment was called; ask only after the role check through courseOfDeleted. */
export async function deletedAssignment(env: Env, id: string): Promise<{ title: string }> {
  const [row] = await createDb(env.UNICOU_DB)
    .select({ title: assignments.title })
    .from(assignments)
    .where(and(eq(assignments.id, id), restorable(assignments.deletedAt)))
    .limit(1);
  if (row === undefined) throw new AppError('common.errNotFound');
  return row;
}

/** Puts a deleted assignment back as it was, with what was handed in. Open apps read it again; no notification goes out. */
export async function restoreAssignment(env: Env, id: string, courseId: string, actorId: string, meta: RequestMeta) {
  const db = createDb(env.UNICOU_DB);
  const row = await oneWriteRow<ReturnedRow>(
    db,
    [
      db
        .update(assignments)
        // The deletion was announced with the next `rev`, so this is the one after it.
        .set({ deletedAt: null, rev: sql`${assignments.rev} + 2`, updatedAt: capped('assignments', now(), courseId) })
        .where(and(eq(assignments.id, id), isNotNull(assignments.deletedAt))),
      auditWhen({ actorId, courseId, action: 'assignment.restore', targetType: 'assignment', targetId: id, ...meta }, wrote(0)),
    ],
    returned,
  );
  if (row === undefined) throw new AppError('common.errNotFound');
  const a = fromReturned(row);
  await notifyCourseChanged(env, courseId, { scope: 'assignments', audience: a.status === 'draft' ? 'staff' : 'both', id });
  return toJson(a, now(), attachmentMap(await attachmentRows(db, [id])).get(id) ?? [], true);
}

/** A page of the course's active students with what each handed in; rides the sign-in check, the role is checked before its use. */
export function submissionsRead(db: Database, id: string, q: { cursor?: Cursor | undefined; limit: number }) {
  const cm = courseMembers;
  const s = assignmentSubmissions;
  const key = sql`COALESCE(${cm.seatNo}, 1000000000)`;
  const page = db
    .select({
      id: sql<string>`${cm.userId}`.as('id'),
      user_id: cm.userId,
      display_name: users.displayName,
      student_no: cm.studentNo,
      seat_no: cm.seatNo,
      auditing: cm.auditing,
      file_id: s.fileId,
      file_ids_json: s.fileIdsJson,
      links_json: s.linksJson,
      submitted_at: s.submittedAt,
      version: s.version,
      file_name: files.originalName,
      size_bytes: files.sizeBytes,
      score: s.score,
      feedback: s.feedback,
      graded_at: s.gradedAt,
      // Every file of the submission; an array, so that Postgres looks the few ids up instead of reading all files.
      files_json: sql<string | null>`(SELECT json_agg(json_build_array(f.id, f.original_name, f.size_bytes))::text FROM files f
        WHERE f.status = 'committed' AND f.id = ANY(ARRAY(SELECT jsonb_array_elements_text(${s.fileIdsJson}::jsonb)) || ${s.fileId}))`,
    })
    .from(assignments)
    .innerJoin(cm, eq(cm.courseId, assignments.courseId))
    .innerJoin(users, eq(users.id, cm.userId))
    .leftJoin(s, and(eq(s.assignmentId, id), eq(s.userId, cm.userId)))
    .leftJoin(files, eq(files.id, s.fileId))
    .where(
      and(
        eq(assignments.id, id),
        isNull(assignments.deletedAt),
        eq(cm.courseRole, 'student'),
        eq(cm.status, 'active'),
        q.cursor ? or(sql`${key} > ${q.cursor.k}`, and(sql`${key} = ${q.cursor.k}`, gt(cm.userId, q.cursor.id))) : undefined,
      ),
    )
    .orderBy(key, cm.userId)
    .limit(q.limit + 1);
  return read([page], ([rows]) => rows);
}

export function submissionsPage(results: ReturnType<ReturnType<typeof submissionsRead>['of']>, limit: number) {
  return toPage(
    results,
    limit,
    (r) => r.seat_no ?? 1_000_000_000,
    (r) => ({
      user_id: r.user_id,
      display_name: r.display_name,
      student_no: r.student_no,
      seat_no: r.seat_no,
      auditing: r.auditing,
      submitted: r.version !== null,
      ...(r.version !== null
        ? {
            file_id: r.file_id ?? NO_FILE,
            file_name: r.file_name,
            size_bytes: r.size_bytes,
            files: filesInOrder({ fileId: r.file_id, fileIdsJson: r.file_ids_json ?? '[]' }, r.files_json),
            links: submissionLinks(r.links_json),
            submitted_at: r.submitted_at,
            version: r.version,
            score: r.score,
            feedback: r.feedback,
            graded_at: r.graded_at,
          }
        : {}),
    }),
  );
}

// ── shared / student ────────────────────────────────────
/**
 * The course's assignments with the viewer's own submissions, in ONE statement that rides the sign-in check: every part finds the
 * assignments by course, so none waits for their ids. Drafts are read for staff only.
 */
export function assignmentsRead(db: Database, courseId: string, userId: string) {
  const s = assignmentSubmissions;
  const ofCourse: AssignmentIds = {
    of: db
      .select({ id: assignments.id })
      .from(assignments)
      .where(and(eq(assignments.courseId, courseId), isNull(assignments.deletedAt))),
  };
  const mine = sql`FROM assignment_submissions ms JOIN assignments ma ON ma.id = ms.assignment_id
    WHERE ma.course_id = ${courseId} AND ma.deleted_at IS NULL AND ms.user_id = ${userId}`;
  const list = db
    .select({
      ...assignmentCols,
      my_file_id: s.fileId,
      my_file_ids_json: s.fileIdsJson,
      my_links_json: s.linksJson,
      my_submitted_at: s.submittedAt,
      my_version: s.version,
      my_file_name: files.originalName,
      my_score: s.score,
      my_feedback: s.feedback,
      my_graded_at: s.gradedAt,
    })
    .from(assignments)
    .leftJoin(s, and(eq(s.assignmentId, assignments.id), eq(s.userId, userId)))
    .leftJoin(files, eq(files.id, s.fileId))
    .where(
      and(
        eq(assignments.courseId, courseId),
        isNull(assignments.deletedAt),
        or(inArray(assignments.status, ['published', 'closed']), isStaffOf(courseId, userId)),
      ),
    )
    .orderBy(sql`COALESCE(${assignments.dueAt}, 9e15)`, desc(assignments.createdAt), assignments.id);
  return readTogether({
    list: read([list], ([rows]) => rows),
    att: read([attachmentRows(db, ofCourse)], ([rows]) => rows),
    retention: read([retentionRows(db, ofCourse)], ([rows]) => rows),
    // An array, so that Postgres looks the few ids up instead of reading all files.
    files: read(
      [
        db
          .select({ id: files.id, name: files.originalName, size: files.sizeBytes })
          .from(files)
          .where(
            and(
              sql`${files.id} = ANY(ARRAY(SELECT ms.file_id ${mine}) || ARRAY(SELECT jsonb_array_elements_text(ms.file_ids_json::jsonb) ${mine}))`,
              eq(files.status, 'committed'),
            ),
          ),
      ],
      ([rows]) => rows,
    ),
    gates: read([gateRows(db, ofCourse)], ([rows]) => rows),
    replies: read([replyRows(db, userId, ofCourse)], ([rows]) => rows),
  });
}

export function listAssignments(
  own: ReturnType<ReturnType<typeof assignmentsRead>['of']>,
  viewer: { staff: boolean },
): Page<ReturnType<typeof toJson>> {
  const t = now();
  // Feedback-first (§22.61): nothing is added, and nothing changes, for an assignment that does not have it on.
  // Staff need only the switches; a student's replies matter beyond them only for a graded score not released.
  const results = own.list.filter((r) => viewer.staff || r.status !== 'draft');
  const att = attachmentMap(own.att);
  const retention = retentionMap(own.retention);
  const myInfos = fileInfoMap(own.files);
  const hidden = results.filter((r) => !r.scores_released && r.my_graded_at !== null).map((r) => r.id);
  const mine = viewer.staff ? undefined : myReveals(own.gates, own.replies, hidden);
  const gates = mine?.gates ?? gateMap(own.gates);
  return {
    results: results.map((r) => ({
      ...toJson(r, t, att.get(r.id) ?? [], viewer.staff),
      ...retentionJson(r, retention.get(r.id)),
      ...(gates.has(r.id) ? { feedback_first: gates.get(r.id) } : {}),
      ...(viewer.staff
        ? {}
        : {
            my_submission:
              r.my_version === null
                ? null
                : {
                    file_id: r.my_file_id ?? NO_FILE,
                    file_name: r.my_file_name,
                    files: submissionFileIds({ fileId: r.my_file_id, fileIdsJson: r.my_file_ids_json ?? '[]' }).flatMap(
                      (x) => myInfos.get(x) ?? [],
                    ),
                    links: submissionLinks(r.my_links_json),
                    submitted_at: r.my_submitted_at,
                    version: r.my_version,
                    // S-HW-02: only once staff release the scores (or §22.61 reveals this one), and only if graded.
                    grade:
                      mine?.visible(r.id, r.scores_released) === true && r.my_graded_at !== null
                        ? { score: r.max_score === null ? null : r.my_score, feedback: r.my_feedback, graded_at: r.my_graded_at }
                        : null,
                    ...(gates.has(r.id)
                      ? {
                          feedback_first: {
                            graded: r.my_graded_at !== null,
                            opened: mine?.replies.has(r.id) === true,
                            responded: (mine?.replies.get(r.id)?.responded_at ?? null) !== null,
                          },
                        }
                      : {}),
                  },
          }),
    })),
    next_cursor: null,
  };
}

/** Most files and links together that one submission may hold. */
export const MAX_SUBMISSION_FILES = 10;

/** `file_id` in answers for a submission without files: Apps from before links need a text there. */
const NO_FILE = '';

/** The links of a submission, in order. */
export function submissionLinks(json: string | null): string[] {
  try {
    const v: unknown = JSON.parse(json ?? '[]');
    return Array.isArray(v) ? v.filter((x) => typeof x === 'string') : [];
  } catch {
    return [];
  }
}

/** The ids of a submission's files in order: the JSON list, or just the first file for a row from before several files; none with links only. */
export function submissionFileIds(row: { fileId: string | null; fileIdsJson: string }): string[] {
  try {
    const v: unknown = JSON.parse(row.fileIdsJson);
    if (Array.isArray(v) && v.length > 0 && v.every((x) => typeof x === 'string')) return v;
  } catch {
    // fall through to the single file
  }
  return row.fileId === null ? [] : [row.fileId];
}

interface FileInfo {
  id: string;
  name: string | null;
  size: number;
}
/** `files_json` of `submissionsRead`. */
const filesOf = (json: string | null): FileInfo[] =>
  (JSON.parse(json ?? '[]') as [string, string | null, number][]).map(([id, name, size]) => ({ id, name, size }));

function filesInOrder(row: Parameters<typeof submissionFileIds>[0], json: string | null) {
  const infos = fileInfoMap(filesOf(json));
  return submissionFileIds(row).flatMap((x) => infos.get(x) ?? []);
}

/** `{ file_id, file_name, size_bytes }` by id. */
const fileInfoMap = (rows: readonly FileInfo[]) =>
  new Map(rows.map((r) => [r.id, { file_id: r.id, file_name: r.name, size_bytes: r.size }]));

/** The assignment as one student hands it in: what they handed in before and the feedback-first switch. Rides the sign-in check. */
export function mySubmissionRead(db: Database, id: string, userId: string) {
  const s = assignmentSubmissions;
  const row = db
    .select({
      course_id: assignments.courseId,
      status: assignments.status,
      due_at: assignments.dueAt,
      file_id: s.fileId,
      file_ids_json: s.fileIdsJson,
      links_json: s.linksJson,
      version: s.version,
      until: assignmentReveals.untilAt,
    })
    .from(assignments)
    .leftJoin(s, and(eq(s.assignmentId, assignments.id), eq(s.userId, userId)))
    .leftJoin(assignmentReveals, eq(assignmentReveals.assignmentId, assignments.id))
    .where(and(eq(assignments.id, id), isNull(assignments.deletedAt)))
    .limit(1);
  return read([row], ([[found]]) => found);
}

/**
 * S-HW-01: PUT semantics — the same files and links again change nothing; a different set replaces the old one (what is left
 * out is dropped). One to MAX_SUBMISSION_FILES of them; each file the student's own, committed, for this course, and not in use
 * for another assignment. A link is kept as given and never fetched (SDD §22.101).
 */
export async function submitAssignment(
  env: Env,
  id: string,
  userId: string,
  a: ReturnType<ReturnType<typeof mySubmissionRead>['of']>,
  handedIn: { fileIds: string[]; links: string[] },
  meta: RequestMeta,
) {
  const ids = [...new Set(handedIn.fileIds)];
  const links = [...new Set(handedIn.links)];
  const first = ids[0] ?? null;
  const count = ids.length + links.length;
  if (count === 0 || count > MAX_SUBMISSION_FILES) throw new AppError('hw.errFileInvalid');
  if (a === undefined) throw new AppError('common.errNotFound');
  const t = now();
  if (a.status === 'draft') throw new AppError('hw.errNotPublished');
  if (effectiveStatus(a, t) === 'closed') throw new AppError('hw.errPastDue'); // D-15: no late uploads
  const db = createDb(env.UNICOU_DB);
  const prevLinks = submissionLinks(a.links_json);
  const prevIds = submissionFileIds({ fileId: a.file_id, fileIdsJson: a.file_ids_json ?? '[]' });
  // Checked by the write itself; the two answers below that write nothing ask for it first.
  // A file already in this submission may be shared with another assignment (handed in before that was refused): it can stay.
  const usable =
    ids.length === 0
      ? sql<number>`TRUE`
      : sql<number>`(SELECT COUNT(*) FROM files f WHERE ${inList(sql`f.id`, ids)} AND f.owner_id = ${userId}
    AND f.course_id = ${a.course_id} AND f.purpose = 'assignment_submission' AND f.status = 'committed'
    AND (${inList(sql`f.id`, prevIds)} OR ${notInOtherAssignment(id, userId, sql`f.id`)})) = ${ids.length}`;
  const assertUsable = async () => {
    const [row] = (await db.execute(sql`SELECT 1 AS ok WHERE ${usable}`)) as unknown as unknown[];
    if (row === undefined) throw new AppError('hw.errFileInvalid');
  };
  const prev = a.version === null ? undefined : { version: a.version };
  const same = (x: string[], y: string[]) => x.length === y.length && x.every((v, i) => v === y[i]);
  if (prev && same(prevIds, ids) && same(prevLinks, links)) {
    await assertUsable();
    return { file_id: first ?? NO_FILE, file_ids: ids, links, version: prev.version, replaced: false };
  }
  // §22.61: while students are responding to the feedback, graded work cannot be swapped out (re-opened or not);
  // someone who never handed in may still hand in. After the response deadline it is an ordinary assignment again.
  if (prev && a.until !== null && t < a.until) {
    await assertUsable();
    throw new AppError('hw.errRevealLocked');
  }
  const dropped = prevIds.filter((x) => !ids.includes(x));
  const written = await oneWriteRow<{ version: number }>(
    db,
    [
      sql`INSERT INTO assignment_submissions (assignment_id, user_id, file_id, file_ids_json, links_json, submitted_at, version)
        SELECT ${id}, ${userId}, ${first}, ${JSON.stringify(ids)}, ${JSON.stringify(links)}, ${t}::bigint, 1 WHERE ${usable}
        ON CONFLICT (assignment_id, user_id) DO UPDATE SET file_id = excluded.file_id, file_ids_json = excluded.file_ids_json,
          links_json = excluded.links_json,
          submitted_at = excluded.submitted_at, version = assignment_submissions.version + 1`,
      ...(dropped.length > 0
        ? [
            db
              .update(files)
              .set({ status: 'orphaned' })
              .where(
                and(
                  inList(files.id, dropped),
                  eq(files.status, 'committed'),
                  notKeptByReply(db, userId, files.id),
                  notInOtherAssignment(id, userId, files.id),
                  wrote(0),
                ),
              ),
          ]
        : []),
      auditWhen(
        {
          actorId: userId,
          courseId: a.course_id,
          action: 'assignment.submit',
          targetType: 'assignment',
          targetId: id,
          details: { version: (prev?.version ?? 0) + 1, files: ids.length, links: links.length },
          ...meta,
        },
        wrote(0),
      ),
    ],
    sql`version`,
  );
  if (written === undefined) throw new AppError('hw.errFileInvalid');
  const { version } = written;
  // Staff see the row change: who, when, which version. No file names or contents (they read the list for those).
  await notifyContent(env, a.course_id, 'submission.changed', [
    {
      to: 'staff',
      data: {
        course_id: a.course_id,
        id,
        op: 'submit',
        updated_at: t,
        rows: [{ user_id: userId, submitted: true, submitted_at: t, version }],
      },
    },
  ]);
  return { file_id: first ?? NO_FILE, file_ids: ids, links, version, replaced: prev !== undefined };
}

/** The assignment, the student's submission and place in the course, and the feedback-first switch. Rides the sign-in check. */
export function gradeRead(db: Database, id: string, userId: string) {
  const s = assignmentSubmissions;
  const cm = courseMembers;
  const row = db
    .select({
      course_id: assignments.courseId,
      max_score: assignments.maxScore,
      scores_released: assignments.scoresReleased,
      version: s.version,
      status: cm.status,
      role: cm.courseRole,
      until: assignmentReveals.untilAt,
    })
    .from(assignments)
    .leftJoin(s, and(eq(s.assignmentId, assignments.id), eq(s.userId, userId)))
    .leftJoin(cm, and(eq(cm.courseId, assignments.courseId), eq(cm.userId, userId)))
    .leftJoin(assignmentReveals, eq(assignmentReveals.assignmentId, assignments.id))
    .where(and(eq(assignments.id, id), isNull(assignments.deletedAt)))
    .limit(1);
  return read([row], ([[found]]) => found);
}

/** GET /assignments/{hid}/submissions/{uid}/grade: one student's grade, without the files; 404 when they handed nothing in. */
export async function readSubmissionGrade(env: Env, id: string, userId: string) {
  const s = assignmentSubmissions;
  const [found] = await createDb(env.UNICOU_DB)
    .select({
      user_id: s.userId,
      display_name: users.displayName,
      assignment_title: assignments.title,
      score: s.score,
      feedback: s.feedback,
      graded_at: s.gradedAt,
    })
    .from(s)
    .innerJoin(assignments, and(eq(assignments.id, s.assignmentId), isNull(assignments.deletedAt)))
    .innerJoin(users, eq(users.id, s.userId))
    .where(and(eq(s.assignmentId, id), eq(s.userId, userId)))
    .limit(1);
  if (found === undefined) throw new AppError('common.errNotFound');
  return found;
}

/**
 * T-HW-03: grade one student's submission (PUT semantics; staff may change it any time). `score` needs the
 * assignment's full marks (409 hw.errNoMaxScore) and must be within 0..max_score; a student without a
 * submission cannot be graded (409 hw.errNotSubmitted), nor a removed one (404). Scores are kept to 2 decimals.
 * Neither a score nor feedback clears the grade (graded_at null: ungraded again).
 * `version`: the hand-in the grade is for; 409 common.errConflict with current_version when the student has replaced it since.
 */
export async function gradeSubmission(
  env: Env,
  id: string,
  userId: string,
  a: ReturnType<ReturnType<typeof gradeRead>['of']>,
  actorId: string,
  input: { score: number | null; feedback: string; version?: number | undefined },
  meta: RequestMeta,
) {
  if (a === undefined) throw new AppError('common.errNotFound');
  if (input.score !== null) {
    if (a.max_score === null) throw new AppError('hw.errNoMaxScore');
    if (input.score > a.max_score) throw validationError({ score: 'hw.validation.scoreRange' });
  }
  const score = input.score === null ? null : Math.round(input.score * 100) / 100;
  const t = now();
  const db = createDb(env.UNICOU_DB);
  const s = assignmentSubmissions;
  if (a.version === null) throw new AppError('hw.errNotSubmitted');
  // A removed student is off the submissions list: not gradable either.
  if (a.status !== 'active' || a.role !== 'student') throw new AppError('common.errNotFound');
  if (input.version !== undefined && input.version !== a.version)
    throw new AppError('common.errConflict', { extra: { current_version: a.version } });
  // Neither a score nor feedback: the submission goes back to not graded.
  const cleared = score === null && input.feedback === '';
  const gradedAt = cleared ? null : t;
  const mine = and(eq(s.assignmentId, id), eq(s.userId, userId));
  const [written] = await oneWrite(db, [
    db
      .update(s)
      .set({ score, feedback: input.feedback, gradedBy: cleared ? null : actorId, gradedAt })
      .where(and(mine, input.version === undefined ? undefined : eq(s.version, input.version))),
    auditWhen(
      {
        actorId,
        courseId: a.course_id,
        action: 'assignment.grade',
        targetType: 'assignment',
        targetId: id,
        details: { user_id: userId, score },
        ...meta,
      },
      wrote(0),
    ),
  ]);
  if (written === 0 && input.version !== undefined) {
    // Handed in again since the sign-in check read it.
    const current = await db.select({ version: s.version }).from(s).where(mine).limit(1).then(firstRow);
    if (current === undefined) throw new AppError('hw.errNotSubmitted');
    throw new AppError('common.errConflict', { extra: { current_version: current.version } });
  }
  // Other staff see the grade at once. The student is told only when the server would show them the grade (scores released, or
  // feedback-first revealing it): a hint, so what they read goes through the same rules as the list; an unreleased grade stays unsaid.
  const row = { user_id: userId, submitted: true, score, feedback: input.feedback, graded_at: gradedAt };
  const targets: ContentTarget[] = [
    { to: 'staff', data: { course_id: a.course_id, id, op: 'grade', updated_at: t, author_id: actorId, rows: [row] } },
  ];
  if (a.scores_released || a.until !== null)
    targets.push(...changedTargets(a.course_id, { scope: 'assignments', audience: `user:${userId}`, id }));
  await notifyContent(env, a.course_id, 'submission.changed', targets);
  return { user_id: userId, score, feedback: input.feedback, graded_at: gradedAt };
}
