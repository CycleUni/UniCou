/**
 * Question bank (T-QST-01～06; SDD §11.1). draft/ready are edited freely; once an activity has been
 * played, content (prompt, options, correct answers, anonymity) is frozen — only title and folder move.
 * Statuses from `open` on belong to the CourseLive DO.
 */
import type { Env } from '../../env';
import { type Cursor, type Page, toPage } from '../../lib/cursor';
import { AppError } from '../../lib/errors';
import { uuidv7 } from '../../lib/ids';
import { POLICY } from '../../lib/policy';
import { now } from '../../lib/time';
import { SINGLE_ITEM_KINDS, type CreateActivityInput, type ItemInput, type UpdateActivityInput } from '../../schemas/activities';
import { auditStmt, type RequestMeta } from '../admin/audit';
import { bumpStatsRevStmt } from '../roster/members';

export const LIVE = ['open', 'closing', 'flushing', 'flush_failed'] as const;
export const SETTLING = ['closing', 'flushing', 'flush_failed'] as const;
export const isLive = (s: string) => (LIVE as readonly string[]).includes(s);
export const isSettling = (s: string) => (SETTLING as readonly string[]).includes(s);

export interface ActivityRow {
  id: string;
  course_id: string;
  folder_id: string | null;
  kind: 'question' | 'quick' | 'set' | 'exam' | 'peer';
  title: string;
  status: 'draft' | 'ready' | 'scheduled' | 'open' | 'closing' | 'flushing' | 'flush_failed' | 'closed';
  answer_mode: string;
  anonymous: number;
  allow_revise: number;
  revealed: number;
  show_names: number;
  duration_sec: number | null;
  opened_at: number | null;
  ends_at: number | null;
  closed_at: number | null;
  hard_close_at: number | null;
  close_reason: string | null;
  status_changed_at: number;
  flushed_at: number | null;
  response_count: number | null;
  submission_count: number | null;
  class_session_id: string | null;
  run_no: number;
  rev: number;
  created_at: number;
  updated_at: number;
}

export interface ItemRow {
  id: string;
  activity_id: string;
  sort: number;
  type: 'single' | 'multi' | 'text' | 'image';
  prompt: string;
  max_chars: number;
}

export interface OptionRow {
  id: string;
  item_id: string;
  sort: number;
  label: string;
  is_correct: number;
}

export interface FullActivity {
  row: ActivityRow;
  items: (ItemRow & { options: OptionRow[] })[];
}

export async function getActivityRow(env: Env, id: string): Promise<ActivityRow | null> {
  return env.DB.prepare(`SELECT * FROM activities WHERE id = ? AND deleted_at IS NULL`).bind(id).first<ActivityRow>();
}

export async function loadActivity(env: Env, id: string): Promise<FullActivity> {
  const [a, items, opts] = await env.DB.batch([
    env.DB.prepare(`SELECT * FROM activities WHERE id = ? AND deleted_at IS NULL`).bind(id),
    env.DB.prepare(
      `SELECT id, activity_id, sort, type, prompt, max_chars FROM activity_items WHERE activity_id = ? ORDER BY sort, id`,
    ).bind(id),
    env.DB.prepare(
      `SELECT o.id, o.item_id, o.sort, o.label, o.is_correct FROM item_options o JOIN activity_items i ON i.id = o.item_id WHERE i.activity_id = ? ORDER BY o.sort, o.id`,
    ).bind(id),
  ]);
  const row = (a?.results[0] as ActivityRow | undefined) ?? null;
  if (row === null) throw new AppError('common.errNotFound');
  const options = (opts?.results ?? []) as OptionRow[];
  return { row, items: ((items?.results ?? []) as ItemRow[]).map((i) => ({ ...i, options: options.filter((o) => o.item_id === i.id) })) };
}

/** Staff see everything; students never see correct answers before `revealed` (S-LIVE, T-LIVE-07). */
export function toActivityJson(a: FullActivity, view: 'staff' | 'student') {
  const r = a.row;
  const showCorrect = view === 'staff' || r.revealed === 1;
  return {
    id: r.id,
    course_id: r.course_id,
    folder_id: r.folder_id,
    kind: r.kind,
    title: r.title,
    status: r.status,
    anonymous: r.anonymous === 1,
    allow_revise: r.allow_revise === 1,
    revealed: r.revealed === 1,
    ...(view === 'staff'
      ? { show_names: r.show_names === 1, rev: r.rev, response_count: r.response_count, close_reason: r.close_reason }
      : {}),
    duration_sec: r.duration_sec,
    opened_at: r.opened_at,
    ends_at: r.ends_at,
    closed_at: r.closed_at,
    run_no: r.run_no,
    created_at: r.created_at,
    items: a.items.map((i) => ({
      id: i.id,
      type: i.type,
      prompt: i.prompt,
      max_chars: i.max_chars,
      options: i.options.map((o) => ({ id: o.id, label: o.label, ...(showCorrect ? { is_correct: o.is_correct === 1 } : {}) })),
    })),
  };
}

