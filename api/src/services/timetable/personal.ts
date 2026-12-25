/**
 * Personal timetable entries (SDD §22.10, migration 0001): classes a user adds by hand next to the courses
 * they joined. Period ranges of the user's own effective table (personal → school → built-in); times and
 * labels are derived on read, so changing that table moves the entries with it. Classes are
 * written one at a time; the version an edit or a deletion replaces can be put back for a while (migration 0021).
 */
import { and, asc, desc, eq, gt, ne, sql, type SQL } from 'drizzle-orm';
import {
  createDb,
  personalTimetableEntries as pte,
  personalTimetableHistory as pth,
  raw,
  runBatch,
  writtenRows,
  type Database,
} from '../../db';
import { readTogether, runRead, type Read } from '../../db/read';
import type { Env } from '../../env';
import { versionsRead } from '../../lib/cache';
import { AppError } from '../../lib/errors';
import { POLICY } from '../../lib/policy';
import { uuidv7 } from '../../lib/ids';
import { now, toIso } from '../../lib/time';
import type { PersonalEntryInput } from '../../schemas/timetable';
import { listMyCourses, userCoursesNs } from '../courses/courses';
import { deriveMeeting } from '../courses/meetings';
import { type EffectivePeriods, type Period, SCHOOL_PERIODS_NS, userPeriodsRead } from '../periods/periods';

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

/** First statement of a batch that writes entries: those of one person take turns, and what follows sees what the one before committed. */
const lockEntries = (userId: string) => raw(sql`SELECT pg_advisory_xact_lock(hashtextextended(${`timetable:${userId}`}::text, 0))`);

const refused = (fields: Record<string, string>) => new AppError('common.errValidation', { extra: { fields } });
const noRoom = () => refused({ entries: 'timetable.validation.tooMany' });
const overlaps = () => refused({ period_from: 'courses.validation.meetingsOverlap' });

/** The user's period table, once the entry is known to lie inside it. */
async function tableFor(db: Database, userId: string, e: PersonalEntryInput) {
  const table = await runRead(db, userPeriodsRead(db, userId));
  if (table === null) throw new AppError('common.errNotFound');
  if (e.period_to >= table.periods.length) throw refused({ period_to: 'timetable.validation.periodRange' });
  return table.periods;
}

const entryJson = (id: string, e: PersonalEntryInput, periods: readonly Period[]): PersonalEntryJson => {
  const { title, teacher, ...times } = e;
  return { ...deriveMeeting({ id, ...times }, periods), title, teacher };
};

const countOf = (userId: string) => sql`(SELECT COUNT(*) FROM personal_timetable_entries c WHERE c.user_id = ${userId})`;

/** No other entry of the person (than `self`) on these periods. All arguments are SQL, so that they can be columns. */
const isFree = (userId: string, self: SQL, weekday: SQL, from: SQL, to: SQL) => sql`NOT EXISTS (
  SELECT 1 FROM personal_timetable_entries o
   WHERE o.user_id = ${userId} AND o.id <> ${self} AND o.weekday = ${weekday} AND o.period_from <= ${to} AND o.period_to >= ${from})`;

const COLS = sql.raw('title, weekday, period_from, period_to, location, teacher, sort, created_at');

/** Into the history: what `from` selects (alias `v`, the columns of an entry). */
const remember = (action: 'edit' | 'delete', t: number, from: SQL) => sql`
  INSERT INTO personal_timetable_history (id, user_id, entry_id, action, ${COLS}, removed_at)
  SELECT gen_random_uuid()::text, v.user_id, v.id, ${action}, ${sql.raw('v.title, v.weekday, v.period_from, v.period_to, v.location, v.teacher, v.sort, v.created_at')},
         ${toIso(t)}::timestamptz
    FROM ${from}`;

/** Last statement of a batch that adds to the history: only the newest ones stay. */
const trimHistory = (userId: string) =>
  raw(sql`DELETE FROM personal_timetable_history WHERE id IN (
    SELECT id FROM personal_timetable_history WHERE user_id = ${userId} ORDER BY removed_at DESC, id OFFSET ${POLICY.TIMETABLE_HISTORY_MAX}::int)`);

