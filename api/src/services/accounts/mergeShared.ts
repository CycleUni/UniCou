/**
 * Merging two accounts that are in the same course (SDD §22.40). Attendance and grades are put together: a record only
 * one account has is kept; where both have the same one, the school-e-mail account's stays and the other is deleted.
 *
 * Which account is "the school one" is decided per shared course and does not depend on which account survives:
 *   1. its address is in the e-mail domains of the course's school (school_sso), else is an academic one (.edu, .ac.xx);
 *   2. the school or the staff put it on the roster (import / manual / invite), rather than a join code;
 *   3. it joined the course first;
 *   4. its user id sorts first.
 *
 * Everything is read first, then written as part of mergeData's single D1 batch: `resolve` (delete the losing rows) runs
 * before the rows are re-keyed, `recount` after. A row that appears between the read and the batch breaks a unique index,
 * which rolls the whole batch back, so nothing is half-merged.
 */
import { sql, type SQL } from 'drizzle-orm';
import { createDb, rowsOf } from '../../db';
import type { Env } from '../../env';
import { AppError } from '../../lib/errors';
import { jsonCol, jsonRows, jsonValue } from '../../lib/sql';
import { numberKey } from '../../lib/studentNo';

export type SchoolBasis = 'school_domain' | 'academic_email' | 'roster' | 'joined_first' | 'user_id';

/** One record both accounts had: which table, where, and whose was dropped. Ids only, never contents. */
export interface Override {
  table: string;
  course_id: string;
  /** The sheet, activity, assignment, … (absent for an anonymous activity, D-05). */
  ref?: string;
  run_no?: number;
  dropped: string;
}

export interface SharedMerge {
  courses: { course_id: string; school_account: string; basis: SchoolBasis }[];
  overridden: Override[];
  /** The papers `resolve` deletes with their answers, and the activities `recount` updates: mergeData locks them first. */
  papers: string[];
  activities: string[];
  resolve: SQL[];
  recount: SQL[];
}

interface MemberRow {
  course_id: string;
  user_id: string;
  course_role: 'owner' | 'ta' | 'student';
  seat_no: number | null;
  student_no: string | null;
  student_no_state: string | null;
  student_no_from_roster: number | null;
  student_no_taken: string | null;
  joined_via: string;
  status: 'active' | 'removed';
  created_at: number;
  removed_at: number | null;
  auditing: number;
  email: string;
}

const ROLE_RANK = { student: 0, ta: 1, owner: 2 } as const;
const ACADEMIC = /\.edu(\.[a-z]{2})?$|\.ac\.[a-z]{2}$/;
const ROSTER_BUILT = new Set(['import', 'manual', 'invite']);
const IN_COURSES = 'IN (SELECT jsonb_array_elements_text(?::jsonb))';

function emailLevel(email: string, schoolDomains: ReadonlySet<string>): 0 | 1 | 2 {
  const domain = email.slice(email.lastIndexOf('@') + 1).toLowerCase();
  if (schoolDomains.has(domain)) return 2;
  return ACADEMIC.test(domain) ? 1 : 0;
}

/** Pure: which of the two memberships of one course is the school account's, and why. */
export function schoolAccount(a: MemberRow, b: MemberRow, schoolDomains: ReadonlySet<string>): { row: MemberRow; basis: SchoolBasis } {
  const level = [emailLevel(a.email, schoolDomains), emailLevel(b.email, schoolDomains)] as const;
  if (level[0] !== level[1]) {
    const row = level[0] > level[1] ? a : b;
    return { row, basis: Math.max(...level) === 2 ? 'school_domain' : 'academic_email' };
  }
  const roster = [ROSTER_BUILT.has(a.joined_via), ROSTER_BUILT.has(b.joined_via)] as const;
  if (roster[0] !== roster[1]) return { row: roster[0] ? a : b, basis: 'roster' };
  if (a.created_at !== b.created_at) return { row: a.created_at < b.created_at ? a : b, basis: 'joined_first' };
  return { row: a.user_id < b.user_id ? a : b, basis: 'user_id' };
}

