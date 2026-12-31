/**
 * Weighted course grade (T-GRD-08, D-08 revised; SDD §22.19). Computed from D1 on every read, with the
 * same scope as the other statistics: only `closed`, non-deleted units count and anonymous activities are never
 * attributed (D-05). Every component is a fraction 0..1 per student:
 *   attendance   Σ credit / counted sheets — on time 1, late late_credit %, absent 0, leave leave_credit % or (null)
 *                left out of the denominator; sheets taken before the student joined (no record) are left out
 *   answer_rate  as in stats.ts
 *   correct_rate as in stats.ts, but an exam's answers count only once the student may see which were right (`keyShown`):
 *                published, and `review` = full. Until then they count like answers without a key
 *   exam         mean over closed, revealed exams of total_score / full marks per student (no hand-in = 0)
 *   homework     mean over counted assignments (published or closed, not deleted) of the student's fraction:
 *                with full marks (T-HW-03) score / max_score, counted only once staff release the scores (not
 *                submitted or not graded = 0); without full marks submitted = 1, not submitted = 0, counted
 *                once due (or closed by staff) — one without a due date as soon as it is published
 *   peer         mean over closed peer reviews of the received score / max_score (inter mode: the student's
 *                snapshot group's score; intra mode: their own)
 * A component the course has no data for yet (no closed sheet, no exam…) is dropped and the other weights are
 * rescaled, so a fresh course is not graded out of 100 on work that never happened. The same for attendance of a student
 * no sheet counts for (only on a leave that is left out, or joined after the last one): nothing says how they attend. Otherwise a student's missing
 * value (null) counts as 0. Total = Σ weight × fraction / Σ weights of available components × 100, 2 decimals.
 */
import { and, eq, inArray, isNotNull, isNull, ne, sql, type SQL } from 'drizzle-orm';
import {
  activities,
  activityGroupSnapshots,
  activityItems,
  assignments,
  assignmentSubmissions,
  attendanceRecords,
  attendanceSessions,
  createDb,
  type Database,
  gradeSchemes,
  peerCriteria,
  peerReviews,
  responses,
  submissions,
} from '../../db';
import { nothing, read, readTogether, runRead, type Read } from '../../db/read';
import type { Env } from '../../env';
import type { Cursor } from '../../lib/cursor';
import { AppError } from '../../lib/errors';
import { now } from '../../lib/time';
import { DEFAULT_GRADE_CONFIG, GRADE_COMPONENTS, gradeConfig, type GradeComponent, type GradeConfig } from '../../schemas/grades';
import { type RequestMeta } from '../admin/audit';
import { auditWhen, oneWriteRow, wrote } from '../courses/oneWrite';
import { myStatsRead } from '../stats/me';
import { inClosedActivities, inClosedSheets, keyShown } from '../stats/scope';
import { shownTally, studentPageIds, studentStatsRead } from '../stats/stats';
import { itemShare } from '../stats/applicable';
import { notAuditor } from '../roster/counted';
import { membershipStmt } from '../roster/members';
import { notifyCourseStudents } from '../notify/inbox';
import { notifyCourseChanged } from '../live/liveClient';

export interface GradeScheme extends GradeConfig {
  visible_to_students: boolean;
  rev: number;
  updated_at: number | null;
}

export type ComponentScores = Record<GradeComponent, number | null>;

export interface ComponentInfo {
  key: GradeComponent;
  weight: number;
  /** The course has data for it; unavailable components are left out and the others rescaled. */
  available: boolean;
}

const round = (n: number, d: number) => Math.round(n * 10 ** d) / 10 ** d;
const clamp01 = (n: number) => Math.min(1, Math.max(0, n));

// ── scheme ──────────────────────────────────────────────

const schemeQuery = (db: Database, courseId: string) => db.select().from(gradeSchemes).where(eq(gradeSchemes.courseId, courseId)).limit(1);

export const schemeRead = (db: Database, courseId: string): Read<GradeScheme> =>
  read([schemeQuery(db, courseId)], ([[row]]) => schemeOf(row));

export async function getScheme(env: Env, courseId: string): Promise<GradeScheme> {
  const db = createDb(env.UNICOU_DB);
  return runRead(db, schemeRead(db, courseId));
}