/** POST /me/timetable/entries: one more class, the others untouched. Never on top of another entry, nor past the limit. */
export async function addPersonalEntry(env: Env, userId: string, e: PersonalEntryInput): Promise<PersonalEntryJson> {
  const db = createDb(env.UNICOU_DB);
  const periods = await tableFor(db, userId, e);
  const id = uuidv7();
  const [, res] = await runBatch(db, [
    lockEntries(userId),
    raw(sql`INSERT INTO personal_timetable_entries (id, user_id, ${COLS})
      SELECT ${id}, ${userId}, ${e.title}, ${e.weekday}::int, ${e.period_from}::int, ${e.period_to}::int, ${e.location}::text, ${e.teacher}::text,
             ${countOf(userId)}::int, ${now()}::bigint
       WHERE ${countOf(userId)} < ${POLICY.PERSONAL_ENTRIES_MAX}
         AND ${isFree(userId, sql`${id}`, sql`${e.weekday}::int`, sql`${e.period_from}::int`, sql`${e.period_to}::int`)}`),
  ]);
  if (writtenRows(res) === 0) throw (await db.$count(pte, eq(pte.userId, userId))) >= POLICY.PERSONAL_ENTRIES_MAX ? noRoom() : overlaps();
  return entryJson(id, e, periods);
}

/** PUT /me/timetable/entries/{id}: this class as it is now goes to the history, unless nothing changes. */
export async function editPersonalEntry(env: Env, userId: string, id: string, e: PersonalEntryInput): Promise<PersonalEntryJson> {
  const db = createDb(env.UNICOU_DB);
  const periods = await tableFor(db, userId, e);
  const [, res] = await runBatch(db, [
    lockEntries(userId),
    // Every part of one statement sees the rows as they were before it.
    raw(sql`WITH old AS (
        SELECT * FROM personal_timetable_entries
         WHERE id = ${id} AND user_id = ${userId}
           AND ${isFree(userId, sql`${id}`, sql`${e.weekday}::int`, sql`${e.period_from}::int`, sql`${e.period_to}::int`)}
      ), kept AS (${remember(
        'edit',
        now(),
        sql`old v WHERE (v.title, v.weekday, v.period_from, v.period_to, v.location, v.teacher)
          IS DISTINCT FROM (${e.title}::text, ${e.weekday}::int, ${e.period_from}::int, ${e.period_to}::int, ${e.location}::text, ${e.teacher}::text)`,
      )})
      UPDATE personal_timetable_entries p
         SET title = ${e.title}, weekday = ${e.weekday}::int, period_from = ${e.period_from}::int, period_to = ${e.period_to}::int,
             location = ${e.location}::text, teacher = ${e.teacher}::text
        FROM old WHERE p.id = old.id`),
    trimHistory(userId),
  ]);
  if (writtenRows(res) === 0)
    throw (await db.$count(pte, and(eq(pte.id, id), eq(pte.userId, userId)))) === 0 ? new AppError('common.errNotFound') : overlaps();
  return entryJson(id, e, periods);
}

/** DELETE /me/timetable/entries/{id}: into the history. */
export async function deletePersonalEntry(env: Env, userId: string, id: string): Promise<void> {
  const db = createDb(env.UNICOU_DB);
  const [, res] = await runBatch(db, [
    lockEntries(userId),
    raw(sql`WITH v AS (DELETE FROM personal_timetable_entries WHERE id = ${id} AND user_id = ${userId} RETURNING *)
      ${remember('delete', now(), sql`v`)}`),
    trimHistory(userId),
  ]);
  if (writtenRows(res) === 0) throw new AppError('common.errNotFound');
}

export interface TimetableVersionJson extends PersonalEntryJson {
  /** The class this is a version of; it may be gone. */
  entry_id: string;
  action: 'edit' | 'delete';
  removed_at: number;
  /** Until when it can be put back. */
  restorable_until: number;
}

/** GET /me/timetable/history: what was edited or deleted and can be put back, newest first. */
export async function listTimetableHistory(env: Env, userId: string): Promise<{ versions: TimetableVersionJson[] }> {
  const db = createDb(env.UNICOU_DB);
  const table = userPeriodsRead(db, userId);
  const rows = db
    .select()
    .from(pth)
    .where(and(eq(pth.userId, userId), gt(pth.removedAt, new Date(now() - POLICY.TIMETABLE_HISTORY_RETENTION))))
    .orderBy(desc(pth.removedAt), asc(pth.id))
    .limit(POLICY.TIMETABLE_HISTORY_MAX);
  return runRead(db, {
    statements: [rows, ...table.statements],
    of: ([found, ...rest]) => {
      const periods = table.of(rest)?.periods;
      if (periods === undefined) throw new AppError('common.errNotFound');
      return {
        versions: (found as Awaited<typeof rows>).map((r) => ({
          ...deriveMeeting(
            { id: r.id, weekday: r.weekday, period_from: r.periodFrom, period_to: r.periodTo, location: r.location },
            periods,
          ),
          title: r.title,
          teacher: r.teacher,
          entry_id: r.entryId,
          action: r.action,
          removed_at: r.removedAt.getTime(),
          restorable_until: r.removedAt.getTime() + POLICY.TIMETABLE_HISTORY_RETENTION,
        })),
      };
    },
  });
}

