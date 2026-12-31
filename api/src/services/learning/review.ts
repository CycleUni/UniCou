/**
 * Spaced review of missed questions (P1-4, SDD §22.52). The queue is derived from settled class answers on every
 * read; `review_states` only remembers how far a question has moved since the student reviewed it. Reviewing never
 * touches `responses`, so nothing here changes a mark or a statistic.
 *
 * WHAT MAY BE SHOWN is decided in one place, `eligibleAnswers`: this hands out question text and answer keys, so a
 * question qualifies only when the student could read both on the activity's own page right now, without any device
 * proof. Add a new reason to withhold a question there.
 */
import { countedAnswer, inClosedActivities, keyShown } from '../stats/scope';
import { and, asc, eq, inArray, isNotNull, isNull, sql } from 'drizzle-orm';
import { activities, activityItems, courseMembers, courses, createDb, itemOptions, responses, runBatch, type Database } from '../../db';
import { read, readTogether, type Read } from '../../db/read';
import { reviewStates } from '../../db/review';
import type { Env } from '../../env';
import { choiceCorrectness } from '../../durable-objects/live/policies/acceptAnswer';
import { parseAnswer } from '../../durable-objects/live/units/learning';
import { AppError } from '../../lib/errors';
import { POLICY } from '../../lib/policy';
import { inList, jsonArrayHas } from '../../lib/sql';
import { now } from '../../lib/time';
import { tagsOf } from '../activities/activities';
import { promptCols, studentTitles } from '../activities/titles';
import { countedResponse } from '../roster/counted';
import { tagKey } from '../stats/itemAnalysis';
import { orderSession } from './interleave';
import { afterReview, firstDueAt, firstSchedule, type ReviewReason } from './schedule';

interface Only {
  courseId?: string | undefined;
  itemId?: string;
}

const answerCols = {
  item_id: responses.itemId,
  run_no: activities.runNo,
  answer_json: responses.answerJson,
  is_correct: sql<number>`${responses.isCorrect}`.as('is_correct'),
  submitted_at: responses.submittedAt,
  activity_id: activities.id,
  kind: activities.kind,
  title: activities.title,
  tags_json: activities.tagsJson,
  course_id: courses.id,
  course_title: courses.title,
  type: activityItems.type,
  prompt: activityItems.prompt,
  media_file_id: activityItems.mediaFileId,
};

/**
 * The student's own choice answers that may be shown back with the key:
 *  - the activity's current run, closed and with the answer revealed (so never an exam or question being played, nor
 *    a make-up, which reopens the activity);
 *  - never of an exam that keeps its key or its questions after it (`exam.review`, SDD §22.94);
 *  - answered individually and not anonymously (an anonymous answer is never turned into a per-person list, D-05);
 *  - never from an activity that requires Safe Exam Browser or Take a Test: its page refuses a normal browser even
 *    after it closed (§22.45), and the review must not be a way around that;
 *  - not while the student still has a make-up period of it ahead;
 *  - in a course they are an active student of, which shows itself and its history to students and is not archived.
 */
function eligibleAnswers(db: Database, userId: string, at: number, only: Only = {}) {
  return db
    .select(answerCols)
    .from(responses)
    .innerJoin(activities, and(eq(activities.id, responses.activityId), eq(activities.runNo, responses.runNo)))
    .innerJoin(activityItems, eq(activityItems.id, responses.itemId))
    .innerJoin(courses, eq(courses.id, activities.courseId))
    .innerJoin(
      courseMembers,
      and(
        eq(courseMembers.courseId, courses.id),
        eq(courseMembers.userId, userId),
        eq(courseMembers.courseRole, 'student'),
        eq(courseMembers.status, 'active'),
      ),
    )
    .where(
      and(
        eq(responses.userId, userId),
        sql`${responses.isCorrect} IS NOT NULL`,
        eq(activities.status, 'closed'),
        eq(activities.revealed, true),
        keyShown,
        eq(activities.anonymous, false),
        eq(activities.answerMode, 'individual'),
        isNull(activities.deletedAt),
        inArray(activityItems.type, ['single', 'multi']),
        isNull(courses.deletedAt),
        isNull(courses.archivedAt),
        eq(courses.visibleToStudents, true),
        eq(courses.studentHistoryEnabled, true),
        sql`NOT EXISTS (SELECT 1 FROM seb_settings s WHERE s.activity_id = ${activities.id} AND (s.mode = 'required' OR s.tat_mode = 'required'))`,
        sql`NOT EXISTS (SELECT 1 FROM exam_windows w WHERE w.activity_id = ${activities.id} AND w.run_no = ${activities.runNo} AND w.user_id = ${userId} AND w.makeup_ends_at > ${at})`,
        only.courseId === undefined ? undefined : eq(courses.id, only.courseId),
        only.itemId === undefined ? undefined : eq(responses.itemId, only.itemId),
      ),
    );
}

