import * as z from 'zod';
import { pageQuery } from '../lib/cursor';
import { hasScorePrecision, normalizeTextKey, textKeyAnswers } from '../durable-objects/live/policies/exam';
import { isNewItemType } from '../durable-objects/live/policies/questionTypes';
import { POLICY } from '../lib/policy';
import { REASON_MAX_CHARS } from '../durable-objects/live/units/explain';
import { CONFIDENCE_LEVELS } from '../durable-objects/live/units/learning';
import { uuid } from './common';
import { peerSettingsInput, type PeerSettingsInput } from './peer';
import { hotspotInput, numberAnswer, numericInput, orderAnswer, orderingInput, unknownPlaceholder, pointAnswer } from './questionTypes';

/** T-EXAM-13: a draw group key (stored on items, copied as is). */
export const DRAW_KEY_RE = /^[a-z0-9_-]{1,16}$/;

/** M5-B06: exam points / grades — 0…EXAM_POINTS_MAX, at most two decimals (T-EXAM-01). */
export const scoreValue = z
  .number('exam.validation.scoreNumber')
  .min(0, 'exam.validation.scoreRange')
  .max(POLICY.EXAM_POINTS_MAX, 'exam.validation.scoreRange')
  .refine(hasScorePrecision, 'exam.validation.scorePrecision');

/** SDD §22.94: a class end; whether it lies ahead is judged when the exam opens or is scheduled. */
const classEnd = z.number('exam.validation.latestEndAt').int('exam.validation.latestEndAt').positive('exam.validation.latestEndAt');

/** M5-B06: exam settings (T-EXAM-02 random order, T-EXAM-04 multi-choice scoring, D-06; T-EXAM-11 proctoring). */
export const examSettingsInput = z
  .object({
    shuffle_items: z.boolean().default(false),
    shuffle_options: z.boolean().default(false),
    multi_scoring: z.enum(['all_or_nothing', 'per_option'], 'exam.validation.multiScoring').default('all_or_nothing'),
    /** T-EXAM-11 (SDD §22.30): proctoring on; off by default, frozen once the exam is played (draft / ready only). */
    monitor: z.boolean('exam.validation.monitor').default(false),
    /** 0154: the Web asks for full screen when the paper starts and records leaving it (with the monitor on). */
    monitor_fullscreen: z.boolean('exam.validation.monitor').default(false),
    /** S-EXAM-01 (SDD §22.93): questions on one page of the paper; null = all on one page. */
    page_size: z
      .number('exam.validation.pageSize')
      .int('exam.validation.pageSize')
      .min(1, 'exam.validation.pageSize')
      .max(POLICY.EXAM_PAGE_SIZE_MAX, 'exam.validation.pageSize')
      .nullable()
      .default(null),
    /**
     * T-EXAM-13 (SDD §22.32.2): draw groups — each student gets `pick` items of the group's items (`items[].draw_group`).
     * Frozen once the exam is played, like the other settings.
     */
    draw_groups: z
      .array(
        z
          .object({
            key: z.string('exam.validation.drawGroups').regex(DRAW_KEY_RE, 'exam.validation.drawGroups'),
            title: z.string('exam.validation.drawGroups').trim().max(40, 'exam.validation.drawGroups').nullable().optional(),
            pick: z.number('exam.validation.drawPick').int('exam.validation.drawPick').min(1, 'exam.validation.drawPick'),
          })
          .strict(),
        'exam.validation.drawGroups',
      )
      .max(POLICY.EXAM_DRAW_GROUPS_MAX, 'exam.validation.drawGroups')
      .refine((gs) => new Set(gs.map((g) => g.key)).size === gs.length, 'exam.validation.drawGroups')
      .default([]),
    // SDD §22.94. No defaults here: an App that does not know these keys leaves them out, and then what is stored stays.
    /** What a student sees after the exam. */
    review: z.enum(['full', 'paper', 'score'], 'exam.validation.review').optional(),
    /** `personal`: `duration_sec` counts from each student's own start. */
    timing: z.enum(['personal', 'class'], 'exam.validation.timing').optional(),
    /** The class end of a `personal` exam (epoch ms); null = none. */
    latest_end_at: classEnd.nullable().optional(),
    /** The score marked so far with the hand-in. */
    score_on_submit: z.boolean('exam.validation.scoreOnSubmit').optional(),
    /** With the monitor on: the questions are hidden while the window is not in use. */
    cover_on_blur: z.boolean('exam.validation.monitor').optional(),
    /** With the monitor on: the student's number faintly over the paper. */
    watermark: z.boolean('exam.validation.monitor').optional(),
  })
  .strict();
