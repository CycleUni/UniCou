/**
 * Class-period tables (SDD §22.10, docs/04-admin.md §4.3). Four levels:
 *  - course: `courses.periods_json` (owner + TA), resolved course → school level;
 *  - user:   `users.periods_json` (personal), resolved user → school level; it never changes a course's times for anyone;
 *  - school: `schools.periods_json` (school admin or platform admin) of the school the viewer (or the course owner) belongs to;
 *  - default: platform_settings `school.periods` (platform admin), then POLICY BUILTIN_PERIODS.
 * "School level" = the school's own table, else the platform default, else built-in. `source` is 'school' for either of
 * the first two and 'default' only for the built-in table, so clients see no new value.
 * Meetings store period indices, so times are always derived from the current tables. Course caches embed derived
 * times; one KV version (`school-periods`) is part of their keys and is bumped by every change at the school level
 * (any school's table, the default, or a member moving between schools), re-keying all course caches at once.
 */
import { and, countDistinct, eq, gte, isNull, notExists, sql, type SQL } from 'drizzle-orm';
import { courseMeetings, courses, createDb, platformSettings, schools, users, type Database, runBatch, writtenRows } from '../../db';
import { read, type Read } from '../../db/read';
import type { Env } from '../../env';
import { bumpVersion, getVersion } from '../../lib/cache';
import { AppError } from '../../lib/errors';
import { BUILTIN_PERIODS } from '../../lib/policy';
import { now } from '../../lib/time';
import type { Period } from '../../schemas/periods';
import { auditInsert, type RequestMeta } from '../admin/audit';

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
    return ok ? (v as Period[]).map((p) => ({ label: p.label, start_time: p.start_time, end_time: p.end_time })) : null;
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

/**
 * Meetings of courses that have no table of their own and would use the level being changed. `scope` picks the courses by
 * their owner's school: one school, or "everyone on the platform default" (no school, or a school without its own table).
 * The guard is part of the write, so a concurrent meeting edit cannot slip past it.
 */
type Scope = { kind: 'school'; id: string } | { kind: 'default' };
const scopeCond = (s: Scope): SQL =>
  s.kind === 'school'
    ? eq(users.schoolId, s.id)
    : sql`NOT EXISTS (SELECT 1 FROM ${schools} WHERE ${schools.id} = ${users.schoolId} AND ${schools.periodsJson} IS NOT NULL)`;
const blockingWhere = (scope: Scope, length: number) =>
  and(isNull(courses.periodsJson), isNull(courses.deletedAt), scopeCond(scope), gte(courseMeetings.periodTo, length));
/** `SELECT 1 …` of the meetings that would fall outside a table of `length` periods (for NOT EXISTS). */
const outOfRange = (db: Database, scope: Scope, length: number) =>
  db
    .select({ x: sql`1` })
    .from(courseMeetings)
    .innerJoin(courses, eq(courses.id, courseMeetings.courseId))
    .innerJoin(users, eq(users.id, courses.ownerId))
    .where(blockingWhere(scope, length));

async function throwIfMeetingsBlock(db: Database, scope: Scope, length: number): Promise<void> {
  const [row] = await db
    .select({ n: countDistinct(courses.id) })
    .from(courseMeetings)
    .innerJoin(courses, eq(courses.id, courseMeetings.courseId))
    .innerJoin(users, eq(users.id, courses.ownerId))
    .where(blockingWhere(scope, length));
  const n = row?.n ?? 0;
  // Nothing blocking (e.g. already unset) is not an error.
  if (n > 0)
    throw new AppError('common.errValidation', {
      extra: { fields: { periods: 'courses.validation.periodsMeetingOutOfRange' }, course_count: n },
    });
}

/**
 * Set (or with `null` clear) the platform default. Courses that use it must still fit: otherwise 400
 * fields.periods = courses.validation.periodsMeetingOutOfRange (with `course_count`).
 */
export async function setDefaultPeriods(
  env: Env,
  actorId: string,
  periods: Period[] | null,
  meta: RequestMeta,
): Promise<SchoolPeriodsJson> {
  const db = createDb(env.UNICOU_DB);
  const length = (periods ?? BUILTIN_PERIODS).length;
  const scope: Scope = { kind: 'default' };
  const t = now();
  const res =
    periods === null
      ? await db.delete(platformSettings).where(and(eq(platformSettings.key, SCHOOL_PERIODS_KEY), notExists(outOfRange(db, scope, length))))
      : // Guarded upsert: INSERT … SELECT (FROM-less, columns in table order) WHERE NOT EXISTS … ON CONFLICT DO UPDATE.
        await db
          .insert(platformSettings)
          .select(
            sql`SELECT ${SCHOOL_PERIODS_KEY}, ${JSON.stringify(periods)}, ${t}, ${actorId} WHERE ${notExists(outOfRange(db, scope, length))}`,
          )
          .onConflictDoUpdate({
            target: platformSettings.key,
            set: {
              valueJson: sql`excluded.value_json`,
              updatedAt: sql`excluded.updated_at`,
              updatedBy: sql`excluded.updated_by`,
            },
          });
  if (writtenRows(res) === 0) await throwIfMeetingsBlock(db, scope, length);
  else {
    await auditInsert(db, {
      actorId,
      action: 'settings.periods',
      targetType: 'setting',
      targetId: SCHOOL_PERIODS_KEY,
      details: periods === null ? { cleared: true } : { count: periods.length },
      ...meta,
    });
    await bumpVersion(env, SCHOOL_PERIODS_NS);
  }
  return getDefaultPeriods(env);
}

/**
 * Set (or with `null` clear → inherit the default) one school's table. Courses of that school's members that use it must
 * still fit (same error as the default). Null when the school does not exist.
 */
export async function setSchoolPeriods(
  env: Env,
  schoolId: string,
  actorId: string,
  periods: Period[] | null,
  meta: RequestMeta,
): Promise<SchoolPeriodsJson | null> {
  const db = createDb(env.UNICOU_DB);
  const [[exists], [byDefault]] = await runBatch(db, [
    db
      .select({ x: sql`1` })
      .from(schools)
      .where(eq(schools.id, schoolId))
      .limit(1),
    defaultPeriodsStmt(db),
  ]);
  if (!exists) return null;
  const length = (periods ?? parsePeriods(byDefault?.value_json) ?? BUILTIN_PERIODS).length;
  const scope: Scope = { kind: 'school', id: schoolId };
  const res = await db
    .update(schools)
    .set({ periodsJson: periods === null ? null : JSON.stringify(periods), updatedAt: now(), updatedBy: actorId })
    .where(and(eq(schools.id, schoolId), notExists(outOfRange(db, scope, length))));
  if (writtenRows(res) === 0) await throwIfMeetingsBlock(db, scope, length);
  else {
    await auditInsert(db, {
      actorId,
      action: 'school.periods',
      targetType: 'school',
      targetId: schoolId,
      details: periods === null ? { cleared: true } : { count: periods.length },
      ...meta,
    });
    await bumpVersion(env, SCHOOL_PERIODS_NS);
  }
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
