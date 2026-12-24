/**
 * The daily study reminder (SDD §22.52): one push a day at most, at the hour the student chose, only while the
 * `study_reminder` preference is on (off until they turn it on). The hourly job is jobs/studyReminders.ts.
 */
import { eq } from 'drizzle-orm';
import { createDb, users, type Database } from '../../db';
import { read, type Read } from '../../db/read';
import { studyReminders } from '../../db/review';
import type { Env } from '../../env';
import { POLICY } from '../../lib/policy';
import { now } from '../../lib/time';
import { writeTogether } from '../../lib/writeTogether';
import { parseNotifyPrefs, type NotifyPrefs } from '../accounts/users';

export interface ReminderSettings {
  enabled: boolean;
  /** Asia/Taipei, 0–23. */
  hour: number;
}

interface StoredReminder extends ReminderSettings {
  prefs: NotifyPrefs;
  /** The hour has a row of its own, which the hourly job looks for. */
  stored: boolean;
}

/** The settings and what saving them needs; rides the sign-in check (routes/review.ts). */
export function reminderRead(db: Database, userId: string): Read<StoredReminder> {
  return read(
    [
      db.select({ prefs: users.notifyPrefsJson }).from(users).where(eq(users.id, userId)),
      db.select({ hour: studyReminders.hour }).from(studyReminders).where(eq(studyReminders.userId, userId)),
    ],
    ([[user], [row]]) => {
      const prefs = parseNotifyPrefs(user?.prefs ?? null);
      return { enabled: prefs.study_reminder, hour: row?.hour ?? POLICY.STUDY_REMINDER_DEFAULT_HOUR, prefs, stored: row !== undefined };
    },
  );
}

export const reminderJson = ({ enabled, hour }: ReminderSettings): ReminderSettings => ({ enabled, hour });

export async function saveReminder(
  env: Env,
  userId: string,
  input: Partial<ReminderSettings>,
  current: StoredReminder,
): Promise<ReminderSettings> {
  const next = { enabled: input.enabled ?? current.enabled, hour: input.hour ?? current.hour };
  if (current.stored && next.enabled === current.enabled && next.hour === current.hour) return next;
  const db = createDb(env.UNICOU_DB);
  const t = now();
  await writeTogether(db, [
    db
      .update(users)
      .set({ notifyPrefsJson: JSON.stringify({ ...current.prefs, study_reminder: next.enabled }), updatedAt: t })
      .where(eq(users.id, userId)),
    db
      .insert(studyReminders)
      .values({ userId, hour: next.hour, updatedAt: t })
      .onConflictDoUpdate({ target: studyReminders.userId, set: { hour: next.hour, updatedAt: t } }),
  ]);
  return next;
}
