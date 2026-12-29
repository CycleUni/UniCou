/**
 * Exam statistics (T-EXAM-06; SDD §9.2 GET /activities/{aid}/exam-stats). Settled data only (D1, `closed`):
 * class average / median / spread, a score distribution, per-item answer status and each student's score.
 * Edge-cached per stats_rev (grading, reset, re-open and settle bump it, SDD §12.2).
 */
import { and, eq, sql } from 'drizzle-orm';
import { courseMembers, createDb, responses, submissions, users, runBatch } from '../../db';
import type { Env } from '../../env';
import { examSettingsOf, isKeyedText, isManualType, roundScore } from '../../durable-objects/live/policies/exam';
import { AppError } from '../../lib/errors';
import { now } from '../../lib/time';
import { isSettling, itemsPerStudent, totalPoints, type FullActivity } from '../activities/activities';
import { activeWindows, pendingOf } from './windows';
import { countedStudents, notAuditor } from '../roster/counted';

const BUCKETS = 10;

export function median(xs: readonly number[]): number | null {
  if (xs.length === 0) return null;
  const s = [...xs].sort((a, b) => a - b);
  const m = Math.floor(s.length / 2);
  return s.length % 2 === 1 ? (s[m] ?? null) : roundScore(((s[m - 1] ?? 0) + (s[m] ?? 0)) / 2);
}

/** Ten equal-width buckets over [0, total]; the last one includes the total. */
export function distribution(scores: readonly number[], total: number): { from: number; to: number; count: number }[] {
  if (total <= 0) return [{ from: 0, to: 0, count: scores.length }];
  const width = total / BUCKETS;
  const out = Array.from({ length: BUCKETS }, (_, k) => ({ from: roundScore(k * width), to: roundScore((k + 1) * width), count: 0 }));
  for (const s of scores) {
    // 0.3 / 0.1 is just below 3 in binary: a score on a boundary belongs to the bucket that starts there.
    const k = Math.min(BUCKETS - 1, Math.max(0, Math.floor(s / width + 1e-9)));
    const b = out[k];
    if (b) b.count++;
  }
  return out;
}

