/**
 * The decision card (SDD §22.57.2; P1-30): when a teacher stops a choice question, one suggestion with its reason, the
 * three things to do about it, and — for the verification question — whether the wrong idea is gone. The rules are in
 * decision.ts; this file reads the class totals, keeps the record and runs the existing action. Nothing here is on the
 * answering path, and nothing names a student.
 */
import { and, asc, desc, eq, inArray, isNull, ne } from 'drizzle-orm';
import { activities, activityItems, createDb, itemOptions, runBatch, type Database } from '../../db';
import { decisionCards } from '../../db/learning';
import type { Env } from '../../env';
import { parseAnswer } from '../../durable-objects/live/units/learning';
import { AppError } from '../../lib/errors';
import { POLICY } from '../../lib/policy';
import { now } from '../../lib/time';
import type { DecisionAction, OVERRIDE_REASONS } from '../../schemas/learning';
import { isLive, type FullActivity } from '../activities/activities';
import { closeActivity, patchLive } from '../activities/live';
import { liveStub, unwrap } from '../live/liveClient';
import { activeStudentCount } from '../roster/members';
import { tagKey } from '../stats/itemAnalysis';
import { decide, GLOBAL_V1, repairVerdict, SHADOW_EXPLORE, SHADOW_STRICT, type Recommendation } from './decision';
import { hasKey, pushTransfer, runAnswers, runRound, settingsRow, supported, transferOf } from './learning';

export const decisionCardsEnabled = (env: Env) => env.DECISION_CARD_ENABLED === '1';
export function requireDecisionCards(env: Env): void {
  if (!decisionCardsEnabled(env)) throw new AppError('common.errNotFound');
}

/** The seconds of discussion the card's button starts. */
const DISCUSSION_SEC = 90;
const SUGGESTIONS_MAX = 5;

type CardRow = typeof decisionCards.$inferSelect;
/** The action the suggestion stands for; none for `insufficient`. */
const actionFor: Record<Recommendation, DecisionAction | null> = {
  advance: 'advance',
  discuss: 'discuss',
  reteach: 'verify',
  insufficient: null,
};

const sameCard = (c: CardRow) =>
  and(
    eq(decisionCards.activityId, c.activityId),
    eq(decisionCards.runNo, c.runNo),
    eq(decisionCards.openedAt, c.openedAt),
    eq(decisionCards.round, c.round),
  );
const share = (n: number, of: number) => (of === 0 ? null : n / of);
const played = (status: string) => status !== 'draft' && status !== 'ready' && status !== 'scheduled';

/** The current run's votes on the question's one item. */
async function tally(env: Env, a: FullActivity) {
  const item = a.items[0];
  if (item === undefined) throw new AppError('learning.errNotSupported');
  const { rows, twoRound } = await runAnswers(env, a);
  const answers = rows.map((r) => ({ ...parseAnswer(r.answer_json), correct: r.is_correct === 1 }));
  const options = item.options.map((o) => ({
    id: o.id,
    correct: o.is_correct === 1,
    misconception: o.misconception,
    count: answers.filter((x) => x.options?.includes(o.id)).length,
  }));
  const withConfidence = answers.filter((x) => x.confidence !== undefined);
  return {
    item,
    answers,
    options,
    answered: answers.length,
    correct: answers.filter((x) => x.correct).length,
    sureWrong: withConfidence.length === 0 ? null : withConfidence.filter((x) => x.confidence === 'sure' && !x.correct).length,
    secondRound: twoRound !== null || answers.some((x) => x.first !== undefined),
  };
}

/** The card of the question as it is up now: a re-open keeps the run number, so it is told apart by when it opened. */
const latestCardStmt = (db: Database, a: FullActivity) =>
  db
    .select()
    .from(decisionCards)
    .where(
      and(eq(decisionCards.activityId, a.row.id), eq(decisionCards.runNo, a.row.run_no), eq(decisionCards.openedAt, a.row.opened_at ?? 0)),
    )
    .orderBy(desc(decisionCards.round))
    .limit(1);

async function latestCard(env: Env, a: FullActivity): Promise<CardRow | null> {
  const [row] = await latestCardStmt(createDb(env.UNICOU_DB), a);
  return row ?? null;
}

/** The card whose verification question this run is. */
const verifiesStmt = (db: Database, a: FullActivity) =>
  db
    .select()
    .from(decisionCards)
    .where(and(eq(decisionCards.verifyActivityId, a.row.id), eq(decisionCards.verifyRunNo, a.row.run_no)))
    .orderBy(desc(decisionCards.actedAt))
    .limit(1);

