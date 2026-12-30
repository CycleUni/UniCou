/**
 * Class-period tables (SDD §22.10, docs/04-admin.md §4.3). Four levels:
 *  - course: `courses.periods_json` (owner + TA), resolved course → school level;
 *  - user:   `users.periods_json` (personal), resolved user → school level; it never changes a course's times for anyone;
 *  - school: `schools.periods_json` (school admin or platform admin) of the school the viewer (or the course owner) belongs to;
 *  - default: platform_settings `school.periods` (platform admin), then POLICY BUILTIN_PERIODS.
 * "School level" = the school's own table, else the platform default, else built-in. `source` is 'school' for either of
 * the first two and 'default' only for the built-in table, so clients see no new value.
 * Meetings store period indices, so times are always derived from the current tables. A change of a table moves the
 * stored indices with their periods (remap.ts), in the statement that writes the table. Course caches embed derived
 * times; one KV version (`school-periods`) is part of their keys and is bumped by every change at the school level
 * (any school's table, the default, or a member moving between schools), re-keying all course caches at once.
 */
import { and, countDistinct, eq, isNull, ne, notExists, or, sql, type SQL, type SQLWrapper } from 'drizzle-orm';
import {
  courseMeetings,
  courses,
  createDb,
  personalTimetableEntries,
  platformSettings,
  schools,
  users,
  type Database,
  runBatch,
  writtenRows,
} from '../../db';
import { read, type Read } from '../../db/read';
import type { Env } from '../../env';
import { bumpVersion, getVersion } from '../../lib/cache';
import { AppError } from '../../lib/errors';
import { BUILTIN_PERIODS, POLICY } from '../../lib/policy';
import { notInList } from '../../lib/sql';
import { now } from '../../lib/time';
import type { Period } from '../../schemas/periods';
import type { RequestMeta } from '../admin/audit';
import { auditWhen, oneWrite, wrote } from '../courses/oneWrite';
import { keepCodes, remapPeriods } from './remap';

export type { Period } from '../../schemas/periods';
export type PeriodSource = 'course' | 'user' | 'school' | 'default';
export interface EffectivePeriods {
  periods: Period[];
  source: PeriodSource;
}

export const SCHOOL_PERIODS_KEY = 'school.periods';
/** KV version namespace bumped whenever the school table changes (cache key component of course caches). */
export const SCHOOL_PERIODS_NS = 'school-periods';

export const schoolPeriodsRev = (env: Env): Promise<string> => getVersion(env, SCHOOL_PERIODS_NS);

/** Tolerant parse of a stored table; anything malformed counts as "not set". */
export function parsePeriods(raw: string | null | undefined): Period[] | null {
  if (raw === null || raw === undefined) return null;
  try {
    const v: unknown = JSON.parse(raw);
    if (!Array.isArray(v) || v.length === 0) return null;
    const ok = v.every(
      (p: unknown) =>
        p !== null &&
        typeof p === 'object' &&
        typeof (p as Period).label === 'string' &&
        typeof (p as Period).start_time === 'string' &&
        typeof (p as Period).end_time === 'string',
    );
    return ok
      ? (v as Period[]).map((p) => ({
          label: p.label,
          start_time: p.start_time,
          end_time: p.end_time,
          ...(typeof p.code === 'string' ? { code: p.code } : {}),
        }))
      : null;
  } catch {
    return null;
  }
}

const builtin = (): Period[] => BUILTIN_PERIODS.map((p) => ({ ...p }));

/** The school level alone: school/default table, else built-in. */
export function schoolLevel(table: Period[] | null): EffectivePeriods {
  return table ? { periods: table, source: 'school' } : { periods: builtin(), source: 'default' };
}

/** own (course or user) → school level. */
export function resolvePeriods(own: Period[] | null, ownSource: 'course' | 'user', school: Period[] | null): EffectivePeriods {
  return own ? { periods: own, source: ownSource } : schoolLevel(school);
}

