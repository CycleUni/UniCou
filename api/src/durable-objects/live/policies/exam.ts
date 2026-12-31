/**
 * Scored exams (T-EXAM-02～04; D-06) — pure. Per-student order comes from a deterministic seed, so a reload
 * (or a DO restart) shows the same order; answers reference option ids, so scoring never depends on order.
 */
import { choiceCorrectness } from './choice';
import { isNewItemType, scoreSpecAnswer, type HotspotSpec } from './questionTypes';
import { POLICY } from '../../../lib/policy';

export type MultiScoring = 'all_or_nothing' | 'per_option';

/** What a student sees of an exam once it is over for them (SDD §22.94): everything, no key, or the total score only. */
export type ExamReview = 'full' | 'paper' | 'score';
/** `class`: one end for everybody; `personal`: the length counts from each student's own start (SDD §22.94). */
export type ExamTimingRule = 'personal' | 'class';

export interface ExamSettings {
  shuffle_items: boolean;
  shuffle_options: boolean;
  /** D-06: default all-or-nothing; per_option scores every option independently, never negative. */
  multi_scoring: MultiScoring;
  /** T-EXAM-11 anti-cheating settings: proctoring (T-EXAM-09 / S-EXAM-03) on for this exam. Off by default (SDD §22.30). */
  monitor: boolean;
  /** 0154 (SDD §22.30): with the monitor on, the Web asks for full screen on starting to answer and records leaving it. Off by default. */
  monitor_fullscreen: boolean;
  /** With the monitor on, the questions are hidden while the window is not in use. Off by default. */
  cover_on_blur: boolean;
  /** With the monitor on, the student's number lies faintly over the paper. Off by default. */
  watermark: boolean;
  /** T-EXAM-13 per-student item draw (SDD §22.32.2): each student draws `pick` items of every group; [] = everyone gets every item. */
  draw_groups: DrawGroup[];
  /** S-EXAM-01 (SDD §22.93): questions on one page of the paper; null = all on one page. */
  page_size: number | null;
  /** SDD §22.94: what a student sees after the exam. */
  review: ExamReview;
  timing: ExamTimingRule;
  /** The class end of a `personal` exam (epoch ms; null = none). */
  latest_end_at: number | null;
  /** A student who handed in gets the score marked so far with the receipt. */
  score_on_submit: boolean;
}

/** One draw group: items whose `draw_group` is `key`; `title` is for staff only. */
export interface DrawGroup {
  key: string;
  title?: string | null;
  pick: number;
}

export const DEFAULT_EXAM_SETTINGS: ExamSettings = {
  shuffle_items: false,
  shuffle_options: false,
  multi_scoring: POLICY.MULTI_SCORING_DEFAULT,
  monitor: false,
  monitor_fullscreen: false,
  cover_on_blur: false,
  watermark: false,
  draw_groups: [],
  page_size: null,
  review: 'full',
  timing: 'class',
  latest_end_at: null,
  score_on_submit: false,
};

const DRAW_KEY = /^[a-z0-9_-]{1,16}$/;

/** Draw groups as stored (malformed entries dropped; validation happens on write). */
function drawGroupsOf(raw: unknown): DrawGroup[] {
  if (!Array.isArray(raw)) return [];
  return raw.flatMap((g): DrawGroup[] => {
    const x = g as { key?: unknown; title?: unknown; pick?: unknown };
    if (typeof x.key !== 'string' || !DRAW_KEY.test(x.key) || typeof x.pick !== 'number' || !Number.isInteger(x.pick) || x.pick < 1)
      return [];
    return [{ key: x.key, ...(typeof x.title === 'string' ? { title: x.title } : {}), pick: x.pick }];
  });
}

/** The stored page size; anything that is not an integer the write schema takes reads as null. */
function pageSizeOf(raw: unknown): number | null {
  return typeof raw === 'number' && Number.isInteger(raw) && raw >= 1 && raw <= POLICY.EXAM_PAGE_SIZE_MAX ? raw : null;
}

