/** The editor's preview of a parametric question (P1-6): three possible students' versions. Writes nothing. */
import { drawValues, expectedAnswer, fillPrompt } from '../../durable-objects/live/policies/numeric';
import type { NumericPreviewInput } from '../../schemas/questionTypes';

const SAMPLES = 3;

export function previewNumeric({ prompt, numeric }: NumericPreviewInput) {
  return {
    samples: Array.from({ length: SAMPLES }, () => {
      const values = drawValues(numeric, `preview:${crypto.randomUUID()}`);
      return { values, prompt: fillPrompt(prompt, numeric, values), answer: expectedAnswer(numeric, values) };
    }),
  };
}
