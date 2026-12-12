/**
 * Roster (T-ROS-01～04, D-13): list with cursors, single add, CSV import preview/commit, removal.
 * Unknown e-mails become pending invitations: unactivated accounts (password NULL), nothing is mailed; the student
 * claims one by signing in with Google / Apple under that address before it expires (accounts/invitations.ts).
 * Commit runs under JobLock `roster-import:<cid>` and as ONE db.batch, so a conflicting concurrent
 * write rolls the whole import back instead of leaving it half-applied.
 */
import { and, eq, inArray, isNotNull, isNull, ne, sql } from 'drizzle-orm';
import type { BatchItem } from 'drizzle-orm/batch';
import { z } from 'zod';
import { courseMembers, createDb, type Database, groupMembers, rosterImports, users } from '../../db';
import type { Env } from '../../env';
import { activateInvited, inviteId, uniauthEnabled } from '../accounts/uniauth';
import { bumpVersion } from '../../lib/cache';
import { type Cursor, type Page, toPage } from '../../lib/cursor';
import { AppError } from '../../lib/errors';
import { uuidv7 } from '../../lib/ids';
import { runAlone } from '../../lib/jobLock';
import { POLICY } from '../../lib/policy';
import { inList, jsonCol, jsonIndex, jsonRows, jsonValue } from '../../lib/sql';
import { now } from '../../lib/time';
import { auditInsert, type RequestMeta } from '../admin/audit';
import { findUserByEmail, normaliseEmail } from '../accounts/users';
import { activeGroupCount, importGroupQueries, importGroups } from './groups';
import { type ImportSource, parseImportSource } from './importParse';
import { courseNs, userCoursesNs } from '../courses/courses';
import { notifyRosterChanged } from '../live/liveClient';
import { inviteExpiry, renewInvites } from '../accounts/invitations';
import { activeStudentCount, bumpStatsRev, isUniqueViolation, membershipOf, studentNoHeld, upsertStudent } from './members';

// ── list (T-ROS-03) ─────────────────────────────────────
interface MemberRow {
  id: string;
  user_id: string;
  display_name: string;
  email: string;
  student_no: string | null;
  student_no_state: string | null;
  seat_no: number | null;
  course_role: string;
  joined_via: string;
  activated_at: number | null;
  created_at: number;
}

const toMemberJson = (r: MemberRow) => ({
  user_id: r.user_id,
  display_name: r.display_name,
  email: r.email,
  student_no: r.student_no,
  /** claimed (self-entered, unmatched) / confirmed / conflict (needs staff) / verified (reserved); null = no number or unjudged. */
  student_no_state: r.student_no_state,
  seat_no: r.seat_no,
  course_role: r.course_role,
  joined_via: r.joined_via,
  activated: r.activated_at !== null,
  joined_at: r.created_at,
});

export async function listMembers(
  env: Env,
  cid: string,
  q: { role: 'student' | 'staff'; cursor?: Cursor | undefined; limit: number; student_no_state?: 'claimed' | 'conflict' | undefined },
): Promise<Page<ReturnType<typeof toMemberJson>>> {
  // Students order by seat number; staff by join time. `id` (= user id) breaks ties.
  const isStudent = q.role === 'student';
  const key = isStudent ? courseMembers.seatNo : courseMembers.createdAt;
  const results: MemberRow[] = await createDb(env.UNICOU_DB)
    .select({
      id: courseMembers.userId,
      user_id: courseMembers.userId,
      display_name: users.displayName,
      email: users.email,
      student_no: courseMembers.studentNo,
      student_no_state: courseMembers.studentNoState,
      seat_no: courseMembers.seatNo,
      course_role: courseMembers.courseRole,
      joined_via: courseMembers.joinedVia,
      activated_at: users.activatedAt,
      created_at: courseMembers.createdAt,
    })
    .from(courseMembers)
    .innerJoin(users, eq(users.id, courseMembers.userId))
    .where(
      and(
        eq(courseMembers.courseId, cid),
        eq(courseMembers.status, 'active'),
        isStudent ? eq(courseMembers.courseRole, 'student') : inArray(courseMembers.courseRole, ['owner', 'ta']),
        q.student_no_state !== undefined ? eq(courseMembers.studentNoState, q.student_no_state) : undefined,
        q.cursor ? sql`(${key} > ${q.cursor.k} OR (${key} = ${q.cursor.k} AND ${courseMembers.userId} > ${q.cursor.id}))` : undefined,
      ),
    )
    .orderBy(key, courseMembers.userId)
    .limit(q.limit + 1);
  return toPage(results, q.limit, (r) => (isStudent ? (r.seat_no ?? 0) : r.created_at), toMemberJson);
}

