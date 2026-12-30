import * as z from 'zod';
import { localPage, ToolError, type ToolApi } from './api';
import { courseId, defineTool, empty, paging, uuid, type Tool } from './define';
import { importing, pictureId, pictures } from './questions';
import { pick, row, rows, start, type Row } from './shape';

const setId = uuid('Question set id, from list_question_sets.');
const itemId = uuid('Question id, from get_question_set.');
/** What UniCou keeps of a change, three times the set at most (before, after, the way back). */
const KEPT_BYTES = 64 * 1024;
/** Rounds of practice told with a set. */
const HISTORY_SHOWN = 20;
/** For the titles and what wraps the way back. */
const SLACK = 1024;

const option = z.object({
  id: z.string().max(36).optional().describe('Keep the id of an option that stays, from get_question_set.'),
  label: z.string().trim().min(1).max(500),
  is_correct: z.boolean().default(false),
  misconception: z.string().max(60).nullable().optional().describe('What a wrong choice says about the reader.'),
  media_file_id: pictureId.optional(),
});
const fields = {
  type: z.enum(['single', 'multi', 'text']).describe('single or multiple choice (two options or more), or free text (no options).'),
  prompt: z.string().trim().min(1).max(5000),
  media_file_id: pictureId,
  options: z.array(option).max(20),
  correct_text: z.string().max(2000).nullable().describe('Accepted answers of a text question, one per line.'),
  tags: z.array(z.string().trim().min(1).max(30)).max(10),
  chapter: z
    .string()
    .trim()
    .max(50)
    .nullable()
    .describe('The part of the set this question belongs to: its heading, such as 第一部分. Give it on every question of the part.'),
  allow_other: z.boolean().describe('single choice only: an "other" option.'),
};
const question = z.object({
  ...fields,
  options: fields.options.default([]),
  media_file_id: fields.media_file_id.optional(),
  correct_text: fields.correct_text.optional(),
  tags: fields.tags.optional(),
  chapter: fields.chapter.optional(),
  allow_other: fields.allow_other.optional(),
});
const questions = z.array(question).min(1).max(200);
/** An option of a changed question says whether it is right: left out, it would quietly stop being the answer. */
const questionChange = z.object({
  id: itemId,
  ...z.object(fields).partial().shape,
  options: z
    .array(option.extend({ is_correct: z.boolean() }))
    .max(20)
    .optional(),
});

const encoder = new TextEncoder();
const size = (v: unknown) => encoder.encode(JSON.stringify(v)).length;
const meta = (s: unknown): Row => pick(s, 'id', 'title', 'item_count', 'updated_at');

const picture = ({ media_file_id }: Row): Row => (media_file_id ? { media_file_id } : {});

const getSet = (api: ToolApi, id: string) => api.get(`/me/question-sets/${id}`);

/** The questions of a set, which must hold every id that is named. */
function itemsOf(set: Row, ids: readonly string[]): Row[] {
  const items = rows(set.items);
  const missing = ids.filter((id) => !items.some((i) => i.id === id));
  if (missing.length) throw new ToolError(`Not in this set: ${missing.join(', ')}. Get the ids with get_question_set.`, 404);
  return items;
}

interface Edit {
  set_id: string;
  title?: string | undefined;
  add_questions?: z.output<typeof questions> | undefined;
  change_questions?: z.output<typeof questionChange>[] | undefined;
  remove_question_ids?: string[] | undefined;
}

/** A changed question. An option that stays keeps its picture unless the change says otherwise: the API takes a missing one for none. */
function changed(item: Row, change: z.output<typeof questionChange> | undefined): Row {
  if (change?.options === undefined) return { ...item, ...change };
  const now = rows(item.options);
  const options = change.options.map((o) => {
    const media_file_id = now.find((n) => (o.id === undefined ? n.label === o.label : n.id === o.id))?.media_file_id;
    return { ...(media_file_id ? { media_file_id } : {}), ...o };
  });
  return { ...item, ...change, options };
}

