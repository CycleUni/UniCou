/** Anonymous Q&A wall (SDD §22.21; T-INT-05/06, S-INT-03/04). Messages are i18n keys (SDD §7 #16). */
import { z } from 'zod';
import { POLICY } from '../lib/policy';
import { uuid } from './common';

export const qaParams = z.object({ cid: uuid, qid: uuid });

export const qaSwitchBody = z.object({ open: z.boolean('qa.validation.open') }).strict();

/** Trimmed; length in characters (code points), so an emoji counts once. */
export const qaAskBody = z
  .object({
    text: z
      .string('qa.validation.text')
      .trim()
      .min(1, 'qa.validation.text')
      .refine((s) => Array.from(s).length <= POLICY.LIVE_QA_MAX_CHARS, 'qa.validation.textTooLong'),
  })
  .strict();

export const qaVoteBody = z.object({ up: z.boolean('qa.validation.up') }).strict();

/** Staff moderation: at least one flag. */
export const qaModerateBody = z
  .object({
    answered: z.boolean('qa.validation.flag').optional(),
    pinned: z.boolean('qa.validation.flag').optional(),
    hidden: z.boolean('qa.validation.flag').optional(),
  })
  .strict()
  .refine((b) => b.answered !== undefined || b.pinned !== undefined || b.hidden !== undefined, 'qa.validation.flag');
