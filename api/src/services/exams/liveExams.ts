/**
 * What an exam write tells the open course sockets (docs/02-SDD.md 9.4.5). Every function here builds the targets of ONE
 * `notifyContent` call per write, and none of them reads the database. Two rules of the Durable Object shape them:
 *   - a socket hears each frame type once per call, so one call carries at most ONE `course.changed` per audience (two scopes
 *     for the same audience would silently drop the second);
 *   - hints are coalesced per scope and audience, so a hint for one audience must not share a scope with another meaning.
 * Staff and students are different audiences, so "staff: exam_grading, students: grades" in one call is fine.
 */
import { POLICY } from '../../lib/policy';
import { now } from '../../lib/time';
import type { ContentTarget } from '../../durable-objects/live/protocol';
import { changedTargets, notifyContent } from '../live/liveClient';

/** A graded response as the staff grading list shows it (the REST grade fields; never the answer). */
export interface GradedRow {
  id: string;
  item_id: string;
  user_id: string;
  score: number | null;
  graded_by: string | null;
  graded_at: number | null;
  grade_rev: number;
}

/**
 * The staff event of one graded response: `rows` is what `ContentEvent.parse` expects, one entry per response, `total_score` the
 * paper's new total (the by-student header follows it). Nothing in it is for a student.
 */
export function gradeRowTargets(
  courseId: string,
  activityId: string,
  rows: readonly (GradedRow & { total_score?: number | null })[],
  actorId: string,
): ContentTarget[] {
  return [
    {
      to: 'staff',
      type: 'grade.changed',
      data: {
        course_id: courseId,
        id: activityId,
        op: 'grade',
        updated_at: now(),
        author_id: actorId,
        rows: rows.map((r) => ({
          response_id: r.id,
          item_id: r.item_id,
          user_id: r.user_id,
          score: r.score,
          graded_by: r.graded_by,
          graded_at: r.graded_at,
          grade_rev: r.grade_rev,
          ...(r.total_score === undefined ? {} : { total_score: r.total_score }),
        })),
      },
    },
  ];
}

/**
 * Students whose score changed, told to read again (scope `grades`, `id` = the exam). Only when the exam is revealed: until then
 * the server shows them nothing, so a hint would say something the read cannot back. Up to LIVE_USER_HINT_MAX people get their
 * own hint; more than that, one hint to every student (they read only if the screen is open, spread over 0..2 s).
 */
export function studentScoreTargets(
  courseId: string,
  activityId: string,
  revealed: boolean,
  userIds: readonly string[] | 'all',
): ContentTarget[] {
  if (!revealed) return [];
  const ids = userIds === 'all' ? null : [...new Set(userIds)];
  if (ids !== null && ids.length === 0) return [];
  if (ids === null || ids.length > POLICY.LIVE_USER_HINT_MAX)
    return changedTargets(courseId, { scope: 'grades', audience: 'students', id: activityId });
  return ids.flatMap((uid) => changedTargets(courseId, { scope: 'grades', audience: `user:${uid}`, id: activityId }));
}

/** Staff: grading data of this exam changed under them (a bulk grade, a text key, a correction): read it again. */
export const staffGradingTarget = (courseId: string, activityId: string): ContentTarget[] =>
  changedTargets(courseId, { scope: 'exam_grading', audience: 'staff', id: activityId });

/** An exam's statuses a student's list shows (mirrors listActivities: live, or closed with history on; a hint costs nothing extra). */
const STUDENT_LISTED = new Set(['open', 'closing', 'flushing', 'flush_failed', 'closed']);

/**
 * An exam row of the list changed (created, edited, scheduled, deleted): staff always, students only when they can see it, and
 * a draft or ready exam is not theirs. `before` is the status it had (a delete or an unpublish still has to reach the students
 * who were listing it). Other kinds are none of this scope.
 */
export async function notifyExamRow(
  env: Parameters<typeof notifyContent>[0],
  row: { course_id: string; id: string; kind: string; status: string },
  before?: string,
): Promise<void> {
  if (row.kind !== 'exam') return;
  const students = STUDENT_LISTED.has(row.status) || (before !== undefined && STUDENT_LISTED.has(before));
  await notifyContent(
    env,
    row.course_id,
    'course.changed',
    changedTargets(row.course_id, { scope: 'exams', audience: students ? 'both' : 'staff', id: row.id }),
  );
}

/**
 * A closed exam's scores were shown to students or taken back: students read the exam and their grade again, and staff, whose grade
 * table counts revealed exams only, read theirs. Both audiences get scope `grades`: hints of one window key (`changed:<scope>`) must
 * not carry another scope for the same audience, or the merge of held frames keeps only the first one. Nothing when the flag did not move.
 */
export async function notifyExamReveal(
  env: Parameters<typeof notifyContent>[0],
  before: { course_id: string; id: string; kind: string; revealed: number },
  after: { revealed: number },
): Promise<void> {
  if (before.kind !== 'exam' || before.revealed === after.revealed) return;
  await notifyContent(
    env,
    before.course_id,
    'course.changed',
    changedTargets(before.course_id, { scope: 'grades', audience: 'both', id: before.id }),
  );
}
