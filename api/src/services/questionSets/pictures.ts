/**
 * New pictures that arrive together with a new set (SDD §22.95): out of a QTI package, or copied from a shared set. Their rows are
 * `pending` until the statement right after the set's INSERT commits them, so there is never a set without its pictures or the
 * other way round.
 */
import { sql, type SQL } from 'drizzle-orm';
import { raw, runBatch, type Database, type Statement } from '../../db';
import type { Env } from '../../env';
import { forEachLimit } from '../../lib/concurrency';
import { inList } from '../../lib/sql';
import { now } from '../../lib/time';
import { POLICY } from '../../lib/policy';
import type { SetItem } from '../../schemas/questionSets';
import { downloadUrlFor, dropPendingFiles, insertPendingSetMedia, type PendingSetMediaSpec } from '../files/uploads';
import { distinctFileIds, lockSets, mediaRefsOf } from './media';

export interface NewPicture extends PendingSetMediaSpec {
  /** What to store; null = the original is gone, and the set goes without it. */
  body: () => Promise<ReadableStream | Uint8Array | null>;
}

export interface PictureUrls {
  expires_in: number;
  urls: Record<string, string>;
}

/**
 * The addresses of the first pictures of a set `viewer` may see, so that showing it does not take a request for each. `usable`: the
 * column `usablePictures`, read together with the set.
 */
export async function pictureUrls(env: Env, viewer: string, items: readonly SetItem[], usable: string): Promise<PictureUrls> {
  const may = new Set(JSON.parse(usable) as string[]);
  const ids = distinctFileIds(mediaRefsOf(items)).filter((id) => may.has(id));
  const entries = await Promise.all(
    ids.slice(0, POLICY.QUESTION_SET_PICTURE_URLS).map(async (id) => [id, (await downloadUrlFor(env, viewer, id)).url] as const),
  );
  return { expires_in: POLICY.DOWNLOAD_TOKEN_TTL / 1000, urls: Object.fromEntries(entries) };
}

export const setMediaKey = (userId: string, id: string) => `u/${userId}/set_media/${id}`;

/** Pictures at a time: a copy holds two connections (reading and writing), the database one, and a Worker may have six open. */
const AT_ONCE = 2;

/**
 * Stores the pictures under the person's quota and then calls `write` with the ids that arrived. When anything fails, `write`
 * included, nothing of them stays.
 */
export async function withPictures<T>(
  env: Env,
  userId: string,
  pictures: readonly NewPicture[],
  write: (arrived: ReadonlySet<string>) => Promise<T>,
): Promise<T> {
  await insertPendingSetMedia(
    env,
    userId,
    pictures.map(({ body: _, ...spec }) => spec),
    now(),
    false,
  );
  const ids = pictures.map((p) => p.id);
  const arrived = new Set<string>();
  const failures: unknown[] = [];
  try {
    await forEachLimit(pictures, AT_ONCE, async (p) => {
      if (failures.length > 0) return;
      try {
        const body = await p.body();
        if (body === null) return;
        await env.UNICOU_R2_FILES.put(p.key, body, { httpMetadata: { contentType: p.ct } });
        arrived.add(p.id);
      } catch (e) {
        failures.push(e);
      }
    });
    if (failures.length > 0) throw failures[0];
    const result = await write(arrived);
    if (arrived.size < ids.length)
      await dropPendingFiles(
        env,
        ids.filter((id) => !arrived.has(id)),
      );
    return result;
  } catch (e) {
    await dropPendingFiles(env, ids);
    throw e;
  }
}

/**
 * The set's INSERT (one that writes nothing when it is refused, and must keep to `picturesReady`) together with the commit of its
 * pictures. The INSERT's result.
 */
export async function insertWithPictures(
  db: Database,
  userId: string,
  setId: string,
  insert: Statement,
  pictures: ReadonlySet<string>,
): Promise<unknown> {
  const [, inserted] = await runBatch(db, [
    lockSets(userId),
    insert,
    raw(sql`UPDATE files SET status = 'committed', committed_at = ${now()}::bigint
     WHERE ${inList(sql`id`, [...pictures])} AND status = 'pending' AND EXISTS (SELECT 1 FROM question_sets s WHERE s.id = ${setId})`),
  ]);
  return inserted;
}

/** For that INSERT's WHERE: none of the pictures was taken away meanwhile (the account was deleted). */
export const picturesReady = (pictures: ReadonlySet<string>): SQL =>
  sql`(SELECT COUNT(*) FROM files f WHERE ${inList(sql`f.id`, [...pictures])} AND f.status = 'pending') = ${pictures.size}::bigint`;