export type ExamSettingsInput = z.output<typeof examSettingsInput>;

const misconceptionTag = z
  .string('activities.validation.misconceptionInvalid')
  .trim()
  .max(POLICY.MISCONCEPTION_MAX_CHARS, 'activities.validation.misconceptionTooLong')
  .refine((t) => !/\p{Cc}/u.test(t), 'activities.validation.misconceptionInvalid')
  .transform((v) => v || null);

/** Longest heading of a part (SDD §22.96), as the column's CHECK has it. */
export const SECTION_MAX_CHARS = 100;

/** Heading of a part of an exam or set: one line; blank = none. */
const sectionTitle = z
  .string('activities.validation.sectionInvalid')
  .trim()
  .max(SECTION_MAX_CHARS, 'activities.validation.sectionTooLong')
  .refine((t) => !/[\p{Cc}\p{Zl}\p{Zp}]/u.test(t), 'activities.validation.sectionInvalid')
  .transform((v) => v || null);

/** The marking reference (SDD §22.56.1): any lines of text; blank = none. */
const teacherNote = z
  .string('activities.validation.teacherNoteInvalid')
  .trim()
  .max(POLICY.TEACHER_NOTE_MAX_CHARS, 'activities.validation.teacherNoteTooLong')
  // Postgres can hold neither U+0000 nor half of a surrogate pair.
  .refine((t) => !/[^\P{Cc}\n\r\t]|\p{Cs}/u.test(t), 'activities.validation.teacherNoteInvalid')
  .transform((v) => v || null);

export const optionInput = z.object({
  label: z.string().trim().min(1, 'activities.validation.optionLabelRequired').max(500, 'activities.validation.optionLabelTooLong'),
  is_correct: z.boolean().default(false),
  /** T-QST-10: an `option_media` upload of this course. */
  media_file_id: uuid.nullable().optional(),
  /** SDD §22.41.1: what picking this wrong option suggests the student misunderstood (staff only). Blank = none. */
  misconception: misconceptionTag.nullable().optional(),
});

/** Item types that take an image answer `{file_id, note}` (T-QST-08, S-LIVE-07). */
export const IMAGE_ITEM_TYPES = ['text', 'image'] as const;

