/**
 * Daily (cron `0 23 * * *`, 07:00 Taipei; SDD §22.97): question sets of students nobody has viewed for QUESTION_SET_UNUSED_AFTER. Their
 * owner is told once, and QUESTION_SET_CLEAR_GRACE later the ones still not viewed are deleted. This deletes people's own work, so:
 *  - the notice's time is written in one statement with its row in the inbox: a set is never deleted without the notice;
 *  - the DELETE checks every condition again on the row it deletes, also after waiting for a view that holds that row;
 *  - only accounts that are students and can sign in: for all others a pending notice is dropped, and the time starts over.
 * Its pictures are then in no set any more, and the daily file cleanup removes them (services/files/uploads.ts).
 */
import { sql, type SQL } from 'drizzle-orm';
import { createDb, rowsOf, writtenRows, type Database } from '../db';
import type { Env } from '../env';
import { log } from '../lib/log';
import { POLICY } from '../lib/policy';
import { inList } from '../lib/sql';
import { DAY, now, toIso } from '../lib/time';
import { notifyWith } from '../services/notify/inbox';

/** People told per round: each is a few statements and a queue message. */
const PEOPLE_PER_ROUND = 25;
const MAX_ROUNDS = 20;

export interface QuestionSetExpiryReport {
  /** Pending notices of accounts that are no longer students, or cannot sign in. */
  dropped: number;
  cleared: number;
  people: number;
  noticed: number;
  /** People whose notice could not be written: nothing changed for them, and the next run tries again. */
  failed: number;
  /** More is left for tomorrow. */
  backlog: boolean;
}

const ago = (t: number, ms: number): SQL => sql`${toIso(t - ms)}::timestamptz`;

/** The owner of set `q` is a student who can sign in. */
const studentOwner = (q: SQL): SQL => sql`EXISTS (SELECT 1 FROM users u WHERE u.id = ${q}.owner_id
  AND u.role = 'student' AND u.is_active = 1 AND u.is_banned = 0 AND u.deleted_at IS NULL)`;

const noticeDue = (q: SQL, t: number): SQL =>
  sql`${q}.clear_notified_at IS NULL AND ${q}.last_viewed_at <= ${ago(t, POLICY.QUESTION_SET_UNUSED_AFTER)} AND ${studentOwner(q)}`;

const clearDue = (q: SQL, t: number): SQL =>
  sql`${q}.clear_notified_at <= ${ago(t, POLICY.QUESTION_SET_CLEAR_GRACE)} AND ${q}.last_viewed_at < ${q}.clear_notified_at
    AND ${q}.last_viewed_at <= ${ago(t, POLICY.QUESTION_SET_UNUSED_AFTER)} AND ${studentOwner(q)}`;

const q = sql.raw('q');
const p = sql.raw('p');

async function dropNotices(db: Database): Promise<number> {
  return writtenRows(
    await db.execute(sql`UPDATE question_sets q SET clear_notified_at = NULL WHERE q.id IN (
      SELECT p.id FROM question_sets p WHERE p.clear_notified_at IS NOT NULL AND NOT ${studentOwner(p)} LIMIT ${POLICY.CRON_BATCH_LIMIT})`),
  );
}

async function clearSets(db: Database, t: number): Promise<number> {
  return writtenRows(
    await db.execute(sql`DELETE FROM question_sets q WHERE q.id IN (
      SELECT p.id FROM question_sets p WHERE ${clearDue(p, t)} ORDER BY p.clear_notified_at LIMIT ${POLICY.CRON_BATCH_LIMIT})
      AND ${clearDue(q, t)}`),
  );
}

interface Owner {
  owner_id: string;
  /** JSON list of the ids of the sets due. */
  ids: string;
  title: string;
}

/** A batch of people, each told once about all of their sets that are due. One told today already waits until tomorrow. */
async function notice(env: Env, db: Database, t: number, skip: readonly string[]) {
  const key = `question_set_expiring:${toIso(t).slice(0, 10)}`;
  const owners = await rowsOf<Owner>(
    db,
    sql`SELECT q.owner_id, json_agg(q.id)::text AS ids, MIN(q.title) AS title
          FROM question_sets q
         WHERE ${noticeDue(q, t)} AND NOT ${inList(sql`q.owner_id`, skip)}
           AND NOT EXISTS (SELECT 1 FROM notifications n WHERE n.user_id = q.owner_id AND n.dedupe_key = ${key})
         GROUP BY q.owner_id ORDER BY MIN(q.last_viewed_at), q.owner_id LIMIT ${PEOPLE_PER_ROUND}`,
  );
  let people = 0;
  let noticed = 0;
  const failed: string[] = [];
  for (const o of owners) {
    const ids = JSON.parse(o.ids) as string[];
    try {
      const told = await notifyWith(
        env,
        o.owner_id,
        {
          kind: 'question_set_expiring',
          text: { template: 'question_set_expiring', count: ids.length, title: o.title, days: POLICY.QUESTION_SET_CLEAR_GRACE / DAY },
          link: '/questions?tab=sets',
          pushLink: '/notifications',
          dedupeKey: key,
        },
        // The time of the message itself, not of the run: a long run must not cut the 30 days short.
        (at) => sql`UPDATE question_sets q SET clear_notified_at = ${toIso(at)}::timestamptz
             WHERE ${inList(sql`q.id`, ids)} AND q.owner_id = ${o.owner_id} AND ${noticeDue(q, t)} RETURNING 1`,
      );
      if (!told) continue;
      people++;
      noticed += ids.length;
    } catch (e) {
      failed.push(o.owner_id);
      log('error', { msg: 'question_sets.notice_failed', user_id: o.owner_id, err: e instanceof Error ? e.message : String(e) });
    }
  }
  return { people, noticed, failed, more: owners.length === PEOPLE_PER_ROUND };
}

export async function questionSetExpiry(env: Env): Promise<QuestionSetExpiryReport> {
  const t = now();
  const db = createDb(env.UNICOU_DB);
  const report: QuestionSetExpiryReport = { dropped: 0, cleared: 0, people: 0, noticed: 0, failed: 0, backlog: false };
  /** Rounds of one step until it has nothing left. */
  const rounds = async (step: () => Promise<boolean>) => {
    for (let i = 0; i < MAX_ROUNDS; i++) if (!(await step())) return;
    report.backlog = true;
  };
  // First, so that an account that is a student again later does not come back to a notice from long ago.
  await rounds(async () => {
    const n = await dropNotices(db);
    report.dropped += n;
    return n >= POLICY.CRON_BATCH_LIMIT;
  });
  await rounds(async () => {
    const n = await clearSets(db, t);
    report.cleared += n;
    return n >= POLICY.CRON_BATCH_LIMIT;
  });
  const failed: string[] = [];
  await rounds(async () => {
    const r = await notice(env, db, t, failed);
    report.people += r.people;
    report.noticed += r.noticed;
    failed.push(...r.failed);
    return r.more;
  });
  report.failed = failed.length;
  // Counts only: whose sets, and what they were called, is nobody's business.
  log('info', { msg: 'question_sets.expiry', ...report });
  return report;
}
