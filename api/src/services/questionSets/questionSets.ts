/**
 * Personal question sets (SDD §22.72, §22.95): a person's own questions, outside any course. A student practises them
 * (graded in the App, one progress write per session), a teacher adds some of them to a course's question bank. Every
 * statement is scoped by owner_id, so somebody else's set is simply not found. Pictures are stored as `set_media`
 * uploads owned by the user (R2 key `u/{userId}/set_media/{id}`).
 */
import { and, desc, eq, gt, isNull, sql, type SQL } from 'drizzle-orm';
import type { z } from 'zod';
import { courses, createDb, folders, raw, runBatch, writtenRows, type Database } from '../../db';
import { aiChanges } from '../../db/aiChanges';
import { read, type Read } from '../../db/read';
import { questionSets } from '../../db/questionSets';
import type { Env } from '../../env';
import { assertCap, capCount } from '../../lib/caps';
import { AppError } from '../../lib/errors';
import { uuidv7 } from '../../lib/ids';
import type { UiLocale } from '../../lib/localeText';
import { POLICY } from '../../lib/policy';
import { inList } from '../../lib/sql';
import { now, toIso } from '../../lib/time';
import {
  storable,
  type PracticeRound,
  type ProgressMap,
  type questionSetProgressBody,
  type SetItem,
  type SetItemInput,
} from '../../schemas/questionSets';
import { copySetMediaToCourse } from '../courses/mediaCopy';
import { oneWrite } from '../courses/oneWrite';
import { auditInsert, type RequestMeta } from '../admin/audit';
import { checkImport } from '../activities/importChecks';
import {
  parseUpload,
  questionInserts,
  skipsInvalid,
  type ImportFormat,
  type ImportPreview,
  type Parsed,
} from '../activities/questionImport';
import type { QtiImage } from '../activities/qti/read';
import {
  allSetMediaValid,
  distinctFileIds,
  lockSets,
  mediaRefsOf,
  mediaValidationError,
  normalizeSetItems,
  touchSetMedia,
  usablePictures,
} from './media';
import { recordView, viewedNow } from './views';
import { insertWithPictures, picturesReady, setMediaKey, withPictures, type NewPicture } from './pictures';

const metaCols = {
  id: questionSets.id,
  title: questionSets.title,
  item_count: questionSets.itemCount,
  bytes: questionSets.bytes,
  rev: questionSets.rev,
  created_at: questionSets.createdAt,
  updated_at: questionSets.updatedAt,
  clear_notified_at: questionSets.clearNotifiedAt,
};
interface MetaRow {
  id: string;
  title: string;
  item_count: number;
  bytes: number;
  rev: number;
  created_at: Date;
  updated_at: Date;
  clear_notified_at: Date | null;
}
const metaJson = ({ clear_notified_at, ...r }: MetaRow) => ({
  ...r,
  created_at: r.created_at.getTime(),
  updated_at: r.updated_at.getTime(),
  /** From when on the set may be deleted because nobody uses it (SDD §22.97); null while no notice is pending. */
  clear_at: clear_notified_at === null ? null : clear_notified_at.getTime() + POLICY.QUESTION_SET_CLEAR_GRACE,
});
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

/** One set with its answers and results, and what `recordView` needs; undefined when it is not theirs. */
export function questionSetRead(db: Database, userId: string, id: string) {
  const set = db
    .select({
      ...metaCols,
      items: questionSets.itemsJson,
      progress: questionSets.progressJson,
      history: questionSets.historyJson,
      token: questionSets.shareToken,
      shared_at: questionSets.sharedAt,
      last_viewed_at: questionSets.lastViewedAt,
      pictures: usablePictures,
    })
    .from(questionSets)
    .where(owned(userId, id))
    .limit(1);
  return read([set], ([[row]]) => {
    if (row === undefined) return undefined;
    const { last_viewed_at, pictures, ...rest } = row;
    return { set: setJson(rest), pictures, seen: { id: row.id, last_viewed_at, clear_notified_at: row.clear_notified_at } };
  });
}

type SetRow = MetaRow & {
  items: SetItem[];
  progress: ProgressMap | null;
  history: PracticeRound[] | null;
  token: string | null;
  shared_at: Date | null;
};

