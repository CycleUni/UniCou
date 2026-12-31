/**
 * A student's side of published scores (SDD §22.58.6, §22.58.7): how each question of their own paper was scored, and
 * their appeals about it; and the teaching staff's answers. An answer never changes a score: that is grading's or a
 * correction's work. Nobody but the student and the course's staff reads an appeal.
 */
import { and, asc, desc, eq, sql } from 'drizzle-orm';
import { activities, courseMembers, courses, createDb, responses, runBatch, submissions, users, raw } from '../../db';
import { scoreAppeals, scoreCorrections, scoreVersionRows, scoreVersions } from '../../db/regrade';
import type { Env } from '../../env';
import { examSettingsOf } from '../../durable-objects/live/policies/exam';
import { AppError } from '../../lib/errors';
import { uuidv7 } from '../../lib/ids';
import { POLICY } from '../../lib/policy';
import { DAY, now } from '../../lib/time';
import type { AppealAnswerInput, AppealInput } from '../../schemas/corrections';
import { loadActivity } from '../activities/activities';
import { auditInsert, type RequestMeta } from '../admin/audit';
import { auditWhen } from '../courses/oneWrite';
import { notifyContent } from '../live/liveClient';
import { withStudentTitles } from '../activities/titles';
import { notifyCourseStaff, notifyMany } from '../notify/inbox';
import { staffGradingTarget, studentScoreTargets } from './liveExams';
import { lockExam } from './versions';

type FullActivity = Awaited<ReturnType<typeof loadActivity>>;

/** The student's scores are shown to them, question by question. */
const shownByQuestion = (a: FullActivity) =>
  a.row.kind === 'exam' && a.row.revealed === 1 && a.row.status === 'closed' && examSettingsOf(a.row.settings_json).review !== 'score';

/** A question's score on a paper: its response's, or the free points of an unanswered one. */
const itemScore = (itemId: string, submissionId: string) => sql`COALESCE(
  (SELECT r.score FROM responses r WHERE r.submission_id = ${submissionId} AND r.item_id = ${itemId}),
  (SELECT i.points FROM activity_items i JOIN submissions s ON s.id = ${submissionId}
    WHERE i.id = ${itemId} AND i.full_credit_run = s.run_no
      AND NOT EXISTS (SELECT 1 FROM responses r WHERE r.submission_id = s.id AND r.item_id = i.id)))`;

/** How each question of the student's own paper was scored, what changed in which version, and their appeals. */
export async function myQuestions(env: Env, a: FullActivity, userId: string) {
  const none = { questions: [], appeals_until: null };
  if (!shownByQuestion(a)) return none;
  const r = a.row;
  const db = createDb(env.UNICOU_DB);
  const own = sql`(SELECT s.id FROM submissions s WHERE s.activity_id = ${r.id} AND s.run_no = ${r.run_no}
    AND s.respondent_key = ${`u:${userId}`} AND s.status <> 'in_progress')`;
  const [[paper], answers, versions, appeals] = await runBatch(db, [
    db
      .select({
        id: submissions.id,
        assigned_json: submissions.assignedJson,
        appeals_off: activities.appealsOff,
        first_revealed_at: activities.firstRevealedAt,
        archived_at: courses.archivedAt,
      })
      .from(submissions)
      .innerJoin(activities, eq(activities.id, submissions.activityId))
      .innerJoin(courses, eq(courses.id, activities.courseId))
      .where(eq(submissions.id, own)),
    db
      .select({ item_id: responses.itemId, score: responses.score, graded_at: responses.gradedAt })
      .from(responses)
      .where(eq(responses.submissionId, own)),
    db
      .select({
        at: scoreVersions.createdAt,
        items: scoreVersionRows.items,
        reason: scoreCorrections.reason,
      })
      .from(scoreVersionRows)
      .innerJoin(scoreVersions, eq(scoreVersions.id, scoreVersionRows.versionId))
      .leftJoin(scoreCorrections, eq(scoreCorrections.id, scoreVersions.correctionId))
      .where(eq(scoreVersionRows.submissionId, own))
      .orderBy(asc(scoreVersions.versionNo)),
    db
      .select()
      .from(scoreAppeals)
      .where(and(eq(scoreAppeals.activityId, r.id), eq(scoreAppeals.runNo, r.run_no), eq(scoreAppeals.userId, userId)))
      .orderBy(desc(scoreAppeals.createdAt), desc(scoreAppeals.id)),
  ]);
  if (paper === undefined) return none;
  const published = versions.at(-1)?.at ?? paper.first_revealed_at;
  const until = paper.appeals_off || published === null ? null : published + POLICY.EXAM_APPEAL_DAYS * DAY;
  const writable = paper.archived_at === null && until !== null && now() < until;
  const mine = paper.assigned_json === null ? null : new Set(JSON.parse(paper.assigned_json) as string[]);
  const byItem = new Map(answers.map((x) => [x.item_id, x]));
  const history = versions.map((v) => ({ ...v, items: JSON.parse(v.items) as Record<string, number | null> }));
  const questions = a.items
    .filter((i) => i.draw_group === null || mine === null || mine.has(i.id))
    .map((i) => {
      const x = byItem.get(i.id);
      const full = i.full_credit_run === r.run_no;
      const score = x === undefined ? (full ? i.points : null) : x.score;
      const by: 'full' | 'person' | 'key' | null =
        x !== undefined && x.graded_at !== null ? 'person' : full ? 'full' : x === undefined || x.score === null ? null : 'key';
      const changes = history.slice(1).flatMap((v, k) => {
        const from = history[k]?.items[i.id] ?? null;
        const to = v.items[i.id] ?? null;
        return from === to ? [] : [{ at: v.at, from, to, reason: v.reason }];
      });
      const last = appeals.find((p) => p.itemId === i.id);
      return {
        item_id: i.id,
        score,
        by,
        changes,
        can_appeal: writable && (last === undefined || (last.status !== 'open' && last.scoreAtAnswer !== score)),
        appeal:
          last === undefined
            ? null
            : {
                category: last.category,
                text: last.body,
                status: last.status,
                answer: last.answerBody,
                created_at: last.createdAt,
                answered_at: last.answeredAt,
              },
      };
    });
  return { questions, appeals_until: until };
}

