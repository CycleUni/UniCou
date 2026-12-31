/**
 * Course-roster sync from the school (SDD §22.20): the term's enrollments, from a file the school admin uploads or the
 * school's own API, become school-managed courses (one per term + course code) with their teachers, TAs and students.
 *
 * Each call takes whole courses (every row of a course in the same batch) and, per course:
 *  - creates the course on first sight, its primary teacher the first teacher row (title and term from the school);
 *  - makes sure every teacher and TA is staff (a pending invitation when the person has no account yet — the school
 *    sign-in or Google claims it later). A new teacher must be on the school's domains unless a platform admin runs it;
 *  - adds students through the ordinary roster import (same validation, student numbers, pending invitations);
 *  - removes students who came from an import and are no longer listed (dropped the course). Students who joined
 *    by code or were added by hand, and staff, are never removed by a sync, and neither are auditing students.
 *  - writes a difference report (added / removed / in the course but not listed, SDD §22.43); on a frozen roster it
 *    changes no student and only reports what the school's list would have changed.
 * Problems are per row or per course and do not stop the batch; they come back in the summary.
 */
import { and, eq, isNull, sql } from 'drizzle-orm';
import { courseMembers, courses, createDb, groupMembers, schoolRosterSyncs, schools, users, runBatch } from '../../db';
import type { Env } from '../../env';
import { activateInvited, inviteId, uniauthEnabled } from '../accounts/uniauth';
import { AppError } from '../../lib/errors';
import { inList } from '../../lib/sql';
import { numberKey, numbersHeldTwice } from '../../lib/studentNo';
import { uuidv7 } from '../../lib/ids';
import { POLICY } from '../../lib/policy';
import { now } from '../../lib/time';
import { writeTogether } from '../../lib/writeTogether';
import { auditInsert, type RequestMeta } from '../admin/audit';
import { inviteExpiry, renewInvitesQuietly } from '../accounts/invitations';
import { findUserByEmail, normaliseEmail } from '../accounts/users';
import { createCourse } from '../courses/courses';
import { bumpStatsRev, isUniqueViolation, openFreezeStmt } from '../roster/members';
import { commitImport, invalidateCourse, previewImport, studentsByEmail } from '../roster/roster';
import { lockCourse } from '../roster/capacity';
import { type Settled, settleConflictsStmt } from '../roster/studentNo';
import { type DiffEntry, insertRosterDiff, isRosterFrozen } from '../roster/enrolment';
import { addTa } from '../roster/tas';
import { addTeacher } from '../roster/teachers';
import { settleSelfTeacher } from '../accounts/selfTeachers';
import { closePendingApplication } from '../accounts/teacherApplications';
import { onSchoolDomain } from './staffRules';

export const SYNC_MAX_COURSES = 20;
export const SYNC_MAX_ROWS = 2000;

export type SyncRole = 'teacher' | 'ta' | 'student';

export interface SyncRow {
  course_code: string;
  course_title: string;
  role: SyncRole;
  email: string;
  name?: string | undefined;
  student_no?: string | undefined;
}

export interface CourseOutcome {
  course_code: string;
  course_id: string | null;
  created: boolean;
  added: number;
  removed: number;
  /** Row-level problems: e-mail + error key (validation key or error code). */
  errors: { email: string; error: string }[];
}

export interface SyncSummary {
  courses: number;
  courses_created: number;
  added: number;
  removed: number;
  errors: number;
  results: CourseOutcome[];
}

/** An error key for the summary: a validation key as is, an AppError's code, anything else internal. */
const errorKey = (e: unknown): string => (typeof e === 'string' ? e : e instanceof AppError ? e.code : 'common.errInternal');

/** RFC 4180 cell without the export-side formula guard: this CSV is only read back by our own parser. */
const cell = (v: string) => `"${v.replace(/"/g, '""')}"`;

/** Whose addresses this run may make a teacher of. */
type Vouches = (email: string) => boolean;

/**
 * A platform admin may make anybody a teacher; a school (its admins, its API) only its own people. Without the shared registry there
 * are no domains to go by. One read per run.
 */