/**
 * What merging [other] into [me] has to settle first. Throws auth.errMergeRoleConflict when one account is staff and the
 * other a student of the same course (a removed membership counts): merging never turns a student's rows into staff's.
 */
export async function planSharedMerge(env: Env, me: string, other: string): Promise<SharedMerge> {
  const db = createDb(env.UNICOU_DB);
  // Queries written with `?` placeholders: bound in order, so the text stays one prepared statement per shape.
  const all = async <T>(query: string, ...params: unknown[]): Promise<T[]> => {
    const parts = query.split('?');
    const q = sql.join(
      parts.flatMap((part, i) => (i < params.length ? [sql.raw(part), sql`${params[i]}`] : [sql.raw(part)])),
      sql``,
    );
    return rowsOf<T>(db, q);
  };

  const members = await all<MemberRow>(
    `SELECT m.course_id, m.user_id, m.course_role, m.seat_no, m.student_no, m.student_no_state, m.student_no_from_roster, m.student_no_taken, m.joined_via, m.status, m.created_at, m.removed_at, m.auditing,
            u.email
       FROM course_members m JOIN users u ON u.id = m.user_id
      WHERE m.user_id IN (?, ?)`,
    me,
    other,
  );
  const theirs = new Map(members.filter((m) => m.user_id === other).map((m) => [m.course_id, m]));
  const pairs = members.flatMap((m) => {
    const t = theirs.get(m.course_id);
    return m.user_id === me && t !== undefined ? [{ mine: m, theirs: t }] : [];
  });
  const plan: SharedMerge = { courses: [], overridden: [], papers: [], activities: [], resolve: [], recount: [] };
  if (pairs.length === 0) return plan;
  if (pairs.some((p) => (p.mine.course_role === 'student') !== (p.theirs.course_role === 'student'))) {
    throw new AppError('auth.errMergeRoleConflict');
  }
  const shared = JSON.stringify(pairs.map((p) => p.mine.course_id));

  const domainRows = await all<{ course_id: string; domains: string }>(
    `SELECT c.id AS course_id, s.email_domains_json AS domains
       FROM courses c JOIN users o ON o.id = c.owner_id
       JOIN school_sso s ON s.school_id = COALESCE(c.school_id, o.school_id)
      WHERE c.id ${IN_COURSES}`,
    shared,
  );
  const domains = new Map(domainRows.map((r) => [r.course_id, new Set(JSON.parse(r.domains) as string[])]));
  // Active third members' seat and student numbers: the merged row must not take one (unique among active members).
  const taken = await all<{ course_id: string; seat_no: number | null; student_no: string | null }>(
    `SELECT course_id, seat_no, student_no FROM course_members
      WHERE course_id ${IN_COURSES} AND status = 'active' AND user_id NOT IN (?, ?)
        AND (seat_no IS NOT NULL OR student_no IS NOT NULL)`,
    shared,
    me,
    other,
  );

  /** course id → the user id whose record is dropped when both are real. */
  const loserOf = new Map<string, string>();
  for (const { mine, theirs: t } of pairs) {
    const cid = mine.course_id;
    const { row: kept, basis } = schoolAccount(mine, t, domains.get(cid) ?? new Set());
    const lost = kept === mine ? t : mine;
    loserOf.set(cid, lost.user_id);
    plan.courses.push({ course_id: cid, school_account: kept.user_id, basis });
    plan.resolve.push(...mergedMembership(kept, lost, taken));
  }
  const loser = (courseId: string) => loserOf.get(courseId) ?? other;
  const note = (table: string, courseId: string, dropped: string, ref?: string, runNo?: number) =>
    plan.overridden.push({
      table,
      course_id: courseId,
      ...(ref === undefined ? {} : { ref }),
      ...(runNo === undefined ? {} : { run_no: runNo }),
      dropped,
    });
  const del = (statement: SQL) => plan.resolve.push(statement);
  const recountActivities = new Set<string>();

  // ── attendance ────────────────────────────────────────
  // Opening a sheet writes an `absent` placeholder (source 'system') for every active student, so both accounts have a
  // row on most sheets. A placeholder is not a record: a real one beats it whichever account it is on.
  const attendance = await all<{
    id: string;
    course_id: string;
    mine_blank: number;
    their_blank: number;
    mine_rev: number;
    their_rev: number;
  }>(
    `SELECT a.attendance_id AS id, s.course_id, (a.source = 'system' AND a.status = 'absent') AS mine_blank,
            (b.source = 'system' AND b.status = 'absent') AS their_blank, a.rev AS mine_rev, b.rev AS their_rev
       FROM attendance_records a
       JOIN attendance_records b ON b.attendance_id = a.attendance_id AND b.user_id = ?
       JOIN attendance_sessions s ON s.id = a.attendance_id
      WHERE a.user_id = ?`,
    other,
    me,
  );
  const droppedAttendance = attendance.map((r) => {
    const dropped = r.mine_blank !== r.their_blank ? (r.mine_blank ? me : other) : loser(r.course_id);
    if (!(dropped === me ? r.mine_blank : r.their_blank)) note('attendance_records', r.course_id, dropped, r.id);
    // The rev is part of the match: a row edited since the read stays, the re-key then collides and nothing is written.
    return { id: r.id, u: dropped, rev: dropped === me ? r.mine_rev : r.their_rev };
  });
  if (droppedAttendance.length > 0) {
    const json = JSON.stringify(droppedAttendance);
    del(sql`DELETE FROM attendance_records WHERE (attendance_id, user_id, rev) IN
            (SELECT ${jsonCol('j', 'id')}, ${jsonCol('j', 'u')}, ${jsonCol('j', 'rev')} FROM ${jsonRows(json, 'j', ['a', 'id', 'k', 'ref', 'rev', 'run', 'u'])})`);
    plan.recount.push(
      sql`UPDATE attendance_sessions SET record_count =
          (SELECT COUNT(*) FROM attendance_records r WHERE r.attendance_id = attendance_sessions.id AND r.rev >= 1)
        WHERE status = 'closed' AND id IN (SELECT ${jsonCol('j', 'id')} FROM ${jsonRows(json, 'j', ['a', 'id', 'k', 'ref', 'rev', 'run', 'u'])})`,
    );
  }

  // ── answers and exam papers ───────────────────────────
  // The unit is the whole paper of one run (drawn items and the total belong together), never single answers. A paper
  // with no answer and no manual score is blank, and loses to one that has something.
  const blank = (x: string) => `(${x}.manual_score IS NULL AND NOT EXISTS (SELECT 1 FROM responses r WHERE r.submission_id = ${x}.id))`;
  const papers = await all<{
    activity_id: string;
    run_no: number;
    course_id: string;
    anonymous: number;
    mine_id: string;
    their_id: string;
    mine_blank: number;
    their_blank: number;
  }>(
    `SELECT a.activity_id, a.run_no, act.course_id, act.anonymous, a.id AS mine_id, b.id AS their_id,
            ${blank('a')} AS mine_blank, ${blank('b')} AS their_blank
       FROM submissions a
       JOIN submissions b ON b.activity_id = a.activity_id AND b.run_no = a.run_no AND b.respondent_key = 'u:' || ?
       JOIN activities act ON act.id = a.activity_id
      WHERE a.user_id = ? AND a.respondent_key = 'u:' || a.user_id`,
    other,
    me,
  );
  const droppedPapers = papers.map((p) => {
    const dropped = p.mine_blank !== p.their_blank ? (p.mine_blank ? me : other) : loser(p.course_id);
    if (!(dropped === me ? p.mine_blank : p.their_blank)) {
      note('submissions', p.course_id, dropped, p.anonymous ? undefined : p.activity_id, p.anonymous ? undefined : p.run_no);
    }
    recountActivities.add(p.activity_id);
    return { id: dropped === me ? p.mine_id : p.their_id, a: p.activity_id, run: p.run_no, u: dropped };
  });
  if (droppedPapers.length > 0) {
    plan.papers.push(...droppedPapers.map((p) => p.id));
    const json = JSON.stringify(droppedPapers);
    const ids = sql`SELECT ${jsonCol('j', 'id')} FROM ${jsonRows(json, 'j', ['a', 'id', 'k', 'ref', 'rev', 'run', 'u'])}`;
    del(sql`DELETE FROM responses WHERE submission_id IN (${ids})`);
    // The correction history of a dropped paper goes with it (§22.58).
    del(sql`DELETE FROM score_correction_changes WHERE submission_id IN (${ids})`);
    del(sql`DELETE FROM exam_item_assignments WHERE (activity_id, run_no, user_id) IN
            (SELECT ${jsonCol('j', 'a')}, ${jsonCol('j', 'run')}, ${jsonCol('j', 'u')} FROM ${jsonRows(json, 'j', ['a', 'id', 'k', 'ref', 'rev', 'run', 'u'])})`);
    del(sql`DELETE FROM submissions WHERE id IN (${ids})`);
  }

  // ── one row per student and key: the school account's stays ──
  // `a` is this account's row, `b` the other's; `key` is what the losing row is deleted by.
  const twins = async (table: string, query: string, key: string, deleteBy: SQL) => {
    const rows = await all<{ course_id: string; ref: string; run_no: number | null; mine_key: string; their_key: string }>(
      query,
      other,
      me,
    );
    if (rows.length === 0) return;
    const json = JSON.stringify(
      rows.map((r) => {
        const dropped = loser(r.course_id);
        note(table, r.course_id, dropped, r.ref, r.run_no ?? undefined);
        return { k: dropped === me ? r.mine_key : r.their_key, u: dropped, ref: r.ref, run: r.run_no };
      }),
    );
    del(
      sql`DELETE FROM ${sql.raw(table)} WHERE ${sql.raw(key)} IN (SELECT ${deleteBy} FROM ${jsonRows(json, 'j', ['a', 'id', 'k', 'ref', 'rev', 'run', 'u'])})`,
    );
  };
  const byKey = jsonCol('j', 'k');
  const byRefUser = sql`${jsonCol('j', 'ref')}, ${jsonCol('j', 'u')}`;
  await twins(
    'assignment_submissions',
    `SELECT h.course_id, a.assignment_id AS ref, NULL AS run_no, '' AS mine_key, '' AS their_key
       FROM assignment_submissions a
       JOIN assignment_submissions b ON b.assignment_id = a.assignment_id AND b.user_id = ?
       JOIN assignments h ON h.id = a.assignment_id
      WHERE a.user_id = ?`,
    '(assignment_id, user_id)',
    byRefUser,
  );
  // §22.61: a response goes with the submission it is about, so the same account loses both.
  await twins(
    'assignment_reveal_replies',
    `SELECT h.course_id, a.assignment_id AS ref, NULL AS run_no, '' AS mine_key, '' AS their_key
       FROM assignment_submissions a
       JOIN assignment_submissions b ON b.assignment_id = a.assignment_id AND b.user_id = ?
       JOIN assignments h ON h.id = a.assignment_id
      WHERE a.user_id = ?
        AND EXISTS (SELECT 1 FROM assignment_reveal_replies r
                     WHERE r.assignment_id = a.assignment_id AND r.user_id IN (a.user_id, b.user_id))`,
    '(assignment_id, user_id)',
    byRefUser,
  );
  await twins(
    'exam_windows',
    `SELECT act.course_id, a.activity_id AS ref, a.run_no, a.id AS mine_key, b.id AS their_key
       FROM exam_windows a
       JOIN exam_windows b ON b.activity_id = a.activity_id AND b.run_no = a.run_no AND b.user_id = ?
       JOIN activities act ON act.id = a.activity_id
      WHERE a.user_id = ?`,
    'id',
    byKey,
  );
  await twins(
    'activity_group_snapshots',
    `SELECT act.course_id, a.activity_id AS ref, a.run_no, '' AS mine_key, '' AS their_key
       FROM activity_group_snapshots b
       JOIN activity_group_snapshots a ON a.activity_id = b.activity_id AND a.run_no = b.run_no
       JOIN activities act ON act.id = a.activity_id
      WHERE b.user_id = ? AND a.user_id = ?`,
    '(activity_id, run_no, user_id)',
    sql`${jsonCol('j', 'ref')}, ${jsonCol('j', 'run')}, ${jsonCol('j', 'u')}`,
  );
  await twins(
    'group_members',
    `SELECT a.course_id, a.course_id AS ref, NULL AS run_no, '' AS mine_key, '' AS their_key
       FROM group_members a
       JOIN group_members b ON b.course_id = a.course_id AND b.user_id = ?
      WHERE a.user_id = ?`,
    '(course_id, user_id)',
    byRefUser,
  );
  await twins(
    'learning_alerts',
    `SELECT a.course_id, a.rule AS ref, NULL AS run_no, a.id AS mine_key, b.id AS their_key
       FROM learning_alerts a
       JOIN learning_alerts b ON b.course_id = a.course_id AND b.rule = a.rule AND b.user_id = ?
      WHERE a.user_id = ?`,
    'id',
    byKey,
  );
  await twins(
    'early_warning_reviews',
    `SELECT a.course_id, '' AS ref, NULL AS run_no, a.id AS mine_key, b.id AS their_key
       FROM early_warning_reviews a
       JOIN early_warning_reviews b ON b.course_id = a.course_id AND b.user_id = ?
      WHERE a.user_id = ?`,
    'id',
    byKey,
  );
  await twins(
    'exam_monitor_events',
    `SELECT act.course_id, a.activity_id AS ref, a.run_no, a.id AS mine_key, b.id AS their_key
       FROM exam_monitor_events a
       JOIN exam_monitor_events b
         ON b.activity_id = a.activity_id AND b.run_no = a.run_no AND b.client_id = a.client_id AND b.user_id = ?
       JOIN activities act ON act.id = a.activity_id
      WHERE a.user_id = ?`,
    'id',
    byKey,
  );
  await twins(
    'exam_monitor_signals',
    `SELECT act.course_id, a.activity_id AS ref, a.run_no, a.id AS mine_key, b.id AS their_key
       FROM exam_monitor_signals a
       JOIN exam_monitor_signals b
         ON b.activity_id = a.activity_id AND b.run_no = a.run_no AND b.client_id = a.client_id AND b.user_id = ?
       JOIN activities act ON act.id = a.activity_id
      WHERE a.user_id = ?`,
    'id',
    byKey,
  );
  await twins(
    'exam_monitor_beats',
    `SELECT act.course_id, a.activity_id AS ref, a.run_no, '' AS mine_key, '' AS their_key
       FROM exam_monitor_beats b
       JOIN exam_monitor_beats a ON a.activity_id = b.activity_id AND a.run_no = b.run_no
       JOIN activities act ON act.id = a.activity_id
      WHERE b.user_id = ? AND a.user_id = ?`,
    '(activity_id, run_no, user_id)',
    sql`${jsonCol('j', 'ref')}, ${jsonCol('j', 'run')}, ${jsonCol('j', 'u')}`,
  );
  await twins(
    'exam_item_activity',
    `SELECT act.course_id, a.activity_id AS ref, a.run_no, a.device_id AS mine_key, b.device_id AS their_key
       FROM exam_item_activity b
       JOIN exam_item_activity a ON a.activity_id = b.activity_id AND a.run_no = b.run_no AND a.device_id = b.device_id
       JOIN activities act ON act.id = a.activity_id
      WHERE b.user_id = ? AND a.user_id = ?`,
    '(activity_id, run_no, user_id, device_id)',
    sql`${jsonCol('j', 'ref')}, ${jsonCol('j', 'run')}, ${jsonCol('j', 'u')}, ${jsonCol('j', 'k')}`,
  );
  await twins(
    'exam_student_rules',
    `SELECT act.course_id, a.activity_id AS ref, NULL AS run_no, '' AS mine_key, '' AS their_key
       FROM exam_student_rules a
       JOIN exam_student_rules b ON b.activity_id = a.activity_id AND b.user_id = ?
       JOIN activities act ON act.id = a.activity_id
      WHERE a.user_id = ?`,
    '(activity_id, user_id)',
    byRefUser,
  );
  await twins(
    'seb_exemptions',
    `SELECT act.course_id, a.activity_id AS ref, NULL AS run_no, '' AS mine_key, '' AS their_key
       FROM seb_exemptions a
       JOIN seb_exemptions b ON b.activity_id = a.activity_id AND b.user_id = ?
       JOIN activities act ON act.id = a.activity_id
      WHERE a.user_id = ?`,
    '(activity_id, user_id)',
    byRefUser,
  );

  // ── peer reviews ──────────────────────────────────────
  // Re-keyed, a review one account gave the other becomes a self-review (dropped), and two reviews may land on the same
  // (reviewer, target, criterion): the one the school account wrote, else the one written about it, stays.
  const reviews = await all<{
    id: string;
    activity_id: string;
    run_no: number;
    course_id: string;
    anonymous: number;
    reviewer_id: string;
    target_group_id: string | null;
    target_user_id: string | null;
    criterion_id: string;
  }>(
    `SELECT p.id, p.activity_id, p.run_no, a.course_id, a.anonymous, p.reviewer_id, p.target_group_id, p.target_user_id,
            p.criterion_id
       FROM peer_reviews p JOIN activities a ON a.id = p.activity_id
      WHERE a.course_id ${IN_COURSES} AND (p.reviewer_id IN (?, ?) OR p.target_user_id IN (?, ?))`,
    shared,
    me,
    other,
    me,
    other,
  );
  const asMe = (id: string | null) => (id === other ? me : id);
  const preference = (r: (typeof reviews)[number]) => {
    const school = loser(r.course_id) === me ? other : me;
    return (r.reviewer_id === school ? 2 : 0) + (r.target_user_id === school ? 1 : 0);
  };
  const droppedReviews: string[] = [];
  const seen = new Set<string>();
  for (const r of [...reviews].sort((a, b) => preference(b) - preference(a) || a.id.localeCompare(b.id))) {
    const self = asMe(r.reviewer_id) === me && asMe(r.target_user_id) === me;
    const slot = JSON.stringify([
      r.activity_id,
      r.run_no,
      asMe(r.reviewer_id),
      r.target_group_id ?? asMe(r.target_user_id),
      r.criterion_id,
    ]);
    if (!self && !seen.has(slot)) {
      seen.add(slot);
      continue;
    }
    droppedReviews.push(r.id);
    recountActivities.add(r.activity_id);
    note('peer_reviews', r.course_id, r.reviewer_id, r.anonymous ? undefined : r.activity_id, r.anonymous ? undefined : r.run_no);
  }
  if (droppedReviews.length > 0) {
    del(sql`DELETE FROM peer_reviews WHERE id IN (SELECT ${jsonValue()} FROM ${jsonRows(JSON.stringify(droppedReviews))})`);
  }

  if (recountActivities.size > 0) {
    plan.activities.push(...recountActivities);
    const json = JSON.stringify([...recountActivities]);
    const run = (t: string) => sql.raw(`${t}.activity_id = activities.id AND ${t}.run_no = activities.run_no`);
    plan.recount.push(
      sql`UPDATE activities SET
          response_count = CASE WHEN kind = 'peer' THEN (SELECT COUNT(*) FROM peer_reviews p WHERE ${run('p')})
                                ELSE (SELECT COUNT(*) FROM responses r WHERE ${run('r')}) END,
          submission_count = CASE WHEN kind = 'peer' THEN (SELECT COUNT(DISTINCT p.reviewer_id) FROM peer_reviews p WHERE ${run('p')})
                                  ELSE (SELECT COUNT(*) FROM submissions s WHERE ${run('s')}) END
        WHERE status = 'closed' AND id IN (SELECT ${jsonValue()} FROM ${jsonRows(json)})`,
    );
  }
  return plan;
}

