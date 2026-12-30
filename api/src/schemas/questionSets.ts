/** Personal question sets (SDD §22.72). The rules of a question are the file import's, so any stored question can be added to a course. */
import * as z from 'zod';
import { normalizeTextKey, textKeyAnswers } from '../durable-objects/live/policies/exam';
import { POLICY } from '../lib/policy';
import { DAY, now } from '../lib/time';
import { optionInput, tagsInput } from './activities';
import { uuid } from './common';

const itemId = uuid.transform((v) => v.toLowerCase());
const fileId = uuid.transform((v) => v.toLowerCase());
/** NUL and unpaired surrogates are valid in a JSON request but not in a JSONB column. */
export const storable = (v: string): string => v.replaceAll('\0', '').replace(/\p{Cs}/gu, '');
const line = z.string().transform(storable);

export interface SetOption {
  /** Unique within its question. */
  id: string;
  label: string;
  media_file_id: string | null;
  is_correct: boolean;
  misconception: string | null;
}
/** One stored question; also what the API returns. */
export interface SetItem {
  id: string;
  type: 'single' | 'multi' | 'text';
  prompt: string;
  media_file_id: string | null;
  options: SetOption[];
  allow_other: boolean;
  /** Accepted answers of a `text` question, one per line; null = the person marks it themselves. */
  correct_text: string | null;
  tags: string[];
  chapter: string | null;
}
export type ProgressMap = Record<string, { last_correct: boolean; wrong_count: number; at: number }>;

const title = 'qset.validation.title';
export const setTitle = line.pipe(z.string().trim().min(1, title).max(POLICY.QUESTION_SET_TITLE_MAX_CHARS, title));

const optionId = 'qset.validation.optionId';
const setOption = z.strictObject({
  id: z
    .string(optionId)
    .regex(/^[A-Za-z0-9_-]{1,36}$/, optionId)
    .optional(),
  label: line.pipe(optionInput.shape.label),
  media_file_id: fileId.nullable().optional(),
  is_correct: optionInput.shape.is_correct,
  misconception: optionInput.shape.misconception,
});

const setItem = z
  .strictObject({
    id: itemId.optional(),
    type: z.enum(['single', 'multi', 'text'], 'activities.validation.itemType'),
    prompt: line.pipe(
      z.string().trim().min(1, 'activities.validation.promptRequired').max(POLICY.PROMPT_MAX_CHARS, 'activities.validation.promptTooLong'),
    ),
    media_file_id: fileId.nullable().optional(),
    options: z.array(setOption).max(POLICY.OPTIONS_MAX, 'activities.validation.tooManyOptions').default([]),
    allow_other: z.boolean('activities.validation.allowOther').default(false),
    correct_text: line
      .pipe(z.string().max(POLICY.TEXT_KEY_MAX_CHARS, 'exam.validation.keyTooLong'))
      .nullable()
      .default(null)
      .transform(normalizeTextKey),
    tags: tagsInput.default([]),
    chapter: line
      .pipe(z.string().trim().max(50, 'qimport.validation.folderTooLong'))
      .nullable()
      .default(null)
      .transform((v) => v || null),
  })
  .superRefine((it, ctx) => {
    const issue = (path: string, message: string) => {
      ctx.addIssue({ code: 'custom', path: [path], message });
    };
    if (it.type === 'text') {
      if (it.options.length > 0) issue('options', 'activities.validation.textHasNoOptions');
      if (textKeyAnswers(it.correct_text).length > POLICY.TEXT_KEY_ANSWERS_MAX) issue('correct_text', 'exam.validation.keyTooManyAnswers');
    } else {
      if (it.options.length < 2) issue('options', 'activities.validation.needTwoOptions');
      if (it.type === 'single' && it.options.filter((o) => o.is_correct).length > 1)
        issue('options', 'activities.validation.singleOneCorrect');
      if (it.correct_text !== null) issue('correct_text', 'exam.validation.keyTextOnly');
      const ids = it.options.flatMap((o) => (o.id === undefined ? [] : [o.id]));
      if (new Set(ids).size !== ids.length) issue('options', optionId);
    }
    if (it.allow_other && it.type !== 'single') issue('allow_other', 'activities.validation.allowOtherType');
  });
export type SetItemInput = z.output<typeof setItem>;

const uniqueItemIds = (items: readonly SetItemInput[]): boolean => {
  const ids = items.flatMap((i) => (i.id === undefined ? [] : [i.id]));
  return new Set(ids).size === ids.length;
};
const setItems = z
  .array(setItem, 'qset.validation.items')
  .max(POLICY.QUESTION_SET_ITEMS_MAX, 'qset.validation.tooManyItems')
  .refine(uniqueItemIds, 'qset.validation.duplicateItem');

