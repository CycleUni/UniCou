/**
 * Item analysis / item health check (SDD §22.35): GET /activities/{aid}/item-analysis. Per question of the settled run: how many
 * answered, difficulty (share correct), discrimination, how often each option was picked overall and by the strongest
 * and weakest respondents, and rule-based flags. Aggregates only: nothing identifies a respondent, so it is the same
 * for anonymous activities.
 *
 * Discrimination is the upper–lower index D = p(upper) − p(lower), the groups being the top and bottom 27 % by their
 * score on the *other* questions (the question itself would inflate its own D). The same two groups give the per-option
 * shares. Respondents tied at a group's edge share its remaining places equally, so the result never depends on order.
 */
import { hasSpecKey, specFields } from '../../durable-objects/live/policies/questionTypes';
import { and, eq, ne, notExists, sql } from 'drizzle-orm';
import { createDb, guests, responses, submissions, runBatch } from '../../db';
import type { Env } from '../../env';
import { examSettingsOf, isKeyedText } from '../../durable-objects/live/policies/exam';
import { AppError } from '../../lib/errors';
import { POLICY } from '../../lib/policy';
import { isSettling, type FullActivity } from '../activities/activities';
import { countedResponse, notAuditor } from '../roster/counted';

export interface AnalysisItem {
  id: string;
  type: string;
  /** A text question with an answer key, or a newer type with one: right or wrong without options. */
  keyed_text: boolean;
  options: readonly { id: string; is_correct: boolean; misconception?: string | null }[];
}

export interface AnalysisAnswer {
  options: readonly string[];
  other: boolean;
  correct: boolean;
}

/** One respondent (a student, or a group that answers together). */
export interface Paper {
  /** The questions on their paper (draw groups); null = every question. */
  assigned: ReadonlySet<string> | null;
  answers: ReadonlyMap<string, AnalysisAnswer>;
}

export type ItemFlag = 'too_hard' | 'too_easy' | 'negative_discrimination' | 'low_discrimination' | 'possible_miskey' | 'unused_distractor';
export type OptionFlag = 'unused_distractor' | 'attracts_strong' | 'possible_miskey';
export type NoDiscrimination = 'too_few_respondents' | 'too_few_items' | 'no_spread';

const round = (x: number) => Math.round(x * 10_000) / 10_000;
const isScored = (i: AnalysisItem) => i.keyed_text || (i.type !== 'text' && i.type !== 'image' && i.options.some((o) => o.is_correct));

/** Weight of each respondent in the group of the `k` highest `score`s: 1 inside, a share at a tied edge, else 0. */
export function topWeights(scores: readonly number[], k: number): number[] {
  const order = scores.map((s, i) => ({ s, i })).sort((a, b) => b.s - a.s);
  const out = scores.map(() => 0);
  let left = k;
  for (let from = 0; from < order.length && left > 0;) {
    let to = from;
    while (to < order.length && order[to]?.s === order[from]?.s) to++;
    const w = Math.min(1, left / (to - from));
    for (const x of order.slice(from, to)) out[x.i] = w;
    left -= to - from;
    from = to;
  }
  return out;
}

const has = (p: Paper, id: string) => p.assigned === null || p.assigned.has(id);
/** The respondents a question is judged on. */
const membersOf = (item: AnalysisItem, papers: readonly Paper[], unanswered: 'wrong' | 'skipped') =>
  papers.filter((p) => has(p, item.id) && (unanswered === 'wrong' || p.answers.has(item.id)));

/** Spellings of one tag that differ only in width, case or spacing are one misconception. */
export const tagKey = (s: string) => s.normalize('NFKC').toLowerCase().replace(/\s+/g, ' ').trim();

/**
 * Misconception distribution (SDD §22.41.1): per tag, how many respondents picked a wrong option carrying it, out of those who were
 * asked a question that offers it. A respondent counts once per tag however many questions they fell for it on.
 * Questions below the minimum sample are left out, like every other rate here.
 */