function setJson(row: SetRow) {
  const { items: rawItems, progress, history, token, shared_at, ...meta } = row;
  const items = normalizeSetItems(rawItems);
  // Results of questions edited out since the last practice are left out here instead of read and checked on every write.
  const kept: ProgressMap = {};
  for (const it of items) {
    const p = progress?.[it.id];
    if (p !== undefined) kept[it.id] = p;
  }
  return { ...metaJson(meta), items, progress: kept, history: history ?? [], share: shareJson(token, shared_at) };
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
      media_file_id: it.media_file_id ?? null,
      options: it.options.map((o) => ({
        id: o.id ?? freeId(),
        label: o.label,
        media_file_id: o.media_file_id ?? null,
        is_correct: o.is_correct,
        misconception: o.misconception ?? null,
      })),
    };
  });
}

export function encode(items: readonly SetItem[]): { json: string; bytes: number } {
  // Text from a file has not been through the request schema.
  const json = JSON.stringify(items, (_k, v: unknown) => (typeof v === 'string' ? storable(v) : v));
  const bytes = new TextEncoder().encode(json).byteLength;
  if (bytes > POLICY.QUESTION_SET_MAX_BYTES)
    throw new AppError('common.errPayloadTooLarge', { extra: { max_bytes: POLICY.QUESTION_SET_MAX_BYTES } });
  return { json, bytes };
}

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

/** Refuses a set that cannot fit before its pictures are stored; the INSERT checks again. */
export async function assertSetRoom(db: Database, userId: string, bytes: number): Promise<void> {
  const [cur] = await db
    .select({ n: sql<number>`COUNT(*)`, used: sql<number>`COALESCE(SUM(${questionSets.bytes}), 0)` })
    .from(questionSets)
    .where(eq(questionSets.ownerId, userId));
  if ((cur?.n ?? 0) >= POLICY.QUESTION_SETS_MAX || (cur?.used ?? 0) + bytes > POLICY.QUESTION_SETS_TOTAL_MAX_BYTES)
    throw await noRoom(db, userId);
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
  const refs = mediaRefsOf(items);
  const uniqueIds = distinctFileIds(refs);
  const t = now();
  const db = createDb(env.UNICOU_DB);
  const mediaGuard = uniqueIds.length === 0 ? sql`TRUE` : allSetMediaValid(userId, uniqueIds);
  const insert =
    raw(sql`INSERT INTO question_sets (id, owner_id, title, items_json, item_count, bytes, created_at, updated_at, last_viewed_at)
    SELECT ${id}, ${userId}, ${title}, ${json}::jsonb, ${items.length}::int, ${bytes}::int,
           ${toIso(t)}::timestamptz, ${toIso(t)}::timestamptz, ${toIso(t)}::timestamptz
     WHERE ${hasRoom(userId, sql`${bytes}::int`)} AND ${mediaGuard}
    ON CONFLICT (id) DO NOTHING`);
  let res: unknown;
  let usable: { id: string }[] = [];
  if (uniqueIds.length === 0) {
    [, res] = await runBatch(db, [lockSets(userId), insert]);
  } else {
    const [, rows, writeRes] = await runBatch(db, [lockSets(userId), touchSetMedia(userId, uniqueIds, t), insert]);
    usable = rows as { id: string }[];
    res = writeRes;
  }
  if (writtenRows(res) === 0) {
    if (usable.length < uniqueIds.length) throw mediaValidationError(refs, usable);
    throw await noRoom(db, userId);
  }
  return { id, title, item_count: items.length, bytes, rev: 0, created_at: t, updated_at: t, clear_at: null };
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
  const refs = items === undefined ? [] : mediaRefsOf(items);
  const uniqueIds = distinctFileIds(refs);
  const db = createDb(env.UNICOU_DB);
  const update = db
    .update(questionSets)
    .set({
      ...(input.title === undefined ? {} : { title: input.title }),
      ...(stored === undefined ? {} : { itemsJson: sql`${stored.json}::jsonb`, bytes: stored.bytes, itemCount: items?.length ?? 0 }),
      rev: sql`${questionSets.rev} + 1`,
      updatedAt: new Date(now()),
      ...viewedNow(),
    })
    .where(
      and(
        owned(userId, id),
        eq(questionSets.rev, input.rev),
        // Never in the way of a set that does not grow, whatever the total (a merged account may be past it).
        stored === undefined
          ? undefined
          : sql`(${stored.bytes}::int <= ${questionSets.bytes} OR ${usedBytes(userId)} - ${questionSets.bytes} + ${stored.bytes}::int <= ${POLICY.QUESTION_SETS_TOTAL_MAX_BYTES})`,
        uniqueIds.length === 0 ? undefined : allSetMediaValid(userId, uniqueIds),
      ),
    )
    .returning(metaCols);
  let row: MetaRow | undefined;
  let usable: { id: string }[] = [];
  if (stored === undefined) {
    // A new title alone adds nothing: one statement, no lock.
    [row] = await update;
  } else if (uniqueIds.length === 0) {
    [row] = (await runBatch(db, [lockSets(userId), update]))[1];
  } else {
    const [, rows, updated] = await runBatch(db, [lockSets(userId), touchSetMedia(userId, uniqueIds, now()), update]);
    usable = rows as { id: string }[];
    [row] = updated;
  }
  if (row === undefined) {
    const [cur] = await db
      .select({ rev: questionSets.rev, used: usedBytes(userId) })
      .from(questionSets)
      .where(owned(userId, id))
      .limit(1);
    if (cur === undefined) throw new AppError('common.errNotFound');
    if (cur.rev === input.rev && usable.length < uniqueIds.length) throw mediaValidationError(refs, usable);
    if (cur.rev === input.rev && stored !== undefined) throw storageFull(cur.used);
    throw new AppError('common.errConflict', { extra: { current_rev: cur.rev } });
  }
  return { ...metaJson(row), ...(items === undefined ? {} : { items }) };
}