/** POST …/items/{iid}/appeals — one guarded INSERT; the unique index keeps one open appeal per question. */
export async function createAppeal(env: Env, activityId: string, itemId: string, userId: string, input: AppealInput) {
  const a = await loadActivity(env, activityId);
  if (a.row.kind !== 'exam') throw new AppError('exam.errNotExam');
  if (!a.items.some((i) => i.id === itemId)) throw new AppError('common.errNotFound');
  const view = await myQuestions(env, a, userId);
  const q = view.questions.find((x) => x.item_id === itemId);
  if (q?.appeal?.status === 'open') throw new AppError('exam.errAppealPending');
  if (q === undefined || !q.can_appeal) throw new AppError('exam.errAppealUnavailable');
  const r = a.row;
  const id = uuidv7();
  const t = now();
  const db = createDb(env.UNICOU_DB);
  const rows = await db.execute(sql`
      INSERT INTO score_appeals (id, course_id, activity_id, run_no, item_id, submission_id, user_id, category, body, status, created_at)
      SELECT ${id}, a.course_id, a.id, a.run_no, ${itemId}, s.id, ${userId}, ${input.category}, ${input.text}, 'open', ${t}
        FROM activities a JOIN submissions s ON s.activity_id = a.id AND s.run_no = a.run_no AND s.respondent_key = ${`u:${userId}`}
       WHERE a.id = ${activityId} AND a.run_no = ${r.run_no} AND a.status = 'closed' AND a.revealed = 1 AND a.appeals_off = 0
         AND a.deleted_at IS NULL
      ON CONFLICT DO NOTHING
      RETURNING id`);
  // Another send got there first.
  if (rows.length === 0) throw new AppError('exam.errAppealPending');
  // One row per exam and day in each inbox of the teaching staff, without anything of the appeal.
  await notifyCourseStaff(env, r.course_id, {
    kind: 'exam_appeal',
    refId: activityId,
    text: { template: 'exam_appeal', name: r.title },
    dedupeKey: `exam_appeal:${activityId}:${new Date(t + 8 * 3_600_000).toISOString().slice(0, 10)}`,
  });
  await notifyContent(env, r.course_id, 'course.changed', staffGradingTarget(r.course_id, activityId));
  return { id, status: 'open' as const, created_at: t };
}