export async function vouchesFor(env: Env, schoolId: string, anyTeacher: boolean): Promise<Vouches> {
  if (anyTeacher || !uniauthEnabled(env)) return () => true;
  const [school] = await createDb(env.UNICOU_DB).select().from(schools).where(eq(schools.id, schoolId)).limit(1);
  return (email) => school !== undefined && onSchoolDomain(email, school);
}

export const NOT_OURS = 'schools.validation.rosterStaffDomain';
/** An import's apply step: somebody who would be removed now, but was not in the preview the person saw (SDD §22.116). */
export const REMOVAL_HELD = 'schools.validation.rosterRemovalHeld';
/** The row would make somebody a teacher ([role] = their account's, undefined = none yet) whom the run may not. */
const refusesTeacher = (role: string | undefined, vouched: boolean) =>
  !vouched && (role === undefined || role === 'student' || role === 'ta');

/**
 * A staff account for [email]: the existing one (a student promoted to teacher), or a pending invitation. Null when that
 * would make a teacher of somebody the run may not (`vouched` false).
 */
async function ensureStaffAccount(env: Env, email: string, name: string, role: 'teacher' | 'ta', vouched: boolean) {
  const db = createDb(env.UNICOU_DB);
  let user = await findUserByEmail(env, email);
  if (role === 'teacher' && refusesTeacher(user?.role, vouched)) return null;
  if (user === null) {
    const t = now();
    const activated = new Set<string>();
    await db
      .insert(users)
      .values({
        id: await inviteId(env, email, name, activated),
        email,
        displayName: name,
        role,
        inviteExpiresAt: inviteExpiry(t),
        createdAt: t,
        updatedAt: t,
      })
      .onConflictDoNothing();
    await activateInvited(env, activated);
    user = await findUserByEmail(env, email);
  } else if (role === 'teacher' && (user.role === 'student' || user.role === 'ta')) {
    // The school says this person teaches: a teacher without review (SDD §22.33), any pending application closed.
    await writeTogether(db, [
      settleSelfTeacher(db, user.id),
      db.update(users).set({ role: 'teacher', updatedAt: now() }).where(eq(users.id, user.id)),
    ]);
    await closePendingApplication(env, user.id, { outcome: 'approved', via: 'roster', actorId: null });
    user = await findUserByEmail(env, email);
  } else if (role === 'teacher' && user.role === 'teacher' && vouched) {
    // Perhaps one who made themselves a teacher: the school has confirmed them now (SDD §22.108).
    await settleSelfTeacher(db, user.id);
  }
  if (user === null) throw new AppError('common.errInternal');
  if (user.activated_at === null) await renewInvitesQuietly(env, [user.id]);
  return user;
}

async function findManagedCourse(env: Env, schoolId: string, key: string): Promise<{ id: string; owner_id: string } | null> {
  const [row] = await createDb(env.UNICOU_DB)
    .select({ id: courses.id, owner_id: courses.ownerId })
    .from(courses)
    .where(and(eq(courses.schoolId, schoolId), eq(courses.externalKey, key), isNull(courses.deletedAt)))
    .limit(1);
  return row ?? null;
}

/**
 * One course of a run: the only place these rules are written (the import's apply step uses it too). [uploaderId]: who uploaded the rows;
 * null for the school's API, where the course's owner stands in (audit rows need an actor). [mayRemove]: the addresses that may be removed;
 * anybody else who is no longer listed stays, and is reported. Undefined: everybody who is no longer listed goes.
 */
