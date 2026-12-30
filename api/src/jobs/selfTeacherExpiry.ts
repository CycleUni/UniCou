/**
 * Daily (cron `0 23 * * *`, 07:00 Taipei; SDD §22.108): people who made themselves teachers and have no course. SELF_TEACHER_NOTICE
 * before the end they are told once; SELF_TEACHER_UNUSED_AFTER after becoming a teacher, and SELF_TEACHER_NOTICE after that message,
 * they are students again. Only the role changes. Nobody loses it by mistake:
 *  - the notice's time is written in one statement with its row in the inbox, and so is the change back with the message about it;
 *  - the change back first locks the account, then checks every condition again. A new course refers to its owner's row, so one being
 *    created at that moment is waited for and counts. What is left are the milliseconds between a request's role check and its insert: a
 *    course that arrives right after the change (or a removed TA of a course brought back as its teacher) stays, with its owner as
 *    its teacher. Course rights come from `course_members`, so it works in full; only another new course needs the role, which
 *    the person can take again with one tap;
 *  - only accounts that can sign in, and nobody who is a teaching assistant: for them a pending notice is dropped, and the
 *    SELF_TEACHER_NOTICE starts over when that ends. A ban is not a reason to change the role, and a notice nobody could read is none.
 */
import { sql, type SQL } from 'drizzle-orm';
import { createDb, raw, rowsOf, writtenRows, type Database } from '../db';
import type { Env } from '../env';
import { uuidv7 } from '../lib/ids';
import { log } from '../lib/log';
import { POLICY } from '../lib/policy';
import { inList } from '../lib/sql';
import { DAY, now } from '../lib/time';
import { lockAccount } from '../services/accounts/lock';
import { hasTaught } from '../services/accounts/selfTeachers';
import { notifyWith } from '../services/notify/inbox';

/** People per round: each is a few statements and a queue message. */
const PEOPLE_PER_ROUND = 25;
const MAX_ROUNDS = 20;
const LINK = '/me/profile';

export interface SelfTeacherExpiryReport {
  /** Rows that are done with: the person has taught, or is no teacher any more. */
  settled: number;
  /** Pending notices of people who cannot sign in or are teaching assistants. */
  dropped: number;
  demoted: number;
  noticed: number;
  /** People for whom a write failed: nothing changed for them, and the next run tries again. */
  failed: number;
  /** More is left for tomorrow. */
  backlog: boolean;
}

const s = sql.raw('s');
const p = sql.raw('p');

const isTeacher = (row: SQL): SQL =>
  sql`EXISTS (SELECT 1 FROM users u WHERE u.id = ${row}.user_id AND u.role = 'teacher' AND u.deleted_at IS NULL)`;

const canSignIn = (row: SQL): SQL =>
  sql`EXISTS (SELECT 1 FROM users u WHERE u.id = ${row}.user_id AND u.is_active = 1 AND u.is_banned = 0)`;

/** Of a course that is not deleted; an archived one can be opened again. */
const isAssistant = (row: SQL): SQL => sql`EXISTS (SELECT 1 FROM course_members m JOIN courses c ON c.id = m.course_id
  WHERE m.user_id = ${row}.user_id AND m.course_role = 'ta' AND m.status = 'active' AND c.deleted_at IS NULL)`;

const unproven = (row: SQL): SQL =>
  sql`${isTeacher(row)} AND NOT ${hasTaught(sql`${row}.user_id`)} AND ${canSignIn(row)} AND NOT ${isAssistant(row)}`;

const noticeDue = (row: SQL, t: number): SQL =>
  sql`${row}.notified_at IS NULL AND ${row}.since <= ${t - POLICY.SELF_TEACHER_UNUSED_AFTER + POLICY.SELF_TEACHER_NOTICE}::bigint AND ${unproven(row)}`;

const demotionDue = (row: SQL, t: number): SQL =>
  sql`${row}.since <= ${t - POLICY.SELF_TEACHER_UNUSED_AFTER}::bigint AND ${row}.notified_at <= ${t - POLICY.SELF_TEACHER_NOTICE}::bigint
    AND ${unproven(row)}`;

async function settle(db: Database): Promise<number> {
  return writtenRows(
    // `since` again on the row itself: one that somebody who just became a teacher again has renewed stays.
    await db.execute(sql`DELETE FROM self_teachers s USING (
      SELECT p.user_id, p.since FROM self_teachers p WHERE NOT ${isTeacher(p)} OR ${hasTaught(sql`p.user_id`)} LIMIT ${POLICY.CRON_BATCH_LIMIT}) d
      WHERE s.user_id = d.user_id AND s.since = d.since`),
  );
}

