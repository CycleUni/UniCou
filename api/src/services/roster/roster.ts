/**
 * Roster (T-ROS-01～04, D-13): list with cursors, single add, CSV import preview/commit, removal.
 * Unknown e-mails become pending invitations: unactivated accounts (password NULL), nothing is mailed; the student
 * claims one by signing in with Google / Apple under that address before it expires (accounts/invitations.ts).
 * Commit runs under JobLock `roster-import:<cid>` and as ONE db.batch, so a conflicting concurrent
 * write rolls the whole import back instead of leaving it half-applied.
 */
import { and, eq, inArray, isNotNull, isNull, ne, or, sql } from 'drizzle-orm';
import * as z from 'zod';
import {
  courseMembers,
  createDb,
  type Database,
  groupMembers,
  rosterImports,
  users,
  raw,
  runBatch,
  writtenRows,
  type Statement,
} from '../../db';
import { nothing, read, readTogether, type Read } from '../../db/read';
import type { Env } from '../../env';
import { activateInvited, inviteId, inviteIdsFor } from '../accounts/uniauth';
import { bumpVersions } from '../../lib/cache';
import { type Cursor, type Page, toPage } from '../../lib/cursor';
import { renderDisplayName } from '../../lib/defaultNames';
import { AppError } from '../../lib/errors';
import { type UiLocale } from '../../lib/localeText';
import { uuidv7 } from '../../lib/ids';
import { runAlone } from '../../lib/jobLock';
import { POLICY } from '../../lib/policy';
import { inList, jsonCol, jsonIndex, jsonRows, jsonValue } from '../../lib/sql';
import { numberKey, numbersHeldTwice } from '../../lib/studentNo';
import { now } from '../../lib/time';
import { auditInsert, type RequestMeta } from '../admin/audit';
import { normaliseEmail } from '../accounts/users';
import { groupNamesStmt, importGroupQueries, importGroups } from './groups';
import { type ImportSource, type ParsedImport, parseImportSource } from './importParse';
import { MATCH_MODE, previewMatch } from './matchImport';
import { savedRows } from './savedRoster';
import { userCoursesNs } from '../courses/courses';
import { oneWrite, oneWriteRows } from '../courses/oneWrite';
import { notifyRosterChanged } from '../live/liveClient';
import { inviteExpiry, renewInvitesQuietly } from '../accounts/invitations';
import { type InviteSummary, inviteSummary } from './invites';
import { type Duplicate, type MergeRefusal, mergeRefusals, suspectedDuplicates } from './duplicates';
import {
  accountInCourse,
  activeStudentCountStmt,
  bumpStatsRev,
  isUniqueViolation,
  membershipStmt,
  openFreezeStmt,
  studentNoHeldStmt,
  upsertStudent,
} from './members';
import { capacityCheck, hitCheck, isCapacityExceeded, lockCourse, studentNoFreeCheck } from './capacity';
import { settleConflicts, studentNoKeySql, takenNoSql } from './studentNo';
import { frozenFlag } from './counted';
import { insertRosterDiff } from './enrolment';
import { notifyCourseStaff } from '../notify/inbox';

// ── list (T-ROS-03) ─────────────────────────────────────
interface MemberRow {
  id: string;
  user_id: string;
  display_name: string;
  display_name_kind: string | null;
  email: string;
  student_no: string | null;
  student_no_state: string | null;
  student_no_taken: string | null;
  seat_no: number | null;
  course_role: string;
  joined_via: string;
  auditing: boolean;
  activated_at: number | null;
  invite_expires_at: number | null;
  created_at: number;
}

const toMemberJson = (r: MemberRow, locale: UiLocale = 'zh-TW') => ({
  user_id: r.user_id,
  display_name: renderDisplayName(r.display_name, r.display_name_kind, locale),
  email: r.email,
  student_no: r.student_no,
  /** claimed (typed at joining, not on the roster yet) / confirmed / conflict (staff pick, SDD §22.69); null = no number. */
  student_no_state: r.student_no_state,
  /** No number, because somebody held the one they joined with (SDD §22.69): that number; else null. */
  student_no_taken: r.student_no_taken,
  seat_no: r.seat_no,
  course_role: r.course_role,
  joined_via: r.joined_via,
  /** Auditing student (SDD §22.43): takes part, counts in no statistic. */
  auditing: r.auditing,
  activated: r.activated_at !== null,
  /** When a pending invitation lapses; null once claimed (or for an old invitation without an end). */
  invite_expires_at: r.activated_at === null ? r.invite_expires_at : null,
  joined_at: r.created_at,
});