export async function syncCourse(
  env: Env,
  uploaderId: string | null,
  schoolId: string,
  term: string,
  code: string,
  rows: SyncRow[],
  meta: RequestMeta,
  vouches: Vouches,
  mayRemove?: ReadonlySet<string>,
): Promise<CourseOutcome> {
  const out: CourseOutcome = { course_code: code, course_id: null, created: false, added: 0, removed: 0, errors: [] };
  const fail = (email: string, e: unknown) => out.errors.push({ email, error: errorKey(e) });
  const teachers = rows.filter((r) => r.role === 'teacher');
  const staff = (r: SyncRow, role: 'teacher' | 'ta') => ensureStaffAccount(env, r.email, r.name ?? r.email, role, vouches(r.email));
  const key = `${term}|${code}`;

  let course = await findManagedCourse(env, schoolId, key);
  if (course === null) {
    let owner: Awaited<ReturnType<typeof ensureStaffAccount>> = null;
    // The first teacher the run may make one; those refused before them are reported here and not tried again below.
    while (owner === null) {
      const next = teachers[0];
      if (next === undefined) {
        out.errors.push({ email: '', error: 'schools.validation.rosterNoTeacher' });
        return out;
      }
      owner = await staff(next, 'teacher');
      if (owner === null) {
        fail(next.email, NOT_OURS);
        teachers.shift();
      }
    }
    const actorId = uploaderId ?? owner.id;
    const title = rows[0]?.course_title ?? code;
    try {
      const { id } = await createCourse(env, owner.id, { title, semester: term }, meta, { schoolId, externalKey: key, actorId });
      course = { id, owner_id: owner.id };
      out.created = true;
    } catch (e) {
      // Another batch created it a moment ago.
      if (!isUniqueViolation(e, 'external_key')) throw e;
      course = await findManagedCourse(env, schoolId, key);
      if (course === null) throw e;
    }
  }
  const cid = course.id;
  const actorId = uploaderId ?? course.owner_id;
  out.course_id = cid;

  // Teachers first, so when the list has more staff than COURSE_STAFF_MAX it is TAs that are refused. A refused row is reported
  // (courses.errStaffLimit) and everything else still syncs.
  for (const r of [...teachers, ...rows.filter((x) => x.role === 'ta')]) {
    try {
      const user = await staff(r, r.role === 'teacher' ? 'teacher' : 'ta');
      if (user === null) fail(r.email, NOT_OURS);
      else if (r.role === 'teacher') await addTeacher(env, cid, actorId, user.email, meta);
      else await addTa(env, cid, actorId, { email: r.email, display_name: r.name }, meta);
    } catch (e) {
      if (!(e instanceof AppError && e.code === 'tas.errIsOwner')) fail(r.email, e);
    }
  }

  await syncStudents(
    env,
    cid,
    actorId,
    rows.filter((r) => r.role === 'student'),
    out,
    fail,
    meta,
    // The owner did nothing themselves, so they are notified like the others.
    uploaderId === null,
    mayRemove,
  );
  return out;
}

type ExistingStudent = Awaited<ReturnType<typeof studentsByEmail>>[number];

/** Students imported from the school who are no longer listed; auditing, manual and join-code students stay. */
function droppedStudentIds(before: readonly ExistingStudent[], listedEmails: ReadonlySet<string>): string[] {
  return before.filter((m) => !m.auditing && m.joined_via === 'import' && !listedEmails.has(m.email)).map((m) => m.user_id);
}

