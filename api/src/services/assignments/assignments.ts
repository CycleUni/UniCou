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
import { and, desc, eq, exists, gt, inArray, isNull, ne, notExists, or, sql } from 'drizzle-orm';
import {
  assignments,
  assignmentSubmissions,
  attachments,
  courseMembers,
  createDb,
  type Database,
  files,
  users,
  runBatch,
  writtenRows,
  type Statement,
} from '../../db';
import type { Env } from '../../env';
import { type Cursor, type Page, toPage } from '../../lib/cursor';
import { AppError } from '../../lib/errors';
import { uuidv7 } from '../../lib/ids';
import { inList, jsonIndex, jsonRows, jsonValue, outer } from '../../lib/sql';
import { now } from '../../lib/time';
import { validationError } from '../../middleware/validate';
import { auditInsert, type RequestMeta } from '../admin/audit';
import { retentionJson, retentionOf } from './fileRetention';
import { countedStudents } from '../roster/counted';
import { gatesOf, myReveals, notKeptByReply } from './reveal';
import { homeSpec, notifyContent } from '../live/liveClient';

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
  // Counted students only: a 試聽生's hand-in is in the grading list but not in these numbers (SDD §22.43).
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

async function attachmentsOf(
  env: Env,
  ids: string[],
): Promise<Map<string, { file_id: string; name: string | null; content_type: string }[]>> {
  const out = new Map<string, { file_id: string; name: string | null; content_type: string }[]>();
  if (ids.length === 0) return out;
  const results = await createDb(env.UNICOU_DB)
    .select({ owner_id: attachments.ownerId, file_id: files.id, name: files.originalName, content_type: files.contentType })
    .from(attachments)
    .innerJoin(files, eq(files.id, attachments.fileId))
    .where(and(eq(attachments.ownerType, 'assignment'), inList(attachments.ownerId, ids)))
    .orderBy(attachments.sort);
  for (const r of results)
    out.set(r.owner_id, [...(out.get(r.owner_id) ?? []), { file_id: r.file_id, name: r.name, content_type: r.content_type }]);
  return out;
}

function toJson(
  a: AssignmentRow,
  at: number,
  attachments: { file_id: string; name: string | null; content_type: string }[],
  staff: boolean,
) {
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
    ...(staff ? { rev: a.rev, stored_status: a.status, updated_at: a.updated_at } : {}),
  };
}

async function mustGet(env: Env, id: string): Promise<AssignmentRow> {
  const [a] = await createDb(env.UNICOU_DB)
    .select(assignmentCols)
    .from(assignments)
    .where(and(eq(assignments.id, id), isNull(assignments.deletedAt)))
    .limit(1);
  if (!a) throw new AppError('common.errNotFound');
  return a;
}

export async function assignmentCourseId(env: Env, id: string): Promise<string | null> {
  const [r] = await createDb(env.UNICOU_DB)
    .select({ course_id: assignments.courseId })
    .from(assignments)
    .where(and(eq(assignments.id, id), isNull(assignments.deletedAt)))
    .limit(1);
  return r?.course_id ?? null;
}