function schemeOf(row: typeof gradeSchemes.$inferSelect | undefined): GradeScheme {
  if (!row) return { ...DEFAULT_GRADE_CONFIG, visible_to_students: false, rev: 0, updated_at: null };
  const parsed = gradeConfig.safeParse(JSON.parse(row.configJson));
  return {
    ...(parsed.success ? parsed.data : DEFAULT_GRADE_CONFIG),
    visible_to_students: row.visibleToStudents,
    rev: row.rev,
    updated_at: row.updatedAt,
  };
}

/** Optimistic lock on `rev` (0 = the course has no scheme yet); 409 common.errConflict with current_rev. `before`: the scheme being replaced. */
export async function putScheme(
  env: Env,
  courseId: string,
  actorId: string,
  input: GradeConfig & { rev: number; visible_to_students: boolean },
  before: GradeScheme,
  meta: RequestMeta = {},
): Promise<GradeScheme> {
  const db = createDb(env.UNICOU_DB);
  const config: GradeConfig = { weights: input.weights, attendance: input.attendance };
  const t = now();
  const values = { configJson: JSON.stringify(config), visibleToStudents: input.visible_to_students, updatedBy: actorId, updatedAt: t };
  const write =
    input.rev === 0
      ? db
          .insert(gradeSchemes)
          .values({ courseId, ...values, rev: 1 })
          .onConflictDoNothing()
      : db
          .update(gradeSchemes)
          .set({ ...values, rev: sql`${gradeSchemes.rev} + 1` })
          .where(and(eq(gradeSchemes.courseId, courseId), eq(gradeSchemes.rev, input.rev)));
  const audit = {
    actorId,
    courseId,
    action: 'grade.scheme',
    targetType: 'course',
    targetId: courseId,
    details: { ...config, visible_to_students: input.visible_to_students },
    ...meta,
  };
  const written = await oneWriteRow<{ rev: number }>(db, [write, auditWhen(audit, wrote(0))], sql`rev`);
  if (!written) throw new AppError('common.errConflict', { extra: { current_rev: (await getScheme(env, courseId)).rev } });
  // Notification center: the weighted grade becoming visible to students is a grade publication.
  if (input.visible_to_students && !before.visible_to_students)
    await notifyCourseStudents(env, courseId, {
      kind: 'grade_published',
      text: { template: 'grade_scheme_published' },
      link: `/courses/${courseId}`,
      dedupeKey: `grade_published:scheme:${courseId}:${written.rev}`,
      actorId,
    });
  // Weights and "students see their grade" change what both tables show (docs/02-SDD.md 9.4.5).
  await notifyCourseChanged(env, courseId, { scope: 'grades', audience: 'both', rev: written.rev });
  return { ...config, visible_to_students: input.visible_to_students, rev: written.rev, updated_at: t };
}

// ── components ──────────────────────────────────────────

/** Pure: the weighted total (0..100, 2 decimals), or null when no weighted component has data. */
export function combine(config: GradeConfig, available: ReadonlySet<GradeComponent>, scores: ComponentScores): number | null {
  let sum = 0;
  let weights = 0;
  for (const k of GRADE_COMPONENTS) {
    const w = config.weights[k];
    if (w <= 0 || !available.has(k)) continue;
    weights += w;
    sum += w * clamp01(scores[k] ?? 0);
  }
  return weights === 0 ? null : round((sum / weights) * 100, 2);
}

/** Pure: one student's attendance fraction under the rules (null when no sheet counts). */
export function attendanceFraction(
  c: { on_time: number; late: number; absent: number; leave: number },
  rules: GradeConfig['attendance'],
): number | null {
  const excused = rules.leave_credit === null;
  const den = c.on_time + c.late + c.absent + (excused ? 0 : c.leave);
  if (den === 0) return null;
  const credit = c.on_time + (c.late * rules.late_credit) / 100 + (excused ? 0 : (c.leave * (rules.leave_credit ?? 0)) / 100);
  return round(credit / den, 4);
}

const mean = (xs: readonly number[]): number | null => (xs.length === 0 ? null : round(xs.reduce((a, b) => a + b, 0) / xs.length, 4));