async function syncStudents(
  env: Env,
  cid: string,
  actorId: string,
  students: SyncRow[],
  out: CourseOutcome,
  fail: (email: string, e: unknown) => void,
  meta: RequestMeta,
  unattended: boolean,
  mayRemove?: ReadonlySet<string>,
): Promise<void> {
  const emails = new Set(students.map((s) => s.email));
  const before = await studentsByEmail(env, cid);
  const emailOf = new Map(before.map((m) => [m.user_id, m.email]));
  const dropped: string[] = [];
  for (const id of droppedStudentIds(before, emails)) {
    const email = emailOf.get(id) ?? '';
    if (mayRemove === undefined || mayRemove.has(email)) dropped.push(id);
    else fail(email, REMOVAL_HELD);
  }
  /** Not listed, but not ours to remove: added by hand or joined by code. */
  const missing = before.filter((m) => !m.auditing && m.joined_via !== 'import' && !emails.has(m.email)).map((m) => m.user_id);
  const frozen = await isRosterFrozen(env, cid);
  let added: DiffEntry[] = [];
  if (students.length > 0) {
    const csv = ['name,email,student_no', ...students.map((s) => [s.name ?? '', s.email, s.student_no ?? ''].map(cell).join(','))].join(
      '\n',
    );
    try {
      const preview = await previewImport(env, cid, actorId, csv);
      for (const r of preview.rows) if (r.status === 'error') fail(r.email, r.error);
      const incoming = preview.rows.filter((r) => r.status === 'new_account' || r.status === 'existing_account' || r.auditing === true);
      if (frozen) added = incoming.map((r) => ({ email: r.email, student_no: r.student_no }));
      else if (incoming.length > 0) {
        const done = await commitImport(env, preview.import_id, actorId, meta, {
          onAdded: (ids) => (added = ids.map((user_id) => ({ user_id }))),
          unattended,
        });
        out.added = done.added;
      }
    } catch (e) {
      fail('', e);
    }
  }
  if (!frozen) out.removed = await removeDropped(env, cid, actorId, dropped, meta);
  else if (added.length + dropped.length > 0) fail('', 'roster.errFrozen');
  await insertRosterDiff(env, cid, actorId, {
    source: 'sync',
    applied: !frozen,
    added,
    removed: dropped.map((user_id) => ({ user_id })),
    missing: missing.map((user_id) => ({ user_id })),
  });
}

/** Removes the students the school's list no longer has (with their groups), in one batch. Their records stay. */
async function removeDropped(env: Env, cid: string, actorId: string, ids: string[], meta: RequestMeta): Promise<number> {
  if (ids.length === 0) return 0;
  const db = createDb(env.UNICOU_DB);
  const t = now();
  const [, , settled] = await runBatch(db, [
    lockCourse(cid),
    db
      .update(courseMembers)
      .set({ status: 'removed', removedAt: t })
      .where(and(eq(courseMembers.courseId, cid), inList(courseMembers.userId, ids), eq(courseMembers.status, 'active'))),
    settleConflictsStmt({ course: sql`${cid}` }),
    db.delete(groupMembers).where(and(eq(groupMembers.courseId, cid), inList(groupMembers.userId, ids))),
    bumpStatsRev(db, cid),
    auditInsert(db, {
      actorId,
      courseId: cid,
      action: 'roster.sync_remove',
      targetType: 'course',
      targetId: cid,
      details: { removed: ids.length },
      ...meta,
    }),
  ]);
  await invalidateCourse(env, cid, ids, {
    groups: true,
    removed: ids,
    settled: (settled as Settled[]).map((s) => s.user_id),
  });
  return ids.length;
}

function groupChecked(rows: readonly SyncRow[]): Map<string, SyncRow[]> {
  const byCourse = groupByCourse(rows.map((r) => ({ ...r, email: normaliseEmail(r.email) })));
  if (byCourse.size > SYNC_MAX_COURSES || rows.length > SYNC_MAX_ROWS) {
    throw new AppError('admin.errRosterInvalid', { extra: { max_courses: SYNC_MAX_COURSES, max_rows: SYNC_MAX_ROWS } });
  }
  return byCourse;
}

function summarize(results: CourseOutcome[]): SyncSummary {
  return {
    courses: results.length,
    courses_created: results.filter((r) => r.created).length,
    added: results.reduce((n, r) => n + r.added, 0),
    removed: results.reduce((n, r) => n + r.removed, 0),
    errors: results.reduce((n, r) => n + r.errors.length, 0),
    results,
  };
}

/**
 * Sync one batch of whole courses for [term]. [actorId] is the school admin who uploaded, or null for the API job
 * (then the school's audit trail shows the system). [anyTeacher]: a platform admin's run (`vouchesFor`). Records the run.
 */
