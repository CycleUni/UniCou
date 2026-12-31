/**
 * A guest's answers leaving the guest: claimed by the account of the person who typed them (POST /me/guest-claims), or removed
 * once nobody claimed them in time (jobs/cleanup.ts). Only closed (settled) activities: while one is live its answers are in the
 * course's Durable Object, so they are left for later.
 */
import { sql, type SQL } from 'drizzle-orm';
import { createDb, raw, runBatch, type Statement } from '../../db';
import type { Env } from '../../env';
import { sha256Hex } from '../../lib/crypto';
import { POLICY } from '../../lib/policy';
import { inList } from '../../lib/sql';
import { now } from '../../lib/time';
import { LIVE } from '../activities/activities';

/** `a.status` holds answers outside the database. */
export const stillLive = sql`a.status IN (${sql.join(
  LIVE.map((s) => sql`${s}`),
  sql`, `,
)})`;

/** Removes the submissions [papers] selects (by id), their answers, and what the settled activity counted of them. */
export function dropGuestPapers(papers: SQL): Statement {
  return raw(sql`
    WITH losers AS MATERIALIZED (${papers}),
      dr AS (DELETE FROM responses WHERE submission_id IN (SELECT id FROM losers) RETURNING activity_id, run_no),
      ds AS (DELETE FROM submissions WHERE id IN (SELECT id FROM losers) RETURNING activity_id, run_no)
    UPDATE activities SET
      response_count = response_count - (SELECT COUNT(*) FROM dr WHERE dr.activity_id = activities.id AND dr.run_no = activities.run_no),
      submission_count = submission_count - (SELECT COUNT(*) FROM ds WHERE ds.activity_id = activities.id AND ds.run_no = activities.run_no)
    WHERE id IN (SELECT activity_id FROM ds)`);
}

/** Cached results of the courses of the guests [guestIds] selects are read again. */
export const bumpGuestCourses = (guestIds: SQL): Statement =>
  raw(sql`
    UPDATE courses SET stats_rev = stats_rev + 1
     WHERE id IN (SELECT a.course_id FROM guests gu JOIN activities a ON a.id = gu.activity_id WHERE gu.id IN (${guestIds}))`);

/** The guests [guestIds] selects, and their synthetic accounts (the e-mail pattern is a second guard). */
export const deleteGuests = (guestIds: SQL): Statement =>
  raw(sql`
    WITH d AS (DELETE FROM guests WHERE id IN (${guestIds}) RETURNING id)
    DELETE FROM users WHERE id IN (SELECT id FROM d) AND email LIKE 'guest-%@guest.invalid'`);

/**
 * What became of each token: `claimed` (its answers are the account's, or the account had answered and keeps its own),
 * `pending` (the question is still running: claim again later), `staff` (the account teaches that course: nothing moves),
 * `gone` (no such guest: claimed before, expired or deleted).
 */
export type ClaimStatus = 'claimed' | 'pending' | 'staff' | 'gone';

/** POST /me/guest-claims: the token is the only proof; nothing is matched by name. One transaction. */
export async function claimGuests(env: Env, userId: string, tokens: readonly string[]): Promise<{ results: ClaimStatus[] }> {
  const hashes = await Promise.all(tokens.map((t) => sha256Hex(t)));
  const held = inList(sql`gu.token_hash`, hashes);
  const fresh = sql`gu.created_at > ${now() - POLICY.GUEST_RETENTION}`;
  const teaches = sql`EXISTS (SELECT 1 FROM course_members m
    WHERE m.course_id = a.course_id AND m.user_id = ${userId} AND m.status = 'active' AND m.course_role IN ('owner', 'ta'))`;
  /** The guests whose answers move now. */
  const moving = sql`SELECT gu.id FROM guests gu JOIN activities a ON a.id = gu.activity_id
    WHERE ${held} AND ${fresh} AND NOT ${stillLive} AND NOT ${teaches}`;
  const key = `u:${userId}`;
  const db = createDb(env.UNICOU_DB);
  const [found] = await runBatch(db, [
    // Locks the guests (another account's claim of the same token waits, then finds none) and their activities (no reopen meanwhile).
    raw(sql`
      SELECT gu.token_hash, (${stillLive}) AS live, (${teaches}) AS staff
        FROM guests gu JOIN activities a ON a.id = gu.activity_id
       WHERE ${held} AND ${fresh}
         FOR UPDATE OF gu, a`),
    // The account's own answer stays; of two guest answers to one question, the first.
    dropGuestPapers(sql`
      SELECT s.id FROM submissions s WHERE s.user_id IN (${moving}) AND EXISTS (
        SELECT 1 FROM submissions o WHERE o.activity_id = s.activity_id AND o.run_no = s.run_no
           AND (o.respondent_key = ${key} OR (o.user_id IN (${moving}) AND o.id < s.id)))`),
    raw(sql`UPDATE submissions SET user_id = ${userId}, respondent_key = ${key} WHERE user_id IN (${moving})`),
    raw(sql`UPDATE responses SET user_id = ${userId}, respondent_key = ${key}, from_guest = 1 WHERE user_id IN (${moving})`),
    bumpGuestCourses(moving),
    deleteGuests(moving),
  ]);
  const byHash = new Map((found as { token_hash: string; live: boolean; staff: boolean }[]).map((r) => [r.token_hash, r]));
  return {
    results: hashes.map((h): ClaimStatus => {
      const r = byHash.get(h);
      return r === undefined ? 'gone' : r.staff ? 'staff' : r.live ? 'pending' : 'claimed';
    }),
  };
}
