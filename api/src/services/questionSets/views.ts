/**
 * When a question set was last used (SDD §22.97): the owner opens or changes it, practises it or copies from it, or somebody else opens
 * or saves it behind its link. A student's set nobody uses for a year is cleared (jobs/questionSetExpiry.ts), so a view that
 * is not written down can cost somebody their questions.
 */
import { and, eq, sql, type SQL } from 'drizzle-orm';
import { getContext } from 'hono/context-storage';
import { createDb, withDb, writtenRows } from '../../db';
import { questionSets } from '../../db/questionSets';
import type { AppEnv, Env } from '../../env';
import { log } from '../../lib/log';
import { DAY, now, toIso } from '../../lib/time';

/** For the SET of a write to the set that is a view as well. */
export const viewedNow = () => ({ lastViewedAt: new Date(now()), clearNotifiedAt: null });

/** Worth writing down: the last view on record is a day old, or a notice is pending. */
export const viewDue = (t: number): SQL =>
  sql`(${questionSets.lastViewedAt} <= ${toIso(t - DAY)}::timestamptz OR ${questionSets.clearNotifiedAt} IS NOT NULL)`;

export interface Seen {
  id: string;
  last_viewed_at: Date;
  clear_notified_at: Date | null;
}

/** False when the set is not there (or, with `when`, needs nothing). */
async function write(env: Env, id: string, when?: SQL): Promise<boolean> {
  const res = await createDb(env.UNICOU_DB)
    .update(questionSets)
    .set(viewedNow())
    .where(and(eq(questionSets.id, id), when));
  return writtenRows(res) > 0;
}

const failed = (e: unknown) => {
  log('error', { msg: 'question_sets.view_failed', err: e instanceof Error ? e.message : String(e) });
};

/**
 * Records a view of a set that was just read; `rev` and `updated_at` stay. At most once a day, after the answer. Only while a notice
 * is pending is it written before the answer: that write decides between this view and the deletion. False: the set has just been
 * deleted, so the caller must not show it. Never throws.
 */
export async function recordView(env: Env, seen: Seen): Promise<boolean> {
  const t = now();
  if (seen.clear_notified_at !== null) {
    try {
      return await write(env, seen.id);
    } catch (e) {
      failed(e); // Once more below.
    }
  } else if (seen.last_viewed_at.getTime() > t - DAY) return true;
  // A client of its own: the request's is closed with the response.
  const later = withDb(undefined, () => write(env, seen.id, viewDue(t))).catch(failed);
  try {
    getContext<AppEnv>().executionCtx.waitUntil(later);
  } catch {
    await later; // Outside a request.
  }
  return true;
}
