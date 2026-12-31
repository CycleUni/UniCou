/**
 * Teacher applications (A-07, SDD §22.33; migration 0001_init.sql).
 *
 * Self-service is reviewed: a student submits only the school (migration 0001_init.sql: no unit / title or note any more — the
 * reviewer sees the account's own name and email); the admins of that school (or the platform admins when no school is
 * named) approve or reject it, with a reason the applicant sees. While it waits the account is
 * an ordinary student. Approval makes a student a teacher in the same D1 batch; auth re-reads the role on every request
 * (middleware/auth.ts), so the very next request may create courses — no token change, no sign-out.
 *
 * Trusted sources make a teacher without review and close the pending application (closePendingApplication):
 * school sign-in that calls the person staff, the school's roster sync, an admin setting the role. A ban /
 * deactivation, account deletion and account merging close it too. Every transition is audited.
 *
 * AUTH_BACKEND=uniauth (SDD §22.42): an application also records whether the address is the named school's (the
 * reviewer sees it), and a school that tells staff from students by mail domain can have it approved on the spot.
 */
import { and, desc, eq, exists, isNotNull, isNull, lt, or, sql, type SQL } from 'drizzle-orm';
import { alias } from 'drizzle-orm/pg-core';
import {
  createDb,
  schools,
  selfTeachers,
  teacherApplications,
  teacherInvites,
  users,
  type Database,
  runBatch,
  writtenRows,
} from '../../db';
import { read, runRead } from '../../db/read';
import type { Env } from '../../env';
import { type Cursor, toPage } from '../../lib/cursor';
import { AppError } from '../../lib/errors';
import { uuidv7 } from '../../lib/ids';
import { POLICY } from '../../lib/policy';
import { now } from '../../lib/time';
import { firstApplied, writeCounted, writeTogether } from '../../lib/writeTogether';
import { auditInsert, type RequestMeta } from '../admin/audit';
import { assertAdministersNothing } from '../admin/staff';
import { enqueueDeliveries } from '../notify/push';
import { isUniqueViolation } from '../roster/members';
import { isSchoolEmail, staffEmailApproves } from '../schools/staffRules';
import { isAutoTeacherBlocked, setAutoTeacherBlocked } from './schoolIdentity';
import { settleSelfTeacher } from './selfTeachers';
import { uniauthEnabled } from './uniauth';
import { usableInvite } from './teacherInvites';
import { findUserById, parseNotifyPrefs, type GlobalRole } from './users';

export type ApplicationStatus = 'pending' | 'approved' | 'rejected' | 'withdrawn';
export type ClosedVia = 'self' | 'admin' | 'sso' | 'roster' | 'merge' | 'ban' | 'delete';

const appCols = {
  id: teacherApplications.id,
  user_id: teacherApplications.userId,
  school_id: teacherApplications.schoolId,
  school_name: schools.name,
  status: teacherApplications.status,
  reject_reason: teacherApplications.rejectReason,
  reviewed_by: teacherApplications.reviewedBy,
  reviewed_at: teacherApplications.reviewedAt,
  closed_via: teacherApplications.closedVia,
  created_at: teacherApplications.createdAt,
  updated_at: teacherApplications.updatedAt,
};

type AppRow = {
  id: string;
  user_id: string;
  school_id: string | null;
  school_name: string | null;
  status: ApplicationStatus;
  reject_reason: string | null;
  reviewed_by: string | null;
  reviewed_at: number | null;
  closed_via: ClosedVia | null;
  created_at: number;
  updated_at: number;
};

/** The applicant's view of one application (GET /me, /me/teacher-application). */
export function applicationJson(r: AppRow) {
  return {
    id: r.id,
    school: r.school_id === null ? null : { id: r.school_id, name: r.school_name ?? '' },
    status: r.status,
    reject_reason: r.reject_reason,
    closed_via: r.closed_via,
    created_at: r.created_at,
    reviewed_at: r.reviewed_at,
    updated_at: r.updated_at,
  };
}

/**
 * `{status, application}` for the user: the latest application decides — none (never applied, the latest was
 * withdrawn, or it was approved but the account is no longer a teacher, e.g. an admin set it back to student) /
 * pending / approved / rejected (`application.reject_reason` says why; a new one may be submitted). [role] is the
 * account's current global role.
 */
