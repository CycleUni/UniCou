/**
 * Teaching assistants (T-AUTH-02; SDD §6.6, D-11). Owner only (route guard).
 *  - Invite by e-mail. Unknown e-mail → a pending invitation: a new unactivated account with global role `ta` and no
 *    password; nothing is mailed. The TA claims it by signing in with Google / Apple under that address before it
 *    expires (accounts/invitations.ts). No `ta_` accounts are made (D-11).
 *  - Existing accounts must be global `ta` or `teacher` (teachers may assist in others' courses);
 *    student and admin accounts are refused with tas.errNotEligible (a student account cannot hold a
 *    staff seat; admins have no course rights by design). The owner cannot invite themselves.
 *  - Already an active TA → 200 (idempotent). A removed TA is re-activated.
 *  - At most COURSE_STAFF_MAX staff per course, teachers and pending invitations included (409 courses.errStaffLimit, SDD §22.73).
 *  - Removal flips course_members.status to `removed` (history kept) and closes the TA's live sockets.
 */
import { and, eq, sql } from 'drizzle-orm';
import { courseMembers, createDb, type Database, users, runBatch } from '../../db';
import type { Env } from '../../env';
import { bumpVersions } from '../../lib/cache';
import { activateInvited, inviteId } from '../accounts/uniauth';
import { AppError } from '../../lib/errors';
import { now } from '../../lib/time';
import { inviteExpiry, renewInvitesQuietly } from '../accounts/invitations';
import { normaliseEmail, findUserByEmail } from '../accounts/users';
import { auditInsert, type RequestMeta } from '../admin/audit';
import { courseNs, userCoursesNs } from '../courses/courses';
import { assertStaffRoom, lockCourse, staffBatch, staffGuard } from './capacity';
import { notifyRosterChanged } from '../live/liveClient';
import { membershipOf } from './members';

interface TaRow {
  user_id: string;
  email: string;
  display_name: string;
  role: string;
  activated_at: number | null;
  joined_via: string;
  created_at: number;
}

const toTaJson = (r: TaRow) => ({
  user_id: r.user_id,
  email: r.email,
  display_name: r.display_name,
  global_role: r.role,
  activated: r.activated_at !== null,
  added_at: r.created_at,
});

function selectTaRows(db: Database) {
  return db
    .select({
      user_id: courseMembers.userId,
      email: users.email,
      display_name: users.displayName,
      role: users.role,
      activated_at: users.activatedAt,
      joined_via: courseMembers.joinedVia,
      created_at: courseMembers.createdAt,
    })
    .from(courseMembers)
    .innerJoin(users, eq(users.id, courseMembers.userId));
}

export async function listTas(env: Env, cid: string) {
  const results: TaRow[] = await selectTaRows(createDb(env.UNICOU_DB))
    .where(and(eq(courseMembers.courseId, cid), eq(courseMembers.courseRole, 'ta'), eq(courseMembers.status, 'active')))
    .orderBy(courseMembers.createdAt, courseMembers.userId);
  return { results: results.map(toTaJson) };
}

function placeholderName(email: string): string {
  return (email.split('@')[0] ?? email).slice(0, 50) || email.slice(0, 50);
}

export async function addTa(
  env: Env,
  cid: string,
  actorId: string,
  input: { email: string; display_name?: string | undefined },
  meta: RequestMeta,
): Promise<{ ta: ReturnType<typeof toTaJson>; created_account: boolean; already_member: boolean }> {
  const db = createDb(env.UNICOU_DB);
  const email = normaliseEmail(input.email);
  let user = await findUserByEmail(env, email);
  let created = false;
  if (user === null) {
    await assertStaffRoom(db, cid);
    const activated = new Set<string>();
    const id = await inviteId(env, email, input.display_name ?? placeholderName(email), activated);
    const t = now();
    await db
      .insert(users)
      .values({
        id,
        email,
        displayName: input.display_name ?? placeholderName(email),
        role: 'ta',
        inviteExpiresAt: inviteExpiry(t),
        createdAt: t,
        updatedAt: t,
      })
      .onConflictDoNothing();
    await activateInvited(env, activated);
    user = await findUserByEmail(env, email);
    created = user?.id === id;
  }
  if (user === null) throw new AppError('common.errInternal');
  if (user.id === actorId) throw new AppError('tas.errIsOwner');
  if (user.role !== 'ta' && user.role !== 'teacher') throw new AppError('tas.errNotEligible');

  const existing = await membershipOf(env, cid, user.id);
  let already = false;
  if (existing?.status === 'active') {
    if (existing.course_role === 'owner') throw new AppError('tas.errIsOwner');
    if (existing.course_role !== 'ta') throw new AppError('tas.errNotEligible');
    already = true;
  } else if (existing !== null && existing.course_role !== 'ta') {
    // A removed student seat cannot be turned into a staff seat (keeps the student's history intact).
    throw new AppError('tas.errNotEligible');
  } else {
    const t = now();
    await staffBatch(db, [
      lockCourse(cid),
      staffGuard(cid, user.id),
      db
        .insert(courseMembers)
        .values({ courseId: cid, userId: user.id, courseRole: 'ta', joinedVia: 'invite', status: 'active', createdAt: t })
        .onConflictDoUpdate({
          target: [courseMembers.courseId, courseMembers.userId],
          set: { status: 'active', removedAt: null, joinedVia: 'invite' },
          setWhere: sql`${courseMembers.status} = 'removed' AND ${courseMembers.courseRole} = 'ta'`,
        }),
      auditInsert(db, {
        actorId,
        courseId: cid,
        action: 'course.ta_add',
        targetType: 'user',
        targetId: user.id,
        details: { created_account: created },
        ...meta,
      }),
    ]);
    await bumpVersions(env, [userCoursesNs(user.id), courseNs(cid)]);
    await notifyRosterChanged(env, cid);
  }
  // A pending invitation (new or never activated) runs INVITE_TTL from every invite; nothing is mailed.
  if (user.activated_at === null) await renewInvitesQuietly(env, [user.id]);

  const [row] = await selectTaRows(db)
    .where(and(eq(courseMembers.courseId, cid), eq(courseMembers.userId, user.id)))
    .limit(1);
  if (!row) throw new AppError('common.errInternal');
  return { ta: toTaJson(row), created_account: created, already_member: already };
}

export async function removeTa(env: Env, cid: string, actorId: string, userId: string, meta: RequestMeta): Promise<void> {
  const existing = await membershipOf(env, cid, userId);
  if (existing === null || existing.course_role !== 'ta') throw new AppError('common.errNotFound');
  if (existing.status === 'removed') return; // idempotent
  const t = now();
  const db = createDb(env.UNICOU_DB);
  await runBatch(db, [
    db
      .update(courseMembers)
      .set({ status: 'removed', removedAt: t })
      .where(
        and(
          eq(courseMembers.courseId, cid),
          eq(courseMembers.userId, userId),
          eq(courseMembers.courseRole, 'ta'),
          eq(courseMembers.status, 'active'),
        ),
      ),
    auditInsert(db, { actorId, courseId: cid, action: 'course.ta_remove', targetType: 'user', targetId: userId, ...meta }),
  ]);
  await bumpVersions(env, [userCoursesNs(userId), courseNs(cid)]);
  // One call: the staff screens reload, the removed TA hears it and their sockets are closed (4003).
  await notifyRosterChanged(env, cid, { users: [userId], kick: [userId] });
}
