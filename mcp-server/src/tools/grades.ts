import * as z from 'zod';
import { localPage, ToolError, type ToolApi } from './api';
import { namesakes, person } from './common';
import { activityId, courseId, defineTool, paging, uuid, type Tool } from './define';
import { everyPage, oneByOne, PEOPLE, together } from './many';
import { pick, row, rows, start, type Row } from './shape';

const itemId = uuid('Question id, from get_activity.');
const studentId = uuid('Student id (user_id), from list_students or list_roster.');
const alertId = uuid('Alert id, from list_learning_alerts.');
const UNDO = 'Marked in UniCou as changed by an AI tool. It can be taken back there for 30 days.';

const RULES = {
  consecutive_absence: z.object({ enabled: z.boolean(), count: z.number().int().min(2).max(20).describe('Absences in a row.') }),
  absence_rate: z.object({
    enabled: z.boolean(),
    percent: z.number().int().min(1).max(100),
    min_sheets: z.number().int().min(1).max(50).describe('Only once this many attendance sheets are closed.'),
  }),
  answer_rate: z.object({
    enabled: z.boolean(),
    recent: z.number().int().min(1).max(100).describe('Look at this many of the latest questions.'),
    percent: z.number().int().min(1).max(100).describe('Warn below this share answered.'),
  }),
  grade: z.object({ enabled: z.boolean(), below: z.number().int().min(1).max(100) }),
  overdue_homework: z.object({ enabled: z.boolean(), count: z.number().int().min(1).max(20) }),
};
const rules = Object.fromEntries(Object.entries(RULES).map(([k, rule]) => [k, rule.partial().optional()])) as {
  [K in keyof typeof RULES]: z.ZodOptional<ReturnType<(typeof RULES)[K]['partial']>>;
};
const ruleNames = Object.keys(RULES) as (keyof typeof RULES)[];

const WEIGHTS = ['attendance', 'answer_rate', 'correct_rate', 'exam', 'homework', 'peer'] as const;
const percent = z.number().int().min(0).max(100);

/** The rows of `found` for the people named, in the order they were named; whoever is missing is named in the refusal. */
function matched<G extends { user_id: string }>(grades: readonly G[], found: readonly Row[], missing: string) {
  if (new Set(grades.map((g) => g.user_id)).size !== grades.length) throw new ToolError('A student is listed twice.', 400);
  const by = new Map(found.map((r) => [r.user_id, r]));
  const gone = grades.filter((g) => !by.has(g.user_id));
  if (gone.length > 0) throw new ToolError(`${missing}: ${gone.map((g) => g.user_id).join(', ')}`, 404);
  return grades.map((g) => ({ ...g, now: row(by.get(g.user_id)) }));
}

interface ExamGrades {
  activity_id: string;
  item_id: string;
  grades: { user_id: string; score: number | null }[];
}
async function examGrades({ activity_id, item_id, grades }: ExamGrades, api: ToolApi) {
  const [activity, found] = await together(
    api.get(`/activities/${activity_id}`),
    everyPage(api, `/activities/${activity_id}/responses`, { item: item_id }),
  );
  const of = matched(grades, found, 'No answer to this question from');
  return {
    activity,
    of,
    others: namesakes(
      of.map((g) => g.now),
      found,
    ),
  };
}

async function assignmentOf(api: ToolApi, course_id: string, id: string): Promise<Row> {
  const found = rows((await api.get(`/courses/${course_id}/assignments`)).results).find((a) => a.id === id);
  if (found === undefined) throw new ToolError('There is no such assignment in this course. Check it with list_assignments.', 404);
  return found;
}

