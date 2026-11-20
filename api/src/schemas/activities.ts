import { z } from 'zod';
import { pageQuery } from '../lib/cursor';
import { POLICY } from '../lib/policy';
import { uuid } from './common';

export const optionInput = z.object({
  label: z.string().trim().min(1, 'activities.validation.optionLabelRequired').max(500, 'activities.validation.optionLabelTooLong'),
  is_correct: z.boolean().default(false),
});

export const itemInput = z.object({
  type: z.enum(['single', 'multi', 'text'], 'activities.validation.itemType'),
  prompt: z.string().max(POLICY.PROMPT_MAX_CHARS, 'activities.validation.promptTooLong').default(''),
  max_chars: z.number().int().min(1).max(POLICY.TEXT_ANSWER_MAX_CHARS).optional(),
  options: z.array(optionInput).max(POLICY.OPTIONS_MAX, 'activities.validation.tooManyOptions').default([]),
});
export type ItemInput = z.output<typeof itemInput>;

const definition = {
  title: z.string().trim().min(1).max(200).optional(),
  folder_id: uuid.nullable().optional(),
  status: z.enum(['draft', 'ready']).default('ready'),
  anonymous: z.boolean().default(false),
  allow_revise: z.boolean().default(false),
  show_names: z.boolean().default(false),
  duration_sec: z
    .number()
    .int()
    .min(1)
    .max(POLICY.LIVE_DURATION_MAX / 1000, 'activities.validation.durationTooLong')
    .nullable()
    .optional(),
  // MVP: `question` holds exactly one item (sets / exams arrive in v1.1).
  items: z.array(itemInput).length(1, 'activities.validation.questionNeedsOneItem'),
};

export const createActivityBody = z.object({ kind: z.literal('question').default('question'), ...definition });
export type CreateActivityInput = z.output<typeof createActivityBody>;

/** Full replacement; content fields are only honoured in draft/ready (SDD §11.1). */
export const updateActivityBody = z.object({
  rev: z.number().int().min(0),
  title: definition.title,
  folder_id: definition.folder_id,
  status: z.enum(['draft', 'ready']).optional(),
  anonymous: z.boolean().optional(),
  allow_revise: z.boolean().optional(),
  show_names: z.boolean().optional(),
  duration_sec: definition.duration_sec,
  items: definition.items.optional(),
});
export type UpdateActivityInput = z.output<typeof updateActivityBody>;

export const listActivitiesQuery = pageQuery.extend({
  folder: uuid.optional(),
  status: z.enum(['draft', 'ready', 'open', 'closing', 'flushing', 'flush_failed', 'closed']).optional(),
});

export const openActivityBody = z.object({
  duration_sec: definition.duration_sec,
  allow_revise: z.boolean().optional(),
});

export const liveActivityBody = z
  .object({
    revealed: z.boolean().optional(),
    show_names: z.boolean().optional(),
    allow_revise: z.boolean().optional(),
    extend_sec: z
      .number()
      .int()
      .min(1)
      .max(POLICY.LIVE_DURATION_MAX / 1000)
      .optional(),
  })
  .refine((b) => b.revealed !== undefined || b.show_names !== undefined || b.allow_revise !== undefined || b.extend_sec !== undefined, {
    message: 'common.validation.nothingToUpdate',
  });

export const answerBody = z.object({
  item_id: uuid,
  answer: z.union([
    z.object({ options: z.array(uuid).min(1).max(POLICY.OPTIONS_MAX) }).strict(),
    z.object({ text: z.string().max(POLICY.TEXT_ANSWER_MAX_CHARS * 4) }).strict(),
  ]),
  expected_rev: z.number().int().min(0).optional(),
});

export const responsesQuery = pageQuery.extend({ item: uuid.optional(), view: z.enum(['console', 'projector']).default('console') });