// ── shared account creation ─────────────────────────────
/** An id per import row: UniAuth's for a new account when it is on (a few at a time), else a new one. */
async function inviteIds(env: Env, rows: readonly PreviewRow[], activated: Set<string>): Promise<string[]> {
  const ids: string[] = rows.map(() => uuidv7());
  if (!uniauthEnabled(env)) return ids;
  const fresh = rows.flatMap((r, i) => (r.status === 'new_account' ? [i] : []));
  for (let k = 0; k < fresh.length; k += 10) {
    await Promise.all(
      fresh.slice(k, k + 10).map(async (i) => {
        const r = rows[i];
        if (r) ids[i] = await inviteId(env, r.email, r.name || placeholderName(r.email), activated);
      }),
    );
  }
  return ids;
}

function placeholderName(email: string): string {
  return (email.split('@')[0] ?? email).slice(0, 50) || email.slice(0, 50);
}

function createPendingUser(db: Database, id: string, email: string, displayName: string, studentNo: string | null) {
  const t = now();
  return db
    .insert(users)
    .values({
      id,
      email,
      displayName,
      defaultStudentNo: studentNo,
      role: 'student',
      inviteExpiresAt: inviteExpiry(t),
      createdAt: t,
      updatedAt: t,
    })
    .onConflictDoNothing();
}

export async function invalidateCourse(env: Env, cid: string, userIds: readonly string[]): Promise<void> {
  await Promise.all([
    bumpVersion(env, courseNs(cid)),
    ...userIds.map((u) => bumpVersion(env, userCoursesNs(u))),
    notifyRosterChanged(env, cid),
  ]);
}

// ── single add (T-ROS-01) ───────────────────────────────
export async function addMember(
  env: Env,
  cid: string,
  actorId: string,
  input: { email: string; display_name?: string | undefined; student_no?: string | undefined },
  meta: RequestMeta,
): Promise<{ user_id: string; created_account: boolean; already_member: boolean }> {
  const db = createDb(env.UNICOU_DB);
  const email = normaliseEmail(input.email);
  let user = await findUserByEmail(env, email);
  let created = false;
  if (user === null) {
    const activated = new Set<string>();
    const id = await inviteId(env, email, input.display_name ?? placeholderName(email), activated);
    await createPendingUser(db, id, email, input.display_name ?? placeholderName(email), input.student_no ?? null);
    await activateInvited(env, activated);
    user = await findUserByEmail(env, email);
    created = user?.id === id;
  }
  if (user === null) throw new AppError('common.errInternal');
  if (user.role !== 'student') throw new AppError('roster.errNotStudentAccount');

  const existing = await membershipOf(env, cid, user.id);
  if (existing?.status === 'active') {
    if (existing.course_role !== 'student') throw new AppError('roster.errNotStudentAccount');
    return { user_id: user.id, created_account: false, already_member: true };
  }
  if ((await activeStudentCount(env, cid)) >= POLICY.ROSTER_MAX) throw new AppError('courses.errRosterFull');
  try {
    await db.batch([
      upsertStudent(db, cid, user.id, input.student_no ?? null, 'manual'),
      bumpStatsRev(db, cid),
      auditInsert(db, {
        actorId,
        courseId: cid,
        action: 'roster.add',
        targetType: 'user',
        targetId: user.id,
        details: { created_account: created },
        ...meta,
      }),
    ]);
  } catch (e) {
    if (isUniqueViolation(e, 'student_no'))
      throw new AppError('common.errValidation', { extra: { fields: { student_no: 'roster.validation.studentNoTaken' } } });
    throw e;
  }
  // A still-pending invitation runs INVITE_TTL from this (re-)invite; nothing is mailed.
  if (user.activated_at === null) await renewInvites(env, [user.id]);
  await invalidateCourse(env, cid, [user.id]);
  return { user_id: user.id, created_account: created, already_member: false };
}