/** Exam settings out of activities.settings_json (unknown / missing keys → defaults). */
export function examSettingsOf(settingsJson: string | null | undefined): ExamSettings {
  let raw: Partial<ExamSettings>;
  try {
    raw = settingsJson ? (JSON.parse(settingsJson) as Partial<ExamSettings>) : {};
  } catch {
    raw = {};
  }
  const timing = raw.timing === 'personal' ? 'personal' : 'class';
  return {
    shuffle_items: raw.shuffle_items === true,
    shuffle_options: raw.shuffle_options === true,
    multi_scoring: raw.multi_scoring === 'per_option' ? 'per_option' : 'all_or_nothing',
    monitor: raw.monitor === true,
    monitor_fullscreen: raw.monitor_fullscreen === true,
    cover_on_blur: raw.cover_on_blur === true,
    watermark: raw.watermark === true,
    draw_groups: drawGroupsOf((raw as { draw_groups?: unknown }).draw_groups),
    page_size: pageSizeOf(raw.page_size),
    review: raw.review === 'paper' || raw.review === 'score' ? raw.review : 'full',
    timing,
    latest_end_at: timing === 'personal' && typeof raw.latest_end_at === 'number' ? raw.latest_end_at : null,
    score_on_submit: raw.score_on_submit === true,
  };
}

/** Seconds the teacher added in the current run of a `personal` exam (kept beside its settings, never one of them). */
export function addedSecOf(settingsJson: string | null | undefined): number {
  try {
    const raw = settingsJson ? (JSON.parse(settingsJson) as { added_sec?: unknown }).added_sec : 0;
    return typeof raw === 'number' && raw > 0 ? raw : 0;
  } catch {
    return 0;
  }
}

/** settings_json of a `personal` exam as it opens: with the run's class end and added time (SDD §22.94). Later: `playedSettingsSql`. */
export const playedSettingsJson = (s: ExamSettings, classEnd: number | null, addedSec: number): string =>
  JSON.stringify({ ...s, latest_end_at: classEnd, ...(addedSec > 0 ? { added_sec: addedSec } : {}) });

/** The student's own time on an exam as stored (`ExamTiming.own`); undefined = the class's time counts. */
export function ownTimeOf(
  row: { settings_json?: string | null | undefined; duration_sec: number | null },
  startedAt: number | null,
): ExamTiming['own'] {
  if (examSettingsOf(row.settings_json).timing !== 'personal') return undefined;
  const length = row.duration_sec === null ? null : (row.duration_sec + addedSecOf(row.settings_json)) * 1000;
  return { started_at: startedAt, duration_ms: length };
}

/**
 * Per-student shape of an exam (SDD §22.32.2): item count and full marks every student gets — fixed items plus
 * `pick` items of each group (a group's items share one point value). Without draw groups: every item.
 */
export function paperShape(
  items: readonly { draw_group?: string | null | undefined; points?: number | null | undefined }[],
  groups: readonly DrawGroup[],
): { items_per_student: number; total_points: number } {
  const fixed = groups.length === 0 ? items : items.filter((i) => (i.draw_group ?? null) === null);
  let n = fixed.length;
  let pts = fixed.reduce((s, i) => s + (i.points ?? 0), 0);
  for (const g of groups) {
    const inGroup = items.filter((i) => i.draw_group === g.key);
    const k = Math.min(g.pick, inGroup.length);
    n += k;
    pts += k * (inGroup[0]?.points ?? 0);
  }
  return { items_per_student: n, total_points: Math.round(pts * 100) / 100 };
}

/**
 * T-EXAM-13 draw (SDD §22.32.2): groups by key; per group a seed fnv1a("{aid}:{run}:{uid}:draw:{key}"), the group's
 * items in (sort, id) order shuffled with mulberry32 Fisher–Yates, first `pick` taken. Returns the paper's item ids —
 * fixed items plus drawn ones — in the original order. Deterministic, but the stored result is what counts.
 */
export function drawItems(
  items: readonly { id: string; draw_group?: string | null | undefined }[],
  groups: readonly DrawGroup[],
  activityId: string,
  runNo: number,
  userId: string,
): string[] {
  if (groups.length === 0) return items.map((i) => i.id);
  const picked = new Set(items.filter((i) => (i.draw_group ?? null) === null).map((i) => i.id));
  for (const g of [...groups].sort((a, b) => (a.key < b.key ? -1 : a.key > b.key ? 1 : 0))) {
    const pool = items.filter((i) => i.draw_group === g.key);
    const seed = fnv1a(`${activityId}:${runNo}:${userId}:draw:${g.key}`);
    for (const i of shuffle(pool, seed).slice(0, g.pick)) picked.add(i.id);
  }
  return items.filter((i) => picked.has(i.id)).map((i) => i.id);
}