/** The platform default table as a scalar subquery. */
export const defaultPeriodsSql = sql`(SELECT ${platformSettings.valueJson} FROM ${platformSettings} WHERE ${platformSettings.key} = ${SCHOOL_PERIODS_KEY})`;

/** A select of `{ value_json }` for db.batch (no row if the user is absent). */
export function userSchoolTable(db: Database, userId: string) {
  return db
    .select({ value_json: sql<string | null>`COALESCE(${schools.periodsJson}, ${defaultPeriodsSql})` })
    .from(users)
    .leftJoin(schools, eq(schools.id, users.schoolId))
    .where(eq(users.id, userId));
}

/** The user's effective period table (personal → school level → built-in); null if the user is absent. */
export function userPeriodsRead(db: Database, userId: string): Read<EffectivePeriods | null> {
  const own = db
    .select({ periods_json: users.periodsJson })
    .from(users)
    .where(and(eq(users.id, userId), isNull(users.deletedAt)))
    .limit(1);
  return read([own, userSchoolTable(db, userId)], ([[u], school]) =>
    u === undefined ? null : resolvePeriods(parsePeriods(u.periods_json), 'user', schoolFromRows(school)),
  );
}

/** Parse the rows of userSchoolTable() (inside a db.batch). */
export function schoolFromRows(rows: readonly { value_json: string | null }[] | undefined): Period[] | null {
  return parsePeriods(rows?.[0]?.value_json);
}

/** The platform default alone (null → built-in). Public GET /periods serves this: it is read before sign-in. */
export async function readDefaultPeriods(env: Env): Promise<Period[] | null> {
  const [row] = await createDb(env.UNICOU_DB)
    .select({ value_json: platformSettings.valueJson })
    .from(platformSettings)
    .where(eq(platformSettings.key, SCHOOL_PERIODS_KEY))
    .limit(1);
  return parsePeriods(row?.value_json);
}

/** School-level table of a school id (null/unknown → the default) and the school's name. */
export async function readSchoolTable(env: Env, schoolId: string | null): Promise<{ periods: Period[] | null; name: string | null }> {
  // A FROM-less SELECT of two scalar subqueries (one row even when the school is unknown): not expressible with the builder.
  const [row] = await createDb(env.UNICOU_DB).execute<{ name: string | null; value_json: string | null }>(
    sql`SELECT (SELECT ${schools.name} FROM ${schools} WHERE ${schools.id} = ${schoolId}) AS name,
               COALESCE((SELECT ${schools.periodsJson} FROM ${schools} WHERE ${schools.id} = ${schoolId}), ${defaultPeriodsSql}) AS value_json`,
  );
  return { periods: parsePeriods(row?.value_json), name: row?.name ?? null };
}

// ── admin views ─────────────────────────────────────────
export interface SchoolPeriodsJson extends EffectivePeriods {
  /** true when the table is set on this level itself, false when it is inherited (school → default → built-in). */
  own: boolean;
  updated_at: number | null;
  updated_by: string | null;
}

/** The platform default (admin, platform scope). `own` is false when it falls back to the built-in table. */
export async function getDefaultPeriods(env: Env): Promise<SchoolPeriodsJson> {
  const [row] = await defaultPeriodsStmt(createDb(env.UNICOU_DB));
  return defaultPeriodsJson(row);
}

const defaultPeriodsStmt = (db: Database) =>
  db
    .select({ value_json: platformSettings.valueJson, updated_at: platformSettings.updatedAt, updated_by: platformSettings.updatedBy })
    .from(platformSettings)
    .where(eq(platformSettings.key, SCHOOL_PERIODS_KEY))
    .limit(1);

function defaultPeriodsJson(row: Awaited<ReturnType<typeof defaultPeriodsStmt>>[number] | undefined): SchoolPeriodsJson {
  const table = parsePeriods(row?.value_json);
  return {
    ...schoolLevel(table),
    own: table !== null,
    updated_at: table ? (row?.updated_at ?? null) : null,
    updated_by: table ? (row?.updated_by ?? null) : null,
  };
}