/** Computes the card of the current run and writes it down; asking again recomputes it unless it was acted on. */
async function computeCard(env: Env, a: FullActivity): Promise<CardRow> {
  const r = a.row;
  const t = await tally(env, a);
  const round = t.secondRound ? 2 : 1;
  const db = createDb(env.UNICOU_DB);
  const existing = await latestCard(env, a);
  if (existing !== null && existing.round === round && existing.teacherAction !== null) return existing;
  const [joined, roster] = await Promise.all([
    liveStub(env, r.course_id).readJoined({ courseId: r.course_id, activityId: r.id, runNo: r.run_no }),
    activeStudentCount(env, r.course_id),
  ]);
  // Not noted (the question ended before the switch was on): the whole class is the careful denominator.
  const eligible = Math.max(joined ?? roster, t.answered);
  const input = { eligible, answered: t.answered, correct: t.correct, options: t.options };
  const d = decide(input, GLOBAL_V1);
  const distractor = d.distractor?.count ?? 0;
  const values = {
    activityId: r.id,
    runNo: r.run_no,
    openedAt: r.opened_at ?? 0,
    round,
    sessionId: r.class_session_id,
    questionId: t.item.id,
    closedAt: now(),
    thresholdsVersion: GLOBAL_V1.version,
    presetId: 'global',
    nEligible: eligible,
    nRoster: roster,
    nAnswered: t.answered,
    nCorrect: t.correct,
    correctRate: share(t.correct, t.answered),
    correctRateRoster: share(t.correct, roster),
    maxDistractorOptionId: d.distractor?.option_id ?? null,
    maxDistractorRateAnswered: d.distractor === null ? null : share(distractor, t.answered),
    maxDistractorRateRoster: d.distractor === null ? null : share(distractor, roster),
    nonresponseRate: share(eligible - t.answered, eligible),
    sureWrong: t.sureWrong,
    confidence: d.confidence,
    recommendationGlobal: d.recommendation,
    recommendationShadowExplore: decide(input, SHADOW_EXPLORE).recommendation,
    recommendationShadowStrict: decide(input, SHADOW_STRICT).recommendation,
    recommendationEffective: d.recommendation,
  };
  const [row] = await db
    .insert(decisionCards)
    .values(values)
    .onConflictDoUpdate({
      target: [decisionCards.activityId, decisionCards.runNo, decisionCards.openedAt, decisionCards.round],
      set: values,
    })
    .returning();
  if (row === undefined) throw new AppError('common.errInternal');
  return row;
}

/** Why "discuss" or "verify" cannot be pressed, so the App can say so. */
async function actionsFor(env: Env, a: FullActivity, row: CardRow) {
  const target = await transferOf(env, a, (await settingsRow(env, a.row.id))?.transferActivityId ?? null);
  return {
    discuss: a.row.status === 'open' && row.round === 1,
    verify:
      target !== null && (target.row.status === 'ready' || target.row.status === 'open')
        ? { activity_id: target.row.id, title: target.row.title }
        : null,
  };
}

async function cardJson(env: Env, a: FullActivity, row: CardRow) {
  // Too few answers on an anonymous question: no breakdown (as in §22.49.7).
  const suppressed = a.row.anonymous === 1 && row.nAnswered < POLICY.LEARNING_ANONYMOUS_MIN;
  const clustered =
    row.maxDistractorRateAnswered !== null &&
    Math.round(row.maxDistractorRateAnswered * row.nAnswered) * 100 >= row.nAnswered * GLOBAL_V1.cluster;
  return {
    round: row.round,
    thresholds_version: row.thresholdsVersion,
    recommendation: row.recommendationEffective as Recommendation,
    confidence: row.confidence,
    low_participation: row.nonresponseRate !== null && Math.round(row.nonresponseRate * row.nEligible) * 100 > row.nEligible * 20,
    joined: row.nEligible,
    answered: row.nAnswered,
    suppressed,
    correct_rate: suppressed ? null : row.correctRate,
    nonresponse_rate: row.nonresponseRate,
    distractor:
      suppressed || row.maxDistractorOptionId === null
        ? null
        : { option_id: row.maxDistractorOptionId, rate: row.maxDistractorRateAnswered, clustered },
    sure_wrong: suppressed ? null : row.sureWrong,
    teacher_action: row.teacherAction,
    chosen_action: row.teacherChosenAction,
    override_reason: row.overrideReason,
    actions: await actionsFor(env, a, row),
  };
}

