/**
 * Personal question sets (SDD §22.72): a person's own questions, outside any course. A student practises them (graded in
 * the App, one progress write per session), a teacher adds some of them to a course's question bank. Every statement is
 * scoped by owner_id, so somebody else's set is simply not found. No Durable Object and no R2 is involved: pictures belong
 * to a course and are not stored here.
 */
import { and, desc, eq, gt, isNull, sql, type SQL } from 'drizzle-orm';
import { createDb, folders, raw, runBatch, writtenRows, type Database } from '../../db';
import { aiChanges } from '../../db/aiChanges';
import { read, type Read } from '../../db/read';
import { questionSets } from '../../db/questionSets';
import type { Env } from '../../env';
import { AppError } from '../../lib/errors';
import { uuidv7 } from '../../lib/ids';
import type { UiLocale } from '../../lib/localeText';
import { POLICY } from '../../lib/policy';
import { now, toIso } from '../../lib/time';
import { storable, type ProgressMap, type SetItem, type SetItemInput } from '../../schemas/questionSets';
import { oneWrite } from '../courses/oneWrite';
import { auditInsert, type RequestMeta } from '../admin/audit';
import { checkImport } from '../activities/importChecks';
import {
  parseUpload,
  questionInserts,
  skipsInvalid,
  type ImportedQuestion,
  type ImportFormat,
  type ImportPreview,
} from '../activities/questionImport';

const metaCols = {
  id: questionSets.id,
  title: questionSets.title,
  item_count: questionSets.itemCount,
  bytes: questionSets.bytes,
  rev: questionSets.rev,
  created_at: questionSets.createdAt,
  updated_at: questionSets.updatedAt,
};
interface MetaRow {
  id: string;
  title: string;
  item_count: number;
  bytes: number;
  rev: number;
  created_at: Date;
  updated_at: Date;
}
const metaJson = (r: MetaRow) => ({ ...r, created_at: r.created_at.getTime(), updated_at: r.updated_at.getTime() });
export type QuestionSetMeta = ReturnType<typeof metaJson>;

export const owned = (userId: string, id: string) => and(eq(questionSets.id, id), eq(questionSets.ownerId, userId));

/** The owner's view of the link: null while the set is not shared. */
export interface ShareState {
  token: string;
  shared_at: number;
}
export const shareJson = (token: string | null, at: Date | null): ShareState | null =>
  token === null ? null : { token, shared_at: at?.getTime() ?? 0 };

/** Metadata only: the questions are never read for the list. */
export function questionSetsRead(db: Database, userId: string): Read<{ sets: QuestionSetMeta[] }> {
  const sets = db
    .select(metaCols)
    .from(questionSets)
    .where(eq(questionSets.ownerId, userId))
    .orderBy(desc(questionSets.updatedAt), desc(questionSets.id));
  return read([sets], ([rows]) => ({ sets: rows.map(metaJson) }));
}

/** One set with its answers and results; undefined when it is not theirs. */
export function questionSetRead(db: Database, userId: string, id: string) {
  const set = db
    .select({
      ...metaCols,
      items: questionSets.itemsJson,
      progress: questionSets.progressJson,
      token: questionSets.shareToken,
      shared_at: questionSets.sharedAt,
    })
    .from(questionSets)
    .where(owned(userId, id))
    .limit(1);
  return read([set], ([[row]]) => row && setJson(row));
}

type SetRow = MetaRow & {
  items: SetItem[];
  progress: ProgressMap | null;
  token: string | null;
  shared_at: Date | null;
};

function setJson(row: SetRow) {
  const { items, progress, token, shared_at, ...meta } = row;
  // Results of questions edited out since the last practice are left out here instead of read and checked on every write.
  const kept: ProgressMap = {};
  for (const it of items) {
    const p = progress?.[it.id];
    if (p !== undefined) kept[it.id] = p;
  }
  return { ...metaJson(meta), items, progress: kept, share: shareJson(token, shared_at) };
}

/** Ids for what came without one; ids sent by the client are kept (they are only unique within this set). */
function withIds(items: readonly SetItemInput[]): SetItem[] {
  return items.map((it) => {
    const used = new Set(it.options.flatMap((o) => (o.id === undefined ? [] : [o.id])));
    let n = 0;
    const freeId = () => {
      do n++;
      while (used.has(String(n)));
      return String(n);
    };
    return {
      ...it,
      id: it.id ?? uuidv7(),
      options: it.options.map((o) => ({
        id: o.id ?? freeId(),
        label: o.label,
        is_correct: o.is_correct,
        misconception: o.misconception ?? null,
      })),
    };
  });
}

