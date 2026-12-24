/**
 * Personal timetable entries (SDD §22.10, migration 0001): classes a user adds by hand next to the courses
 * they joined. Period ranges of the user's own effective table (personal → school → built-in); times and
 * labels are derived on read, so changing that table moves the entries with it. Replaced as a whole.
 */
import { asc, eq } from 'drizzle-orm';
import { createDb, personalTimetableEntries as pte, runBatch, type Database } from '../../db';
import { readTogether, runRead, type Read } from '../../db/read';
import type { Env } from '../../env';
import { versionsRead } from '../../lib/cache';
import { AppError } from '../../lib/errors';
import { uuidv7 } from '../../lib/ids';
import { now } from '../../lib/time';
import type { PersonalEntryInput } from '../../schemas/timetable';
import { listMyCourses, userCoursesNs } from '../courses/courses';
import { deriveMeeting } from '../courses/meetings';
import { type EffectivePeriods, SCHOOL_PERIODS_NS, userPeriodsRead } from '../periods/periods';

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

/** GET /me/timetable: the entries, with the times of the user's effective period table. */
export function personalEntriesRead(db: Database, userId: string): Read<{ periods: EffectivePeriods; entries: PersonalEntryJson[] }> {
  const table = userPeriodsRead(db, userId);
  const rows = db.select().from(pte).where(eq(pte.userId, userId)).orderBy(asc(pte.weekday), asc(pte.periodFrom), asc(pte.sort));
  return {
    statements: [rows, ...table.statements],
    of: ([found, ...rest]) => {
      const periods = table.of(rest);
      if (periods === null) throw new AppError('common.errNotFound');
      const entries = (found as Awaited<typeof rows>).map((r) => {
        const m = deriveMeeting(
          { id: r.id, weekday: r.weekday, period_from: r.periodFrom, period_to: r.periodTo, location: r.location },
          periods.periods,
        );
        return { ...m, title: r.title, teacher: r.teacher };
      });
      return { periods, entries };
    },
  };
}

export function listPersonalEntries(env: Env, userId: string) {
  const db = createDb(env.UNICOU_DB);
  return runRead(db, personalEntriesRead(db, userId));
}

/** Somebody's week: their classes added by hand and their courses, whose cached list needs no statement of its own then. */
export async function weekOfUser(env: Env, userId: string) {
  const db = createDb(env.UNICOU_DB);
  const { personal } = await runRead(
    db,
    readTogether({
      versions: versionsRead(db, [userCoursesNs(userId), SCHOOL_PERIODS_NS]),
      personal: personalEntriesRead(db, userId),
    }),
  );
  return { personal, courses: await listMyCourses(env, userId) };
}

/** PUT /me/timetable: replaces every entry; ranges must lie inside the user's table. */
export async function putPersonalEntries(env: Env, userId: string, entries: readonly PersonalEntryInput[]) {
  const db = createDb(env.UNICOU_DB);
  const table = await runRead(db, userPeriodsRead(db, userId));
  if (table === null) throw new AppError('common.errNotFound');
  const { periods } = table;
  const fields: Record<string, string> = {};
  entries.forEach((e, i) => {
    if (e.period_to >= periods.length) fields[`entries.${i}.period_to`] = 'timetable.validation.periodRange';
  });
  if (Object.keys(fields).length > 0) throw new AppError('common.errValidation', { extra: { fields } });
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