const answersOf = (db: Database, userId: string, only: Only) =>
  eligibleAnswers(db, userId, now(), only).orderBy(asc(responses.submittedAt), asc(responses.id));
type Answer = Awaited<ReturnType<typeof answersOf>>[number];
interface Standing {
  reason: ReviewReason;
  step: number;
  due_at: number | null;
}
export type ReviewEntry = Answer & Standing;

type State = typeof reviewStates.$inferSelect;
const statesStmt = (db: Database, userId: string) => db.select().from(reviewStates).where(eq(reviewStates.userId, userId));

/** The answers that are in the book, with where each stands (`review_states`, keyed `item:run`). */
function standings(rows: readonly Answer[], stored: readonly State[]): ReviewEntry[] {
  const progress = new Map(stored.map((r) => [`${r.itemId}:${r.runNo}`, { step: r.step, due_at: r.dueAt }]));
  return rows.flatMap((r) => {
    const first = firstSchedule({
      correct: r.is_correct === 1,
      confidence: parseAnswer(r.answer_json).confidence,
      submitted_at: r.submitted_at,
    });
    if (first === null) return [];
    return [{ ...r, ...first, ...progress.get(`${r.item_id}:${r.run_no}`) }];
  });
}

/** Every question in the student's review book; rides the sign-in check (routes/review.ts). */
export function reviewEntriesRead(db: Database, userId: string, only: Only = {}): Read<ReviewEntry[]> {
  return read([answersOf(db, userId, only), statesStmt(db, userId)], ([rows, stored]) => standings(rows, stored));
}

const isDue = (e: Standing, at: number) => e.due_at !== null && e.due_at <= at;

const optionsStmt = (db: Database, itemIds: readonly string[]) =>
  db
    .select({
      id: itemOptions.id,
      item_id: itemOptions.itemId,
      label: itemOptions.label,
      media_file_id: itemOptions.mediaFileId,
      correct: itemOptions.isCorrect,
    })
    .from(itemOptions)
    .where(inList(itemOptions.itemId, itemIds))
    .orderBy(asc(itemOptions.sort), asc(itemOptions.id));

/** The questions to show, with their options; a question without a key cannot be checked and is left out. */
async function present(env: Env, entries: readonly ReviewEntry[]) {
  const db = createDb(env.UNICOU_DB);
  const itemIds = entries.map((e) => e.item_id);
  const acts = [...new Map(entries.map((e) => [e.activity_id, { id: e.activity_id, kind: e.kind, title: e.title }])).values()];
  const examIds = acts.filter((a) => a.kind === 'exam').map((a) => a.id);
  const [optRows, promptRows] =
    itemIds.length === 0
      ? [[], []]
      : examIds.length > 0
        ? await runBatch(db, [
            optionsStmt(db, itemIds),
            db.select(promptCols).from(activityItems).where(inList(activityItems.activityId, examIds)),
          ])
        : [await optionsStmt(db, itemIds), []];
  const options = new Map<string, typeof optRows>();
  for (const r of optRows) options.set(r.item_id, [...(options.get(r.item_id) ?? []), r]);
  const titles = new Map(studentTitles(acts, promptRows, 'zh-TW').map((a) => [a.id, a.title]));
  return entries.flatMap((e) => {
    const own = options.get(e.item_id) ?? [];
    if (!own.some((o) => o.correct)) return [];
    return [
      {
        entry: e,
        options: own,
        question: {
          item_id: e.item_id,
          activity_id: e.activity_id,
          activity_title: titles.get(e.activity_id) ?? '',
          course_id: e.course_id,
          course_title: e.course_title,
          type: e.type,
          prompt: e.prompt,
          media_file_id: e.media_file_id,
          reason: e.reason,
          due_at: e.due_at,
        },
      },
    ];
  });
}

function reviewCountsOf(all: readonly ReviewEntry[], at: number) {
  const due = all.filter((e) => isDue(e, at));
  const later = all.flatMap((e) => (e.due_at !== null && e.due_at > at ? [e.due_at] : []));
  return {
    due,
    counts: {
      due_count: due.length,
      scheduled_count: later.length,
      learned_count: all.filter((e) => e.due_at === null).length,
      next_due_at: later.length === 0 ? null : Math.min(...later),
    },
  };
}

/**
 * Only the counts of the review queue: what Home's card and the daily reminder say. The same as `reviewCountsOf(standings(…))`, but
 * counted in the database: the answer is one row, however long the student's history is.
 */