/** Brief attachments must be committed `assignment_brief` files of the same course. */
async function attachmentStmts(db: Database, courseId: string, assignmentId: string, fileIds: string[] | undefined): Promise<Statement[]> {
  if (fileIds === undefined) return [];
  const unique = [...new Set(fileIds)];
  if (unique.length > 0) {
    const [ok] = await db
      .select({ n: sql<number>`COUNT(*)` })
      .from(files)
      .where(
        and(inList(files.id, unique), eq(files.courseId, courseId), eq(files.purpose, 'assignment_brief'), eq(files.status, 'committed')),
      );
    if ((ok?.n ?? 0) !== unique.length) throw new AppError('hw.errFileInvalid');
  }
  return [
    db.delete(attachments).where(and(eq(attachments.ownerType, 'assignment'), eq(attachments.ownerId, assignmentId))),
    ...(unique.length > 0
      ? [
          // insert().select(sql) lists every column in table order: owner_type, owner_id, file_id, sort.
          db
            .insert(attachments)
            .select(
              sql`SELECT 'assignment', ${assignmentId}, ${jsonValue()}, CAST(${jsonIndex()} AS BIGINT) FROM ${jsonRows(JSON.stringify(unique))}`,
            ),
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
  await runBatch(db, [
    db.insert(assignments).values({
      id,
      courseId,
      title: input.title,
      body: input.body,
      dueAt: input.due_at ?? null,
      status: input.status,
      maxScore: input.max_score ?? null,
      createdBy: actorId,
      createdAt: t,
      updatedAt: t,
    }),
    ...(await attachmentStmts(db, courseId, id, input.attachment_ids)),
    auditInsert(db, { actorId, courseId, action: 'assignment.create', targetType: 'assignment', targetId: id, ...meta }),
  ]);
  const a = await mustGet(env, id);
  if (a.status === 'published') await notifyAssignment(env, a, 'create');
  return toJson(a, t, (await attachmentsOf(env, [id])).get(id) ?? [], true);
}

/**
 * Students hear that an assignment was published (or got a new due date): on the course socket for those inside, as a Home hint
 * for those outside. Drafts and closed ones say nothing. The hint carries the title and due date only, so Home can update in place.
 */
async function notifyAssignment(
  env: Env,
  a: Pick<AssignmentRow, 'id' | 'course_id' | 'title' | 'due_at'>,
  op: 'create' | 'due',
): Promise<void> {
  const data = { course_id: a.course_id, id: a.id, op, title: a.title, due_at: a.due_at, updated_at: now() };
  await notifyContent(
    env,
    a.course_id,
    'assignment.changed',
    [{ to: 'students', data }],
    [homeSpec({ kind: 'assignment', to: 'students', op, id: a.id, title: a.title, dueAt: a.due_at })],
  );
}

export async function updateAssignment(
  env: Env,
  id: string,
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
  const a = await mustGet(env, id);
  const t = now();
  const db = createDb(env.UNICOU_DB);
  // Lowering full marks below a score already given would leave that score out of range.
  if (typeof input.max_score === 'number') {
    const [top] = await db
      .select({ max: sql<number | null>`MAX(${assignmentSubmissions.score})` })
      .from(assignmentSubmissions)
      .where(eq(assignmentSubmissions.assignmentId, id));
    if (top?.max != null && top.max > input.max_score) throw validationError({ max_score: 'hw.validation.maxBelowScores' });
  }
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
  const [res] = await runBatch(db, [update, ...(await attachmentStmts(db, a.course_id, id, input.attachment_ids))]);
  if (writtenRows(res) === 0) throw new AppError('common.errConflict', { extra: { current_rev: a.rev } });
  const fresh = await mustGet(env, id);
  if (fresh.status === 'published') {
    if (a.status !== 'published') await notifyAssignment(env, fresh, 'create');
    else if (a.due_at !== fresh.due_at) await notifyAssignment(env, fresh, 'due');
  }
  return toJson(fresh, t, (await attachmentsOf(env, [id])).get(id) ?? [], true);
}

export async function deleteAssignment(env: Env, id: string, actorId: string, meta: RequestMeta): Promise<void> {
  const a = await mustGet(env, id);
  const db = createDb(env.UNICOU_DB);
  await runBatch(db, [
    db
      .update(assignments)
      .set({ deletedAt: now(), updatedAt: now() })
      .where(and(eq(assignments.id, id), isNull(assignments.deletedAt))),
    auditInsert(db, { actorId, courseId: a.course_id, action: 'assignment.delete', targetType: 'assignment', targetId: id, ...meta }),
  ]);
}

export async function listSubmissions(env: Env, id: string, q: { cursor?: Cursor | undefined; limit: number }) {
  const a = await mustGet(env, id);
  const cm = courseMembers;
  const s = assignmentSubmissions;
  const key = sql`COALESCE(${cm.seatNo}, 1000000000)`;
  const results = await createDb(env.UNICOU_DB)
    .select({
      id: sql<string>`${cm.userId}`.as('id'),
      user_id: cm.userId,
      display_name: users.displayName,
      student_no: cm.studentNo,
      seat_no: cm.seatNo,
      auditing: cm.auditing,
      file_id: s.fileId,
      file_ids_json: s.fileIdsJson,
      submitted_at: s.submittedAt,
      version: s.version,
      file_name: files.originalName,
      size_bytes: files.sizeBytes,
      score: s.score,
      feedback: s.feedback,
      graded_at: s.gradedAt,
    })
    .from(cm)
    .innerJoin(users, eq(users.id, cm.userId))
    .leftJoin(s, and(eq(s.assignmentId, id), eq(s.userId, cm.userId)))
    .leftJoin(files, eq(files.id, s.fileId))
    .where(
      and(
        eq(cm.courseId, a.course_id),
        eq(cm.courseRole, 'student'),
        eq(cm.status, 'active'),
        q.cursor ? or(sql`${key} > ${q.cursor.k}`, and(sql`${key} = ${q.cursor.k}`, gt(cm.userId, q.cursor.id))) : undefined,
      ),
    )
    .orderBy(key, cm.userId)
    .limit(q.limit + 1);
  const infos = await fileInfos(
    env,
    results.flatMap((r) => (r.file_id === null ? [] : submissionFileIds({ fileId: r.file_id, fileIdsJson: r.file_ids_json ?? '[]' }))),
  );
  return toPage(
    results,
    q.limit,
    (r) => r.seat_no ?? 1_000_000_000,
    (r) => ({
      user_id: r.user_id,
      display_name: r.display_name,
      student_no: r.student_no,
      seat_no: r.seat_no,
      auditing: r.auditing,
      submitted: r.file_id !== null,
      ...(r.file_id !== null
        ? {
            file_id: r.file_id,
            file_name: r.file_name,
            size_bytes: r.size_bytes,
            files: submissionFileIds({ fileId: r.file_id, fileIdsJson: r.file_ids_json ?? '[]' }).flatMap((x) => infos.get(x) ?? []),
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
export async function listAssignments(
  env: Env,
  courseId: string,
  viewer: { staff: boolean; userId: string },
): Promise<Page<ReturnType<typeof toJson>>> {
  const t = now();
  const s = assignmentSubmissions;
  const results = await createDb(env.UNICOU_DB)
    .select({
      ...assignmentCols,
      my_file_id: s.fileId,
      my_file_ids_json: s.fileIdsJson,
      my_submitted_at: s.submittedAt,
      my_version: s.version,
      my_file_name: files.originalName,
      my_score: s.score,
      my_feedback: s.feedback,
      my_graded_at: s.gradedAt,
    })
    .from(assignments)
    .leftJoin(s, and(eq(s.assignmentId, assignments.id), eq(s.userId, viewer.userId)))
    .leftJoin(files, eq(files.id, s.fileId))
    .where(
      and(
        eq(assignments.courseId, courseId),
        isNull(assignments.deletedAt),
        viewer.staff ? undefined : inArray(assignments.status, ['published', 'closed']),
      ),
    )
    .orderBy(sql`COALESCE(${assignments.dueAt}, 9e15)`, desc(assignments.createdAt), assignments.id);
  const ids = results.map((r) => r.id);
  const att = await attachmentsOf(env, ids);
  const retention = await retentionOf(env, ids);
  const myInfos = viewer.staff
    ? new Map<string, { file_id: string; file_name: string; size_bytes: number }>()
    : await fileInfos(
        env,
        results.flatMap((r) =>
          r.my_file_id === null ? [] : submissionFileIds({ fileId: r.my_file_id, fileIdsJson: r.my_file_ids_json ?? '[]' }),
        ),
      );
  // 回饋先行 (§22.61): nothing is added, and nothing changes, for an assignment that does not have it on.
  // Staff need only the switches; a student's replies matter beyond them only for a graded score not released.
  const db = createDb(env.UNICOU_DB);
  const hidden = results.filter((r) => !r.scores_released && r.my_graded_at !== null).map((r) => r.id);
  const mine = viewer.staff ? undefined : await myReveals(db, viewer.userId, ids, hidden);
  const gates = mine?.gates ?? (await gatesOf(db, ids));
  return {
    results: results.map((r) => ({
      ...toJson(r, t, att.get(r.id) ?? [], viewer.staff),
      ...retentionJson(r, retention.get(r.id)),
      ...(gates.has(r.id) ? { feedback_first: gates.get(r.id) } : {}),
      ...(viewer.staff
        ? {}
        : {
            my_submission:
              r.my_file_id === null
                ? null
                : {
                    file_id: r.my_file_id,
                    file_name: r.my_file_name,
                    files: submissionFileIds({ fileId: r.my_file_id, fileIdsJson: r.my_file_ids_json ?? '[]' }).flatMap(
                      (x) => myInfos.get(x) ?? [],
                    ),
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

/** Most files one submission may hold. */
export const MAX_SUBMISSION_FILES = 10;

/** The ids of a submission's files in order: the JSON list, or just the first file for a row from before several files. */
export function submissionFileIds(row: { fileId: string; fileIdsJson: string }): string[] {
  try {
    const v: unknown = JSON.parse(row.fileIdsJson);
    if (Array.isArray(v) && v.length > 0 && v.every((x) => typeof x === 'string')) return v;
  } catch {
    // fall through to the single file
  }
  return [row.fileId];
}

/** `{ file_id, file_name, size_bytes }` for each id, in the given order (ids with no file row are left out). */
async function fileInfos(env: Env, ids: string[]) {
  const unique = [...new Set(ids)];
  if (unique.length === 0) return new Map<string, { file_id: string; file_name: string; size_bytes: number }>();
  const rows = await createDb(env.UNICOU_DB)
    .select({ id: files.id, name: files.originalName, size: files.sizeBytes })
    .from(files)
    .where(and(inArray(files.id, unique), eq(files.status, 'committed')));
  return new Map(rows.map((r) => [r.id, { file_id: r.id, file_name: r.name, size_bytes: r.size }]));
}

/**
 * S-HW-01: PUT semantics — the same files again change nothing; a different set replaces the old one (a file left out
 * is dropped). One to MAX_SUBMISSION_FILES files, each the student's own, committed, for this course.
 */
export async function submitAssignment(env: Env, id: string, userId: string, fileIds: string[], meta: RequestMeta) {
  const ids = [...new Set(fileIds)];
  const [first] = ids;
  if (first === undefined || ids.length > MAX_SUBMISSION_FILES) throw new AppError('hw.errFileInvalid');
  const a = await mustGet(env, id);
  const t = now();
  if (a.status === 'draft') throw new AppError('hw.errNotPublished');
  if (effectiveStatus(a, t) === 'closed') throw new AppError('hw.errPastDue'); // D-15: no late uploads
  const db = createDb(env.UNICOU_DB);
  const found = await db
    .select({ id: files.id, owner_id: files.ownerId, course_id: files.courseId, purpose: files.purpose, status: files.status })
    .from(files)
    .where(inArray(files.id, ids));
  if (
    found.length !== ids.length ||
    found.some(
      (f) => f.owner_id !== userId || f.course_id !== a.course_id || f.purpose !== 'assignment_submission' || f.status !== 'committed',
    )
  ) {
    throw new AppError('hw.errFileInvalid');
  }
  const s = assignmentSubmissions;
  const [prev] = await db
    .select({ file_id: s.fileId, file_ids_json: s.fileIdsJson, version: s.version })
    .from(s)
    .where(and(eq(s.assignmentId, id), eq(s.userId, userId)))
    .limit(1);
  const prevIds = prev ? submissionFileIds({ fileId: prev.file_id, fileIdsJson: prev.file_ids_json }) : [];
  if (prev && prevIds.length === ids.length && prevIds.every((x, i) => x === ids[i])) {
    return { file_id: first, file_ids: ids, version: prev.version, replaced: false };
  }
  // §22.61: while students are responding to the feedback, graded work cannot be swapped out (re-opened or not);
  // someone who never handed in may still hand in. After the response deadline it is an ordinary assignment again.
  const gate = prev && (await gatesOf(db, [id])).get(id);
  if (gate && t < gate.until) throw new AppError('hw.errRevealLocked');
  const dropped = prevIds.filter((x) => !ids.includes(x));
  const json = JSON.stringify(ids);
  await runBatch(db, [
    db
      .insert(s)
      .values({ assignmentId: id, userId, fileId: first, fileIdsJson: json, submittedAt: t, version: 1 })
      .onConflictDoUpdate({
        target: [s.assignmentId, s.userId],
        set: {
          fileId: sql`excluded.file_id`,
          fileIdsJson: sql`excluded.file_ids_json`,
          submittedAt: sql`excluded.submitted_at`,
          version: sql`${s.version} + 1`,
        },
      }),
    ...dropped.map((old) =>
      db
        .update(files)
        .set({ status: 'orphaned' })
        .where(and(eq(files.id, old), eq(files.status, 'committed'), notKeptByReply(db, userId, old))),
    ),
    auditInsert(db, {
      actorId: userId,
      courseId: a.course_id,
      action: 'assignment.submit',
      targetType: 'assignment',
      targetId: id,
      details: { version: (prev?.version ?? 0) + 1, files: ids.length },
      ...meta,
    }),
  ]);
  return { file_id: first, file_ids: ids, version: (prev?.version ?? 0) + 1, replaced: prev !== undefined };
}

/**
 * T-HW-03: grade one student's submission (PUT semantics; staff may change it any time). `score` needs the
 * assignment's full marks (409 hw.errNoMaxScore) and must be within 0..max_score; a student without a
 * submission cannot be graded (409 hw.errNotSubmitted), nor a removed one (404). Scores are kept to 2 decimals.
 * Neither a score nor feedback clears the grade (graded_at null: 「未評分」 again).
 */
export async function gradeSubmission(
  env: Env,
  id: string,
  userId: string,
  actorId: string,
  input: { score: number | null; feedback: string },
  meta: RequestMeta,
) {
  const a = await mustGet(env, id);
  if (input.score !== null) {
    if (a.max_score === null) throw new AppError('hw.errNoMaxScore');
    if (input.score > a.max_score) throw validationError({ score: 'hw.validation.scoreRange' });
  }
  const score = input.score === null ? null : Math.round(input.score * 100) / 100;
  const t = now();
  const db = createDb(env.UNICOU_DB);
  const s = assignmentSubmissions;
  const cm = courseMembers;
  const [sub] = await db
    .select({ version: s.version, status: cm.status, role: cm.courseRole })
    .from(s)
    .leftJoin(cm, and(eq(cm.courseId, a.course_id), eq(cm.userId, s.userId)))
    .where(and(eq(s.assignmentId, id), eq(s.userId, userId)))
    .limit(1);
  if (!sub) throw new AppError('hw.errNotSubmitted');
  // A removed student is off the submissions list (listSubmissions): not gradable either.
  if (sub.status !== 'active' || sub.role !== 'student') throw new AppError('common.errNotFound');
  // Neither a score nor feedback: the submission goes back to not graded.
  const cleared = score === null && input.feedback === '';
  const gradedAt = cleared ? null : t;
  await runBatch(db, [
    db
      .update(s)
      .set({ score, feedback: input.feedback, gradedBy: cleared ? null : actorId, gradedAt })
      .where(and(eq(s.assignmentId, id), eq(s.userId, userId))),
    auditInsert(db, {
      actorId,
      courseId: a.course_id,
      action: 'assignment.grade',
      targetType: 'assignment',
      targetId: id,
      details: { user_id: userId, score },
      ...meta,
    }),
  ]);
  return { user_id: userId, score, feedback: input.feedback, graded_at: gradedAt };
}