/** One school's table; inherits the default when the school has none. Null when the school does not exist. */
export async function getSchoolPeriods(env: Env, schoolId: string): Promise<SchoolPeriodsJson | null> {
  const db = createDb(env.UNICOU_DB);
  const [[row], [byDefault]] = await runBatch(db, [
    db
      .select({ periods_json: schools.periodsJson, updated_at: schools.updatedAt, updated_by: schools.updatedBy })
      .from(schools)
      .where(eq(schools.id, schoolId))
      .limit(1),
    defaultPeriodsStmt(db),
  ]);
  if (!row) return null;
  const own = parsePeriods(row.periods_json);
  if (own) return { ...schoolLevel(own), own: true, updated_at: row.updated_at, updated_by: row.updated_by };
  return { ...defaultPeriodsJson(byDefault), own: false, updated_at: null, updated_by: null };
}

// ── what a changed table does to the classes on it ──────
/** Where every stored index goes when one table replaces another. */
export interface Move {
  /** By old index, up to PERIODS_MAX: the new index, null when a class cannot stay on it. */
  to: (number | null)[];
  /** The indices that have somewhere to go: a class must start and end on one of them. */
  kept: number[];
  /** Some class would have to be rewritten. */
  moves: boolean;
  /** Length of the new table. */
  length: number;
}

export function planMove(old: readonly Period[], next: readonly Period[]): Move {
  const map = remapPeriods(old, next).to;
  // An index past the old table (only a race leaves one) keeps its place while the new table has it.
  const to = Array.from({ length: POLICY.PERIODS_MAX }, (_, i) => (i < old.length ? (map[i] ?? null) : i < next.length ? i : null));
  return {
    to,
    kept: to.flatMap((j, i) => (j === null ? [] : [i])),
    moves: to.some((j, i) => j !== null && j !== i),
    length: next.length,
  };
}

/** The new index of a column's value, NULL when it has none. */
const movedTo = (m: Move, column: SQLWrapper) => sql`(${`{${m.to.map((j) => j ?? 'NULL').join(',')}}`}::int[])[${column} + 1]`;

/** A meeting that starts or ends on a period that is gone. */
export const lostMeeting = (m: Move) => or(notInList(courseMeetings.periodFrom, m.kept), notInList(courseMeetings.periodTo, m.kept)) as SQL;

/** The meetings of `where` go with their periods, both ends by the one map; only after the table's own write (write 0). */
export function moveMeetings(db: Database, m: Move, where: SQL) {
  const from = movedTo(m, courseMeetings.periodFrom);
  const to = movedTo(m, courseMeetings.periodTo);
  return db
    .update(courseMeetings)
    .set({ periodFrom: from, periodTo: to })
    .where(and(where, or(ne(courseMeetings.periodFrom, from), ne(courseMeetings.periodTo, to)), wrote(0)));
}

/** The stored table is still the text that was read (NULL included). */
export const unchanged = (column: SQLWrapper, read: string | null | undefined) => sql`${column} IS NOT DISTINCT FROM ${read ?? null}::text`;

/**
 * Who a school-level table reaches: one school, or "everyone on the platform default" (no school, or a school without its
 * own table).
 */
type Scope = { kind: 'school'; id: string } | { kind: 'default' };
const scopeCond = (s: Scope): SQL =>
  s.kind === 'school'
    ? eq(users.schoolId, s.id)
    : sql`NOT EXISTS (SELECT 1 FROM ${schools} WHERE ${schools.id} = ${users.schoolId} AND ${schools.periodsJson} IS NOT NULL)`;
/** Courses without a table of their own, by their owner. */
const coursesOn = (scope: Scope) => and(isNull(courses.periodsJson), isNull(courses.deletedAt), scopeCond(scope));
const blockingWhere = (scope: Scope, move: Move) => and(coursesOn(scope), lostMeeting(move));
/** `SELECT 1 …` of the meetings that would lose a period (for NOT EXISTS). */
const blocking = (db: Database, scope: Scope, move: Move) =>
  db
    .select({ x: sql`1` })
    .from(courseMeetings)
    .innerJoin(courses, eq(courses.id, courseMeetings.courseId))
    .innerJoin(users, eq(users.id, courses.ownerId))
    .where(blockingWhere(scope, move));