/** Times an append or its undo is tried again after another write got in between. */
const RACE_RETRIES = 3;

/**
 * Adds questions at the end without the caller sending the rest. The database joins the two lists itself, so an edit made at the same
 * time is never overwritten and no `rev` is asked for.
 */
export async function appendQuestionSetItems(
  env: Env,
  userId: string,
  id: string,
  input: readonly SetItemInput[],
): Promise<QuestionSetMeta & { item_ids: string[] }> {
  const added = withIds(input);
  const { json, bytes } = encode(added);
  const refs = mediaRefsOf(added);
  const uniqueIds = distinctFileIds(refs);
  const givenIds = input.flatMap((i) => (i.id === undefined ? [] : [i.id]));
  const db = createDb(env.UNICOU_DB);
  // The size of the joined list as `encode` would count it: `[a]` and `[b]` become `[a,b]`, one byte less than both.
  const nextBytes = sql<number>`(CASE WHEN ${questionSets.itemCount} = 0 THEN ${bytes}::int ELSE ${questionSets.bytes} + ${bytes - 1}::int END)`;
  const t = now();
  for (let attempt = 0; attempt <= RACE_RETRIES; attempt++) {
    const append = db
      .update(questionSets)
      .set({
        itemsJson: sql`${questionSets.itemsJson} || ${json}::jsonb`,
        itemCount: sql`${questionSets.itemCount} + ${added.length}::int`,
        bytes: nextBytes,
        rev: sql`${questionSets.rev} + 1`,
        updatedAt: new Date(t),
        ...viewedNow(),
      })
      .where(
        and(
          owned(userId, id),
          sql`${questionSets.itemCount} + ${added.length}::int <= ${POLICY.QUESTION_SET_ITEMS_MAX}`,
          sql`${nextBytes} <= ${POLICY.QUESTION_SET_MAX_BYTES}`,
          sql`${usedBytes(userId)} - ${questionSets.bytes} + ${nextBytes} <= ${POLICY.QUESTION_SETS_TOTAL_MAX_BYTES}`,
          uniqueIds.length === 0 ? undefined : allSetMediaValid(userId, uniqueIds),
          sql`NOT EXISTS (SELECT 1 FROM jsonb_array_elements(${questionSets.itemsJson}) AS e WHERE ${inList(sql`(e ->> 'id')`, givenIds)})`,
        ),
      )
      .returning(metaCols);
    let row: MetaRow | undefined;
    let usable: { id: string }[] = [];
    if (uniqueIds.length === 0) {
      [row] = (await runBatch(db, [lockSets(userId), append]))[1];
    } else {
      const [, rows, appended] = await runBatch(db, [lockSets(userId), touchSetMedia(userId, uniqueIds, t), append]);
      usable = rows as { id: string }[];
      [row] = appended;
    }
    if (row !== undefined) return { ...metaJson(row), item_ids: added.map((it) => it.id) };

    const [cur] = await db
      .select({ count: questionSets.itemCount, bytes: questionSets.bytes, items: questionSets.itemsJson, used: usedBytes(userId) })
      .from(questionSets)
      .where(owned(userId, id))
      .limit(1);
    if (cur === undefined) throw new AppError('common.errNotFound');
    if (usable.length < uniqueIds.length) throw mediaValidationError(refs, usable);
    const refused = (message: string) => new AppError('common.errValidation', { extra: { fields: { items: message } } });
    if (cur.items.some((it) => givenIds.includes(it.id))) throw refused('qset.validation.duplicateItem');
    if (cur.count + added.length > POLICY.QUESTION_SET_ITEMS_MAX) throw refused('qset.validation.tooManyItems');
    const next = cur.count === 0 ? bytes : cur.bytes + bytes - 1;
    if (next > POLICY.QUESTION_SET_MAX_BYTES)
      throw new AppError('common.errPayloadTooLarge', { extra: { max_bytes: POLICY.QUESTION_SET_MAX_BYTES } });
    if (cur.used - cur.bytes + next > POLICY.QUESTION_SETS_TOTAL_MAX_BYTES) throw storageFull(cur.used);
    // What refused it is gone again: another write made room in between.
  }
  throw new AppError('common.errConflict');
}