/** For a verification question: did it repair the idea? Computed once the question has closed, then kept. */
async function repairOf(env: Env, a: FullActivity, row: CardRow | undefined) {
  if (row === undefined) return null;
  const db = createDb(env.UNICOU_DB);
  const source = { source_activity_id: row.activityId };
  if (isLive(a.row.status) || !played(a.row.status)) return { ...source, verdict: null };
  const t = await tally(env, a);
  // The label of the option that drew the class on the first question, found again among this one's wrong options.
  const labels = await db
    .select({ id: itemOptions.id, misconception: itemOptions.misconception })
    .from(itemOptions)
    .innerJoin(activityItems, eq(activityItems.id, itemOptions.itemId))
    .where(eq(activityItems.activityId, row.activityId));
  const label = labels.find((o) => o.id === row.maxDistractorOptionId)?.misconception;
  const same = label ? t.options.filter((o) => !o.correct && o.misconception && tagKey(o.misconception) === tagKey(label)) : [];
  const ids = new Set(same.map((o) => o.id));
  let cluster: number | null = null;
  if (ids.size > 0) cluster = t.answers.filter((x) => x.options?.some((o) => ids.has(o))).length;
  const verdict = repairVerdict(t.answered, t.correct, cluster);
  await db
    .update(decisionCards)
    .set({
      repairAnswered: t.answered,
      repairCorrectRate: share(t.correct, t.answered),
      repairClusterRate: cluster === null ? null : share(cluster, t.answered),
      repairVerdict: verdict,
      verifiedAt: row.verifiedAt ?? now(),
    })
    .where(sameCard(row));
  const suppressed = a.row.anonymous === 1 && t.answered < POLICY.LEARNING_ANONYMOUS_MIN;
  return {
    ...source,
    verdict,
    answered: t.answered,
    correct_rate: suppressed ? null : share(t.correct, t.answered),
    /** null = it cannot be told apart; the verdict rests on the share right alone. */
    cluster_rate: suppressed || cluster === null ? null : share(cluster, t.answered),
  };
}

export async function viewDecision(env: Env, a: FullActivity) {
  const db = createDb(env.UNICOU_DB);
  const [[row], [verifies]] = await runBatch(db, [latestCardStmt(db, a), verifiesStmt(db, a)]);
  return { card: row === undefined ? null : await cardJson(env, a, row), repair: await repairOf(env, a, verifies) };
}

/** "Stop and show me": a question still taking answers is held (not ended), then the card is computed. */
export async function takeDecision(env: Env, a: FullActivity) {
  const r = a.row;
  const { id } = r;
  if (!supported(a) || !hasKey(a)) throw new AppError('learning.errNotSupported');
  if (!played(r.status)) throw new AppError('live.errClosed');
  if (r.status === 'open') {
    unwrap(await liveStub(env, r.course_id).holdForDecision({ courseId: r.course_id, activityId: id }));
    // The countdown is gone; D1 readers must not show it.
    await createDb(env.UNICOU_DB)
      .update(activities)
      .set({ endsAt: null, updatedAt: now() })
      .where(and(eq(activities.id, id), eq(activities.status, 'open')));
  }
  const row = await computeCard(env, a);
  const [verifies] = await verifiesStmt(createDb(env.UNICOU_DB), a);
  return { card: await cardJson(env, a, row), repair: await repairOf(env, a, verifies) };
}

/** Runs what the teacher chose through the same paths as the console's own buttons, then writes it down. */
export async function actOnDecision(env: Env, a: FullActivity, action: DecisionAction) {
  const { id } = a.row;
  const row = await latestCard(env, a);
  if (row === null || row.teacherAction !== null) throw new AppError('learning.errNoCard');
  const open = a.row.status === 'open';
  let verify: { activityId: string; runNo: number } | null = null;
  if (action === 'discuss') {
    if (!open || row.round !== 1) throw new AppError('live.errClosed');
    await runRound(env, a, { action: 'discuss', discussion_sec: DISCUSSION_SEC });
  } else if (action === 'verify') {
    const opened = await pushTransfer(env, a);
    verify = { activityId: opened.activity_id, runNo: opened.run_no };
  } else if (action === 'advance') {
    await patchLive(env, id, { revealed: true }, a);
    if (open) await closeActivity(env, id, {}, a.row);
  } else if (open) {
    await closeActivity(env, id, {}, a.row);
  }
  await createDb(env.UNICOU_DB)
    .update(decisionCards)
    .set({
      teacherAction:
        action === 'ignore' ? 'ignored' : action === actionFor[row.recommendationEffective as Recommendation] ? 'accepted' : 'changed',
      teacherChosenAction: action === 'ignore' ? null : action,
      actedAt: now(),
      verifyActivityId: verify?.activityId ?? null,
      verifyRunNo: verify?.runNo ?? null,
    })
    .where(sameCard(row));
  return { action, verify_activity_id: verify?.activityId ?? null };
}

