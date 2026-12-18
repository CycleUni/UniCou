/**
 * Request-size caps per route class. Kept separate from POLICY so routes import a narrow surface.
 * readCapped() enforces these while streaming, before any parsing.
 */
import { POLICY } from './policy';

export const BODY_LIMITS = {
  json: POLICY.JSON_BODY_MAX,
  submission: POLICY.SUBMISSION_BODY_MAX,
  examDraft: POLICY.EXAM_DRAFT_BODY_MAX,
  rosterImport: POLICY.ROSTER_IMPORT_BODY_MAX,
  questionImport: POLICY.QUESTION_IMPORT_BODY_MAX,
  qtiImport: POLICY.QTI_IMPORT_BODY_MAX,
  gradebook: POLICY.GRADEBOOK_BODY_MAX,
} as const;

export type BodyLimitKind = keyof typeof BODY_LIMITS;

export function clampPageLimit(requested: number | undefined): number {
  if (requested === undefined || !Number.isFinite(requested)) return POLICY.PAGE_LIMIT_DEFAULT;
  return Math.min(Math.max(Math.trunc(requested), 1), POLICY.PAGE_LIMIT_MAX);
}
