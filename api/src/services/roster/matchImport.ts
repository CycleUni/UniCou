/**
 * Roster import by student number (SDD §22.88): the file has no e-mail, so nobody is invited and no account is made.
 * Students join by code with an account of their own and type their number in; the file tells staff which of those
 * claims the school's list backs up. Who has not joined yet is only kept when staff save the list (savedRoster.ts).
 *
 * A number and a display name are both things a student can type, so nothing is confirmed without staff seeing it: the
 * commit names the members to confirm, and each must still be exactly what the preview showed.
 */
import { and, eq, sql } from 'drizzle-orm';
import { courseMembers, createDb, type Database, rosterImports, runBatch, type Statement, users, writtenRows } from '../../db';
import type { Env } from '../../env';
import { bumpVersions } from '../../lib/cache';
import { AppError } from '../../lib/errors';
import { uuidv7 } from '../../lib/ids';
import { runAlone } from '../../lib/jobLock';
import { POLICY } from '../../lib/policy';
import { jsonCol, jsonRows } from '../../lib/sql';
import { numberKey } from '../../lib/studentNo';
import { now } from '../../lib/time';
import { auditInsert, type RequestMeta } from '../admin/audit';
import { capacityGuard, isCapacityExceeded, lockCourse } from './capacity';
import { groupNamesStmt, importGroupQueries, importGroups } from './groups';
import type { ParsedImport, RawRow } from './importParse';
import { bumpStatsRev } from './members';
import { studentNoKeySql } from './studentNo';
import { courseNs, userCoursesNs } from '../courses/courses';
import { notifyRosterChanged } from '../live/liveClient';

export type MatchStatus =
  /** The number is already confirmed. */
  | 'matched'
  /** Typed in by the student, and the name agrees with the file. */
  | 'confirm'
  /** Typed in by the student, under another name: staff decide. */
  | 'name_differs'
  /**
   * More than one member may be this student: in conflict (SDD §22.69), one number in two letter cases, or someone who
   * typed the number (or has the name) but joined second and got no number. Never confirmed here: whoever came first
   * may be the wrong one.
   */
  | 'conflict'
  | 'not_joined'
  | 'error';

export interface MatchRow {
  line: number;
  name: string;
  student_no: string | null;
  group: string | null;
  status: MatchStatus;
  name_unclear?: true;
  /** The file had no name for this student, so staff must check who holds the number before confirming. */
  no_name?: true;
  /** The member who holds the number. */
  user_id?: string;
  display_name?: string;
  email?: string;
  error?: string;
}

/** Set in roster_imports.summary_json; the two kinds of preview have different commits. */
export const MATCH_MODE = 'match';

const nameKey = (s: string) => s.normalize('NFKC').replace(/\s+/g, '').toLowerCase();
const joined = (r: MatchRow) => r.user_id !== undefined;

export const activeStudentsStmt = (db: Database, cid: string) =>
  db
    .select({
      user_id: courseMembers.userId,
      email: users.email,
      display_name: users.displayName,
      student_no: courseMembers.studentNo,
      /** What a member without a number typed when joining: kept on the profile because someone already held it. */
      typed_no: users.defaultStudentNo,
      state: courseMembers.studentNoState,
      auditing: courseMembers.auditing,
    })
    .from(courseMembers)
    .innerJoin(users, eq(users.id, courseMembers.userId))
    .where(and(eq(courseMembers.courseId, cid), eq(courseMembers.status, 'active'), eq(courseMembers.courseRole, 'student')));

type Student = Awaited<ReturnType<typeof activeStudentsStmt>>[number];

function matchRow(p: RawRow, holders: ReadonlyMap<string, Student[]>, unnumbered: readonly Student[], seen: Set<string>): MatchRow {
  const row = {
    line: p.line,
    name: p.name,
    student_no: p.student_no,
    group: p.group,
    ...(p.name_unclear ? { name_unclear: p.name_unclear } : {}),
  };
  const fail = (error: string): MatchRow => ({ ...row, status: 'error', error });
  if (p.student_no === null || p.student_no.length > 20) return fail('roster.validation.studentNoInvalid');
  if (p.name.length > 50) return fail('roster.validation.nameTooLong');
  if (p.group !== null && p.group.length > 30) return fail('roster.validation.groupNameTooLong');
  const key = numberKey(p.student_no);
  if (seen.has(key)) return fail('roster.validation.duplicateStudentNo');
  seen.add(key);
  const [member, ...others] = holders.get(key) ?? [];
  if (member === undefined) return { ...row, status: 'not_joined' };
  const who = { user_id: member.user_id, display_name: member.display_name, email: member.email };
  if (member.state === 'confirmed' && others.length === 0) return { ...row, ...who, status: 'matched' };
  const hasName = nameKey(p.name) !== '';
  const rival = unnumbered.some((s) => numberKey(s.typed_no ?? '') === key || (hasName && nameKey(s.display_name) === nameKey(p.name)));
  if (others.length > 0 || rival || member.state !== 'claimed') return { ...row, status: 'conflict' };
  // Not `confirm`: without a name there is nothing to check the number against, so staff pick these rows themselves.
  if (!hasName) return { ...row, ...who, status: 'name_differs', no_name: true };
  const same = nameKey(p.name) === nameKey(member.display_name);
  return { ...row, ...who, status: same ? 'confirm' : 'name_differs' };
}