export async function examStats(env: Env, a: FullActivity) {
  const r = a.row;
  const { id } = r;
  if (r.kind !== 'exam') throw new AppError('exam.errNotExam');
  if (r.status === 'open') throw new AppError('live.errStillOpen');
  if (isSettling(r.status)) throw new AppError('live.errSettling');
  if (r.status !== 'closed') throw new AppError('live.errNotClosed');

  const db = createDb(env.UNICOU_DB);
  const [subs, resps, roster, windowRows] = await runBatch(db, [
    db
      .select({
        id: submissions.id,
        user_id: submissions.userId,
        assigned_json: submissions.assignedJson,
        status: submissions.status,
        started_at: submissions.startedAt,
        submitted_at: submissions.submittedAt,
        auto_score: submissions.autoScore,
        manual_score: submissions.manualScore,
        total_score: submissions.totalScore,
      })
      .from(submissions)
      .where(and(eq(submissions.activityId, id), eq(submissions.runNo, r.run_no), notAuditor(r.course_id, submissions.userId))),
    db
      .select({
        item_id: responses.itemId,
        answered_count: sql<number>`COUNT(*)::int`,
        scored_count: sql<number>`COUNT(${responses.score})::int`,
        score_sum: sql<number | null>`SUM(${responses.score})`,
        correct_count: sql<number>`COUNT(*) FILTER (WHERE ${responses.isCorrect} = 1)::int`,
        manual_count: sql<number>`COUNT(${responses.gradedAt})::int`,
      })
      .from(responses)
      .where(and(eq(responses.activityId, id), eq(responses.runNo, r.run_no), notAuditor(r.course_id, responses.userId)))
      .groupBy(responses.itemId),
    db
      .select({
        user_id: courseMembers.userId,
        seat_no: courseMembers.seatNo,
        student_no: courseMembers.studentNo,
        display_name: users.displayName,
      })
      .from(courseMembers)
      .innerJoin(users, eq(users.id, courseMembers.userId))
      .where(countedStudents(r.course_id))
      .orderBy(sql`COALESCE(${courseMembers.seatNo}, 1000000000)`, courseMembers.userId),
    activeWindows(db, r),
  ]);

  const total = totalPoints(a);
  const handedIn = subs.filter((s) => s.status !== 'in_progress');
  // T-EXAM-13 (SDD §22.32.2): who drew each item — every paper holds every fixed item; a drawn item only its drawers.
  const draws = examSettingsOf(r.settings_json).draw_groups;
  const assignedOf = (s: (typeof subs)[number]): Set<string> | null =>
    s.assigned_json === null ? null : new Set(JSON.parse(s.assigned_json) as string[]);
  const papers = subs.map((s) => ({ s, mine: assignedOf(s) }));
  const drew = (itemId: string, drawGroup: string | null, p: (typeof papers)[number]) =>
    drawGroup === null || draws.length === 0 || p.mine === null || p.mine.has(itemId);
  const windows = pendingOf(r, windowRows, null, now());
  const scores = handedIn.map((s) => s.total_score ?? 0);
  const mean = scores.length === 0 ? null : roundScore(scores.reduce((x, y) => x + y, 0) / scores.length);
  const stdev = mean === null ? null : roundScore(Math.sqrt(scores.reduce((acc, x) => acc + (x - mean) ** 2, 0) / scores.length));
  const statsByItem = new Map(resps.map((x) => [x.item_id, x]));

  const items = a.items.map((i) => {
    const stat = statsByItem.get(i.id);
    const answeredCount = stat?.answered_count ?? 0;
    const scoredCount = stat?.scored_count ?? 0;
    const scoreSum = stat?.score_sum ?? 0;
    const correctCount = stat?.correct_count ?? 0;
    const manualCount = stat?.manual_count ?? 0;
    const drawnBy = papers.filter((p) => drew(i.id, i.draw_group, p));
    const drawnSubmitted = drawnBy.filter((p) => p.s.status !== 'in_progress').length;
    const manual = isManualType(i.type);
    // T-EXAM-07: a keyed text item is scored automatically (and may be overridden by hand); it has a correct rate.
    const keyed = isKeyedText(i);
    const avg = scoredCount === 0 ? null : roundScore(scoreSum / scoredCount);
    const correct = manual && !keyed ? null : correctCount;
    return {
      item_id: i.id,
      sort: i.sort,
      type: i.type,
      prompt: i.prompt,
      points: i.points,
      answered_count: answeredCount,
      // Choice and keyed text items (T-EXAM-03/07): correct count / rate over hand-ins; text / image items: grading
      // progress, where an automatic score counts as graded and manual_count is how many were graded by hand.
      keyed,
      correct_count: correct,
      // T-EXAM-13: the rate is over hand-ins of students who drew the item.
      draw_group: i.draw_group,
      drawn_count: drawnBy.length,
      assigned_submitted_count: drawnSubmitted,
      correct_rate: correct === null || drawnSubmitted === 0 ? null : roundScore(correct / drawnSubmitted),
      graded_count: manual ? scoredCount : null,
      ungraded_count: manual ? answeredCount - scoredCount : null,
      manual_count: manual ? manualCount : null,
      average_score: avg,
      score_rate: avg === null || !i.points ? null : roundScore(avg / i.points),
    };
  });

  const subOf = new Map(subs.map((s) => [s.user_id, s]));
  const students = roster.map((m) => {
    const s = subOf.get(m.user_id);
    return {
      user_id: m.user_id,
      display_name: m.display_name,
      seat_no: m.seat_no,
      student_no: m.student_no,
      submission_id: s?.id ?? null,
      status: s?.status ?? null,
      started_at: s?.started_at ?? null,
      submitted_at: s?.submitted_at ?? null,
      auto_score: s?.auto_score ?? null,
      manual_score: s?.manual_score ?? null,
      total_score: s?.total_score ?? null,
      // T-EXAM-13 / 14: the student's items (null = every item) and whether they still have a make-up to come.
      assigned_item_ids: s?.assigned_json == null ? null : (JSON.parse(s.assigned_json) as string[]),
      makeup_pending: windows.user_ids.includes(m.user_id),
    };
  });

  return {
    activity_id: id,
    run_no: r.run_no,
    source: 'd1' as const,
    total_points: total,
    items_per_student: itemsPerStudent(a),
    draw_groups: draws,
    // T-EXAM-14: students with a window still to come (n students awaiting a make-up) and when the last one ends.
    pending_windows: windows,
    roster_count: roster.length,
    submitted_count: handedIn.length,
    graded_count: subs.filter((s) => s.status === 'graded').length,
    in_progress_count: subs.filter((s) => s.status === 'in_progress').length,
    not_submitted_count: Math.max(0, roster.length - handedIn.length),
    average: mean,
    median: median(scores),
    max: scores.length === 0 ? null : Math.max(...scores),
    min: scores.length === 0 ? null : Math.min(...scores),
    stdev,
    distribution: distribution(scores, total),
    items,
    students,
  };
}