/**
 * POST /me/timetable/history/{id}/restore: the class as it was then, under its own id. If it is still on the timetable, its present
 * version takes the place of this one in the history, so putting it back can be undone too. Same limits as adding.
 */
export async function restoreTimetableVersion(env: Env, userId: string, versionId: string): Promise<PersonalEntryJson> {
  const db = createDb(env.UNICOU_DB);
  const t = now();
  const mine = and(eq(pth.id, versionId), eq(pth.userId, userId), gt(pth.removedAt, new Date(t - POLICY.TIMETABLE_HISTORY_RETENTION)));
  const [version] = await db.select().from(pth).where(mine).limit(1);
  if (version === undefined) throw new AppError('common.errNotFound');
  const { entryId, title, weekday, periodFrom: period_from, periodTo: period_to, location, teacher } = version;
  const e = { title, weekday, period_from, period_to, location, teacher };
  const periods = await tableFor(db, userId, e);
  const [, res] = await runBatch(db, [
    lockEntries(userId),
    raw(sql`WITH cur AS (
        SELECT * FROM personal_timetable_entries WHERE id = ${entryId} AND user_id = ${userId}
      ), h AS (
        DELETE FROM personal_timetable_history
         WHERE id = ${versionId} AND user_id = ${userId}
           AND ${isFree(userId, sql`${entryId}`, sql`${weekday}::int`, sql`${period_from}::int`, sql`${period_to}::int`)}
           AND (EXISTS (SELECT 1 FROM cur) OR ${countOf(userId)} < ${POLICY.PERSONAL_ENTRIES_MAX})
        RETURNING *
      ), kept AS (${remember('edit', t, sql`cur v WHERE EXISTS (SELECT 1 FROM h)`)})
      INSERT INTO personal_timetable_entries (id, user_id, ${COLS})
      SELECT entry_id, user_id, ${COLS} FROM h
      ON CONFLICT (id) DO UPDATE
         SET title = excluded.title, weekday = excluded.weekday, period_from = excluded.period_from, period_to = excluded.period_to,
             location = excluded.location, teacher = excluded.teacher
       WHERE personal_timetable_entries.user_id = ${userId}`),
    trimHistory(userId),
  ]);
  if (writtenRows(res) === 0) {
    const [n, left] = await Promise.all([db.$count(pte, and(eq(pte.userId, userId), ne(pte.id, entryId))), db.$count(pth, mine)]);
    if (left === 0) throw new AppError('common.errNotFound');
    throw n >= POLICY.PERSONAL_ENTRIES_MAX ? noRoom() : overlaps();
  }
  return entryJson(entryId, e, periods);
}

/**
 * PUT /me/timetable: replaces every entry; ranges must lie inside the user's table. Only what an app from before the calls above
 * still sends. A class that is sent back as it was stays the same row; the others go to the history.
 */
export async function putPersonalEntries(env: Env, userId: string, entries: readonly PersonalEntryInput[]) {
  const db = createDb(env.UNICOU_DB);
  const table = await runRead(db, userPeriodsRead(db, userId));
  if (table === null) throw new AppError('common.errNotFound');
  const { periods } = table;
  const fields: Record<string, string> = {};
  entries.forEach((e, i) => {
    if (e.period_to >= periods.length) fields[`entries.${i}.period_to`] = 'timetable.validation.periodRange';
  });
  if (Object.keys(fields).length > 0) throw refused(fields);
  const t = now();
  const list = entries.map((e, i) => ({ id: uuidv7(), sort: i, ...e }));
  const sent = sql`jsonb_to_recordset(${JSON.stringify(list)}::jsonb)
    AS n(id text, sort int, title text, weekday int, period_from int, period_to int, location text, teacher text)`;
  const same = sql`(n.title, n.weekday, n.period_from, n.period_to, n.location, n.teacher)
    IS NOT DISTINCT FROM (p.title, p.weekday, p.period_from, p.period_to, p.location, p.teacher)`;
  await runBatch(db, [
    lockEntries(userId),
    raw(sql`WITH v AS (
        DELETE FROM personal_timetable_entries p
         WHERE p.user_id = ${userId} AND NOT EXISTS (SELECT 1 FROM ${sent} WHERE ${same}) RETURNING *
      ) ${remember('delete', t, sql`v`)}`),
    raw(sql`INSERT INTO personal_timetable_entries (id, user_id, ${COLS})
      SELECT n.id, ${userId}, n.title, n.weekday, n.period_from, n.period_to, n.location, n.teacher, n.sort, ${t}::bigint
        FROM ${sent}
       WHERE NOT EXISTS (SELECT 1 FROM personal_timetable_entries p WHERE p.user_id = ${userId} AND ${same})`),
    trimHistory(userId),
  ]);
  return listPersonalEntries(env, userId);
}