export async function syncRoster(
  env: Env,
  input: { schoolId: string; term: string; rows: SyncRow[]; source: 'upload' | 'api'; actorId: string | null; anyTeacher: boolean },
  meta: RequestMeta,
): Promise<SyncSummary> {
  const byCourse = groupChecked(input.rows);
  const vouches = await vouchesFor(env, input.schoolId, input.anyTeacher);
  // Every row the run audits is the school's.
  const inSchool = { ...meta, schoolId: input.schoolId };
  const results: CourseOutcome[] = [];
  for (const [code, rows] of byCourse) {
    try {
      results.push(await syncCourse(env, input.actorId, input.schoolId, input.term, code, rows, inSchool, vouches));
    } catch (e) {
      results.push({
        course_code: code,
        course_id: null,
        created: false,
        added: 0,
        removed: 0,
        errors: [{ email: '', error: errorKey(e) }],
      });
    }
  }
  const summary = summarize(results);
  const db = createDb(env.UNICOU_DB);
  const id = uuidv7();
  await runBatch(db, [
    db.insert(schoolRosterSyncs).values({
      id,
      schoolId: input.schoolId,
      source: input.source,
      term: input.term,
      status: 'done',
      summaryJson: JSON.stringify({ ...summary, results: summary.results.filter((r) => r.errors.length > 0).slice(0, 50) }),
      createdBy: input.actorId,
      createdAt: now(),
    }),
    auditInsert(db, {
      actorId: input.actorId,
      action: 'school.roster_sync',
      targetType: 'school',
      targetId: input.schoolId,
      details: { source: input.source, term: input.term, courses: summary.courses, added: summary.added, removed: summary.removed },
      ...meta,
    }),
  ]);
  return summary;
}

interface AccountState {
  role: string;
  banned: boolean;
}

/**
 * Read-only preview of one batch (dry_run): returns the same summary shape syncRoster would produce, writing nothing.
 * Shares droppedStudentIds with syncStudents so the removal rule cannot drift.
 */
export async function previewRosterSync(
  env: Env,
  input: { schoolId: string; term: string; rows: SyncRow[]; anyTeacher: boolean },
): Promise<SyncSummary> {
  const byCourse = groupChecked(input.rows);
  const allEmails = [...new Set([...byCourse.values()].flatMap((rs) => rs.map((r) => r.email)))];
  const db = createDb(env.UNICOU_DB);
  const existingUsers =
    allEmails.length === 0
      ? []
      : await db
          .select({ email: users.email, role: users.role, is_banned: users.isBanned })
          .from(users)
          .where(and(isNull(users.deletedAt), inList(users.email, allEmails)));
  const accountState = new Map<string, AccountState>(existingUsers.map((u) => [u.email, { role: u.role, banned: u.is_banned }]));

  const vouches = await vouchesFor(env, input.schoolId, input.anyTeacher);
  const results: CourseOutcome[] = [];
  for (const [code, rows] of byCourse) {
    results.push(await previewCourse(env, input.schoolId, input.term, code, rows, accountState, vouches));
  }
  return summarize(results);
}