export function reviewCountsRead(db: Database, userId: string) {
  const at = now();
  // Postgres reads only the columns named below, so this is all that leaves out the questions.
  const answers = eligibleAnswers(db, userId, at).as('answers');
  const first = firstDueAt({ correct: answers.is_correct, answerJson: answers.answer_json, submittedAt: answers.submitted_at });
  const progress = and(eq(reviewStates.userId, userId), eq(reviewStates.itemId, answers.item_id), eq(reviewStates.runNo, answers.run_no));
  const standing = db
    .select({
      // A stored due date of NULL is an answer of its own (learned), so the row decides and not the value.
      due_at: sql<number | null>`CASE WHEN ${reviewStates.userId} IS NULL THEN ${first} ELSE ${reviewStates.dueAt} END`.as('due_at'),
    })
    .from(answers)
    .leftJoin(reviewStates, progress)
    .where(isNotNull(first))
    .as('standing');
  const counts = db
    .select({
      due_count: sql<number>`COUNT(*) FILTER (WHERE ${standing.due_at} <= ${at})`,
      scheduled_count: sql<number>`COUNT(*) FILTER (WHERE ${standing.due_at} > ${at})`,
      learned_count: sql<number>`COUNT(*) FILTER (WHERE ${standing.due_at} IS NULL)`,
      next_due_at: sql<number | null>`MIN(${standing.due_at}) FILTER (WHERE ${standing.due_at} > ${at})`,
    })
    .from(standing);
  return read([counts], ([[row]]) => row ?? { due_count: 0, scheduled_count: 0, learned_count: 0, next_due_at: null });
}

/** A review session: what is due now, without any key. */
export async function reviewQueue(env: Env, all: readonly ReviewEntry[]) {
  const at = now();
  const { due: dueAll, counts } = reviewCountsOf(all, at);
  const due = dueAll.sort((a, b) => (a.due_at ?? 0) - (b.due_at ?? 0));
  // Which questions come is decided by how overdue they are; the order within the session by their concepts (P2-18).
  const session = orderSession(due.slice(0, POLICY.REVIEW_SESSION_MAX).map((e) => ({ ...e, tags: tagsOf(e.tags_json) })));
  const shown = await present(env, session);
  return {
    ...counts,
    items: shown.map(({ question, options }) => ({
      ...question,
      options: options.map((o) => ({ id: o.id, label: o.label, media_file_id: o.media_file_id })),
    })),
  };
}

/** Wrong-answer book: every question in the book with the original answer and the key, newest first. */
export async function reviewBook(env: Env, all: readonly ReviewEntry[]) {
  const shown = await present(env, [...all].reverse().slice(0, POLICY.REVIEW_BOOK_MAX));
  return {
    total: all.length,
    items: shown.map(({ entry, question, options }) => ({
      ...question,
      step: entry.step,
      answered_at: entry.submitted_at,
      my_option_ids: parseAnswer(entry.answer_json).options ?? [],
      my_correct: entry.is_correct === 1,
      options: options.map((o) => ({ id: o.id, label: o.label, media_file_id: o.media_file_id, is_correct: o.correct })),
    })),
  };
}

/** The question [itemId] of the caller's book with its options; rides the sign-in check. */
export function reviewItemRead(db: Database, userId: string, itemId: string) {
  return readTogether({
    entries: reviewEntriesRead(db, userId, { itemId }),
    options: read([optionsStmt(db, [itemId])], ([rows]) => rows),
  });
}
type ReviewItem = ReturnType<ReturnType<typeof reviewItemRead>['of']>;

/** One review answer: feedback at once, and the next date. Only a question that is due can be answered. */
export async function answerReview(env: Env, userId: string, itemId: string, chosen: readonly string[], found: ReviewItem) {
  const at = now();
  const [entry] = found.entries;
  if (entry === undefined) throw new AppError('common.errNotFound');
  if (!isDue(entry, at)) throw new AppError('review.errNotDue');
  const { options } = found;
  const key = options.filter((o) => o.correct).map((o) => o.id);
  if (key.length === 0) throw new AppError('common.errNotFound');
  const picked = [...new Set(chosen)];
  if (picked.some((id) => !options.some((o) => o.id === id)) || (entry.type === 'single' && picked.length > 1))
    throw new AppError('live.errInvalidAnswer');
  const correct = choiceCorrectness(picked, key, entry.type === 'single') === 1;
  const next = afterReview(entry.step, correct, at);
  const row = { runNo: entry.run_no, step: next.step, dueAt: next.due_at, reviewedAt: at };
  // A second tap (or another device) finds the date already moved and changes nothing.
  const written = await createDb(env.UNICOU_DB)
    .insert(reviewStates)
    .values({ userId, itemId, ...row })
    .onConflictDoUpdate({
      target: [reviewStates.userId, reviewStates.itemId],
      set: row,
      setWhere: sql`${reviewStates.runNo} <> ${entry.run_no} OR ${reviewStates.dueAt} <= ${at}`,
    })
    .returning({ step: reviewStates.step });
  if (written.length === 0) throw new AppError('review.errNotDue');
  return { correct, correct_option_ids: key, step: next.step, due_at: next.due_at, learned: next.due_at === null };
}

