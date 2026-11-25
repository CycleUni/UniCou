/**
 * Schools (docs/04-admin.md §4.3): a school owns a class-period table; users pick a school (or none) and a course uses
 * the table of its owner's school. Platform admins manage the list; a school admin manages the school they belong to.
 */
import type { Env } from '../../env';
import { bumpVersion } from '../../lib/cache';
import { AppError } from '../../lib/errors';
import { uuidv7 } from '../../lib/ids';
import { BUILTIN_PERIODS } from '../../lib/policy';
import { now } from '../../lib/time';
import { auditStmt, type RequestMeta } from '../admin/audit';
import { readSchoolTable, SCHOOL_PERIODS_NS } from '../periods/periods';

export interface SchoolJson {
  id: string;
  name: string;
}

export interface AdminSchoolJson extends SchoolJson {
  member_count: number;
  /** true when the school has its own period table, false when it inherits the platform default. */
  has_periods: boolean;
  created_at: number;
  updated_at: number;
}

interface AdminSchoolRow {
  id: string;
  name: string;
  member_count: number;
  has_periods: number;
  created_at: number;
  updated_at: number;
}

/** Public list for the school picker (before sign-in too). */
export async function listPublicSchools(env: Env): Promise<SchoolJson[]> {
  const { results } = await env.DB.prepare(`SELECT id, name FROM schools ORDER BY name COLLATE NOCASE, id`).all<SchoolJson>();
  return results;
}

/** Admin list with member counts; `onlyId` limits it to one school (school admins). */
export async function listAdminSchools(env: Env, onlyId?: string): Promise<AdminSchoolJson[]> {
  const { results } = await env.DB.prepare(
    `SELECT s.id, s.name, s.periods_json IS NOT NULL AS has_periods, s.created_at, s.updated_at,
            (SELECT COUNT(*) FROM users u WHERE u.school_id = s.id AND u.deleted_at IS NULL) AS member_count
       FROM schools s ${onlyId === undefined ? '' : 'WHERE s.id = ?'}
      ORDER BY s.name COLLATE NOCASE, s.id`,
  )
    .bind(...(onlyId === undefined ? [] : [onlyId]))
    .all<AdminSchoolRow>();
  return results.map((r) => ({ ...r, has_periods: r.has_periods === 1 }));
}

async function getAdminSchool(env: Env, id: string): Promise<AdminSchoolJson> {
  const [row] = await listAdminSchools(env, id);
  if (row === undefined) throw new AppError('common.errNotFound');
  return row;
}

const isUniqueViolation = (e: unknown): boolean => String(e).includes('UNIQUE');

export async function createSchool(env: Env, actorId: string, name: string, meta: RequestMeta): Promise<AdminSchoolJson> {
  const id = uuidv7();
  const t = now();
  try {
    await env.DB.batch([
      env.DB.prepare(`INSERT INTO schools (id, name, created_at, updated_at, updated_by) VALUES (?, ?, ?, ?, ?)`).bind(
        id,
        name,
        t,
        t,
        actorId,
      ),
      auditStmt(env, { actorId, action: 'school.create', targetType: 'school', targetId: id, details: { name }, ...meta }),
    ]);
  } catch (e) {
    if (isUniqueViolation(e)) throw new AppError('admin.errSchoolNameTaken');
    throw e;
  }
  return getAdminSchool(env, id);
}

export async function renameSchool(env: Env, actorId: string, id: string, name: string, meta: RequestMeta): Promise<AdminSchoolJson> {
  try {
    const [res] = await env.DB.batch([
      env.DB.prepare(`UPDATE schools SET name = ?, updated_at = ?, updated_by = ? WHERE id = ?`).bind(name, now(), actorId, id),
      auditStmt(env, { actorId, action: 'school.update', targetType: 'school', targetId: id, details: { name }, ...meta }),
    ]);
    if ((res?.meta.changes ?? 0) === 0) throw new AppError('common.errNotFound');
  } catch (e) {
    if (isUniqueViolation(e)) throw new AppError('admin.errSchoolNameTaken');
    throw e;
  }
  return getAdminSchool(env, id);
}

