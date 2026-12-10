/** One question's confidence setting, two voting rounds and transfer question (SDD §22.49). */
import { and, asc, eq, isNull } from 'drizzle-orm';
import { activities, createDb, responses } from '../../db';
import { activityLearning } from '../../db/learning';
import type { Env } from '../../env';
import type { ActivityLiveState } from '../../durable-objects/live/CourseLive';
import { supportsLearning, parseAnswer, type TwoRound } from '../../durable-objects/live/units/learning';
import { AppError } from '../../lib/errors';
import { POLICY } from '../../lib/policy';
import { now } from '../../lib/time';
import type { LearningSettingsInput, RoundsInput } from '../../schemas/learning';
import { isLive, loadActivity, readsLive, type FullActivity } from '../activities/activities';
import { closeActivity, openActivity } from '../activities/live';
import { liveStub, unwrap } from '../live/liveClient';
import { countedResponse } from '../roster/counted';
import { confidenceSummary, currentVotes, roundSummary, transferSummary, verdictOf, type LearningItem, type LearningRow } from './analysis';

export const supported = (a: FullActivity) => supportsLearning({ kind: a.row.kind, answer_mode: a.row.answer_mode, items: itemsOf(a) });
const itemsOf = (a: FullActivity) => a.items.map((i) => ({ type: i.type, require_image: i.require_image === 1 }));
const learningItem = (a: FullActivity): LearningItem | null => {
  const i = a.items[0];
  return i === undefined ? null : { id: i.id, options: i.options.map((o) => ({ id: o.id, is_correct: o.is_correct === 1 })) };
};
export const hasKey = (a: FullActivity) => a.items[0]?.options.some((o) => o.is_correct === 1) === true;
const notPlayed = (status: string) => status === 'draft' || status === 'ready' || status === 'scheduled';

export async function settingsRow(env: Env, id: string) {
  const [row] = await createDb(env.UNICOU_DB).select().from(activityLearning).where(eq(activityLearning.activityId, id)).limit(1);
  return row ?? null;
}

/** The linked question, if it still exists in the same course. */
export async function transferOf(env: Env, a: FullActivity, id: string | null): Promise<FullActivity | null> {
  if (id === null) return null;
  const [found] = await createDb(env.UNICOU_DB)
    .select({ id: activities.id })
    .from(activities)
    .where(and(eq(activities.id, id), eq(activities.courseId, a.row.course_id), isNull(activities.deletedAt)))
    .limit(1);
  return found === undefined ? null : loadActivity(env, found.id);
}

/** The current run's answers: from CourseLive while the question is up, from D1 once settled. */
export async function runAnswers(env: Env, a: FullActivity): Promise<{ rows: LearningRow[]; twoRound: TwoRound | null }> {
  const r = a.row;
  if (notPlayed(r.status)) return { rows: [], twoRound: null };
  if (readsLive(r)) {
    const live = unwrap(await liveStub(env, r.course_id).readLearning({ courseId: r.course_id, activityId: r.id }));
    if (!live.gone) return { rows: live.answers, twoRound: live.two_round };
  }
  const rows = await createDb(env.UNICOU_DB)
    .select({
      respondent_key: responses.respondentKey,
      answer_json: responses.answerJson,
      is_correct: responses.isCorrect,
    })
    .from(responses)
    .where(
      and(eq(responses.activityId, r.id), eq(responses.runNo, r.run_no), countedResponse(r.course_id, responses.groupId, responses.userId)),
    )
    .orderBy(asc(responses.id));
  return { rows: rows.map((x) => ({ ...x, is_correct: x.is_correct === null ? null : Number(x.is_correct) })), twoRound: null };
}

async function settingsJson(env: Env, a: FullActivity) {
  const row = await settingsRow(env, a.row.id);
  const target = await transferOf(env, a, row?.transferActivityId ?? null);
  return {
    confidence: row?.confidence === true,
    transfer: target === null ? null : { activity_id: target.row.id, title: target.row.title, status: target.row.status },
    target,
  };
}