/**
 * Whether the roster gave the row its number (SDD §22.69). Where that was not recorded it is worked out here, as the merged row may
 * take the other's `joined_via`: a confirmed number is the roster's and a claim is typed; in conflict, `joined_via` says.
 */
function numberFromRoster(r: MemberRow): boolean {
  if (r.student_no_from_roster !== null) return r.student_no_from_roster === 1;
  if (r.student_no_state === 'confirmed') return true;
  return r.student_no_state !== 'claimed' && r.joined_via === 'import';
}

/** The two memberships become one on [kept]'s row: active if either is, the higher staff role, the earlier join date. */
function mergedMembership(
  kept: MemberRow,
  lost: MemberRow,
  taken: readonly { course_id: string; seat_no: number | null; student_no: string | null }[],
): SQL[] {
  const cid = kept.course_id;
  const same = (k: 'seat_no' | 'student_no', a: string | number | null, b: string | number | null) =>
    k === 'student_no' && typeof a === 'string' && typeof b === 'string' ? numberKey(a) === numberKey(b) : a === b;
  const higher = ROLE_RANK[lost.course_role] > ROLE_RANK[kept.course_role] ? lost : kept;
  const active = kept.status === 'active' || lost.status === 'active';
  // An active row's number is the one in use, so it comes before a removed row's.
  const ordered = [kept, lost].sort((a, b) => Number(b.status === 'active') - Number(a.status === 'active'));
  const freeRow = (k: 'seat_no' | 'student_no') =>
    ordered.find((r) => r[k] !== null && !(active && taken.some((x) => x.course_id === cid && same(k, x[k], r[k]))));
  // The student number keeps the trust state of the row it came from (SDD §22.69).
  const numbered = freeRow('student_no');
  // Formally enrolled on either account (among the rows that still count) means formally enrolled: merging never
  // takes a student's grades out of the course by turning them into an auditor (SDD §22.43).
  const auditing = [kept, lost].filter((r) => !active || r.status === 'active').every((r) => r.auditing === 1);
  const removedAt = active ? null : Math.max(kept.removed_at ?? 0, lost.removed_at ?? 0);
  // The roster gave it if it gave either account this number: a conflict between the two was between one person's own accounts.
  const fromRoster = numbered && [kept, lost].some((r) => same('student_no', r.student_no, numbered.student_no) && numberFromRoster(r));
  // A number that was taken when they joined matters only while they have none.
  const missed = numbered
    ? null
    : ([kept, lost].find((r) => r.student_no === null && r.student_no_taken !== null)?.student_no_taken ?? null);
  return [
    sql`DELETE FROM course_members WHERE course_id = ${cid} AND user_id = ${lost.user_id}`,
    sql`UPDATE course_members SET
        course_role = ${higher.course_role},
        joined_via = ${higher.joined_via},
        auditing = ${higher.course_role === 'student' && auditing ? 1 : 0},
        seat_no = ${higher.course_role === 'student' ? (freeRow('seat_no')?.seat_no ?? null) : null},
        student_no = ${numbered?.student_no ?? null},
        student_no_state = ${numbered?.student_no_state ?? null},
        student_no_from_roster = ${fromRoster === undefined ? null : fromRoster ? 1 : 0},
        student_no_taken = ${missed},
        status = ${active ? 'active' : 'removed'},
        removed_at = ${removedAt},
        created_at = ${Math.min(kept.created_at, lost.created_at)}
      WHERE course_id = ${cid} AND user_id = ${kept.user_id}`,
  ];
}

