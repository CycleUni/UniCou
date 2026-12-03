/**
 * Weighted course grade 平時成績 (T-GRD-08, D-08 revised; SDD §22.19). Computed from D1 on every read, with the
 * same scope as the other statistics: only `closed`, non-deleted units count and anonymous activities are never
 * attributed (D-05). Every component is a fraction 0..1 per student:
 *   attendance   Σ credit / counted sheets — on time 1, late late_credit %, absent 0, leave leave_credit % or (null)
 *                left out of the denominator; sheets taken before the student joined (no record) are left out
 *   answer_rate  作答率 and correct_rate 答對率, as in stats.ts
 *   exam         mean over closed exams of total_score / full marks (no hand-in = 0)
 *   homework     submitted / published-or-closed assignments (assignments carry no score)
 *   peer         mean over closed peer reviews of the received score / max_score (inter mode: the student's
 *                snapshot group's score; intra mode: their own)
 * A component the course has no data for yet (no closed sheet, no exam…) is dropped and the other weights are
 * rescaled, so a fresh course is not graded out of 100 on work that never happened. Otherwise a student's missing
 * value (null) counts as 0. Total = Σ weight × fraction / Σ weights of available components × 100, 2 decimals.
 */
import { and, eq, inArray, isNotNull, isNull, sql } from 'drizzle-orm';
import {
  activities,
  activityGroupSnapshots,
  activityItems,
  assignments,
  assignmentSubmissions,
  attendanceRecords,
  attendanceSessions,
  createDb,
  gradeSchemes,
  peerCriteria,
  peerReviews,
  responses,
  submissions,
} from '../../db';
import type { Env } from '../../env';
import type { Cursor } from '../../lib/cursor';
import { AppError } from '../../lib/errors';
import { inList } from '../../lib/sql';
import { now } from '../../lib/time';
import { DEFAULT_GRADE_CONFIG, GRADE_COMPONENTS, gradeConfig, type GradeComponent, type GradeConfig } from '../../schemas/grades';
import { auditInsert, type RequestMeta } from '../admin/audit';
import { myStats } from '../stats/me';
import { attributedActs, studentStats } from '../stats/stats';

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

export async function getScheme(env: Env, courseId: string): Promise<GradeScheme> {
  const [row] = await createDb(env.UNICOU_DB).select().from(gradeSchemes).where(eq(gradeSchemes.courseId, courseId)).limit(1);
  if (!row) return { ...DEFAULT_GRADE_CONFIG, visible_to_students: false, rev: 0, updated_at: null };
  const parsed = gradeConfig.safeParse(JSON.parse(row.configJson));
  return {
    ...(parsed.success ? parsed.data : DEFAULT_GRADE_CONFIG),
    visible_to_students: row.visibleToStudents,
    rev: row.rev,
    updated_at: row.updatedAt,
  };
}

