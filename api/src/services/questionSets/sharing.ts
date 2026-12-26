/**
 * Sharing a personal question set by link (SDD §22.82). The owner turns it on and gets a random token; a signed-in person who has
 * it sees the questions (without the answers) and can save a copy of their own. The copy is independent from then on.
 *  - The token arrives in request bodies only, never in an address, so no URL, route name or log line holds it.
 *  - A wrong, replaced or turned-off link, an owner who is gone or banned, and a block in either direction give the same 404.
 */
import { and, eq, sql, type SQL } from 'drizzle-orm';
import { createDb, files, raw, runBatch, users, writtenRows } from '../../db';
import { questionSets } from '../../db/questionSets';
import type { Env } from '../../env';
import { limitReached } from '../../lib/caps';
import { randomToken } from '../../lib/crypto';
import { AppError } from '../../lib/errors';
import { uuidv7 } from '../../lib/ids';
import { POLICY } from '../../lib/policy';
import { inList } from '../../lib/sql';
import { now, toIso } from '../../lib/time';
import type { SetItem } from '../../schemas/questionSets';
import { downloadUrlFor } from '../files/uploads';
import { reachable } from '../friends/friends';
import { distinctFileIds, lockSets, mediaRefsOf, normalizeSetItems, setHasMedia, setReferencesFile, usablePictures } from './media';
import { insertWithPictures, picturesReady, pictureUrls, setMediaKey, withPictures, type NewPicture } from './pictures';
import { recordView, viewDue, viewedNow } from './views';
import { assertSetRoom, encode, hasRoom, noRoom, owned, shareJson, type QuestionSetMeta, type ShareState } from './questionSets';

/** 32 random bytes as base64url. */
const SHARE_TOKEN = /^[A-Za-z0-9_-]{43}$/;

// ── the owner's switch ──────────────────────────────────
/**
 * Turns sharing on and answers the link's token. Already on: the same link again (a repeated tap must not end the one just shown),
 * unless `renew` asks for a new one. Neither `rev` nor `updated_at` moves: sharing is not an edit.
 */
export async function shareQuestionSet(env: Env, userId: string, id: string, renew: boolean): Promise<ShareState> {
  const token = randomToken();
  const at = toIso(now());
  const [row] = await createDb(env.UNICOU_DB)
    .update(questionSets)
    .set({
      ...(renew
        ? { shareToken: token, sharedAt: sql`${at}::timestamptz` }
        : {
            shareToken: sql`COALESCE(${questionSets.shareToken}, ${token})`,
            sharedAt: sql`CASE WHEN ${questionSets.shareToken} IS NULL THEN ${at}::timestamptz ELSE ${questionSets.sharedAt} END`,
          }),
      ...viewedNow(),
    })
    .where(owned(userId, id))
    .returning({ token: questionSets.shareToken, at: questionSets.sharedAt });
  const share = row && shareJson(row.token, row.at);
  if (!share) throw new AppError('common.errNotFound');
  return share;
}

/** Idempotent: the link stops working at once; copies people saved are theirs. */
export async function unshareQuestionSet(env: Env, userId: string, id: string): Promise<void> {
  const res = await createDb(env.UNICOU_DB).update(questionSets).set({ shareToken: null }).where(owned(userId, id));
  if (writtenRows(res) === 0) throw new AppError('common.errNotFound');
}

// ── behind the link ─────────────────────────────────────
/** The set (joined with its owner in `users`) this token opens for [viewer]. */
const openTo = (viewer: string, token: string): SQL | undefined =>
  and(
    eq(questionSets.shareToken, token),
    reachable,
    sql`NOT EXISTS (SELECT 1 FROM user_blocks b WHERE (b.blocker_id = ${users.id} AND b.blocked_id = ${viewer})
      OR (b.blocker_id = ${viewer} AND b.blocked_id = ${users.id}))`,
  );

/** A question before it is saved: no answers, so looking first does not spoil the practice. */
const withoutAnswers = (it: SetItem) => ({
  id: it.id,
  type: it.type,
  prompt: it.prompt,
  media_file_id: it.media_file_id,
  options: it.options.map((o) => ({ id: o.id, label: o.label, media_file_id: o.media_file_id })),
  allow_other: it.allow_other,
  tags: it.tags,
  chapter: it.chapter,
  has_answer: it.correct_text !== null || it.options.some((o) => o.is_correct),
});