/**
 * `ready` requires a playable question (SDD §11.1 draft → ready: 驗證通過). Returns field errors or null.
 * A quick question (T-QST-07) may have no prompt: the teacher asks it out loud.
 */
export function readinessErrors(items: readonly ItemInput[], opts: { promptOptional?: boolean } = {}): Record<string, string> | null {
  const fields: Record<string, string> = {};
  items.forEach((it, i) => {
    if (it.prompt.trim() === '' && opts.promptOptional !== true) fields[`items.${i}.prompt`] = 'activities.validation.promptRequired';
    if (it.type === 'text') {
      if (it.options.length > 0) fields[`items.${i}.options`] = 'activities.validation.textHasNoOptions';
      return;
    }
    if (it.options.length < 2) fields[`items.${i}.options`] = 'activities.validation.needTwoOptions';
    if (it.type === 'single' && it.options.filter((o) => o.is_correct).length > 1)
      fields[`items.${i}.options`] = 'activities.validation.singleOneCorrect';
  });
  return Object.keys(fields).length > 0 ? fields : null;
}

function itemStmts(env: Env, activityId: string, items: readonly ItemInput[]): D1PreparedStatement[] {
  const stmts: D1PreparedStatement[] = [];
  items.forEach((it, i) => {
    const itemId = uuidv7();
    stmts.push(
      env.DB.prepare(`INSERT INTO activity_items (id, activity_id, sort, type, prompt, max_chars) VALUES (?, ?, ?, ?, ?, ?)`).bind(
        itemId,
        activityId,
        i,
        it.type,
        it.prompt,
        it.max_chars ?? POLICY.TEXT_ANSWER_MAX_CHARS,
      ),
    );
    if (it.options.length > 0) {
      // One statement for all options (json_each), whatever their number.
      stmts.push(
        env.DB.prepare(
          `INSERT INTO item_options (id, item_id, sort, label, is_correct)
           SELECT json_extract(value, '$.id'), ?1, CAST(key AS INTEGER), json_extract(value, '$.label'), json_extract(value, '$.ok') FROM json_each(?2)`,
        ).bind(itemId, JSON.stringify(it.options.map((o) => ({ id: uuidv7(), label: o.label, ok: o.is_correct ? 1 : 0 })))),
      );
    }
  });
  return stmts;
}

async function assertFolder(env: Env, courseId: string, folderId: string | null | undefined): Promise<void> {
  if (folderId === null || folderId === undefined) return;
  const f = await env.DB.prepare(`SELECT 1 AS x FROM folders WHERE id = ? AND course_id = ? AND deleted_at IS NULL`)
    .bind(folderId, courseId)
    .first();
  if (f === null) throw new AppError('common.errValidation', { extra: { fields: { folder_id: 'activities.validation.folderNotFound' } } });
}

/** `question` / `quick` hold exactly one item; `set` holds 1…ITEMS_PER_ACTIVITY_MAX (schema-checked). */
export function assertItemCount(kind: ActivityRow['kind'], items: readonly ItemInput[] | undefined): void {
  if (items !== undefined && (SINGLE_ITEM_KINDS as readonly string[]).includes(kind) && items.length !== 1)
    throw new AppError('common.errValidation', { extra: { fields: { items: 'activities.validation.questionNeedsOneItem' } } });
}

function defaultTitle(items: readonly ItemInput[]): string {
  const p = items[0]?.prompt.trim() ?? '';
  return p === '' ? '未命名題目' : p.slice(0, 50);
}

