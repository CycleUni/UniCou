/**
 * 1 when the chosen options are exactly the key, 0 otherwise; null without a key (excluded from the correct-rate
 * denominator). With `anyOne` (a single-choice item) one chosen option that is in the key is enough: such an item has
 * one key unless a correction accepted more (SDD §22.58). Shared by answering and by every later re-marking.
 */
export function choiceCorrectness(chosen: readonly string[], correct: readonly string[], anyOne = false): number | null {
  if (correct.length === 0) return null;
  if (anyOne) return Number(chosen.length === 1 && correct.includes(chosen[0] as string));
  return Number(correct.length === chosen.length && correct.every((id) => chosen.includes(id)));
}
