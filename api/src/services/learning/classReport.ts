/**
 * After-class report and pacing timeline (P2-5, P2-7, SDD §22.52.4), staff only: for one class session, how many took
 * part and got it right, activity by activity in the order they were run, and the misunderstandings that came up most.
 * Plus the learning gain between a pre-test and a post-test. Settled activities only; class totals only, and an
 * anonymous activity with a handful of answers gives no breakdown.
 */
import { and, asc, desc, eq, isNotNull, isNull, sql } from 'drizzle-orm';
import { activities, classSessions, courseMembers, createDb, responses } from '../../db';
import type { Env } from '../../env';
import { AppError } from '../../lib/errors';
import { POLICY } from '../../lib/policy';
import { inList } from '../../lib/sql';
import { countedResponse, countedStudents } from '../roster/counted';
import { misconceptionPicks } from './review';

const ratio = (num: number, den: number): number | null => (den > 0 ? Math.round((num / den) * 10_000) / 10_000 : null);

const settled = (courseId: string) => and(eq(activities.courseId, courseId), eq(activities.status, 'closed'), isNull(activities.deletedAt));

/** The sessions that have something to report, newest first. */
export async function classSessionList(env: Env, courseId: string) {
  const rows = await createDb(env.UNICOU_DB)
    .select({
      id: classSessions.id,
      date: classSessions.date,
      started_at: classSessions.startedAt,
      ended_at: classSessions.endedAt,
      activity_count: sql<number>`COUNT(*)`,
    })
    .from(classSessions)
    .innerJoin(activities, eq(activities.classSessionId, classSessions.id))
    .where(and(eq(classSessions.courseId, courseId), settled(courseId)))
    .groupBy(classSessions.id)
    .orderBy(desc(classSessions.startedAt))
    .limit(POLICY.CLASS_REPORT_SESSIONS_MAX);
  return { items: rows };
}

async function countedCount(env: Env, courseId: string): Promise<number> {
  const [r] = await createDb(env.UNICOU_DB)
    .select({ n: sql<number>`COUNT(*)` })
    .from(courseMembers)
    .where(countedStudents(courseId));
  return r?.n ?? 0;
}

/** The counted answers of these activities' current runs. */
function answersOf(env: Env, courseId: string, activityIds: readonly string[]) {
  return createDb(env.UNICOU_DB)
    .select({
      activity_id: responses.activityId,
      item_id: responses.itemId,
      respondent_key: responses.respondentKey,
      is_correct: sql<number | null>`${responses.isCorrect}`,
    })
    .from(responses)
    .innerJoin(activities, and(eq(activities.id, responses.activityId), eq(activities.runNo, responses.runNo)))
    .where(and(settled(courseId), inList(activities.id, activityIds), countedResponse(courseId, responses.groupId, responses.userId)));
}

