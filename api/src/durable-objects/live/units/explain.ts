/**
 * The optional one-line reason next to a choice answer (SDD §22.54.3). Kept inside `answer_json` like the confidence,
 * so it flushes with the answer without new columns. It never leaves with an answer: staff read the reasons of a
 * closed question as a separate list without names or ids, and a student reads only their own.
 */
export const REASON_MAX_CHARS = 30;

export function withReason(answerJson: string, reason: string | undefined): string {
  return reason ? JSON.stringify({ ...(JSON.parse(answerJson) as object), reason }) : answerJson;
}
