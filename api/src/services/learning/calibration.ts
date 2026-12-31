/**
 * Confidence calibration across a course (SDD §22.49), over settled answers that carry a confidence level.
 * Staff get class totals only; a student gets their own, and only for questions whose answer has been shown.
 * The review list is the spaced-review queue's (review.ts, §22.52), so the two never disagree or remind twice.
 */
import { and, asc, eq, isNotNull, isNull, sql } from 'drizzle-orm';
import { activities, activityItems, createDb, type Database, itemOptions, responses, runBatch } from '../../db';
import { read, readTogether, runRead } from '../../db/read';
import type { Env } from '../../env';
import { parseAnswer } from '../../durable-objects/live/units/learning';
import { POLICY } from '../../lib/policy';
import { inList, jsonFieldOfTyped } from '../../lib/sql';
import { tagsOf } from '../activities/activities';
import { countedAnswer, inClosedActivities, keyShown } from '../stats/scope';
import { activityLearning } from '../../db/learning';
import { confidenceSummary } from './analysis';
import { reviewEntriesRead } from './review';

function answersRead(db: Database, courseId: string, own: string | null) {
  const rows = db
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
    })
    .from(responses)
    .innerJoin(activities, and(eq(activities.id, responses.activityId), eq(activities.runNo, responses.runNo)))
    .innerJoin(activityLearning, and(eq(activityLearning.activityId, activities.id), eq(activityLearning.confidence, true)))
    .where(
      and(
        eq(activities.courseId, courseId),
        eq(activities.status, 'closed'),
        isNull(activities.deletedAt),
        eq(activities.answerMode, 'individual'),
        isNotNull(jsonFieldOfTyped(responses.answerJson, 'confidence')),
        countedAnswer(courseId, responses.groupId, responses.userId, responses.fromGuest),
        own === null
          ? inClosedActivities(responses.activityId, courseId)
          : and(eq(responses.userId, own), eq(activities.revealed, true), keyShown),
      ),
    )
    .orderBy(asc(activities.closedAt), asc(responses.activityId), asc(responses.id));
  return read([rows], ([list]) => list);
}

type Row = ReturnType<ReturnType<typeof answersRead>['of']>[number];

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
  const db = createDb(env.UNICOU_DB);
  // An anonymous question with a handful of answers is left out altogether.
  const items = byItem(await runRead(db, answersRead(db, courseId, null))).filter(
    (g) => !g[0]?.anonymous || g.length >= POLICY.LEARNING_ANONYMOUS_MIN,
  );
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
  const [questions, options] =
    ids.length === 0
      ? [[], []]
      : await runBatch(db, [
          db.select({ id: activityItems.id, prompt: activityItems.prompt }).from(activityItems).where(inList(activityItems.id, ids)),
          db
            .select({ id: itemOptions.id, correct: itemOptions.isCorrect, misconception: itemOptions.misconception })
            .from(itemOptions)
            .where(inList(itemOptions.itemId, ids)),
        ]);
  const prompts = new Map(questions.map((i) => [i.id, i.prompt]));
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

/** `history` off (the course hides past activities from students) → nothing. */
export async function myCalibration(env: Env, courseId: string, userId: string, history: boolean) {
  const db = createDb(env.UNICOU_DB);
  const { rows, entries } = await runRead(
    db,
    readTogether({
      rows: history ? answersRead(db, courseId, userId) : read([], (): Row[] => []),
      // The review queue's own list (§22.52.1): same questions, same dates, same rules about what may be listed.
      entries: reviewEntriesRead(db, userId, { courseId }),
    }),
  );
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
    /** Confident mistakes and doubted right answers still to be reviewed. Titles only. */
    reviews: entries
      .flatMap((e) =>
        e.due_at === null || e.reason === 'wrong'
          ? []
          : [{ activity_id: e.activity_id, activity_title: e.title, item_id: e.item_id, reason: e.reason, due_at: e.due_at }],
      )
      .sort((a, b) => a.due_at - b.due_at),
  };
}
