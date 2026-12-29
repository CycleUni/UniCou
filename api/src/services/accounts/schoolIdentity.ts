/**
 * What a sign-in through UniAuth tells UniCou about the person's school (SDD §22.42; AUTH_BACKEND=uniauth only). A
 * school sign-in names the school and may give a student number and an affiliation; any other sign-in leaves only the
 * confirmed address, matched to a school by its domain. The account's school and student number are filled in when
 * empty, never overwritten. A student the school calls staff becomes a teacher.
 */
import { callAuth, READ_RETRIES } from '../../lib/uniauthCall';
import { and, eq, isNotNull, isNull, sql } from 'drizzle-orm';
import { createDb, schools, userSchoolIdentities, users, writtenRows } from '../../db';
import type { Env } from '../../env';
import { AppError } from '../../lib/errors';
import { log } from '../../lib/log';
import { now } from '../../lib/time';
import type { UniAuthExchange } from '../../lib/uniauth';
import { auditInsert } from '../admin/audit';
import { schoolForUniauthId } from '../schools/registry';
import { setUserSchool } from '../schools/schools';
import { isStaffAffiliation } from '../schools/staffRules';
import { approvedBySchoolSignIn } from './teacherApplications';
import { unwrapAuth } from './uniauth';
import { findUserById, type UserRow } from './users';

/** Well-known consumer mail providers that never belong to a school domain. */
const CONSUMER_DOMAINS = new Set([
  'gmail.com',
  'googlemail.com',
  'icloud.com',
  'me.com',
  'mac.com',
  'outlook.com',
  'hotmail.com',
  'live.com',
  'msn.com',
  'yahoo.com',
  'yahoo.com.tw',
  'yahoo.com.hk',
  'proton.me',
  'protonmail.com',
  'qq.com',
  '163.com',
  '126.com',
]);

function domainOfEmail(email: string): string {
  const at = email.lastIndexOf('@');
  return at === -1 ? '' : email.slice(at + 1).toLowerCase();
}

function parseDomains(raw: string | null): string[] {
  if (raw === null) return [];
  try {
    const v: unknown = JSON.parse(raw);
    return Array.isArray(v) ? v.filter((x): x is string => typeof x === 'string') : [];
  } catch {
    return [];
  }
}

/** Match an address against local mirrored registry schools (exact or parent domain, longest match wins). */
async function matchLocalSchoolByEmail(env: Env, domain: string): Promise<string | null> {
  if (domain === '') return null;
  const rows = await createDb(env.UNICOU_DB)
    .select({ id: schools.id, domainsJson: schools.uniauthDomainsJson })
    .from(schools)
    .where(and(eq(schools.uniauthActive, true), isNotNull(schools.uniauthDomainsJson)));
  let bestId: string | null = null;
  let bestLen = -1;
  for (const row of rows) {
    for (const d of parseDomains(row.domainsJson)) {
      const base = d.toLowerCase();
      if (base !== '' && (domain === base || domain.endsWith(`.${base}`)) && base.length > bestLen) {
        bestId = row.id;
        bestLen = base.length;
      }
    }
  }
  return bestId;
}

/**
 * Fill in the account's school if it has none. Never for admins: a school admin's school is what they administer. True
 * when the account may have changed.
 */
async function adoptSchool(env: Env, user: UserRow, schoolId: string): Promise<boolean> {
  if (user.school_id !== null || user.role === 'admin') return false;
  try {
    await setUserSchool(env, user.id, schoolId, { touch: true });
  } catch (e) {
    // The teacher's timetable does not fit that school's periods: they choose it themselves, with the explanation.
    if (!(e instanceof AppError)) throw e;
  }
  return true;
}