export async function openSharedSet(env: Env, viewer: string, token: string) {
  if (!SHARE_TOKEN.test(token)) throw new AppError('qset.errShareNotFound');
  const [row] = await createDb(env.UNICOU_DB)
    .select({
      id: questionSets.id,
      title: questionSets.title,
      item_count: questionSets.itemCount,
      updated_at: questionSets.updatedAt,
      items: questionSets.itemsJson,
      owner_id: users.id,
      owner_name: users.displayName,
      pictures: usablePictures,
      last_viewed_at: questionSets.lastViewedAt,
      clear_notified_at: questionSets.clearNotifiedAt,
    })
    .from(questionSets)
    .innerJoin(users, eq(users.id, questionSets.ownerId))
    .where(openTo(viewer, token))
    .limit(1);
  if (row === undefined || !(await recordView(env, row))) throw new AppError('qset.errShareNotFound');
  // Their own link: the App goes to the set itself.
  if (row.owner_id === viewer) return { mine: true as const, id: row.id };
  const items = normalizeSetItems(row.items);
  return {
    mine: false as const,
    id: row.id,
    title: row.title,
    item_count: row.item_count,
    updated_at: row.updated_at.getTime(),
    owner: { id: row.owner_id, display_name: row.owner_name },
    items: items.map(withoutAnswers),
    pictures: await pictureUrls(env, viewer, items, row.pictures),
  };
}

/**
 * Where to load a picture of the set behind the link. Not in that set, not the owner's or not there at all: the same 404 as a wrong
 * link, so ids cannot be tried out.
 */
export async function sharedSetPicture(
  env: Env,
  viewer: string,
  token: string,
  fileId: string,
): Promise<{ url: string; expires_in: number }> {
  if (!SHARE_TOKEN.test(token)) throw new AppError('qset.errShareNotFound');
  const [row] = await createDb(env.UNICOU_DB)
    .select({ id: files.id })
    .from(questionSets)
    .innerJoin(users, eq(users.id, questionSets.ownerId))
    .innerJoin(
      files,
      and(eq(files.id, fileId), eq(files.ownerId, questionSets.ownerId), eq(files.purpose, 'set_media'), eq(files.status, 'committed')),
    )
    .where(and(openTo(viewer, token), setReferencesFile(questionSets.itemsJson, files.id)))
    .limit(1);
  if (row === undefined) throw new AppError('qset.errShareNotFound');
  return downloadUrlFor(env, viewer, row.id);
}

/**
 * Saves a copy, answers included. Without pictures it is one statement under the viewer's lock. Pictures are copied to files of the
 * viewer, so nothing the owner does later reaches them; a set edited while they were being copied is a conflict, not a mix.
 */