function encode(items: readonly SetItem[]): { json: string; bytes: number } {
  // Text from a file has not been through the request schema.
  const json = JSON.stringify(items, (_k, v: unknown) => (typeof v === 'string' ? storable(v) : v));
  const bytes = new TextEncoder().encode(json).byteLength;
  if (bytes > POLICY.QUESTION_SET_MAX_BYTES)
    throw new AppError('common.errPayloadTooLarge', { extra: { max_bytes: POLICY.QUESTION_SET_MAX_BYTES } });
  return { json, bytes };
}

/**
 * First statement of a batch that adds questions: such writes of one person take turns, and each statement after the lock sees
 * what the one before committed, so the counts and sums below are exact.
 */
export const lockSets = (userId: string) => raw(sql`SELECT pg_advisory_xact_lock(hashtextextended(${`question-sets:${userId}`}::text, 0))`);

export const usedBytes = (userId: string) =>
  sql<number>`(SELECT COALESCE(SUM(o.bytes), 0) FROM question_sets o WHERE o.owner_id = ${userId})`;

const storageFull = (used: number) =>
  new AppError('qset.errStorageFull', { extra: { max_bytes: POLICY.QUESTION_SETS_TOTAL_MAX_BYTES, used_bytes: used } });

/** Room for one more set of `bytes`; both numbers are exact under `lockSets`. */
export const hasRoom = (
  userId: string,
  bytes: SQL,
) => sql`(SELECT COUNT(*) FROM question_sets c WHERE c.owner_id = ${userId}) < ${POLICY.QUESTION_SETS_MAX}
         AND ${usedBytes(userId)} + ${bytes} <= ${POLICY.QUESTION_SETS_TOTAL_MAX_BYTES}`;

/** Which of the two limits refused a new set. */
export async function noRoom(db: Database, userId: string): Promise<AppError> {
  const [cur] = await db
    .select({ n: sql<number>`COUNT(*)`, used: sql<number>`COALESCE(SUM(${questionSets.bytes}), 0)` })
    .from(questionSets)
    .where(eq(questionSets.ownerId, userId));
  return (cur?.n ?? 0) >= POLICY.QUESTION_SETS_MAX
    ? new AppError('qset.errTooMany', { extra: { max: POLICY.QUESTION_SETS_MAX } })
    : storageFull(cur?.used ?? 0);
}

export async function createQuestionSet(
  env: Env,
  userId: string,
  title: string,
  input: readonly SetItemInput[],
  id: string = uuidv7(),
): Promise<QuestionSetMeta> {
  const items = withIds(input);
  const { json, bytes } = encode(items);
  const t = now();
  const db = createDb(env.UNICOU_DB);
  const [, res] = await runBatch(db, [
    lockSets(userId),
    raw(sql`INSERT INTO question_sets (id, owner_id, title, items_json, item_count, bytes, created_at, updated_at)
      SELECT ${id}, ${userId}, ${title}, ${json}::jsonb, ${items.length}::int, ${bytes}::int, ${toIso(t)}::timestamptz, ${toIso(t)}::timestamptz
       WHERE ${hasRoom(userId, sql`${bytes}::int`)}
      ON CONFLICT (id) DO NOTHING`),
  ]);
  if (writtenRows(res) === 0) throw await noRoom(db, userId);
  return { id, title, item_count: items.length, bytes, rev: 0, created_at: t, updated_at: t };
}

/** The set as given under this id: replaced, or made again within the time a deletion can be taken back. Else not found. */
export async function putQuestionSet(
  env: Env,
  userId: string,
  id: string,
  title: string,
  items: readonly SetItemInput[],
): Promise<QuestionSetMeta> {
  const [cur] = await createDb(env.UNICOU_DB)
    .select({ owner: questionSets.ownerId, rev: questionSets.rev })
    .from(questionSets)
    .where(eq(questionSets.id, id))
    .limit(1);
  if (cur === undefined) {
    // Only a set an AI tool deleted for this person comes back: its id has been seen behind a share link.
    const [deleted] = await createDb(env.UNICOU_DB)
      .select({ id: aiChanges.id })
      .from(aiChanges)
      .where(
        and(
          eq(aiChanges.actorId, userId),
          eq(aiChanges.target, 'question_set'),
          eq(aiChanges.targetId, id),
          eq(aiChanges.action, 'delete'),
          gt(aiChanges.createdAt, new Date(now() - POLICY.AI_CHANGE_RETENTION)),
        ),
      )
      .limit(1);
    if (deleted === undefined) throw new AppError('common.errNotFound');
    return createQuestionSet(env, userId, title, items, id);
  }
  if (cur.owner !== userId) throw new AppError('common.errNotFound');
  const { items: _, ...meta } = await updateQuestionSet(env, userId, id, { rev: cur.rev, title, items });
  return meta;
}

