/**
 * The daily study reminder (SDD §22.52): one push a day at most, at the hour the student chose, only while the
 * `study_reminder` preference is on (off until they turn it on). The hourly job is jobs/studyReminders.ts.
 */
import { eq } from 'drizzle-orm';
import { createDb, users, runBatch } from '../../db';
import { studyReminders } from '../../db/review';
import type { Env } from '../../env';
import { POLICY } from '../../lib/policy';
import { now } from '../../lib/time';
import { parseNotifyPrefs } from '../accounts/users';

export interface ReminderSettings {
  enabled: boolean;
  /** Asia/Taipei, 0–23. */
  hour: number;
}

export async function readReminder(env: Env, userId: string): Promise<ReminderSettings> {
  const db = createDb(env.UNICOU_DB);
  const [[user], [row]] = await runBatch(db, [
    db.select({ prefs: users.notifyPrefsJson }).from(users).where(eq(users.id, userId)),
    db.select({ hour: studyReminders.hour }).from(studyReminders).where(eq(studyReminders.userId, userId)),
  ]);
  return {
    enabled: parseNotifyPrefs(user?.prefs ?? null).study_reminder,
    hour: row?.hour ?? POLICY.STUDY_REMINDER_DEFAULT_HOUR,
  };
}

export async function saveReminder(env: Env, userId: string, input: Partial<ReminderSettings>): Promise<ReminderSettings> {
  const db = createDb(env.UNICOU_DB);
  const current = await readReminder(env, userId);
  const next = { enabled: input.enabled ?? current.enabled, hour: input.hour ?? current.hour };
  const t = now();
  const [user] = await db.select({ prefs: users.notifyPrefsJson }).from(users).where(eq(users.id, userId));
  await runBatch(db, [
    db
      .update(users)
      .set({ notifyPrefsJson: JSON.stringify({ ...parseNotifyPrefs(user?.prefs ?? null), study_reminder: next.enabled }), updatedAt: t })
      .where(eq(users.id, userId)),
    db
      .insert(studyReminders)
      .values({ userId, hour: next.hour, updatedAt: t })
      .onConflictDoUpdate({ target: studyReminders.userId, set: { hour: next.hour, updatedAt: t } }),
  ]);
  return next;
}