/**
 * Items graded by hand (T-EXAM-05); single / multi are scored automatically (T-EXAM-03). A keyed text item
 * (T-EXAM-07) is still of a manual type: it is scored automatically and the teacher may override by hand.
 */
export const isManualType = (type: string) => type === 'text' || type === 'image';

/**
 * T-EXAM-07 (SDD §22.31): the accepted answers of a text key, one per line. Each line is trimmed at both ends
 * (answers are stored trimmed, SDD §10.4) and blank lines are dropped; `null` / no line = no key.
 */
export function textKeyAnswers(key: string | null | undefined): string[] {
  if (key === null || key === undefined) return [];
  return key
    .split(/\r?\n/)
    .map((l) => l.trim())
    .filter((l) => l !== '');
}

/** The stored form of a text key: its accepted answers joined by '\n', or null when there is none. */
export function normalizeTextKey(key: string | null | undefined): string | null {
  const lines = textKeyAnswers(key);
  return lines.length === 0 ? null : lines.join('\n');
}

/** Comparison form: Unicode NFC, then lower case. Nothing else is folded (no width folding, inner spaces kept). */
const keyForm = (s: string) => s.trim().normalize('NFC').toLowerCase();

/**
 * T-EXAM-07 rule (feature list §10): a character-exact match ignoring letter case. Leading / trailing
 * whitespace is ignored; whitespace inside must match exactly ("extra spaces score zero": 'a  b' ≠ 'a b').
 * Returns null when the key is empty (not keyed).
 */
export function matchTextKey(key: string | null | undefined, answer: string): boolean | null {
  const accepted = textKeyAnswers(key);
  if (accepted.length === 0) return null;
  const a = keyForm(answer);
  return accepted.some((k) => keyForm(k) === a);
}

/** A text item scored by its key: type `text` with a text answer (not an image item) and a key set. */
export function isKeyedText(item: {
  type: string;
  require_image?: boolean | number | null | undefined;
  correct_text?: string | null | undefined;
}) {
  return item.type === 'text' && item.require_image !== true && item.require_image !== 1 && textKeyAnswers(item.correct_text).length > 0;
}

/** Automatic score of a keyed text answer JSON (`{text}`): full points or 0; null when the item is not keyed. */
export function scoreTextAnswerJson(
  item: {
    type: string;
    points?: number | null | undefined;
    require_image?: boolean | number | null | undefined;
    correct_text?: string | null | undefined;
    full_credit?: boolean | undefined;
  },
  answerJson: string,
): { score: number | null; isCorrect: number | null } {
  const points = item.points ?? null;
  if (!isKeyedText(item)) return { score: item.full_credit === true ? points : null, isCorrect: null };
  const a = JSON.parse(answerJson) as { text?: unknown };
  const ok = typeof a.text === 'string' && matchTextKey(item.correct_text, a.text) === true;
  return { score: points === null ? null : ok || item.full_credit === true ? points : 0, isCorrect: ok ? 1 : 0 };
}

/** Round to SCORE_DECIMALS (2) places, halves up: 2.9 × 3 / 4 is 2.175, though the nearest binary fraction is just below it. */
export function roundScore(x: number): number {
  const f = 10 ** POLICY.SCORE_DECIMALS;
  return Math.round(Number((x * f).toPrecision(12))) / f;
}

/** At most SCORE_DECIMALS decimal places (points and grades). */
export function hasScorePrecision(x: number): boolean {
  const f = 10 ** POLICY.SCORE_DECIMALS;
  return Math.abs(x * f - Math.round(x * f)) < 1e-6;
}

/** FNV-1a 32-bit. */
function fnv1a(s: string): number {
  let h = 0x811c9dc5;
  for (let i = 0; i < s.length; i++) {
    h ^= s.charCodeAt(i);
    h = Math.imul(h, 0x01000193);
  }
  return h >>> 0;
}

/** submissions.order_seed: stable per (activity, run, student), a positive 31-bit integer. */
export function orderSeed(activityId: string, runNo: number, userId: string): number {
  return fnv1a(`${activityId}:${runNo}:${userId}`) & 0x7fffffff || 1;
}