export const itemInput = z
  .object({
    // `image` = image answer item (always requires an image); `text` + require_image is the same answer shape.
    type: z.enum(['single', 'multi', 'text', 'image', 'hotspot', 'numeric', 'ordering'], 'activities.validation.itemType'),
    /** P1-31 (SDD §22.59): the steps of an `ordering` item, in their correct order. */
    ordering: orderingInput.nullable().optional(),
    /** P1-6 (SDD §22.53.3): variables, answer formula and tolerance of a `numeric` item. */
    numeric: numericInput.nullable().optional(),
    /** P1-5 (SDD §22.53.2): the correct regions of a `hotspot` item (its image is `media_file_id`). */
    hotspot: hotspotInput.nullable().optional(),
    prompt: z.string().max(POLICY.PROMPT_MAX_CHARS, 'activities.validation.promptTooLong').default(''),
    max_chars: z.number().int().min(1).max(POLICY.TEXT_ANSWER_MAX_CHARS).optional(),
    options: z.array(optionInput).max(POLICY.OPTIONS_MAX, 'activities.validation.tooManyOptions').default([]),
    /** T-QST-08: the answer must be an uploaded image (+ optional note). Implied by type `image`. */
    require_image: z.boolean('activities.validation.requireImage').default(false),
    /** T-QST-10: an `item_media` upload of this course shown with the prompt. */
    media_file_id: uuid.nullable().optional(),
    /** M5-B06 (exam): points of this item; required for an exam to be ready. */
    points: scoreValue.nullable().optional(),
    /** M5-B06 (exam, S-EXAM-02): an `explanation` upload shown to students after reveal. */
    explanation_file_id: uuid.nullable().optional(),
    /** T-QST-13: a single-choice item offers "Other" with a free answer (never counted correct). */
    allow_other: z.boolean('activities.validation.allowOther').default(false),
    /** T-EXAM-13 (exam): the draw group the item belongs to (a key of `exam.draw_groups`); null = every student gets it. */
    draw_group: z.string('exam.validation.drawGroupUnknown').regex(DRAW_KEY_RE, 'exam.validation.drawGroupUnknown').nullable().optional(),
    /**
     * SDD §22.96 (exam, set): heading of the part the item belongs to; consecutive items with the same one are a part. Null =
     * outside any part. Left out of every item by a client that does not know parts: the stored ones stay (`keptSections`).
     */
    section: sectionTitle.nullable().optional(),
    /** SDD §22.56.1: what an imported file said about the answer (staff only). Blank = none. */
    teacher_note: teacherNote.nullable().optional(),
    /**
     * T-EXAM-07 (SDD §22.31): accepted answers of an exam text item, one per line; scored automatically
     * (full points or 0). Blank / null = graded by hand. Stored with each line trimmed and blank lines dropped.
     */
    correct_text: z
      .string('exam.validation.keyText')
      .max(POLICY.TEXT_KEY_MAX_CHARS, 'exam.validation.keyTooLong')
      .nullable()
      .optional()
      .transform((v) => (v === undefined ? undefined : normalizeTextKey(v))),
  })
  .superRefine((it, ctx) => {
    if (it.correct_text !== undefined && it.correct_text !== null) {
      if (it.type !== 'text' || it.require_image)
        ctx.addIssue({ code: 'custom', path: ['correct_text'], message: 'exam.validation.keyTextOnly' });
      else if (textKeyAnswers(it.correct_text).length > POLICY.TEXT_KEY_ANSWERS_MAX)
        ctx.addIssue({ code: 'custom', path: ['correct_text'], message: 'exam.validation.keyTooManyAnswers' });
    }
    if (it.require_image && !(IMAGE_ITEM_TYPES as readonly string[]).includes(it.type))
      ctx.addIssue({ code: 'custom', path: ['require_image'], message: 'activities.validation.requireImageType' });
    if (it.hotspot != null && it.type !== 'hotspot')
      ctx.addIssue({ code: 'custom', path: ['hotspot'], message: 'activities.validation.hotspotType' });
    if (it.numeric != null && it.type !== 'numeric')
      ctx.addIssue({ code: 'custom', path: ['numeric'], message: 'activities.validation.numericType' });
    if (it.numeric != null && unknownPlaceholder(it.prompt, it.numeric))
      ctx.addIssue({ code: 'custom', path: ['prompt'], message: 'activities.validation.numericPlaceholder' });
    // Drafts too: an older App's editor sends the type without the steps, and saving that would wipe them.
    if (it.type === 'ordering' && it.ordering == null)
      ctx.addIssue({ code: 'custom', path: ['ordering'], message: 'activities.validation.orderingRequired' });
    if (it.ordering != null && it.type !== 'ordering')
      ctx.addIssue({ code: 'custom', path: ['ordering'], message: 'activities.validation.orderingType' });
    if (isNewItemType(it.type) && it.options.length > 0)
      ctx.addIssue({ code: 'custom', path: ['options'], message: 'activities.validation.textHasNoOptions' });
    if (it.allow_other && it.type !== 'single')
      ctx.addIssue({ code: 'custom', path: ['allow_other'], message: 'activities.validation.allowOtherType' });
  });
export type ItemInput = Omit<z.output<typeof itemInput>, 'require_image' | 'allow_other' | 'correct_text'> & {
  require_image?: boolean | undefined;
  allow_other?: boolean | undefined;
  correct_text?: string | null | undefined;
};

