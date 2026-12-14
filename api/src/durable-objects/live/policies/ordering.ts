/**
 * Ordering questions (P1-31, SDD §22.59) — pure. The teacher writes 4–6 steps in their correct order; one run of
 * consecutive steps may be marked interchangeable. Formative only: an answer is never marked right or wrong and never
 * scored; once answering has stopped the class's orders are turned into a diagnosis (which neighbours were swapped).
 */

export interface OrderingStep {
  id: string;
  text: string;
}

export interface OrderingSpec {
  /** In the correct order — the answer key. */
  steps: OrderingStep[];
  /** Indexes into `steps` of the one group whose order among themselves does not matter (consecutive; may be empty). */
  interchangeable: number[];
  /** The ids in the order the cards are first shown: shuffled when the item was saved, never an accepted order. */
  shown: string[];
}

/** What an editor sends: the texts in their correct order and the group (ids and `shown` are the server's). */
export interface OrderingDraft {
  steps: { text: string }[];
  interchangeable: number[];
}

export interface OrderingAnswer {
  order: string[];
  /** The one step the student is least sure about. */
  unsure?: string | undefined;
}

/** Each step's rank in the key; the interchangeable steps share the rank of the first of them. */
export function ranks(spec: Pick<OrderingDraft, 'steps' | 'interchangeable'>): number[] {
  const first = Math.min(...spec.interchangeable);
  return spec.steps.map((_, i) => (spec.interchangeable.includes(i) ? first : i));
}

/** A random number in [0, n), from the platform's CSPRNG. */
const randomBelow = (n: number) => (crypto.getRandomValues(new Uint32Array(1))[0] as number) % n;

/**
 * The stored form of what the editor sent: new random ids (an id must say nothing about a step's position) and a
 * shuffled first view that is not already a correct answer.
 */
export function storedOrdering(draft: OrderingDraft): OrderingSpec {
  const ids = new Set<string>();
  while (ids.size < draft.steps.length) ids.add(crypto.randomUUID().slice(0, 8));
  const steps = [...ids].map((id, i) => ({ id, text: (draft.steps[i] as { text: string }).text }));
  const rank = ranks(draft);
  const order = steps.map((_, i) => i);
  const accepted = () => order.every((s, p) => p === 0 || (rank[order[p - 1] as number] as number) <= (rank[s] as number));
  // At least two ranks (checked on input), so some order is not accepted.
  do {
    for (let i = order.length - 1; i > 0; i--) {
      const j = randomBelow(i + 1);
      [order[i], order[j]] = [order[j] as number, order[i] as number];
    }
  } while (accepted());
  return {
    steps,
    interchangeable: [...draft.interchangeable].sort((a, b) => a - b),
    shown: order.map((i) => (steps[i] as OrderingStep).id),
  };
}

/** The cards as anyone may see them before the key: shuffled, with nothing about where they belong. */
export function shownCards(spec: OrderingSpec): OrderingStep[] {
  const byId = new Map(spec.steps.map((s) => [s.id, s]));
  return spec.shown.flatMap((id) => {
    const s = byId.get(id);
    return s === undefined ? [] : [{ id: s.id, text: s.text }];
  });
}

/** The accepted answer, or null when it is not every step exactly once (and `unsure`, if given, one of them). */
export function checkOrder(spec: OrderingSpec, answer: OrderingAnswer): OrderingAnswer | null {
  const ids = new Set(spec.steps.map((s) => s.id));
  const { order, unsure } = answer;
  if (order.length !== ids.size || new Set(order).size !== order.length || !order.every((id) => ids.has(id))) return null;
  if (unsure !== undefined && !ids.has(unsure)) return null;
  return unsure === undefined ? { order: [...order] } : { order: [...order], unsure };
}

export interface OrderingDiagnosis {
  /** Answers counted. */
  count: number;
  /** In the key's order. `correct_count`: answers that put the step where it belongs (anywhere in its group's places). */
  steps: { id: string; correct_count: number; unsure_count: number }[];
  /** Up to three pairs of neighbouring steps of the key that were most often the other way round. */
  reversed_pairs: { first_id: string; second_id: string; count: number }[];
  /** Answers by Kendall distance: how many pairs of steps are in the wrong order (pairs within the group never are). */
  distance: { zero: number; one_two: number; three_plus: number };
  /** Preview only, never a score: the average share of pairs in the right order (0–1). Null without answers. */
  partial_credit_avg: number | null;
}

/** Each step's rank in the key, by id. */
const rankById = (spec: OrderingSpec, rank = ranks(spec)) => new Map(spec.steps.map((s, i) => [s.id, rank[i] as number]));

/** How many pairs of steps `order` has the wrong way round. `rankOf`: the key's ranks, when already worked out. */
export function kendallDistance(
  spec: OrderingSpec,
  order: readonly string[],
  rankOf: ReadonlyMap<string, number> = rankById(spec),
): number {
  let n = 0;
  for (let i = 0; i < order.length; i++)
    for (let j = i + 1; j < order.length; j++) if ((rankOf.get(order[i] as string) ?? 0) > (rankOf.get(order[j] as string) ?? 0)) n++;
  return n;
}

export function diagnoseOrdering(spec: OrderingSpec, answerJsons: readonly string[]): OrderingDiagnosis {
  const rank = ranks(spec);
  const rankOf = rankById(spec, rank);
  const size = new Map<number, number>();
  for (const r of rank) size.set(r, (size.get(r) ?? 0) + 1);
  const groupSize = Math.max(spec.interchangeable.length, 1);
  const pairsTotal = (spec.steps.length * (spec.steps.length - 1) - groupSize * (groupSize - 1)) / 2;
  const levels = [...size.keys()].sort((a, b) => a - b);
  const at = (level: number) => spec.steps.filter((_, i) => rank[i] === level).map((s) => s.id);
  // Neighbours in the key: every step of one rank against every step of the next.
  const pairs = levels
    .slice(1)
    .flatMap((level, k) =>
      at(levels[k] as number).flatMap((first) => at(level).map((second) => ({ first_id: first, second_id: second, count: 0 }))),
    );
  const steps = spec.steps.map((s) => ({ id: s.id, correct_count: 0, unsure_count: 0 }));
  const distance = { zero: 0, one_two: 0, three_plus: 0 };
  let count = 0;
  let share = 0;
  for (const json of answerJsons) {
    const { order, unsure } = JSON.parse(json) as OrderingAnswer;
    const position = new Map(order.map((id, p) => [id, p]));
    count++;
    spec.steps.forEach((s, i) => {
      const p = position.get(s.id) ?? -1;
      const from = rank[i] as number;
      const step = steps[i] as (typeof steps)[number];
      if (p >= from && p < from + (size.get(from) ?? 1)) step.correct_count++;
      if (unsure === s.id) step.unsure_count++;
    });
    for (const pair of pairs) if ((position.get(pair.second_id) ?? 0) < (position.get(pair.first_id) ?? 0)) pair.count++;
    const d = kendallDistance(spec, order, rankOf);
    if (d === 0) distance.zero++;
    else if (d <= 2) distance.one_two++;
    else distance.three_plus++;
    share += 1 - d / pairsTotal;
  }
  return {
    count,
    steps,
    // Stable: ties keep the key's order.
    reversed_pairs: pairs
      .filter((p) => p.count > 0)
      .sort((a, b) => b.count - a.count)
      .slice(0, 3),
    distance,
    partial_credit_avg: count === 0 ? null : Math.round((share / count) * 1000) / 1000,
  };
}
