/**
 * One member as stored, the seating order, and putting a removed member back (SDD §22.12, docs/11-mcp-server.md §8). Names are the
 * stored ones, not rendered per viewer, so that two people read the same.
 */
import { and, asc, eq, gte, isNull, sql } from 'drizzle-orm';
import { courseMembers, createDb, groupMembers, groups, runBatch, users, type Database } from '../../db';
import { read, runRead } from '../../db/read';
import type { Env } from '../../env';
import { AppError } from '../../lib/errors';
import { POLICY } from '../../lib/policy';
import { now } from '../../lib/time';
import { auditInsert, type RequestMeta } from '../admin/audit';
import { courseNs, userCoursesNs } from '../courses/courses';
import type { CourseRole } from '../courses/membership';
import { oneWrite } from '../courses/oneWrite';
import { notifyRosterChanged } from '../live/liveClient';
import { capacityCheck, isCapacityExceeded, lockCourse, staffCheck, staffLimit, studentNoFreeCheck } from './capacity';
import { bumpStatsRev, isUniqueViolation, openFreezeStmt, studentNoHeldStmt } from './members';
import { settledStateSql, takenNoSql } from './studentNo';

const RESTORABLE = POLICY.AI_CHANGE_RETENTION;

/** Read one active member; rides the sign-in check on GET /courses/:cid/members/:uid. */
export const memberOfRead = (db: Database, cid: string, userId: string) =>
  read(
    [
      db
        .select({
          user_id: courseMembers.userId,
          display_name: users.displayName,
          course_role: courseMembers.courseRole,
          student_no: courseMembers.studentNo,
          student_no_state: courseMembers.studentNoState,
          student_no_taken: takenNoSql,
          seat_no: courseMembers.seatNo,
          auditing: courseMembers.auditing,
          group_id: groups.id,
          group_name: groups.name,
        })
        .from(courseMembers)
        .innerJoin(users, eq(users.id, courseMembers.userId))
        .leftJoin(groupMembers, and(eq(groupMembers.courseId, courseMembers.courseId), eq(groupMembers.userId, courseMembers.userId)))
        .leftJoin(groups, and(eq(groups.id, groupMembers.groupId), isNull(groups.deletedAt)))
        .where(and(eq(courseMembers.courseId, cid), eq(courseMembers.userId, userId), eq(courseMembers.status, 'active')))
        .limit(1),
    ],
    ([[m]]) => m ?? null,
  );

export type MemberOfRow = ReturnType<ReturnType<typeof memberOfRead>['of']>;

export function memberOfFrom(m: MemberOfRow) {
  if (m === null) throw new AppError('common.errNotFound');
  const { group_id, group_name, ...member } = m;
  return { ...member, group: group_id === null ? null : { id: group_id, name: group_name } };
}

/** GET /courses/{cid}/members/{uid}: an active member, or 404. */
export async function memberOf(env: Env, cid: string, userId: string) {
  const db = createDb(env.UNICOU_DB);
  return memberOfFrom(await runRead(db, memberOfRead(db, cid, userId)));
}

/** Read seating order; rides the sign-in check on GET /courses/:cid/members/order. */
export const seatOrderRead = (db: Database, cid: string) =>
  read(
    [
      db
        .select({ user_id: courseMembers.userId, display_name: users.displayName })
        .from(courseMembers)
        .innerJoin(users, eq(users.id, courseMembers.userId))
        .where(and(eq(courseMembers.courseId, cid), eq(courseMembers.status, 'active'), eq(courseMembers.courseRole, 'student')))
        .orderBy(sql`COALESCE(${courseMembers.seatNo}, 1000000000)`, asc(courseMembers.createdAt), asc(courseMembers.userId)),
    ],
    ([order]) => ({ order }),
  );

/** GET /courses/{cid}/members/order: every active student, by seat. */
export async function seatOrder(env: Env, cid: string) {
  const db = createDb(env.UNICOU_DB);
  return runRead(db, seatOrderRead(db, cid));
}

/**
 * POST /courses/{cid}/members/{uid}/restore: someone removed in the last 30 days is a member again as before: same role, student
 * number and auditing flag, the seat when it is still free, and the group named by `group_id` when it still exists. The rules of
 * adding them hold: a frozen roster, the limits, an account that may still hold the role, and only teachers put staff back.
 * Someone who is a member already stays as they are.
 */