// ── create (T-QST-01～05) ───────────────────────────────
export async function createActivity(
  env: Env,
  courseId: string,
  actorId: string,
  input: CreateActivityInput,
  meta: RequestMeta,
  extra: { settingsJson?: string } = {},
) {
  assertItemCount(input.kind, input.items);
  if (input.status === 'ready') {
    const errs = readinessErrors(input.items, { promptOptional: input.kind === 'quick' });
    if (errs) throw new AppError('common.errValidation', { extra: { fields: errs } });
  }
  await assertFolder(env, courseId, input.folder_id);
  const id = uuidv7();
  const t = now();
  await env.DB.batch([
    env.DB.prepare(
      `INSERT INTO activities (id, course_id, folder_id, kind, title, status, anonymous, allow_revise, show_names, duration_sec, status_changed_at, created_by, created_at, updated_at, settings_json)
       VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`,
    ).bind(
      id,
      courseId,
      input.folder_id ?? null,
      input.kind,
      input.title ?? defaultTitle(input.items),
      input.status,
      Number(input.anonymous),
      Number(input.allow_revise),
      Number(input.show_names),
      input.duration_sec ?? null,
      t,
      actorId,
      t,
      t,
      extra.settingsJson ?? null,
    ),
    ...itemStmts(env, id, input.items),
    auditStmt(env, { actorId, courseId, action: 'activity.create', targetType: 'activity', targetId: id, ...meta }),
  ]);
  return toActivityJson(await loadActivity(env, id), 'staff');
}

// ── read ────────────────────────────────────────────────
export async function listActivities(
  env: Env,
  courseId: string,
  view: { staff: boolean; studentHistory: boolean },
  q: { folder?: string | undefined; status?: string | undefined; cursor?: Cursor | undefined; limit: number },
): Promise<Page<Record<string, unknown>>> {
  const where = ['a.course_id = ?', 'a.deleted_at IS NULL'];
  const args: unknown[] = [courseId];
  if (!view.staff)
    where.push(
      view.studentHistory
        ? `a.status IN ('open', 'closing', 'flushing', 'flush_failed', 'closed')`
        : `a.status IN ('open', 'closing', 'flushing', 'flush_failed')`,
    );
  if (q.folder) {
    where.push('a.folder_id = ?');
    args.push(q.folder);
  }
  if (q.status) {
    where.push('a.status = ?');
    args.push(q.status);
  }
  if (q.cursor) {
    where.push('(a.created_at < ? OR (a.created_at = ? AND a.id < ?))');
    args.push(q.cursor.k, q.cursor.k, q.cursor.id);
  }
  const { results } = await env.DB.prepare(
    `SELECT a.*, (SELECT type FROM activity_items i WHERE i.activity_id = a.id ORDER BY sort LIMIT 1) AS item_type,
            (SELECT COUNT(*) FROM activity_items i WHERE i.activity_id = a.id) AS item_count
       FROM activities a WHERE ${where.join(' AND ')} ORDER BY a.created_at DESC, a.id DESC LIMIT ?`,
  )
    .bind(...args, q.limit + 1)
    .all<ActivityRow & { item_type: string | null; item_count: number }>();
  return toPage(
    results,
    q.limit,
    (r) => r.created_at,
    (r) => ({
      id: r.id,
      kind: r.kind,
      title: r.title,
      status: r.status,
      folder_id: r.folder_id,
      item_type: r.item_type,
      item_count: r.item_count,
      anonymous: r.anonymous === 1,
      opened_at: r.opened_at,
      closed_at: r.closed_at,
      run_no: r.run_no,
      created_at: r.created_at,
      ...(view.staff ? { response_count: r.response_count, rev: r.rev } : {}),
    }),
  );
}

export async function getActivityFor(env: Env, id: string, view: { staff: boolean; studentHistory: boolean }) {
  const a = await loadActivity(env, id);
  if (!view.staff) {
    const visible = isLive(a.row.status) || (a.row.status === 'closed' && view.studentHistory);
    if (!visible) throw new AppError('common.errNotFound');
  }
  return toActivityJson(a, view.staff ? 'staff' : 'student');
}

