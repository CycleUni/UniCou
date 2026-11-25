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
import type { Env } from '../../env';
import { bumpVersion, getVersion } from '../../lib/cache';
import { AppError } from '../../lib/errors';
import { BUILTIN_PERIODS } from '../../lib/policy';
import { now } from '../../lib/time';
import type { Period } from '../../schemas/periods';
import { auditStmt, type RequestMeta } from '../admin/audit';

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

/** SQL scalar: the platform default table. */
export const DEFAULT_PERIODS_SQL = `(SELECT value_json FROM platform_settings WHERE key = '${SCHOOL_PERIODS_KEY}')`;
/** SQL scalar: the school-level table of the school LEFT JOINed as `alias` (NULL row → default): its own table, else the default. */
export const effectiveSchoolSql = (alias: string): string => `COALESCE(${alias}.periods_json, ${DEFAULT_PERIODS_SQL})`;

/** Statement yielding one row `{value_json}`: the school-level table of a user's school (no row if the user is absent). */
export function userSchoolTableStmt(env: Env, userId: string): D1PreparedStatement {
  return env.DB.prepare(
    `SELECT ${effectiveSchoolSql('s')} AS value_json FROM users u LEFT JOIN schools s ON s.id = u.school_id WHERE u.id = ?`,
  ).bind(userId);
}

/** Parse the result of a statement selecting `value_json` (inside a db.batch). */
export function schoolFromResult(res: D1Result | undefined): Period[] | null {
  return parsePeriods((res?.results[0] as { value_json: string | null } | undefined)?.value_json);
}

/** The platform default alone (null → built-in). Public GET /periods serves this: it is read before sign-in. */
export async function readDefaultPeriods(env: Env): Promise<Period[] | null> {
  const row = await env.DB.prepare(`SELECT value_json FROM platform_settings WHERE key = ?`)
    .bind(SCHOOL_PERIODS_KEY)
    .first<{ value_json: string }>();
  return parsePeriods(row?.value_json);
}

/** School-level table of a school id (null/unknown → the default) and the school's name. */
export async function readSchoolTable(env: Env, schoolId: string | null): Promise<{ periods: Period[] | null; name: string | null }> {
  const row = await env.DB.prepare(
    `SELECT (SELECT name FROM schools WHERE id = ?1) AS name,
            COALESCE((SELECT periods_json FROM schools WHERE id = ?1), ${DEFAULT_PERIODS_SQL}) AS value_json`,
  )
    .bind(schoolId)
    .first<{ name: string | null; value_json: string | null }>();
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
  const row = await env.DB.prepare(`SELECT value_json, updated_at, updated_by FROM platform_settings WHERE key = ?`)
    .bind(SCHOOL_PERIODS_KEY)
    .first<{ value_json: string; updated_at: number; updated_by: string | null }>();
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
  const row = await env.DB.prepare(`SELECT periods_json, updated_at, updated_by FROM schools WHERE id = ?`)
    .bind(schoolId)
    .first<{ periods_json: string | null; updated_at: number; updated_by: string | null }>();
  if (row === null) return null;
  const own = parsePeriods(row.periods_json);
  if (own) return { ...schoolLevel(own), own: true, updated_at: row.updated_at, updated_by: row.updated_by };
  const inherited = await getDefaultPeriods(env);
  return { ...inherited, own: false, updated_at: null, updated_by: null };
}

/**
 * Meetings of courses that have no table of their own and would use the level being changed. `scope` picks the courses by
 * their owner's school: one school, or "everyone on the platform default" (no school, or a school without its own table).
 * The guard is part of the write, so a concurrent meeting edit cannot slip past it.
 */
type Scope = { kind: 'school'; id: string } | { kind: 'default' };
const scopeSql = (s: Scope): { cond: string; args: unknown[] } =>
  s.kind === 'school'
    ? { cond: 'u.school_id = ?', args: [s.id] }
    : { cond: `NOT EXISTS (SELECT 1 FROM schools sc WHERE sc.id = u.school_id AND sc.periods_json IS NOT NULL)`, args: [] };