/**
 * The classes that rest on the table, moved in the same statement as it. A personal entry never refuses a school's change:
 * one that lost a period keeps its place, or takes the last period when that is outside.
 */
function movesOf(db: Database, scope: Scope, move: Move, shorter: boolean): SQLWrapper[] {
  if (!move.moves && !shorter) return [];
  const e = personalTimetableEntries;
  const from = movedTo(move, e.periodFrom);
  const to = movedTo(move, e.periodTo);
  const survives = sql`(${from} IS NOT NULL AND ${to} IS NOT NULL)`;
  const at = (moved: SQL, column: SQLWrapper) =>
    sql`CASE WHEN ${survives} THEN ${moved} ELSE LEAST(${column}, ${move.length - 1}::int) END`;
  const courseIds = db.select({ id: courses.id }).from(courses).innerJoin(users, eq(users.id, courses.ownerId)).where(coursesOn(scope));
  const people = db
    .select({ id: users.id })
    .from(users)
    .where(and(isNull(users.periodsJson), scopeCond(scope)));
  return [
    ...(move.moves ? [moveMeetings(db, move, sql`${courseMeetings.courseId} IN ${courseIds}`)] : []),
    db
      .update(e)
      .set({ periodFrom: at(from, e.periodFrom), periodTo: at(to, e.periodTo) })
      .where(
        and(sql`${e.userId} IN ${people}`, or(ne(e.periodFrom, at(from, e.periodFrom)), ne(e.periodTo, at(to, e.periodTo))), wrote(0)),
      ),
  ];
}

/** Why the table's write hit nothing: classes on a lost period (400), else somebody else changed it first (409). */
async function throwIfMeetingsBlock(db: Database, scope: Scope, move: Move): Promise<void> {
  const [row] = await db
    .select({ n: countDistinct(courses.id) })
    .from(courseMeetings)
    .innerJoin(courses, eq(courses.id, courseMeetings.courseId))
    .innerJoin(users, eq(users.id, courses.ownerId))
    .where(blockingWhere(scope, move));
  const n = row?.n ?? 0;
  if (n > 0)
    throw new AppError('common.errValidation', {
      extra: { fields: { periods: 'courses.validation.periodsMeetingOutOfRange' }, course_count: n },
    });
}

/**
 * Set (or with `null` clear) the platform default. The classes on it move with their periods; one that would lose a period
 * refuses the change: 400 fields.periods = courses.validation.periodsMeetingOutOfRange (with `course_count`).
 */
export async function setDefaultPeriods(
  env: Env,
  actorId: string,
  periods: Period[] | null,
  meta: RequestMeta,
): Promise<SchoolPeriodsJson> {
  const db = createDb(env.UNICOU_DB);
  const [stored] = await defaultPeriodsStmt(db);
  const own = parsePeriods(stored?.value_json);
  const old = own ?? builtin();
  const next = periods === null ? null : keepCodes(periods, old);
  const move = planMove(old, next ?? builtin());
  const scope: Scope = { kind: 'default' };
  const t = now();
  const key = eq(platformSettings.key, SCHOOL_PERIODS_KEY);
  const same = unchanged(platformSettings.valueJson, stored?.value_json);
  const free = notExists(blocking(db, scope, move));
  const write =
    next === null
      ? db.delete(platformSettings).where(and(key, same, free))
      : // Guarded upsert: INSERT … SELECT (FROM-less, columns in table order) WHERE … ON CONFLICT DO UPDATE. The SELECT sees the
        // table as it was when the statement began; `setWhere` looks at the row as it is when it is written.
        db
          .insert(platformSettings)
          .select(
            sql`SELECT ${SCHOOL_PERIODS_KEY}, ${JSON.stringify(next)}, ${t}, ${actorId}
                 WHERE ${unchanged(sql`${defaultPeriodsSql}`, stored?.value_json)} AND ${free}`,
          )
          .onConflictDoUpdate({
            target: platformSettings.key,
            set: {
              valueJson: sql`excluded.value_json`,
              updatedAt: sql`excluded.updated_at`,
              updatedBy: sql`excluded.updated_by`,
            },
            setWhere: same,
          });
  // The audit row goes in the same statement, which pays for the read above.
  const audited = auditWhen(
    {
      actorId,
      action: 'settings.periods',
      targetType: 'setting',
      targetId: SCHOOL_PERIODS_KEY,
      details: next === null ? { cleared: true } : { count: next.length },
      ...meta,
    },
    wrote(0),
  );
  const [written] = await oneWrite(db, [write, audited, ...movesOf(db, scope, move, move.length < old.length)]);
  if (written === 0) {
    await throwIfMeetingsBlock(db, scope, move);
    // Clearing what was never set is not an error.
    if (next !== null || stored !== undefined) throw new AppError('common.errConflict');
  } else await bumpVersion(env, SCHOOL_PERIODS_NS);
  return getDefaultPeriods(env);
}