/** `items` replaces the whole list. Answers the questions back (new ones have their ids now) only when they were sent. */
export async function updateQuestionSet(
  env: Env,
  userId: string,
  id: string,
  input: { rev: number; title?: string | undefined; items?: readonly SetItemInput[] | undefined },
): Promise<QuestionSetMeta & { items?: SetItem[] }> {
  const items = input.items === undefined ? undefined : withIds(input.items);
  const stored = items === undefined ? undefined : encode(items);
  const db = createDb(env.UNICOU_DB);
  const update = db
    .update(questionSets)
    .set({
      ...(input.title === undefined ? {} : { title: input.title }),
      ...(stored === undefined ? {} : { itemsJson: sql`${stored.json}::jsonb`, bytes: stored.bytes, itemCount: items?.length ?? 0 }),
      rev: sql`${questionSets.rev} + 1`,
      updatedAt: new Date(now()),
    })
    .where(
      and(
        owned(userId, id),
        eq(questionSets.rev, input.rev),
        // Never in the way of a set that does not grow, whatever the total (a merged account may be past it).
        stored === undefined
          ? undefined
          : sql`(${stored.bytes}::int <= ${questionSets.bytes} OR ${usedBytes(userId)} - ${questionSets.bytes} + ${stored.bytes}::int <= ${POLICY.QUESTION_SETS_TOTAL_MAX_BYTES})`,
      ),
    )
    .returning(metaCols);
  // A new title alone adds nothing: one statement, no lock.
  const [row] = stored === undefined ? await update : (await runBatch(db, [lockSets(userId), update]))[1];
  if (row === undefined) {
    const [cur] = await db
      .select({ rev: questionSets.rev, used: usedBytes(userId) })
      .from(questionSets)
      .where(owned(userId, id))
      .limit(1);
    if (cur === undefined) throw new AppError('common.errNotFound');
    if (cur.rev === input.rev && stored !== undefined) throw storageFull(cur.used);
    throw new AppError('common.errConflict', { extra: { current_rev: cur.rev } });
  }
  return { ...metaJson(row), ...(items === undefined ? {} : { items }) };
}

export async function deleteQuestionSet(env: Env, userId: string, id: string): Promise<void> {
  const res = await createDb(env.UNICOU_DB).delete(questionSets).where(owned(userId, id));
  if (writtenRows(res) === 0) throw new AppError('common.errNotFound');
}

/** Replaces the results, once at the end of a practice. `rev` stays: practising never conflicts with editing. */
export async function saveProgress(env: Env, userId: string, id: string, items: ProgressMap): Promise<void> {
  const res = await createDb(env.UNICOU_DB)
    .update(questionSets)
    .set({ progressJson: sql`${JSON.stringify(items)}::jsonb` })
    .where(owned(userId, id));
  if (writtenRows(res) === 0) throw new AppError('common.errNotFound');
}

// ── file import ─────────────────────────────────────────
/**
 * The course import's parser and row checks. Chapters stay a label on the question (a set has no folders to create), and
 * pictures are left out with the `imageDropped` note; a question whose option was nothing but a picture is an error.
 */
export function parseSetFile(bytes: Uint8Array, format: ImportFormat, locale: UiLocale): ImportPreview {
  const { preview, media } = parseUpload(bytes, format, new Set(), locale);
  const rows = preview.rows.map((q): ImportedQuestion => {
    const m = media.get(q.row);
    const pictures = m === undefined ? [] : [m.image, ...m.options.map((o) => o.image)].filter((p) => p !== null);
    if (pictures.length === 0) return q;
    const noted = q.warnings ?? [];
    const bare = m?.options.some((o) => o.image !== null && noted.some((w) => w.code === 'optionLabelAdded' && w.detail === o.label));
    return {
      ...q,
      has_image: false,
      options: q.options.map((o) => ({ ...o, has_image: false })),
      warnings: [...noted, ...[...new Set(pictures)].map((p) => ({ code: 'imageDropped', detail: p.slice(p.lastIndexOf('/') + 1) }))],
      errors: bare ? [...q.errors, { field: 'options', message: 'qimport.validation.qtiEmptyOption' }] : q.errors,
    };
  });
  const errorCount = rows.filter((r) => r.errors.length > 0).length;
  return { ...preview, rows, new_folders: [], error_count: errorCount, valid_count: rows.length - errorCount };
}