const outOfRangeSql = (cond: string): string =>
  `SELECT 1 FROM course_meetings m JOIN courses c ON c.id = m.course_id JOIN users u ON u.id = c.owner_id
    WHERE c.periods_json IS NULL AND c.deleted_at IS NULL AND ${cond} AND m.period_to >= ?`;

async function throwIfMeetingsBlock(env: Env, scope: Scope, length: number): Promise<void> {
  const { cond, args } = scopeSql(scope);
  const n = await env.DB.prepare(
    `SELECT COUNT(DISTINCT c.id) AS n FROM course_meetings m JOIN courses c ON c.id = m.course_id JOIN users u ON u.id = c.owner_id
      WHERE c.periods_json IS NULL AND c.deleted_at IS NULL AND ${cond} AND m.period_to >= ?`,
  )
    .bind(...args, length)
    .first<{ n: number }>();
  // Nothing blocking (e.g. already unset) is not an error.
  if ((n?.n ?? 0) > 0)
    throw new AppError('common.errValidation', {
      extra: { fields: { periods: 'courses.validation.periodsMeetingOutOfRange' }, course_count: n?.n ?? 0 },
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
  const length = (periods ?? BUILTIN_PERIODS).length;
  const guard = scopeSql({ kind: 'default' });
  const t = now();
  const write =
    periods === null
      ? env.DB.prepare(`DELETE FROM platform_settings WHERE key = ? AND NOT EXISTS (${outOfRangeSql(guard.cond)})`).bind(
          SCHOOL_PERIODS_KEY,
          ...guard.args,
          length,
        )
      : env.DB.prepare(
          `INSERT INTO platform_settings (key, value_json, updated_at, updated_by)
           SELECT ?1, ?2, ?3, ?4 WHERE NOT EXISTS (${outOfRangeSql(guard.cond)})
           ON CONFLICT (key) DO UPDATE SET value_json = excluded.value_json, updated_at = excluded.updated_at, updated_by = excluded.updated_by`,
        ).bind(SCHOOL_PERIODS_KEY, JSON.stringify(periods), t, actorId, length);
  const res = await write.run();
  if (res.meta.changes === 0) await throwIfMeetingsBlock(env, { kind: 'default' }, length);
  else {
    await auditStmt(env, {
      actorId,
      action: 'settings.periods',
      targetType: 'setting',
      targetId: SCHOOL_PERIODS_KEY,
      details: periods === null ? { cleared: true } : { count: periods.length },
      ...meta,
    }).run();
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
  if ((await env.DB.prepare(`SELECT 1 FROM schools WHERE id = ?`).bind(schoolId).first()) === null) return null;
  const length = periods?.length ?? (await readDefaultPeriods(env))?.length ?? BUILTIN_PERIODS.length;
  const guard = scopeSql({ kind: 'school', id: schoolId });
  const res = await env.DB.prepare(
    `UPDATE schools SET periods_json = ?1, updated_at = ?2, updated_by = ?3 WHERE id = ?4 AND NOT EXISTS (${outOfRangeSql(guard.cond)})`,
  )
    .bind(periods === null ? null : JSON.stringify(periods), now(), actorId, schoolId, ...guard.args, length)
    .run();
  if (res.meta.changes === 0) await throwIfMeetingsBlock(env, { kind: 'school', id: schoolId }, length);
  else {
    await auditStmt(env, {
      actorId,
      action: 'school.periods',
      targetType: 'school',
      targetId: schoolId,
      details: periods === null ? { cleared: true } : { count: periods.length },
      ...meta,
    }).run();
    await bumpVersion(env, SCHOOL_PERIODS_NS);
  }
  return getSchoolPeriods(env, schoolId);
}

// ── personal (user) ─────────────────────────────────────
export async function setUserPeriods(env: Env, userId: string, periods: Period[] | null): Promise<EffectivePeriods> {
  const [res, school] = await env.DB.batch([
    env.DB.prepare(`UPDATE users SET periods_json = ?, updated_at = ? WHERE id = ? AND deleted_at IS NULL`).bind(
      periods === null ? null : JSON.stringify(periods),
      now(),
      userId,
    ),
    userSchoolTableStmt(env, userId),
  ]);
  if ((res?.meta.changes ?? 0) === 0) throw new AppError('common.errUnauthorized');
  return resolvePeriods(periods, 'user', schoolFromResult(school));
}