/**
 * The scheme, the attendance, exam, homework and peer fractions of the students in the Postgres array `userIds`, and which
 * components the course has data for.
 * answer_rate / correct_rate come from the caller, which reads them in the same statement (stats.ts, me.ts).
 */
function otherComponentsRead(
  db: Database,
  courseId: string,
  userIds: SQL,
  opts: { preloadedScheme?: GradeConfig; filterPeer?: boolean } = {},
) {
  const s = attendanceSessions;
  const ar = attendanceRecords;
  const closedSheet = and(eq(s.courseId, courseId), eq(s.status, 'closed'), isNull(s.deletedAt));
  const closedOf = (kind: 'exam' | 'peer') =>
    and(eq(activities.courseId, courseId), eq(activities.kind, kind), eq(activities.status, 'closed'), isNull(activities.deletedAt));
  const countedExam = and(closedOf('exam'), eq(activities.anonymous, false), eq(activities.revealed, true));
  const pr = peerReviews;
  const snap = activityGroupSnapshots;
  const peerTarget = sql<string | null>`COALESCE(${pr.targetUserId}, ${snap.userId})`;
  const peerBase = and(
    closedOf('peer'),
    isNotNull(pr.score),
    eq(peerCriteria.ratingEnabled, true),
    sql`${peerCriteria.maxScore} > 0`,
    // An auditing student's rating does not move anyone's grade (SDD §22.43).
    notAuditor(courseId, pr.reviewerId),
  );
  const peerRowsQuery = db
    .select({
      activity_id: pr.activityId,
      user_id: peerTarget.as('target_user'),
      frac: sql<number>`AVG(CAST(${pr.score} AS DOUBLE PRECISION) / ${peerCriteria.maxScore})`.as('frac'),
    })
    .from(pr)
    .innerJoin(activities, and(eq(activities.id, pr.activityId), eq(activities.runNo, pr.runNo)))
    .innerJoin(peerCriteria, eq(peerCriteria.id, pr.criterionId))
    .leftJoin(
      snap,
      and(isNotNull(pr.targetGroupId), eq(snap.activityId, pr.activityId), eq(snap.runNo, pr.runNo), eq(snap.groupId, pr.targetGroupId)),
    )
    .where(opts.filterPeer ? and(peerBase, sql`${peerTarget} = ANY(${userIds})`) : peerBase)
    .groupBy(pr.activityId, sql`target_user`);
  const peerAnyQuery = db
    .select({ one: sql<number>`1`.as('one') })
    .from(pr)
    .innerJoin(activities, and(eq(activities.id, pr.activityId), eq(activities.runNo, pr.runNo)))
    .innerJoin(peerCriteria, eq(peerCriteria.id, pr.criterionId))
    .where(peerBase)
    .limit(1);
  const sheetsStmt = db
    .select({ n: sql<number>`COUNT(*)` })
    .from(s)
    .where(closedSheet);
  const attStmt = db
    .select({
      user_id: ar.userId,
      on_time: sql<number>`SUM(CASE WHEN ${ar.status} = 'on_time' THEN 1 ELSE 0 END)`.as('on_time'),
      late: sql<number>`SUM(CASE WHEN ${ar.status} = 'late' THEN 1 ELSE 0 END)`.as('late'),
      absent: sql<number>`SUM(CASE WHEN ${ar.status} = 'absent' THEN 1 ELSE 0 END)`.as('absent'),
      leave: sql<number>`SUM(CASE WHEN ${ar.status} = 'leave' THEN 1 ELSE 0 END)`.as('leave'),
    })
    .from(ar)
    .innerJoin(s, eq(s.id, ar.attendanceId))
    .where(and(closedSheet, inClosedSheets(ar.attendanceId, courseId), sql`${ar.userId} = ANY(${userIds})`))
    .groupBy(ar.userId);
  // Q8 (SDD §22.19): an exam counts once revealed, like a scored assignment once released — so a student still waiting for
  // a make-up never sees it as 0 (reveal waits for every pending window). Full marks are per student (applicable.ts).
  const examsStmt = db
    .select({
      id: activities.id,
      run_no: activities.runNo,
      full: sql<number>`COALESCE(SUM(COALESCE(${activityItems.points}, 0) * ${itemShare('activity_items')}), 0)`.as('full'),
    })
    .from(activities)
    .innerJoin(activityItems, eq(activityItems.activityId, activities.id))
    .where(countedExam)
    .groupBy(activities.id);
  // correct_rate needs at least one answer whose mark counts (`shownTally`) somewhere in the course (the units of stats.ts attributedActs).
  const keyedStmt = db
    .select({ one: sql<number>`1`.as('one') })
    .from(responses)
    .innerJoin(activities, and(eq(activities.id, responses.activityId), eq(activities.runNo, responses.runNo)))
    .where(
      and(
        eq(activities.courseId, courseId),
        eq(activities.status, 'closed'),
        isNull(activities.deletedAt),
        ne(activities.kind, 'peer'),
        eq(activities.anonymous, false),
        isNotNull(responses.isCorrect),
        eq(responses.fromGuest, false),
        keyShown,
        inClosedActivities(responses.activityId, courseId),
      ),
    )
    .limit(1);
  // Joined through the exam's current run, so the (activity, run, respondent) index finds each paper.
  const examRowsStmt = db
    .select({ activity_id: submissions.activityId, key: submissions.respondentKey, total: submissions.totalScore })
    .from(submissions)
    .innerJoin(activities, and(eq(activities.id, submissions.activityId), eq(activities.runNo, submissions.runNo)))
    .where(and(countedExam, sql`${submissions.respondentKey} = ANY(ARRAY(SELECT 'u:' || t.id FROM unnest(${userIds}) AS t(id)))`));
  const schemePart = opts.preloadedScheme
    ? nothing(opts.preloadedScheme)
    : read([schemeQuery(db, courseId)], ([rows]) => schemeOf(rows[0]));
  const peerAnyPart = opts.filterPeer ? read([peerAnyQuery], ([rows]) => rows.length > 0) : nothing(false);
  const core = read(
    [
      sheetsStmt,
      attStmt,
      examsStmt,
      homeworkList(db, courseId),
      homeworkSubmissions(db, courseId, userIds),
      keyedStmt,
      examRowsStmt,
      peerRowsQuery,
    ],
    ([sheets, att, exams, hwList, hwSubs, keyed, examRows, peerRows]) => ({
      sheets,
      att,
      exams,
      hwList,
      hwSubs,
      keyed,
      examRows,
      peerRows,
    }),
  );
  const all = readTogether({ scheme: schemePart, peerAny: peerAnyPart, core });
  return {
    statements: all.statements,
    of: (sent: readonly unknown[]) => {
      const { scheme, peerAny, core: c } = all.of(sent);
      const graded = c.exams.filter((e) => e.full > 0);
      const examScores = new Map<string, number>();
      for (const r of c.examRows) examScores.set(`${r.activity_id}:${r.key}`, r.total ?? 0);

      const peerByUser = new Map<string, number[]>();
      for (const r of c.peerRows) {
        if (r.user_id === null) continue;
        const list = peerByUser.get(r.user_id) ?? [];
        list.push(clamp01(r.frac));
        peerByUser.set(r.user_id, list);
      }

      const closedSheets = c.sheets[0]?.n ?? 0;
      const attBy = new Map(c.att.map((r) => [r.user_id, r]));
      const hw = homeworkTable(c.hwList, c.hwSubs);
      const at = now();
      const counted = hw.assignments.filter((a) => countsInGrade(a, at));
      const available = new Set<GradeComponent>();
      if (closedSheets > 0) available.add('attendance');
      if (c.keyed.length > 0) available.add('correct_rate');
      if (graded.length > 0) available.add('exam');
      if (counted.length > 0) available.add('homework');
      if (opts.filterPeer ? peerAny : c.peerRows.length > 0) available.add('peer');

      const attendanceOf = (userId: string) => {
        const row = attBy.get(userId);
        return closedSheets === 0 || row === undefined ? null : attendanceFraction(row, scheme.attendance);
      };
      const of = (userId: string) => ({
        attendance: attendanceOf(userId),
        exam: graded.length === 0 ? null : mean(graded.map((e) => clamp01((examScores.get(`${e.id}:u:${userId}`) ?? 0) / e.full))),
        homework: counted.length === 0 ? null : mean(counted.map((a) => homeworkFraction(a, hw.of(userId, a.id)))),
        peer: mean(peerByUser.get(userId) ?? []),
      });
      /** What counts for one student: not the attendance of somebody no sheet counts for. */
      const countsFor = (userId: string, inCourse: ReadonlySet<GradeComponent>): ReadonlySet<GradeComponent> =>
        attendanceOf(userId) === null ? new Set([...inCourse].filter((k) => k !== 'attendance')) : inCourse;
      return { scheme, available, of, countsFor, homework: hw };
    },
  };
}

