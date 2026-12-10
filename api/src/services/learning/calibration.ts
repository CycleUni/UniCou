/**
 * Confidence calibration across a course (SDD §22.49), over settled answers that carry a confidence level.
 * Staff get class totals only; a student gets their own, and only for questions whose answer has been shown.
 * The review dates come from the spaced-review schedule (schedule.ts, §22.52): one set of (item, due date) pairs, so
 * the review queue and this list never disagree or remind twice.
 */
import { and, asc, eq, isNotNull, isNull, sql } from 'drizzle-orm';
import { activities, activityItems, createDb, itemOptions, responses } from '../../db';
import type { Env } from '../../env';
import { parseAnswer } from '../../durable-objects/live/units/learning';
import { POLICY } from '../../lib/policy';
import { inList, jsonField } from '../../lib/sql';
import { tagsOf } from '../activities/activities';
import { countedResponse } from '../roster/counted';
import { confidenceSummary, quadrantOf, type LearningRow } from './analysis';
import { reviewProgress } from './review';
import { firstSchedule } from './schedule';

async function rowsOf(env: Env, courseId: string, own: string | null) {
  const rows = await createDb(env.UNICOU_DB)
    .select({
      activity_id: responses.activityId,
      item_id: responses.itemId,
      respondent_key: responses.respondentKey,
      answer_json: responses.answerJson,
      is_correct: sql<number | null>`${responses.isCorrect}`,
      submitted_at: responses.submittedAt,
      title: activities.title,
      anonymous: activities.anonymous,
      tags_json: activities.tagsJson,
      closed_at: activities.closedAt,
      run_no: activities.runNo,
    })
    .from(responses)
    .innerJoin(activities, and(eq(activities.id, responses.activityId), eq(activities.runNo, responses.runNo)))
    .where(
      and(
        eq(activities.courseId, courseId),
        eq(activities.status, 'closed'),
        isNull(activities.deletedAt),
        eq(activities.answerMode, 'individual'),
        isNotNull(jsonField(responses.answerJson, 'confidence')),
        countedResponse(courseId, responses.groupId, responses.userId),
        own === null ? undefined : and(eq(responses.userId, own), eq(activities.revealed, true)),
      ),
    )
    .orderBy(asc(activities.closedAt), asc(responses.activityId), asc(responses.id));
  return rows;
}

type Row = Awaited<ReturnType<typeof rowsOf>>[number];

function byItem(rows: readonly Row[]): Row[][] {
  const groups = new Map<string, Row[]>();
  for (const r of rows) {
    const g = groups.get(r.item_id);
    if (g) g.push(r);
    else groups.set(r.item_id, [r]);
  }
  return [...groups.values()];
}