/** The exam's appeals of the current run, the open ones first (teaching staff). */
export async function listAppeals(env: Env, activityId: string) {
  const a = await loadActivity(env, activityId);
  if (a.row.kind !== 'exam') throw new AppError('exam.errNotExam');
  const p = scoreAppeals;
  const db = createDb(env.UNICOU_DB);
  const [[settings], rows] = await runBatch(db, [
    db.select({ off: activities.appealsOff }).from(activities).where(eq(activities.id, activityId)),
    db
      .select({
        id: p.id,
        item_id: p.itemId,
        user_id: p.userId,
        display_name: users.displayName,
        student_no: courseMembers.studentNo,
        seat_no: courseMembers.seatNo,
        category: p.category,
        text: p.body,
        status: p.status,
        answer: p.answerBody,
        answered_by_name: sql<string | null>`(SELECT u.display_name FROM users u WHERE u.id = ${p.answeredBy})`,
        created_at: p.createdAt,
        answered_at: p.answeredAt,
      })
      .from(p)
      .leftJoin(users, eq(users.id, p.userId))
      .leftJoin(courseMembers, and(eq(courseMembers.courseId, p.courseId), eq(courseMembers.userId, p.userId)))
      .where(and(eq(p.activityId, activityId), eq(p.runNo, a.row.run_no)))
      .orderBy(sql`(${p.status} <> 'open')`, asc(p.createdAt), asc(p.id)),
  ]);
  return {
    enabled: settings?.off !== true,
    results: rows.map((x) => ({
      ...x,
      display_name: x.display_name ?? '',
      item_no: a.items.findIndex((i) => i.id === x.item_id) + 1,
    })),
  };
}

/** PATCH …/appeals/{id} — answered once; the score stays as it is. */
export async function answerAppeal(
  env: Env,
  activityId: string,
  appealId: string,
  input: AppealAnswerInput,
  actorId: string,
  meta: RequestMeta,
) {
  const a = await loadActivity(env, activityId);
  const p = scoreAppeals;
  const db = createDb(env.UNICOU_DB);
  const [found] = await db
    .select({ user_id: p.userId, item_id: p.itemId, submission_id: p.submissionId })
    .from(p)
    .where(and(eq(p.id, appealId), eq(p.activityId, activityId)));
  if (found === undefined) throw new AppError('common.errNotFound');
  const t = now();
  const written = await db
    .update(p)
    .set({
      status: input.decision,
      answerBody: input.text === '' ? null : input.text,
      answeredBy: actorId,
      answeredAt: t,
      scoreAtAnswer: itemScore(found.item_id, found.submission_id),
    })
    .where(and(eq(p.id, appealId), eq(p.status, 'open')))
    .returning({ id: p.id });
  if (written.length === 0) throw new AppError('exam.errAppealAnswered');
  const r = a.row;
  await auditInsert(db, {
    actorId,
    courseId: r.course_id,
    action: 'exam.appeal_answer',
    targetType: 'activity',
    targetId: activityId,
    details: { appeal_id: appealId, item_id: found.item_id, user_id: found.user_id, decision: input.decision },
    ...meta,
  });
  const title = (await withStudentTitles(db, [r]))[0]?.title ?? r.title;
  await notifyMany(env, [found.user_id], {
    kind: 'exam_appeal_answered',
    courseId: r.course_id,
    refId: activityId,
    text: { template: 'exam_appeal_answered', name: title },
    dedupeKey: `exam_appeal_answered:${appealId}`,
  });
  await notifyContent(env, r.course_id, 'course.changed', [
    ...staffGradingTarget(r.course_id, activityId),
    ...studentScoreTargets(r.course_id, activityId, r.revealed === 1, [found.user_id]),
  ]);
  return { id: appealId, status: input.decision, answered_at: t };
}

/** PUT …/appeal-settings: audited only when the value changes. */
export async function setAppeals(env: Env, activityId: string, enabled: boolean, actorId: string, meta: RequestMeta) {
  const a = await loadActivity(env, activityId);
  if (a.row.kind !== 'exam') throw new AppError('exam.errNotExam');
  const db = createDb(env.UNICOU_DB);
  const off = enabled ? 0 : 1;
  await runBatch(db, [
    // Two sends at once: the second reads after the first one's change and writes no second row.
    lockExam(activityId),
    raw(
      auditWhen(
        {
          actorId,
          courseId: a.row.course_id,
          action: 'exam.appeal_settings',
          targetType: 'activity',
          targetId: activityId,
          details: { enabled },
          ...meta,
        },
        sql`EXISTS (SELECT 1 FROM activities WHERE id = ${activityId} AND appeals_off <> ${off})`,
      ),
    ),
    db.update(activities).set({ appealsOff: !enabled }).where(eq(activities.id, activityId)),
  ]);
  return { enabled };
}