/** JSON create without a file; `items` may be left out (an empty set to fill in later). */
export const questionSetCreateBody = z.strictObject({ title: setTitle, items: setItems.default([]) });
/** JSON form of a csv upload. */
export const questionSetCsvBody = z.strictObject({ title: setTitle, csv: z.string().min(1, 'qimport.validation.fileEmpty') });
/** A raw file carries its title here. */
export const questionSetImportQuery = z.object({
  title: setTitle.optional(),
  /** QTI only: import the items that can be imported and leave the others out. */
  skip_invalid: z.enum(['0', '1'], 'qimport.validation.skipInvalid').default('0'),
});

/** Turning the link on; `renew` replaces one that is already on. */
export const questionSetShareBody = z.strictObject({ renew: z.boolean('common.validation.invalidValue').default(false) });
/** The token of a share link. A malformed one is answered like a wrong one (404), so only its length is checked here. */
export const sharedSetBody = z.strictObject({
  token: z.string('common.validation.invalidValue').max(200, 'common.validation.invalidValue'),
});
/** A picture referenced by a shared question set (SDD §22.95). */
export const sharedSetPictureBody = z.strictObject({
  token: z.string('common.validation.invalidValue').max(200, 'common.validation.invalidValue'),
  file_id: fileId,
});

/** The whole set, for PUT. */
export const questionSetPutBody = z.strictObject({ title: setTitle, items: setItems });
export const questionSetPatchBody = z
  .strictObject({ rev: z.number().int().min(0), title: setTitle.optional(), items: setItems.optional() })
  .refine((b) => b.title !== undefined || b.items !== undefined, { error: 'common.validation.nothingToUpdate' });
/** Adding questions without sending the whole set (SDD §22.95). */
export const questionSetAppendItemsBody = z.strictObject({
  items: z
    .array(setItem, 'qset.validation.items')
    .min(1, 'qset.validation.items')
    .max(POLICY.QUESTION_IMPORT_MAX_ROWS, 'qset.validation.tooManyItems')
    .refine(uniqueItemIds, 'qset.validation.duplicateItem'),
});
/** Removing questions by id (takes an append back). */
export const questionSetDeleteItemsBody = z.strictObject({
  item_ids: z
    .array(itemId, 'qset.validation.itemIds')
    .min(1, 'qset.validation.itemIds')
    .max(POLICY.QUESTION_IMPORT_MAX_ROWS, 'qset.validation.itemIds')
    .transform((ids) => [...new Set(ids)]),
});

const progress = 'qset.validation.progress';
const practisedAt = z
  .number(progress)
  .int(progress)
  .min(1, progress)
  .refine((v) => v <= now() + DAY, progress);
const count = z.number(progress).int(progress).max(POLICY.QUESTION_SET_ITEMS_MAX, progress);
/** Compared as text in the stored history. */
const sessionId = z.uuid(progress).toLowerCase();
/** One finished round of practice (SDD §22.99). The client makes the id, so that sending it again does not count it twice. */
const practiceSession = z
  .strictObject(
    {
      id: sessionId,
      at: practisedAt,
      /** Questions with a result, and how many of them were right. */
      scored: count.min(1, progress),
      right: count.min(0, progress),
      /** Only questions answered wrong before: its share of right answers says less. */
      only_wrong: z.boolean(progress).default(false),
    },
    progress,
  )
  .refine((s) => s.right <= s.scored, progress);
/** As stored; the server says where it came from. */
export type PracticeRound = z.output<typeof practiceSession> & { via: 'app' | 'mcp' };

export const questionSetProgressBody = z.strictObject({
  items: z
    .record(
      itemId,
      z.strictObject(
        {
          last_correct: z.boolean(progress),
          wrong_count: z.number(progress).int(progress).min(0, progress).max(9999, progress),
          at: practisedAt,
        },
        progress,
      ),
      progress,
    )
    .refine((m) => Object.keys(m).length <= POLICY.QUESTION_SET_ITEMS_MAX, progress),
  /** Rounds to add to the history. */
  sessions: z
    .array(practiceSession, progress)
    .max(POLICY.QUESTION_SET_ROUNDS_PER_SAVE, progress)
    .refine((a) => new Set(a.map((s) => s.id)).size === a.length, progress)
    .optional(),
  /** Rounds to take out of it again: taking back what an AI tool recorded. */
  forget_sessions: z.array(sessionId, progress).max(POLICY.QUESTION_SET_ROUNDS_PER_SAVE, progress).optional(),
});

export const addToCourseBody = z.strictObject({
  course_id: uuid,
  item_ids: z
    .array(itemId, 'qset.validation.itemIds')
    .min(1, 'qset.validation.itemIds')
    .max(POLICY.QUESTION_IMPORT_MAX_ROWS, 'qset.validation.itemIds')
    .transform((ids) => [...new Set(ids)]),
  folder_id: uuid.nullable().optional(),
  status: z.enum(['draft', 'ready'], 'qimport.validation.status').default('ready'),
});
