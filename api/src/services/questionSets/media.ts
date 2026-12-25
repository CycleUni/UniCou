/**
 * Helpers for pictures referenced by personal question sets (SDD §22.95). Kept apart from questionSets.ts and
 * uploads.ts so both services share the same SQL predicates and reference checks without a circular import.
 */
import { sql, type SQL, type SQLWrapper } from 'drizzle-orm';
import { files, raw, type Statement } from '../../db';
import { AppError } from '../../lib/errors';
import { inList } from '../../lib/sql';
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
 * In the transaction of every write that names pictures: moves the usable ones' `committed_at` to now, returning their ids. The
 * cleanup looks at old files only, and an UPDATE (unlike FOR SHARE) makes a cleanup that waited for the row look at that again.
 */
export function touchSetMedia(userId: string, ids: readonly string[], t: number): Statement {
  return raw(sql`UPDATE files SET committed_at = GREATEST(committed_at, ${t}::bigint)
   WHERE ${inList(sql`id`, ids)} AND owner_id = ${userId} AND purpose = 'set_media' AND status = 'committed'
  RETURNING id`);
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

/** True in SQL when any question or option in `itemsJson` has a picture. */
export const setHasMedia = (itemsJson: SQLWrapper): SQL =>
  sql`EXISTS (SELECT 1 FROM ${setFileIds(itemsJson)} AS pictures WHERE pictures.id IS NOT NULL)`;