export function teacherApplicationRead(db: Database, userId: string | SQL) {
  const latest = db
    .select(appCols)
    .from(teacherApplications)
    .leftJoin(schools, eq(schools.id, teacherApplications.schoolId))
    .where(eq(teacherApplications.userId, userId))
    .orderBy(desc(teacherApplications.createdAt), desc(teacherApplications.id))
    .limit(1);
  return read([latest], ([[row]]) => (role: GlobalRole) => {
    const status: 'none' | Exclude<ApplicationStatus, 'withdrawn'> =
      row === undefined || row.status === 'withdrawn' || (row.status === 'approved' && role !== 'teacher') ? 'none' : row.status;
    return { status, application: row === undefined ? null : applicationJson(row) };
  });
}

export async function teacherApplicationState(env: Env, userId: string, role: GlobalRole) {
  const db = createDb(env.UNICOU_DB);
  return (await runRead(db, teacherApplicationRead(db, userId)))(role);
}

const pendingIdStmt = (db: Database, userId: string) =>
  db
    .select({ id: teacherApplications.id })
    .from(teacherApplications)
    .where(and(eq(teacherApplications.userId, userId), eq(teacherApplications.status, 'pending')))
    .limit(1);

async function pendingIdOf(db: Database, userId: string): Promise<string | null> {
  const [row] = await pendingIdStmt(db, userId);
  return row?.id ?? null;
}

/**
 * Statements closing application [appId] (if still pending) and auditing it, for the caller's batch. `outcome`:
 * approved when the account is (now) a teacher, withdrawn otherwise.
 */
export function closeApplicationStmts(
  db: Database,
  appId: string,
  how: { userId: string; outcome: 'approved' | 'withdrawn'; via: Exclude<ClosedVia, 'self'>; actorId: string | null; t: number },
) {
  return [
    db
      .update(teacherApplications)
      .set({ status: how.outcome, closedVia: how.via, reviewedBy: how.actorId, reviewedAt: how.t, updatedAt: how.t })
      .where(and(eq(teacherApplications.id, appId), eq(teacherApplications.status, 'pending'))),
    auditInsert(db, {
      actorId: how.actorId,
      action: 'teacher_application.close',
      targetType: 'teacher_application',
      targetId: appId,
      details: { user_id: how.userId, status: how.outcome, via: how.via },
    }),
  ] as const;
}

/** Closes [userId]'s pending application, if any (trusted sources, bans, deletion). Returns whether one was closed. */
export async function closePendingApplication(
  env: Env,
  userId: string,
  how: { outcome: 'approved' | 'withdrawn'; via: Exclude<ClosedVia, 'self'>; actorId: string | null },
): Promise<boolean> {
  const db = createDb(env.UNICOU_DB);
  const id = await pendingIdOf(db, userId);
  if (id === null) return false;
  const [close, audited] = closeApplicationStmts(db, id, { ...how, userId, t: now() });
  const res = await writeTogether(db, [audited, close]);
  return writtenRows(res) > 0;
}

/** The school's sign-in made this person a teacher: a pending application is approved, and they are told. */
export async function approvedBySchoolSignIn(env: Env, userId: string): Promise<void> {
  const id = await pendingIdOf(createDb(env.UNICOU_DB), userId);
  if (id === null) return;
  if (await closePendingApplication(env, userId, { outcome: 'approved', via: 'sso', actorId: null }))
    await notifyResult(env, id, userId, 'approved');
}

/** Pending application ids of both accounts, read before a merge (services/accounts/linking.ts). */
export async function pendingIdsForMerge(env: Env, me: string, other: string) {
  const db = createDb(env.UNICOU_DB);
  const [[mineRow], [theirsRow]] = await runBatch(db, [pendingIdStmt(db, me), pendingIdStmt(db, other)]);
  return { mine: mineRow?.id ?? null, theirs: theirsRow?.id ?? null };
}