/** mulberry32 PRNG. */
function rng(seed: number): () => number {
  let a = seed >>> 0;
  return () => {
    a = (a + 0x6d2b79f5) >>> 0;
    let t = a;
    t = Math.imul(t ^ (t >>> 15), t | 1);
    t ^= t + Math.imul(t ^ (t >>> 7), t | 61);
    return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
  };
}

export function shuffle<T>(xs: readonly T[], seed: number): T[] {
  const out = [...xs];
  const next = rng(seed);
  for (let i = out.length - 1; i > 0; i--) {
    const j = Math.floor(next() * (i + 1));
    const tmp = out[i] as T;
    out[i] = out[j] as T;
    out[j] = tmp;
  }
  return out;
}

/** The runs of consecutive items with the same `section` (SDD §22.96); items outside any part form runs of their own. */
function partsOf<I extends { section?: string | null | undefined }>(items: readonly I[]): I[][] {
  const parts: I[][] = [];
  for (const i of items) {
    const last = parts.at(-1);
    if (last !== undefined && (last[0]?.section ?? null) === (i.section ?? null)) last.push(i);
    else parts.push([i]);
  }
  return parts;
}

/**
 * Items in random order. On a paper with parts (SDD §22.96) they move only within their own part, each part with a seed of its
 * own. Without any part the seed is used as it is: the order must stay what it was, also for an exam that is running.
 */
function shuffleItems<I extends { section?: string | null | undefined }>(items: readonly I[], seed: number): I[] {
  if (items.every((i) => (i.section ?? null) === null)) return shuffle(items, seed);
  return partsOf(items).flatMap((part, k) => shuffle(part, (seed ^ fnv1a(`part:${k}`)) >>> 0));
}

/** T-EXAM-02: the student's order of items and of each item's options. */
export function examOrder<I extends { id: string; section?: string | null | undefined; options: readonly unknown[] }>(
  items: readonly I[],
  seed: number,
  s: Pick<ExamSettings, 'shuffle_items' | 'shuffle_options'>,
): I[] {
  const ordered = s.shuffle_items ? shuffleItems(items, seed) : [...items];
  if (!s.shuffle_options) return ordered;
  return ordered.map((i) => ({ ...i, options: shuffle(i.options, (seed ^ fnv1a(i.id)) >>> 0) }));
}

/**
 * Automatic score of a choice answer (T-EXAM-03/04). `null` for manual items and for items without points.
 *  - single, and multi with all_or_nothing: full points iff the chosen set equals the key. A single-choice item with
 *    several keys (a correction accepted another answer, SDD §22.58) takes any one of them.
 *  - multi with per_option: points × (options judged right ÷ options), where an option is right when it is
 *    chosen and correct or not chosen and incorrect. No negative marking (D-06).
 */
export function scoreChoice(
  item: { type: string; points?: number | null | undefined; options: readonly { id: string; is_correct: boolean }[] },
  chosen: readonly string[],
  rule: MultiScoring,
): number | null {
  if (isManualType(item.type) || item.points === null || item.points === undefined) return null;
  const key = new Set(item.options.filter((o) => o.is_correct).map((o) => o.id));
  const picked = new Set(chosen);
  if (item.type === 'multi' && rule === 'per_option' && item.options.length > 0) {
    const right = item.options.filter((o) => key.has(o.id) === picked.has(o.id)).length;
    return roundScore((item.points * right) / item.options.length);
  }
  return choiceCorrectness(chosen, [...key], item.type === 'single') === 1 ? item.points : 0;
}

/** Score of an accepted answer JSON (the DO stores it with the answer and flushes it to responses.score). */
export function scoreAnswerJson(
  item: {
    type: string;
    points?: number | null | undefined;
    require_image?: boolean | undefined;
    correct_text?: string | null | undefined;
    hotspot?: HotspotSpec | null | undefined;
    /** SDD §22.58, full points for the whole item: whatever the answer. */
    full_credit?: boolean | undefined;
    options: readonly { id: string; is_correct: boolean }[];
  },
  answerJson: string,
  rule: MultiScoring,
): number | null {
  if (item.full_credit === true) return item.points ?? null;
  // P1-5: scored from its own key.
  if (isNewItemType(item.type)) return scoreSpecAnswer(item, answerJson);
  // T-EXAM-07: a keyed text item is scored now, like a choice item.
  if (isKeyedText(item)) return scoreTextAnswerJson(item, answerJson).score;
  const a = JSON.parse(answerJson) as { options?: string[]; other?: string };
  // T-QST-13: an "Other" answer never earns points.
  if (typeof a.other === 'string') return isManualType(item.type) || item.points === null || item.points === undefined ? null : 0;
  return Array.isArray(a.options) ? scoreChoice(item, a.options, rule) : null;
}

