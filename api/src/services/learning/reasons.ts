/**
 * The one-line reasons of a choice question (SDD §22.54.3): switching them on, and the staff's anonymous list.
 *
 * The list carries a reason and, when enough others share it, the options its author picked; no name, id or time. It
 * exists only once the question is closed, so nobody can watch a reason appear as one student answers.
 */
import { and, eq, like } from 'drizzle-orm';
import { createDb, responses } from '../../db';
import { activityExplain } from '../../db/explain';
import type { Env } from '../../env';
import { parseAnswer, supportsLearning, type LearningAnswer } from '../../durable-objects/live/units/learning';
import { AppError } from '../../lib/errors';
import { now } from '../../lib/time';
import { isLive, loadActivity, type FullActivity } from '../activities/activities';
import { liveStub, unwrap } from '../live/liveClient';
import { countedResponse } from '../roster/counted';
import { asksReason } from './explainSetting';

/** Fewer reasons than this, in the list or behind an option, would point at their authors. */
export const REASONS_MIN = 3;
const REASONS_MAX = 1000;

const supported = (a: FullActivity) =>
  supportsLearning({
    kind: a.row.kind,
    answer_mode: a.row.answer_mode,
    items: a.items.map((i) => ({ type: i.type, require_image: i.require_image === 1 })),
  });

export async function saveAsksReason(env: Env, id: string, enabled: boolean) {
  const a = await loadActivity(env, id);
  if (!supported(a)) throw new AppError('learning.errNotSupported');
  const db = createDb(env.UNICOU_DB);
  if (enabled) await db.insert(activityExplain).values({ activityId: id, updatedAt: now() }).onConflictDoNothing();
  else await db.delete(activityExplain).where(eq(activityExplain.activityId, id));
  if (isLive(a.row.status))
    unwrap(await liveStub(env, a.row.course_id).setAsksReason({ courseId: a.row.course_id, activityId: id, enabled }));
  return { enabled };
}

/**
 * The options shown next to each reason: kept only for choices that at least [REASONS_MIN] reasons share. If the rest,
 * shown without options, are fewer than that, the smallest kept choices are hidden with them, so what is left blank
 * cannot be pinned on the one student who picked something else.
 */
export function anonymousReasons(rows: readonly { reason: string; options: string[] }[]) {
  const key = (options: string[]) => [...options].sort().join(',');
  const size = new Map<string, number>();
  for (const r of rows) size.set(key(r.options), (size.get(key(r.options)) ?? 0) + 1);
  const shown = [...size].filter(([, n]) => n >= REASONS_MIN).sort((a, b) => a[1] - b[1] || a[0].localeCompare(b[0]));
  let hidden = rows.length - shown.reduce((s, [, n]) => s + n, 0);
  while (hidden > 0 && hidden < REASONS_MIN) hidden += shown.shift()?.[1] ?? REASONS_MIN;
  const keep = new Set(shown.map(([k]) => k));
  return rows
    .map((r) => ({ reason: r.reason, option_ids: keep.has(key(r.options)) ? [...r.options].sort() : null }))
    .sort((a, b) => a.reason.localeCompare(b.reason) || String(a.option_ids).localeCompare(String(b.option_ids)));
}

export async function reasonsReport(env: Env, id: string) {
  const a = await loadActivity(env, id);
  const r = a.row;
  const db = createDb(env.UNICOU_DB);
  const base = {
    activity_id: id,
    status: r.status,
    supported: supported(a),
    enabled: await asksReason(db, id),
    minimum: REASONS_MIN,
  };
  if (r.status !== 'closed' || !base.supported) return { ...base, count: null, truncated: false, results: [] };
  const rows = await db
    .select({ answer_json: responses.answerJson })
    .from(responses)
    .where(
      and(
        eq(responses.activityId, id),
        eq(responses.runNo, r.run_no),
        // Either the vote's own reason or, after a discussion, the first vote's.
        like(responses.answerJson, '%"reason":%'),
        countedResponse(r.course_id, responses.groupId, responses.userId),
      ),
    )
    .limit(REASONS_MAX + 1);
  const truncated = rows.length > REASONS_MAX;
  const reasons = rows.slice(0, REASONS_MAX).map((x) => {
    const p = parseAnswer(x.answer_json);
    // After a peer discussion (§22.49) the reason belongs to the vote it was written with: a second vote without one
    // leaves the first vote's reason, and its options, in the list.
    const vote: LearningAnswer = p.reason !== undefined ? p : (p.first ?? p);
    return { reason: vote.reason ?? '', options: vote.options ?? [] };
  });
  return { ...base, count: reasons.length, truncated, results: reasons.length < REASONS_MIN ? [] : anonymousReasons(reasons) };
}
