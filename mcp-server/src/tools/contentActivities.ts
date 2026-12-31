import * as z from 'zod';
import { ToolError, type ToolApi } from './api';
import { firstFew, courseName, readList, short, SHOWN, tryRead, unread } from './names';
import { activityId, courseId, defineTool, moment, toMs, uuid, type Tool } from './define';
import { assertEditable, editedItems, importing, joining, newItem, questionChange, questionInput, replacing, section } from './questions';
import { pick, row, rows, type Row } from './shape';

const DRAFT = 'Saved as a draft. Students cannot see it until the teacher opens it in UniCou.';
export const UNDO = 'It can be taken back in UniCou for 30 days.';
/** The API takes 64 KB for an activity, all its questions together. */
const SIZE = 'One activity holds at most 100 questions and 64 KB in all: about 50 ordinary ones are safe, more go into another activity.';
const title = z.string().trim().min(1).max(200);
const folder = uuid('Folder id, from list_folders.');
const tags = z.array(z.string().trim().min(1).max(30)).max(10).describe('Labels for finding the questions again. Replaces those it has.');

const examSettings = z
  .object({
    shuffle_items: z.boolean().describe('Every student gets the questions in another order.'),
    shuffle_options: z.boolean().describe('Every student gets the options in another order.'),
    multi_scoring: z.enum(['all_or_nothing', 'per_option']).describe('How multi questions are scored.'),
    monitor: z.boolean().describe('Record when a student leaves the exam page. Students are told.'),
    monitor_fullscreen: z.boolean().describe('With monitor: ask for full screen and record leaving it.'),
    cover_on_blur: z.boolean().describe('With monitor: hide the questions while the window is not in use.'),
    watermark: z.boolean().describe("With monitor: the student's number faintly over the paper."),
    draw_groups: z
      .array(
        z.object({
          key: z.string().regex(/^[a-z0-9_-]{1,16}$/),
          title: z.string().trim().max(40).optional(),
          pick: z.number().int().min(1).describe('How many questions of the group each student gets.'),
        }),
      )
      .max(20)
      .describe('Pools of questions. A question belongs to one through its draw_group. Replaces those there are.'),
  })
  .partial();
const criteria = z
  .array(
    z.object({
      name: z.string().trim().min(1).max(50),
      max_score: z.number().int().min(1).max(30).default(10),
      descriptions: z.array(z.string().trim().max(200)).max(30).optional().describe('What each score means, from 1 up.'),
      rating_enabled: z.boolean().default(true),
      comment_enabled: z.boolean().default(true),
    }),
  )
  .min(1)
  .max(20);
const peerMode = z.enum(['inter', 'intra']).describe('inter: groups rate the presenting group. intra: members rate their own group.');

const saved = (a: Row): Row => ({
  ...pick(a, 'id', 'kind', 'title', 'status', 'folder_id', 'tags', 'duration_sec', 'total_points', 'exam'),
  ...(Array.isArray(a.items) ? { questions: rows(a.items).map((i) => pick(i, 'id', 'section', 'type', 'prompt', 'points')) } : {}),
});
const get = (api: ToolApi, id: string) => api.get(`/activities/${id}`);
/** What will be deleted or changed, by name: an id says nothing to the user. */
const about = (a: Row): Row => pick(a, 'title', 'kind', 'status', 'response_count');
const LIVE = ['open', 'closing', 'flushing', 'flush_failed'];

/** Activities read to find the questions by their text: no list the API has holds the questions themselves. */
const SEARCHED = 10;
const AT_ONCE = 5;