/** What a student who handed in may know before the results are published (`exam.score_on_submit`, SDD §22.94). */
export interface EarlyScore {
  /** The total of what is marked so far. */
  score: number;
  max: number;
  /** Answered questions that still wait for the teacher. */
  pending_items: number;
}

/** `items`: the student's own; `answers`: theirs. A question with full points for everyone counts without an answer too. */
export function earlyScoreOf(
  items: readonly { id: string; points?: number | null | undefined; full_credit?: boolean | undefined }[],
  answers: readonly { item_id: string; score?: number | null | undefined }[],
): EarlyScore {
  const byItem = new Map(answers.map((a) => [a.item_id, a.score ?? null]));
  const out = { score: 0, max: 0, pending_items: 0 };
  for (const i of items) {
    out.max += i.points ?? 0;
    const score = byItem.get(i.id);
    if (i.full_credit === true && score == null) out.score += i.points ?? 0;
    else if (score === null) out.pending_items++;
    else out.score += score ?? 0;
  }
  return { ...out, score: roundScore(out.score), max: roundScore(out.max) };
}

/** A student's individual window as the policy sees it (SDD §22.32.3): extra time in ms and / or a make-up. */
export interface PersonalWindow {
  extra_ms: number | null;
  makeup_starts_at: number | null;
  makeup_ends_at: number | null;
}

/** Extra time of a window: `extra_sec`, or `multiplier_pct` of the duration (an untimed exam has none). */
export function extraMsOf(w: { extra_sec: number | null; multiplier_pct: number | null }, durationSec: number | null): number | null {
  if (w.extra_sec !== null) return w.extra_sec * 1000;
  if (w.multiplier_pct !== null && durationSec !== null) return Math.round((durationSec * (w.multiplier_pct - 100)) / 100) * 1000;
  return null;
}

/** The unit's timing as every exam check needs it (from the DO, or from D1 in the Worker). */
export interface ExamTiming {
  phase: string;
  now: number;
  /** The end for the class (null = none): the countdown, or with `own` the class end. */
  endsAt: number | null;
  effectiveEndAt: number | null;
  closeReason: string | null;
  /** How the class period ended, when it ended on its own ({@link ExamTiming.generalEndedAt}). */
  generalEndReason?: string | null;
  /** The class period ended (extension phase, or a closed / make-up run). */
  generalEndedAt: number | null;
  /** A restricted make-up reopen: only make-up windows count. */
  makeup: boolean;
  /**
   * Set when the time counts from the student's own start (`exam.timing = 'personal'`): when the server first gave them
   * the paper (null = not yet) and the exam's length, added time included and their own extra not (null = no limit).
   */
  own?: { started_at: number | null; duration_ms: number | null } | undefined;
}

/** What the student is in: the class period, an extension, a make-up, a make-up still ahead, or nothing. */
export type ExamWindowState = 'class' | 'extended' | 'makeup' | 'pending' | 'ended';

type AccessTiming = Pick<ExamTiming, 'phase' | 'now' | 'endsAt' | 'generalEndedAt' | 'makeup' | 'own'>;

const earlier = (a: number | null, b: number | null) => (a === null ? b : b === null ? a : Math.min(a, b));
const later = (a: number | null, b: number | null) => (a === null || b === null ? null : Math.max(a, b));
const plus = (a: number | null, ms: number) => (a === null ? null : a + ms);

/**
 * The periods of a `personal` exam a student has, each with its end for them (null = no limit): the class period with
 * their extra, and a make-up that has begun. Before they start, the end is the last moment to start.
 */
