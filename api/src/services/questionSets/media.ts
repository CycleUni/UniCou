/**
 * Helpers for pictures referenced by personal question sets (SDD §22.95). Kept apart from questionSets.ts and
 * uploads.ts so both services share the same SQL predicates and reference checks without a circular import.
 */
import { sql, type SQL, type SQLWrapper } from 'drizzle-orm';
import { files, raw, type Statement } from '../../db';
import { AppError } from '../../lib/errors';
import { POLICY } from '../../lib/policy';
import { inList } from '../../lib/sql';
import { DAY } from '../../lib/time';
import type { SetItem, SetItemInput } from '../../schemas/questionSets';

export interface MediaRef {
  field: string;
  id: string;
}

/** Ensures old rows stored before migration 0024 answer `media_file_id: null` on every item and option. */
export function normalizeSetItems(items: readonly SetItem[]): SetItem[] {
  return items.map((it) => ({
    ...it,
    media_file_id: it.media_file_id ?? null,
    options: it.options.map((o) => ({
      ...o,
      media_file_id: o.media_file_id ?? null,
    })),
  }));
}

/** Every non-null `media_file_id` in `items` with its exact validation field path. */
export function mediaRefsOf(items: readonly Pick<SetItemInput, 'media_file_id' | 'options'>[]): MediaRef[] {
  const refs: MediaRef[] = [];
  items.forEach((it, i) => {
    if (it.media_file_id) refs.push({ field: `items.${i}.media_file_id`, id: it.media_file_id });
    it.options.forEach((o, j) => {
      if (o.media_file_id) refs.push({ field: `items.${i}.options.${j}.media_file_id`, id: o.media_file_id });
    });
  });
  return refs;
}

export const distinctFileIds = (refs: readonly MediaRef[]): string[] => [...new Set(refs.map((r) => r.id))];

/**
 * First statement of a batch that adds questions or their pictures: such writes of one person take turns, and each statement after
 * the lock sees what the one before committed, so the counts and sums in it are exact.
 */
export const lockSets = (userId: string): Statement =>
  raw(sql`SELECT pg_advisory_xact_lock(hashtextextended(${`question-sets:${userId}`}::text, 0))`);

/**
 * In the transaction of every write that names pictures: returns the ids of the usable ones, and moves `committed_at` to now where the
 * cleanup could look at the file within a day. It looks at old files only, and an UPDATE (unlike FOR SHARE) makes a cleanup that
 * waited for the row look at that again. The others are left alone, so saving one question does not write every picture of the set.
 */
export function touchSetMedia(userId: string, ids: readonly string[], t: number): Statement {
  const soon = t - POLICY.UNREFERENCED_FILE_TTL + DAY;
  const usable = sql`f.owner_id = ${userId} AND f.purpose = 'set_media' AND f.status = 'committed'`;
  // `old` is joined, not asked again of the row: one the cleanup has just moved itself still counts as usable.
  return raw(sql`WITH named AS MATERIALIZED (SELECT f.id, f.committed_at < ${soon}::bigint AS old FROM files f WHERE ${inList(sql`f.id`, ids)} AND ${usable}),
    touched AS (UPDATE files f SET committed_at = GREATEST(f.committed_at, ${t}::bigint)
      FROM named WHERE named.old AND f.id = named.id AND ${usable} RETURNING f.id)
    SELECT id FROM touched UNION ALL SELECT id FROM named WHERE NOT old`);
}

/** SQL guard: every id in `ids` is a committed `set_media` file owned by `userId`. */
export function allSetMediaValid(userId: string, ids: readonly string[]): SQL {
  return sql`(SELECT COUNT(*) FROM ${files} f
    WHERE ${inList(sql`f.id`, ids)}
      AND f.owner_id = ${userId}
      AND f.purpose = 'set_media'
      AND f.status = 'committed') = ${ids.length}::bigint`;
}

/** Names every field whose picture was not among the `usable` ones, as the course editor does. */
export function mediaValidationError(refs: readonly MediaRef[], usable: readonly { id: string }[]): AppError {
  const valid = new Set(usable.map((r) => r.id));
  const fields: Record<string, string> = {};
  for (const r of refs) if (!valid.has(r.id)) fields[r.field] = 'activities.validation.mediaNotUsable';
  return new AppError('common.errValidation', { extra: { fields } });
}

/** True in SQL when `itemsJson` names `fileId` on any question or option. */
export function setReferencesFile(itemsJson: SQLWrapper, fileId: SQLWrapper): SQL {
  return sql`(${itemsJson} @> jsonb_build_array(jsonb_build_object('media_file_id', ${fileId}))
    OR ${itemsJson} @> jsonb_build_array(jsonb_build_object('options', jsonb_build_array(jsonb_build_object('media_file_id', ${fileId})))))`;
}

/** The file ids of every picture in `itemsJson`, in a column named `id` (NULL where there is none), as a FROM item. */
export const setFileIds = (itemsJson: SQLWrapper): SQL => sql`(
    SELECT jsonb_path_query(${itemsJson}, '$[*].media_file_id') #>> '{}' AS id
    UNION ALL SELECT jsonb_path_query(${itemsJson}, '$[*].options[*].media_file_id') #>> '{}')`;

/**
 * A column: JSON list (as text) of the pictures of the set in the query that can be shown, which are its owner's own only, whatever ids
 * the questions name.
 */
export const usablePictures = sql<string>`(SELECT COALESCE(json_agg(f.id), '[]'::json)::text FROM files f
   WHERE f.id IN (SELECT p.id FROM ${setFileIds(sql`question_sets.items_json`)} AS p)
     AND f.owner_id = question_sets.owner_id AND f.purpose = 'set_media' AND f.status = 'committed')`;

/** True in SQL when any question or option in `itemsJson` has a picture. */
export const setHasMedia = (itemsJson: SQLWrapper): SQL =>
  sql`EXISTS (SELECT 1 FROM ${setFileIds(itemsJson)} AS pictures WHERE pictures.id IS NOT NULL)`;