export async function restoreMember(
  env: Env,
  cid: string,
  actor: { id: string; role: CourseRole },
  userId: string,
  groupId: string | null,
  meta: RequestMeta,
) {
  const db = createDb(env.UNICOU_DB);
  const mine = and(eq(courseMembers.courseId, cid), eq(courseMembers.userId, userId));
  const [[m], [freeze]] = await runBatch(db, [
    db
      .select({
        role: courseMembers.courseRole,
        status: courseMembers.status,
        removed_at: courseMembers.removedAt,
        student_no: courseMembers.studentNo,
        auditing: courseMembers.auditing,
        account: users.role,
        is_banned: users.isBanned,
      })
      .from(courseMembers)
      .innerJoin(users, and(eq(users.id, courseMembers.userId), isNull(users.deletedAt)))
      .where(mine)
      .limit(1),
    openFreezeStmt(db, cid),
  ]);
  const since = now() - RESTORABLE;
  if (m === undefined || (m.status === 'removed' && (m.removed_at ?? 0) < since)) throw new AppError('common.errNotFound');
  const student = m.role === 'student';
  if (!student && actor.role !== 'owner') throw new AppError('common.errForbidden');
  if (m.status === 'active') return { ...(await memberOf(env, cid, userId)), already_member: true };
  if (student && !m.auditing && freeze !== undefined) throw new AppError('roster.errFrozen');
  if (m.role === 'owner' && (m.account !== 'teacher' || m.is_banned)) throw new AppError('teachers.errNotTeacher');
  if (m.role === 'ta' && m.account !== 'ta' && m.account !== 'teacher') throw new AppError('tas.errNotEligible');
  const taken = () => new AppError('common.errValidation', { extra: { fields: { student_no: 'roster.validation.studentNoTaken' } } });
  if (student && (await studentNoHeldStmt(db, cid, m.student_no)).length > 0) throw taken();

  const seat = sql`CASE WHEN EXISTS (SELECT 1 FROM course_members o WHERE o.course_id = ${cid} AND o.status = 'active'
      AND o.seat_no = ${courseMembers.seatNo}) THEN (SELECT MAX(o.seat_no) + 1 FROM course_members o WHERE o.course_id = ${cid})
    ELSE ${courseMembers.seatNo} END`;
  const writes = [
    db
      .update(courseMembers)
      .set({
        status: 'active',
        removedAt: null,
        // Nobody else holds the number (below), so a conflict they left in is over, as in settleConflicts (studentNo.ts).
        ...(student
          ? {
              seatNo: seat,
              studentNoState: sql`CASE WHEN ${courseMembers.studentNoState} IS DISTINCT FROM 'conflict' THEN ${courseMembers.studentNoState}
                                       ELSE ${settledStateSql({ fromRoster: courseMembers.studentNoFromRoster, joinedVia: courseMembers.joinedVia })} END`,
            }
          : {}),
      })
      .where(and(mine, eq(courseMembers.status, 'removed'), gte(courseMembers.removedAt, since))),
    auditInsert(db, {
      actorId: actor.id,
      courseId: cid,
      action: 'roster.restore',
      targetType: 'user',
      targetId: userId,
      details: { role: m.role },
      ...meta,
    }),
    ...(student ? [bumpStatsRev(db, cid)] : []),
    ...(student && groupId !== null
      ? [
          db
            .insert(groupMembers)
            .select(
              sql`SELECT g.id, ${userId}, g.course_id FROM groups g WHERE g.id = ${groupId} AND g.course_id = ${cid} AND g.deleted_at IS NULL`,
            )
            .onConflictDoNothing(),
        ]
      : []),
  ];
  try {
    await oneWrite(db, writes, {
      first: lockCourse(cid),
      checks: student
        ? [
            capacityCheck(cid, 'roster', 1),
            studentNoFreeCheck(cid, userId, sql`(SELECT student_no FROM course_members WHERE course_id = ${cid} AND user_id = ${userId})`),
          ]
        : [staffCheck(cid, userId)],
      bump: [courseNs(cid), userCoursesNs(userId)],
    });
  } catch (e) {
    if (isCapacityExceeded(e, 'roster')) throw new AppError('courses.errRosterFull');
    if (isCapacityExceeded(e, 'staff')) throw staffLimit();
    if (isCapacityExceeded(e, 'student_no') || isUniqueViolation(e, 'student_no')) throw taken();
    throw e;
  }
  await notifyRosterChanged(env, cid, { groups: student, users: [userId] });
  return { ...(await memberOf(env, cid, userId)), already_member: false };
}