// ── removal (T-ROS-04) ──────────────────────────────────
export async function removeMember(env: Env, cid: string, actorId: string, userId: string, meta: RequestMeta): Promise<void> {
  const existing = await membershipOf(env, cid, userId);
  if (existing === null || existing.status === 'removed') return; // idempotent
  if (existing.course_role !== 'student') throw new AppError('roster.errCannotRemoveStaff');
  await markRemoved(env, cid, actorId, userId, 'roster.remove', meta);
}

/**
 * A student leaves the course on their own (22.12): the same soft removal as T-ROS-04 (history kept,
 * groups left, the join code re-activates them). Allowed on archived courses too. Staff never get here
 * (the route only admits students).
 */
export async function leaveCourse(env: Env, cid: string, userId: string, meta: RequestMeta): Promise<void> {
  await markRemoved(env, cid, userId, userId, 'roster.leave', meta);
}

async function markRemoved(
  env: Env,
  cid: string,
  actorId: string,
  userId: string,
  action: 'roster.remove' | 'roster.leave',
  meta: RequestMeta,
): Promise<void> {
  const t = now();
  const db = createDb(env.UNICOU_DB);
  await db.batch([
    db
      .update(courseMembers)
      .set({ status: 'removed', removedAt: t })
      .where(and(eq(courseMembers.courseId, cid), eq(courseMembers.userId, userId), eq(courseMembers.status, 'active'))),
    db.delete(groupMembers).where(and(eq(groupMembers.courseId, cid), eq(groupMembers.userId, userId))),
    bumpStatsRev(db, cid),
    auditInsert(db, { actorId, courseId: cid, action, targetType: 'user', targetId: userId, ...meta }),
  ]);
  await invalidateCourse(env, cid, [userId]);
}

// ── student-number trust (Q15) ──────────────────────────
/**
 * Staff settle a member's student number. `student_no` omitted: confirm the number the member holds (a self-entered claim, or one
 * in conflict with a roster row); every OTHER active holder of that number in a claimed / conflict state loses it, so the choice is
 * final. A string: set it as confirmed (reassign). null: clear it. The unique index (confirmed / claimed numbers) is the guard.
 * The audit row records the new state, never the number.
 */