/** Compares rows of student numbers with the course's students; `seen` holds the numbers in the rows. */
export function compareRows(rows: readonly RawRow[], students: readonly Student[]): { rows: MatchRow[]; seen: ReadonlySet<string> } {
  const holders = new Map<string, Student[]>();
  for (const s of students)
    if (s.student_no !== null) holders.set(numberKey(s.student_no), [...(holders.get(numberKey(s.student_no)) ?? []), s]);
  const seen = new Set<string>();
  const unnumbered = students.filter((s) => s.student_no === null);
  return { rows: rows.map((p) => matchRow(p, holders, unnumbered, seen)), seen };
}

export async function previewMatch(env: Env, cid: string, actorId: string, parsed: ParsedImport, field: string) {
  const db = createDb(env.UNICOU_DB);
  const [students, groupNames] = await runBatch(db, [activeStudentsStmt(db, cid), groupNamesStmt(db, cid)]);
  const { rows, seen } = compareRows(parsed.rows, students);
  const count = (status: MatchStatus) => rows.filter((r) => r.status === status).length;
  const noName = rows.filter((r) => r.no_name === true).length;
  const summary = {
    mode: MATCH_MODE,
    total: rows.length,
    matched: count('matched'),
    confirm: count('confirm'),
    name_differs: count('name_differs') - noName,
    no_name: noName,
    conflicts: count('conflict'),
    not_joined: count('not_joined'),
    errors: count('error'),
  };
  // Only members can be put in a group; the rest of the class gets theirs when the file is imported again.
  const groups = importGroups(groupNames, rows.filter(joined));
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
    // Members only: people who have not joined are not kept with the preview.
    rowsJson: JSON.stringify(rows.filter(joined)),
    summaryJson: JSON.stringify(summary),
    status: 'preview',
    expiresAt: t + POLICY.ROSTER_IMPORT_PREVIEW_TTL,
    createdAt: t,
  });
  return {
    import_id: id,
    expires_at: t + POLICY.ROSTER_IMPORT_PREVIEW_TTL,
    mode: MATCH_MODE,
    source: parsed.kind,
    summary,
    groups,
    rows,
    /** Counted students whose number is not in the file, or who have none. */
    missing: students
      .filter((s) => !s.auditing && (s.student_no === null || !seen.has(numberKey(s.student_no))))
      .map((s) => ({ user_id: s.user_id, display_name: s.display_name, email: s.email, student_no: s.student_no })),
  };
}