// ── the applicant ───────────────────────────────────────
export async function submitTeacherApplication(
  env: Env,
  userId: string,
  input: { school_id: string | null; invite?: string | undefined },
  meta: RequestMeta,
) {
  const user = await findUserById(env, userId);
  if (user === null) throw new AppError('common.errUnauthorized');
  if (user.role === 'teacher') throw new AppError('users.errAlreadyTeacher');
  // Global TAs and admins are set by admins only.
  if (user.role !== 'student') throw new AppError('common.errForbidden');
  const db = createDb(env.UNICOU_DB);
  let school: typeof schools.$inferSelect | undefined;
  if (input.school_id !== null) {
    [school] = await db.select().from(schools).where(eq(schools.id, input.school_id)).limit(1);
    if (!school) throw new AppError('common.errValidation', { extra: { fields: { school_id: 'schools.validation.unknown' } } });
  }
  // Checked again here (SDD §22.114): the link may have ended since it was opened.
  const invite = input.invite === undefined ? null : await usableInvite(env, userId, input.invite);
  if (invite !== null && invite.school_id !== input.school_id)
    throw new AppError('common.errValidation', { extra: { fields: { school_id: 'common.validation.invalid_value' } } });
  const confirmed = uniauthEnabled(env) && user.email_verified_at !== null && school !== undefined;
  const schoolEmail = confirmed && school !== undefined && isSchoolEmail(user.email, school);
  const id = uuidv7();
  const t = now();
  try {
    await writeTogether(db, [
      db.insert(teacherApplications).values({
        id,
        userId,
        schoolId: input.school_id,
        status: 'pending',
        schoolEmail,
        inviteId: invite?.id ?? null,
        createdAt: t,
        updatedAt: t,
      }),
      auditInsert(db, {
        actorId: userId,
        action: 'teacher_application.submit',
        targetType: 'teacher_application',
        targetId: id,
        details: { school_id: input.school_id, ...(invite === null ? {} : { invite_id: invite.id }) },
        ...meta,
      }),
    ]);
  } catch (e) {
    if (isUniqueViolation(e)) throw new AppError('users.errTeacherApplicationPending');
    throw e;
  }
  const byStaffEmail =
    confirmed && school !== undefined && staffEmailApproves(user.email, school) && !(await isAutoTeacherBlocked(env, userId));
  // TEACHER_REVIEW=0 (self-service): ticking "I am a teacher" is enough; no one reviews it. An invited application waits for
  // the school all the same: a link never leads to the role without somebody's decision (SDD §22.114).
  if (env.TEACHER_REVIEW === '0' && invite === null) {
    await approveBySelf(env, { appId: id, userId, schoolId: input.school_id, proven: byStaffEmail }, meta);
    return teacherApplicationState(env, userId, 'teacher');
  }
  if (byStaffEmail && school !== undefined) {
    await approveByStaffEmail(env, id, userId, school.id, meta);
    return teacherApplicationState(env, userId, 'teacher');
  }
  return teacherApplicationState(env, userId, user.role);
}

/**
 * Self-service teachers (TEACHER_REVIEW=0): the applicant's own claim approves it at once, closed_via self, audited. Unless their address
 * already proves it (`proven`: the school's staff mail rule), they have to open a course to stay one (SDD §22.108).
 */
async function approveBySelf(
  env: Env,
  { appId, userId, schoolId, proven }: { appId: string; userId: string; schoolId: string | null; proven: boolean },
  meta: RequestMeta,
): Promise<void> {
  const db = createDb(env.UNICOU_DB);
  const t = now();
  const promote = db
    .update(users)
    .set({ role: 'teacher', updatedAt: t })
    .where(and(eq(users.id, userId), eq(users.role, 'student'), isNull(users.deletedAt)))
    .returning({ id: users.id });
  await writeCounted(db, promote, [
    db
      .update(teacherApplications)
      .set({ status: 'approved', closedVia: 'self', reviewedAt: t, updatedAt: t })
      .where(and(eq(teacherApplications.id, appId), eq(teacherApplications.status, 'pending'))),
    // A row left from an earlier time starts over.
    proven
      ? settleSelfTeacher(db, userId)
      : db
          .insert(selfTeachers)
          .select(sql`SELECT ${userId}, ${t}::bigint, NULL::bigint WHERE ${firstApplied}`)
          .onConflictDoUpdate({ target: selfTeachers.userId, set: { since: t, notifiedAt: null } }),
    auditInsert(db, {
      actorId: userId,
      action: 'teacher.self_service',
      targetType: 'user',
      targetId: userId,
      details: { school_id: schoolId, application_id: appId },
      ...meta,
    }),
  ]);
}