/**
 * Question tags (SDD §22.27): trimmed, unique, 1…TAG_MAX_CHARS characters each without control characters (they
 * would also overflow tags_json once JSON-escaped), at most TAGS_MAX once duplicates are dropped.
 */
export const tagsInput = z
  .array(
    z
      .string()
      .trim()
      .min(1, 'activities.validation.tagRequired')
      .max(POLICY.TAG_MAX_CHARS, 'activities.validation.tagTooLong')
      .refine((t) => !/\p{Cc}/u.test(t), 'activities.validation.tagInvalid'),
  )
  .max(POLICY.TAGS_MAX * 4, 'activities.validation.tooManyTags')
  .transform((tags) => [...new Set(tags)])
  .refine((tags) => tags.length <= POLICY.TAGS_MAX, 'activities.validation.tooManyTags');

const definition = {
  title: z.string().trim().min(1).max(200).optional(),
  folder_id: uuid.nullable().optional(),
  status: z.enum(['draft', 'ready']).default('ready'),
  /** T-QST-09: one answer per default group (snapshotted at play time, D-14). */
  answer_mode: z.enum(['individual', 'group'], 'activities.validation.answerMode').default('individual'),
  anonymous: z.boolean().default(false),
  allow_revise: z.boolean().default(false),
  show_names: z.boolean().default(false),
  tags: tagsInput.optional(),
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
  .object({
    kind: z.enum(['question', 'set', 'peer', 'exam'], 'activities.validation.kind').default('question'),
    ...definition,
    // A peer review (T-PEER-01) has no items; every other kind needs at least one (checked below).
    items: z.array(itemInput).max(POLICY.ITEMS_PER_ACTIVITY_MAX, 'activities.validation.tooManyItems').default([]),
    /** M5-B07: mode and criteria of a `peer` activity (T-PEER-01/02). */
    peer: peerSettingsInput.optional(),
    /** M5-B06: only for kind `exam` (ignored otherwise). */
    exam: examSettingsInput.optional(),
  })
  .superRefine((b, ctx) => {
    if (b.kind === 'peer') {
      for (const i of peerShapeIssues(b)) ctx.addIssue({ code: 'custom', ...i });
      return;
    }
    if (b.items.length === 0) ctx.addIssue({ code: 'custom', path: ['items'], message: 'activities.validation.itemsRequired' });
    if (b.kind === 'question' && b.items.length !== 1)
      ctx.addIssue({ code: 'custom', path: ['items'], message: 'activities.validation.questionNeedsOneItem' });
    if (b.peer !== undefined) ctx.addIssue({ code: 'custom', path: ['peer'], message: 'peer.validation.notPeer' });
    // An exam without a title would be named after its first question, which students could read in lists (titles.ts).
    if (b.kind === 'exam' && b.title === undefined)
      ctx.addIssue({ code: 'custom', path: ['title'], message: 'exam.validation.titleRequired' });
    // T-EXAM-01: a scored exam is never anonymous (CHECK in 0003) and is answered individually.
    if (b.kind === 'exam' && b.anonymous) ctx.addIssue({ code: 'custom', path: ['anonymous'], message: 'exam.validation.notAnonymous' });
    if (b.kind === 'exam' && b.answer_mode === 'group')
      ctx.addIssue({ code: 'custom', path: ['answer_mode'], message: 'exam.validation.individualOnly' });
  });
/** Peer reviews: no items, settings required, individual raters only (raters are individuals). */
function peerShapeIssues(b: { items: unknown[]; peer?: unknown; answer_mode?: string | undefined }) {
  const issues: { path: string[]; message: string }[] = [];
  if (b.items.length > 0) issues.push({ path: ['items'], message: 'peer.validation.noItems' });
  if (b.peer === undefined) issues.push({ path: ['peer'], message: 'peer.validation.settingsRequired' });
  if (b.answer_mode === 'group') issues.push({ path: ['answer_mode'], message: 'peer.validation.individualOnly' });
  return issues;
}
/** Service-level input: `quick` is created only through POST /courses/{cid}/quick. */
export type CreateActivityInput = Omit<z.output<typeof createActivityBody>, 'kind' | 'answer_mode' | 'items' | 'peer' | 'exam'> & {
  kind: 'question' | 'quick' | 'set' | 'peer' | 'exam';
  answer_mode?: 'individual' | 'group' | undefined;
  items: ItemInput[];
  peer?: PeerSettingsInput | undefined;
  exam?: ExamSettingsInput | undefined;
};

/** Full replacement; content fields are only honoured in draft/ready (SDD §11.1). */
export const updateActivityBody = z.object({
  rev: z.number().int().min(0),
  title: definition.title,
  folder_id: definition.folder_id,
  status: z.enum(['draft', 'ready']).optional(),
  answer_mode: z.enum(['individual', 'group'], 'activities.validation.answerMode').optional(),
  anonymous: z.boolean().optional(),
  allow_revise: z.boolean().optional(),
  show_names: z.boolean().optional(),
  tags: tagsInput.optional(),
  duration_sec: definition.duration_sec,
  items: definition.items.optional(),
  /** Peer reviews only; replaces mode and criteria (draft / ready, never played). */
  peer: peerSettingsInput.optional(),
  /** M5-B06: exam settings (kind `exam`, draft/ready only); replaces the stored settings. */
  exam: examSettingsInput.optional(),
});
export type UpdateActivityInput = z.output<typeof updateActivityBody>;

/**
 * SDD §22.48.2: PUT /activities/{aid}/misconceptions — the tags of the named options, whatever the activity's state.
 * Strict: nothing else about a question can be sent here.
 */
export const misconceptionsBody = z.strictObject({
  rev: z.number().int().min(0),
  options: z
    .array(
      z.strictObject({ option_id: uuid, misconception: misconceptionTag.nullable() }, 'activities.validation.misconceptionInvalid'),
      'activities.validation.misconceptionInvalid',
    )
    .min(1, 'activities.validation.misconceptionInvalid')
    .max(POLICY.ITEMS_PER_ACTIVITY_MAX * POLICY.OPTIONS_MAX, 'activities.validation.misconceptionInvalid'),
});
export type MisconceptionsInput = z.output<typeof misconceptionsBody>;

export const listActivitiesQuery = pageQuery.extend({
  folder: uuid.optional(),
  status: z.enum(['draft', 'ready', 'scheduled', 'open', 'closing', 'flushing', 'flush_failed', 'closed']).optional(),
  /** Only this kind (the student's exam list, the exams on the live tab). */
  kind: z.enum(['question', 'quick', 'set', 'peer', 'exam']).optional(),
  /** Only activities opened at or after this time (epoch ms): "opened today" on the live tab. */
  opened_since: z.coerce.number().int().nonnegative().optional(),
});

export const openActivityBody = z.object({
  duration_sec: definition.duration_sec,
  allow_revise: z.boolean().optional(),
  /** A `personal` exam (SDD §22.94): the class end to play with instead of the stored one; null = none. */
  latest_end_at: classEnd.nullable().optional(),
});

/** T-LIVE-14: epoch milliseconds, like every other timestamp in the API. */
export const scheduleActivityBody = z.object({
  open_at: z.number('live.validation.openAtPast').int('live.validation.openAtPast').positive('live.validation.openAtPast'),
  close_at: z
    .number('live.validation.closeAtRange')
    .int('live.validation.closeAtRange')
    .positive('live.validation.closeAtRange')
    .nullable()
    .optional(),
});

export const QUICK_LABELS = ['A', 'B', 'C', 'D'] as const;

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
    /**
     * Quick choice questions only: set (or change, or clear with []) the key while open or after the end,
     * typically together with `revealed: true`. Every answer is re-marked against it.
     */
    correct: z.array(z.enum(QUICK_LABELS, 'activities.validation.quickLabel')).max(4).optional(),
  })
  .refine(
    (b) =>
      b.revealed !== undefined ||
      b.show_names !== undefined ||
      b.allow_revise !== undefined ||
      b.extend_sec !== undefined ||
      b.correct !== undefined,
    { error: 'common.validation.nothingToUpdate' },
  )
  .superRefine((b, ctx) => {
    if (b.correct !== undefined && new Set(b.correct).size !== b.correct.length)
      ctx.addIssue({ code: 'custom', path: ['correct'], message: 'activities.validation.duplicateLabel' });
  });