// ── homework (T-HW-03, SDD §22.26) ──────────────────────

export interface HomeworkColumn {
  id: string;
  title: string;
  due_at: number | null;
  /** Stored status (published / closed); a published one past due_at is effectively closed. */
  status: 'draft' | 'published' | 'closed';
  max_score: number | null;
  scores_released: boolean;
}

/** One student's submission of one assignment, as the grade needs it. */
export interface HomeworkCell {
  submitted: boolean;
  score: number | null;
}

/** Published-or-closed, non-deleted assignments in due order (the export / table column order). */
function homeworkList(db: Database, courseId: string) {
  return db
    .select({
      id: assignments.id,
      title: assignments.title,
      due_at: assignments.dueAt,
      status: assignments.status,
      max_score: assignments.maxScore,
      scores_released: assignments.scoresReleased,
    })
    .from(assignments)
    .where(and(eq(assignments.courseId, courseId), inArray(assignments.status, ['published', 'closed']), isNull(assignments.deletedAt)))
    .orderBy(sql`COALESCE(${assignments.dueAt}, 9e15)`, assignments.createdAt, assignments.id);
}

function homeworkSubmissions(db: Database, courseId: string, userIds: SQL) {
  const s = assignmentSubmissions;
  return db
    .select({ assignment_id: s.assignmentId, user_id: s.userId, score: s.score })
    .from(s)
    .innerJoin(assignments, eq(assignments.id, s.assignmentId))
    .where(
      and(
        eq(assignments.courseId, courseId),
        inArray(assignments.status, ['published', 'closed']),
        isNull(assignments.deletedAt),
        sql`${s.userId} = ANY(${userIds})`,
        sql`${s.assignmentId} = ANY(ARRAY(SELECT ca.id FROM assignments ca WHERE ca.course_id = ${courseId}))`,
      ),
    );
}