export async function setMemberStudentNo(
  env: Env,
  cid: string,
  actorId: string,
  userId: string,
  input: { student_no?: string | null | undefined },
  meta: RequestMeta,
): Promise<{ user_id: string; student_no: string | null; student_no_state: 'confirmed' | null }> {
  const db = createDb(env.UNICOU_DB);
  const [m] = await db
    .select({ role: courseMembers.courseRole, status: courseMembers.status, student_no: courseMembers.studentNo })
    .from(courseMembers)
    .where(and(eq(courseMembers.courseId, cid), eq(courseMembers.userId, userId)))
    .limit(1);
  if (!m || m.status !== 'active' || m.role !== 'student') throw new AppError('common.errNotFound');
  const target = input.student_no === undefined ? m.student_no : input.student_no;
  if (input.student_no === undefined && target === null)
    throw new AppError('common.errValidation', { extra: { fields: { student_no: 'roster.validation.studentNoInvalid' } } });
  const mine = and(eq(courseMembers.courseId, cid), eq(courseMembers.userId, userId), eq(courseMembers.status, 'active'));
  const audited = auditInsert(db, {
    actorId,
    courseId: cid,
    action: 'roster.student_no',
    targetType: 'user',
    targetId: userId,
    details: { state: target === null ? 'cleared' : 'confirmed' },
    ...meta,
  });
  try {
    if (target !== null && (input.student_no === undefined || input.student_no === m.student_no)) {
      // Confirm what they hold: the others who claim the same number step aside first (they are claimed / conflict, never confirmed).
      await db.batch([
        db
          .update(courseMembers)
          .set({ studentNo: null, studentNoState: null })
          .where(
            and(
              eq(courseMembers.courseId, cid),
              eq(courseMembers.status, 'active'),
              eq(courseMembers.studentNo, target),
              ne(courseMembers.userId, userId),
              inArray(courseMembers.studentNoState, ['claimed', 'conflict']),
            ),
          ),
        db.update(courseMembers).set({ studentNoState: 'confirmed' }).where(mine),
        bumpStatsRev(db, cid),
        audited,
      ]);
    } else {
      if (target !== null && (await studentNoHeld(env, cid, target)))
        throw new AppError('common.errValidation', { extra: { fields: { student_no: 'roster.validation.studentNoTaken' } } });
      await db.batch([
        db
          .update(courseMembers)
          .set({ studentNo: target, studentNoState: target === null ? null : 'confirmed' })
          .where(mine),
        bumpStatsRev(db, cid),
        audited,
      ]);
    }
  } catch (e) {
    if (isUniqueViolation(e, 'student_no'))
      throw new AppError('common.errValidation', { extra: { fields: { student_no: 'roster.validation.studentNoTaken' } } });
    throw e;
  }
  await invalidateCourse(env, cid, [userId]);
  return { user_id: userId, student_no: target, student_no_state: target === null ? null : 'confirmed' };
}

// ── import (T-ROS-02, T-ROS-05, T-ROS-06, T-ROS-10) ─────
export type RowStatus = 'new_account' | 'existing_account' | 'already_member' | 'error';

export interface PreviewRow {
  line: number;
  email: string;
  name: string;
  student_no: string | null;
  /** Default group from the file (T-ROS-10); null = no group. */
  group: string | null;
  status: RowStatus;
  error?: string;
  /**
   * Set on a valid row whose number a self-joined member already claims (Q15): the row is imported, both become 'conflict',
   * and staff resolve it (PATCH /members/{uid}/student-no). `user_id` / `display_name` = the claimant.
   */
  claim_conflict?: { user_id: string; display_name: string };
}

export interface ImportGroup {
  name: string;
  rows: number;
  /** False when commit will create the group. */
  exists: boolean;
}

export interface ImportSummary {
  total: number;
  new_accounts: number;
  existing_accounts: number;
  already_members: number;
  errors: number;
  /** Rows whose number a self-joined member already claims (they import, and need staff to pick). */
  claim_conflicts: number;
}

const emailCheck = z.email();
const isClaim = (state: string | null) => state === 'claimed' || state === 'conflict';