export const answerBody = z.object({
  item_id: uuid,
  answer: z.union(
    [
      z.strictObject({ options: z.array(uuid).min(1).max(POLICY.OPTIONS_MAX) }),
      z.strictObject({ text: z.string().max(POLICY.TEXT_ANSWER_MAX_CHARS * 4) }),
      // Image answer (T-QST-08, S-LIVE-07): an own committed `answer_image` upload plus an optional note.
      z
        .object({
          file_id: uuid,
          note: z
            .string()
            .max(POLICY.TEXT_ANSWER_MAX_CHARS * 4)
            .optional(),
        })
        .strict(),
      // T-QST-13: the single-choice "Other" with its free answer (the item must allow it).
      z.strictObject({ other: z.string().max(POLICY.OTHER_TEXT_MAX_CHARS * 4) }),
      // P1-5: where the student tapped on the image.
      pointAnswer,
      numberAnswer,
      orderAnswer,
    ],
    'live.validation.answerShape',
  ),
  expected_rev: z.number().int().min(0).optional(),
  /** SDD §22.49: how sure the student is; ignored unless the activity collects it. */
  confidence: z.enum(CONFIDENCE_LEVELS, 'learning.validation.confidence').optional(),
  /** SDD §22.54.3: one line on why; ignored unless the activity asks for it. */
  reason: z
    .string('explain.validation.reason')
    .trim()
    .refine((s) => Array.from(s).length <= REASON_MAX_CHARS, 'explain.validation.reason')
    .optional(),
});