export function membersRead(
  db: Database,
  cid: string,
  q: {
    role: 'student' | 'staff' | 'withdrawn';
    cursor?: Cursor | undefined;
    limit: number;
    student_no_state?: 'claimed' | 'conflict' | undefined;
  },
): Read<(locale: UiLocale) => Page<MemberJson> & { invites: InviteSummary; student_no_conflicts: number }> {
  // Students order by seat number; staff by join time. `id` (= user id) breaks ties.
  // `withdrawn` = students who dropped or were removed: archived, never deleted (SDD §22.43), latest first by seat.
  const isStudent = q.role === 'student';
  // What staff have to settle: a number in conflict, or none because somebody held it at joining (SDD §22.69).
  const unsettled = or(
    eq(courseMembers.studentNoState, 'conflict'),
    and(eq(courseMembers.courseRole, 'student'), isNull(courseMembers.studentNo), isNotNull(courseMembers.studentNoTaken)),
  );
  const key = q.role === 'staff' ? courseMembers.createdAt : courseMembers.seatNo;
  const rows = db
    .select({
      id: courseMembers.userId,
      user_id: courseMembers.userId,
      display_name: users.displayName,
      display_name_kind: users.displayNameKind,
      email: users.email,
      student_no: courseMembers.studentNo,
      student_no_state: courseMembers.studentNoState,
      student_no_taken: takenNoSql,
      seat_no: courseMembers.seatNo,
      course_role: courseMembers.courseRole,
      joined_via: courseMembers.joinedVia,
      auditing: courseMembers.auditing,
      activated_at: users.activatedAt,
      invite_expires_at: users.inviteExpiresAt,
      created_at: courseMembers.createdAt,
    })
    .from(courseMembers)
    .innerJoin(users, eq(users.id, courseMembers.userId))
    .where(
      and(
        eq(courseMembers.courseId, cid),
        eq(courseMembers.status, q.role === 'withdrawn' ? 'removed' : 'active'),
        q.role === 'staff' ? inArray(courseMembers.courseRole, ['owner', 'ta']) : eq(courseMembers.courseRole, 'student'),
        q.student_no_state === 'conflict' ? unsettled : q.student_no_state && eq(courseMembers.studentNoState, q.student_no_state),
        q.cursor ? sql`(${key} > ${q.cursor.k} OR (${key} = ${q.cursor.k} AND ${courseMembers.userId} > ${q.cursor.id}))` : undefined,
      ),
    )
    .orderBy(key, courseMembers.userId)
    .limit(q.limit + 1);
  const conflicts = db
    .select({ n: sql<number>`COUNT(*)` })
    .from(courseMembers)
    .where(and(eq(courseMembers.courseId, cid), eq(courseMembers.status, 'active'), unsettled));
  const all = readTogether({
    page: read([rows], ([r]): MemberRow[] => r),
    refusals: mergeRefusals(db, cid),
    invites: inviteSummary(db, cid),
    // Matched across the whole course, so a twin on another page still shows.
    duplicates: isStudent ? suspectedDuplicates(db, cid) : nothing(new Map<string, Duplicate[]>()),
    // Read once per listing (the first page); later pages carry 0.
    conflicts: isStudent && q.cursor === undefined ? read([conflicts], ([[r]]) => r?.n ?? 0) : nothing(0),
  });
  return {
    statements: all.statements,
    of: (sent) => (locale) => {
      const found = all.of(sent);
      const page = toPage(
        found.page,
        q.limit,
        (r) => (q.role === 'staff' ? r.created_at : (r.seat_no ?? 0)),
        (r) => toMemberJson(r, locale),
      );
      return {
        ...page,
        results: page.results.map((m) => ({
          ...m,
          duplicates: found.duplicates.get(m.user_id) ?? [],
          merge_refused: found.refusals.get(m.user_id) ?? null,
        })),
        invites: found.invites,
        /** Active students whose number is in conflict or was taken when they joined (§22.69), the whole course: staff settle each. */
        student_no_conflicts: found.conflicts,
      };
    },
  };
}

type MemberJson = ReturnType<typeof toMemberJson> & { duplicates: Duplicate[]; merge_refused: MergeRefusal | null };