/**
 * Class wrong-answer hotspots (staff): the questions of settled activities the class got wrong most, with the misconception tags
 * behind the wrong picks (§22.41.1). Counts only; a question with too few answers is left out, anonymous or not.
 */
export async function courseHotspots(env: Env, courseId: string) {
  const db = createDb(env.UNICOU_DB);
  const isWrong = sql<number>`SUM(CASE WHEN ${responses.isCorrect} = 0 THEN 1 ELSE 0 END)`;
  // Counted before the question and its activity are looked up, so those are read once per question and not once per answer.
  const tally = db
    .select({
      item_id: responses.itemId,
      activity_id: responses.activityId,
      answered: sql<number>`COUNT(*)`.as('answered'),
      wrong: isWrong.as('wrong'),
    })
    .from(responses)
    .innerJoin(activities, and(eq(activities.id, responses.activityId), eq(activities.runNo, responses.runNo)))
    .where(
      and(
        eq(activities.courseId, courseId),
        eq(activities.status, 'closed'),
        isNull(activities.deletedAt),
        inClosedActivities(responses.activityId, courseId),
        sql`${responses.isCorrect} IS NOT NULL`,
        countedAnswer(courseId, responses.groupId, responses.userId, responses.fromGuest),
      ),
    )
    .groupBy(responses.itemId, responses.activityId)
    .having(sql`COUNT(*) >= ${POLICY.REVIEW_HOTSPOT_MIN_ANSWERS} AND ${isWrong} > 0`)
    .as('tally');
  const rows = await db
    .select({
      item_id: tally.item_id,
      activity_id: tally.activity_id,
      title: activities.title,
      prompt: activityItems.prompt,
      answered: tally.answered,
      wrong: tally.wrong,
    })
    .from(tally)
    .innerJoin(activities, eq(activities.id, tally.activity_id))
    .innerJoin(activityItems, eq(activityItems.id, tally.item_id))
    .where(inArray(activityItems.type, ['single', 'multi']))
    .orderBy(sql`${tally.wrong} * 1.0 / ${tally.answered} DESC`, sql`${tally.answered} DESC`, asc(tally.item_id))
    .limit(POLICY.REVIEW_HOTSPOTS_MAX);
  const tags = await misconceptionPicks(
    env,
    courseId,
    rows.map((r) => r.item_id),
  );
  return {
    items: rows.map((r) => ({
      activity_id: r.activity_id,
      activity_title: r.title,
      item_id: r.item_id,
      prompt: r.prompt,
      answered: r.answered,
      wrong: r.wrong,
      misconceptions: (tags.get(r.item_id) ?? []).slice(0, 3),
    })),
  };
}

/** One row per misconception (spellings merged as in the item health check, §22.41.1), most picked first. */
export function mergeTags(list: readonly { label: string; picks: number }[]) {
  const merged = new Map<string, { label: string; picks: number }>();
  for (const { label, picks } of list) {
    const seen = merged.get(tagKey(label));
    merged.set(tagKey(label), { label: seen?.label ?? label.trim(), picks: (seen?.picks ?? 0) + picks });
  }
  return [...merged.values()].sort((a, b) => b.picks - a.picks || a.label.localeCompare(b.label));
}

/** Per question, the misconception tags the counted wrong answers picked, most picked first. */
export async function misconceptionPicks(env: Env, courseId: string, itemIds: readonly string[]) {
  if (itemIds.length === 0) return new Map<string, { label: string; picks: number }[]>();
  const rows = await createDb(env.UNICOU_DB)
    .select({ item_id: itemOptions.itemId, label: sql<string>`${itemOptions.misconception}`, picks: sql<number>`COUNT(*)` })
    .from(itemOptions)
    .innerJoin(responses, eq(responses.itemId, itemOptions.itemId))
    .innerJoin(activities, and(eq(activities.id, responses.activityId), eq(activities.runNo, responses.runNo)))
    .where(
      and(
        inList(itemOptions.itemId, itemIds),
        eq(itemOptions.isCorrect, false),
        sql`${itemOptions.misconception} IS NOT NULL`,
        eq(responses.isCorrect, false),
        countedResponse(courseId, responses.groupId, responses.userId, responses.fromGuest),
        jsonArrayHas(responses.answerJson, 'options', itemOptions.id),
      ),
    )
    .groupBy(itemOptions.itemId, itemOptions.misconception);
  const out = new Map<string, { label: string; picks: number }[]>();
  for (const r of rows) out.set(r.item_id, mergeTags([...(out.get(r.item_id) ?? []), { label: r.label, picks: r.picks }]));
  return out;
}
