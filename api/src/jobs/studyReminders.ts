/**
 * Hourly: the daily study reminder of the students whose chosen hour this is (SDD §22.52). One push a day at most:
 * the day is claimed on the row before the message is queued, and the queue dedupes on the same day. Nothing to review
 * today and no study session planned → no push. A count, and the name of the exam being counted down to; never a
 * question.
 */
import { and, eq, exists, isNull, ne, or, sql } from 'drizzle-orm';
import { createDb, deviceTokens, users, type Database } from '../db';
import { readTogether, runRead } from '../db/read';
import { studyReminders } from '../db/review';
import type { Env } from '../env';
import { uiLocale } from '../lib/localeText';
import { log } from '../lib/log';
import { inList } from '../lib/sql';
import { now } from '../lib/time';
import { parseNotifyPrefs } from '../services/accounts/users';
import { reviewCountsRead } from '../services/learning/review';
import { examToday, planRead } from '../services/learning/studyPlan';
import { enqueueDeliveries } from '../services/notify/push';

const TAIPEI_OFFSET = 8 * 3_600_000;

/** Students read by one statement. */
const STUDENTS_PER_READ = 10;

interface Student {
  id: string;
  locale: string;
}

const studentRead = (db: Database, userId: string) => readTogether({ counts: reviewCountsRead(db, userId), plan: planRead(db, userId) });
type StudentRows = ReturnType<ReturnType<typeof studentRead>['of']>;

/** What each student has to review and is planned to do. One whose read fails does not take the others along. */
async function readStudents(db: Database, users: readonly Student[]): Promise<{ user: Student; rows: StudentRows | Error }[]> {
  try {
    const all = await runRead(db, readTogether(Object.fromEntries(users.map((u) => [u.id, studentRead(db, u.id)]))));
    return users.map((user) => ({ user, rows: all[user.id] ?? new Error('not read') }));
  } catch (e) {
    const [only] = users;
    if (users.length === 1 && only) return [{ user: only, rows: e instanceof Error ? e : new Error(String(e)) }];
    const out: { user: Student; rows: StudentRows | Error }[] = [];
    // One at a time: the reads share this run's one connection, which hangs when queries overlap (Hyperdrive).
    for (const u of users) out.push(...(await readStudents(db, [u])));
    return out;
  }
}

export async function studyRemindersJob(env: Env): Promise<{ candidates: number; sent: number; failed: number }> {
  const local = new Date(now() + TAIPEI_OFFSET);
  const day = local.toISOString().slice(0, 10);
  const db = createDb(env.UNICOU_DB);
  const notYet = or(isNull(studyReminders.lastSentDay), ne(studyReminders.lastSentDay, day));
  const rows = await db
    .select({ id: users.id, locale: users.locale, prefs: users.notifyPrefsJson })
    .from(studyReminders)
    .innerJoin(users, eq(users.id, studyReminders.userId))
    .where(
      and(
        eq(studyReminders.hour, local.getUTCHours()),
        notYet,
        isNull(users.deletedAt),
        eq(users.isActive, true),
        eq(users.isBanned, false),
        exists(
          db
            .select({ x: sql`1` })
            .from(deviceTokens)
            .where(eq(deviceTokens.userId, users.id)),
        ),
      ),
    );
  const wanted = rows.filter((u) => parseNotifyPrefs(u.prefs).study_reminder);
  const report = { candidates: wanted.length, sent: 0, failed: 0 };
  const items: Parameters<typeof enqueueDeliveries>[1][number][] = [];
  for (let i = 0; i < wanted.length; i += STUDENTS_PER_READ) {
    for (const { user: u, rows } of await readStudents(db, wanted.slice(i, i + STUDENTS_PER_READ))) {
      try {
        if (rows instanceof Error) throw rows;
        const due = rows.counts.due_count;
        const exam = await examToday(env, u.id, uiLocale(u.locale), rows.plan);
        if (due === 0 && exam === null) continue;
        items.push({
          dedupe_key: `push:study:${day}:${u.id}`,
          event: 'study',
          user_id: u.id,
          ref_id: day,
          locale: u.locale === 'en' ? 'en' : 'zh-TW',
          course_title: 'UniCou',
          ref_title: exam?.title ?? '',
          count: due,
          ...(exam !== null ? { days_left: exam.days_left } : {}),
        });
      } catch (e) {
        report.failed++;
        log('error', { msg: 'study_reminder.failed', user_id: u.id, err: e instanceof Error ? e.message : String(e) });
      }
    }
  }
  if (items.length === 0) return report;
  // The day is claimed for all of them at once; whoever another run has claimed meanwhile is left to it.
  const claimed = await db
    .update(studyReminders)
    .set({ lastSentDay: day })
    .where(
      and(
        inList(
          studyReminders.userId,
          items.map((i) => i.user_id),
        ),
        notYet,
      ),
    )
    .returning({ id: studyReminders.userId });
  const mine = new Set(claimed.map((r) => r.id));
  const ours = items.filter((i) => mine.has(i.user_id));
  // One enqueue for the hour: PUSH_CHUNK reminders share a queue message (free plan: 10,000 queue operations a day).
  if (await enqueueDeliveries(env, ours)) report.sent += ours.length;
  return report;
}