export async function classReport(env: Env, courseId: string, sessionId: string) {
  const db = createDb(env.UNICOU_DB);
  const [session] = await db
    .select({ id: classSessions.id, date: classSessions.date, started_at: classSessions.startedAt, ended_at: classSessions.endedAt })
    .from(classSessions)
    .where(and(eq(classSessions.id, sessionId), eq(classSessions.courseId, courseId)));
  if (session === undefined) throw new AppError('common.errNotFound');
  const acts = await db
    .select({
      id: activities.id,
      title: activities.title,
      kind: activities.kind,
      anonymous: activities.anonymous,
      answer_mode: activities.answerMode,
      opened_at: activities.openedAt,
      closed_at: activities.closedAt,
    })
    .from(activities)
    .where(and(settled(courseId), eq(activities.classSessionId, sessionId), isNotNull(activities.openedAt)))
    .orderBy(asc(activities.openedAt), asc(activities.id));
  const [students, answers] = await Promise.all([
    countedCount(env, courseId),
    answersOf(
      env,
      courseId,
      acts.map((a) => a.id),
    ),
  ]);

  const byActivity = new Map<string, typeof answers>();
  for (const r of answers) byActivity.set(r.activity_id, [...(byActivity.get(r.activity_id) ?? []), r]);
  const participants = new Set<string>();
  let keyed = 0;
  let correct = 0;
  /** Activities whose breakdown may be shown. */
  const open: string[] = [];

  const timeline = acts.map((a) => {
    const rows = byActivity.get(a.id) ?? [];
    const answered = new Set(rows.map((r) => r.respondent_key)).size;
    const suppressed = a.anonymous && answered < POLICY.LEARNING_ANONYMOUS_MIN;
    const judged = rows.filter((r) => r.is_correct !== null);
    const right = judged.filter((r) => r.is_correct === 1).length;
    const individual = a.answer_mode === 'individual';
    if (!suppressed) {
      keyed += judged.length;
      correct += right;
      open.push(a.id);
    }
    // Who took part is only added up over named, individual activities: an anonymous one never says who.
    if (!a.anonymous && individual) for (const r of rows) participants.add(r.respondent_key);
    return {
      activity_id: a.id,
      title: a.title,
      kind: a.kind,
      anonymous: a.anonymous,
      group: !individual,
      opened_at: a.opened_at,
      closed_at: a.closed_at,
      /** Minutes after the session began. */
      minute: Math.max(0, Math.round(((a.opened_at as number) - session.started_at) / 60_000)),
      answered,
      participation_rate: individual ? ratio(answered, students) : null,
      correct_rate: suppressed ? null : ratio(right, judged.length),
      suppressed,
    };
  });

  const named = timeline.some((t) => !t.anonymous && !t.group);
  const shown = new Set(open);
  const itemIds = [...new Set(answers.filter((r) => shown.has(r.activity_id) && r.is_correct === 0).map((r) => r.item_id))];
  const totals = new Map<string, number>();
  for (const list of (await misconceptionPicks(env, courseId, itemIds)).values())
    for (const m of list) totals.set(m.label, (totals.get(m.label) ?? 0) + m.picks);

  return {
    session,
    students,
    participants: named ? participants.size : null,
    participation_rate: named ? ratio(participants.size, students) : null,
    correct_rate: ratio(correct, keyed),
    timeline,
    misconceptions: [...totals]
      .map(([label, picks]) => ({ label, picks }))
      .sort((a, b) => b.picks - a.picks || a.label.localeCompare(b.label))
      .slice(0, POLICY.CLASS_REPORT_MISCONCEPTIONS_MAX),
  };
}

/**
 * 前後測: two settled activities of the course, compared over the students who answered both. Each student's score is
 * the share of keyed questions they got right; `gain` is the normalised gain (post − pre) / (1 − pre).
 */
export async function learningGain(env: Env, courseId: string, preId: string, postId: string) {
  const rows = await createDb(env.UNICOU_DB)
    .select({ id: activities.id, title: activities.title, anonymous: activities.anonymous, answer_mode: activities.answerMode })
    .from(activities)
    .where(and(settled(courseId), inList(activities.id, [preId, postId])));
  const pre = rows.find((r) => r.id === preId);
  const post = rows.find((r) => r.id === postId);
  if (pre === undefined || post === undefined || preId === postId) throw new AppError('common.errNotFound');
  const base = { pre: { activity_id: pre.id, title: pre.title }, post: { activity_id: post.id, title: post.title } };
  const none = { matched: null, pre_rate: null, post_rate: null, gain: null };
  // Matching a named answer with an anonymous one would say who gave the anonymous one; groups are not people.
  if (pre.anonymous !== post.anonymous || pre.answer_mode !== 'individual' || post.answer_mode !== 'individual')
    return { ...base, status: 'not_comparable' as const, ...none };
  const answers = await answersOf(env, courseId, [preId, postId]);
  const scores = (id: string) => {
    const tally = new Map<string, { keyed: number; right: number }>();
    for (const r of answers) {
      if (r.activity_id !== id || r.is_correct === null) continue;
      const t = tally.get(r.respondent_key) ?? { keyed: 0, right: 0 };
      t.keyed++;
      t.right += r.is_correct;
      tally.set(r.respondent_key, t);
    }
    return new Map([...tally].map(([k, t]) => [k, t.right / t.keyed]));
  };
  const before = scores(preId);
  const after = scores(postId);
  const both = [...before.keys()].filter((k) => after.has(k));
  if (both.length < POLICY.LEARNING_ANONYMOUS_MIN) return { ...base, status: 'insufficient_data' as const, ...none };
  const mean = (m: Map<string, number>) => both.reduce((s, k) => s + (m.get(k) ?? 0), 0) / both.length;
  const a = mean(before);
  const b = mean(after);
  const round = (x: number) => Math.round(x * 10_000) / 10_000;
  return {
    ...base,
    status: 'ok' as const,
    matched: both.length,
    pre_rate: round(a),
    post_rate: round(b),
    gain: a >= 1 ? null : round((b - a) / (1 - a)),
  };
}
