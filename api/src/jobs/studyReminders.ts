/**
 * Hourly: the daily study reminder of the students whose chosen hour this is (SDD §22.52). One push a day at most:
 * the day is claimed on the row before the message is queued, and the queue dedupes on the same day. Nothing to review
 * today and no study session planned → no push. A count, and the name of the exam being counted down to; never a
 * question.
 */
import { and, eq, exists, isNull, ne, or, sql } from 'drizzle-orm';
import { createDb, deviceTokens, users } from '../db';
import { studyReminders } from '../db/review';
import type { Env } from '../env';
import { forEachLimit } from '../lib/concurrency';
import { log } from '../lib/log';
import { now } from '../lib/time';
import { parseNotifyPrefs } from '../services/accounts/users';
import { dueCount } from '../services/learning/review';
import { examToday } from '../services/learning/studyPlan';
import { enqueueDeliveries } from '../services/notify/push';

const TAIPEI_OFFSET = 8 * 3_600_000;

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
  // One at a time: the reads share this run's one connection, which hangs when queries overlap (Hyperdrive).
  await forEachLimit(wanted, 1, async (u) => {
    try {
      const due = await dueCount(env, u.id);
      const exam = await examToday(env, u.id);
      if (due === 0 && exam === null) return;
      const claimed = await db
        .update(studyReminders)
        .set({ lastSentDay: day })
        .where(and(eq(studyReminders.userId, u.id), notYet))
        .returning({ id: studyReminders.userId });
      if (claimed.length === 0) return;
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
  });
  // One enqueue for the hour: PUSH_CHUNK reminders share a queue message (free plan: 10,000 queue operations a day).
  if (await enqueueDeliveries(env, items)) report.sent += items.length;
  return report;
}