function ownPeriods(t: AccessTiming, own: NonNullable<ExamTiming['own']>, personal: PersonalWindow | null) {
  const extra = personal?.extra_ms ?? 0;
  const full = own.started_at === null ? null : plus(own.duration_ms, own.started_at);
  const classEnd = t.generalEndedAt ?? t.endsAt;
  const out: { makeup: boolean; end: number | null; withoutExtra: number | null }[] = [];
  if (!t.makeup)
    out.push({
      makeup: false,
      end: earlier(plus(full, extra), plus(classEnd, extra)),
      withoutExtra: earlier(full, classEnd),
    });
  const from = personal?.makeup_starts_at ?? null;
  const to = personal?.makeup_ends_at ?? null;
  if (from !== null && to !== null && t.now >= from)
    // A start before the make-up began does not count: they have the whole window.
    out.push({
      makeup: true,
      end: own.started_at !== null && own.started_at >= from ? earlier(plus(full, extra), to) : to,
      withoutExtra: null,
    });
  return out;
}

function ownAccess(t: AccessTiming, own: NonNullable<ExamTiming['own']>, personal: PersonalWindow | null) {
  const live = t.phase === 'open' || t.phase === 'closing';
  const started = own.started_at !== null;
  // The grace is for a paper on its way, so nobody starts in it.
  const grace = started ? POLICY.LIVE_SUBMIT_GRACE_MS : 0;
  // The class period ended: only an extension goes on (papers on their way: examWindow).
  const over = t.generalEndedAt !== null && (personal?.extra_ms ?? null) === null;
  const running = live ? ownPeriods(t, own, personal).filter((p) => (p.makeup || !over) && (p.end === null || t.now <= p.end + grace)) : [];
  const [first] = running;
  if (first === undefined) {
    const pending = personal?.makeup_starts_at != null && personal.makeup_ends_at !== null && t.now < personal.makeup_starts_at;
    // Once they started, null always means "no limit": a deadline that has passed is still told.
    return {
      open: false,
      ends_at: pending ? null : studentDeadline(t, personal),
      state: pending ? ('pending' as const) : ('ended' as const),
    };
  }
  const onExtra = t.generalEndedAt !== null || (first.withoutExtra !== null && t.now > first.withoutExtra + grace);
  return {
    open: true,
    ends_at: started ? running.reduce<number | null>((end, p) => later(end, p.end), Number.NEGATIVE_INFINITY) : null,
    state: first.makeup ? ('makeup' as const) : onExtra ? ('extended' as const) : ('class' as const),
  };
}

/**
 * The last moment this student may write (or, on a `personal` exam they have not started, begin), whether or not it has
 * passed: null = no limit, undefined = no time at all in this run. A make-up counts once it has begun.
 */
export function lastMoment(t: AccessTiming, personal: PersonalWindow | null): number | null | undefined {
  const makeupEnd =
    personal !== null && personal.makeup_starts_at !== null && personal.makeup_ends_at !== null && t.now >= personal.makeup_starts_at
      ? personal.makeup_ends_at
      : undefined;
  const ends =
    t.own !== undefined
      ? ownPeriods(t, t.own, personal).map((p) => p.end)
      : [
          ...(t.makeup ? [] : [plus(t.generalEndedAt ?? t.endsAt, personal?.extra_ms ?? 0)]),
          ...(makeupEnd === undefined ? [] : [makeupEnd]),
        ];
  return ends.length === 0 ? undefined : ends.reduce<number | null>(later, Number.NEGATIVE_INFINITY);
}

/**
 * `personal`: the latest end for this student whenever they start (SDD §22.94): the class end plus their extra, in a make-up
 * the end of its period. null = none.
 */
export function latestEndFor(
  t: Pick<AccessTiming, 'endsAt' | 'generalEndedAt'>,
  personal: PersonalWindow | null,
  inMakeup: boolean,
): number | null {
  if (inMakeup) return personal?.makeup_ends_at ?? null;
  return plus(t.generalEndedAt ?? t.endsAt, personal?.extra_ms ?? 0);
}

/** The student's own deadline, also once it has passed; null = none: no limit, no time in this run, or not started yet. */
export function studentDeadline(t: AccessTiming, personal: PersonalWindow | null): number | null {
  return t.own !== undefined && t.own.started_at === null ? null : (lastMoment(t, personal) ?? null);
}