function homeworkTable(list: HomeworkColumn[], subs: { assignment_id: string; user_id: string; score: number | null }[]) {
  const by = new Map(subs.map((r) => [`${r.assignment_id}:${r.user_id}`, r.score]));
  return {
    assignments: list,
    of: (userId: string, assignmentId: string): HomeworkCell => {
      const key = `${assignmentId}:${userId}`;
      return { submitted: by.has(key), score: by.get(key) ?? null };
    },
  };
}

/**
 * A scored assignment counts only once its scores are released. An unscored one (submitted or not) only once
 * it is over — past its due date or closed by staff — so students are not marked down while they can still
 * hand in; one without a due date counts as soon as it is published (it may never close).
 */
export const countsInGrade = (a: Pick<HomeworkColumn, 'max_score' | 'scores_released' | 'status' | 'due_at'>, at: number): boolean => {
  if (a.max_score !== null) return a.scores_released;
  return a.status === 'closed' || a.due_at === null || a.due_at <= at;
};

/** Pure: one student's fraction of one assignment (0..1). */
export function homeworkFraction(a: Pick<HomeworkColumn, 'max_score'>, cell: HomeworkCell): number {
  if (a.max_score === null) return cell.submitted ? 1 : 0;
  return clamp01((cell.score ?? 0) / a.max_score);
}

/** Per-assignment columns (score for scored assignments, submitted for the others), without `userIds` for nobody: the list alone. */
export function homeworkRead(db: Database, courseId: string, userIds?: SQL) {
  if (userIds === undefined) return read([homeworkList(db, courseId)], ([list]) => homeworkTable(list, []));
  return read([homeworkList(db, courseId), homeworkSubmissions(db, courseId, userIds)], ([list, subs]) => homeworkTable(list, subs));
}