/** Optimistic lock on `rev` (0 = the course has no scheme yet); 409 common.errConflict with current_rev. */
export async function putScheme(
  env: Env,
  courseId: string,
  actorId: string,
  input: GradeConfig & { rev: number; visible_to_students: boolean },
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
          .returning({ rev: gradeSchemes.rev })
      : db
          .update(gradeSchemes)
          .set({ ...values, rev: sql`${gradeSchemes.rev} + 1` })
          .where(and(eq(gradeSchemes.courseId, courseId), eq(gradeSchemes.rev, input.rev)))
          .returning({ rev: gradeSchemes.rev });
  const [written] = await write;
  if (!written) throw new AppError('common.errConflict', { extra: { current_rev: (await getScheme(env, courseId)).rev } });
  await auditInsert(db, {
    actorId,
    courseId,
    action: 'grade.scheme',
    targetType: 'course',
    targetId: courseId,
    details: { ...config, visible_to_students: input.visible_to_students },
    ...meta,
  });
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
 * Attendance, exam, homework and peer fractions for `userIds`, plus which components the course has data for.
 * answer_rate / correct_rate come from the caller (stats.ts already computed them for the same students).
 */
async function otherComponents(env: Env, courseId: string, userIds: readonly string[], rules: GradeConfig['attendance']) {
  const db = createDb(env.UNICOU_DB);
  const s = attendanceSessions;
  const ar = attendanceRecords;
  const closedSheet = and(eq(s.courseId, courseId), eq(s.status, 'closed'), isNull(s.deletedAt));
  const closedOf = (kind: 'exam' | 'peer') =>
    and(eq(activities.courseId, courseId), eq(activities.kind, kind), eq(activities.status, 'closed'), isNull(activities.deletedAt));
  const ids = userIds.length === 0 ? [''] : [...userIds];
  const hwLive = and(eq(assignments.courseId, courseId), inArray(assignments.status, ['published', 'closed']));
  const acts = attributedActs(db, courseId);
  const [sheets, att, exams, hwCount, hw, keyed] = await db.batch([
    db
      .select({ n: sql<number>`COUNT(*)` })
      .from(s)
      .where(closedSheet),
    db
      .select({
        user_id: ar.userId,
        on_time: sql<number>`SUM(${ar.status} = 'on_time')`.as('on_time'),
        late: sql<number>`SUM(${ar.status} = 'late')`.as('late'),
        absent: sql<number>`SUM(${ar.status} = 'absent')`.as('absent'),
        leave: sql<number>`SUM(${ar.status} = 'leave')`.as('leave'),
      })
      .from(ar)
      .innerJoin(s, eq(s.id, ar.attendanceId))
      .where(and(closedSheet, inList(ar.userId, ids)))
      .groupBy(ar.userId),
    db
      .select({ id: activities.id, run_no: activities.runNo, full: sql<number>`COALESCE(SUM(${activityItems.points}), 0)`.as('full') })
      .from(activities)
      .innerJoin(activityItems, eq(activityItems.activityId, activities.id))
      .where(and(closedOf('exam'), eq(activities.anonymous, false)))
      .groupBy(activities.id),
    db
      .select({ n: sql<number>`COUNT(*)` })
      .from(assignments)
      .where(hwLive),
    db
      .select({ user_id: assignmentSubmissions.userId, n: sql<number>`COUNT(*)`.as('n') })
      .from(assignmentSubmissions)
      .innerJoin(assignments, eq(assignments.id, assignmentSubmissions.assignmentId))
      .where(and(hwLive, inList(assignmentSubmissions.userId, ids)))
      .groupBy(assignmentSubmissions.userId),
    // 答對率 needs at least one answer to a keyed item somewhere in the course.
    db
      .with(acts)
      .select({ one: sql<number>`1` })
      .from(responses)
      .innerJoin(acts, and(eq(acts.id, responses.activityId), eq(acts.run_no, responses.runNo)))
      .where(isNotNull(responses.isCorrect))
      .limit(1),
  ]);

  const graded = exams.filter((e) => e.full > 0);
  const examScores = new Map<string, number>();
  if (graded.length > 0) {
    const rows = await db
      .select({
        activity_id: submissions.activityId,
        run_no: submissions.runNo,
        key: submissions.respondentKey,
        total: submissions.totalScore,
      })
      .from(submissions)
      .where(
        and(
          inList(
            submissions.activityId,
            graded.map((e) => e.id),
          ),
          inList(
            submissions.respondentKey,
            ids.map((u) => `u:${u}`),
          ),
        ),
      );
    const run = new Map(graded.map((e) => [e.id, e.run_no]));
    for (const r of rows) if (run.get(r.activity_id) === r.run_no) examScores.set(`${r.activity_id}:${r.key}`, r.total ?? 0);
  }

  // Peer: received scores per closed peer review. The current run only; criteria with rating off carry no score.
  const pr = peerReviews;
  const snap = activityGroupSnapshots;
  const peerRows = await db
    .select({
      activity_id: pr.activityId,
      user_id: sql<string | null>`COALESCE(${pr.targetUserId}, ${snap.userId})`.as('target_user'),
      frac: sql<number>`AVG(CAST(${pr.score} AS REAL) / ${peerCriteria.maxScore})`.as('frac'),
    })
    .from(pr)
    .innerJoin(activities, and(eq(activities.id, pr.activityId), eq(activities.runNo, pr.runNo)))
    .innerJoin(peerCriteria, eq(peerCriteria.id, pr.criterionId))
    .leftJoin(
      snap,
      and(isNotNull(pr.targetGroupId), eq(snap.activityId, pr.activityId), eq(snap.runNo, pr.runNo), eq(snap.groupId, pr.targetGroupId)),
    )
    .where(and(closedOf('peer'), isNotNull(pr.score), eq(peerCriteria.ratingEnabled, true), sql`${peerCriteria.maxScore} > 0`))
    .groupBy(pr.activityId, sql`target_user`);
  const peerByUser = new Map<string, number[]>();
  for (const r of peerRows) {
    if (r.user_id === null) continue;
    const list = peerByUser.get(r.user_id) ?? [];
    list.push(clamp01(r.frac));
    peerByUser.set(r.user_id, list);
  }

  const closedSheets = sheets[0]?.n ?? 0;
  const assignmentsLive = hwCount[0]?.n ?? 0;
  const attBy = new Map(att.map((r) => [r.user_id, r]));
  const hwBy = new Map(hw.map((r) => [r.user_id, r.n]));
  const available = new Set<GradeComponent>();
  if (closedSheets > 0) available.add('attendance');
  if (keyed.length > 0) available.add('correct_rate');
  if (graded.length > 0) available.add('exam');
  if (assignmentsLive > 0) available.add('homework');
  if (peerRows.length > 0) available.add('peer');

  const of = (userId: string) => ({
    attendance: closedSheets === 0 ? null : attendanceFraction(attBy.get(userId) ?? { on_time: 0, late: 0, absent: 0, leave: 0 }, rules),
    exam: graded.length === 0 ? null : mean(graded.map((e) => clamp01((examScores.get(`${e.id}:u:${userId}`) ?? 0) / e.full))),
    homework: assignmentsLive === 0 ? null : round((hwBy.get(userId) ?? 0) / assignmentsLive, 4),
    peer: mean(peerByUser.get(userId) ?? []),
  });
  return { available, of };
}

export interface GradeRow {
  user_id: string;
  display_name: string;
  student_no: string | null;
  seat_no: number | null;
  scores: ComponentScores;
  total: number | null;
}

function componentInfo(config: GradeConfig, available: ReadonlySet<GradeComponent>): ComponentInfo[] {
  return GRADE_COMPONENTS.filter((k) => config.weights[k] > 0).map((k) => ({
    key: k,
    weight: config.weights[k],
    available: available.has(k),
  }));
}

/** Staff table: one row per active student by seat, cursor-paged like /stats/summary. */
export async function gradePage(env: Env, courseId: string, q: { cursor?: Cursor | undefined; limit: number }) {
  const scheme = await getScheme(env, courseId);
  const page = await studentStats(env, courseId, q);
  const other = await otherComponents(
    env,
    courseId,
    page.results.map((r) => r.user_id),
    scheme.attendance,
  );
  const available = new Set(other.available);
  // 作答率 exists as soon as one attributed item closed (total_items is the same course-wide count on every row).
  if ((page.results[0]?.total_items ?? 0) > 0) available.add('answer_rate');
  return {
    scheme,
    components: componentInfo(scheme, available),
    results: page.results.map((r): GradeRow => {
      const scores: ComponentScores = { ...other.of(r.user_id), answer_rate: r.answer_rate, correct_rate: r.correct_rate };
      return {
        user_id: r.user_id,
        display_name: r.display_name,
        student_no: r.student_no,
        seat_no: r.seat_no,
        scores,
        total: combine(scheme, available, scores),
      };
    }),
    next_cursor: page.next_cursor,
  };
}

/** Student's own grade; 403 grades.errHidden unless the course shows it (default off). */
export async function myGrade(env: Env, courseId: string, userId: string) {
  const scheme = await getScheme(env, courseId);
  if (!scheme.visible_to_students) throw new AppError('grades.errHidden');
  const [mine, other] = await Promise.all([myStats(env, courseId, userId), otherComponents(env, courseId, [userId], scheme.attendance)]);
  const available = new Set(other.available);
  if (mine.total_items > 0) available.add('answer_rate');
  const scores: ComponentScores = { ...other.of(userId), answer_rate: mine.answer_rate, correct_rate: mine.correct_rate };
  return {
    components: componentInfo(scheme, available),
    scores,
    attendance: scheme.attendance,
    total: combine(scheme, available, scores),
  };
}