async function dropNotices(db: Database): Promise<number> {
  return writtenRows(
    await db.execute(sql`UPDATE self_teachers s SET notified_at = NULL WHERE s.user_id IN (
      SELECT p.user_id FROM self_teachers p WHERE p.notified_at IS NOT NULL AND (NOT ${canSignIn(p)} OR ${isAssistant(p)})
       LIMIT ${POLICY.CRON_BATCH_LIMIT})`),
  );
}

/** Back to student, with the audit row and the message. False: something changed since the person was listed. */
const demote = (env: Env, userId: string, t: number): Promise<boolean> =>
  notifyWith(
    env,
    userId,
    {
      kind: 'self_teacher_expired',
      text: { template: 'self_teacher_expired', days: POLICY.SELF_TEACHER_UNUSED_AFTER / DAY },
      link: LINK,
    },
    (at) => sql`UPDATE users SET role = 'student', updated_at = ${at}::bigint
      WHERE id = ${userId} AND EXISTS (SELECT 1 FROM self_teachers s WHERE s.user_id = ${userId} AND ${demotionDue(s, t)}) RETURNING id`,
    {
      // The order of a merge or a deletion of the account, then of the writes that confirm a teacher.
      first: [
        raw(lockAccount(userId)),
        raw(sql`SELECT 1 FROM users WHERE id = ${userId} FOR UPDATE`),
        raw(sql`SELECT 1 FROM self_teachers WHERE user_id = ${userId} FOR UPDATE`),
      ],
      also: (at) => [
        sql`DELETE FROM self_teachers WHERE user_id IN (SELECT id FROM changed)`,
        sql`INSERT INTO audit_events (id, actor_id, action, target_type, target_id, created_at)
            SELECT ${uuidv7(at)}, NULL, 'teacher.self_expired', 'user', id, ${at}::bigint FROM changed`,
      ],
    },
  );

const notice = (env: Env, userId: string, t: number): Promise<boolean> =>
  notifyWith(
    env,
    userId,
    {
      kind: 'self_teacher_expiring',
      text: { template: 'self_teacher_expiring', days: POLICY.SELF_TEACHER_NOTICE / DAY },
      link: LINK,
    },
    // The time of the message itself, not of the run: a long run must not cut the 7 days short.
    (at) => sql`UPDATE self_teachers s SET notified_at = ${at}::bigint WHERE s.user_id = ${userId} AND ${noticeDue(s, t)} RETURNING 1`,
  );

export async function selfTeacherExpiry(env: Env): Promise<SelfTeacherExpiryReport> {
  const t = now();
  const db = createDb(env.UNICOU_DB);
  const report: SelfTeacherExpiryReport = { settled: 0, dropped: 0, demoted: 0, noticed: 0, failed: 0, backlog: false };
  /** Rounds of one step until it has nothing left. */
  const rounds = async (step: () => Promise<boolean>) => {
    for (let i = 0; i < MAX_ROUNDS; i++) if (!(await step())) return;
    report.backlog = true;
  };
  const failed: string[] = [];
  /** A batch of the people `due`, one after another; a failure stops nobody else. Whether there may be more. */
  const each = async (due: SQL, act: (userId: string) => Promise<boolean>, done: () => void) => {
    const people = await rowsOf<{ user_id: string }>(
      db,
      sql`SELECT s.user_id FROM self_teachers s WHERE ${due} AND NOT ${inList(sql`s.user_id`, failed)}
           ORDER BY s.since, s.user_id LIMIT ${PEOPLE_PER_ROUND}`,
    );
    for (const { user_id } of people) {
      try {
        if (await act(user_id)) done();
      } catch (e) {
        failed.push(user_id);
        log('error', { msg: 'self_teachers.failed', user_id, err: e instanceof Error ? e.message : String(e) });
      }
    }
    return people.length === PEOPLE_PER_ROUND;
  };
  await rounds(async () => {
    const n = await settle(db);
    report.settled += n;
    return n >= POLICY.CRON_BATCH_LIMIT;
  });
  await rounds(async () => {
    const n = await dropNotices(db);
    report.dropped += n;
    return n >= POLICY.CRON_BATCH_LIMIT;
  });
  await rounds(() =>
    each(
      demotionDue(s, t),
      (id) => demote(env, id, t),
      () => report.demoted++,
    ),
  );
  await rounds(() =>
    each(
      noticeDue(s, t),
      (id) => notice(env, id, t),
      () => report.noticed++,
    ),
  );
  report.failed = failed.length;
  // Counts only, no people.
  log('info', { msg: 'self_teachers.expiry', ...report });
  return report;
}