export function misconceptionSummary(items: readonly AnalysisItem[], papers: readonly Paper[], unanswered: 'wrong' | 'skipped') {
  interface Tally {
    label: string;
    asked: Set<Paper>;
    picked: Set<Paper>;
    items: { item_id: string; count: number; option_ids: string[] }[];
  }
  const tags = new Map<string, Tally>();
  let tagged = false;
  let counted = false;
  for (const item of items) {
    if (!isScored(item)) continue;
    const byTag = new Map<string, { label: string; ids: string[] }>();
    for (const o of item.options) {
      const label = o.is_correct ? '' : (o.misconception ?? '').trim();
      if (label === '') continue;
      const t = byTag.get(tagKey(label)) ?? { label, ids: [] };
      t.ids.push(o.id);
      byTag.set(tagKey(label), t);
    }
    if (byTag.size === 0) continue;
    tagged = true;
    const members = membersOf(item, papers, unanswered);
    if (members.length < POLICY.ITEM_ANALYSIS_MIN_RESPONDENTS) continue;
    counted = true;
    for (const [key, { label, ids }] of byTag) {
      const tally = tags.get(key) ?? { label, asked: new Set<Paper>(), picked: new Set<Paper>(), items: [] };
      const fell = members.filter((m) => m.answers.get(item.id)?.options.some((o) => ids.includes(o)) === true);
      for (const m of members) tally.asked.add(m);
      for (const m of fell) tally.picked.add(m);
      if (fell.length > 0) tally.items.push({ item_id: item.id, count: fell.length, option_ids: ids });
      tags.set(key, tally);
    }
  }
  const list = [...tags.values()]
    .filter((t) => t.picked.size > 0)
    .map((t) => ({
      label: t.label,
      count: t.picked.size,
      respondent_count: t.asked.size,
      share: round(t.picked.size / t.asked.size),
      items: t.items.sort((a, b) => b.count - a.count),
    }))
    .sort((a, b) => b.count - a.count || b.share - a.share || a.label.localeCompare(b.label));
  return {
    misconception_status: !tagged ? ('none' as const) : counted ? ('ok' as const) : ('insufficient_data' as const),
    misconceptions: list,
  };
}

export type WrongPatternKind = 'concentrated' | 'scattered' | 'mixed' | 'insufficient_data';

/**
 * Distractor split (SDD §22.41.3; thresholds in POLICY): from the picks of each wrong option, whether the wrong answers pile up
 * on one (teach that point again) or spread evenly (check the groundwork). Blank and "Other" answers are not picks.
 * Null when there is nothing to say: too few wrong options, or only a small share got it wrong.
 */
export function wrongPattern(wrong: readonly { option_id: string; count: number }[], respondents: number) {
  if (wrong.length < POLICY.DISTRACTOR_MIN_OPTIONS) return null;
  const total = wrong.reduce((n, o) => n + o.count, 0);
  const none = { wrong_count: total, top_option_id: null, top_share: null };
  if (respondents < POLICY.ITEM_ANALYSIS_MIN_RESPONDENTS)
    return { kind: 'insufficient_data' as WrongPatternKind, ...none, wrong_count: null };
  if (total / respondents < POLICY.DISTRACTOR_MIN_WRONG_SHARE) return null;
  if (total < POLICY.DISTRACTOR_MIN_WRONG) return { kind: 'insufficient_data' as WrongPatternKind, ...none };
  const top = wrong.reduce((a, b) => (b.count > a.count ? b : a));
  const topShare = top.count / total;
  const evenness =
    -wrong.reduce((sum, o) => sum + (o.count === 0 ? 0 : (o.count / total) * Math.log(o.count / total)), 0) / Math.log(wrong.length);
  const kind: WrongPatternKind =
    topShare >= POLICY.DISTRACTOR_CONCENTRATED_AT
      ? 'concentrated'
      : evenness >= POLICY.DISTRACTOR_SCATTERED_EVENNESS && topShare <= POLICY.DISTRACTOR_SCATTERED_TOP_AT_MOST
        ? 'scattered'
        : 'mixed';
  return {
    kind,
    wrong_count: total,
    top_option_id: kind === 'concentrated' ? top.option_id : null,
    top_share: round(topShare),
  };
}

/**
 * `unanswered: 'wrong'` (exams): everyone whose paper has the question counts, a blank as wrong — the denominator of
 * exam statistics' correct_rate. `'skipped'` (live questions): only those who answered it.
 */