// ── shared account creation ─────────────────────────────
/** An id per import row: UniAuth's for a new account when it is on (asked for together), else a new one. */
async function inviteIds(env: Env, rows: readonly PreviewRow[], activated: Set<string>): Promise<string[]> {
  const fresh = rows.filter((r) => r.status === 'new_account');
  const people = fresh.map((r) => ({ email: r.email, displayName: r.name || placeholderName(r.email) }));
  const invited = new Map((await inviteIdsFor(env, people, activated)).map((id, i) => [fresh[i], id]));
  return rows.map((r) => invited.get(r) ?? uuidv7());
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

/**
 * After a roster write committed: drop the cached views and tell the open sockets once (SDD 9.4.4). `groups`: the write also
 * touched groups. `removed`: members the write took out of the course, whose own sockets hear it and are then closed. `settled`:
 * members whose student number it settled (settleConflicts).
 */
export async function invalidateCourse(
  env: Env,
  cid: string,
  userIds: readonly string[],
  o: { groups?: boolean; removed?: readonly string[]; settled?: readonly string[] } = {},
): Promise<void> {
  await Promise.all([
    bumpVersions(env, userIds.map(userCoursesNs)),
    notifyRosterChanged(env, cid, {
      ...(o.groups === true ? { groups: true } : {}),
      // The settled first: there is a limit to how many members are told, and the removed ones' sockets close anyway.
      users: [...(o.settled ?? []), ...(o.removed ?? [])],
      ...(o.removed === undefined ? {} : { kick: o.removed }),
    }),
  ]);
}

// ── single add (T-ROS-01) ───────────────────────────────
const studentNoTaken = () =>
  new AppError('common.errValidation', { extra: { fields: { student_no: 'roster.validation.studentNoTaken' } } });

export async function addMember(
  env: Env,
  cid: string,
  actorId: string,
  input: { email: string; display_name?: string | undefined; student_no?: string | undefined; auditing?: boolean | undefined },
  meta: RequestMeta,
): Promise<{ user_id: string; created_account: boolean; already_member: boolean }> {
  const db = createDb(env.UNICOU_DB);
  const email = normaliseEmail(input.email);
  const [[found], [freeze], [students], [holder]] = await runBatch(db, [
    accountInCourse(db, cid, email),
    openFreezeStmt(db, cid),
    activeStudentCountStmt(db, cid),
    studentNoHeldStmt(db, cid, input.student_no ?? null),
  ]);
  let user = found;
  // A frozen roster takes only auditing students. Checked before anything is created.
  if (input.auditing !== true && user?.status !== 'active' && freeze !== undefined) throw new AppError('roster.errFrozen');
  let created = false;
  if (user === undefined) {
    const activated = new Set<string>();
    const id = await inviteId(env, email, input.display_name ?? placeholderName(email), activated);
    await createPendingUser(db, id, email, input.display_name ?? placeholderName(email), input.student_no ?? null);
    await activateInvited(env, activated);
    [user] = await accountInCourse(db, cid, email);
    created = user?.id === id;
  }
  if (user === undefined) throw new Error('addMember: the user was just found or created, yet is missing');
  if (user.role !== 'student') throw new AppError('roster.errNotStudentAccount');

  if (user.status === 'active') {
    if (user.course_role !== 'student') throw new AppError('roster.errNotStudentAccount');
    return { user_id: user.id, created_account: false, already_member: true };
  }
  if ((students?.n ?? 0) >= POLICY.ROSTER_MAX) throw new AppError('courses.errRosterFull');
  // Two rows in conflict share a number the unique index skips; a third holder would leave neither confirmable (SDD §22.69).
  if (holder !== undefined) throw studentNoTaken();
  const writes = [
    upsertStudent(db, cid, user.id, input.student_no ?? null, 'manual', { auditing: input.auditing === true }),
    bumpStatsRev(db, cid),
    auditInsert(db, {
      actorId,
      courseId: cid,
      action: 'roster.add',
      targetType: 'user',
      targetId: user.id,
      details: { created_account: created, ...(input.auditing === true ? { auditing: true } : {}) },
      ...meta,
    }),
  ];
  try {
    await oneWrite(db, writes, {
      first: lockCourse(cid),
      checks: [capacityCheck(cid, 'roster', 1)],
      bump: [userCoursesNs(user.id)],
    });
  } catch (e) {
    if (isCapacityExceeded(e, 'roster')) throw new AppError('courses.errRosterFull');
    if (isUniqueViolation(e, 'student_no')) throw studentNoTaken();
    throw e;
  }
  // A still-pending invitation runs INVITE_TTL from this (re-)invite; nothing is mailed.
  if (user.activated_at === null) await renewInvitesQuietly(env, [user.id]);
  await notifyRosterChanged(env, cid);
  return { user_id: user.id, created_account: created, already_member: false };
}

// ── removal (T-ROS-04) ──────────────────────────────────
export async function removeMember(env: Env, cid: string, actorId: string, userId: string, meta: RequestMeta): Promise<void> {
  const { member, frozen } = await seatOf(env, cid, userId);
  if (member === undefined || member.status === 'removed') return; // idempotent
  if (member.course_role !== 'student') throw new AppError('roster.errCannotRemoveStaff');
  const conflict = member.student_no_state === 'conflict';
  await markRemoved(env, cid, actorId, userId, 'roster.remove', { frozen, auditing: member.auditing, conflict }, meta);
}

/**
 * A student leaves the course on their own (22.12): the same soft removal as T-ROS-04 (history kept,
 * groups left, the join code re-activates them). Allowed on archived courses too. Staff never get here
 * (the route only admits students).
 */
export async function leaveCourse(env: Env, cid: string, userId: string, meta: RequestMeta): Promise<void> {
  const { member, frozen } = await seatOf(env, cid, userId);
  const conflict = member?.student_no_state === 'conflict';
  await markRemoved(env, cid, userId, userId, 'roster.leave', { frozen, auditing: member?.auditing !== false, conflict }, meta);
}

/** The member's place in the course, and whether its roster is frozen. */
async function seatOf(env: Env, cid: string, userId: string) {
  const db = createDb(env.UNICOU_DB);
  const [[member], [freeze]] = await runBatch(db, [membershipStmt(db, cid, userId), openFreezeStmt(db, cid)]);
  return { member, frozen: freeze !== undefined };
}

async function markRemoved(
  env: Env,
  cid: string,
  actorId: string,
  userId: string,
  action: 'roster.remove' | 'roster.leave',
  seat: { frozen: boolean; auditing: boolean; conflict: boolean },
  meta: RequestMeta,
): Promise<void> {
  // A counted student cannot leave a frozen roster; an auditing student is not part of it.
  if (seat.frozen && !seat.auditing) throw new AppError('roster.errFrozen');
  const t = now();
  const db = createDb(env.UNICOU_DB);
  const mine = and(eq(courseMembers.courseId, cid), eq(courseMembers.userId, userId), eq(courseMembers.status, 'active'));
  const leave = db.update(courseMembers).set({ status: 'removed', removedAt: t });
  const rest = [
    db.delete(groupMembers).where(and(eq(groupMembers.courseId, cid), eq(groupMembers.userId, userId))),
    bumpStatsRev(db, cid),
    auditInsert(db, { actorId, courseId: cid, action, targetType: 'user', targetId: userId, ...meta }),
  ];
  const bump = [userCoursesNs(userId)];
  /** Whoever shared the number may be the only one left with it (SDD §22.69): takes the course's lock, three statements more. */
  const settling = async () => {
    const settle = settleConflicts({ course: sql`${cid}`, leaving: [userId] });
    const done = await oneWriteRows(db, [settle, leave.where(mine), ...rest], sql`m.user_id`, {
      first: lockCourse(cid),
      bump,
    });
    return (done.rows as { user_id: string }[]).map((r) => r.user_id);
  };
  let settled: string[] = [];
  if (seat.conflict) settled = await settling();
  else
    try {
      const notInConflict = sql`${courseMembers.studentNoState} IS DISTINCT FROM 'conflict'`;
      await oneWrite(db, [leave.where(and(mine, notInConflict)), ...rest], { bump, checks: [hitCheck()] });
    } catch (e) {
      // An import put the number in conflict since it was read (or they were removed meanwhile).
      if (!isCapacityExceeded(e, 'no_row')) throw e;
      settled = await settling();
    }
  await notifyRosterChanged(env, cid, { groups: true, users: [userId, ...settled], kick: [userId] });
}

// ── student-number trust (SDD §22.69) ───────────────────

/**
 * Staff settle a member's student number. `student_no` omitted: confirm the number the member holds (a claim, or one in
 * conflict); every OTHER active holder of that number in a claimed / conflict state loses it, so the choice is final.
 * A string: set it as confirmed. null: clear it, or for a member without one, dismiss the number that was taken when they
 * joined. Whoever is left alone in a conflict over the number given up is settled with it (settleConflicts). The audit row records the outcome, never the number.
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
  const [[m], [holder]] = await runBatch(db, [
    db
      .select({ role: courseMembers.courseRole, status: courseMembers.status, student_no: courseMembers.studentNo })
      .from(courseMembers)
      .where(and(eq(courseMembers.courseId, cid), eq(courseMembers.userId, userId)))
      .limit(1),
    studentNoHeldStmt(db, cid, input.student_no ?? null),
  ]);
  if (!m || m.status !== 'active' || m.role !== 'student') throw new AppError('common.errNotFound');
  const target = input.student_no === undefined ? m.student_no : input.student_no;
  if (input.student_no === undefined && target === null)
    throw new AppError('common.errValidation', { extra: { fields: { student_no: 'roster.validation.studentNoInvalid' } } });
  const mine = and(eq(courseMembers.courseId, cid), eq(courseMembers.userId, userId), eq(courseMembers.status, 'active'));
  const state = target === null ? null : 'confirmed';
  const audited = auditInsert(db, {
    actorId,
    courseId: cid,
    action: 'roster.student_no',
    targetType: 'user',
    targetId: userId,
    details: { state: state ?? 'cleared' },
    ...meta,
  });
  const keeps = target !== null && m.student_no !== null && numberKey(target) === numberKey(m.student_no);
  // Setting a new number: anyone holding it (any state) refuses it; the unique index is the guard against a race.
  if (target !== null && !keeps && holder !== undefined) throw studentNoTaken();
  const writes = [
    settleConflicts({ course: sql`${cid}`, leaving: [userId] }),
    db
      .update(courseMembers)
      .set({ studentNo: target, studentNoState: state, studentNoFromRoster: target === null ? null : true, studentNoTaken: null })
      .where(mine),
    bumpStatsRev(db, cid),
    audited,
  ];
  // Confirming the number held: the others who claim it step aside first (claimed / conflict, never confirmed), or the unique index
  // refuses the confirmation.
  const others = keeps
    ? db
        .update(courseMembers)
        .set({ studentNo: null, studentNoState: null, studentNoFromRoster: null, studentNoTaken: null })
        .where(
          and(
            eq(courseMembers.courseId, cid),
            eq(courseMembers.status, 'active'),
            sql`${studentNoKeySql(courseMembers.studentNo)} = ${studentNoKeySql(target)}`,
            ne(courseMembers.userId, userId),
            inArray(courseMembers.studentNoState, ['claimed', 'conflict']),
          ),
        )
        .returning({ user_id: courseMembers.userId })
    : undefined;
  let told: string[];
  try {
    const done = await oneWriteRows(db, writes, sql`m.user_id`, {
      first: others === undefined ? lockCourse(cid) : [lockCourse(cid), others],
      checks: target === null ? [] : [studentNoFreeCheck(cid, userId, sql`${target}::text`)],
    });
    const alsoTold = [...((done.first[1] ?? []) as unknown[]), ...done.rows] as { user_id: string }[];
    told = [userId, ...alsoTold.map((r) => r.user_id)];
  } catch (e) {
    if (isCapacityExceeded(e, 'student_no') || isUniqueViolation(e, 'student_no')) throw studentNoTaken();
    throw e;
  }
  // No cache bump (no cached view shows the number; stats_rev above covers stats and exports). Staff screens do: they hear it,
  // and so does every member whose own standing changed: this one, those who lost the number, and those left alone with one.
  await notifyRosterChanged(env, cid, { users: told });
  return { user_id: userId, student_no: target, student_no_state: state };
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
  /** The name has a character that could not be read (SDD §22.87): staff should check it. */
  name_unclear?: true;
  /** An `already_member` who is an auditing student now: importing makes them a counted student. */
  auditing?: boolean;
  /**
   * A valid row whose number a member typed in by themselves (SDD §22.69): the row imports, both become 'conflict', and staff
   * settle it (PATCH /members/{uid}/student-no). `user_id` / `display_name` = the member who claimed it.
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
  /** Rows whose number a member claimed by themselves (they import, and staff pick). */
  claim_conflicts: number;
}

