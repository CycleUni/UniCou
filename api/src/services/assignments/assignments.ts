/**
 * Assignments (T-HW-01, S-HW-01; SDD §11.3, D-15). A published assignment is effectively `closed` once
 * due_at passes (no cron needed); uploads after that are 403 hw.errPastDue. Resubmitting replaces the
 * previous file (version + 1); the replaced file becomes `orphaned` and the cleanup cron deletes it.
 */
import type { Env } from '../../env';
import { type Cursor, type Page, toPage } from '../../lib/cursor';
import { AppError } from '../../lib/errors';
import { uuidv7 } from '../../lib/ids';
import { now } from '../../lib/time';
import { auditStmt, type RequestMeta } from '../admin/audit';

export interface AssignmentRow {
  id: string;
  course_id: string;
  title: string;
  body: string;
  due_at: number | null;
  status: 'draft' | 'published' | 'closed';
  rev: number;
  created_by: string;
  created_at: number;
  updated_at: number;
}

export function effectiveStatus(a: Pick<AssignmentRow, 'status' | 'due_at'>, at: number): AssignmentRow['status'] {
  return a.status === 'published' && a.due_at !== null && a.due_at <= at ? 'closed' : a.status;
}

/**
 * GET /me/home (SDD §22.10) — the student's to-do: published assignments still taking uploads (the
 * effectiveStatus rule above in SQL) without their submission; soonest due first, no due date last.
 */
export function studentTodoStmt(env: Env, courseIds: readonly string[], userId: string, at: number, limit: number): D1PreparedStatement {
  return env.DB.prepare(
    `SELECT a.id, a.course_id, a.title, a.due_at FROM assignments a
      WHERE a.course_id IN (SELECT value FROM json_each(?1)) AND a.deleted_at IS NULL
        AND a.status = 'published' AND (a.due_at IS NULL OR a.due_at > ?3)
        AND NOT EXISTS (SELECT 1 FROM assignment_submissions s WHERE s.assignment_id = a.id AND s.user_id = ?2)
      ORDER BY COALESCE(a.due_at, 9e15), a.created_at, a.id LIMIT ?4`,
  ).bind(JSON.stringify(courseIds), userId, at, limit);
}

/**
 * GET /me/home — staff to-do: non-draft assignments with at least one submission, still open or due
 * within `since`; counts use the active roster (as listSubmissions does). Due first, then no due date.
 */
export function staffTodoStmt(env: Env, courseIds: readonly string[], since: number, limit: number): D1PreparedStatement {
  return env.DB.prepare(
    `SELECT a.id, a.course_id, a.title, a.due_at,
            (SELECT COUNT(*) FROM assignment_submissions s JOIN course_members cm
                ON cm.course_id = a.course_id AND cm.user_id = s.user_id AND cm.course_role = 'student' AND cm.status = 'active'
              WHERE s.assignment_id = a.id) AS submitted_count,
            (SELECT COUNT(*) FROM course_members cm WHERE cm.course_id = a.course_id AND cm.course_role = 'student' AND cm.status = 'active') AS roster_count
       FROM assignments a
      WHERE a.course_id IN (SELECT value FROM json_each(?1)) AND a.deleted_at IS NULL AND a.status <> 'draft'
        AND (a.due_at IS NULL OR a.due_at > ?2)
        AND EXISTS (SELECT 1 FROM assignment_submissions s WHERE s.assignment_id = a.id)
      ORDER BY COALESCE(a.due_at, 9e15), a.created_at DESC, a.id LIMIT ?3`,
  ).bind(JSON.stringify(courseIds), since, limit);
}

async function attachmentsOf(
  env: Env,
  ids: string[],
): Promise<Map<string, { file_id: string; name: string | null; content_type: string }[]>> {
  const out = new Map<string, { file_id: string; name: string | null; content_type: string }[]>();
  if (ids.length === 0) return out;
  const { results } = await env.DB.prepare(
    `SELECT a.owner_id, f.id AS file_id, f.original_name AS name, f.content_type FROM attachments a JOIN files f ON f.id = a.file_id
      WHERE a.owner_type = 'assignment' AND a.owner_id IN (SELECT value FROM json_each(?)) ORDER BY a.sort`,
  )
    .bind(JSON.stringify(ids))
    .all<{ owner_id: string; file_id: string; name: string | null; content_type: string }>();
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
    attachments,
    created_at: a.created_at,
    ...(staff ? { rev: a.rev, stored_status: a.status, updated_at: a.updated_at } : {}),
  };
}

async function mustGet(env: Env, id: string): Promise<AssignmentRow> {
  const a = await env.DB.prepare(`SELECT * FROM assignments WHERE id = ? AND deleted_at IS NULL`).bind(id).first<AssignmentRow>();
  if (a === null) throw new AppError('common.errNotFound');
  return a;
}

