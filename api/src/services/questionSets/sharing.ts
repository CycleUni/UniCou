/**
 * Sharing a personal question set by link (SDD §22.82). The owner turns it on and gets a random token; a signed-in person who has
 * it sees the questions (without the answers) and can save a copy of their own. The copy is independent from then on.
 *  - The token arrives in request bodies only, never in an address, so no URL, route name or log line holds it.
 *  - A wrong, replaced or turned-off link, an owner who is gone or banned, and a block in either direction give the same 404.
 */
import { and, eq, sql, type SQL } from 'drizzle-orm';
import { createDb, raw, runBatch, users, writtenRows } from '../../db';
import { questionSets } from '../../db/questionSets';
import type { Env } from '../../env';
import { randomToken } from '../../lib/crypto';
import { AppError } from '../../lib/errors';
import { uuidv7 } from '../../lib/ids';
import { now, toIso } from '../../lib/time';
import type { SetItem } from '../../schemas/questionSets';
import { reachable } from '../friends/friends';
import { hasRoom, lockSets, noRoom, owned, shareJson, type QuestionSetMeta, type ShareState } from './questionSets';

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
    .set(
      renew
        ? { shareToken: token, sharedAt: sql`${at}::timestamptz` }
        : {
            shareToken: sql`COALESCE(${questionSets.shareToken}, ${token})`,
            sharedAt: sql`CASE WHEN ${questionSets.shareToken} IS NULL THEN ${at}::timestamptz ELSE ${questionSets.sharedAt} END`,
          },
    )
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
  options: it.options.map((o) => ({ id: o.id, label: o.label })),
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
    })
    .from(questionSets)
    .innerJoin(users, eq(users.id, questionSets.ownerId))
    .where(openTo(viewer, token))
    .limit(1);
  if (row === undefined) throw new AppError('qset.errShareNotFound');
  // Their own link: the App goes to the set itself.
  if (row.owner_id === viewer) return { mine: true as const, id: row.id };
  return {
    mine: false as const,
    id: row.id,
    title: row.title,
    item_count: row.item_count,
    updated_at: row.updated_at.getTime(),
    owner: { id: row.owner_id, display_name: row.owner_name },
    items: row.items.map(withoutAnswers),
  };
}

/**
 * Saves a copy, answers included, in one statement under the person's lock: Postgres copies the questions, and the link, the block
 * and both limits are judged on what is there at that moment. Question ids stay: they are only unique within a set, and results are
 * kept per set. The owner's results are never read.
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
    raw(sql`INSERT INTO question_sets (id, owner_id, title, items_json, item_count, bytes, created_at, updated_at)
      SELECT ${id}, ${viewer}, question_sets.title, question_sets.items_json, question_sets.item_count, question_sets.bytes,
             ${at}::timestamptz, ${at}::timestamptz
        FROM question_sets JOIN users ON users.id = question_sets.owner_id
       WHERE ${open} AND ${hasRoom(viewer, sql`question_sets.bytes`)}
      RETURNING title, item_count, bytes`),
  ]);
  const [copy] = res as { title: string; item_count: number; bytes: number }[];
  if (copy !== undefined) return { id, ...copy, rev: 0, created_at: t, updated_at: t };
  const [source] = await db
    .select({ id: questionSets.id })
    .from(questionSets)
    .innerJoin(users, eq(users.id, questionSets.ownerId))
    .where(open)
    .limit(1);
  throw source === undefined ? new AppError('qset.errShareNotFound') : await noRoom(db, viewer);
}