const emailCheck = z.email();
const isClaim = (state: string | null) => state === 'claimed' || state === 'conflict';

const fieldOf = (src: ImportSource) => (src.paste !== undefined ? 'paste' : 'csv');

function parseChecked(src: ImportSource): ParsedImport {
  const parsed = parseImportSource(src);
  const field = fieldOf(src);
  if (parsed.rows.length === 0)
    throw new AppError('common.errValidation', { extra: { fields: { [field]: 'roster.validation.csvEmpty' } } });
  if (parsed.rows.length > POLICY.ROSTER_MAX)
    throw new AppError('common.errValidation', {
      extra: { fields: { [field]: 'roster.validation.csvTooManyRows' }, max_rows: POLICY.ROSTER_MAX },
    });
  return parsed;
}

/** What the App uploads: a comparison by student number when no row has an e-mail (SDD §22.88), else the accounts to add. */
export async function previewRoster(env: Env, cid: string, actorId: string, input: ImportSource & { saved?: true | undefined }) {
  const src: ImportSource = input.saved ? { rows: await savedRows(env, cid) } : input;
  const parsed = parseChecked(src);
  return parsed.numbersOnly
    ? previewMatch(env, cid, actorId, parsed, fieldOf(src))
    : previewAccounts(env, cid, actorId, parsed, fieldOf(src));
}

