/**
 * Teacher invitation links (SDD §22.114, migration 0043). Whoever decides on a school's teachers makes one; who opens it sends
 * the ordinary teacher application with the school filled in and marked invited. A link never grants the role: the school
 * approves the application (services/accounts/teacherApplications.ts). Many people may use one link until it expires or is
 * ended. Only the token's hash is kept, so the link is shown once.
 */
import { and, desc, eq, gt, isNull, sql } from 'drizzle-orm';
import { createDb, schools, teacherApplications, teacherInvites, users } from '../../db';
import { outer } from '../../lib/sql';
import type { Env } from '../../env';
import { limitReached } from '../../lib/caps';
import { randomToken, sha256Hex } from '../../lib/crypto';
import { AppError } from '../../lib/errors';
import { uuidv7 } from '../../lib/ids';
import { POLICY } from '../../lib/policy';
import { now } from '../../lib/time';
import { writeCounted } from '../../lib/writeTogether';
import { auditInsert, type RequestMeta } from '../admin/audit';
import type { GlobalRole } from './users';

const TOKEN = /^[A-Za-z0-9_-]{43}$/;
/** The console shows the newest links only. */
const LISTED = 50;

export async function listTeacherInvites(env: Env, schoolId: string) {
  const db = createDb(env.UNICOU_DB);
  const rows = await db
    .select({
      id: teacherInvites.id,
      created_at: teacherInvites.createdAt,
      expires_at: teacherInvites.expiresAt,
      ended_at: teacherInvites.endedAt,
      creator_id: teacherInvites.createdBy,
      creator_name: users.displayName,
      used: sql<number>`(SELECT COUNT(DISTINCT ${teacherApplications.userId}) FROM ${teacherApplications}
        WHERE ${teacherApplications.inviteId} = ${outer(teacherInvites.id)})`.mapWith(Number),
    })
    .from(teacherInvites)
    .leftJoin(users, eq(users.id, teacherInvites.createdBy))
    .where(eq(teacherInvites.schoolId, schoolId))
    .orderBy(desc(teacherInvites.createdAt), desc(teacherInvites.id))
    .limit(LISTED);
  const t = now();
  return {
    results: rows.map(({ creator_id, creator_name, ...r }) => ({
      ...r,
      active: r.ended_at === null && r.expires_at > t,
      created_by: creator_id === null ? null : { id: creator_id, display_name: creator_name ?? '' },
    })),
  };
}

export async function createTeacherInvite(env: Env, actorId: string, schoolId: string, meta: RequestMeta) {
  const db = createDb(env.UNICOU_DB);
  const token = randomToken();
  const id = uuidv7();
  const t = now();
  const expiresAt = t + POLICY.TEACHER_INVITE_TTL;
  // In the column order of the table; nothing is inserted for an unknown school or past the limit.
  const insert = db
    .insert(teacherInvites)
    .select(
      sql`SELECT ${id}, s.id, ${await sha256Hex(token)}, ${actorId}, ${t}::bigint, ${expiresAt}::bigint, NULL::bigint FROM ${schools} s
        WHERE s.id = ${schoolId} AND (SELECT COUNT(*) FROM ${teacherInvites} i
          WHERE i.school_id = ${schoolId} AND i.ended_at IS NULL AND i.expires_at > ${t}) < ${POLICY.TEACHER_INVITE_MAX}`,
    )
    .returning({ id: teacherInvites.id });
  const made = await writeCounted(db, insert, [
    auditInsert(db, {
      actorId,
      action: 'teacher_invite.create',
      targetType: 'teacher_invite',
      targetId: id,
      details: { school_id: schoolId },
      schoolId,
      ...meta,
    }),
  ]);
  if (made === 0) {
    const [school] = await db.select({ id: schools.id }).from(schools).where(eq(schools.id, schoolId)).limit(1);
    if (!school) throw new AppError('common.errNotFound');
    throw limitReached('teacher_invites', POLICY.TEACHER_INVITE_MAX);
  }
  return { id, token, expires_at: expiresAt };
}

export async function endTeacherInvite(env: Env, actorId: string, schoolId: string, inviteId: string, meta: RequestMeta): Promise<void> {
  const db = createDb(env.UNICOU_DB);
  const end = db
    .update(teacherInvites)
    .set({ endedAt: now() })
    .where(and(eq(teacherInvites.id, inviteId), eq(teacherInvites.schoolId, schoolId), isNull(teacherInvites.endedAt)))
    .returning({ id: teacherInvites.id });
  const ended = await writeCounted(db, end, [
    auditInsert(db, {
      actorId,
      action: 'teacher_invite.end',
      targetType: 'teacher_invite',
      targetId: inviteId,
      details: { school_id: schoolId },
      schoolId,
      ...meta,
    }),
  ]);
  if (ended === 0) throw new AppError('common.errNotFound');
}

/**
 * The working link behind [token], for [userId]. Unknown, ended and expired are one answer. An account that its school
 * sign-in binds to another school is refused (the same rule as choosing a school, services/schools/schools.ts).
 */
export async function usableInvite(env: Env, userId: string, token: string) {
  if (!TOKEN.test(token)) throw new AppError('users.errTeacherInviteInvalid');
  const [row] = await createDb(env.UNICOU_DB)
    .select({
      id: teacherInvites.id,
      school_id: teacherInvites.schoolId,
      school_name: schools.name,
      expires_at: teacherInvites.expiresAt,
      bound: sql<string | null>`(SELECT s.id FROM user_school_identities i JOIN schools s ON s.uniauth_id = i.uniauth_school_id
        WHERE i.user_id = ${userId})`,
    })
    .from(teacherInvites)
    .innerJoin(schools, eq(schools.id, teacherInvites.schoolId))
    .where(and(eq(teacherInvites.tokenHash, await sha256Hex(token)), isNull(teacherInvites.endedAt), gt(teacherInvites.expiresAt, now())))
    .limit(1);
  if (!row) throw new AppError('users.errTeacherInviteInvalid');
  if (row.bound !== null && row.bound !== row.school_id) throw new AppError('users.errTeacherInviteOtherSchool');
  return row;
}

/** POST /me/teacher-invite/open: what the App fills the application with. Only a student has one to send. */
export async function openTeacherInvite(env: Env, auth: { userId: string; role: GlobalRole }, token: string) {
  const invite = await usableInvite(env, auth.userId, token);
  if (auth.role === 'teacher') throw new AppError('users.errAlreadyTeacher');
  if (auth.role !== 'student') throw new AppError('common.errForbidden');
  return { school: { id: invite.school_id, name: invite.school_name }, expires_at: invite.expires_at };
}
