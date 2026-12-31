/** Questions as the content tools take them, and as the API reads and writes them. */
import * as z from 'zod';
import { ToolError } from './api';
import { uuid } from './define';
import { bytes, pick, row, rows, type Row } from './shape';

export const pictureId = z
  .uuid()
  .nullable()
  .describe('A picture to show with it: the file_id of request_picture_upload, once the file was sent. null: none.');
export const section = z
  .string()
  .trim()
  .max(100)
  .nullable()
  .describe(
    'Exams and question sets only: heading of the part this question belongs to, such as 第一部分. Give it on every question of the part.',
  );
/** Said by every tool that takes many questions; `part` is the field that holds the part. */
export const importing = (part: 'section' | 'chapter') =>
  `When taking questions over from a document, send them in batches of at most 50, in the original order and wording, with the name of each part in ${part}. Choose multi when several answers are right. Never make up an answer the document does not show: leave is_correct false on all options and tell the user which questions those are. Also tell them which questions lack a picture the document refers to.`;

const option = z.object({
  label: z.string().trim().min(1).max(500),
  is_correct: z.boolean().default(false).describe('Leave false everywhere for a poll without a right answer.'),
  misconception: z
    .string()
    .trim()
    .max(60)
    .optional()
    .describe('For a wrong option: the misunderstanding it reveals. Only teachers see it.'),
  media_file_id: pictureId.optional(),
});

const fields = {
  prompt: z
    .string()
    .trim()
    .min(1)
    .max(5000)
    .describe('The question, in plain text. In a numeric question {{x}} shows the value of variable x.'),
  media_file_id: pictureId,
  section,
  options: z.array(option).min(2).max(20).describe('For single and multi. In a change it replaces all options.'),
  max_chars: z.number().int().min(1).max(1000).describe('For text: the longest answer allowed.'),
  points: z.number().min(0).max(1000).multipleOf(0.01).describe('Exams only, and required there: points of this question.'),
  accepted_answers: z
    .array(z.string().trim().min(1).max(200))
    .max(20)
    .describe('For text questions of exams: answers scored as correct automatically. Without any, the teacher grades it.'),
  draw_group: z
    .string()
    .max(16)
    .describe('Exams only: key of a draw group in the exam settings. Students then get only some questions of it.'),
  steps: z.array(z.string().trim().min(1).max(200)).min(4).max(6).describe('For ordering: the steps in their correct order.'),
  numeric: z
    .object({
      variables: z
        .array(
          z.object({
            name: z.string().regex(/^[A-Za-z][A-Za-z0-9_]{0,15}$/),
            min: z.number(),
            max: z.number(),
            step: z.number().positive(),
            decimals: z.number().int().min(0).max(6).default(0),
          }),
        )
        .max(8)
        .default([])
        .describe('Each student gets their own values.'),
      formula: z.string().trim().min(1).max(200).describe('The answer, from the variables, e.g. "a*b/2".'),
      tolerance: z.object({ mode: z.enum(['abs', 'rel']), value: z.number().min(0) }).default({ mode: 'abs', value: 0 }),
    })
    .describe('For numeric questions.'),
};

const types = ['single', 'multi', 'text', 'image', 'numeric', 'ordering'] as const;
export const questionInput = z
  .object({
    type: z
      .enum(types)
      .describe(
        'single: choose one. multi: choose any number. text: written answer. image: a photo as the answer. numeric: a number. ordering: put steps in order (not in exams).',
      ),
    ...z.object(fields).partial().shape,
    prompt: fields.prompt,
  })
  .superRefine((q, ctx) => {
    const needs = { single: 'options', multi: 'options', numeric: 'numeric', ordering: 'steps' } as const;
    const need = q.type in needs ? needs[q.type as keyof typeof needs] : undefined;
    if (need !== undefined && q[need] === undefined)
      ctx.addIssue({ code: 'custom', path: [need], message: `a ${q.type} question needs ${need}` });
    if (q.type === 'single' && (q.options ?? []).filter((o) => o.is_correct).length > 1)
      ctx.addIssue({
        code: 'custom',
        path: ['options'],
        message: 'a single question has at most one correct option; use multi for several',
      });
  });
type NewQuestion = z.output<typeof questionInput>;

export const questionChange = z
  .object({ question_id: uuid('Question id, from get_activity. Ids are new after every change of the questions.'), ...fields })
  .partial()
  .required({ question_id: true });
type QuestionChange = z.output<typeof questionChange>;

/** What the API takes of a question; everything else in an answer is derived. */
const ITEM = [
  ...['type', 'prompt', 'max_chars', 'require_image', 'allow_other', 'media_file_id', 'points', 'explanation_file_id', 'draw_group'],
  ...['correct_text', 'ordering', 'numeric', 'hotspot', 'teacher_note'],
];
/** Only these have parts. */
const parted = (activity: Row) => activity.kind === 'exam' || activity.kind === 'set';
/**
 * A question of an answer, to be sent back: with its pictures. Null means it has none and may not be sent, except for the part: left
 * out of every question it would mean "as it was", so it is always said where there can be one (SDD §22.96).
 */
const asInput = (item: Row, activity: Row): Row => ({
  ...Object.fromEntries(Object.entries(pick(item, ...ITEM)).filter(([, v]) => v !== null)),
  ...(parted(activity) ? { section: item.section ?? null } : {}),
  options: rows(item.options).map((o) => pick(o, 'label', 'is_correct', 'media_file_id', 'misconception')),
});

