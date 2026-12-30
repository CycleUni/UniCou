/**
 * Schools (docs/04-admin.md §4.3): a school owns a class-period table; users pick a school (or none) and a course uses
 * the table of its owner's school. Platform admins manage the list; a school admin manages the school they belong to.
 */
import { and, asc, countDistinct, eq, gte, isNotNull, isNull, ne, notExists, or, sql } from 'drizzle-orm';
import {
  courseMeetings,
  courses,
  createDb,
  schoolRosterSources,
  schoolRosterSyncs,
  schools,
  schoolSso,
  teacherApplications,
  users,
  userSchoolIdentities,
  runBatch,
  writtenRows,
} from '../../db';
import type { Env } from '../../env';
import { bumpVersion, bumpVersions } from '../../lib/cache';
import { AppError } from '../../lib/errors';
import { uuidv7 } from '../../lib/ids';
import { BUILTIN_PERIODS } from '../../lib/policy';
import { outer } from '../../lib/sql';
import { now } from '../../lib/time';
import { firstApplied, writeCounted } from '../../lib/writeTogether';
import { oneWrite, wrote } from '../courses/oneWrite';
import { uniauthEnabled } from '../accounts/uniauth';
import { auditInsert, type RequestMeta } from '../admin/audit';
import { SCHOOL_LINKS_NS } from '../admin/staff';
import { canTellStaffByDomain, schoolDomains, staffAffiliations, type TeacherRules } from './staffRules';
import { readSchoolTable, SCHOOL_PERIODS_NS } from '../periods/periods';
// Walks `cause`: drizzle wraps single-query errors (DrizzleQueryError), so the D1 message may sit one level down.
import { isUniqueViolation } from '../roster/members';

export interface SchoolJson {
  id: string;
  name: string;
}

export interface AdminSchoolJson extends SchoolJson {
  member_count: number;
  /** true when the school has its own period table, false when it inherits the platform default. */
  has_periods: boolean;
  /** SDD §22.62: the school's term calendar for its teachers' new courses; null = the platform default (tw). */
  term_region: string | null;
  created_at: number;
  updated_at: number;
  /** AUTH_BACKEND=uniauth (SDD §22.42): the school in the shared registry; null = only UniCou knows it. */
  registry?: { id: string; email_domains: string[]; student_email_domain: string; active: boolean } | null;
  teacher_rules?: TeacherRules & { can_auto_approve_by_domain: boolean };
}

const byName = [sql`lower(${schools.name})`, asc(schools.id)];

/** Public list for the school picker (before sign-in too). Cached per SCHOOL_PERIODS_NS: whatever changes a school's row that shows here bumps it. */
export async function listPublicSchools(env: Env): Promise<SchoolJson[]> {
  return (
    createDb(env.UNICOU_DB)
      .select({ id: schools.id, name: schools.name })
      .from(schools)
      // A school the shared registry has switched off is not offered any more (its members keep it).
      .where(uniauthEnabled(env) ? or(isNull(schools.uniauthActive), eq(schools.uniauthActive, true)) : undefined)
      .orderBy(...byName)
  );
}

/** Admin list with member counts; `onlyId` limits it to one school (school admins). */
export async function listAdminSchools(env: Env, onlyId?: string): Promise<AdminSchoolJson[]> {
  const db = createDb(env.UNICOU_DB);
  const only = onlyId === undefined ? undefined : eq(schools.id, onlyId);
  const list = db
    .select({
      id: schools.id,
      name: schools.name,
      has_periods: sql<number>`${schools.periodsJson} IS NOT NULL`,
      term_region: schools.termRegion,
      created_at: schools.createdAt,
      updated_at: schools.updatedAt,
      member_count: sql<number>`(SELECT COUNT(*) FROM ${users} WHERE ${users.schoolId} = ${outer(schools.id)} AND ${users.deletedAt} IS NULL)`,
    })
    .from(schools)
    .where(only)
    .orderBy(...byName);
  const [rows, full] = uniauthEnabled(env) ? await runBatch(db, [list, db.select().from(schools).where(only)]) : [await list, []];
  const shared = new Map<string, Pick<AdminSchoolJson, 'registry' | 'teacher_rules'>>();
  for (const s of full) {
    shared.set(s.id, {
      registry:
        s.uniauthId === null
          ? null
          : {
              id: s.uniauthId,
              email_domains: schoolDomains(s),
              student_email_domain: s.uniauthStudentDomain ?? '',
              active: s.uniauthActive === true,
            },
      teacher_rules: {
        auto_approve_staff_domain: s.autoApproveStaffDomain,
        staff_affiliations: staffAffiliations(s),
        can_auto_approve_by_domain: canTellStaffByDomain(s),
      },
    });
  }
  return rows.map((r) => ({ ...r, has_periods: r.has_periods === 1, ...shared.get(r.id) }));
}