/** The school's staff-domain rule approves [appId]: no reviewer, closed_via admin (the rule is an admin's), auto_rule says so. */
async function approveByStaffEmail(env: Env, appId: string, userId: string, schoolId: string, meta: RequestMeta): Promise<void> {
  const db = createDb(env.UNICOU_DB);
  const t = now();
  await writeTogether(db, [
    db
      .update(teacherApplications)
      .set({ status: 'approved', closedVia: 'admin', autoRule: 'staff_email', reviewedAt: t, updatedAt: t })
      .where(and(eq(teacherApplications.id, appId), eq(teacherApplications.status, 'pending'))),
    settleSelfTeacher(db, userId),
    db
      .update(users)
      .set({ role: 'teacher', updatedAt: t })
      .where(and(eq(users.id, userId), eq(users.role, 'student'), isNull(users.deletedAt))),
    auditInsert(db, {
      actorId: null,
      action: 'teacher.auto_approve',
      targetType: 'user',
      targetId: userId,
      details: { via: 'staff_email', school_id: schoolId, application_id: appId },
      ...meta,
    }),
  ]);
  await notifyResult(env, appId, userId, 'approved');
}

export async function withdrawTeacherApplication(env: Env, auth: { userId: string; role: GlobalRole }, meta: RequestMeta) {
  const { userId } = auth;
  const db = createDb(env.UNICOU_DB);
  const id = await pendingIdOf(db, userId);
  if (id === null) throw new AppError('common.errNotFound');
  const t = now();
  const res = await db
    .update(teacherApplications)
    .set({ status: 'withdrawn', closedVia: 'self', reviewedAt: t, updatedAt: t })
    .where(and(eq(teacherApplications.id, id), eq(teacherApplications.status, 'pending')));
  if (writtenRows(res) === 0) throw new AppError('common.errNotFound');
  await auditInsert(db, {
    actorId: userId,
    action: 'teacher_application.withdraw',
    targetType: 'teacher_application',
    targetId: id,
    ...meta,
  });
  return teacherApplicationState(env, userId, auth.role);
}

// ── review (admin console) ──────────────────────────────
const applicant = alias(users, 'applicant');
const applicantSchool = alias(schools, 'applicant_school');
const reviewer = alias(users, 'reviewer');
const inviter = alias(users, 'inviter');

function adminQuery(db: Database) {
  return db
    .select({
      ...appCols,
      applicant_email: applicant.email,
      applicant_name: applicant.displayName,
      applicant_role: applicant.role,
      applicant_school_id: applicant.schoolId,
      applicant_school_name: applicantSchool.name,
      reviewer_name: reviewer.displayName,
      school_email: teacherApplications.schoolEmail,
      auto_rule: teacherApplications.autoRule,
      invite_id: teacherApplications.inviteId,
      invite_created_at: teacherInvites.createdAt,
      invite_created_by: teacherInvites.createdBy,
      inviter_name: inviter.displayName,
    })
    .from(teacherApplications)
    .innerJoin(applicant, eq(applicant.id, teacherApplications.userId))
    .leftJoin(applicantSchool, eq(applicantSchool.id, applicant.schoolId))
    .leftJoin(schools, eq(schools.id, teacherApplications.schoolId))
    .leftJoin(reviewer, eq(reviewer.id, teacherApplications.reviewedBy))
    .leftJoin(teacherInvites, eq(teacherInvites.id, teacherApplications.inviteId))
    .leftJoin(inviter, eq(inviter.id, teacherInvites.createdBy));
}

type AdminAppRow = Awaited<ReturnType<ReturnType<typeof adminQuery>['limit']>>[number];

function adminApplicationJson(env: Env, r: AdminAppRow) {
  return {
    ...applicationJson(r),
    // SDD §22.42, only with shared accounts: what helps the reviewer, and which applications have waited too long.
    ...(uniauthEnabled(env)
      ? {
          school_email: r.school_email,
          auto_rule: r.auto_rule,
          overdue: r.status === 'pending' && now() - r.created_at > POLICY.TEACHER_REVIEW_SLA,
        }
      : {}),
    user: {
      id: r.user_id,
      email: r.applicant_email,
      display_name: r.applicant_name,
      role: r.applicant_role,
      school: r.applicant_school_id === null ? null : { id: r.applicant_school_id, name: r.applicant_school_name ?? '' },
    },
    /** The invitation link it came through (SDD §22.114), and who made that link. */
    invite:
      r.invite_id === null
        ? null
        : {
            id: r.invite_id,
            created_at: r.invite_created_at ?? 0,
            created_by: r.invite_created_by === null ? null : { id: r.invite_created_by, display_name: r.inviter_name ?? '' },
          },
    reviewed_by: r.reviewed_by === null ? null : { id: r.reviewed_by, display_name: r.reviewer_name ?? '' },
  };
}