/** Removes these questions and no others; not found when none of them is there. The results of the others stay. */
export async function deleteQuestionSetItems(env: Env, userId: string, id: string, itemIds: readonly string[]): Promise<QuestionSetMeta> {
  const db = createDb(env.UNICOU_DB);
  const drop = new Set(itemIds);
  for (let attempt = 0; attempt <= RACE_RETRIES; attempt++) {
    const [cur] = await db
      .select({ items: questionSets.itemsJson, rev: questionSets.rev })
      .from(questionSets)
      .where(owned(userId, id))
      .limit(1);
    const kept = cur?.items.filter((it) => !drop.has(it.id));
    if (cur === undefined || kept === undefined || kept.length === cur.items.length) throw new AppError('common.errNotFound');
    const { json, bytes } = encode(kept);
    // Nothing is added: one statement, no lock. `rev` stands for the questions that were read.
    const [row] = await db
      .update(questionSets)
      .set({
        itemsJson: sql`${json}::jsonb`,
        itemCount: kept.length,
        bytes,
        rev: sql`${questionSets.rev} + 1`,
        updatedAt: new Date(now()),
        ...viewedNow(),
      })
      .where(and(owned(userId, id), eq(questionSets.rev, cur.rev)))
      .returning(metaCols);
    if (row !== undefined) return metaJson(row);
  }
  throw new AppError('common.errConflict');
}

export async function deleteQuestionSet(env: Env, userId: string, id: string): Promise<void> {
  const res = await createDb(env.UNICOU_DB).delete(questionSets).where(owned(userId, id));
  if (writtenRows(res) === 0) throw new AppError('common.errNotFound');
}

/**
 * The stored rounds with `add` on top and without `forget`, the newest QUESTION_SET_HISTORY_MAX. Worked out from the row being written, so
 * two devices saving at once both keep theirs; a round that is there already (a save sent again) stays as it is.
 */
function nextHistory(add: readonly PracticeRound[], forget: readonly string[]): SQL {
  const stored = sql`jsonb_array_elements(COALESCE(${questionSets.historyJson}, '[]'::jsonb))`;
  return sql`(SELECT COALESCE(jsonb_agg(h.e ORDER BY h.at DESC, h.id), '[]'::jsonb) FROM (
    SELECT x.e, (x.e->>'at')::bigint AS at, x.e->>'id' AS id FROM (
      SELECT o.e FROM ${stored} o(e)
      UNION ALL
      SELECT n.e FROM jsonb_array_elements(${JSON.stringify(add)}::jsonb) n(e)
       WHERE NOT EXISTS (SELECT 1 FROM ${stored} s(e) WHERE s.e->>'id' = n.e->>'id')
    ) x
    WHERE NOT ${JSON.stringify(forget)}::jsonb @> jsonb_build_array(x.e->>'id')
    ORDER BY at DESC, id LIMIT ${POLICY.QUESTION_SET_HISTORY_MAX}::int) h)`;
}

/**
 * Replaces the results, once at the end of a practice, and writes its rounds into the history (SDD §22.99). `rev` stays: practising
 * never conflicts with editing.
 */
export async function saveProgress(
  env: Env,
  userId: string,
  id: string,
  { items, sessions = [], forget_sessions: forget = [] }: z.output<typeof questionSetProgressBody>,
  via: PracticeRound['via'],
): Promise<void> {
  const res = await createDb(env.UNICOU_DB)
    .update(questionSets)
    .set({
      progressJson: sql`${JSON.stringify(items)}::jsonb`,
      ...(sessions.length + forget.length === 0
        ? {}
        : {
            historyJson: nextHistory(
              sessions.map((s) => ({ ...s, via })),
              forget,
            ),
          }),
      ...viewedNow(),
    })
    .where(owned(userId, id));
  if (writtenRows(res) === 0) throw new AppError('common.errNotFound');
}