/** Only an empty school can go (409 admin.errSchoolInUse); soft-deleted members no longer count and are detached. */
export async function deleteSchool(env: Env, actorId: string, id: string, meta: RequestMeta): Promise<void> {
  const before = await env.DB.prepare(`SELECT name FROM schools WHERE id = ?`).bind(id).first<{ name: string }>();
  if (before === null) throw new AppError('common.errNotFound');
  const noLiveMember = `NOT EXISTS (SELECT 1 FROM users WHERE school_id = ?1 AND deleted_at IS NULL)`;
  const [, del] = await env.DB.batch([
    env.DB.prepare(`UPDATE users SET school_id = NULL WHERE school_id = ?1 AND deleted_at IS NOT NULL AND ${noLiveMember}`).bind(id),
    env.DB.prepare(`DELETE FROM schools WHERE id = ?1 AND ${noLiveMember}`).bind(id),
  ]);
  if ((del?.meta.changes ?? 0) === 0) throw new AppError('admin.errSchoolInUse');
  await auditStmt(env, {
    actorId,
    action: 'school.delete',
    targetType: 'school',
    targetId: id,
    details: { name: before.name },
    ...meta,
  }).run();
  // The default table now applies to nobody that had this school's, and no one else changes: re-key anyway (cheap, rare).
  await bumpVersion(env, SCHOOL_PERIODS_NS);
}

/**
 * Move a user to a school (null = none). Their courses without a table of their own take the new school-level table, so
 * every stored meeting must still fit (else 400 fields.periods = courses.validation.periodsMeetingOutOfRange with
 * `course_count`); the check is part of the UPDATE. Unknown school → 400 fields.school_id.
 * `touch`: bump updated_at (self-service); the admin path leaves it to its own optimistic-locked UPDATE.
 */
export async function setUserSchool(env: Env, userId: string, schoolId: string | null, opts: { touch: boolean }): Promise<void> {
  const before = await env.DB.prepare(`SELECT school_id FROM users WHERE id = ? AND deleted_at IS NULL`)
    .bind(userId)
    .first<{ school_id: string | null }>();
  if (before === null) throw new AppError('common.errNotFound');
  if (before.school_id === schoolId) return;
  const table = await readSchoolTable(env, schoolId);
  if (schoolId !== null && table.name === null)
    throw new AppError('common.errValidation', { extra: { fields: { school_id: 'schools.validation.unknown' } } });
  const length = (table.periods ?? BUILTIN_PERIODS).length;
  const blocking = `SELECT 1 FROM course_meetings m JOIN courses c ON c.id = m.course_id
                     WHERE c.owner_id = ?1 AND c.periods_json IS NULL AND c.deleted_at IS NULL AND m.period_to >= ?3`;
  const res = await env.DB.prepare(
    `UPDATE users SET school_id = ?2, updated_at = CASE WHEN ?4 THEN ?5 ELSE updated_at END
      WHERE id = ?1 AND deleted_at IS NULL AND NOT EXISTS (${blocking})`,
  )
    .bind(userId, schoolId, length, opts.touch ? 1 : 0, now())
    .run();
  if (res.meta.changes === 0) {
    const n = await env.DB.prepare(
      `SELECT COUNT(DISTINCT c.id) AS n FROM course_meetings m JOIN courses c ON c.id = m.course_id
        WHERE c.owner_id = ? AND c.periods_json IS NULL AND c.deleted_at IS NULL AND m.period_to >= ?`,
    )
      .bind(userId, length)
      .first<{ n: number }>();
    throw new AppError('common.errValidation', {
      extra: { fields: { school_id: 'courses.validation.periodsMeetingOutOfRange' }, course_count: n?.n ?? 0 },
    });
  }
  await bumpVersion(env, SCHOOL_PERIODS_NS);
}