export async function getAdminSchool(env: Env, id: string): Promise<AdminSchoolJson> {
  const [row] = await listAdminSchools(env, id);
  if (row === undefined) throw new AppError('common.errNotFound');
  return row;
}

export async function createSchool(env: Env, actorId: string, name: string, meta: RequestMeta): Promise<AdminSchoolJson> {
  const db = createDb(env.UNICOU_DB);
  const id = uuidv7();
  const t = now();
  try {
    await oneWrite(
      db,
      [
        db.insert(schools).values({ id, name, createdAt: t, updatedAt: t, updatedBy: actorId }),
        auditInsert(db, { actorId, action: 'school.create', targetType: 'school', targetId: id, details: { name }, ...meta }),
      ],
      { bump: [SCHOOL_PERIODS_NS, SCHOOL_LINKS_NS] },
    );
  } catch (e) {
    if (isUniqueViolation(e)) throw new AppError('admin.errSchoolNameTaken');
    throw e;
  }
  return getAdminSchool(env, id);
}

/** Rename the school and/or set its term calendar (SDD §22.62): existing courses keep their own. */
export async function updateSchool(
  env: Env,
  actorId: string,
  id: string,
  input: { name?: string | undefined; term_region?: string | null | undefined },
  meta: RequestMeta,
): Promise<AdminSchoolJson> {
  const db = createDb(env.UNICOU_DB);
  const set = {
    ...(input.name !== undefined ? { name: input.name } : {}),
    ...(input.term_region !== undefined ? { termRegion: input.term_region } : {}),
  };
  try {
    const [written] = await oneWrite(
      db,
      [
        db
          .update(schools)
          .set({ ...set, updatedAt: now(), updatedBy: actorId })
          .where(eq(schools.id, id)),
        auditInsert(db, { actorId, action: 'school.update', targetType: 'school', targetId: id, details: input, ...meta }),
      ],
      input.name === undefined ? {} : { bump: [SCHOOL_PERIODS_NS], bumpWhen: wrote(0) },
    );
    if (written === 0) throw new AppError('common.errNotFound');
  } catch (e) {
    if (isUniqueViolation(e)) throw new AppError('admin.errSchoolNameTaken');
    throw e;
  }
  return getAdminSchool(env, id);
}

/** Only an empty school can go (409 admin.errSchoolInUse); soft-deleted members no longer count and are detached. */
export async function deleteSchool(env: Env, actorId: string, id: string, meta: RequestMeta): Promise<void> {
  const db = createDb(env.UNICOU_DB);
  const [before] = await db.select({ name: schools.name }).from(schools).where(eq(schools.id, id)).limit(1);
  if (!before) throw new AppError('common.errNotFound');
  const noLiveMember = () =>
    notExists(
      db
        .select({ x: sql`1` })
        .from(users)
        .where(and(eq(users.schoolId, id), isNull(users.deletedAt))),
    );
  // Everything else that names the school goes with it (only when the school is free, like the row itself).
  const [, , , , , , del] = await runBatch(db, [
    db
      .update(users)
      .set({ schoolId: null })
      .where(and(eq(users.schoolId, id), isNotNull(users.deletedAt), noLiveMember())),
    db
      .update(courses)
      .set({ schoolId: null, externalKey: null })
      .where(and(eq(courses.schoolId, id), noLiveMember())),
    db.delete(schoolSso).where(and(eq(schoolSso.schoolId, id), noLiveMember())),
    db.delete(schoolRosterSources).where(and(eq(schoolRosterSources.schoolId, id), noLiveMember())),
    db.delete(schoolRosterSyncs).where(and(eq(schoolRosterSyncs.schoolId, id), noLiveMember())),
    // Teacher applications naming it go to the platform admins' queue (SDD §22.33).
    db
      .update(teacherApplications)
      .set({ schoolId: null })
      .where(and(eq(teacherApplications.schoolId, id), noLiveMember())),
    db.delete(schools).where(and(eq(schools.id, id), noLiveMember())),
  ]);
  if (writtenRows(del) === 0) throw new AppError('admin.errSchoolInUse');
  await auditInsert(db, {
    actorId,
    action: 'school.delete',
    targetType: 'school',
    targetId: id,
    details: { name: before.name },
    ...meta,
  });
  // The default table now applies to nobody that had this school's, and no one else changes: re-key anyway (cheap, rare).
  await bumpVersions(env, [SCHOOL_PERIODS_NS, SCHOOL_LINKS_NS]);
}