export async function courseCalibration(env: Env, courseId: string) {
  // An anonymous question with a handful of answers is left out altogether.
  const items = byItem(await rowsOf(env, courseId, null)).filter((g) => !g[0]?.anonymous || g.length >= POLICY.LEARNING_ANONYMOUS_MIN);
  const all = items.flat();
  const summary = confidenceSummary(all);
  const flagged = items
    .map((rows) => {
      const keyed = rows.filter((r) => r.is_correct !== null);
      const wrong = keyed.filter((r) => r.is_correct === 0 && parseAnswer(r.answer_json).confidence === 'sure');
      return { rows: keyed, wrong, share: keyed.length === 0 ? 0 : wrong.length / keyed.length };
    })
    .filter((x) => x.rows.length >= POLICY.CALIBRATION_MIN_ANSWERS && x.share >= POLICY.CALIBRATION_OVERCONFIDENT_SHARE)
    .sort((a, b) => b.share - a.share || b.wrong.length - a.wrong.length)
    .slice(0, POLICY.CALIBRATION_ITEMS_MAX);

  const ids = flagged.map((x) => x.rows[0]?.item_id ?? '');
  const db = createDb(env.UNICOU_DB);
  const prompts = new Map(
    ids.length === 0
      ? []
      : (
          await db.select({ id: activityItems.id, prompt: activityItems.prompt }).from(activityItems).where(inList(activityItems.id, ids))
        ).map((i) => [i.id, i.prompt]),
  );
  const options =
    ids.length === 0
      ? []
      : await db
          .select({ id: itemOptions.id, correct: itemOptions.isCorrect, misconception: itemOptions.misconception })
          .from(itemOptions)
          .where(inList(itemOptions.itemId, ids));
  const labels = new Map(options.flatMap((o) => (o.correct || o.misconception === null ? [] : [[o.id, o.misconception] as const])));

  return {
    status: summary.answered < POLICY.CALIBRATION_MIN_ANSWERS ? ('insufficient_data' as const) : ('ok' as const),
    answered: summary.answered,
    respondent_count: new Set(all.map((r) => r.respondent_key)).size,
    levels: summary.levels,
    quadrants: summary.quadrants,
    overconfident: flagged.map(({ rows, wrong, share }) => {
      const first = rows[0] as Row;
      const picked = new Map<string, number>();
      for (const w of wrong)
        for (const id of parseAnswer(w.answer_json).options ?? []) {
          const label = labels.get(id);
          if (label !== undefined) picked.set(label, (picked.get(label) ?? 0) + 1);
        }
      const concepts = [...picked].sort((a, b) => b[1] - a[1]).map(([label]) => label);
      return {
        activity_id: first.activity_id,
        activity_title: first.title,
        item_id: first.item_id,
        prompt: prompts.get(first.item_id) ?? '',
        answered: rows.length,
        sure_wrong: wrong.length,
        share,
        /** The misconception tags behind the confident mistakes (§22.41.1), else the question's tags. */
        concepts: (concepts.length > 0 ? concepts : tagsOf(first.tags_json)).slice(0, 3),
      };
    }),
  };
}

export type ReviewReason = 'sure_wrong' | 'unsure_correct';

/** What a student should look at again: confident mistakes and doubted right answers, dated by the shared schedule. */
export function reviewOf(r: LearningRow & { submitted_at: number }): { reason: ReviewReason; due_at: number } | null {
  const c = parseAnswer(r.answer_json).confidence;
  if (c === undefined || r.is_correct === null) return null;
  const q = quadrantOf(c, r.is_correct === 1);
  if (q !== 'sure_wrong' && q !== 'unsure_correct') return null;
  const first = firstSchedule({ correct: r.is_correct === 1, confidence: c, submitted_at: r.submitted_at });
  return first === null ? null : { reason: q, due_at: first.due_at };
}

/** `history` off (the course hides past activities from students) → nothing. */
export async function myCalibration(env: Env, courseId: string, userId: string, history: boolean) {
  const [rows, progress] = await Promise.all([
    history ? rowsOf(env, courseId, userId) : [],
    // Reviewed since (§22.52): the list shows the queue's date, and drops what has been learned.
    reviewProgress(env, userId),
  ]);
  const summary = confidenceSummary(rows);
  const perActivity = new Map<string, Row[]>();
  for (const r of rows) perActivity.set(r.activity_id, [...(perActivity.get(r.activity_id) ?? []), r]);
  return {
    available: history,
    answered: summary.answered,
    levels: summary.levels,
    quadrants: summary.quadrants,
    trend: [...perActivity.values()].map((g) => {
      const first = g[0] as Row;
      return { activity_id: first.activity_id, activity_title: first.title, closed_at: first.closed_at, ...confidenceSummary(g).quadrants };
    }),
    /** Titles only: the questions are read through the activity, which applies its own access rules (SEB included). */
    reviews: rows
      .flatMap((r) => {
        const review = reviewOf(r);
        if (review === null) return [];
        const moved = progress.get(`${r.item_id}:${r.run_no}`);
        const due_at = moved === undefined ? review.due_at : moved.due_at;
        return due_at === null ? [] : [{ activity_id: r.activity_id, activity_title: r.title, item_id: r.item_id, ...review, due_at }];
      })
      .sort((a, b) => a.due_at - b.due_at),
  };
}