export async function saveSharedSet(env: Env, viewer: string, token: string): Promise<QuestionSetMeta> {
  if (!SHARE_TOKEN.test(token)) throw new AppError('qset.errShareNotFound');
  const db = createDb(env.UNICOU_DB);
  const id = uuidv7();
  const t = now();
  const at = toIso(t);
  const open = sql`${openTo(viewer, token)} AND ${questionSets.ownerId} <> ${viewer}`;
  const [, res] = await runBatch(db, [
    lockSets(viewer),
    // `seen`: the original was viewed if there is a copy now. In the same statement, because this path never reads it.
    raw(sql`WITH copy AS (
        INSERT INTO question_sets (id, owner_id, title, items_json, item_count, bytes, created_at, updated_at, last_viewed_at)
        SELECT ${id}, ${viewer}, question_sets.title, question_sets.items_json, question_sets.item_count, question_sets.bytes,
               ${at}::timestamptz, ${at}::timestamptz, ${at}::timestamptz
          FROM question_sets JOIN users ON users.id = question_sets.owner_id
         WHERE ${open} AND NOT ${setHasMedia(questionSets.itemsJson)} AND ${hasRoom(viewer, sql`question_sets.bytes`)}
        RETURNING title, item_count, bytes),
      seen AS (
        UPDATE question_sets SET last_viewed_at = ${at}::timestamptz, clear_notified_at = NULL
         WHERE share_token = ${token} AND ${viewDue(t)} AND EXISTS (SELECT 1 FROM copy))
      SELECT title, item_count, bytes FROM copy`),
  ]);
  const [copy] = res as { title: string; item_count: number; bytes: number }[];
  if (copy !== undefined) return { id, ...copy, rev: 0, created_at: t, updated_at: t, clear_at: null };

  const [source] = await db
    .select({
      id: questionSets.id,
      owner_id: questionSets.ownerId,
      title: questionSets.title,
      items: questionSets.itemsJson,
      bytes: questionSets.bytes,
      rev: questionSets.rev,
      last_viewed_at: questionSets.lastViewedAt,
      clear_notified_at: questionSets.clearNotifiedAt,
    })
    .from(questionSets)
    .innerJoin(users, eq(users.id, questionSets.ownerId))
    .where(open)
    .limit(1);
  if (source === undefined) throw new AppError('qset.errShareNotFound');

  const normalized = normalizeSetItems(source.items);
  const fileIds = distinctFileIds(mediaRefsOf(normalized));
  if (fileIds.length === 0) throw await noRoom(db, viewer);

  await assertSetRoom(db, viewer, source.bytes);
  // The owner's own pictures only, whatever ids the questions name.
  const originals = await db
    .select({ id: files.id, r2_key: files.r2Key, ct: files.contentType, size: files.sizeBytes, name: files.originalName })
    .from(files)
    .where(
      and(inList(files.id, fileIds), eq(files.ownerId, source.owner_id), eq(files.purpose, 'set_media'), eq(files.status, 'committed')),
    );
  // Every picture is a read and a write of the bucket in this one request.
  if (originals.length > POLICY.COPY_MEDIA_FILES_MAX) throw limitReached('set_media_files', POLICY.COPY_MEDIA_FILES_MAX);
  const copyOf = new Map<string, string>();
  const pictures = originals.map(({ id: original, r2_key, ...f }): NewPicture => {
    const copyId = uuidv7();
    copyOf.set(original, copyId);
    const body = async () => (await env.UNICOU_R2_FILES.get(r2_key))?.body ?? null;
    return { ...f, id: copyId, key: setMediaKey(viewer, copyId), body };
  });

  return withPictures(env, viewer, pictures, async (arrived) => {
    const copied = (original: string | null) => {
      const copyId = original === null ? undefined : copyOf.get(original);
      return copyId !== undefined && arrived.has(copyId) ? copyId : null;
    };
    const items = normalized.map((it) => ({
      ...it,
      media_file_id: copied(it.media_file_id),
      options: it.options.map((o) => ({ ...o, media_file_id: copied(o.media_file_id) })),
    }));
    const { json, bytes } = encode(items);
    // Still the set that was read: not edited (`rev`), and the link still open.
    const insert =
      raw(sql`INSERT INTO question_sets (id, owner_id, title, items_json, item_count, bytes, created_at, updated_at, last_viewed_at)
      SELECT ${id}, ${viewer}, question_sets.title, ${json}::jsonb, ${items.length}::int, ${bytes}::int,
             ${at}::timestamptz, ${at}::timestamptz, ${at}::timestamptz
        FROM question_sets JOIN users ON users.id = question_sets.owner_id
       WHERE ${open} AND question_sets.id = ${source.id} AND question_sets.rev = ${source.rev}
         AND ${hasRoom(viewer, sql`${bytes}::int`)} AND ${picturesReady(arrived)}`);
    if (writtenRows(await insertWithPictures(db, viewer, id, insert, arrived)) > 0) {
      await recordView(env, source);
      return { id, title: source.title, item_count: items.length, bytes, rev: 0, created_at: t, updated_at: t, clear_at: null };
    }
    const [cur] = await db
      .select({ id: questionSets.id, rev: questionSets.rev })
      .from(questionSets)
      .innerJoin(users, eq(users.id, questionSets.ownerId))
      .where(open)
      .limit(1);
    if (cur === undefined) throw new AppError('qset.errShareNotFound');
    if (cur.id !== source.id || cur.rev !== source.rev) throw new AppError('common.errConflict');
    throw await noRoom(db, viewer);
  });
}