interface SubmissionGrades {
  course_id: string;
  assignment_id: string;
  grades: { user_id: string; score?: number | null | undefined; feedback?: string | undefined }[];
}
async function submissionGrades({ course_id, assignment_id, grades }: SubmissionGrades, api: ToolApi) {
  const [assignment, found] = await together(
    assignmentOf(api, course_id, assignment_id),
    everyPage(api, `/assignments/${assignment_id}/submissions`),
  );
  const handedIn = found.filter((s) => s.submitted !== false);
  const of = matched(grades, handedIn, 'Nothing handed in by').map(({ now, ...g }) => ({
    now,
    user_id: g.user_id,
    score: g.score === undefined ? (now.score ?? null) : g.score,
    feedback: g.feedback ?? now.feedback ?? '',
  }));
  return {
    assignment,
    of,
    others: namesakes(
      of.map((g) => g.now),
      handedIn,
    ),
  };
}

const correctionInput = z.object({
  activity_id: activityId,
  item_id: itemId,
  how: z
    .enum(['set_key', 'add_accepted', 'full_credit'])
    .describe(
      'set_key replaces the correct answer, add_accepted also accepts another one (single choice and text), full_credit gives everyone full marks.',
    ),
  option_ids: z.array(z.uuid()).min(1).max(100).optional().describe('For single and multi: option ids, from get_activity.'),
  accepted_texts: z.array(z.string().trim().min(1).max(200)).min(1).max(20).optional().describe('For text: the accepted answers.'),
  numeric: z
    .object({
      formula: z.string().trim().min(1).max(200),
      tolerance_mode: z.enum(['abs', 'rel']),
      tolerance: z.number().min(0),
    })
    .optional()
    .describe('For numeric: how the answer is computed, and how far off is still correct.'),
  reason: z.string().trim().min(1).max(200).describe('Shown to the students whose score changes.'),
  replace_hand_grades: z.boolean().default(false).describe('true also replaces scores that were given by hand.'),
  acknowledge_frozen: z.boolean().default(false).describe('true only when the user agreed to change scores although the roster is frozen.'),
});
type Correction = z.output<typeof correctionInput>;

/** What the correction would do, worked out by the API; and what to send so that exactly this is done. */
async function correction(args: Correction, api: ToolApi) {
  const at = `/activities/${args.activity_id}/items/${args.item_id}/corrections`;
  const change =
    args.how === 'full_credit'
      ? { op: args.how }
      : {
          op: args.how,
          ...(args.option_ids && { option_ids: args.option_ids }),
          ...(args.accepted_texts && { correct_text: args.accepted_texts.join('\n') }),
          ...(args.numeric && {
            numeric: { formula: args.numeric.formula, tolerance: { mode: args.numeric.tolerance_mode, value: args.numeric.tolerance } },
          }),
        };
  const ask = (override: unknown[]) => api.post(`${at}:preview`, { change, override_manual: override });
  let preview = await ask([]);
  const byHand = rows(preview.students).flatMap((s) => (s.manual ? [row(s.manual).response_id] : []));
  const override = args.replace_hand_grades ? byHand : [];
  if (override.length > 0) preview = await ask(override);
  if (preview.no_change === true) throw new ToolError('This is how the question is graded already.', 409);
  if (preview.roster_frozen === true && !args.acknowledge_frozen)
    throw new ToolError(
      'The roster is frozen, so the grades may have been handed in already. Ask the user; if they still want it, set acknowledge_frozen to true.',
      409,
    );
  return { at, preview, body: { change, override_manual: override } };
}

async function schemeAfter(
  args: {
    course_id: string;
    weights?: Partial<Record<(typeof WEIGHTS)[number], number>> | undefined;
    late_credit?: number | undefined;
    leave_credit?: number | null | undefined;
    visible_to_students?: boolean | undefined;
  },
  api: ToolApi,
) {
  const now = await api.get(`/courses/${args.course_id}/grade-scheme`);
  const attendance = row(now.attendance);
  const next = {
    weights: { ...row(now.weights), ...args.weights },
    attendance: {
      late_credit: args.late_credit ?? attendance.late_credit,
      leave_credit: args.leave_credit === undefined ? attendance.leave_credit : args.leave_credit,
    },
    visible_to_students: args.visible_to_students ?? now.visible_to_students,
  };
  return { now, next };
}