export async function assignmentCourseId(env: Env, id: string): Promise<string | null> {
  return (
    (await env.DB.prepare(`SELECT course_id FROM assignments WHERE id = ? AND deleted_at IS NULL`).bind(id).first<{ course_id: string }>())
      ?.course_id ?? null
  );
}

/** Brief attachments must be committed `assignment_brief` files of the same course. */
async function attachmentStmts(
  env: Env,
  courseId: string,
  assignmentId: string,
  fileIds: string[] | undefined,
): Promise<D1PreparedStatement[]> {
  if (fileIds === undefined) return [];
  const unique = [...new Set(fileIds)];
  if (unique.length > 0) {
    const ok = await env.DB.prepare(
      `SELECT COUNT(*) AS n FROM files WHERE id IN (SELECT value FROM json_each(?)) AND course_id = ? AND purpose = 'assignment_brief' AND status = 'committed'`,
    )
      .bind(JSON.stringify(unique), courseId)
      .first<{ n: number }>();
    if ((ok?.n ?? 0) !== unique.length) throw new AppError('hw.errFileInvalid');
  }
  return [
    env.DB.prepare(`DELETE FROM attachments WHERE owner_type = 'assignment' AND owner_id = ?`).bind(assignmentId),
    ...(unique.length > 0
      ? [
          env.DB.prepare(
            `INSERT INTO attachments (owner_type, owner_id, file_id, sort) SELECT 'assignment', ?1, value, CAST(key AS INTEGER) FROM json_each(?2)`,
          ).bind(assignmentId, JSON.stringify(unique)),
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
  },
  meta: RequestMeta,
) {
  const id = uuidv7();
  const t = now();
  await env.DB.batch([
    env.DB.prepare(
      `INSERT INTO assignments (id, course_id, title, body, due_at, status, created_by, created_at, updated_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)`,
    ).bind(id, courseId, input.title, input.body, input.due_at ?? null, input.status, actorId, t, t),
    ...(await attachmentStmts(env, courseId, id, input.attachment_ids)),
    auditStmt(env, { actorId, courseId, action: 'assignment.create', targetType: 'assignment', targetId: id, ...meta }),
  ]);
  const a = await mustGet(env, id);
  return toJson(a, t, (await attachmentsOf(env, [id])).get(id) ?? [], true);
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
  },
) {
  const a = await mustGet(env, id);
  const t = now();
  const res = await env.DB.batch([
    env.DB.prepare(
      `UPDATE assignments SET title = COALESCE(?, title), body = COALESCE(?, body), due_at = CASE WHEN ? THEN ? ELSE due_at END,
              status = COALESCE(?, status), rev = rev + 1, updated_at = ? WHERE id = ? AND rev = ? AND deleted_at IS NULL`,
    ).bind(
      input.title ?? null,
      input.body ?? null,
      input.due_at !== undefined ? 1 : 0,
      input.due_at ?? null,
      input.status ?? null,
      t,
      id,
      input.rev,
    ),
    ...(await attachmentStmts(env, a.course_id, id, input.attachment_ids)).map((s) => s),
  ]);
  if ((res[0]?.meta.changes ?? 0) === 0) throw new AppError('common.errConflict', { extra: { current_rev: a.rev } });
  const fresh = await mustGet(env, id);
  return toJson(fresh, t, (await attachmentsOf(env, [id])).get(id) ?? [], true);
}

export async function deleteAssignment(env: Env, id: string, actorId: string, meta: RequestMeta): Promise<void> {
  const a = await mustGet(env, id);
  await env.DB.batch([
    env.DB.prepare(`UPDATE assignments SET deleted_at = ?, updated_at = ? WHERE id = ? AND deleted_at IS NULL`).bind(now(), now(), id),
    auditStmt(env, { actorId, courseId: a.course_id, action: 'assignment.delete', targetType: 'assignment', targetId: id, ...meta }),
  ]);
}

export async function listSubmissions(env: Env, id: string, q: { cursor?: Cursor | undefined; limit: number }) {
  const a = await mustGet(env, id);
  const key = 'COALESCE(cm.seat_no, 1000000000)';
  const { results } = await env.DB.prepare(
    `SELECT cm.user_id AS id, cm.user_id, u.display_name, cm.student_no, cm.seat_no, s.file_id, s.submitted_at, s.version, f.original_name AS file_name, f.size_bytes
       FROM course_members cm JOIN users u ON u.id = cm.user_id
       LEFT JOIN assignment_submissions s ON s.assignment_id = ?2 AND s.user_id = cm.user_id
       LEFT JOIN files f ON f.id = s.file_id
      WHERE cm.course_id = ?1 AND cm.course_role = 'student' AND cm.status = 'active' ${q.cursor ? `AND (${key} > ?4 OR (${key} = ?4 AND cm.user_id > ?5))` : ''}
      ORDER BY ${key}, cm.user_id LIMIT ?3`,
  )
    .bind(a.course_id, id, q.limit + 1, ...(q.cursor ? [q.cursor.k, q.cursor.id] : []))
    .all<{
      id: string;
      user_id: string;
      display_name: string;
      student_no: string | null;
      seat_no: number | null;
      file_id: string | null;
      submitted_at: number | null;
      version: number | null;
      file_name: string | null;
      size_bytes: number | null;
    }>();
  return toPage(
    results,
    q.limit,
    (r) => r.seat_no ?? 1_000_000_000,
    (r) => ({
      user_id: r.user_id,
      display_name: r.display_name,
      student_no: r.student_no,
      seat_no: r.seat_no,
      submitted: r.file_id !== null,
      ...(r.file_id !== null
        ? { file_id: r.file_id, file_name: r.file_name, size_bytes: r.size_bytes, submitted_at: r.submitted_at, version: r.version }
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
  const { results } = await env.DB.prepare(
    `SELECT a.*, s.file_id AS my_file_id, s.submitted_at AS my_submitted_at, s.version AS my_version, f.original_name AS my_file_name
       FROM assignments a LEFT JOIN assignment_submissions s ON s.assignment_id = a.id AND s.user_id = ?2
       LEFT JOIN files f ON f.id = s.file_id
      WHERE a.course_id = ?1 AND a.deleted_at IS NULL ${viewer.staff ? '' : "AND a.status IN ('published', 'closed')"}
      ORDER BY COALESCE(a.due_at, 9e15), a.created_at DESC, a.id`,
  )
    .bind(courseId, viewer.userId)
    .all<
      AssignmentRow & { my_file_id: string | null; my_submitted_at: number | null; my_version: number | null; my_file_name: string | null }
    >();
  const att = await attachmentsOf(
    env,
    results.map((r) => r.id),
  );
  return {
    results: results.map((r) => ({
      ...toJson(r, t, att.get(r.id) ?? [], viewer.staff),
      ...(viewer.staff
        ? {}
        : {
            my_submission:
              r.my_file_id === null
                ? null
                : { file_id: r.my_file_id, file_name: r.my_file_name, submitted_at: r.my_submitted_at, version: r.my_version },
          }),
    })),
    next_cursor: null,
  };
}

/** S-HW-01: PUT semantics — the same file again changes nothing; a new file replaces the old one. */
export async function submitAssignment(env: Env, id: string, userId: string, fileId: string, meta: RequestMeta) {
  const a = await mustGet(env, id);
  const t = now();
  if (a.status === 'draft') throw new AppError('hw.errNotPublished');
  if (effectiveStatus(a, t) === 'closed') throw new AppError('hw.errPastDue'); // D-15: no late uploads
  const file = await env.DB.prepare(`SELECT owner_id, course_id, purpose, status FROM files WHERE id = ?`)
    .bind(fileId)
    .first<{ owner_id: string; course_id: string | null; purpose: string; status: string }>();
  if (
    file === null ||
    file.owner_id !== userId ||
    file.course_id !== a.course_id ||
    file.purpose !== 'assignment_submission' ||
    file.status !== 'committed'
  ) {
    throw new AppError('hw.errFileInvalid');
  }
  const prev = await env.DB.prepare(`SELECT file_id, version FROM assignment_submissions WHERE assignment_id = ? AND user_id = ?`)
    .bind(id, userId)
    .first<{ file_id: string; version: number }>();
  if (prev?.file_id === fileId) return { file_id: fileId, version: prev.version, replaced: false };
  await env.DB.batch([
    env.DB.prepare(
      `INSERT INTO assignment_submissions (assignment_id, user_id, file_id, submitted_at, version) VALUES (?, ?, ?, ?, 1)
       ON CONFLICT (assignment_id, user_id) DO UPDATE SET file_id = excluded.file_id, submitted_at = excluded.submitted_at, version = assignment_submissions.version + 1`,
    ).bind(id, userId, fileId, t),
    ...(prev ? [env.DB.prepare(`UPDATE files SET status = 'orphaned' WHERE id = ? AND status = 'committed'`).bind(prev.file_id)] : []),
    auditStmt(env, {
      actorId: userId,
      courseId: a.course_id,
      action: 'assignment.submit',
      targetType: 'assignment',
      targetId: id,
      details: { version: (prev?.version ?? 0) + 1 },
      ...meta,
    }),
  ]);
  return { file_id: fileId, version: (prev?.version ?? 0) + 1, replaced: prev !== null };
}