// ── file import ─────────────────────────────────────────
/** The course import's parser and row checks. Chapters stay a label on the question: a set has no folders to create. */
function parseSetFile(bytes: Uint8Array, format: ImportFormat, locale: UiLocale): Parsed {
  const parsed = parseUpload(bytes, format, new Set(), locale);
  // A set has no field for the marking reference: its text goes with a warning, to be copied from there.
  const rows = parsed.preview.rows.map((q) => {
    if (q.teacher_note === undefined) return q;
    const { teacher_note, warnings = [], ...rest } = q;
    const cut = warnings.find((w) => w.code === 'noteCut');
    return { ...rest, warnings: [...warnings.filter((w) => w !== cut), { code: 'noteDropped', detail: cut?.detail ?? teacher_note }] };
  });
  return { ...parsed, preview: { ...parsed.preview, rows, new_folders: [] } };
}

/**
 * The rows without errors as questions of a set; `pictureId` gives the id for a picture in the file. A file's chapter and tags are cut
 * to what an edit accepts (QTI's come from package metadata the row checks do not cover), so a set that was imported can always be
 * sent back.
 */
function validItems({ preview, media, images }: Parsed, pictureId: (path: string) => string): SetItemInput[] {
  const idOf = (path: string | null | undefined) => (path != null && images.has(path) ? pictureId(path) : null);
  return preview.rows
    .filter((q) => q.errors.length === 0)
    .map((q) => {
      const pictures = media.get(q.row);
      return {
        type: q.type ?? 'text',
        prompt: q.prompt,
        media_file_id: idOf(pictures?.image),
        options: q.options.map((o, i) => ({
          label: o.label,
          media_file_id: idOf(pictures?.options[i]?.image),
          is_correct: o.is_correct,
          misconception: o.misconception,
        })),
        allow_other: q.allow_other,
        correct_text: null,
        tags: [...new Set(q.tags.map((t) => t.slice(0, POLICY.TAG_MAX_CHARS).trim()))].slice(0, POLICY.TAGS_MAX),
        chapter: q.folder?.slice(0, 50).trim() ?? null,
      };
    });
}

/** Writes nothing. */
export function previewSetFile(bytes: Uint8Array, format: ImportFormat, locale: UiLocale): ImportPreview {
  const parsed = parseSetFile(bytes, format, locale);
  const { preview } = parsed;
  // The size a create would refuse is refused here too: any id is as long as the real one.
  encode(withIds(validItems(parsed, () => uuidv7())));
  const checks = checkImport(preview.rows, []);
  return { ...preview, rows: preview.rows.map((r) => ({ ...r, checks: checks.get(r.row) ?? [] })) };
}

/**
 * A new set from a file, its pictures with it, or 422 with every bad row as in the course import (only a QTI package or bundle may
 * skip them).
 */