const written = ({ accepted_answers, steps, ...q }: Partial<NewQuestion>): Row => ({
  ...Object.fromEntries(
    Object.entries(pick(q, 'prompt', 'media_file_id', 'section', 'max_chars', 'points', 'draw_group', 'numeric')).filter(
      ([, v]) => v !== undefined,
    ),
  ),
  ...(accepted_answers === undefined ? {} : { correct_text: accepted_answers.join('\n') }),
  ...(steps === undefined ? {} : { ordering: { steps: steps.map((text) => ({ text })), interchangeable: [] } }),
});
/** `part`: the heading when the question names none. */
export const newItem = (q: NewQuestion, part: unknown = null): Row => ({
  type: q.type,
  section: part,
  ...written(q),
  ...(q.options === undefined ? {} : { options: q.options }),
});
/** Questions from elsewhere, put at the end: like in the app, they join the last part. */
export function joining(activity: Row, items: Row[], section?: string | null): Row[] {
  const now = rows(activity.items).map((i) => asInput(i, activity));
  const part = section === undefined ? (now.at(-1)?.section ?? null) : section;
  return [...now, ...items.map((i) => ({ ...asInput(i, activity), ...(parted(activity) ? { section: part } : {}) }))];
}

function changedItem(item: Row, change: QuestionChange, activity: Row): Row {
  const now = asInput(item, activity);
  // An option that is still there under the same text keeps its picture and its note.
  const kept = new Map(rows(now.options).map((o) => [o.label, o]));
  const options = change.options?.map((o) => {
    const { media_file_id, misconception } = kept.get(o.label) ?? {};
    return { media_file_id: media_file_id ?? null, misconception: o.is_correct ? null : (misconception ?? null), ...o };
  });
  return { ...now, ...written(change), ...(options === undefined ? {} : { options }) };
}

export interface QuestionEdits {
  change: QuestionChange[];
  remove: string[];
  add: NewQuestion[];
  order?: string[] | undefined;
}

/** The questions of an activity after the edits. */
export function editedItems(activity: Row, { change, remove, add, order }: QuestionEdits): Row[] {
  const items = rows(activity.items);
  const known = new Set(items.map((i) => i.id));
  for (const id of [...change.map((c) => c.question_id), ...remove, ...(order ?? [])])
    if (!known.has(id)) throw new ToolError(`There is no question ${id} in this activity. Get the current ids with get_activity.`, 404);
  const left = items.filter((i) => !remove.includes(String(i.id)));
  if (
    order !== undefined &&
    (order.length !== left.length || new Set(order).size !== left.length || order.some((id) => remove.includes(id)))
  )
    throw new ToolError('order must hold the id of every question that stays, each once.', 400);
  const sorted = order === undefined ? left : order.map((id) => left.find((i) => i.id === id) ?? {});
  const edits = new Map(change.map((c) => [c.question_id, c]));
  const kept = sorted.map((i) => {
    const edit = edits.get(String(i.id));
    return edit === undefined ? asInput(i, activity) : changedItem(i, edit, activity);
  });
  // Like in the app, a new question without a heading of its own joins the part of the one before it.
  let part = kept.at(-1)?.section ?? null;
  const added = add.map((q) => {
    if (q.section !== undefined) part = q.section;
    return newItem(q, part);
  });
  return [...kept, ...added];
}

/** How many pictures these questions and their options show. */
export const pictures = (items: Row[]) =>
  items.reduce((n, i) => n + (i.media_file_id ? 1 : 0) + rows(i.options).filter((o) => o.media_file_id).length, 0);

/** A question as shown to the user before it is saved. */
export const shownItem = (i: Row): Row => ({
  ...(i.section ? { section: i.section } : {}),
  ...pick(i, 'type', 'prompt', 'points', 'max_chars', 'draw_group', 'correct_text', 'numeric'),
  ...(i.ordering ? { steps: rows(row(i.ordering).steps).map((s) => s.text) } : {}),
  ...(rows(i.options).length
    ? {
        options: rows(i.options).map((o) => ({
          ...pick(o, 'label', 'is_correct', 'misconception'),
          ...(o.media_file_id ? { has_image: true } : {}),
        })),
      }
    : {}),
  ...(i.media_file_id ? { has_image: true } : {}),
});

/** What is said before the questions of `activity` are replaced by `items`. */
export function replacing(activity: Row, items: Row[]): Row {
  const before = rows(activity.items).map((i) => asInput(i, activity));
  const lost = pictures(before) - pictures(items);
  const same = new Set(before.map((i) => JSON.stringify(i)));
  const after = new Set(items.map((i) => JSON.stringify(i)));
  // UniCou keeps both versions and the request that goes back, up to 64 KB for one change.
  const undoable = 2 * bytes(before) + bytes(items) < 58_000;
  return {
    activity: activity.title,
    status: activity.status,
    questions_now: before.length,
    questions_after: items.length,
    new_or_changed: items.filter((i) => !same.has(JSON.stringify(i))).map(shownItem),
    removed_or_replaced: before.filter((b) => !after.has(JSON.stringify(b))).map(shownItem),
    ...(lost > 0 ? { pictures_removed: lost } : {}),
    undo: undoable
      ? 'Can be taken back in UniCou for 30 days, until the questions are changed again or the activity is opened.'
      : 'The activity is too large for UniCou to keep the version before: this CANNOT be taken back. Duplicate the activity first to keep it.',
  };
}

/** Questions can only be written before anybody has answered them; the API refuses it too, with less to say. */
export function assertEditable(activity: Row): void {
  const { status, run_no } = activity;
  if (status === 'scheduled')
    throw new ToolError('It is scheduled to open. Remove the schedule first (schedule_activity with open_at null).', 409);
  if ((status !== undefined && status !== 'draft' && status !== 'ready') || Number(run_no ?? 1) > 1)
    throw new ToolError(
      'Students have already been given these questions, so they cannot be changed (no score changes this way). Duplicate the activity and edit the copy.',
      409,
    );
}