/** True when the account may have changed. */
async function fromSchoolSignIn(
  env: Env,
  user: UserRow,
  uniauthSchoolId: string,
  claims: { studentNo?: string; affiliation?: string },
): Promise<boolean> {
  const db = createDb(env.UNICOU_DB);
  let changed = false;
  const said = {
    uniauthSchoolId,
    studentNo: claims.studentNo ?? null,
    affiliation: claims.affiliation ?? null,
    verifiedAt: now(),
  };
  await db
    .insert(userSchoolIdentities)
    .values({ userId: user.id, ...said })
    .onConflictDoUpdate({ target: userSchoolIdentities.userId, set: said });
  if (user.default_student_no === null && claims.studentNo !== undefined) {
    await db
      .update(users)
      .set({ defaultStudentNo: claims.studentNo, updatedAt: now() })
      .where(and(eq(users.id, user.id), isNull(users.defaultStudentNo)));
    changed = true;
  }
  const school = await schoolForUniauthId(env, uniauthSchoolId);
  if (school === null) return changed;
  if (await adoptSchool(env, user, school.id)) changed = true;
  if (user.role !== 'student' || school.uniauthActive === false || !isStaffAffiliation(claims.affiliation, school)) return changed;
  const res = await db
    .update(users)
    .set({ role: 'teacher', updatedAt: now() })
    .where(
      and(
        eq(users.id, user.id),
        eq(users.role, 'student'),
        isNull(users.deletedAt),
        sql`NOT EXISTS (SELECT 1 FROM user_school_identities i WHERE i.user_id = ${user.id} AND i.auto_teacher_blocked_at IS NOT NULL)`,
      ),
    );
  if (writtenRows(res) === 0) return changed;
  await auditInsert(db, {
    actorId: null,
    action: 'teacher.auto_approve',
    targetType: 'user',
    targetId: user.id,
    details: { via: 'sso', school_id: school.id },
  });
  await approvedBySchoolSignIn(env, user.id);
  return true;
}

/**
 * Apply it after a sign-in, and answer the account as it is then. Best effort: nothing here may keep someone from
 * signing in, and the next sign-in tries again. [stale]: something was written since [user] was read (syncConsent).
 */
export async function applySchoolIdentity(env: Env, user: UserRow, ctx: UniAuthExchange['ctx'], stale: boolean): Promise<UserRow> {
  if (user.is_banned === 1 || user.is_active === 0) return user;
  let changed = true; // after a failure too: part of it may have been written
  try {
    if (ctx?.schoolId !== undefined) {
      changed = await fromSchoolSignIn(env, user, ctx.schoolId, ctx.schoolClaims ?? {});
    } else if (user.school_id !== null || user.role === 'admin') {
      changed = false;
    } else {
      const domain = domainOfEmail(user.email);
      if (domain === '' || CONSUMER_DOMAINS.has(domain)) {
        changed = false;
      } else {
        const localSchoolId = await matchLocalSchoolByEmail(env, domain);
        if (localSchoolId !== null) {
          changed = await adoptSchool(env, user, localSchoolId);
        } else {
          const match = unwrapAuth(
            await callAuth(() => env.UNICOU_AUTH.matchSchoolByEmail({ email: user.email }), {
              name: 'matchSchoolByEmail',
              retries: READ_RETRIES,
            }),
          );
          if (match === null) {
            changed = false;
          } else {
            const school = await schoolForUniauthId(env, match.id);
            changed = school === null ? false : await adoptSchool(env, user, school.id);
          }
        }
      }
    }
  } catch (e) {
    log('warn', { msg: 'uniauth.school_identity_failed', err: e instanceof Error ? e.message : String(e) });
  }
  return changed || stale ? ((await findUserById(env, user.id)) ?? user) : user;
}

/** An admin said this person is not a teacher (or, with [blocked] false, that they are): remember it. */
export async function setAutoTeacherBlocked(env: Env, userId: string, blocked: boolean): Promise<void> {
  const value = blocked ? now() : null;
  await createDb(env.UNICOU_DB)
    .insert(userSchoolIdentities)
    .values({ userId, autoTeacherBlockedAt: value })
    .onConflictDoUpdate({ target: userSchoolIdentities.userId, set: { autoTeacherBlockedAt: value } });
}

export async function isAutoTeacherBlocked(env: Env, userId: string): Promise<boolean> {
  const [row] = await createDb(env.UNICOU_DB)
    .select({ at: userSchoolIdentities.autoTeacherBlockedAt })
    .from(userSchoolIdentities)
    .where(eq(userSchoolIdentities.userId, userId))
    .limit(1);
  return row?.at != null;
}