/** Confirms the numbers of `userIds` (members the preview showed as `confirm` or `name_differs`) and applies the file's groups. */
export async function commitMatch(env: Env, importId: string, actorId: string, userIds: readonly string[], meta: RequestMeta) {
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
  if ((JSON.parse(imp.summary_json) as { mode?: string }).mode !== MATCH_MODE) throw new AppError('roster.errImportNotPending');
  const rows = JSON.parse(imp.rows_json) as MatchRow[];
  const open = new Map(rows.filter((r) => r.status === 'confirm' || r.status === 'name_differs').map((r) => [r.user_id, r]));
  const chosen = userIds.flatMap((id) => open.get(id) ?? []);
  if (chosen.length !== userIds.length)
    throw new AppError('common.errValidation', { extra: { fields: { user_ids: 'roster.validation.notMember' } } });

  const res = await runAlone(env, `roster-import:${cid}`, async (lease) => {
    const t = now();
    if (imp.status !== 'preview' || imp.expires_at <= t) throw new AppError('roster.errImportNotPending');
    // The commit writes only where the member is still who the preview showed; the addresses are for the group queries.
    const [active, groupNames] = await runBatch(db, [activeStudentsStmt(db, cid), groupNamesStmt(db, cid)]);
    const students = new Map(active.map((s) => [s.user_id, s]));
    const still = (r: MatchRow, state: string) => {
      const s = students.get(r.user_id ?? '');
      return (
        s?.state === state &&
        s.student_no !== null &&
        numberKey(s.student_no) === numberKey(r.student_no ?? '') &&
        s.display_name === r.display_name
      );
    };
    const confirming = chosen.filter((r) => still(r, 'claimed'));
    const payload = JSON.stringify(confirming.map((r) => ({ id: r.user_id, name: r.display_name, student_no: r.student_no })));
    const placed = [...confirming, ...rows.filter((r) => r.status === 'matched' && still(r, 'confirmed'))].filter((r) => r.group !== null);
    const assign = placed.map((r) => ({ email: students.get(r.user_id ?? '')?.email, group: r.group }));
    const newGroups = importGroups(groupNames, placed).filter((g) => !g.exists);
    if (newGroups.length + groupNames.length > POLICY.GROUPS_MAX) throw new AppError('group.errTooMany');
    const committed = sql`(SELECT ${rosterImports.status} FROM ${rosterImports} WHERE ${rosterImports.id} = ${importId}) = 'committed'`;
    const queries: [Statement, ...Statement[]] = [
      lockCourse(cid),
      capacityGuard(cid, 'groups', newGroups.length),
      // Only one commit can flip preview → committed; the rest of the batch is a no-op otherwise.
      db
        .update(rosterImports)
        .set({ status: 'committed' })
        .where(and(eq(rosterImports.id, importId), eq(rosterImports.status, 'preview'), sql`${rosterImports.expiresAt} > ${t}`)),
      db
        .update(courseMembers)
        // In the file's spelling: it may differ from what the student typed in letter case.
        .set({
          studentNoState: 'confirmed',
          studentNoFromRoster: true,
          studentNoTaken: null,
          studentNo: sql`(SELECT ${jsonCol('j', 'student_no')} FROM ${jsonRows(payload, 'j', ['id:text', 'name:text', 'student_no:text'])}
                           WHERE ${jsonCol('j', 'id')} = ${courseMembers.userId})`,
        })
        .where(
          and(
            eq(courseMembers.courseId, cid),
            eq(courseMembers.status, 'active'),
            eq(courseMembers.studentNoState, 'claimed'),
            committed,
            sql`EXISTS (SELECT 1 FROM ${jsonRows(payload, 'j', ['id:text', 'name:text', 'student_no:text'])} JOIN ${users} u ON u.id = ${jsonCol('j', 'id')}
                         WHERE u.id = ${courseMembers.userId} AND u.display_name = ${jsonCol('j', 'name')}
                           AND ${studentNoKeySql(jsonCol('j', 'student_no'))} = ${studentNoKeySql(courseMembers.studentNo)})`,
            // Nobody else in the course has typed this number, in any letter case, since the preview either.
            sql`NOT EXISTS (SELECT 1 FROM course_members x JOIN users xu ON xu.id = x.user_id
                             WHERE x.course_id = ${cid} AND x.status = 'active' AND x.course_role = 'student' AND x.user_id <> ${courseMembers.userId}
                               AND ${studentNoKeySql(sql`COALESCE(x.student_no, xu.default_student_no)`)} = ${studentNoKeySql(courseMembers.studentNo)})`,
          ),
        ),
      ...(assign.length > 0
        ? importGroupQueries(db, cid, importId, [...new Set(assign.map((a) => a.group))], JSON.stringify(assign), t)
        : []),
      bumpStatsRev(db, cid),
      // Counts only: never the numbers.
      auditInsert(db, {
        actorId,
        courseId: cid,
        action: 'roster.student_no_match',
        targetType: 'roster_import',
        targetId: importId,
        details: { confirmed: confirming.length, grouped: assign.length },
        ...meta,
      }),
    ];
    if (lease.lost) throw new AppError('roster.errImportInProgress');
    let results: Awaited<ReturnType<typeof runBatch>>;
    try {
      results = await runBatch(db, queries);
    } catch (e) {
      if (isCapacityExceeded(e, 'groups')) throw new AppError('group.errTooMany');
      throw e;
    }
    if (writtenRows(results[2]) === 0) throw new AppError('roster.errImportNotPending');
    return {
      confirmed: writtenRows(results[3]),
      grouped: assign.length > 0 ? writtenRows(results[results.length - 3]) : 0,
      users: confirming.flatMap((r) => r.user_id ?? []),
    };
  });
  if (!res.ran) throw new AppError('roster.errImportInProgress');
  // The members hear it too: their own page says whether the number is confirmed.
  await Promise.all([
    bumpVersions(env, [courseNs(cid), ...res.result.users.map(userCoursesNs)]),
    notifyRosterChanged(env, cid, { groups: true, users: res.result.users }),
  ]);
  return { confirmed: res.result.confirmed, grouped: res.result.grouped, changed: chosen.length - res.result.confirmed };
}