export function analyzeItem(item: AnalysisItem, items: readonly AnalysisItem[], papers: readonly Paper[], unanswered: 'wrong' | 'skipped') {
  const members = membersOf(item, papers, unanswered);
  const n = members.length;
  const answers = members.map((p) => p.answers.get(item.id));
  const answered = answers.filter((a) => a !== undefined).length;
  const scored = isScored(item);
  const enough = n >= POLICY.ITEM_ANALYSIS_MIN_RESPONDENTS;
  const correct = answers.filter((a) => a?.correct === true).length;
  const p = enough && scored ? correct / n : null;

  // ── upper and lower groups ──
  let groups: { size: number; upper: number[]; lower: number[] } | null = null;
  let why: NoDiscrimination | null = null;
  if (scored) {
    const others = items.filter((i) => i.id !== item.id && isScored(i));
    const rest = members.map((m) => {
      const mine = others.filter((i) => has(m, i.id));
      if (mine.length < POLICY.ITEM_ANALYSIS_MIN_ITEMS - 1) return null;
      return mine.filter((i) => m.answers.get(i.id)?.correct === true).length / mine.length;
    });
    if (n < POLICY.ITEM_ANALYSIS_MIN_FOR_DISCRIMINATION) why = 'too_few_respondents';
    else if (rest.some((r) => r === null)) why = 'too_few_items';
    else {
      const scores = rest as number[];
      if (scores.every((s) => s === scores[0])) why = 'no_spread';
      else {
        const size = Math.max(1, Math.round(n * POLICY.ITEM_ANALYSIS_GROUP_SHARE));
        groups = {
          size,
          upper: topWeights(scores, size),
          lower: topWeights(
            scores.map((s) => -s),
            size,
          ),
        };
      }
    }
  }
  const shareIn = (weights: readonly number[], size: number, hit: (a: AnalysisAnswer) => boolean) =>
    answers.reduce((sum, a, i) => sum + (a !== undefined && hit(a) ? (weights[i] ?? 0) : 0), 0) / size;
  const d =
    groups === null ? null : shareIn(groups.upper, groups.size, (a) => a.correct) - shareIn(groups.lower, groups.size, (a) => a.correct);

  // ── options ──
  const options = item.options.map((o) => {
    const picked = (a: AnalysisAnswer) => a.options.includes(o.id);
    const count = answers.filter((a) => a !== undefined && picked(a)).length;
    return {
      option_id: o.id,
      is_correct: o.is_correct,
      count: enough ? count : null,
      share: enough ? round(count / n) : null,
      upper_share: groups === null ? null : round(shareIn(groups.upper, groups.size, picked)),
      lower_share: groups === null ? null : round(shareIn(groups.lower, groups.size, picked)),
      flags: [] as OptionFlag[],
    };
  });

  // ── flags ──
  const flags = new Set<ItemFlag>();
  if (p !== null) {
    if (p < POLICY.ITEM_ANALYSIS_TOO_HARD_BELOW) flags.add('too_hard');
    if (p > POLICY.ITEM_ANALYSIS_TOO_EASY_ABOVE) flags.add('too_easy');
  }
  if (d !== null) {
    if (d < 0) flags.add('negative_discrimination');
    // A question nearly everyone gets right (or wrong) cannot separate anyone: already flagged as such.
    else if (d < POLICY.ITEM_ANALYSIS_LOW_DISCRIMINATION_BELOW && !flags.has('too_easy') && !flags.has('too_hard'))
      flags.add('low_discrimination');
  }
  if (scored && enough) {
    const keys = options.filter((o) => o.is_correct);
    for (const o of options) {
      if (o.is_correct) continue;
      if ((o.share ?? 0) < POLICY.ITEM_ANALYSIS_UNUSED_OPTION_BELOW) {
        o.flags.push('unused_distractor');
        flags.add('unused_distractor');
      }
      if (o.upper_share === null || o.lower_share === null) continue;
      if (o.upper_share - o.lower_share >= POLICY.ITEM_ANALYSIS_ATTRACTS_STRONG_GAP) o.flags.push('attracts_strong');
      // The strongest respondents prefer this "wrong" option to the key (several keys: most of them tick it).
      const miskey =
        item.type === 'multi'
          ? o.upper_share > 0.5 && keys.some((k) => (o.upper_share ?? 0) > (k.upper_share ?? 0))
          : keys.every((k) => (o.upper_share ?? 0) > (k.upper_share ?? 0));
      if (miskey) {
        o.flags.push('possible_miskey');
        flags.add('possible_miskey');
      }
    }
  }

  return {
    status: !scored ? ('not_scored' as const) : enough ? ('ok' as const) : ('insufficient_data' as const),
    respondent_count: n,
    answered_count: answered,
    blank_count: enough ? n - answered : null,
    other_count: enough ? answers.filter((a) => a?.other === true).length : null,
    correct_count: p === null ? null : correct,
    correct_rate: p === null ? null : round(p),
    discrimination: d === null ? null : round(d),
    discrimination_unavailable: why,
    group_size: groups?.size ?? null,
    options,
    flags: [...flags],
    // A key that is probably wrong would make the right answer look like a shared mistake: no advice then.
    wrong_pattern:
      item.type === 'single' && scored && !flags.has('possible_miskey')
        ? wrongPattern(
            item.options
              .filter((o) => !o.is_correct)
              .map((o) => ({ option_id: o.id, count: answers.filter((a) => a?.options.includes(o.id) === true).length })),
            n,
          )
        : null,
  };
}