export async function createQuestionSetFromFile(
  env: Env,
  userId: string,
  title: string,
  file: { bytes: Uint8Array; format: ImportFormat },
  locale: UiLocale,
  skipInvalid: boolean,
): Promise<QuestionSetMeta & { skipped: number }> {
  const parsed = parseSetFile(file.bytes, file.format, locale);
  const { preview, images } = parsed;
  const skip = skipsInvalid(file.format) && skipInvalid && preview.valid_count > 0;
  if (preview.error_count > 0 && !skip)
    throw new AppError('qimport.errInvalidRows', {
      extra: { errors: preview.rows.flatMap((q) => q.errors.map((e) => ({ row: q.row, ...e }))) },
    });
  // One file for a picture however many questions show it.
  const pictures = new Map<string, NewPicture>();
  const input = validItems(parsed, (path) => {
    const known = pictures.get(path);
    if (known !== undefined) return known.id;
    const image = images.get(path) as QtiImage;
    const id = uuidv7();
    const name = path.slice(path.lastIndexOf('/') + 1).slice(0, 200);
    const body = () => Promise.resolve(image.bytes);
    pictures.set(path, { id, key: setMediaKey(userId, id), ct: image.type, size: image.bytes.byteLength, name, body });
    return id;
  });
  const skipped = preview.error_count;
  if (pictures.size === 0) return { ...(await createQuestionSet(env, userId, title, input)), skipped };

  const items = withIds(input);
  const { json, bytes } = encode(items);
  const db = createDb(env.UNICOU_DB);
  await assertSetRoom(db, userId, bytes);
  const id = uuidv7();
  return withPictures(env, userId, [...pictures.values()], async (arrived) => {
    const t = now();
    const at = toIso(t);
    const insert =
      raw(sql`INSERT INTO question_sets (id, owner_id, title, items_json, item_count, bytes, created_at, updated_at, last_viewed_at)
      SELECT ${id}, ${userId}, ${title}, ${json}::jsonb, ${items.length}::int, ${bytes}::int,
             ${at}::timestamptz, ${at}::timestamptz, ${at}::timestamptz
       WHERE ${hasRoom(userId, sql`${bytes}::int`)} AND ${picturesReady(arrived)}`);
    if (writtenRows(await insertWithPictures(db, userId, id, insert, arrived)) === 0) throw await noRoom(db, userId);
    return { id, title, item_count: items.length, bytes, rev: 0, created_at: t, updated_at: t, clear_at: null, skipped };
  });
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
    db
      .select({
        items: questionSets.itemsJson,
        id: questionSets.id,
        last_viewed_at: questionSets.lastViewedAt,
        clear_notified_at: questionSets.clearNotifiedAt,
      })
      .from(questionSets)
      .where(owned(userId, id)),
    db
      .select({ id: folders.id })
      .from(folders)
      .where(and(eq(folders.id, folderId ?? ''), eq(folders.courseId, courseId), isNull(folders.deletedAt))),
  ]);
  if (set === undefined) throw new AppError('common.errNotFound');
  const fields: Record<string, string> = {};
  const wanted = new Set(input.item_ids);
  const items = normalizeSetItems(set.items).filter((it) => wanted.has(it.id));
  if (items.length !== wanted.size) fields['item_ids'] = 'qset.validation.itemIds';
  if (folderId !== null && folder.length === 0) fields['folder_id'] = 'activities.validation.folderNotFound';
  if (Object.keys(fields).length > 0) throw new AppError('common.errValidation', { extra: { fields } });

  const mediaRefs: { id: string; purpose: 'item_media' | 'option_media' }[] = [];
  for (const it of items) {
    if (it.media_file_id !== null) mediaRefs.push({ id: it.media_file_id, purpose: 'item_media' });
    for (const o of it.options) {
      if (o.media_file_id !== null) mediaRefs.push({ id: o.media_file_id, purpose: 'option_media' });
    }
  }
  if (mediaRefs.length > 0) {
    // Refused before any picture is copied; the INSERTs check again.
    const [target] = await db
      .select({ have: capCount('activities', courseId) })
      .from(courses)
      .where(eq(courses.id, courseId));
    assertCap('activities', target?.have ?? 0, items.length);
  }
  const media = await copySetMediaToCourse(env, {
    ownerId: userId,
    targetCid: courseId,
    actorId: userId,
    refs: mediaRefs,
    field: 'item_ids',
  });
  const mapped = (purpose: 'item_media' | 'option_media', fid: string | null) =>
    fid === null ? null : (media.map.get(`${purpose}:${fid}`) ?? null);

  const written = questionInserts(
    db,
    { courseId, actorId: userId, status: input.status, t: now() },
    items.map((it) => ({
      type: it.type,
      prompt: it.prompt,
      folderId,
      tags: it.tags,
      allow_other: it.allow_other,
      mediaId: mapped('item_media', it.media_file_id),
      teacherNote: null,
      options: it.options.map((o) => ({ ...o, mediaId: mapped('option_media', o.media_file_id) })),
    })),
  );
  const commit = media.commit(db);
  try {
    await oneWrite(db, [
      ...written.stmts,
      ...(commit === null ? [] : [commit]),
      auditInsert(db, {
        actorId: userId,
        courseId,
        action: 'activity.import',
        targetType: 'course',
        targetId: courseId,
        details: {
          count: items.length,
          status: input.status,
          folders_created: 0,
          format: 'question_set',
          ...(media.map.size > 0 ? { files: media.map.size } : {}),
        },
        ...meta,
      }),
    ]);
  } catch (err) {
    await media.rollback();
    throw err;
  }
  await recordView(env, set);
  return {
    created: items.length,
    activity_ids: written.ids,
    status: input.status,
    text_keys_dropped: items.filter((it) => it.correct_text !== null).length,
  };
}
