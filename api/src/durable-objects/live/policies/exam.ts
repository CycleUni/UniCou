/**
 * Scored exams (T-EXAM-02～04; D-06) — pure. Per-student order comes from a deterministic seed, so a reload
 * (or a DO restart) shows the same order; answers reference option ids, so scoring never depends on order.
 */
import { choiceCorrectness } from './choice';
import { isNewItemType, scoreSpecAnswer, type HotspotSpec } from './questionTypes';
import { POLICY } from '../../../lib/policy';

export type MultiScoring = 'all_or_nothing' | 'per_option';

export interface ExamSettings {
  shuffle_items: boolean;
  shuffle_options: boolean;
  /** D-06: default all-or-nothing; per_option scores every option independently, never negative. */
  multi_scoring: MultiScoring;
  /** T-EXAM-11 anti-cheating settings: proctoring (T-EXAM-09 / S-EXAM-03) on for this exam. Off by default (SDD §22.30). */
  monitor: boolean;
  /** 0154 (SDD §22.30): with the monitor on, the Web asks for full screen on starting to answer and records leaving it. Off by default. */
  monitor_fullscreen: boolean;
  /** T-EXAM-13 per-student item draw (SDD §22.32.2): each student draws `pick` items of every group; [] = everyone gets every item. */
  draw_groups: DrawGroup[];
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
  draw_groups: [],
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

/** Exam settings out of activities.settings_json (unknown / missing keys → defaults). */
export function examSettingsOf(settingsJson: string | null | undefined): ExamSettings {
  let raw: Partial<ExamSettings>;
  try {
    raw = settingsJson ? (JSON.parse(settingsJson) as Partial<ExamSettings>) : {};
  } catch {
    raw = {};
  }
  return {
    shuffle_items: raw.shuffle_items === true,
    shuffle_options: raw.shuffle_options === true,
    multi_scoring: raw.multi_scoring === 'per_option' ? 'per_option' : 'all_or_nothing',
    monitor: raw.monitor === true,
    monitor_fullscreen: raw.monitor_fullscreen === true,
    draw_groups: drawGroupsOf((raw as { draw_groups?: unknown }).draw_groups),
  };
}

/** The draw-group key format (`exam.validation.drawGroups` otherwise). */
export const isDrawKey = (k: string) => DRAW_KEY.test(k);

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

/** Round to SCORE_DECIMALS (2) places. */
export function roundScore(x: number): number {
  const f = 10 ** POLICY.SCORE_DECIMALS;
  return Math.round((x + Number.EPSILON) * f) / f;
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

/** T-EXAM-02: the student's order of items and of each item's options. */
export function examOrder<I extends { id: string; options: readonly unknown[] }>(
  items: readonly I[],
  seed: number,
  s: Pick<ExamSettings, 'shuffle_items' | 'shuffle_options'>,
): I[] {
  const ordered = s.shuffle_items ? shuffle(items, seed) : [...items];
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
  /** Class countdown end (null = untimed). */
  endsAt: number | null;
  effectiveEndAt: number | null;
  closeReason: string | null;
  /** How the class period ended, when it ended on its own ({@link ExamTiming.generalEndedAt}). */
  generalEndReason?: string | null;
  /** The class period ended (extension phase, or a closed / make-up run). */
  generalEndedAt: number | null;
  /** A restricted make-up reopen: only make-up windows count. */
  makeup: boolean;
}

/** What the student is in: the class period, an extension, a make-up, a make-up still ahead, or nothing. */
export type ExamWindowState = 'class' | 'extended' | 'makeup' | 'pending' | 'ended';

/**
 * openFor(X, t) (SDD §22.32.1) — the one place that decides whether a student may write now, and until when.
 *  1. class period running: no general end, not a make-up, and (untimed or t ≤ ends_at + grace);
 *  2. an extension: t ≤ (general end ?? ends_at) + extra + grace (no deadline yet while an untimed class runs);
 *  3. a make-up window: starts ≤ t ≤ ends + grace.
 * `ends_at` is the student's deadline (null = none yet). `phase` is the unit's (DO) or D1 status.
 */
export function examAccess(
  t: Pick<ExamTiming, 'phase' | 'now' | 'endsAt' | 'generalEndedAt' | 'makeup'>,
  personal: PersonalWindow | null,
): { open: boolean; ends_at: number | null; state: ExamWindowState } {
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
  // The class period was ended while others still write: the class gets the same moment to send its papers.
  const justEnded =
    !input.makeup && input.generalEndedAt !== null && input.now <= input.generalEndedAt + examCloseGrace(input.generalEndReason ?? 'timer');
  if (!justEnded && !examAccess(input, input.personal ?? null).open) return 'live.errTimeUp';
  if (input.handedIn && !input.allowRevise) return 'live.errAlreadyAnswered';
  return null;
}