/** The accounts a csv with e-mails would add (school sync). */
export const previewImport = (env: Env, cid: string, actorId: string, csv: string) =>
  previewAccounts(env, cid, actorId, parseChecked({ csv }), 'csv');

async function previewAccounts(env: Env, cid: string, actorId: string, input: ParsedImport, field: string) {
  const { kind, rows: parsed } = input;

  // Current course state, fetched once.
  const db = createDb(env.UNICOU_DB);
  const emails = [...new Set(parsed.map((p) => p.email).filter((e) => e !== ''))];
  const memberRows = db
    .select({
      user_id: courseMembers.userId,
      email: users.email,
      display_name: users.displayName,
      student_no: courseMembers.studentNo,
      student_no_state: courseMembers.studentNoState,
      course_role: courseMembers.courseRole,
      auditing: courseMembers.auditing,
    })
    .from(courseMembers)
    .innerJoin(users, eq(users.id, courseMembers.userId))
    .where(and(eq(courseMembers.courseId, cid), eq(courseMembers.status, 'active')));
  const accountRows = db
    .select({ email: users.email, role: users.role })
    .from(users)
    .where(and(isNull(users.deletedAt), inList(users.email, emails)));
  const [members, accounts, groupNames, [freeze]] = await runBatch(db, [
    memberRows,
    accountRows,
    groupNamesStmt(db, cid),
    openFreezeStmt(db, cid),
  ]);
  const memberEmails = new Map(members.map((m) => [m.email, m.course_role]));
  const auditors = new Set(members.filter((m) => m.auditing).map((m) => m.email));
  // A number held as a claim (or already in conflict) does not fail the row; a number staff confirmed does (SDD §22.69).
  const takenNos = new Set(members.flatMap((m) => (m.student_no !== null && !isClaim(m.student_no_state) ? numberKey(m.student_no) : [])));
  const claims = new Map(
    members.flatMap((m) => (m.student_no !== null && isClaim(m.student_no_state) ? [[numberKey(m.student_no), m] as const] : [])),
  );

  const accountRole = new Map<string, string>(accounts.map((a) => [a.email, a.role]));

  /** E-mail → the student number of its first row. */
  const seenEmails = new Map<string, string | null>();
  const keyOf = (no: string | null) => (no === null ? null : numberKey(no));
  /** What a row is by itself; undefined = someone to add, unless the number says otherwise (below). */
  const settled = parsed.map((p): PreviewRow | undefined => {
    const row: PreviewRow = { ...p, status: 'error' };
    const fail = (error: string): PreviewRow => ({ ...row, error });
    if (!emailCheck.safeParse(p.email).success || p.email.length > 254) return fail('roster.validation.invalidEmail');
    if (p.name.length > 50) return fail('roster.validation.nameTooLong');
    if (p.student_no !== null && p.student_no.length > 20) return fail('roster.validation.studentNoInvalid');
    if (p.group !== null && p.group.length > 30) return fail('roster.validation.groupNameTooLong');
    // The same student twice is said by number: an address made from the number is not something the teacher wrote.
    if (seenEmails.has(p.email))
      return fail(
        p.student_no !== null && seenEmails.get(p.email) === keyOf(p.student_no)
          ? 'roster.validation.duplicateStudentNo'
          : 'roster.validation.duplicateEmail',
      );
    seenEmails.set(p.email, keyOf(p.student_no));
    const role = memberEmails.get(p.email);
    if (role !== undefined) {
      if (role !== 'student') return fail('roster.validation.isStaff');
      return { ...row, status: 'already_member', ...(auditors.has(p.email) ? { auditing: true } : {}) };
    }
    return (accountRole.get(p.email) ?? 'student') === 'student' ? undefined : fail('roster.validation.notStudentAccount');
  });
  const heldTwice = numbersHeldTwice(parsed.map((p, i) => ({ email: p.email, student_no: p.student_no, adds: settled[i] === undefined })));
  const out = parsed.map((p, i): PreviewRow => {
    const done = settled[i];
    if (done !== undefined) return done;
    if (heldTwice[i] || (p.student_no !== null && takenNos.has(numberKey(p.student_no))))
      return { ...p, status: 'error', error: 'roster.validation.duplicateStudentNo' };
    const claimant = p.student_no === null ? undefined : claims.get(numberKey(p.student_no));
    return {
      ...p,
      status: !accountRole.has(p.email) ? 'new_account' : 'existing_account',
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
  const groups = importGroups(groupNames, out);
  if (groups.filter((g) => !g.exists).length + groupNames.length > POLICY.GROUPS_MAX)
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
  // Add/drop difference (SDD §22.43): who is in the course and not in this file. Importing never removes anyone.
  const missing = members
    .filter((m) => m.course_role === 'student' && !m.auditing && !seenEmails.has(m.email))
    .map((m) => ({ user_id: m.user_id, display_name: m.display_name, email: m.email, student_no: m.student_no }));
  return {
    import_id: id,
    expires_at: t + POLICY.ROSTER_IMPORT_PREVIEW_TTL,
    source: kind,
    summary,
    groups,
    rows: out,
    missing,
    frozen: freeze !== undefined,
  };
}

/** Active students of the course by e-mail, for the difference report. */
export const studentsByEmail = (env: Env, cid: string) => studentsByEmailStmt(createDb(env.UNICOU_DB), cid);

const studentsByEmailStmt = (db: Database, cid: string) =>
  db
    .select({ user_id: courseMembers.userId, email: users.email, joined_via: courseMembers.joinedVia, auditing: courseMembers.auditing })
    .from(courseMembers)
    .innerJoin(users, eq(users.id, courseMembers.userId))
    .where(and(eq(courseMembers.courseId, cid), eq(courseMembers.courseRole, 'student'), eq(courseMembers.status, 'active')));

/**
 * `onAdded`: the caller writes the difference report itself (school sync) and is told whom this commit added or
 * turned from auditing into a counted student. `unattended`: no person started it, so `actorId`, who stands in for the system in the
 * records, is told of conflicts like the rest of the staff.
 */
export async function commitImport(
  env: Env,
  importId: string,
  actorId: string,
  meta: RequestMeta,
  opts: { onAdded?: (userIds: string[]) => void; unattended?: boolean } = {},
) {
  const db = createDb(env.UNICOU_DB);
  const [imp] = await db
    .select({
      course_id: rosterImports.courseId,
      rows_json: rosterImports.rowsJson,
      summary_json: rosterImports.summaryJson,
      status: rosterImports.status,
      expires_at: rosterImports.expiresAt,
    })
    .from(rosterImports)
    .where(eq(rosterImports.id, importId))
    .limit(1);
  if (!imp) throw new AppError('common.errNotFound');
  const cid = imp.course_id;
  // A comparison by student number has its own commit (matchImport.ts); its rows have no accounts to add.
  if ((JSON.parse(imp.summary_json) as { mode?: string }).mode === MATCH_MODE) throw new AppError('roster.errImportNotPending');

  const res = await runAlone(env, `roster-import:${cid}`, async (lease) => {
    const t = now();
    if (imp.status !== 'preview' || imp.expires_at <= t) throw new AppError('roster.errImportNotPending');
    const all = JSON.parse(imp.rows_json) as PreviewRow[];
    const rows = all.filter((r) => r.status === 'new_account' || r.status === 'existing_account');
    // The file against the course as it is now: listed auditing students become counted students.
    const listed = new Set(all.map((r) => r.email));
    const [students, existingGroups, [freeze]] = await runBatch(db, [
      studentsByEmailStmt(db, cid),
      groupNamesStmt(db, cid),
      openFreezeStmt(db, cid),
    ]);
    const promoted = students.filter((s) => s.auditing && listed.has(s.email)).map((s) => s.user_id);
    const missing = students.filter((s) => !s.auditing && !listed.has(s.email)).map((s) => s.user_id);
    if ((rows.length > 0 || promoted.length > 0) && freeze !== undefined) throw new AppError('roster.errFrozen');
    if (students.length + rows.length > POLICY.ROSTER_MAX) throw new AppError('courses.errRosterFull');
    // T-ROS-10: every valid row with a group (new or already a member) is (re)assigned to it.
    const assign = all.filter((r) => r.status !== 'error' && r.group !== null).map((r) => ({ email: r.email, group: r.group }));
    const groupNames = [...new Set(assign.map((a) => a.group))];
    const newGroups = importGroups(existingGroups, all).filter((g) => !g.exists);
    if (newGroups.length + existingGroups.length > POLICY.GROUPS_MAX) throw new AppError('group.errTooMany');

    const activated = new Set<string>();
    const ids = await inviteIds(env, rows, activated);
    const payload = JSON.stringify(
      rows.map((r, i) => ({ id: ids[i], email: r.email, name: r.name || placeholderName(r.email), student_no: r.student_no })),
    );
    // Members whose file number equals the one they typed in themselves: the roster matches the claim (SDD §22.69).
    const matched = JSON.stringify(
      all.filter((r) => r.status === 'already_member' && r.student_no !== null).map((r) => ({ email: r.email, student_no: r.student_no })),
    );
    const committed = sql`(SELECT ${rosterImports.status} FROM ${rosterImports} WHERE ${rosterImports.id} = ${importId}) = 'committed'`;
    const claimedHere = and(
      eq(courseMembers.courseId, cid),
      eq(courseMembers.status, 'active'),
      eq(courseMembers.studentNoState, 'claimed'),
      committed,
    );
    const queries: [Statement, ...Statement[]] = [
      // The course's write lock, then the limits, atomic with the inserts below (a join code can race the import).
      lockCourse(cid),
      raw(sql`SELECT ${capacityCheck(cid, 'roster', rows.length)}, ${capacityCheck(cid, 'groups', newGroups.length)}`),
      // Only one commit can flip preview → committed; the rest of the batch is a no-op otherwise.
      db
        .update(rosterImports)
        .set({ status: 'committed' })
        .where(and(eq(rosterImports.id, importId), eq(rosterImports.status, 'preview'), sql`${rosterImports.expiresAt} > ${t}`)),
      // The roster matches a typed-in number (same person, same number): no longer a claim, and spelled as in the file.
      db
        .update(courseMembers)
        .set({
          studentNoState: 'confirmed',
          studentNoFromRoster: true,
          studentNoTaken: null,
          studentNo: sql`(SELECT ${jsonCol('m', 'student_no')} FROM ${jsonRows(matched, 'm', ['email:text', 'student_no:text'])}
                            JOIN ${users} mu ON mu.email = ${jsonCol('m', 'email')} AND mu.deleted_at IS NULL WHERE mu.id = ${courseMembers.userId})`,
        })
        .where(
          and(
            claimedHere,
            sql`EXISTS (SELECT 1 FROM ${jsonRows(matched, 'm', ['email:text', 'student_no:text'])} JOIN ${users} mu ON mu.email = ${jsonCol('m', 'email')} AND mu.deleted_at IS NULL
                         WHERE mu.id = ${courseMembers.userId} AND ${studentNoKeySql(jsonCol('m', 'student_no'))} = ${studentNoKeySql(courseMembers.studentNo)})`,
          ),
        )
        .returning({ user_id: courseMembers.userId }),
      // A file number somebody else typed in: the claim and the roster row both become 'conflict' for staff to settle.
      db
        .update(courseMembers)
        // A claim is a typed number, so one whose origin was never recorded is known here.
        .set({ studentNoState: 'conflict', studentNoFromRoster: sql`COALESCE(${courseMembers.studentNoFromRoster}, 0)` })
        .where(
          and(
            claimedHere,
            // Never against the person the file row is for (they may have joined by code after the preview); a new account has no
            // users row yet, hence LEFT JOIN.
            sql`${studentNoKeySql(courseMembers.studentNo)} IN (SELECT ${studentNoKeySql(jsonCol('j', 'student_no'))} FROM ${jsonRows(payload, 'j', ['email', 'id', 'name', 'student_no:text'])} LEFT JOIN ${users} u ON u.email = ${jsonCol('j', 'email')}
                                               WHERE ${jsonCol('j', 'student_no')} IS NOT NULL AND u.id IS DISTINCT FROM ${courseMembers.userId})`,
          ),
        )
        .returning({ user_id: courseMembers.userId }),
      // INSERT … SELECT FROM json_each: up to ROSTER_MAX rows, beyond D1's 100-parameter cap as multi-row VALUES.
      // insert().select(sql) lists every column in table order, so the SELECT supplies each one; columns the
      // original left to their DEFAULT get the same default (admin_scope 'platform', is_active 1, is_banned 0,
      // token_version 0, locale 'zh-TW', attendance_show_on_home 1, timetable_visibility 'private', friend_requests_open 1, avatar_visibility 'self';
      // the rest NULL (dismissed_hints_json, uniauth_standing_version, display_name_kind and avatar_url included), username, term_region, attendance_defaults_json and home_live_until included; invite_expires_at =
      // INVITE_TTL from now: a pending invitation).
      db
        .insert(users)
        .select(
          sql`SELECT ${jsonCol('j', 'id')}, ${jsonCol('j', 'email')}, NULL, NULL, ${jsonCol('j', 'name')},
                     ${jsonCol('j', 'student_no')}, 'student', 'platform', 1, 0, 0, NULL, NULL, 'zh-TW', NULL, NULL, NULL, 1, NULL, NULL,
                     ${inviteExpiry(t)}, NULL, 'private', 1, ${t}, ${t}, NULL, NULL, NULL, NULL, NULL, NULL, 'self'
                FROM ${jsonRows(payload, 'j', ['email', 'id', 'name', 'student_no:text'])} WHERE ${committed}`,
        )
        .onConflictDoNothing(),
      db
        .insert(courseMembers)
        .select(
          sql`SELECT ${cid}, u.id, 'student', (SELECT COALESCE(MAX(seat_no), 0) FROM ${courseMembers} WHERE course_id = ${cid}) + j.ord,
                     ${jsonCol('j', 'student_no')}, 'import', 'active', ${t}, NULL, ${frozenFlag(cid)},
                     CASE WHEN ${jsonCol('j', 'student_no')} IS NULL THEN NULL
                          WHEN EXISTS (SELECT 1 FROM ${courseMembers} x WHERE x.course_id = ${cid} AND x.status = 'active'
                                          AND ${studentNoKeySql(sql`x.student_no`)} = ${studentNoKeySql(jsonCol('j', 'student_no'))} AND x.student_no_state = 'conflict')
                          THEN 'conflict' ELSE 'confirmed' END,
                     CASE WHEN ${jsonCol('j', 'student_no')} IS NULL THEN NULL ELSE 1 END, NULL
                FROM ${jsonRows(payload, 'j', ['email', 'id', 'name', 'student_no:text'])} JOIN ${users} u ON u.email = ${jsonCol('j', 'email')} AND u.deleted_at IS NULL
               WHERE ${committed}`,
        )
        .onConflictDoUpdate({
          target: [courseMembers.courseId, courseMembers.userId],
          set: {
            status: 'active',
            removedAt: null,
            seatNo: sql`excluded.seat_no`,
            joinedVia: 'import',
            auditing: sql`excluded.auditing`,
            // A returning student takes the file's number (or none): the one left on the removed row is not revived (SDD §22.69).
            studentNo: sql`excluded.student_no`,
            studentNoState: sql`excluded.student_no_state`,
            studentNoFromRoster: sql`excluded.student_no_from_roster`,
            studentNoTaken: null,
          },
          setWhere: sql`${courseMembers.status} = 'removed' AND ${courseMembers.courseRole} = 'student'`,
        }),
      ...(assign.length > 0 ? importGroupQueries(db, cid, importId, groupNames, JSON.stringify(assign), t) : []),
      db
        .update(courseMembers)
        .set({ auditing: false })
        .where(and(eq(courseMembers.courseId, cid), inList(courseMembers.userId, promoted), committed)),
      bumpStatsRev(db, cid),
      auditInsert(db, {
        actorId,
        courseId: cid,
        action: 'roster.import',
        targetType: 'roster_import',
        targetId: importId,
        details: { rows: rows.length, grouped: assign.length, promoted: promoted.length },
        ...meta,
      }),
    ];
    // Fencing: the reads above are only safe to act on while this import still holds the course lock.
    // If the lease lapsed and another import took over, refuse rather than write from a stale preview;
    // the batch's own preview-to-committed flip still guards the write itself.
    if (lease.lost) throw new AppError('roster.errImportInProgress');
    let results: Awaited<ReturnType<typeof runBatch>>;
    try {
      // Every query here is a write without RETURNING, so each batch result is the raw D1Result.
      results = (await runBatch(db, queries)).slice(2);
    } catch (e) {
      if (isCapacityExceeded(e, 'roster')) throw new AppError('courses.errRosterFull');
      if (isCapacityExceeded(e, 'groups')) throw new AppError('group.errTooMany');
      if (isUniqueViolation(e)) throw new AppError('roster.errImportConflict');
      throw e;
    }
    if (writtenRows(results[0]) === 0) throw new AppError('roster.errImportNotPending');
    await activateInvited(env, activated);

    const [affected, conflicts] = await runBatch(db, [
      db
        .select({ id: users.id, activated_at: users.activatedAt })
        .from(users)
        .where(
          and(
            isNull(users.deletedAt),
            inList(
              users.email,
              rows.map((r) => r.email),
            ),
          ),
        ),
      db
        .select({ user_id: courseMembers.userId })
        .from(courseMembers)
        .where(and(eq(courseMembers.courseId, cid), eq(courseMembers.status, 'active'), eq(courseMembers.studentNoState, 'conflict'))),
    ]);
    return {
      conflicts: conflicts.map((r) => r.user_id),
      created_accounts: writtenRows(results[3]),
      added: writtenRows(results[4]),
      grouped: assign.length > 0 ? writtenRows(results[results.length - 4]) : 0,
      promoted,
      missing,
      userIds: [...new Set([...affected.map((a) => a.id), ...promoted])],
      // Members whose typed-in number the file confirmed or put in conflict: their own page says so.
      settled: ([results[1], results[2]] as { user_id: string }[][]).flatMap((r) => r.map((m) => m.user_id)),
      addedIds: [...affected.map((a) => a.id), ...promoted],
      pendingActivation: affected.filter((a) => a.activated_at === null).map((a) => a.id),
    };
  });
  if (!res.ran) throw new AppError('roster.errImportInProgress');
  // Pending invitations (new or re-invited) run INVITE_TTL from now; nothing is mailed.
  await renewInvitesQuietly(env, res.result.pendingActivation);
  try {
    if (opts.onAdded !== undefined) opts.onAdded(res.result.addedIds);
    else
      await insertRosterDiff(env, cid, actorId, {
        source: 'import',
        applied: true,
        added: res.result.addedIds.map((user_id) => ({ user_id })),
        removed: [],
        missing: res.result.missing.map((user_id) => ({ user_id })),
      });
  } finally {
    // After the difference report is written, so a screen that reloads on the hint finds it; also when writing it failed.
    await invalidateCourse(env, cid, res.result.userIds, { groups: true, settled: res.result.settled });
  }
  // Notification center: student-number conflicts this import left for staff to settle (never the numbers themselves).
  const { conflicts } = res.result;
  if (conflicts.length > 0)
    await notifyCourseStaff(env, cid, {
      kind: 'student_no_conflict',
      refId: importId,
      text: { template: 'student_no_conflict_roster', count: conflicts.length },
      dedupeKey: `student_no_conflict:${cid}:${conflicts.sort().slice(0, 20).join(',')}`,
      ...(opts.unattended === true ? {} : { actorId }),
    });
  return {
    created_accounts: res.result.created_accounts,
    added: res.result.added,
    /** Accounts in this import still waiting to be claimed by a Google / Apple sign-in (no e-mail is sent). */
    pending_invitations: res.result.pendingActivation.length,
    grouped: res.result.grouped,
    /** Auditing students who became counted students because the file lists them. */
    promoted: res.result.promoted.length,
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
  const shift = db
    .update(courseMembers)
    .set({ seatNo: sql`${courseMembers.seatNo} + ${SHIFT}` })
    .where(and(activeStudents, isNotNull(courseMembers.seatNo)));
  const writes = [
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
  ];
  await oneWrite(db, writes, { first: shift });
  await notifyRosterChanged(env, cid);
  return { students: order.map((user_id, i) => ({ user_id, seat_no: i + 1 })) };
}
