/**
 * Random draws (T-INT-01, T-INT-02, S-INT-01; SDD §10.10). The Worker hands the DO the eligible roster
 * (active students, or the default groups with their active members); the DO picks without replacement
 * using crypto.getRandomValues (rejection sampling, so every candidate is equally likely) and broadcasts
 * one `draw.result` event. The event is stored once; `you` is added per recipient when it is sent.
 */

export type DrawScope = 'all' | 'group' | 'answered' | 'option';

export interface DrawUser {
  user_id: string;
  display_name: string;
  seat_no: number | null;
}

export interface DrawGroup {
  group_id: string;
  name: string;
  members: DrawUser[];
}

export interface DrawInput {
  courseId: string;
  drawId: string;
  scope: DrawScope;
  activityId: string | null;
  /** scope option (T-INT-03): the option whose pickers form the pool. */
  optionId?: string | null;
  /** scope option, instead of optionId: the single-choice item whose "Other" answerers form the pool (T-QST-13). */
  otherItemId?: string | null;
  count: number;
  /** Active students of the course (scope all / answered). */
  students: DrawUser[];
  /** Default groups that have at least one active student (scope group). */
  groups: DrawGroup[];
  /**
   * scope answered / option while the activity is live: the DO keeps only students with an answer (that
   * picked `optionId`) in the unit's current run. false → `students` is already the respondent list (read from D1 after settle).
   */
  answeredLive: boolean;
}

/** `draw.result` data (and the POST response body, without `you`). */
export interface DrawResult {
  draw_id: string;
  scope: DrawScope;
  activity_id: string | null;
  option_id: string | null;
  /** The item whose "Other" answerers were drawn from (scope option without option_id). */
  other_item_id: string | null;
  requested: number;
  pool_size: number;
  drawn_at: number;
  /** Drawn students in draw order (scope all / answered; empty for group). */
  users: DrawUser[];
  /** Drawn groups in draw order (scope group; empty otherwise). */
  groups: DrawGroup[];
}

/** True when a stored `answer_json` (`{options: [...]}`) picked the option (T-INT-03). */
export function pickedOption(answerJson: string, optionId: string): boolean {
  try {
    const a = JSON.parse(answerJson) as { options?: unknown };
    return Array.isArray(a.options) && a.options.includes(optionId);
  } catch {
    return false;
  }
}

/** True when a stored answer chose "Other" (`{options: [], other: "…"}`, T-QST-13). */
export function pickedOther(answerJson: string): boolean {
  try {
    const a = JSON.parse(answerJson) as { other?: unknown };
    return typeof a.other === 'string';
  } catch {
    return false;
  }
}

export const DRAW_EVENT = 'draw.result';

/** Uniform integer in [0, n) from crypto.getRandomValues; rejects the biased tail of the 32-bit range. */
export function randomBelow(n: number): number {
  if (!Number.isInteger(n) || n <= 0 || n > 0x1_0000_0000) throw new RangeError('randomBelow: bad bound');
  const limit = 0x1_0000_0000 - (0x1_0000_0000 % n);
  const buf = new Uint32Array(1);
  for (;;) {
    crypto.getRandomValues(buf);
    const v = buf[0] ?? 0;
    if (v < limit) return v % n;
  }
}

/** k distinct elements, uniformly at random, in draw order (partial Fisher–Yates on a copy). */
export function pickDistinct<T>(pool: readonly T[], k: number): T[] {
  const a = pool.slice();
  const take = Math.min(Math.max(k, 0), a.length);
  for (let i = 0; i < take; i++) {
    const j = i + randomBelow(a.length - i);
    const tmp = a[i] as T;
    a[i] = a[j] as T;
    a[j] = tmp;
  }
  return a.slice(0, take);
}

/** Builds the result; `answered` (live respondents) narrows `students` when given. */
export function runDraw(input: DrawInput, answered: ReadonlySet<string> | null, t: number): DrawResult | null {
  const base = {
    draw_id: input.drawId,
    scope: input.scope,
    activity_id: input.activityId,
    option_id: input.optionId ?? null,
    other_item_id: input.otherItemId ?? null,
    requested: input.count,
    drawn_at: t,
  };
  if (input.scope === 'group') {
    const pool = input.groups.filter((g) => g.members.length > 0);
    if (pool.length === 0) return null;
    return { ...base, pool_size: pool.length, users: [], groups: pickDistinct(pool, input.count) };
  }
  const pool = answered === null ? input.students : input.students.filter((s) => answered.has(s.user_id));
  if (pool.length === 0) return null;
  return { ...base, pool_size: pool.length, users: pickDistinct(pool, input.count), groups: [] };
}

/** Per-recipient view of a stored `draw.result`: `you` is true when the recipient was drawn (or is in a drawn group). */
export function personalizeDraw(data: DrawResult, uid: string): DrawResult & { you: boolean } {
  const you = data.users.some((u) => u.user_id === uid) || data.groups.some((g) => g.members.some((m) => m.user_id === uid));
  return { ...data, you };
}
