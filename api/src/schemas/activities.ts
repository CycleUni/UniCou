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
  // `question` holds exactly one item (checked per kind below); a `set` holds 1…ITEMS_PER_ACTIVITY_MAX (T-QST-11, D-20).
  items: z
    .array(itemInput)
    .min(1, 'activities.validation.itemsRequired')
    .max(POLICY.ITEMS_PER_ACTIVITY_MAX, 'activities.validation.tooManyItems'),
};

/** `question` / `quick` carry exactly one item. */
export const SINGLE_ITEM_KINDS = ['question', 'quick'] as const;

export const createActivityBody = z
  .object({ kind: z.enum(['question', 'set'], 'activities.validation.kind').default('question'), ...definition })
  .superRefine((b, ctx) => {
    if (b.kind === 'question' && b.items.length !== 1)
      ctx.addIssue({ code: 'custom', path: ['items'], message: 'activities.validation.questionNeedsOneItem' });
  });
/** Service-level input: `quick` is created only through POST /courses/{cid}/quick. */
export type CreateActivityInput = Omit<z.output<typeof createActivityBody>, 'kind'> & { kind: 'question' | 'quick' | 'set' };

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

// ── M5-B05: quick questions (T-QST-07), sets (T-QST-11), review (T-LIVE-11), export (T-LIVE-12) ──
export const QUICK_LABELS = ['A', 'B', 'C', 'D'] as const;

export const quickBody = z
  .object({
    /** single / multi get the fixed A–D options (D-20); text is a free answer. */
    type: z.enum(['single', 'multi', 'text'], 'activities.validation.itemType').default('single'),
    prompt: z.string().max(POLICY.PROMPT_MAX_CHARS, 'activities.validation.promptTooLong').default(''),
    title: definition.title,
    folder_id: definition.folder_id,
    /** Optional key, e.g. ["B"]; empty = no correct answer. */
    correct: z.array(z.enum(QUICK_LABELS, 'activities.validation.quickLabel')).max(4).default([]),
    anonymous: z.boolean().default(false),
    allow_revise: z.boolean().default(false),
    show_names: z.boolean().default(false),
    duration_sec: definition.duration_sec,
    max_chars: z.number().int().min(1).max(POLICY.TEXT_ANSWER_MAX_CHARS).optional(),
  })
  .superRefine((b, ctx) => {
    if (b.type === 'text' && b.correct.length > 0)
      ctx.addIssue({ code: 'custom', path: ['correct'], message: 'activities.validation.textHasNoOptions' });
    if (b.type === 'single' && b.correct.length > 1)
      ctx.addIssue({ code: 'custom', path: ['correct'], message: 'activities.validation.singleOneCorrect' });
    if (new Set(b.correct).size !== b.correct.length)
      ctx.addIssue({ code: 'custom', path: ['correct'], message: 'activities.validation.duplicateLabel' });
  });
export type QuickInput = z.output<typeof quickBody>;

/** Whole-set submission (T-QST-11). Items left out keep their previous answer (or stay unanswered). */
export const submissionBody = z
  .object({
    answers: z
      .array(answerBody.pick({ item_id: true, answer: true }))
      .min(1, 'live.validation.answersRequired')
      .max(POLICY.ITEMS_PER_ACTIVITY_MAX),
  })
  .superRefine((b, ctx) => {
    if (new Set(b.answers.map((a) => a.item_id)).size !== b.answers.length)
      ctx.addIssue({ code: 'custom', path: ['answers'], message: 'live.validation.duplicateItem' });
  });
export type SubmissionInput = z.output<typeof submissionBody>;

export const reviewQuery = z.object({ run_no: z.coerce.number().int().min(1).optional() });

export const activityExportBody = z.object({ format: z.enum(['csv', 'xlsx']).default('csv') });

export const responsesQuery = pageQuery.extend({ item: uuid.optional(), view: z.enum(['console', 'projector']).default('console') });