/**
 * Set (or with `null` clear → inherit the default) one school's table, under the same rules as the default, for the courses
 * of that school's members. Null when the school does not exist.
 */
export async function setSchoolPeriods(
  env: Env,
  schoolId: string,
  actorId: string,
  periods: Period[] | null,
  meta: RequestMeta,
): Promise<SchoolPeriodsJson | null> {
  const db = createDb(env.UNICOU_DB);
  const [[school], [byDefault]] = await runBatch(db, [
    db.select({ periods_json: schools.periodsJson }).from(schools).where(eq(schools.id, schoolId)).limit(1),
    defaultPeriodsStmt(db),
  ]);
  if (!school) return null;
  const own = parsePeriods(school.periods_json);
  const inherited = parsePeriods(byDefault?.value_json) ?? builtin();
  const old = own ?? inherited;
  const next = periods === null ? null : keepCodes(periods, old);
  const move = planMove(old, next ?? inherited);
  const scope: Scope = { kind: 'school', id: schoolId };
  const write = db
    .update(schools)
    .set({ periodsJson: next === null ? null : JSON.stringify(next), updatedAt: now(), updatedBy: actorId })
    .where(
      and(
        eq(schools.id, schoolId),
        unchanged(schools.periodsJson, school.periods_json),
        // The mapping starts or ends on the default: that one must not have changed either.
        own === null || next === null ? unchanged(sql`${defaultPeriodsSql}`, byDefault?.value_json) : undefined,
        notExists(blocking(db, scope, move)),
      ),
    );
  const audited = auditWhen(
    {
      actorId,
      action: 'school.periods',
      targetType: 'school',
      targetId: schoolId,
      details: next === null ? { cleared: true } : { count: next.length },
      ...meta,
    },
    wrote(0),
  );
  const [written] = await oneWrite(db, [write, audited, ...movesOf(db, scope, move, move.length < old.length)]);
  if (written === 0) {
    await throwIfMeetingsBlock(db, scope, move);
    throw new AppError('common.errConflict');
  }
  await bumpVersion(env, SCHOOL_PERIODS_NS);
  return getSchoolPeriods(env, schoolId);
}

// ── personal (user) ─────────────────────────────────────
export async function setUserPeriods(env: Env, userId: string, periods: Period[] | null): Promise<EffectivePeriods> {
  const db = createDb(env.UNICOU_DB);
  const [res, school] = await runBatch(db, [
    db
      .update(users)
      .set({ periodsJson: periods === null ? null : JSON.stringify(periods), updatedAt: now() })
      .where(and(eq(users.id, userId), isNull(users.deletedAt))),
    userSchoolTable(db, userId),
  ]);
  if (writtenRows(res) === 0) throw new AppError('common.errUnauthorized');
  return resolvePeriods(periods, 'user', schoolFromRows(school));
}