export async function saveOverrideReason(env: Env, a: FullActivity, reason: (typeof OVERRIDE_REASONS)[number]) {
  const row = await latestCard(env, a);
  if (row === null || row.teacherAction !== 'changed') throw new AppError('learning.errNoCard');
  await createDb(env.UNICOU_DB).update(decisionCards).set({ overrideReason: reason }).where(sameCard(row));
  return { reason };
}

/**
 * Ready questions that could verify this one, best first: those whose wrong options carry the same misconception
 * labels, then shared question tags, then the same folder.
 */
export async function transferSuggestions(env: Env, a: FullActivity) {
  const { id } = a.row;
  if (!supported(a) || !hasKey(a)) return { suggestions: [] };
  const db = createDb(env.UNICOU_DB);
  const candidates = await db
    .select({ id: activities.id, title: activities.title, folderId: activities.folderId, tagsJson: activities.tagsJson })
    .from(activities)
    .where(
      and(
        eq(activities.courseId, a.row.course_id),
        eq(activities.status, 'ready'),
        eq(activities.answerMode, 'individual'),
        eq(activities.anonymous, a.row.anonymous === 1),
        inArray(activities.kind, ['question', 'quick']),
        isNull(activities.deletedAt),
        ne(activities.id, id),
      ),
    )
    .orderBy(desc(activities.createdAt))
    .limit(POLICY.DECISION_SUGGEST_SCAN);
  if (candidates.length === 0) return { suggestions: [] };
  const rows = await db
    .select({
      activityId: activityItems.activityId,
      itemId: activityItems.id,
      type: activityItems.type,
      requireImage: activityItems.requireImage,
      correct: itemOptions.isCorrect,
      misconception: itemOptions.misconception,
    })
    .from(activityItems)
    .innerJoin(itemOptions, eq(itemOptions.itemId, activityItems.id))
    .where(
      inArray(
        activityItems.activityId,
        candidates.map((c) => c.id),
      ),
    )
    .orderBy(asc(activityItems.sort));
  const tags = (json: string | null | undefined) => new Set((json ? (JSON.parse(json) as string[]) : []).map(tagKey));
  const ownTags = tags(a.row.tags_json);
  const ideas = new Set(a.items[0]?.options.flatMap((o) => (o.is_correct !== 1 && o.misconception ? [tagKey(o.misconception)] : [])));
  const suggestions = candidates.flatMap((c) => {
    const options = rows.filter((x) => x.activityId === c.id);
    const first = options[0];
    // The same shape the transfer link accepts: one choice item, with a key.
    if (
      first === undefined ||
      options.some((x) => x.itemId !== first.itemId) ||
      (first.type !== 'single' && first.type !== 'multi') ||
      first.requireImage ||
      !options.some((x) => x.correct)
    )
      return [];
    const sharedIdeas = new Set(options.flatMap((x) => (!x.correct && x.misconception ? [tagKey(x.misconception)] : [])));
    return [
      {
        activity_id: c.id,
        title: c.title,
        shared_misconceptions: [...sharedIdeas].filter((i) => ideas.has(i)).length,
        shared_tags: [...tags(c.tagsJson)].filter((t) => ownTags.has(t)).length,
        same_folder: a.row.folder_id !== null && c.folderId === a.row.folder_id,
      },
    ];
  });
  suggestions.sort(
    (x, y) =>
      y.shared_misconceptions - x.shared_misconceptions || y.shared_tags - x.shared_tags || Number(y.same_folder) - Number(x.same_folder),
  );
  return {
    suggestions: suggestions.filter((s) => s.shared_misconceptions > 0 || s.shared_tags > 0 || s.same_folder).slice(0, SUGGESTIONS_MAX),
  };
}