export async function itemAnalysis(env: Env, a: FullActivity) {
  const r = a.row;
  const { id } = r;
  if (r.status === 'open') throw new AppError('live.errStillOpen');
  if (isSettling(r.status)) throw new AppError('live.errSettling');
  if (r.status !== 'closed') throw new AppError('live.errNotClosed');

  const db = createDb(env.UNICOU_DB);
  const exam = r.kind === 'exam';
  const respsQuery = db
    .select({
      item_id: responses.itemId,
      respondent: responses.respondentKey,
      answer_json: responses.answerJson,
      is_correct: responses.isCorrect,
    })
    .from(responses)
    .where(
      and(
        eq(responses.activityId, id),
        eq(responses.runNo, r.run_no),
        // Auditing students are left out (SDD §22.43).
        countedResponse(r.course_id, responses.groupId, responses.userId, responses.fromGuest),
        // Public-play guests are not the class (as in course statistics).
        notExists(
          db
            .select({ one: sql`1` })
            .from(guests)
            .where(eq(guests.id, responses.userId)),
        ),
      ),
    );
  const [resps, subs] = exam
    ? await runBatch(db, [
        respsQuery,
        db
          .select({ respondent: submissions.respondentKey, assigned_json: submissions.assignedJson })
          .from(submissions)
          .where(
            and(
              eq(submissions.activityId, id),
              eq(submissions.runNo, r.run_no),
              ne(submissions.status, 'in_progress'),
              notAuditor(r.course_id, submissions.userId),
              notExists(
                db
                  .select({ one: sql`1` })
                  .from(guests)
                  .where(eq(guests.id, submissions.userId)),
              ),
            ),
          ),
      ])
    : [await respsQuery, []];

  const answersOf = new Map<string, Map<string, AnalysisAnswer>>();
  for (const x of resps) {
    const body = JSON.parse(x.answer_json) as { options?: string[]; other?: string };
    const mine = answersOf.get(x.respondent) ?? new Map<string, AnalysisAnswer>();
    mine.set(x.item_id, { options: body.options ?? [], other: typeof body.other === 'string', correct: x.is_correct === true });
    answersOf.set(x.respondent, mine);
  }
  // Exams: handed-in papers (blank ones included). Live questions: whoever answered something.
  const draws = exam && examSettingsOf(r.settings_json).draw_groups.length > 0;
  const fixed = a.items.filter((i) => i.draw_group === null).map((i) => i.id);
  const papers: Paper[] = exam
    ? subs.map((s) => ({
        assigned: draws && s.assigned_json !== null ? new Set([...fixed, ...(JSON.parse(s.assigned_json) as string[])]) : null,
        answers: answersOf.get(s.respondent) ?? new Map(),
      }))
    : [...answersOf.values()].map((answers) => ({ assigned: null, answers }));

  const items: AnalysisItem[] = a.items.map((i) => ({
    id: i.id,
    type: i.type,
    keyed_text: isKeyedText(i) || hasSpecKey({ type: i.type, ...specFields(i.type, i.spec_json) }),
    options: i.options.map((o) => ({ id: o.id, is_correct: o.is_correct === 1, misconception: o.misconception })),
  }));
  const optionText = new Map(a.items.flatMap((i) => i.options.map((o) => [o.id, o] as const)));
  const unanswered = exam ? 'wrong' : 'skipped';

  return {
    activity_id: id,
    run_no: r.run_no,
    kind: r.kind,
    respondent_count: papers.length,
    thresholds: {
      min_respondents: POLICY.ITEM_ANALYSIS_MIN_RESPONDENTS,
      min_respondents_discrimination: POLICY.ITEM_ANALYSIS_MIN_FOR_DISCRIMINATION,
      min_items_discrimination: POLICY.ITEM_ANALYSIS_MIN_ITEMS,
    },
    ...misconceptionSummary(items, papers, unanswered),
    items: items.map((item, k) => {
      const out = analyzeItem(item, items, papers, unanswered);
      return {
        item_id: item.id,
        sort: a.items[k]?.sort ?? k,
        type: item.type,
        prompt: a.items[k]?.prompt ?? '',
        ...out,
        options: out.options.map(({ option_id, ...o }) => ({
          option_id,
          label: optionText.get(option_id)?.label ?? '',
          misconception: optionText.get(option_id)?.misconception ?? null,
          ...o,
        })),
      };
    }),
  };
}