async function previewCourse(
  env: Env,
  schoolId: string,
  term: string,
  code: string,
  rows: SyncRow[],
  accountState: Map<string, AccountState>,
  vouches: Vouches,
): Promise<CourseOutcome> {
  const out: CourseOutcome = { course_code: code, course_id: null, created: false, added: 0, removed: 0, errors: [] };
  const fail = (email: string, error: string) => out.errors.push({ email, error });
  const teachers = rows.filter((r) => r.role === 'teacher');
  const tas = rows.filter((r) => r.role === 'ta');
  const refused = (r: SyncRow) => refusesTeacher(accountState.get(r.email)?.role, vouches(r.email));
  const students = rows.filter((r) => r.role === 'student');
  const key = `${term}|${code}`;

  const cid = (await findManagedCourse(env, schoolId, key))?.id ?? null;
  const memberRoles = new Map<string, { course_role: string; status: string }>();
  let activeStaffCount = 0;
  let before: ExistingStudent[] = [];
  const takenNos = new Set<string>();
  const auditors = new Set<string>();
  let frozen = false;

  if (cid === null) {
    for (let r = teachers[0]; r !== undefined && refused(r); r = teachers[0]) {
      fail(r.email, NOT_OURS);
      teachers.shift();
    }
    const first = teachers[0];
    if (first === undefined) {
      fail('', 'schools.validation.rosterNoTeacher');
      return out;
    }
    out.created = true;
    simulateStaffAccount(accountState, first.email, 'teacher');
    memberRoles.set(first.email, { course_role: 'owner', status: 'active' });
    activeStaffCount = 1;
  } else {
    out.course_id = cid;
    const db = createDb(env.UNICOU_DB);
    const [members, [freeze]] = await runBatch(db, [
      db
        .select({
          user_id: courseMembers.userId,
          email: users.email,
          course_role: courseMembers.courseRole,
          status: courseMembers.status,
          joined_via: courseMembers.joinedVia,
          auditing: courseMembers.auditing,
          student_no: courseMembers.studentNo,
          student_no_state: courseMembers.studentNoState,
        })
        .from(courseMembers)
        .innerJoin(users, eq(users.id, courseMembers.userId))
        .where(eq(courseMembers.courseId, cid)),
      openFreezeStmt(db, cid),
    ]);
    frozen = freeze !== undefined;
    for (const m of members) {
      memberRoles.set(m.email, { course_role: m.course_role, status: m.status });
      if (m.status !== 'active') continue;
      if (m.course_role === 'owner' || m.course_role === 'ta') activeStaffCount++;
      if (m.auditing) auditors.add(m.email);
      if (m.student_no !== null && m.student_no_state !== 'claimed' && m.student_no_state !== 'conflict')
        takenNos.add(numberKey(m.student_no));
    }
    before = members
      .filter((m) => m.status === 'active' && m.course_role === 'student')
      .map((m) => ({ user_id: m.user_id, email: m.email, joined_via: m.joined_via, auditing: m.auditing }));
  }

  for (const r of [...teachers, ...tas]) {
    const role = r.role === 'teacher' ? 'teacher' : 'ta';
    if (role === 'teacher' && refused(r)) {
      fail(r.email, NOT_OURS);
      continue;
    }
    const acct = simulateStaffAccount(accountState, r.email, role);
    const m = memberRoles.get(r.email);
    if (role === 'teacher') {
      if (acct.banned) {
        fail(r.email, 'teachers.errNoAccount');
        continue;
      }
      if (acct.role !== 'teacher') {
        fail(r.email, 'teachers.errNotTeacher');
        continue;
      }
      if (m?.status === 'active' && m.course_role === 'owner') continue;
      if (m?.course_role === 'student') {
        fail(r.email, 'tas.errNotEligible');
        continue;
      }
      const promoting = m?.status === 'active' && m.course_role === 'ta';
      if (!promoting && activeStaffCount >= POLICY.COURSE_STAFF_MAX) {
        fail(r.email, 'courses.errStaffLimit');
        continue;
      }
      if (!promoting) activeStaffCount++;
      memberRoles.set(r.email, { course_role: 'owner', status: 'active' });
    } else {
      if (acct.role !== 'ta' && acct.role !== 'teacher') {
        fail(r.email, 'tas.errNotEligible');
        continue;
      }
      if (m?.status === 'active') {
        if (m.course_role === 'owner') continue;
        if (m.course_role !== 'ta') fail(r.email, 'tas.errNotEligible');
        continue;
      }
      if (m !== undefined && m.course_role !== 'ta') {
        fail(r.email, 'tas.errNotEligible');
        continue;
      }
      if (activeStaffCount >= POLICY.COURSE_STAFF_MAX) {
        fail(r.email, 'courses.errStaffLimit');
        continue;
      }
      activeStaffCount++;
      memberRoles.set(r.email, { course_role: 'ta', status: 'active' });
    }
  }

  const emails = new Set(students.map((s) => s.email));
  const dropped = droppedStudentIds(before, emails);
  let addedCount = 0;
  let incomingCount = 0;
  const newStudentEmails: string[] = [];

  if (students.length > 0) {
    if (students.length > POLICY.ROSTER_MAX) {
      fail('', 'common.errValidation');
    } else {
      const seenEmails = new Set<string>();
      // Each row by itself first; then the numbers of those who would join, as in previewAccounts (roster.ts).
      const listed = students.map((s) => {
        const student_no = s.student_no?.trim() || null;
        const own = (error: string | null, adds = false) => ({ email: s.email, student_no, error, adds });
        if (s.name !== undefined && s.name.length > 50) return own('roster.validation.nameTooLong');
        if (student_no !== null && student_no.length > 20) return own('roster.validation.studentNoInvalid');
        if (seenEmails.has(s.email)) return own('roster.validation.duplicateEmail');
        seenEmails.add(s.email);
        const m = memberRoles.get(s.email);
        if (m?.status === 'active') {
          if (m.course_role !== 'student') return own('roster.validation.isStaff');
          if (auditors.has(s.email)) incomingCount++;
          return own(null);
        }
        if ((accountState.get(s.email)?.role ?? 'student') !== 'student') return own('roster.validation.notStudentAccount');
        return own(null, true);
      });
      const heldTwice = numbersHeldTwice(listed);
      for (const [i, r] of listed.entries()) {
        const taken = r.adds && (heldTwice[i] || (r.student_no !== null && takenNos.has(numberKey(r.student_no))));
        const error = taken ? 'roster.validation.duplicateStudentNo' : r.error;
        if (error !== null) fail(r.email, error);
        else if (r.adds) {
          incomingCount++;
          addedCount++;
          if (!accountState.has(r.email)) newStudentEmails.push(r.email);
        }
      }
      if (!frozen && incomingCount > 0) {
        if (before.length + addedCount > POLICY.ROSTER_MAX) {
          fail('', 'courses.errRosterFull');
        } else {
          out.added = addedCount;
          for (const email of newStudentEmails) accountState.set(email, { role: 'student', banned: false });
        }
      }
    }
  }

  if (!frozen) out.removed = dropped.length;
  else if (incomingCount + dropped.length > 0) fail('', 'roster.errFrozen');

  return out;
}