// ── M5-B05: quick questions (T-QST-07), sets (T-QST-11), review (T-LIVE-11), export (T-LIVE-12) ──

export const quickBody = z
  .object({
    /** single / multi get the fixed A–D options (D-20); text is a free answer. */
    type: z.enum(['single', 'multi', 'text'], 'activities.validation.itemType').default('single'),
    prompt: z.string().max(POLICY.PROMPT_MAX_CHARS, 'activities.validation.promptTooLong').default(''),
    title: definition.title,
    folder_id: definition.folder_id,
    /** Optional key, e.g. ["B"]; empty = no correct answer. */
    correct: z.array(z.enum(QUICK_LABELS, 'activities.validation.quickLabel')).max(4).default([]),
    answer_mode: definition.answer_mode,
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
      // An exam may be handed in blank (S-EXAM-01); a set still needs ≥ 1 answer (checked per kind).
      .max(POLICY.ITEMS_PER_ACTIVITY_MAX),
    /** SDD §22.70: an exam page with nothing the server lacks hands itself in; the held draft is the paper. */
    from_draft: z.literal(true).optional(),
    /** SDD §22.70: an exam page hands itself in, and changed only these items since the draft it knew; the rest is the server's. */
    changed: z.array(answerBody.shape.item_id).max(POLICY.ITEMS_PER_ACTIVITY_MAX).optional(),
  })
  .superRefine((b, ctx) => {
    if (new Set(b.answers.map((a) => a.item_id)).size !== b.answers.length)
      ctx.addIssue({ code: 'custom', path: ['answers'], message: 'live.validation.duplicateItem' });
    if (b.changed !== undefined && new Set(b.changed).size !== b.changed.length)
      ctx.addIssue({ code: 'custom', path: ['changed'], message: 'live.validation.duplicateItem' });
    if (b.changed !== undefined && b.from_draft === true)
      ctx.addIssue({ code: 'custom', path: ['changed'], message: 'live.validation.answerShape' });
  });
export type SubmissionInput = z.output<typeof submissionBody>;

const draftSeq = z
  .number('live.validation.answerShape')
  .int('live.validation.answerShape')
  .min(0, 'live.validation.answerShape')
  .max(Number.MAX_SAFE_INTEGER - 1, 'live.validation.answerShape');