/** The whole list as it would be: what stays keeps its id, and with it its practice results. */
function edited(set: Row, { add_questions = [], change_questions = [], remove_question_ids = [] }: Edit): Row[] {
  const items = itemsOf(set, [...change_questions.map((c) => c.id), ...remove_question_ids]);
  const changes = new Map(change_questions.map((c) => [c.id, c]));
  return [
    ...items.filter((i) => !remove_question_ids.includes(String(i.id))).map((i) => changed(i, changes.get(String(i.id)))),
    ...add_questions,
  ];
}

const examsOf = async (api: ToolApi) => rows((await api.get('/me/study-plan')).events).filter((e) => e.kind === 'exam');

const review = (q: Row): Row => ({
  ...pick(q, 'item_id', 'course_title', 'activity_title', 'type', 'prompt', 'reason', 'due_at'),
  options: rows(q.options).map((o) => pick(o, 'id', 'label')),
});

export const libraryTools: Tool[] = [
  defineTool('me:library', 'list_question_sets', {
    title: ['我的題庫', 'My question sets'],
    description: "List the user's own question sets, the latest changed first.",
    input: () => z.object(paging),
    untrusted: true,
    run: async (page, api) => localPage((await api.get('/me/question-sets')).sets, page, meta),
  }),
  defineTool('me:library', 'get_question_set', {
    title: ['題庫內容', 'A question set'],
    description:
      'Get one of the question sets with its questions, answers and practice results. practice_history has the latest rounds, newest first: how many questions were scored and right, only_wrong when only questions missed before were asked. chapter is the part a question belongs to; media_file_id, on a question or an option, is there when it has a picture. A long set comes in pages (next_cursor). shared says whether it has a share link; the link itself is only in UniCou.',
    input: () => z.object({ set_id: setId, ...paging }),
    untrusted: true,
    async run({ set_id, ...page }, api) {
      const set = await getSet(api, set_id);
      const progress = row(set.progress);
      const item = (i: Row) => ({
        ...pick(i, 'id', 'type', 'prompt'),
        ...picture(i),
        options: rows(i.options).map((o) => ({ ...pick(o, 'id', 'label', 'is_correct', 'misconception'), ...picture(o) })),
        ...pick(i, 'correct_text', 'tags', 'chapter', 'allow_other'),
        ...(progress[String(i.id)] === undefined ? {} : { practice: progress[String(i.id)] }),
      });
      return localPage(set.items, page, item, {
        ...pick(set, 'id', 'title', 'item_count', 'shared', 'updated_at'),
        practice_history: rows(set.history)
          .slice(0, HISTORY_SHOWN)
          .map((h) => ({ ...pick(h, 'scored', 'right', 'only_wrong', 'via'), at: h.at })),
      });
    },
  }),
  defineTool('me:library', 'create_question_set', {
    title: ['建立題庫', 'Create a question set'],
    description: `Create a question set of the user's own, outside any course; only they see it. Add more questions with add_questions_to_set. It can be taken back in UniCou until something is added. ${importing('chapter')}`,
    input: () => z.object({ title: z.string().trim().min(1).max(100), questions: questions.optional() }),
    effect: 'create',
    run: async ({ title, questions: items = [] }, api) => meta(await api.post('/me/question-sets', { title, items })),
  }),
  defineTool('me:library', 'add_questions_to_set', {
    title: ['新增題目到題庫', 'Add questions to a question set'],
    description: `Add questions to the end of one of the question sets. Nothing that is there changes, and each call can be taken back on its own in UniCou for 30 days. A set holds at most 500 questions. If a call ends without an answer, check item_count with list_question_sets before sending the same questions again. ${importing('chapter')}`,
    input: () => z.object({ set_id: setId, questions }),
    effect: 'create',
    run: async ({ set_id, questions: items }, api) => ({
      ...meta(await api.post(`/me/question-sets/${set_id}/items`, { items })),
      added: items.length,
    }),
  }),
  defineTool('me:library', 'update_question_set', {
    title: ['修改題庫', 'Change a question set'],
    description:
      'Change one of the question sets: its title, and questions added, changed (only the given fields) or removed by id. Only to add questions, use add_questions_to_set. An option that keeps its id keeps its picture. It asks the user to confirm first.',
    input: () =>
      z.object({
        set_id: setId,
        title: z.string().trim().min(1).max(100).optional(),
        add_questions: questions.optional(),
        change_questions: z.array(questionChange).max(200).optional(),
        remove_question_ids: z.array(itemId).max(200).optional(),
      }),
    effect: 'change',
    async confirm(args, api) {
      const set = await getSet(api, args.set_id);
      const items = edited(set, args);
      const rawItems = rows(set.items);
      const byId = new Map(rawItems.map((i) => [String(i.id), i]));
      const lost = pictures(rawItems) - pictures(items);
      const prompts = (ids: string[]) =>
        itemsOf(set, ids)
          .filter((i) => ids.includes(String(i.id)))
          .map((i) => i.prompt);
      return {
        action: 'Change a question set.',
        set: set.title,
        ...(args.title === undefined ? {} : { new_title: args.title }),
        added: (args.add_questions ?? []).map((q) => q.prompt),
        changed: (args.change_questions ?? []).map(({ id, ...next }) => {
          const now = byId.get(id);
          return { question: start(now?.prompt), now: pick(now, ...Object.keys(next)), new: next };
        }),
        removed: prompts(args.remove_question_ids ?? []),
        ...(lost > 0 ? { pictures_removed: lost } : {}),
        can_be_taken_back:
          size(set.items) * 2 + size(items) < KEPT_BYTES - SLACK
            ? 'Yes, for 30 days in UniCou.'
            : 'No: the set is too large to keep a copy of. This cannot be undone.',
      };
    },
    async run(args, api) {
      const set = await getSet(api, args.set_id);
      const changesItems = args.add_questions || args.change_questions || args.remove_question_ids;
      return meta(
        await api.patch(`/me/question-sets/${args.set_id}`, {
          rev: set.rev,
          ...(args.title === undefined ? {} : { title: args.title }),
          ...(changesItems ? { items: edited(set, args) } : {}),
        }),
      );
    },
  }),
  defineTool('me:library', 'delete_question_set', {
    title: ['刪除題庫', 'Delete a question set'],
    description: 'Delete one of the question sets. It asks the user to confirm first.',
    input: () => z.object({ set_id: setId }),
    effect: 'change',
    async confirm({ set_id }, api) {
      const set = await getSet(api, set_id);
      return {
        action: 'Delete a question set.',
        set: set.title,
        questions: rows(set.items).length,
        lost: `Practice results${set.shared ? ' and the share link, which stops working' : ''}.`,
        can_be_taken_back:
          size(set.items) * 2 < KEPT_BYTES - SLACK
            ? 'The questions can be put back for 30 days in UniCou.'
            : 'No: the set is too large to keep a copy of. This cannot be undone.',
      };
    },
    async run({ set_id }, api) {
      await api.delete(`/me/question-sets/${set_id}`);
      return { deleted: set_id };
    },
  }),
  defineTool('me:library', 'save_question_set_progress', {
    title: ['記錄題庫練習結果', 'Record practice results'],
    description:
      "Record how the user did on questions of one of their sets, after they really answered them (for example while you quizzed them). Call it once when the quiz is over, with all results: each call becomes one round in their practice history, which it also adds to. Don't guess. Other results stay.",
    input: () =>
      z.object({
        set_id: setId,
        results: z
          .array(z.object({ item_id: itemId, correct: z.boolean() }))
          .min(1)
          .max(200)
          .refine((r) => new Set(r.map((x) => x.item_id)).size === r.length, 'Give each question once.'),
        only_wrong: z.boolean().default(false).describe('True when you only asked questions they had got wrong before.'),
      }),
    effect: 'change',
    async run({ set_id, results, only_wrong }, api) {
      const set = await getSet(api, set_id);
      itemsOf(
        set,
        results.map((r) => r.item_id),
      );
      const progress: Record<string, unknown> = { ...row(set.progress) };
      const at = Date.now();
      for (const { item_id, correct } of results) {
        const wrong = Number(row(progress[item_id]).wrong_count ?? 0) + (correct ? 0 : 1);
        progress[item_id] = { last_correct: correct, wrong_count: Math.min(wrong, 9999), at };
      }
      const session = { id: crypto.randomUUID(), at, scored: results.length, right: results.filter((r) => r.correct).length, only_wrong };
      await api.put(`/me/question-sets/${set_id}/progress`, { items: progress, sessions: [session] });
      return { recorded: results.length };
    },
  }),
  defineTool('me:library', 'stop_sharing_question_set', {
    title: ['停止分享題庫', 'Stop sharing a question set'],
    description:
      'Turn off the share link of one of the question sets. Whoever has the link can no longer open it. Turning sharing on is done in UniCou.',
    input: () => z.object({ set_id: setId }),
    effect: 'change',
    async confirm({ set_id }, api) {
      const set = await getSet(api, set_id);
      if (!set.shared) throw new ToolError('This set is not shared.', 409);
      return {
        action: 'Turn off the share link. People who have it can no longer open the set. A new link would be a different one.',
        set: set.title,
      };
    },
    async run({ set_id }, api) {
      await api.delete(`/me/question-sets/${set_id}/share`);
      return { sharing: 'off' };
    },
  }),
  defineTool('teacher:draft', 'add_question_set_to_course', {
    title: ['把題庫題目加入課程', 'Add questions of a set to a course'],
    description:
      "Copy questions from one of the user's own question sets into the question bank of a course they teach, as drafts that students do not see. Question ids come from get_question_set.",
    input: () =>
      z.object({
        set_id: setId,
        course_id: courseId,
        item_ids: z.array(itemId).min(1).max(20),
        folder_id: uuid('Folder of the course, from list_folders.').optional(),
      }),
    effect: 'create',
    // One call a question, so that each is taken back on its own.
    async run({ set_id, course_id, item_ids, folder_id }, api) {
      const added: unknown[] = [];
      for (const id of new Set(item_ids)) {
        try {
          const made = await api.post(`/me/question-sets/${set_id}/add-to-course`, {
            course_id,
            item_ids: [id],
            ...(folder_id === undefined ? {} : { folder_id }),
          });
          added.push(...(Array.isArray(made.activity_ids) ? (made.activity_ids as unknown[]) : []));
        } catch (e) {
          if (!(e instanceof ToolError) || added.length === 0) throw e;
          return { added_activity_ids: added, stopped_at_item_id: id, because: e.message };
        }
      }
      return { added_activity_ids: added, status: 'draft' };
    },
  }),
  defineTool('me:library', 'get_review_queue', {
    title: ['待複習的題目', 'Questions due for review'],
    description:
      'Get the missed course questions that are due for review now, without the answers, and how many are scheduled or learned. Quiz the user with them.',
    input: () => z.object({ course_id: courseId.optional() }),
    untrusted: true,
    async run({ course_id }, api) {
      const body = await api.get('/me/review/queue', { course_id });
      return { ...pick(body, 'due_count', 'scheduled_count', 'learned_count', 'next_due_at'), items: rows(body.items).map(review) };
    },
  }),
  defineTool('me:library', 'get_review_book', {
    title: ['錯題本', 'Wrong-answer book'],
    description: "Get every question in the user's review book with what they answered and the right answer, newest first.",
    input: () => z.object({ course_id: courseId.optional(), ...paging }),
    untrusted: true,
    async run({ course_id, ...page }, api) {
      const body = await api.get('/me/review/book', { course_id });
      const item = (q: Row) => ({
        ...review(q),
        ...pick(q, 'step', 'answered_at', 'my_option_ids', 'my_correct'),
        options: rows(q.options).map((o) => pick(o, 'id', 'label', 'is_correct')),
      });
      return localPage(body.items, page, item, pick(body, 'total'));
    },
  }),
  defineTool('me:library', 'answer_review_item', {
    title: ['回答一題複習', 'Answer a review question'],
    description:
      'Send the options the user chose for one question of get_review_queue; it says whether that was right and when it comes back. Only send what the user chose, never your own answer. It asks the user to confirm first.',
    input: () => z.object({ item_id: itemId, option_ids: z.array(uuid('Option id, from get_review_queue.')).min(1).max(20) }),
    effect: 'change',
    async confirm({ item_id, option_ids }, api) {
      const item = rows((await api.get('/me/review/queue')).items).find((q) => q.item_id === item_id);
      if (item === undefined) throw new ToolError('This question is not due now. Check get_review_queue.', 404);
      const chosen = rows(item.options).filter((o) => option_ids.includes(String(o.id)));
      return {
        action: 'Answer a review question. It moves the date it comes back and cannot be undone.',
        question: start(item.prompt),
        answer: [
          ...chosen.map((o) => o.label),
          ...option_ids.filter((id) => !chosen.some((o) => o.id === id)).map((id) => `id ${id} (not an option of this question)`),
        ],
      };
    },
    run: async ({ item_id, option_ids }, api) =>
      pick(await api.post(`/me/review/items/${item_id}`, { options: option_ids }), 'correct', 'correct_option_ids', 'due_at', 'learned'),
  }),
  defineTool('me:library', 'list_study_exams', {
    title: ['讀書計畫的考試', 'Exams in the study plan'],
    description: 'List the exams the user added to their study plan that are ahead (within the next two months).',
    input: () => empty,
    untrusted: true,
    run: async (_args, api) => ({ exams: (await examsOf(api)).map((e) => pick(e, 'id', 'title', 'at', 'days_left')) }),
  }),
  defineTool('me:library', 'delete_study_exam', {
    title: ['刪除考試日期', 'Delete an exam date'],
    description: 'Remove an exam from the study plan. It can be put back for 30 days in UniCou.',
    input: () => z.object({ exam_id: uuid('Exam id, from list_study_exams.') }),
    effect: 'change',
    async run({ exam_id }, api) {
      const found = (await examsOf(api)).find((e) => e.id === exam_id);
      if (found === undefined) throw new ToolError('There is no such exam ahead. Check list_study_exams.', 404);
      await api.delete(`/me/study-exams/${exam_id}`);
      return { deleted: pick(found, 'id', 'title', 'at') };
    },
  }),
  defineTool('me:library', 'get_study_reminder', {
    title: ['讀書提醒', 'Study reminder'],
    description: 'Get whether the daily study reminder is on and at which hour (Taiwan time).',
    input: () => empty,
    run: async (_args, api) => pick(await api.get('/me/study-reminder'), 'enabled', 'hour'),
  }),
  defineTool('me:library', 'update_study_reminder', {
    title: ['修改讀書提醒', 'Change the study reminder'],
    description: 'Turn the daily study reminder on or off, or change its hour.',
    input: () => z.object({ enabled: z.boolean().optional(), hour: z.number().int().min(0).max(23).optional().describe('0 to 23.') }),
    effect: 'change',
    run: async ({ enabled, hour }, api) =>
      pick(
        await api.put('/me/study-reminder', {
          ...(enabled === undefined ? {} : { enabled }),
          ...(hour === undefined ? {} : { hour }),
        }),
        'enabled',
        'hour',
      ),
  }),
];