const scheme = (s: Row) => pick(s, 'weights', 'attendance', 'visible_to_students');
const settings = (s: Row) => pick(s, 'enabled', ...ruleNames, 'department');
const alert = (a: Row): Row => ({
  id: a.id,
  ...person(a),
  ...pick(a, 'rule', 'value', 'threshold', 'status', 'note', 'triggered_at', 'cleared_at', 'handled_at', 'handled_by_name', 'care_sent_at'),
});

/** One that still applies: the change log cannot read the others. */
async function findAlert(api: ToolApi, course_id: string, id: string): Promise<Row> {
  const { results } = await api.get(`/courses/${course_id}/alerts`);
  const found = rows(results).find((a) => a.id === id);
  if (found === undefined)
    throw new ToolError(
      'There is no such alert in this course, or it no longer applies. Check it with list_learning_alerts; cleared ones are handled in UniCou.',
      404,
    );
  return found;
}

/** Grading, corrections and early warning. */
export const gradeTools: Tool[] = [
  defineTool('teacher:grades', 'grade_exam_answers', {
    title: ['批改考試作答', 'Grade exam answers'],
    description:
      'Set the score of up to 10 students for one question of a closed exam; call it again for more. For questions graded by hand, and to override an automatic score. If the answer key is wrong for everyone use correct_answer_key instead. Read the answers first with list_activity_responses.',
    input: () =>
      z.object({
        activity_id: activityId,
        item_id: itemId,
        grades: z
          .array(
            z.object({
              user_id: studentId,
              score: z.number().min(0).nullable().describe('null removes the score given by hand; an automatic one comes back.'),
            }),
          )
          .min(1)
          .max(PEOPLE),
      }),
    effect: 'change',
    untrusted: true,
    async confirm(args, api) {
      const { activity, of, others } = await examGrades(args, api);
      const item = rows(activity.items).find((i) => i.id === args.item_id);
      return {
        exam: activity.title,
        question: { ...pick(item, 'points'), prompt: start(item?.prompt) },
        students: of.map((g) => ({ ...person(g.now), score_now: g.now.score ?? null, new_score: g.score })),
        ...others,
        note: UNDO,
      };
    },
    async run(args, api) {
      const { of } = await examGrades(args, api);
      return oneByOne(
        of,
        (g) => person(g.now),
        async (g) =>
          pick(await api.patch(`/responses/${String(g.now.response_id)}/grade`, { score: g.score, rev: g.now.grade_rev }), 'score'),
      );
    },
  }),
  defineTool('teacher:grades', 'grade_submissions', {
    title: ['批改作業', 'Grade submissions'],
    description:
      'Set the score, the feedback or both of up to 10 students for one assignment; call it again for more. What is left out stays as it is. Only for students who handed something in: see list_submissions.',
    input: () =>
      z.object({
        course_id: courseId,
        assignment_id: uuid('Assignment id, from list_assignments.'),
        grades: z
          .array(
            z.object({
              user_id: studentId,
              score: z.number().min(0).nullable().optional().describe('null removes the score.'),
              feedback: z.string().max(2000).optional().describe('The student reads it. An empty string removes it.'),
            }),
          )
          .min(1)
          .max(PEOPLE),
      }),
    effect: 'change',
    untrusted: true,
    async confirm(args, api) {
      const { assignment, of, others } = await submissionGrades(args, api);
      return {
        assignment: pick(assignment, 'title', 'max_score', 'scores_released'),
        students: of.map((g) => ({
          ...person(g.now),
          now: { score: g.now.score ?? null, feedback: g.now.feedback ?? '' },
          new: { score: g.score, feedback: g.feedback },
        })),
        ...others,
        note: UNDO,
      };
    },
    async run(args, api) {
      const { of } = await submissionGrades(args, api);
      return oneByOne(
        of,
        (g) => person(g.now),
        async (g) =>
          pick(
            await api.put(`/assignments/${args.assignment_id}/submissions/${g.user_id}/grade`, { score: g.score, feedback: g.feedback }),
            'score',
            'feedback',
          ),
      );
    },
  }),
  defineTool('teacher:grades', 'release_assignment_scores', {
    title: ['公布作業成績', 'Release assignment scores'],
    description:
      'Show the scores and feedback of an assignment to its students, or hide them again. Showing them notifies the whole class. An exam is released with set_live_options.',
    input: () =>
      z.object({
        course_id: courseId,
        assignment_id: uuid('Assignment id, from list_assignments.'),
        released: z.boolean().describe('true shows them, false hides them again.'),
      }),
    effect: 'publish',
    async confirm({ course_id, assignment_id, released }, api) {
      const now = await assignmentOf(api, course_id, assignment_id);
      return {
        assignment: pick(now, 'title', 'status', 'scores_released'),
        released,
        note: `${
          released
            ? 'Students see their score and feedback at once, and the whole class is notified. What was seen and the notification cannot be taken back.'
            : 'Students no longer see their score and feedback.'
        } ${UNDO}`,
      };
    },
    async run({ course_id, assignment_id, released }, api) {
      const { rev } = await assignmentOf(api, course_id, assignment_id);
      return pick(await api.patch(`/assignments/${assignment_id}`, { rev, scores_released: released }), 'id', 'title', 'scores_released');
    },
  }),
  defineTool('teacher:grades', 'list_corrections', {
    title: ['更正紀錄', 'Corrections'],
    description:
      'List the corrections made to the answer key of a closed exam: which question, the key before and after, why, by whom, and whose score changed.',
    input: () => z.object({ activity_id: activityId, ...paging }),
    untrusted: true,
    async run({ activity_id, ...page }, api) {
      const { results } = await api.get(`/activities/${activity_id}/corrections`);
      return localPage(results, page, (c) => ({
        ...pick(c, 'id', 'item_id', 'item_no', 'op', 'reason', 'key_before', 'key_after', 'actor_name', 'created_at'),
        changes: rows(c.changes).map((s) => ({ ...person(s), ...pick(s, 'item_before', 'item_after', 'total_before', 'total_after') })),
      }));
    },
  }),
  defineTool('teacher:grades', 'correct_answer_key', {
    title: ['更正答案並重新計分', 'Correct the answer key'],
    description:
      'Correct the answer key of one question of a closed exam and grade everyone again. Students whose score changes are told, with the reason. Cannot be taken back; only another correction changes it again. Give option_ids, accepted_texts or numeric to match the type of the question. Image regions (hotspot) are corrected in UniCou.',
    input: () => correctionInput,
    effect: 'publish',
    untrusted: true,
    async confirm(args, api) {
      const [{ preview }, activity] = await together(correction(args, api), api.get(`/activities/${args.activity_id}`));
      return {
        exam: activity.title,
        question: start(rows(activity.items).find((i) => i.id === args.item_id)?.prompt) ?? `id ${args.item_id}`,
        ...pick(preview, 'key_before', 'key_after', 'counts', 'pending_windows', 'roster_frozen'),
        students: rows(preview.students).map((s) => ({
          ...person(s),
          ...pick(s, 'item_before', 'item_after', 'total_before', 'total_after'),
          ...(s.manual ? { graded_by_hand: pick(s.manual, 'score', 'corrected', 'replace') } : {}),
        })),
        reason: args.reason,
        note:
          preview.revealed === true
            ? 'Everyone is graded again and the students above are notified. This cannot be taken back.'
            : 'Everyone is graded again. Results are not visible to students yet. This cannot be taken back.',
        digest: preview.digest,
      };
    },
    async run(args, api) {
      const { at, preview, body } = await correction(args, api);
      const done = await api.post(at, {
        ...body,
        reason: args.reason,
        digest: preview.digest,
        ...(args.acknowledge_frozen ? { acknowledge_frozen: true } : {}),
      });
      const c = row(done.correction);
      return { ...pick(c, 'id', 'item_no', 'key_after', 'created_at'), students_changed: rows(c.changes).length };
    },
  }),
  defineTool('teacher:grades', 'get_grade_scheme', {
    title: ['成績計算方式', 'Grade scheme'],
    description:
      'Get how the course grade is computed: the weight of each component in percent, what being late or on leave counts (percent of present; null leaves the session out), and whether students see their grade.',
    input: () => z.object({ course_id: courseId }),
    run: async ({ course_id }, api) => scheme(await api.get(`/courses/${course_id}/grade-scheme`)),
  }),
  defineTool('teacher:grades', 'update_grade_scheme', {
    title: ['修改成績計算方式', 'Change the grade scheme'],
    description:
      'Change how the course grade is computed, for everyone at once. Only the given fields change; all weights together must be 100. Showing grades to students notifies the class.',
    input: () =>
      z.object({
        course_id: courseId,
        weights: z
          .object(
            Object.fromEntries(WEIGHTS.map((w) => [w, percent.optional()])) as Record<
              (typeof WEIGHTS)[number],
              z.ZodOptional<typeof percent>
            >,
          )
          .optional(),
        late_credit: percent.optional(),
        leave_credit: percent.nullable().optional().describe('null leaves sessions on leave out of the count.'),
        visible_to_students: z.boolean().optional(),
      }),
    effect: 'publish',
    async confirm(args, api) {
      const [{ now, next }, course] = await together(schemeAfter(args, api), api.get(`/courses/${args.course_id}`));
      const total = Object.values(next.weights).reduce<number>((sum, w) => sum + w, 0);
      if (Object.keys(next.weights).length > 0 && total !== 100) throw new ToolError(`The weights add up to ${total}, not 100.`, 400);
      return {
        course: course.title,
        now: scheme(now),
        new: next,
        note: `The grade of every student in the course is computed anew.${
          next.visible_to_students === true && now.visible_to_students !== true ? ' The class is notified that grades are visible.' : ''
        } ${UNDO}`,
      };
    },
    async run(args, api) {
      const { now, next } = await schemeAfter(args, api);
      return scheme(await api.put(`/courses/${args.course_id}/grade-scheme`, { ...next, rev: now.rev }));
    },
  }),
  defineTool('teacher:grades', 'get_alert_settings', {
    title: ['學習預警設定', 'Alert settings'],
    description: 'Get the rules by which a course warns its teachers about students: which are on, and their thresholds.',
    input: () => z.object({ course_id: courseId }),
    run: async ({ course_id }, api) => settings(await api.get(`/courses/${course_id}/alert-settings`)),
  }),
  defineTool('teacher:grades', 'update_alert_settings', {
    title: ['修改學習預警設定', 'Change alert settings'],
    description:
      'Change the rules by which a course warns its teachers about students. Only the given fields change. Students are not told. It takes effect with the next daily check.',
    input: () =>
      z.object({
        course_id: courseId,
        enabled: z.boolean().optional().describe('false turns all warnings of the course off.'),
        ...rules,
        department: z.string().trim().max(60).optional().describe('For the statistics of the school. An empty string removes it.'),
      }),
    effect: 'change',
    async run({ course_id, enabled, department, ...given }, api) {
      const at = `/courses/${course_id}/alert-settings`;
      const now = await api.get(at);
      return settings(
        await api.put(at, {
          enabled: enabled ?? now.enabled,
          ...Object.fromEntries(ruleNames.map((r) => [r, { ...row(now[r]), ...given[r] }])),
          department: department ?? now.department ?? null,
          rev: now.rev,
        }),
      );
    },
  }),
  defineTool('teacher:grades', 'list_learning_alerts', {
    title: ['學習警示', 'Learning alerts'],
    description:
      'List the warnings about students of a course: which rule was met, the value and its threshold, and how it was handled. By default only those that still apply.',
    input: () =>
      z.object({
        course_id: courseId,
        status: z.enum(['open', 'cared', 'resolved']).optional(),
        include_cleared: z.boolean().default(false).describe('true also lists those whose condition no longer applies.'),
        ...paging,
      }),
    untrusted: true,
    async run({ course_id, status, include_cleared, ...page }, api) {
      const { results } = await api.get(`/courses/${course_id}/alerts`, { status, include_cleared: include_cleared ? 1 : undefined });
      return localPage(results, page, alert);
    },
  }),
  defineTool('teacher:grades', 'update_learning_alert', {
    title: ['處理學習警示', 'Handle a learning alert'],
    description:
      'Set the status or the note of one warning about a student. Only teachers and assistants of the course see both; the student is not told.',
    input: () =>
      z.object({
        course_id: courseId,
        alert_id: alertId,
        status: z.enum(['open', 'cared', 'resolved']).optional().describe('cared: someone looked after the student.'),
        note: z.string().trim().max(1000).optional().describe('Replaces the note. An empty string removes it.'),
      }),
    effect: 'change',
    untrusted: true,
    async run({ course_id, alert_id, status, note }, api) {
      const { rev } = await findAlert(api, course_id, alert_id);
      const body = { rev, ...(status === undefined ? {} : { status }), ...(note === undefined ? {} : { note: note || null }) };
      return alert(await api.patch(`/courses/${course_id}/alerts/${alert_id}`, body));
    },
  }),
  defineTool('teacher:grades', 'send_care_message', {
    title: ['傳送關懷訊息', 'Send a care message'],
    description:
      'Send a short message to the student of one warning, as a notification from the course. Once per warning. It cannot be taken back, and UniCou keeps no copy of the text.',
    input: () => z.object({ course_id: courseId, alert_id: alertId, message: z.string().trim().min(1).max(200) }),
    effect: 'publish',
    untrusted: true,
    async confirm({ course_id, alert_id, message }, api) {
      const found = await findAlert(api, course_id, alert_id);
      if (typeof found.care_sent_at === 'number') throw new ToolError('A message was sent for this warning already.', 409);
      return { to: person(found), message, note: 'Sent to the student at once. It cannot be taken back.' };
    },
    async run({ course_id, alert_id, message }, api) {
      const sent = await api.post(`/courses/${course_id}/alerts/${alert_id}/care`, { message });
      return { sent: true, ...pick(sent, 'status', 'care_sent_at') };
    },
  }),
  defineTool('teacher:grades', 'decide_early_warning', {
    title: ['決定預警名單', 'Decide on an early warning'],
    description:
      "Record the teacher's decision on one student suggested by get_early_warning: on the list, not on it, or undecided. Only for a decision the user made. Nothing is sent to the student or the school.",
    input: () =>
      z.object({
        course_id: courseId,
        user_id: studentId,
        decision: z.enum(['confirmed', 'excluded', 'undecided']),
        note: z
          .string()
          .trim()
          .max(500)
          .optional()
          .describe('Omit to keep the note. An empty string removes it. excluded always removes it.'),
      }),
    effect: 'change',
    untrusted: true,
    async run({ course_id, user_id, decision, note }, api) {
      const { students } = await api.get(`/courses/${course_id}/early-warning`);
      const now = rows(students).find((s) => s.user_id === user_id);
      if (now === undefined) throw new ToolError('This student is not among the suggestions of get_early_warning.', 404);
      await api.put(`/courses/${course_id}/early-warning/${user_id}`, {
        decision: decision === 'undecided' ? null : decision,
        note: note === undefined ? (now.note ?? null) : note || null,
      });
      return { ...person(now), decision };
    },
  }),
];