/** The question each id stands for, for those a confirmation shows. */
async function questionTexts(api: ToolApi, course: string, ids: readonly string[]): Promise<(id: string) => string> {
  const wanted = ids.slice(0, SHOWN);
  const texts = new Map<unknown, string>();
  const holds = (a: Row) => a.kind !== 'peer' && a.item_count !== 0;
  // No further than the activities that will be searched; one more says that there are others.
  const list = await readList(api, `/courses/${course}/activities`, (all) => all.filter(holds).length > SEARCHED);
  const holding = list.found.filter(holds);
  let complete = list.complete && holding.length <= SEARCHED;
  const searched = holding.slice(0, SEARCHED);
  for (let i = 0; i < searched.length && !wanted.every((id) => texts.has(id)); i += AT_ONCE) {
    const batch = await Promise.all(searched.slice(i, i + AT_ONCE).map((a) => tryRead(() => get(api, String(a.id)))));
    for (const found of batch) {
      if (found === undefined) complete = false;
      for (const q of rows(found?.items)) texts.set(q.id, short(q.prompt));
    }
  }
  return (id) => {
    const text = texts.get(id);
    if (text !== undefined) return text || `id ${id} (a question without text)`;
    return complete ? `id ${id} (not a question of the source course)` : unread(id, 'its text');
  };
}

/** The activities by title; ids that the source course does not have are said to be so. */
async function activityTitles(api: ToolApi, course: string, ids: readonly string[]): Promise<Row> {
  const list = await readList(api, `/courses/${course}/activities`, (all) => ids.every((id) => all.some((a) => a.id === id)));
  const titles = new Map(list.found.map((a) => [a.id, short(a.title)]));
  const foreign = list.complete ? ids.filter((id) => !titles.has(id)).length : 0;
  return {
    activities: firstFew(ids, (id) => {
      const title = titles.get(id);
      if (title !== undefined) return title || `id ${id} (it has no title)`;
      return list.complete ? `id ${id} (not an activity of the source course)` : unread(id, 'its title');
    }),
    // Those left out of the list above must not pass for activities of that course.
    ...(foreign > 0 && ids.length > SHOWN ? { not_found: `${foreign} of these are not activities of the source course` } : {}),
  };
}

async function folderName(api: ToolApi, course: string, id: string): Promise<string> {
  const list = await tryRead(() => api.get(`/courses/${course}/folders`));
  if (list === undefined) return unread(id);
  const found = rows(list.results).find((f) => f.id === id);
  return found === undefined ? `id ${id} (not a folder of the receiving course)` : short(found.name);
}

