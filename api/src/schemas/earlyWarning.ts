/** Week-4 early-warning draft (P1-28, SDD §22.60). Messages are i18n keys (SDD §7 #16). */
import * as z from 'zod';
import { uuid } from './common';

export const earlyWarningStudentParams = z.object({ cid: uuid, uid: uuid });

export const earlyWarningDecisionBody = z.strictObject({
  /** null takes the decision back: the student returns to "waiting". */
  decision: z.enum(['confirmed', 'excluded']).nullable(),
  /** For the tutor; printed on the hand-off sheet. */
  note: z.string().trim().max(500, 'earlyWarning.validation.noteTooLong').nullable().optional(),
});