/**
 * Rows keyed by user that need no choosing (the two lists are simply put together), run after `resolve`. [courseIds]:
 * the absorbed account's courses, which bound the scans of the tables with no index on the user.
 */
export function rekeyCourseRows(me: string, other: string, courseIds: readonly string[]) {
  const courses = sql`(SELECT ${jsonValue()} FROM ${jsonRows(JSON.stringify(courseIds))})`;
  const acts = sql`(SELECT id FROM activities WHERE course_id IN ${courses})`;
  const move = (table: string, column: string, scope: SQL) =>
    sql`UPDATE ${sql.raw(table)} SET ${sql.raw(column)} = ${me} WHERE ${sql.raw(column)} = ${other} AND ${scope}`;
  const inActs = sql`activity_id IN ${acts}`;
  const inCourses = sql`course_id IN ${courses}`;
  return [
    // Read marks: read if either had read it (earliest read, latest visit).
    sql`UPDATE announcement_reads SET read_at = LEAST(read_at, COALESCE((SELECT b.read_at FROM announcement_reads b
        WHERE b.announcement_id = announcement_reads.announcement_id AND b.user_id = ${other}), read_at))
      WHERE user_id = ${me}`,
    sql`UPDATE announcement_reads SET user_id = ${me} WHERE user_id = ${other}
      AND NOT EXISTS (SELECT 1 FROM announcement_reads b WHERE b.user_id = ${me} AND b.announcement_id = announcement_reads.announcement_id)`,
    sql`DELETE FROM announcement_reads WHERE user_id = ${other}`,
    sql`UPDATE course_seen SET seen_at = GREATEST(seen_at, COALESCE((SELECT b.seen_at FROM course_seen b
        WHERE b.user_id = ${other} AND b.course_id = course_seen.course_id AND b.tab = course_seen.tab), seen_at))
      WHERE user_id = ${me}`,
    sql`UPDATE course_seen SET user_id = ${me} WHERE user_id = ${other}
      AND NOT EXISTS (SELECT 1 FROM course_seen b WHERE b.user_id = ${me} AND b.course_id = course_seen.course_id AND b.tab = course_seen.tab)`,
    sql`DELETE FROM course_seen WHERE user_id = ${other}`,
    move('activity_group_snapshots', 'user_id', inActs),
    move('learning_alerts', 'user_id', inCourses),
    move('learning_alerts', 'handled_by', inCourses),
    move('early_warning_reviews', 'user_id', inCourses),
    move('early_warning_reviews', 'decided_by', inCourses),
    move('course_messages', 'student_id', inCourses),
    move('course_messages', 'sender_id', inCourses),
    move('discussion_topics', 'author_id', inCourses),
    move('discussion_replies', 'author_id', sql`topic_id IN (SELECT id FROM discussion_topics WHERE course_id IN ${courses})`),
    move('seb_exemptions', 'user_id', inActs),
    move('seb_exemptions', 'set_by', inActs),
    move('exam_student_rules', 'user_id', inActs),
    move('exam_student_rules', 'set_by', inActs),
    move('seb_events', 'user_id', inActs),
    // One-time sign-in codes of the retired account.
    sql`DELETE FROM seb_logins WHERE user_id = ${other} AND ${inActs}`,
    move('responses', 'graded_by', inActs),
    move('score_corrections', 'actor_id', inCourses),
    move(
      'score_correction_changes',
      'replaced_graded_by',
      sql`correction_id IN (SELECT id FROM score_corrections WHERE course_id IN ${courses})`,
    ),
    move('assignment_submissions', 'graded_by', sql`assignment_id IN (SELECT id FROM assignments WHERE course_id IN ${courses})`),
    move('assignment_reveals', 'enabled_by', sql`assignment_id IN (SELECT id FROM assignments WHERE course_id IN ${courses})`),
    move('assignment_reveal_replies', 'resolved_by', sql`assignment_id IN (SELECT id FROM assignments WHERE course_id IN ${courses})`),
    move('attendance_records', 'updated_by', sql`attendance_id IN (SELECT id FROM attendance_sessions WHERE course_id IN ${courses})`),
  ];
}