function likeEscape(s: string): string {
  return s.replace(/[\\%_]/g, (m) => `\\${m}`);
}

/**
 * GET /admin/teacher-applications. `confined`: a school admin's school (only applications naming it); null = platform
 * admin (every school; `school_id` narrows to one, `no_school` to the platform queue). Newest first.
 */
export async function listTeacherApplications(
  env: Env,
  q: {
    status: ApplicationStatus | 'all';
    school_id?: string | undefined;
    no_school?: boolean | undefined;
    invited?: boolean | undefined;
    q?: string | undefined;
    cursor?: Cursor | undefined;
    limit: number;
  },
  confined: string | null,
) {
  const db = createDb(env.UNICOU_DB);
  const where: (SQL | undefined)[] = [];
  if (q.status !== 'all') where.push(eq(teacherApplications.status, q.status));
  if (confined !== null) where.push(eq(teacherApplications.schoolId, confined));
  else if (q.no_school === true) where.push(isNull(teacherApplications.schoolId));
  else if (q.school_id !== undefined) where.push(eq(teacherApplications.schoolId, q.school_id));
  if (q.invited === true) where.push(isNotNull(teacherApplications.inviteId));
  if (q.q) {
    const pat = `%${likeEscape(q.q.toLowerCase())}%`;
    where.push(sql`(${applicant.email} LIKE ${pat} ESCAPE '\\' OR lower(${applicant.displayName}) LIKE ${pat} ESCAPE '\\')`);
  }
  if (q.cursor) {
    const { k, id } = q.cursor;
    where.push(
      or(lt(teacherApplications.createdAt, sql`${k}`), and(eq(teacherApplications.createdAt, sql`${k}`), lt(teacherApplications.id, id))),
    );
  }
  const rows = await adminQuery(db)
    .where(and(...where))
    .orderBy(desc(teacherApplications.createdAt), desc(teacherApplications.id))
    .limit(q.limit + 1);
  return toPage(
    rows,
    q.limit,
    (r) => r.created_at,
    (r) => adminApplicationJson(env, r),
  );
}

/** GET /admin/teacher-applications/{id}, confined like the list. */
export async function getTeacherApplication(env: Env, appId: string, confined: string | null) {
  const [row] = await adminQuery(createDb(env.UNICOU_DB)).where(eq(teacherApplications.id, appId)).limit(1);
  if (row === undefined || (confined !== null && row.school_id !== confined)) throw new AppError('common.errNotFound');
  return adminApplicationJson(env, row);
}

async function reviewable(db: Database, appId: string, confined: string | null): Promise<AdminAppRow> {
  const [row] = await adminQuery(db).where(eq(teacherApplications.id, appId)).limit(1);
  // A school admin sees no other school's applications: 404 like a missing one (docs/04-admin.md §2).
  if (row === undefined || (confined !== null && row.school_id !== confined)) throw new AppError('common.errNotFound');
  if (row.status !== 'pending') throw new AppError('admin.errApplicationClosed', { extra: { status: row.status } });
  return row;
}

async function notifyResult(env: Env, appId: string, userId: string, status: 'approved' | 'rejected'): Promise<void> {
  const [u] = await createDb(env.UNICOU_DB)
    .select({ locale: users.locale, prefs: users.notifyPrefsJson })
    .from(users)
    .where(and(eq(users.id, userId), isNull(users.deletedAt)))
    .limit(1);
  if (!u || !parseNotifyPrefs(u.prefs).teacher_application) return;
  await enqueueDeliveries(env, [
    {
      dedupe_key: `push:teacher_application:${appId}:${status}:${userId}`,
      event: 'teacher_application',
      user_id: userId,
      ref_id: appId,
      locale: u.locale === 'en' ? 'en' : 'zh-TW',
      course_title: '',
      ref_title: '',
      status,
    },
  ]);
}