export async function previewImport(env: Env, cid: string, actorId: string, source: string | ImportSource) {
  const src: ImportSource = typeof source === 'string' ? { csv: source } : source;
  const field = src.paste !== undefined ? 'paste' : 'csv';
  const parsed = parseImportSource(src);
  if (parsed.length === 0) throw new AppError('common.errValidation', { extra: { fields: { [field]: 'roster.validation.csvEmpty' } } });
  if (parsed.length > POLICY.ROSTER_MAX)
    throw new AppError('common.errValidation', {
      extra: { fields: { [field]: 'roster.validation.csvTooManyRows' }, max_rows: POLICY.ROSTER_MAX },
    });

  // Current course state, fetched once.
  const db = createDb(env.UNICOU_DB);
  const members: {
    email: string;
    student_no: string | null;
    student_no_state: string | null;
    user_id: string;
    display_name: string;
    course_role: string;
  }[] = await db
    .select({
      email: users.email,
      student_no: courseMembers.studentNo,
      student_no_state: courseMembers.studentNoState,
      user_id: courseMembers.userId,
      display_name: users.displayName,
      course_role: courseMembers.courseRole,
    })
    .from(courseMembers)
    .innerJoin(users, eq(users.id, courseMembers.userId))
    .where(and(eq(courseMembers.courseId, cid), eq(courseMembers.status, 'active')));
  const memberEmails = new Map(members.map((m) => [m.email, m.course_role]));
  // A number held as a self-entered claim (or already in conflict) does not fail the row; any other holder does (Q15).
  const takenNos = new Set(members.filter((m) => m.student_no !== null && !isClaim(m.student_no_state)).map((m) => m.student_no));
  const claims = new Map(members.filter((m) => m.student_no !== null && isClaim(m.student_no_state)).map((m) => [m.student_no, m]));

  const emails = [...new Set(parsed.map((p) => p.email).filter((e) => e !== ''))];
  const accounts: { email: string; role: string }[] = await db
    .select({ email: users.email, role: users.role })
    .from(users)
    .where(and(isNull(users.deletedAt), inList(users.email, emails)));
  const accountRole = new Map(accounts.map((a) => [a.email, a.role]));

  const seenEmails = new Set<string>();
  const seenNos = new Set<string>();
  const out: PreviewRow[] = parsed.map((p) => {
    const row: PreviewRow = { ...p, status: 'error' };
    const fail = (error: string): PreviewRow => ({ ...row, error });
    if (!emailCheck.safeParse(p.email).success || p.email.length > 254) return fail('roster.validation.invalidEmail');
    if (p.name.length > 50) return fail('roster.validation.nameTooLong');
    if (p.student_no !== null && p.student_no.length > 20) return fail('roster.validation.studentNoInvalid');
    if (p.group !== null && p.group.length > 30) return fail('roster.validation.groupNameTooLong');
    if (seenEmails.has(p.email)) return fail('roster.validation.duplicateEmail');
    seenEmails.add(p.email);
    const role = memberEmails.get(p.email);
    if (role !== undefined) return role === 'student' ? { ...row, status: 'already_member' } : fail('roster.validation.isStaff');
    if (p.student_no !== null) {
      if (seenNos.has(p.student_no) || takenNos.has(p.student_no)) return fail('roster.validation.duplicateStudentNo');
      seenNos.add(p.student_no);
    }
    const existing = accountRole.get(p.email);
    if (existing !== undefined && existing !== 'student') return fail('roster.validation.notStudentAccount');
    const claimant = p.student_no === null ? undefined : claims.get(p.student_no);
    return {
      ...row,
      status: existing === undefined ? 'new_account' : 'existing_account',
      ...(claimant ? { claim_conflict: { user_id: claimant.user_id, display_name: claimant.display_name } } : {}),
    };
  });

  const summary: ImportSummary = {
    total: out.length,
    new_accounts: out.filter((r) => r.status === 'new_account').length,
    existing_accounts: out.filter((r) => r.status === 'existing_account').length,
    already_members: out.filter((r) => r.status === 'already_member').length,
    errors: out.filter((r) => r.status === 'error').length,
    claim_conflicts: out.filter((r) => r.claim_conflict !== undefined).length,
  };
  const groups = await importGroups(env, cid, out);
  if (groups.filter((g) => !g.exists).length + (await activeGroupCount(env, cid)) > POLICY.GROUPS_MAX)
    throw new AppError('common.errValidation', {
      extra: { fields: { [field]: 'group.validation.tooMany' }, max_groups: POLICY.GROUPS_MAX },
    });
  const id = uuidv7();
  const t = now();
  await db.insert(rosterImports).values({
    id,
    courseId: cid,
    createdBy: actorId,
    rowsJson: JSON.stringify(out),
    summaryJson: JSON.stringify(summary),
    status: 'preview',
    expiresAt: t + POLICY.ROSTER_IMPORT_PREVIEW_TTL,
    createdAt: t,
  });
  return { import_id: id, expires_at: t + POLICY.ROSTER_IMPORT_PREVIEW_TTL, summary, groups, rows: out };
}