/**
 * openFor(X, t) (SDD §22.32.1) — the one place that decides whether a student may write now, and until when.
 *  1. class period running: no general end, not a make-up, and (untimed or t ≤ ends_at + grace);
 *  2. an extension: t ≤ (general end ?? ends_at) + extra + grace (no deadline yet while an untimed class runs);
 *  3. a make-up window: starts ≤ t ≤ ends + grace.
 * With `own` (time from the student's start, SDD §22.94) the same three periods end at the student's own deadline:
 * the earlier of start + length + extra and class end + extra, or of start + length + extra and the end of the make-up.
 * `ends_at` is the student's deadline (null = none, or not started yet). `phase` is the unit's (DO) or D1 status.
 */
export function examAccess(
  t: AccessTiming,
  personal: PersonalWindow | null,
): { open: boolean; ends_at: number | null; state: ExamWindowState } {
  if (t.own !== undefined) return ownAccess(t, t.own, personal);
  const grace = POLICY.LIVE_SUBMIT_GRACE_MS;
  const live = t.phase === 'open' || t.phase === 'closing';
  const ends: (number | null)[] = [];
  let state: ExamWindowState | null = null;
  if (live && !t.makeup && t.generalEndedAt === null && (t.endsAt === null || t.now <= t.endsAt + grace)) {
    ends.push(t.endsAt);
    state = 'class';
  }
  if (live && !t.makeup && personal !== null && personal.extra_ms !== null) {
    const base = t.generalEndedAt ?? t.endsAt;
    const mine = base === null ? null : base + personal.extra_ms;
    if (mine === null || t.now <= mine + grace) {
      ends.push(mine);
      state ??= 'extended';
    }
  }
  let pending = false;
  if (personal !== null && personal.makeup_starts_at !== null && personal.makeup_ends_at !== null) {
    if (live && t.now >= personal.makeup_starts_at && t.now <= personal.makeup_ends_at + grace) {
      ends.push(personal.makeup_ends_at);
      state ??= 'makeup';
    } else if (t.now < personal.makeup_starts_at) pending = true;
  }
  if (state === null) return { open: false, ends_at: null, state: pending ? 'pending' : 'ended' };
  return { open: true, ends_at: ends.some((e) => e === null) ? null : Math.max(...(ends as number[])), state };
}

/** How long after an exam ended a paper is still taken: longer when a person ended it, as no countdown said so. */
export function examCloseGrace(reason: string | null): number {
  return reason === 'manual' || reason === 'session_end' ? POLICY.EXAM_STOP_GRACE_MS : POLICY.LIVE_SUBMIT_GRACE_MS;
}

/** The class period was ended while others still write: the class gets the same moment to send its papers. */
const classJustEnded = (t: ExamTiming) =>
  !t.makeup && t.generalEndedAt !== null && t.now <= t.generalEndedAt + examCloseGrace(t.generalEndReason ?? 'timer');

/** The same for time from the start: only for a student who was still writing when the exam ended. */
function ownJustEnded(t: ExamTiming, personal: PersonalWindow | null): boolean {
  const closing = t.phase === 'closing';
  const end = closing ? t.effectiveEndAt : t.makeup ? null : t.generalEndedAt;
  if (end === null || t.now > end + examCloseGrace(closing ? t.closeReason : (t.generalEndReason ?? 'timer'))) return false;
  const last = lastMoment({ ...t, now: end, generalEndedAt: t.generalEndedAt === end ? null : t.generalEndedAt }, personal);
  return last === null || (last !== undefined && last >= end);
}

/**
 * Hand-in window (SDD §10.4 rules 1, 2 and 5 for a whole paper, with the individual windows of §22.32.1).
 * Returns the rejection code or null. `personal` absent = no window.
 */
export function examWindow(
  input: ExamTiming & { handedIn: boolean; allowRevise: boolean; personal?: PersonalWindow | null },
): 'live.errClosed' | 'live.errTimeUp' | 'live.errAlreadyAnswered' | null {
  if (input.phase !== 'open' && input.phase !== 'closing') return 'live.errClosed';
  if (input.phase === 'closing' && (input.effectiveEndAt === null || input.now > input.effectiveEndAt + examCloseGrace(input.closeReason)))
    return input.closeReason === 'timer' ? 'live.errTimeUp' : 'live.errClosed';
  const justEnded = input.own === undefined ? classJustEnded(input) : ownJustEnded(input, input.personal ?? null);
  if (!justEnded && !examAccess(input, input.personal ?? null).open) return 'live.errTimeUp';
  if (input.handedIn && !input.allowRevise) return 'live.errAlreadyAnswered';
  return null;
}