/** Approve: a student applicant becomes a teacher in the same batch (one already a teacher just has it closed). */
export async function approveTeacherApplication(
  env: Env,
  actor: { id: string; schoolId: string | null },
  appId: string,
  meta: RequestMeta,
) {
  const db = createDb(env.UNICOU_DB);
  const row = await reviewable(db, appId, actor.schoolId);
  // It changes the account: a school's administrator does not do that to another administrator (docs/04-admin.md §2).
  if (actor.schoolId !== null && uniauthEnabled(env)) await assertAdministersNothing(env, row.user_id);
  const t = now();
  // Only when this request is the one that approved it (a lost race changes nothing on the account).
  const wonApproval = () =>
    exists(
      db
        .select({ one: sql`1` })
        .from(teacherApplications)
        .where(
          and(
            eq(teacherApplications.id, appId),
            eq(teacherApplications.status, 'approved'),
            eq(teacherApplications.reviewedBy, actor.id),
            eq(teacherApplications.reviewedAt, t),
          ),
        ),
    );
  // The account's school is never changed here: an applicant with none keeps none (SDD §22.33).
  const [res, promoted] = await runBatch(db, [
    db
      .update(teacherApplications)
      .set({ status: 'approved', closedVia: 'admin', reviewedBy: actor.id, reviewedAt: t, updatedAt: t })
      .where(and(eq(teacherApplications.id, appId), eq(teacherApplications.status, 'pending'))),
    db
      .update(users)
      .set({ role: 'teacher', updatedAt: t })
      .where(and(eq(users.id, row.user_id), eq(users.role, 'student'), isNull(users.deletedAt), wonApproval())),
    // Also when they had made themselves a teacher before: from here on the reviewer vouches for them (SDD §22.108).
    db.delete(selfTeachers).where(and(eq(selfTeachers.userId, row.user_id), wonApproval())),
  ]);
  if (writtenRows(res) === 0) throw new AppError('admin.errApplicationClosed');
  // Audited only once the decision is ours (a lost race leaves no row claiming it).
  await auditInsert(db, {
    actorId: actor.id,
    action: 'teacher_application.approve',
    targetType: 'teacher_application',
    targetId: appId,
    details: { user_id: row.user_id, school_id: row.school_id, promoted: writtenRows(promoted) > 0 },
    ...meta,
    schoolId: row.school_id,
  });
  await notifyResult(env, appId, row.user_id, 'approved');
  const [after] = await adminQuery(db).where(eq(teacherApplications.id, appId)).limit(1);
  if (!after) throw new AppError('common.errNotFound');
  if (uniauthEnabled(env)) await setAutoTeacherBlocked(env, row.user_id, false);
  return { ...adminApplicationJson(env, after), promoted: writtenRows(promoted) > 0 };
}

/** Reject with a reason the applicant sees; they may submit a new application afterwards. */
export async function rejectTeacherApplication(
  env: Env,
  actor: { id: string; schoolId: string | null },
  appId: string,
  reason: string,
  meta: RequestMeta,
) {
  const db = createDb(env.UNICOU_DB);
  const row = await reviewable(db, appId, actor.schoolId);
  const t = now();
  const res = await db
    .update(teacherApplications)
    .set({ status: 'rejected', rejectReason: reason, closedVia: 'admin', reviewedBy: actor.id, reviewedAt: t, updatedAt: t })
    .where(and(eq(teacherApplications.id, appId), eq(teacherApplications.status, 'pending')));
  if (writtenRows(res) === 0) throw new AppError('admin.errApplicationClosed');
  await auditInsert(db, {
    actorId: actor.id,
    action: 'teacher_application.reject',
    schoolId: row.school_id,
    targetType: 'teacher_application',
    targetId: appId,
    details: { user_id: row.user_id, school_id: row.school_id },
    ...meta,
  });
  // A reviewer's no outranks the automatic rules.
  if (uniauthEnabled(env)) await setAutoTeacherBlocked(env, row.user_id, true);
  await notifyResult(env, appId, row.user_id, 'rejected');
  const [after] = await adminQuery(db).where(eq(teacherApplications.id, appId)).limit(1);
  if (!after) throw new AppError('common.errNotFound');
  return adminApplicationJson(env, after);
}
