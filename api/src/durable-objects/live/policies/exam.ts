/**
 * Scored exams (T-EXAM-02～04; D-06) — pure. Per-student order comes from a deterministic seed, so a reload
 * (or a DO restart) shows the same order; answers reference option ids, so scoring never depends on order.
 */
import { POLICY } from '../../../lib/policy';

export type MultiScoring = 'all_or_nothing' | 'per_option';

export interface ExamSettings {
  shuffle_items: boolean;
  shuffle_options: boolean;
  /** D-06: default all-or-nothing; per_option scores every option independently, never negative. */
  multi_scoring: MultiScoring;
  /** T-EXAM-11 防作弊設定: proctoring (T-EXAM-09 / S-EXAM-03) on for this exam. Off by default (SDD §22.30). */
  monitor: boolean;
}

export const DEFAULT_EXAM_SETTINGS: ExamSettings = {
  shuffle_items: false,
  shuffle_options: false,
  multi_scoring: POLICY.MULTI_SCORING_DEFAULT,
  monitor: false,
};

/** Exam settings out of activities.settings_json (unknown / missing keys → defaults). */
export function examSettingsOf(settingsJson: string | null | undefined): ExamSettings {
  let raw: Partial<ExamSettings> = {};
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
  };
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
 * whitespace is ignored; whitespace inside must match exactly ("多空格算零分": 'a  b' ≠ 'a b').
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
  },
  answerJson: string,
): { score: number | null; isCorrect: number | null } {
  if (!isKeyedText(item)) return { score: null, isCorrect: null };
  const a = JSON.parse(answerJson) as { text?: unknown };
  const ok = typeof a.text === 'string' && matchTextKey(item.correct_text, a.text) === true;
  const points = item.points ?? null;
  return { score: points === null ? null : ok ? points : 0, isCorrect: ok ? 1 : 0 };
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
 *  - single, and multi with all_or_nothing: full points iff the chosen set equals the key.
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
  const exact = key.size === picked.size && [...key].every((id) => picked.has(id));
  return exact ? item.points : 0;
}

/** Score of an accepted answer JSON (the DO stores it with the answer and flushes it to responses.score). */
export function scoreAnswerJson(
  item: {
    type: string;
    points?: number | null | undefined;
    require_image?: boolean | undefined;
    correct_text?: string | null | undefined;
    options: readonly { id: string; is_correct: boolean }[];
  },
  answerJson: string,
  rule: MultiScoring,
): number | null {
  // T-EXAM-07: a keyed text item is scored now, like a choice item.
  if (isKeyedText(item)) return scoreTextAnswerJson(item, answerJson).score;
  const a = JSON.parse(answerJson) as { options?: string[]; other?: string };
  // T-QST-13: an "Other" answer never earns points.
  if (typeof a.other === 'string') return isManualType(item.type) || item.points === null || item.points === undefined ? null : 0;
  return Array.isArray(a.options) ? scoreChoice(item, a.options, rule) : null;
}

/**
 * Hand-in window (SDD §10.4 rules 1, 2 and 5 for a whole paper, which may carry no answer at all).
 * Returns the rejection code or null.
 */
export function examWindow(input: {
  phase: string;
  now: number;
  endsAt: number | null;
  effectiveEndAt: number | null;
  closeReason: string | null;
  handedIn: boolean;
  allowRevise: boolean;
}): 'live.errClosed' | 'live.errTimeUp' | 'live.errAlreadyAnswered' | null {
  const grace = POLICY.LIVE_SUBMIT_GRACE_MS;
  if (input.phase !== 'open' && input.phase !== 'closing') return 'live.errClosed';
  if (input.endsAt !== null && input.now > input.endsAt + grace) return 'live.errTimeUp';
  if (input.phase === 'closing' && (input.effectiveEndAt === null || input.now > input.effectiveEndAt + grace))
    return input.closeReason === 'timer' ? 'live.errTimeUp' : 'live.errClosed';
  if (input.handedIn && !input.allowRevise) return 'live.errAlreadyAnswered';
  return null;
}