export async function activityLearningReport(env: Env, id: string) {
  const a = await loadActivity(env, id);
  const { target, ...settings } = await settingsJson(env, a);
  const item = learningItem(a);
  const ok = supported(a);
  const { rows, twoRound } = ok ? await runAnswers(env, a) : { rows: [], twoRound: null };
  const anonymous = a.row.anonymous === 1;
  // A settled run no longer has the live state: round-1 votes on the answers say there were two rounds.
  const twoRounds = twoRound !== null || rows.some((r) => parseAnswer(r.answer_json).first !== undefined);
  const discussing = twoRound !== null && now() < twoRound.discussion_ends_at;
  const suppressed = anonymous && rows.length > 0 && rows.length < POLICY.LEARNING_ANONYMOUS_MIN;

  // While an anonymous question takes answers, each new one moves these totals by one, and the teacher can see who just
  // tapped. Confidence and who changed their vote wait for the close; the vote counts are on screen already.
  const held = anonymous && isLive(a.row.status);
  let result = null;
  if (item !== null && rows.length > 0 && !suppressed) {
    const confidence = confidenceSummary(rows);
    const rounds = twoRounds ? roundSummary(item, rows, discussing) : null;
    result = {
      item_id: item.id,
      confidence: held || confidence.answered === 0 ? null : confidence,
      rounds: rounds !== null && held ? { ...rounds, revoted: null, changed: null, transitions: null } : rounds,
      verdict: rounds === null ? verdictOf(currentVotes(item, rows), null) : verdictOf(rounds.first, rounds.second),
    };
  }

  // Matching the same students across two questions would name them if only one of the two is anonymous.
  const comparable = target !== null && (target.row.anonymous === 1) === anonymous;
  let transfer = null;
  const transferHeld = held || (anonymous && target !== null && isLive(target.row.status));
  if (item !== null && target !== null && comparable && !transferHeld && !discussing && !notPlayed(target.row.status)) {
    const summary = transferSummary(item, rows, (await runAnswers(env, target)).rows);
    if (!anonymous || summary.matched >= POLICY.LEARNING_ANONYMOUS_MIN) transfer = summary;
  }

  return {
    activity_id: id,
    run_no: a.row.run_no,
    status: a.row.status,
    supported: ok,
    settings: { ...settings, transfer: settings.transfer === null ? null : { ...settings.transfer, comparable } },
    two_rounds: twoRounds,
    discussion_ends_at: twoRound?.discussion_ends_at ?? null,
    answered: rows.length,
    suppressed,
    result,
    transfer_result: transfer,
  };
}

export async function saveLearningSettings(env: Env, id: string, input: LearningSettingsInput) {
  const a = await loadActivity(env, id);
  if (!supported(a)) throw new AppError('learning.errNotSupported');
  if (typeof input.transfer_activity_id === 'string') {
    const target = input.transfer_activity_id === id ? null : await transferOf(env, a, input.transfer_activity_id);
    const reason =
      target === null || !supported(target)
        ? 'learning.validation.transferNotUsable'
        : !hasKey(target) || !hasKey(a)
          ? 'learning.validation.transferNeedsKey'
          : target.row.anonymous !== a.row.anonymous
            ? 'learning.validation.transferAnonymity'
            : null;
    if (reason !== null) throw new AppError('common.errValidation', { extra: { fields: { transfer_activity_id: reason } } });
  }
  const set = {
    ...(input.confidence !== undefined ? { confidence: input.confidence } : {}),
    ...(input.transfer_activity_id !== undefined ? { transferActivityId: input.transfer_activity_id } : {}),
    updatedAt: now(),
  };
  await createDb(env.UNICOU_DB)
    .insert(activityLearning)
    .values({ activityId: id, ...set })
    .onConflictDoUpdate({ target: activityLearning.activityId, set });
  if (input.confidence !== undefined && isLive(a.row.status))
    unwrap(await liveStub(env, a.row.course_id).setConfidence({ courseId: a.row.course_id, activityId: id, enabled: input.confidence }));
  const { target: _t, ...settings } = await settingsJson(env, a);
  return settings;
}

export async function runRound(env: Env, id: string, input: RoundsInput): Promise<ActivityLiveState> {
  const a = await loadActivity(env, id);
  const r = a.row;
  if (!isLive(r.status)) throw new AppError('live.errClosed');
  const stub = liveStub(env, r.course_id);
  if (input.action === 'revote') return unwrap(await stub.endDiscussion({ courseId: r.course_id, activityId: id }));
  const state = unwrap(await stub.startDiscussion({ courseId: r.course_id, activityId: id, discussionSec: input.discussion_sec }));
  // The countdown of round 1 is gone; D1 readers must not show it.
  await createDb(env.UNICOU_DB)
    .update(activities)
    .set({ endsAt: state.ends_at, updatedAt: now() })
    .where(and(eq(activities.id, id), eq(activities.status, 'open')));
  return state;
}

/** Ends this question without showing its answer, then opens the linked one for everyone to answer alone. */
export async function pushTransfer(env: Env, id: string) {
  const a = await loadActivity(env, id);
  const target = await transferOf(env, a, (await settingsRow(env, id))?.transferActivityId ?? null);
  if (target === null) throw new AppError('learning.errNoTransfer');
  if (target.row.status !== 'ready' && target.row.status !== 'open') throw new AppError('learning.errTransferNotReady');
  if (a.row.status === 'open') await closeActivity(env, id);
  // The ordinary open: SEB lock, guests and the student copy of the event are handled there.
  return openActivity(env, target.row.id, {});
}