/** PUT /activities/{aid}/draft (SDD §22.70): the App's server copy of a paper in progress; `seq` orders its requests. */
export const examDraftBody = z.strictObject({
  seq: draftSeq,
  /** The `seq` of the draft this device builds on (null = none): another device's newer one is not overwritten. */
  base: draftSeq.nullable().optional(),
  run_no: z.number('live.validation.answerShape').int('live.validation.answerShape').min(1, 'live.validation.answerShape').optional(),
  answers: z.array(answerBody.pick({ item_id: true, answer: true })).max(POLICY.ITEMS_PER_ACTIVITY_MAX),
  /** The monitor's `beat` of this device comes along (SDD §22.28): one request a minute instead of two. */
  beat: z.strictObject({ device_id: z.string('live.validation.answerShape').min(1).max(64) }).optional(),
});
export type ExamDraftInput = z.output<typeof examDraftBody>;

export const reviewQuery = z.object({ run_no: z.coerce.number().int().min(1).optional() });

/** POST /activities/{aid}/close: `force` also ends extended / make-up students' time (T-EXAM-14, SDD §22.32.3). */
export const closeActivityBody = z.strictObject({ force: z.boolean('live.validation.force').optional() });

/** POST /activities/{aid}/reset: `confirm_windows` acknowledges pending individual windows (T-EXAM-14). */
export const resetActivityBody = z.strictObject({ confirm_windows: z.boolean('live.validation.confirmWindows').optional() });

export const activityExportBody = z.object({ format: z.enum(['csv', 'xlsx']).default('csv') });

export const responsesQuery = pageQuery.extend({
  item: uuid.optional(),
  view: z.enum(['console', 'projector']).default('console'),
  /** M5-B06: one student's answers (per-student grading, T-EXAM-05); ignored for anonymous activities. */
  user: uuid.optional(),
});

// ── M5-B06: grading (T-EXAM-05) ─────────────────────────
/** `rev` is the response's `grade_rev` (optimistic lock of grading); `score: null` clears the grade. */
/** T-EXAM-07: PUT /activities/{aid}/items/{iid}/correct-text — one accepted answer per line; null / blank = no key. */
export const textKeyBody = z
  .object({
    correct_text: z.string('exam.validation.keyText').max(POLICY.TEXT_KEY_MAX_CHARS, 'exam.validation.keyTooLong').nullable(),
    rev: z.number().int().min(0),
  })
  .strict()
  .superRefine((b, ctx) => {
    if (textKeyAnswers(b.correct_text).length > POLICY.TEXT_KEY_ANSWERS_MAX)
      ctx.addIssue({ code: 'custom', path: ['correct_text'], message: 'exam.validation.keyTooManyAnswers' });
  });

export const gradeBody = z.strictObject({ score: scoreValue.nullable(), rev: z.number().int().min(0) });

export const bulkGradesBody = z
  .object({
    item_id: uuid,
    grades: z
      .array(z.strictObject({ response_id: uuid, score: scoreValue.nullable(), rev: z.number().int().min(0) }))
      .min(1, 'exam.validation.gradesRequired')
      .max(POLICY.GRADES_BULK_MAX, 'exam.validation.tooManyGrades'),
  })
  .strict()
  .superRefine((b, ctx) => {
    if (new Set(b.grades.map((g) => g.response_id)).size !== b.grades.length)
      ctx.addIssue({ code: 'custom', path: ['grades'], message: 'exam.validation.duplicateResponse' });
  });

// ── T-QST-14: question import (SDD §22.27) ──────────────
/** JSON form of the import body (the raw csv / xlsx file is accepted too). */
export const questionImportBody = z.strictObject({ csv: z.string().min(1, 'qimport.validation.fileEmpty') });
export const questionImportQuery = z.object({
  status: z.enum(['draft', 'ready'], 'qimport.validation.status').default('ready'),
  /** QTI only (SDD §22.56.1): import the items that can be imported and leave the others out. */
  skip_invalid: z.enum(['0', '1'], 'qimport.validation.skipInvalid').default('0'),
});
/** SDD §22.56.2: the whole question bank, or one chapter of it. */
export const qtiExportQuery = z.object({ folder_id: uuid.optional() });
export const questionTemplateQuery = z.object({
  format: z.enum(['csv', 'xlsx']).default('xlsx'),
  lang: z.enum(['zh', 'en']).default('zh'),
});
