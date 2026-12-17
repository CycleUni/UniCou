/**
 * Personal timetable entries (SDD §22.10, migration 0001): classes a user adds by hand next to the courses
 * they joined. Period ranges of the user's own effective table (personal → school → built-in); times and
 * labels are derived on read, so changing that table moves the entries with it. Replaced as a whole.
 */
import { and, asc, eq, isNull } from 'drizzle-orm';
import { createDb, personalTimetableEntries as pte, users, runBatch } from '../../db';
import type { Env } from '../../env';
import { AppError } from '../../lib/errors';
import { uuidv7 } from '../../lib/ids';
import { now } from '../../lib/time';
import type { PersonalEntryInput } from '../../schemas/timetable';
import { deriveMeeting } from '../courses/meetings';
import { type EffectivePeriods, parsePeriods, readSchoolTable, resolvePeriods } from '../periods/periods';

export interface PersonalEntryJson {
  id: string;
  title: string;
  weekday: number;
  period_from: number;
  period_to: number;
  start_time: string;
  end_time: string;
  from_label: string;
  to_label: string;
  location: string | null;
  teacher: string | null;
}

/** The user's effective period table (personal → school level → built-in). */
export async function userEffectivePeriods(env: Env, userId: string): Promise<EffectivePeriods> {
  const [u] = await createDb(env.UNICOU_DB)
    .select({ periods_json: users.periodsJson, school_id: users.schoolId })
    .from(users)
    .where(and(eq(users.id, userId), isNull(users.deletedAt)))
    .limit(1);
  if (u === undefined) throw new AppError('common.errNotFound');
  const school = await readSchoolTable(env, u.school_id);
  return resolvePeriods(parsePeriods(u.periods_json), 'user', school.periods);
}

export async function listPersonalEntries(env: Env, userId: string): Promise<{ periods: EffectivePeriods; entries: PersonalEntryJson[] }> {
  const [periods, rows] = await Promise.all([
    userEffectivePeriods(env, userId),
    createDb(env.UNICOU_DB).select().from(pte).where(eq(pte.userId, userId)).orderBy(asc(pte.weekday), asc(pte.periodFrom), asc(pte.sort)),
  ]);
  return {
    periods,
    entries: rows.map((r) => {
      const m = deriveMeeting(
        { id: r.id, weekday: r.weekday, period_from: r.periodFrom, period_to: r.periodTo, location: r.location },
        periods.periods,
      );
      return { ...m, title: r.title, teacher: r.teacher };
    }),
  };
}

/** PUT /me/timetable: replaces every entry; ranges must lie inside the user's table. */
export async function putPersonalEntries(env: Env, userId: string, entries: readonly PersonalEntryInput[]) {
  const { periods } = await userEffectivePeriods(env, userId);
  const fields: Record<string, string> = {};
  entries.forEach((e, i) => {
    if (e.period_to >= periods.length) fields[`entries.${i}.period_to`] = 'timetable.validation.periodRange';
  });
  if (Object.keys(fields).length > 0) throw new AppError('common.errValidation', { extra: { fields } });
  const db = createDb(env.UNICOU_DB);
  const t = now();
  const del = db.delete(pte).where(eq(pte.userId, userId));
  if (entries.length === 0) await del;
  else
    await runBatch(db, [
      del,
      db.insert(pte).values(
        entries.map((e, i) => ({
          id: uuidv7(),
          userId,
          title: e.title,
          weekday: e.weekday,
          periodFrom: e.period_from,
          periodTo: e.period_to,
          location: e.location,
          teacher: e.teacher,
          sort: i,
          createdAt: t,
        })),
      ),
    ]);
  return listPersonalEntries(env, userId);
}