function simulateStaffAccount(accountState: Map<string, AccountState>, email: string, role: 'teacher' | 'ta'): AccountState {
  const existing = accountState.get(email);
  if (existing === undefined) {
    const created: AccountState = { role, banned: false };
    accountState.set(email, created);
    return created;
  }
  if (role === 'teacher' && (existing.role === 'student' || existing.role === 'ta')) {
    const promoted: AccountState = { ...existing, role: 'teacher' };
    accountState.set(email, promoted);
    return promoted;
  }
  return existing;
}

function groupByCourse(rows: readonly SyncRow[]): Map<string, SyncRow[]> {
  const byCourse = new Map<string, SyncRow[]>();
  for (const r of rows) {
    const list = byCourse.get(r.course_code);
    if (list === undefined) byCourse.set(r.course_code, [r]);
    else list.push(r);
  }
  return byCourse;
}

/** Split rows into batches of whole courses within SYNC_MAX_COURSES / SYNC_MAX_ROWS (a course never spans two). */
export function chunkByCourse(rows: readonly SyncRow[]): SyncRow[][] {
  const byCourse = groupByCourse(rows);
  const out: SyncRow[][] = [];
  let cur: SyncRow[] = [];
  let courses = 0;
  for (const course of byCourse.values()) {
    if (cur.length > 0 && (courses >= SYNC_MAX_COURSES || cur.length + course.length > SYNC_MAX_ROWS)) {
      out.push(cur);
      cur = [];
      courses = 0;
    }
    cur.push(...course);
    courses++;
  }
  if (cur.length > 0) out.push(cur);
  return out;
}

export async function listRosterSyncs(env: Env, schoolId: string) {
  const rows = await createDb(env.UNICOU_DB)
    .select()
    .from(schoolRosterSyncs)
    .where(eq(schoolRosterSyncs.schoolId, schoolId))
    .orderBy(sql`${schoolRosterSyncs.createdAt} DESC`)
    .limit(30);
  return rows.map((r) => ({
    id: r.id,
    source: r.source,
    term: r.term,
    status: r.status,
    summary: JSON.parse(r.summaryJson) as unknown,
    created_by: r.createdBy,
    created_at: r.createdAt,
  }));
}
