/** Per-user defaults that follow the user across courses and devices. */
import { and, eq, ne } from 'drizzle-orm';
import { createDb, users } from '../../db';
import type { Env } from '../../env';

/**
 * "Show on students' Home" for a new attendance sheet or schedule: an explicit choice is remembered as the
 * teacher's default (SDD §22.10); no choice uses that default.
 */
export async function attendanceShowOnHome(env: Env, userId: string, explicit: boolean | undefined): Promise<boolean> {
  if (explicit !== undefined) {
    await rememberAttendanceShowOnHome(env, userId, explicit);
    return explicit;
  }
  const [row] = await createDb(env.UNICOU_DB).select({ v: users.attendanceShowOnHome }).from(users).where(eq(users.id, userId)).limit(1);
  return row?.v ?? true;
}

/** Stores [value] as the user's default; no write when it already is. */
export async function rememberAttendanceShowOnHome(env: Env, userId: string, value: boolean): Promise<void> {
  await createDb(env.UNICOU_DB)
    .update(users)
    .set({ attendanceShowOnHome: value })
    .where(and(eq(users.id, userId), ne(users.attendanceShowOnHome, value)));
}