export interface GradeRow {
  user_id: string;
  display_name: string;
  student_no: string | null;
  seat_no: number | null;
  scores: ComponentScores;
  /** Per assignment id (the page's `assignments`): submitted, and the score given (even before release). */
  homework: Record<string, HomeworkCell>;
  total: number | null;
}

function componentInfo(config: GradeConfig, available: ReadonlySet<GradeComponent>): ComponentInfo[] {
  return GRADE_COMPONENTS.filter((k) => config.weights[k] > 0).map((k) => ({
    key: k,
    weight: config.weights[k],
    available: available.has(k),
  }));
}

/** Students per read for callers that want the whole class: every page computes the course again, so take it in as few as possible. */
export const GRADE_CLASS_PAGE = 1000;

/** Staff grade table read; rides the sign-in check on GET /courses/:cid/grades. */
export const gradePageRead = (db: Database, courseId: string, q: { cursor?: Cursor | undefined; limit: number }) =>
  readTogether({
    page: studentStatsRead(db, courseId, q, shownTally),
    other: otherComponentsRead(db, courseId, studentPageIds(db, courseId, q)),
  });

export type GradePageLoaded = ReturnType<ReturnType<typeof gradePageRead>['of']>;

/** Staff table: one row per active student by seat, cursor-paged like /stats/summary. */
export function gradePageFrom({ page, other }: GradePageLoaded) {
  const { scheme } = other;
  const available = new Set(other.available);
  // answer_rate exists as soon as one attributed item closed (total_items is the same course-wide count on every row).
  if ((page.results[0]?.total_items ?? 0) > 0) available.add('answer_rate');
  const hw = other.homework;
  return {
    scheme,
    components: componentInfo(scheme, available),
    assignments: hw.assignments,
    results: page.results.map((r): GradeRow => {
      const scores: ComponentScores = { ...other.of(r.user_id), answer_rate: r.answer_rate, correct_rate: r.correct_rate };
      return {
        user_id: r.user_id,
        display_name: r.display_name,
        student_no: r.student_no,
        seat_no: r.seat_no,
        scores,
        homework: Object.fromEntries(hw.assignments.map((a) => [a.id, hw.of(r.user_id, a.id)])),
        total: combine(scheme, other.countsFor(r.user_id, available), scores),
      };
    }),
    next_cursor: page.next_cursor,
  };
}

export async function gradePage(env: Env, courseId: string, q: { cursor?: Cursor | undefined; limit: number }) {
  const db = createDb(env.UNICOU_DB);
  return gradePageFrom(await runRead(db, gradePageRead(db, courseId, q)));
}

/** Whether the student may see their grade, and how it counts; rides the sign-in check. */
export const myGradeStart = (db: Database, courseId: string, userId: string) =>
  readTogether({
    scheme: schemeRead(db, courseId),
    auditing: read([membershipStmt(db, courseId, userId)], ([[member]]) => member?.auditing === true),
  });

/** Student's own grade; 403 grades.errHidden unless the course shows it (default off). */
export async function myGrade(env: Env, courseId: string, userId: string, start?: ReturnType<ReturnType<typeof myGradeStart>['of']>) {
  const db = createDb(env.UNICOU_DB);
  const { scheme, auditing } = start ?? (await runRead(db, myGradeStart(db, courseId, userId)));
  if (!scheme.visible_to_students) throw new AppError('grades.errHidden');
  const { mine, other } = await runRead(
    db,
    readTogether({
      mine: myStatsRead(db, courseId, userId),
      other: otherComponentsRead(db, courseId, sql`ARRAY[${userId}]::text[]`, { preloadedScheme: scheme, filterPeer: true }),
    }),
  );
  const inCourse = new Set(other.available);
  if (mine.total_items > 0) inCourse.add('answer_rate');
  const available = other.countsFor(userId, inCourse);
  const scores: ComponentScores = { ...other.of(userId), answer_rate: mine.answer_rate, correct_rate: mine.correct_rate };
  return {
    components: componentInfo(scheme, available),
    scores,
    attendance: scheme.attendance,
    // An auditing student sees their own components and no grade.
    auditing,
    total: auditing ? null : combine(scheme, available, scores),
  };
}