export async function commitImport(env: Env, importId: string, actorId: string, meta: RequestMeta) {
  const db = createDb(env.UNICOU_DB);
  const [imp] = await db
    .select({
      course_id: rosterImports.courseId,
      rows_json: rosterImports.rowsJson,
      status: rosterImports.status,
      expires_at: rosterImports.expiresAt,
    })
    .from(rosterImports)
    .where(eq(rosterImports.id, importId))
    .limit(1);
  if (!imp) throw new AppError('common.errNotFound');
  const cid = imp.course_id;

  const res = await runAlone(env, `roster-import:${cid}`, async () => {
    const t = now();
    if (imp.status !== 'preview' || imp.expires_at <= t) throw new AppError('roster.errImportNotPending');
    const all = JSON.parse(imp.rows_json) as PreviewRow[];
    const rows = all.filter((r) => r.status === 'new_account' || r.status === 'existing_account');
    if ((await activeStudentCount(env, cid)) + rows.length > POLICY.ROSTER_MAX) throw new AppError('courses.errRosterFull');
    // T-ROS-10: every valid row with a group (new or already a member) is (re)assigned to it.
    const assign = all.filter((r) => r.status !== 'error' && r.group !== null).map((r) => ({ email: r.email, group: r.group }));
    const groupNames = [...new Set(assign.map((a) => a.group))];
    const newGroups = (await importGroups(env, cid, all)).filter((g) => !g.exists);
    if (newGroups.length + (await activeGroupCount(env, cid)) > POLICY.GROUPS_MAX) throw new AppError('group.errTooMany');

    const activated = new Set<string>();
    const ids = await inviteIds(env, rows, activated);
    const payload = JSON.stringify(
      rows.map((r, i) => ({ id: ids[i], email: r.email, name: r.name || placeholderName(r.email), student_no: r.student_no })),
    );
    // Rows already in the course whose file number equals the one they claimed: the roster matches the claim (Q15).
    const matched = JSON.stringify(
      all.filter((r) => r.status === 'already_member' && r.student_no !== null).map((r) => ({ email: r.email, student_no: r.student_no })),
    );
    const committed = sql`(SELECT ${rosterImports.status} FROM ${rosterImports} WHERE ${rosterImports.id} = ${importId}) = 'committed'`;
    const queries: [BatchItem<'sqlite'>, ...BatchItem<'sqlite'>[]] = [
      // Only one commit can flip preview → committed; the rest of the batch is a no-op otherwise.
      db
        .update(rosterImports)
        .set({ status: 'committed' })
        .where(and(eq(rosterImports.id, importId), eq(rosterImports.status, 'preview'), sql`${rosterImports.expiresAt} > ${t}`)),
      // The roster matches a self-entered number (same person, same number): no longer a claim.
      db
        .update(courseMembers)
        .set({ studentNoState: 'confirmed' })
        .where(
          and(
            eq(courseMembers.courseId, cid),
            eq(courseMembers.status, 'active'),
            eq(courseMembers.studentNoState, 'claimed'),
            sql`${committed}`,
            sql`EXISTS (SELECT 1 FROM ${jsonRows(matched, 'm')} JOIN ${users} mu ON mu.email = ${jsonCol('m', 'email')} AND mu.deleted_at IS NULL
                         WHERE mu.id = ${courseMembers.userId} AND ${jsonCol('m', 'student_no')} = ${courseMembers.studentNo})`,
          ),
        ),
      // A file number somebody else claimed by themselves: the claim and the roster row both become 'conflict' for staff to settle.
      db
        .update(courseMembers)
        .set({ studentNoState: 'conflict' })
        .where(
          and(
            eq(courseMembers.courseId, cid),
            eq(courseMembers.status, 'active'),
            eq(courseMembers.studentNoState, 'claimed'),
            sql`${committed}`,
            sql`${courseMembers.studentNo} IN (SELECT ${jsonCol('j', 'student_no')} FROM ${jsonRows(payload)} WHERE ${jsonCol('j', 'student_no')} IS NOT NULL)`,
          ),
        ),
      // INSERT … SELECT FROM json_each: up to ROSTER_MAX rows, beyond D1's 100-parameter cap as multi-row VALUES.
      // insert().select(sql) lists every column in table order, so the SELECT supplies each one; columns the
      // original left to their DEFAULT get the same default (admin_scope 'platform', is_active 1, is_banned 0,
      // token_version 0, locale 'zh-TW', attendance_show_on_home 1, timetable_visibility 'friends', friend_requests_open 1;
      // the rest NULL, username and the eight ua_* mirror columns included; invite_expires_at = INVITE_TTL from now: a pending invitation).
      db
        .insert(users)
        .select(
          sql`SELECT ${jsonCol('j', 'id')}, ${jsonCol('j', 'email')}, NULL, NULL, ${jsonCol('j', 'name')},
                     ${jsonCol('j', 'student_no')}, 'student', 'platform', 1, 0, 0, NULL, NULL, 'zh-TW', NULL, NULL, NULL, 1,
                     ${inviteExpiry(t)}, NULL, 'friends', 1, ${t}, ${t}, NULL,
                     NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL
                FROM ${jsonRows(payload)} WHERE ${committed}`,
        )
        .onConflictDoNothing(),
      db
        .insert(courseMembers)
        .select(
          sql`SELECT ${cid}, u.id, 'student', (SELECT COALESCE(MAX(seat_no), 0) FROM ${courseMembers} WHERE course_id = ${cid}) + j.key + 1,
                     ${jsonCol('j', 'student_no')}, 'import', 'active', ${t}, NULL,
                     CASE WHEN ${jsonCol('j', 'student_no')} IS NULL THEN NULL
                          WHEN EXISTS (SELECT 1 FROM ${courseMembers} x WHERE x.course_id = ${cid} AND x.status = 'active'
                                          AND x.student_no = ${jsonCol('j', 'student_no')} AND x.student_no_state = 'conflict')
                          THEN 'conflict' ELSE 'confirmed' END
                FROM ${jsonRows(payload)} JOIN ${users} u ON u.email = ${jsonCol('j', 'email')} AND u.deleted_at IS NULL
               WHERE ${committed}`,
        )
        .onConflictDoUpdate({
          target: [courseMembers.courseId, courseMembers.userId],
          set: {
            status: 'active',
            removedAt: null,
            seatNo: sql`excluded.seat_no`,
            joinedVia: 'import',
            studentNo: sql`COALESCE(excluded.student_no, ${courseMembers.studentNo})`,
            studentNoState: sql`CASE WHEN excluded.student_no IS NOT NULL THEN excluded.student_no_state ELSE ${courseMembers.studentNoState} END`,
          },
          setWhere: sql`${courseMembers.status} = 'removed' AND ${courseMembers.courseRole} = 'student'`,
        }),
      ...(assign.length > 0 ? importGroupQueries(db, cid, importId, groupNames, JSON.stringify(assign), t) : []),
      bumpStatsRev(db, cid),
      auditInsert(db, {
        actorId,
        courseId: cid,
        action: 'roster.import',
        targetType: 'roster_import',
        targetId: importId,
        details: { rows: rows.length, grouped: assign.length },
        ...meta,
      }),
    ];
    let results: D1Result[];
    try {
      // Every query here is a write without RETURNING, so each batch result is the raw D1Result.
      results = (await db.batch(queries)) as D1Result[];
    } catch (e) {
      if (isUniqueViolation(e)) throw new AppError('roster.errImportConflict');
      throw e;
    }
    if ((results[0]?.meta.changes ?? 0) === 0) throw new AppError('roster.errImportNotPending');
    await activateInvited(env, activated);

    const affected = await db
      .select({ id: users.id, activated_at: users.activatedAt })
      .from(users)
      .where(and(isNull(users.deletedAt), sql`${users.email} IN (SELECT ${jsonCol('j', 'email')} FROM ${jsonRows(payload)})`));
    return {
      created_accounts: results[3]?.meta.changes ?? 0,
      added: results[4]?.meta.changes ?? 0,
      grouped: assign.length > 0 ? (results[results.length - 3]?.meta.changes ?? 0) : 0,
      userIds: affected.map((a) => a.id),
      pendingActivation: affected.filter((a) => a.activated_at === null).map((a) => a.id),
    };
  });
  if (!res.ran) throw new AppError('roster.errImportInProgress');
  // Pending invitations (new or re-invited) run INVITE_TTL from now; nothing is mailed.
  await renewInvites(env, res.result.pendingActivation);
  await invalidateCourse(env, cid, res.result.userIds);
  return {
    created_accounts: res.result.created_accounts,
    added: res.result.added,
    /** Accounts in this import still waiting to be claimed by a Google / Apple sign-in (no e-mail is sent). */
    pending_invitations: res.result.pendingActivation.length,
    grouped: res.result.grouped,
  };
}

