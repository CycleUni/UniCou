/**
 * Class-period tables (SDD §22.10). Three levels:
 *  - course: `courses.periods_json` (owner + TA), resolved course → school → built-in;
 *  - user:   `users.periods_json` (personal, for schools without a school table), resolved user → school → built-in;
 *            it never changes a course's times for anyone;
 *  - school: platform_settings `school.periods` (platform admin), falling back to POLICY BUILTIN_PERIODS.
 * Meetings store period indices, so times are always derived from the current tables. Course caches embed
 * derived times; the school table's KV version (`school-periods`) is part of their keys, so changing it
 * re-keys every course cache at once instead of deleting entries.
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

/** The school level alone: school table, else built-in. */
export function schoolLevel(school: Period[] | null): EffectivePeriods {
  return school ? { periods: school, source: 'school' } : { periods: builtin(), source: 'default' };
}

/** own (course or user) → school → built-in. */
export function resolvePeriods(own: Period[] | null, ownSource: 'course' | 'user', school: Period[] | null): EffectivePeriods {
  return own ? { periods: own, source: ownSource } : schoolLevel(school);
}

export function schoolPeriodsStmt(env: Env): D1PreparedStatement {
  return env.DB.prepare(`SELECT value_json FROM platform_settings WHERE key = ?`).bind(SCHOOL_PERIODS_KEY);
}

/** Parse the result of schoolPeriodsStmt inside a db.batch. */
export function schoolFromResult(res: D1Result | undefined): Period[] | null {
  return parsePeriods((res?.results[0] as { value_json: string } | undefined)?.value_json);
}

export async function readSchoolPeriods(env: Env): Promise<Period[] | null> {
  const row = await schoolPeriodsStmt(env).first<{ value_json: string }>();
  return parsePeriods(row?.value_json);
}

// ── school (platform admin) ─────────────────────────────
export interface SchoolPeriodsJson extends EffectivePeriods {
  updated_at: number | null;
  updated_by: string | null;
}

export async function getSchoolPeriods(env: Env): Promise<SchoolPeriodsJson> {
  const row = await env.DB.prepare(`SELECT value_json, updated_at, updated_by FROM platform_settings WHERE key = ?`)
    .bind(SCHOOL_PERIODS_KEY)
    .first<{ value_json: string; updated_at: number; updated_by: string | null }>();
  const school = parsePeriods(row?.value_json);
  return {
    ...schoolLevel(school),
    updated_at: school ? (row?.updated_at ?? null) : null,
    updated_by: school ? (row?.updated_by ?? null) : null,
  };
}

/**
 * Set (or with `null` clear) the school table. Courses without their own table inherit it, so a meeting of
 * such a course must still fit: otherwise 400 fields.periods = courses.validation.periodsMeetingOutOfRange
 * (with `course_count`). The guard is part of the write, so a concurrent meeting edit cannot slip past it.
 */
export async function setSchoolPeriods(env: Env, actorId: string, periods: Period[] | null, meta: RequestMeta): Promise<SchoolPeriodsJson> {
  const length = (periods ?? BUILTIN_PERIODS).length;
  const outOfRange = `SELECT 1 FROM course_meetings m JOIN courses c ON c.id = m.course_id
       WHERE c.periods_json IS NULL AND c.deleted_at IS NULL AND m.period_to >= ?1`;
  const t = now();
  const write =
    periods === null
      ? env.DB.prepare(`DELETE FROM platform_settings WHERE key = ?2 AND NOT EXISTS (${outOfRange})`).bind(length, SCHOOL_PERIODS_KEY)
      : env.DB.prepare(
          `INSERT INTO platform_settings (key, value_json, updated_at, updated_by)
           SELECT ?2, ?3, ?4, ?5 WHERE NOT EXISTS (${outOfRange})
           ON CONFLICT (key) DO UPDATE SET value_json = excluded.value_json, updated_at = excluded.updated_at, updated_by = excluded.updated_by`,
        ).bind(length, SCHOOL_PERIODS_KEY, JSON.stringify(periods), t, actorId);
  const res = await write.run();
  if (res.meta.changes === 0) {
    const n = await env.DB.prepare(
      `SELECT COUNT(DISTINCT c.id) AS n FROM course_meetings m JOIN courses c ON c.id = m.course_id
        WHERE c.periods_json IS NULL AND c.deleted_at IS NULL AND m.period_to >= ?`,
    )
      .bind(length)
      .first<{ n: number }>();
    // Nothing to delete (already unset) is not an error.
    if ((n?.n ?? 0) > 0)
      throw new AppError('common.errValidation', {
        extra: { fields: { periods: 'courses.validation.periodsMeetingOutOfRange' }, course_count: n?.n ?? 0 },
      });
  } else {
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
  return getSchoolPeriods(env);
}

// ── personal (user) ─────────────────────────────────────
export async function setUserPeriods(env: Env, userId: string, periods: Period[] | null): Promise<EffectivePeriods> {
  const [res, school] = await env.DB.batch([
    env.DB.prepare(`UPDATE users SET periods_json = ?, updated_at = ? WHERE id = ? AND deleted_at IS NULL`).bind(
      periods === null ? null : JSON.stringify(periods),
      now(),
      userId,
    ),
    schoolPeriodsStmt(env),
  ]);
  if ((res?.meta.changes ?? 0) === 0) throw new AppError('common.errUnauthorized');
  return resolvePeriods(periods, 'user', schoolFromResult(school));
}