/**
 * The rows without errors as questions of a set. A file's chapter and tags are cut to what an edit accepts (QTI's come from
 * package metadata the row checks do not cover), so a set that was imported can always be sent back.
 */
function validItems(preview: ImportPreview): SetItemInput[] {
  return preview.rows
    .filter((q) => q.errors.length === 0)
    .map((q) => ({
      type: q.type ?? 'text',
      prompt: q.prompt,
      options: q.options.map((o) => ({ label: o.label, is_correct: o.is_correct, misconception: o.misconception })),
      allow_other: q.allow_other,
      correct_text: null,
      tags: [...new Set(q.tags.map((t) => t.slice(0, POLICY.TAG_MAX_CHARS).trim()))].slice(0, POLICY.TAGS_MAX),
      chapter: q.folder?.slice(0, 50).trim() ?? null,
    }));
}

export function previewSetFile(bytes: Uint8Array, format: ImportFormat, locale: UiLocale): ImportPreview {
  const preview = parseSetFile(bytes, format, locale);
  // The size a create would refuse is refused here too.
  encode(withIds(validItems(preview)));
  const checks = checkImport(preview.rows, []);
  return { ...preview, rows: preview.rows.map((r) => ({ ...r, checks: checks.get(r.row) ?? [] })) };
}

/** The questions of a file, or 422 with every bad row as in the course import (only a QTI package or bundle may skip them). */
export function itemsOfFile(
  bytes: Uint8Array,
  format: ImportFormat,
  locale: UiLocale,
  skipInvalid: boolean,
): { items: SetItemInput[]; skipped: number } {
  const preview = parseSetFile(bytes, format, locale);
  const skip = skipsInvalid(format) && skipInvalid && preview.valid_count > 0;
  if (preview.error_count > 0 && !skip)
    throw new AppError('qimport.errInvalidRows', {
      extra: { errors: preview.rows.flatMap((q) => q.errors.map((e) => ({ row: q.row, ...e }))) },
    });
  return { items: validItems(preview), skipped: preview.error_count };
}

// ── into a course ───────────────────────────────────────
export interface AddToCourseResult {
  created: number;
  /** The new questions, in the set's order. */
  activity_ids: string[];
  status: 'draft' | 'ready';
  /** Text questions whose accepted answers stayed behind: only a scored exam keeps those (SDD §22.31). */
  text_keys_dropped: number;
}

/** Copies questions of the set into a course's bank, all or none. The caller has checked the course role and that it is active. */
export async function addSetToCourse(
  env: Env,
  userId: string,
  id: string,
  courseId: string,
  input: { item_ids: readonly string[]; folder_id?: string | null | undefined; status: 'draft' | 'ready' },
  meta: RequestMeta,
): Promise<AddToCourseResult> {
  const db = createDb(env.UNICOU_DB);
  const folderId = input.folder_id ?? null;
  const [[set], folder] = await runBatch(db, [
    db.select({ items: questionSets.itemsJson }).from(questionSets).where(owned(userId, id)),
    db
      .select({ id: folders.id })
      .from(folders)
      .where(and(eq(folders.id, folderId ?? ''), eq(folders.courseId, courseId), isNull(folders.deletedAt))),
  ]);
  if (set === undefined) throw new AppError('common.errNotFound');
  const fields: Record<string, string> = {};
  const wanted = new Set(input.item_ids);
  const items = set.items.filter((it) => wanted.has(it.id));
  if (items.length !== wanted.size) fields['item_ids'] = 'qset.validation.itemIds';
  if (folderId !== null && folder.length === 0) fields['folder_id'] = 'activities.validation.folderNotFound';
  if (Object.keys(fields).length > 0) throw new AppError('common.errValidation', { extra: { fields } });

  const written = questionInserts(
    db,
    { courseId, actorId: userId, status: input.status, t: now() },
    items.map((it) => ({
      type: it.type,
      prompt: it.prompt,
      folderId,
      tags: it.tags,
      allow_other: it.allow_other,
      mediaId: null,
      options: it.options.map((o) => ({ ...o, mediaId: null })),
    })),
  );
  await oneWrite(db, [
    ...written.stmts,
    auditInsert(db, {
      actorId: userId,
      courseId,
      action: 'activity.import',
      targetType: 'course',
      targetId: courseId,
      details: { count: items.length, status: input.status, folders_created: 0, format: 'question_set' },
      ...meta,
    }),
  ]);
  return {
    created: items.length,
    activity_ids: written.ids,
    status: input.status,
    text_keys_dropped: items.filter((it) => it.correct_text !== null).length,
  };
}