// ── seat order (T-ROS-07) ───────────────────────────────
export type ReorderInput = { user_ids: string[] } | { user_id: string; after_user_id: string | null };

/**
 * Renumbers active students 1…n. Either the full order (`user_ids`, must list every active student exactly
 * once) or a move (`user_id` placed right after `after_user_id`; null = first). Two statements in one batch:
 * shift every seat out of the way (ux_cm_course_seat), then assign. Students who joined between the read and
 * the write keep their relative order after the listed ones, so seats stay unique.
 */
export async function reorderMembers(env: Env, cid: string, actorId: string, input: ReorderInput, meta: RequestMeta) {
  const db = createDb(env.UNICOU_DB);
  const results = await db
    .select({ user_id: courseMembers.userId })
    .from(courseMembers)
    .where(and(eq(courseMembers.courseId, cid), eq(courseMembers.courseRole, 'student'), eq(courseMembers.status, 'active')))
    .orderBy(sql`COALESCE(${courseMembers.seatNo}, 1000000000)`, courseMembers.createdAt, courseMembers.userId);
  const current = results.map((r) => r.user_id);
  const known = new Set(current);
  let order: string[];
  if ('user_ids' in input) {
    if (input.user_ids.length !== current.length || !input.user_ids.every((u) => known.has(u)))
      throw new AppError('common.errValidation', { extra: { fields: { user_ids: 'roster.validation.reorderMismatch' } } });
    order = input.user_ids;
  } else {
    if (!known.has(input.user_id))
      throw new AppError('common.errValidation', { extra: { fields: { user_id: 'roster.validation.notMember' } } });
    if (input.after_user_id !== null && (!known.has(input.after_user_id) || input.after_user_id === input.user_id))
      throw new AppError('common.errValidation', { extra: { fields: { after_user_id: 'roster.validation.notMember' } } });
    order = current.filter((u) => u !== input.user_id);
    order.splice(input.after_user_id === null ? 0 : order.indexOf(input.after_user_id) + 1, 0, input.user_id);
  }
  const SHIFT = 1_000_000;
  const activeStudents = and(eq(courseMembers.courseId, cid), eq(courseMembers.courseRole, 'student'), eq(courseMembers.status, 'active'));
  const orderJson = JSON.stringify(order);
  await db.batch([
    db
      .update(courseMembers)
      .set({ seatNo: sql`${courseMembers.seatNo} + ${SHIFT}` })
      .where(and(activeStudents, isNotNull(courseMembers.seatNo))),
    db
      .update(courseMembers)
      .set({
        seatNo: sql`COALESCE((SELECT ${jsonIndex()} + 1 FROM ${jsonRows(orderJson)} WHERE ${jsonValue()} = ${courseMembers.userId}),
                             json_array_length(${orderJson}) + COALESCE(${courseMembers.seatNo} - ${SHIFT}, 0) + 1)`,
      })
      .where(activeStudents),
    bumpStatsRev(db, cid),
    auditInsert(db, {
      actorId,
      courseId: cid,
      action: 'roster.reorder',
      targetType: 'course',
      targetId: cid,
      details: { students: order.length },
      ...meta,
    }),
  ]);
  await invalidateCourse(env, cid, []);
  return { students: order.map((user_id, i) => ({ user_id, seat_no: i + 1 })) };
}