export const activityTools: Tool[] = [
  defineTool('teacher:content', 'create_exam', {
    title: ['建立考卷草稿', 'Create an exam draft'],
    description: `Create an exam as a draft in a course. Every question needs points. Students see nothing until the teacher opens or schedules it. Each call creates a new exam. ${SIZE} ${importing('section')}`,
    input: () =>
      z.object({
        course_id: courseId,
        title: title.describe('Name of the exam, as students will see it.'),
        folder_id: folder.optional(),
        duration_minutes: z.number().int().min(1).max(180).optional().describe('Time limit. Omit for none.'),
        tags: tags.optional(),
        settings: examSettings.optional(),
        questions: z.array(questionInput).min(1).max(100),
      }),
    effect: 'create',
    async run({ course_id, duration_minutes, settings, questions, ...rest }, api) {
      const made = await api.post(`/courses/${course_id}/activities`, {
        ...rest,
        kind: 'exam',
        status: 'draft',
        ...(duration_minutes === undefined ? {} : { duration_sec: duration_minutes * 60 }),
        ...(settings === undefined ? {} : { exam: settings }),
        items: questions.map((q) => newItem(q)),
      });
      return { ...saved(made), note: DRAFT };
    },
  }),
  defineTool('teacher:content', 'create_peer_review', {
    title: ['建立互評草稿', 'Create a peer review draft'],
    description:
      'Create a peer review as a draft: students rate groups by the given criteria. The course needs groups before it is opened. Each call creates a new one.',
    input: () => z.object({ course_id: courseId, title, folder_id: folder.optional(), mode: peerMode.default('inter'), criteria }),
    effect: 'create',
    async run({ course_id, mode, criteria: list, ...rest }, api) {
      const body = { ...rest, kind: 'peer', status: 'draft', peer: { mode, criteria: list } };
      return { ...saved(await api.post(`/courses/${course_id}/activities`, body)), note: DRAFT };
    },
  }),
  defineTool('teacher:content', 'update_activity', {
    title: ['修改活動設定', 'Change the settings of an activity'],
    description:
      'Change an activity: name, folder, tags, time limit, how it is answered, exam settings or the criteria of a peer review. Only the given fields change; the questions are changed with edit_questions. Name, folder and tags can always be changed, the rest only before it is opened. It opens nothing.',
    input: () =>
      z.object({
        activity_id: activityId,
        title: title.optional(),
        folder_id: folder.nullable().optional().describe('Folder id, from list_folders; null takes it out of its folder.'),
        tags: tags.optional(),
        status: z.enum(['draft', 'ready']).optional().describe('ready: complete, and the teacher can open it. Students see neither.'),
        duration_minutes: z.number().int().min(1).max(180).nullable().optional().describe('Time limit; null removes it.'),
        answer_mode: z.enum(['individual', 'group']).optional(),
        anonymous: z.boolean().optional().describe('true hides from everyone who answered what.'),
        allow_revise: z.boolean().optional().describe('Students may change their answer while it is open.'),
        show_names: z.boolean().optional().describe('Show names next to written answers on the projector.'),
        exam_settings: examSettings.optional(),
        peer_mode: peerMode.optional(),
        peer_criteria: criteria.optional().describe('Replaces all criteria of the peer review.'),
      }),
    effect: 'change',
    async run({ activity_id, duration_minutes, exam_settings, peer_mode, peer_criteria, ...rest }, api) {
      const now = await get(api, activity_id);
      const peer = row(now.peer);
      const changed = await api.put(`/activities/${activity_id}`, {
        rev: now.rev,
        ...rest,
        ...(duration_minutes === undefined ? {} : { duration_sec: duration_minutes === null ? null : duration_minutes * 60 }),
        // Both are replaced as a whole.
        ...(exam_settings === undefined ? {} : { exam: { ...row(now.exam), ...exam_settings } }),
        ...(peer_mode === undefined && peer_criteria === undefined
          ? {}
          : { peer: { mode: peer_mode ?? peer.mode, criteria: peer_criteria ?? peer.criteria } }),
      });
      return { ...saved(changed), note: UNDO };
    },
  }),
  defineTool('teacher:content', 'edit_questions', {
    title: ['修改題目', 'Change the questions'],
    description:
      'Change, add, remove or reorder the questions of an activity that has not been opened yet. In change only the given fields differ; pictures and parts stay. Once students were given the questions they cannot be edited. ' +
      `${SIZE} ${importing('section')}`,
    input: () =>
      z.object({
        activity_id: activityId,
        change: z.array(questionChange).max(100).default([]),
        remove: z.array(z.uuid()).max(100).default([]).describe('Ids of questions to remove.'),
        add: z
          .array(questionInput)
          .max(100)
          .default([])
          .describe('New questions, put at the end. One without section joins the part of the question before it; null: in none.'),
        order: z.array(z.uuid()).max(100).optional().describe('Ids of all questions that stay, in the new order.'),
      }),
    effect: 'change',
    async confirm({ activity_id, ...edits }, api) {
      const now = await get(api, activity_id);
      assertEditable(now);
      return { action: 'Change the questions of this activity.', ...replacing(now, editedItems(now, edits)) };
    },
    async run({ activity_id, ...edits }, api) {
      const now = await get(api, activity_id);
      return saved(await api.put(`/activities/${activity_id}`, { rev: now.rev, items: editedItems(now, edits) }));
    },
  }),
  defineTool('teacher:content', 'list_question_sources', {
    title: ['可取用題目的課程', 'Courses to take questions from'],
    description: 'List the other courses the user teaches whose questions can be used in this one (add_questions_from_course).',
    input: () => z.object({ course_id: courseId }),
    run: async ({ course_id }, api) => ({
      results: rows((await api.get(`/courses/${course_id}/question-sources`)).results).map((c) =>
        pick(c, 'id', 'title', 'semester', 'archived'),
      ),
    }),
  }),
  defineTool('teacher:content', 'add_questions_from_course', {
    title: ['從其他課程加入題目', 'Add questions from another course'],
    description:
      'Copy questions, with their pictures, from another course into an activity of this one that has not been opened yet. The source stays as it is. Find the questions with list_activities and get_activity in the source course.',
    input: () =>
      z.object({
        course_id: courseId.describe('The course of the activity that gets the questions.'),
        activity_id: activityId.describe('The exam or question set that gets them.'),
        source_course_id: uuid('Course id, from list_question_sources.'),
        question_ids: z.array(z.uuid()).min(1).max(100).describe('Question ids, from get_activity.'),
        points: z.number().min(0).max(1000).multipleOf(0.01).optional().describe('For exams: points of each question that had none.'),
        section: section.optional().describe('Heading of the part they go into. Omitted: the last part; null: none.'),
      }),
    effect: 'change',
    untrusted: true,
    async confirm({ course_id, activity_id, source_course_id, question_ids }, api) {
      const [now, from, text] = await Promise.all([
        get(api, activity_id),
        courseName(api, source_course_id),
        questionTexts(api, source_course_id, question_ids),
      ]);
      assertEditable(now);
      return {
        action: `Copy ${question_ids.length} questions to the end of this activity.`,
        ...{ from, activity: now.title, status: now.status, questions_now: rows(now.items).length },
        // The activity is changed by its own id, whatever course was named.
        ...(typeof now.course_id === 'string' && now.course_id !== course_id
          ? { activity_is_of: 'another course than the one named' }
          : {}),
        questions: firstFew(question_ids, text),
      };
    },
    async run({ course_id, activity_id, source_course_id, question_ids, points, section }, api) {
      const now = await get(api, activity_id);
      const picked = await api.post(`/courses/${course_id}/question-picks`, { source_course_id, item_ids: question_ids });
      const added = rows(picked.items).map((i) => (now.kind === 'exam' && points !== undefined ? { ...i, points: i.points ?? points } : i));
      return saved(await api.put(`/activities/${activity_id}`, { rev: now.rev, items: joining(now, added, section) }));
    },
  }),
  defineTool('teacher:content', 'duplicate_activity', {
    title: ['複製活動', 'Duplicate an activity'],
    description: 'Make a copy of an activity in the same course, without answers. Students do not see the copy until it is opened.',
    input: () => z.object({ activity_id: activityId }),
    effect: 'create',
    run: async ({ activity_id }, api) => saved(await api.post(`/activities/${activity_id}/duplicate`)),
  }),
  defineTool('teacher:content', 'copy_activities', {
    title: ['複製活動到課程', 'Copy activities between courses'],
    description: 'Copy whole activities, with pictures and without answers, from one course the user teaches into another.',
    input: () =>
      z.object({
        course_id: courseId.describe('The course that gets the copies.'),
        source_course_id: uuid('The course they are copied from.'),
        activity_ids: z.array(z.uuid()).min(1).max(100),
        folder_id: folder.optional().describe('Folder of the receiving course.'),
      }),
    effect: 'create',
    untrusted: true,
    async confirm({ course_id, source_course_id, activity_ids, folder_id }, api) {
      const [to, from, titles, folder] = await Promise.all([
        courseName(api, course_id),
        courseName(api, source_course_id),
        activityTitles(api, source_course_id, activity_ids),
        folder_id === undefined ? undefined : folderName(api, course_id, folder_id),
      ]);
      return {
        action: `Copy ${activity_ids.length} activities. Students do not see the copies until they are opened.`,
        ...{ from, to, folder },
        ...titles,
        undo: activity_ids.length === 1 ? UNDO : 'Copies of several activities have to be deleted one by one.',
      };
    },
    async run({ course_id, ...body }, api) {
      const { results } = await api.post(`/courses/${course_id}/copy-activities`, body);
      return { results: rows(results).map((a) => pick(a, 'id', 'source_id', 'kind', 'title', 'status')) };
    },
  }),
  defineTool('teacher:content', 'delete_activity', {
    title: ['刪除活動', 'Delete an activity'],
    description:
      'Delete a question, set, peer review or exam with its answers. It disappears for students too and leaves the statistics and grades. It can be put back for 30 days (restore_deleted), except for some records.',
    input: () => z.object({ activity_id: activityId }),
    effect: 'change',
    async confirm({ activity_id }, api) {
      const now = await get(api, activity_id);
      if (LIVE.includes(String(now.status))) throw new ToolError('It is open or just closing. Close it first, then delete it.', 409);
      return {
        action: 'Delete this activity and its answers. Students no longer see it, and its scores no longer count.',
        ...about(now),
        undo: 'It can be put back for 30 days with answers and scores of enrolled students.',
        ...(Number(now.response_count) > 0 || Number(now.run_no) > 1
          ? {
              never_comes_back:
                'Removed for good within hours: answers of guests without an account, exam monitoring records, and photo answers older than their storage time.',
            }
          : {}),
        ...(now.status === 'scheduled' ? { schedule: 'It is scheduled to open; put back, it will have no schedule.' } : {}),
      };
    },
    async run({ activity_id }, api) {
      await api.delete(`/activities/${activity_id}`);
      return { deleted: activity_id, note: 'It can be put back for 30 days with restore_deleted.' };
    },
  }),
  defineTool('teacher:content', 'schedule_activity', {
    title: ['設定開放時間', 'Schedule an activity'],
    description:
      'Set when an activity opens by itself (and closes), move it, or remove the schedule. Only for an activity that is ready. At that time students get it without anybody pressing a button.',
    input: () =>
      z.object({
        activity_id: activityId,
        open_at: moment('When it opens.')
          .nullable()
          .describe('ISO 8601 with an offset, e.g. 2026-09-14T09:00:00+08:00; null removes the schedule.'),
        close_at: moment('When it closes.').optional(),
      }),
    effect: 'publish',
    async confirm({ activity_id, open_at, close_at }, api) {
      const now = await get(api, activity_id);
      const moved = now.kind === 'exam' && now.status === 'scheduled' && open_at !== null;
      return {
        action:
          open_at === null
            ? 'Remove the schedule: it no longer opens by itself.'
            : `Open this activity to all students of the course at ${open_at}.${moved ? ' The new time is sent to the class at once; that notification cannot be taken back.' : ''}`,
        ...about(now),
        ...(open_at === null ? {} : { closes_at: close_at ?? 'not by itself, except after its time limit' }),
        scheduled_now: now.scheduled_open_at ? pick(now, 'scheduled_open_at', 'scheduled_close_at') : null,
        undo: 'Until it opens.',
      };
    },
    async run({ activity_id, open_at, close_at }, api) {
      const path = `/activities/${activity_id}/schedule`;
      const body = { open_at: toMs(open_at ?? ''), close_at: close_at === undefined ? null : toMs(close_at) };
      const now = open_at === null ? await api.delete(path) : await api.put(path, body);
      return pick(now, 'activity_id', 'status', 'scheduled_open_at', 'scheduled_close_at');
    },
  }),
  defineTool('teacher:content', 'set_misconceptions', {
    title: ['標記選項的迷思', 'Tag options with misconceptions'],
    description:
      'Note on wrong options which misunderstanding they reveal. Only teachers see it, no score changes, and it works after the question was answered too.',
    input: () =>
      z.object({
        activity_id: activityId,
        options: z
          .array(z.object({ option_id: uuid('Option id, from get_activity.'), misconception: z.string().trim().min(1).max(60).nullable() }))
          .min(1)
          .max(200)
          .describe('null removes the note.'),
      }),
    effect: 'change',
    async run({ activity_id, options }, api) {
      const { rev } = await get(api, activity_id);
      const changed = await api.put(`/activities/${activity_id}/misconceptions`, { rev, options });
      return { ...pick(changed, 'id', 'title'), changed: options.length, note: UNDO };
    },
  }),
  defineTool('teacher:content', 'get_learning_settings', {
    title: ['學習設定與結果', 'Learning settings and results'],
    description:
      'For one choice question: whether students are asked how sure they are and why they chose, which question checks the same idea again, and what came out of it for the class. Never says who wrote what.',
    input: () => z.object({ activity_id: activityId }),
    untrusted: true,
    async run({ activity_id }, api) {
      const [learning, reasons] = await Promise.all([
        api.get(`/activities/${activity_id}/learning`),
        api.get(`/activities/${activity_id}/reasons`),
      ]);
      const { confidence, transfer } = row(learning.settings);
      return {
        ...pick(learning, 'supported', 'status', 'answered', 'suppressed', 'two_rounds'),
        settings: { confidence, transfer: transfer ? pick(transfer, 'activity_id', 'title', 'status') : null, ask_reason: reasons.enabled },
        result: learning.result ? pick(learning.result, 'item_id', 'confidence', 'rounds', 'verdict') : null,
        transfer_result: learning.transfer_result ?? null,
        reasons: rows(reasons.results).map((r) => pick(r, 'reason', 'option_ids')),
      };
    },
  }),
  defineTool('teacher:content', 'update_learning_settings', {
    title: ['修改學習設定', 'Change the learning settings'],
    description:
      'For one choice question: ask students how sure they are, ask for a one-line reason, or link a second question that checks the same idea (list_transfer_suggestions). Only the given fields change.',
    input: () =>
      z.object({
        activity_id: activityId,
        confidence: z.boolean().optional().describe('Ask how sure they are.'),
        transfer_activity_id: z.uuid().nullable().optional().describe('The question that checks the same idea; null removes the link.'),
        ask_reason: z.boolean().optional().describe('Ask for a one-line reason.'),
      }),
    effect: 'publish',
    async confirm({ activity_id, ...changes }, api) {
      const linked = changes.transfer_activity_id;
      const [now, other] = await Promise.all([get(api, activity_id), linked ? tryRead(() => get(api, linked)) : undefined]);
      const second = () => {
        if (!linked) return linked === null ? 'remove the link' : undefined;
        if (other === undefined) return unread(linked, 'its title');
        return other.course_id === now.course_id ? short(other.title) : `id ${linked} (an activity of another course)`;
      };
      return {
        action: LIVE.includes(String(now.status))
          ? 'Change what this open question asks. Students who are answering it now see the difference at once.'
          : 'Change what this question asks when it is opened.',
        ...{ ...about(now), changes, second_question: second(), undo: UNDO },
      };
    },
    async run({ activity_id, ask_reason, ...settings }, api) {
      const { confidence, transfer_activity_id } = settings;
      if (confidence === undefined && transfer_activity_id === undefined && ask_reason === undefined)
        throw new ToolError('Give at least one setting to change.', 400);
      const path = `/activities/${activity_id}`;
      const empty: Record<string, unknown> = {};
      const [learning, reasons] = await Promise.all([
        confidence === undefined && transfer_activity_id === undefined ? Promise.resolve(empty) : api.put(`${path}/learning`, settings),
        ask_reason === undefined ? Promise.resolve(empty) : api.put(`${path}/reasons`, { enabled: ask_reason }),
      ]);
      return {
        ...pick(learning, 'confidence'),
        ...(learning.transfer ? { transfer: pick(learning.transfer, 'activity_id', 'title') } : {}),
        ...(reasons.enabled === undefined ? {} : { ask_reason: reasons.enabled }),
      };
    },
  }),
  defineTool('teacher:content', 'list_transfer_suggestions', {
    title: ['適合再驗證的題目', 'Questions to check the idea again'],
    description: 'List questions of the course that check the same idea as this one, to be linked with update_learning_settings.',
    input: () => z.object({ activity_id: activityId }),
    run: async ({ activity_id }, api) => ({
      results: rows((await api.get(`/activities/${activity_id}/transfer/suggestions`)).suggestions).map((s) =>
        pick(s, 'activity_id', 'title', 'shared_misconceptions', 'shared_tags'),
      ),
    }),
  }),
  defineTool('teacher:content', 'get_confidence_calibration', {
    title: ['班級信心與答對情況', 'Class confidence and correctness'],
    description:
      'How well the confidence of the class fits its answers, and the questions many got wrong while being sure. Class totals only.',
    input: () => z.object({ course_id: courseId }),
    async run({ course_id }, api) {
      const body = await api.get(`/courses/${course_id}/calibration`);
      return {
        ...pick(body, 'status', 'answered', 'respondent_count', 'levels', 'quadrants'),
        overconfident: rows(body.overconfident).map((q) =>
          pick(q, 'activity_id', 'activity_title', 'item_id', 'prompt', 'answered', 'sure_wrong', 'share', 'concepts'),
        ),
      };
    },
  }),
];