// ── edit (T-QST-06) ─────────────────────────────────────
export async function updateActivity(env: Env, id: string, input: UpdateActivityInput) {
  const a = await loadActivity(env, id);
  const r = a.row;
  if (isSettling(r.status)) throw new AppError('live.errSettling');
  const editable = r.status === 'draft' || r.status === 'ready';
  const contentChange =
    input.items !== undefined ||
    input.status !== undefined ||
    input.anonymous !== undefined ||
    input.allow_revise !== undefined ||
    input.show_names !== undefined ||
    input.duration_sec !== undefined;
  if (!editable && contentChange) throw new AppError('live.errNotEditable');
  assertItemCount(r.kind, input.items);
  // A reset activity (T-LIVE-13, run_no > 1) keeps earlier runs' responses in D1: its items stay frozen
  // (those responses reference them) and it counts as played for D-05.
  const played = r.opened_at !== null || r.run_no > 1;
  if (r.run_no > 1 && input.items !== undefined) throw new AppError('live.errNotEditable');
  // D-05: once played anonymously, an activity can never become named.
  if (played && r.anonymous === 1 && input.anonymous === false) throw new AppError('live.errNotEditable');
  await assertFolder(env, r.course_id, input.folder_id);

  const status = input.status ?? (r.status === 'draft' || r.status === 'ready' ? r.status : undefined);
  const items = input.items;
  if (editable && status === 'ready') {
    const errs = readinessErrors(
      items ??
        a.items.map((i) => ({
          type: i.type as ItemInput['type'],
          prompt: i.prompt,
          max_chars: i.max_chars,
          options: i.options.map((o) => ({ label: o.label, is_correct: o.is_correct === 1 })),
        })),
      { promptOptional: r.kind === 'quick' },
    );
    if (errs) throw new AppError('common.errValidation', { extra: { fields: errs } });
  }
  const t = now();
  const res = await env.DB.batch([
    env.DB.prepare(
      `UPDATE activities SET title = COALESCE(?, title), folder_id = CASE WHEN ? THEN ? ELSE folder_id END,
              status = COALESCE(?, status), anonymous = COALESCE(?, anonymous), allow_revise = COALESCE(?, allow_revise),
              show_names = COALESCE(?, show_names), duration_sec = CASE WHEN ? THEN ? ELSE duration_sec END,
              rev = rev + 1, updated_at = ?
        WHERE id = ? AND rev = ? AND deleted_at IS NULL AND status = ?`,
    ).bind(
      input.title ?? null,
      input.folder_id !== undefined ? 1 : 0,
      input.folder_id ?? null,
      editable ? (status ?? null) : null,
      input.anonymous === undefined ? null : Number(input.anonymous),
      input.allow_revise === undefined ? null : Number(input.allow_revise),
      input.show_names === undefined ? null : Number(input.show_names),
      input.duration_sec !== undefined ? 1 : 0,
      input.duration_sec ?? null,
      t,
      id,
      input.rev,
      r.status,
    ),
    // Replace items only if the guarded UPDATE applied (same transaction).
    ...(editable && items
      ? [
          env.DB.prepare(
            `DELETE FROM activity_items WHERE activity_id = ? AND EXISTS (SELECT 1 FROM activities WHERE id = ? AND updated_at = ? AND rev = ?)`,
          ).bind(id, id, t, input.rev + 1),
          ...itemStmts(env, id, items).map((s) => s),
        ]
      : []),
  ]);
  if ((res[0]?.meta.changes ?? 0) === 0) {
    const cur = await getActivityRow(env, id);
    if (cur === null) throw new AppError('common.errNotFound');
    if (cur.status !== r.status) throw new AppError(isSettling(cur.status) ? 'live.errSettling' : 'live.errNotEditable');
    throw new AppError('common.errConflict', { extra: { current_rev: cur.rev } });
  }
  return toActivityJson(await loadActivity(env, id), 'staff');
}

export async function deleteActivity(env: Env, id: string, actorId: string, meta: RequestMeta): Promise<void> {
  const r = await getActivityRow(env, id);
  if (r === null) throw new AppError('common.errNotFound');
  if (isLive(r.status)) throw new AppError('live.errStillOpen');
  const t = now();
  await env.DB.batch([
    env.DB.prepare(`UPDATE activities SET deleted_at = ?, updated_at = ? WHERE id = ? AND status = ? AND deleted_at IS NULL`).bind(
      t,
      t,
      id,
      r.status,
    ),
    ...(r.status === 'closed' ? [bumpStatsRevStmt(env, r.course_id)] : []),
    auditStmt(env, { actorId, courseId: r.course_id, action: 'activity.delete', targetType: 'activity', targetId: id, ...meta }),
  ]);
}

export async function duplicateActivity(env: Env, id: string, actorId: string, meta: RequestMeta) {
  const a = await loadActivity(env, id);
  return createActivity(
    env,
    a.row.course_id,
    actorId,
    {
      kind: a.row.kind === 'set' || a.row.kind === 'quick' ? a.row.kind : 'question',
      title: a.row.title,
      folder_id: a.row.folder_id,
      status: a.row.status === 'draft' ? 'draft' : 'ready',
      anonymous: a.row.anonymous === 1,
      allow_revise: a.row.allow_revise === 1,
      show_names: a.row.show_names === 1,
      duration_sec: a.row.duration_sec,
      items: a.items.map((i) => ({
        type: i.type as ItemInput['type'],
        prompt: i.prompt,
        max_chars: i.max_chars,
        options: i.options.map((o) => ({ label: o.label, is_correct: o.is_correct === 1 })),
      })),
    },
    meta,
  );
}