/**
 * Move a user to a school (null = none). Their courses without a table of their own take the new school-level table, so
 * every stored meeting must still fit (else 400 fields.periods = courses.validation.periodsMeetingOutOfRange with
 * `course_count`); the check is part of the UPDATE. Unknown school → 400 fields.school_id.
 * `touch`: bump updated_at (sign-in and self-service); the admin path leaves it to its own optimistic-locked UPDATE.
 *
 * `by` says who is choosing (SDD §22.42). `self`: with local accounts not a school admin, whose school is what they
 * administer; someone bound to a school takes only that one (409 users.errSchoolManaged). `school`: the school's own sign-in, never for an admin.
 * `admin`: a platform admin; another school than the bound one ends the binding.
 */
export async function setUserSchool(
  env: Env,
  userId: string,
  schoolId: string | null,
  opts: { touch: boolean; by: 'self' | 'school' | 'admin' },
): Promise<void> {
  const db = createDb(env.UNICOU_DB);
  const [before] = await db
    .select({
      school_id: users.schoolId,
      role: users.role,
      admin_scope: users.adminScope,
      bound: sql<string | null>`(SELECT s.id FROM user_school_identities i JOIN schools s ON s.uniauth_id = i.uniauth_school_id
        WHERE i.user_id = ${outer(users.id)})`,
    })
    .from(users)
    .where(and(eq(users.id, userId), isNull(users.deletedAt)))
    .limit(1);
  if (!before) throw new AppError('common.errNotFound');
  if (before.school_id === schoolId) return;
  // With local accounts a school admin's school is what they administer; with UniAuth their grants say that, not this column.
  const local = !uniauthEnabled(env);
  const managed =
    opts.by === 'self' &&
    ((local && before.role === 'admin' && before.admin_scope === 'school') || (before.bound !== null && before.bound !== schoolId));
  if (managed) throw new AppError('users.errSchoolManaged');
  const table = await readSchoolTable(env, schoolId);
  if (schoolId !== null && table.name === null)
    throw new AppError('common.errValidation', { extra: { fields: { school_id: 'schools.validation.unknown' } } });
  const length = (table.periods ?? BUILTIN_PERIODS).length;
  const blockingWhere = and(
    eq(courses.ownerId, userId),
    isNull(courses.periodsJson),
    isNull(courses.deletedAt),
    gte(courseMeetings.periodTo, length),
  );
  // The same conditions again, so a binding or a role that arrived since the read wins.
  const allowed = {
    self: and(
      local ? sql`NOT (${users.role} = 'admin' AND ${users.adminScope} = 'school')` : undefined,
      sql`NOT EXISTS (SELECT 1 FROM user_school_identities i JOIN schools s ON s.uniauth_id = i.uniauth_school_id
        WHERE i.user_id = ${userId} AND s.id IS DISTINCT FROM ${schoolId}::text)`,
    ),
    school: ne(users.role, 'admin'),
    admin: undefined,
  }[opts.by];
  const update = db
    .update(users)
    .set({ schoolId, ...(opts.touch ? { updatedAt: now() } : {}) })
    .where(
      and(
        eq(users.id, userId),
        isNull(users.deletedAt),
        allowed,
        notExists(
          db
            .select({ x: sql`1` })
            .from(courseMeetings)
            .innerJoin(courses, eq(courses.id, courseMeetings.courseId))
            .where(blockingWhere),
        ),
      ),
    );
  // A graduate or a transfer is free again; the next sign-in through a school binds anew.
  const written =
    opts.by === 'admin'
      ? await writeCounted(db, update.returning({ x: sql`1` }), [
          db
            .update(userSchoolIdentities)
            .set({ uniauthSchoolId: null })
            .where(
              and(
                eq(userSchoolIdentities.userId, userId),
                sql`${userSchoolIdentities.uniauthSchoolId} IS DISTINCT FROM (SELECT uniauth_id FROM schools WHERE id = ${schoolId}::text)`,
                firstApplied,
              ),
            ),
        ])
      : writtenRows(await update);
  if (written === 0) {
    const [n] = await db
      .select({ n: countDistinct(courses.id) })
      .from(courseMeetings)
      .innerJoin(courses, eq(courses.id, courseMeetings.courseId))
      .where(blockingWhere);
    // No course in the way: it was the condition above.
    if (!n?.n && opts.by !== 'admin') throw new AppError('users.errSchoolManaged');
    throw new AppError('common.errValidation', {
      extra: { fields: { school_id: 'courses.validation.periodsMeetingOutOfRange' }, course_count: n?.n ?? 0 },
    });
  }
  await bumpVersion(env, SCHOOL_PERIODS_NS);
}
