import * as z from 'zod';
import { course as courseFields } from './common';
import { activityTools, UNDO } from './contentActivities';
import { ToolError, type ToolApi } from './api';
import { short, tryRead, unread } from './names';
import { courseId, defineTool, empty, moment, toMs, uuid, type Tool } from './define';
import { pick, row, rows, WEEKDAYS, type Row } from './shape';

const assignmentId = uuid('Assignment id, from list_assignments.');
const assignment = (a: Row): Row => ({
  ...pick(a, 'id', 'title', 'body', 'due_at', 'max_score'),
  // `status` alone turns into closed when the assignment is due.
  status: a.stored_status ?? a.status,
});
/** An assignment is only in the list of its course. */
async function findAssignment(api: ToolApi, course: string, id: string): Promise<Row> {
  const found = rows((await api.get(`/courses/${course}/assignments`)).results).find((a) => a.id === id);
  if (found === undefined) throw new ToolError('There is no such assignment in this course. Check the ids with list_assignments.', 404);
  return found;
}

const assignmentTools: Tool[] = [
  defineTool('teacher:content', 'update_assignment', {
    title: ['修改或發布作業', 'Change or publish an assignment'],
    description:
      'Change an assignment, publish a draft, or close it. Only the given fields change. Publishing, and a new due date of a published one, notify the whole class at once. Attached files and releasing scores are not possible here.',
    input: () =>
      z.object({
        course_id: courseId,
        assignment_id: assignmentId,
        title: z.string().trim().min(1).max(200).optional(),
        body: z.string().max(10_000).optional().describe('Instructions for the students, in plain text. Replaces the text there is.'),
        due_at: moment('When it is due; null for no due date.').nullable().optional(),
        max_score: z
          .number()
          .positive()
          .max(1000)
          .multipleOf(0.01)
          .nullable()
          .optional()
          .describe('Full score; null when it is not scored.'),
        status: z
          .enum(['draft', 'published', 'closed'])
          .optional()
          .describe('published: students see it and hand in. closed: they see it, nothing more is taken. draft: they no longer see it.'),
      }),
    effect: 'publish',
    async confirm({ course_id, assignment_id, ...changes }, api) {
      const found = await findAssignment(api, course_id, assignment_id);
      const now = assignment(found);
      const [was, will] = [now.status, changes.status ?? now.status];
      const due = changes.due_at !== undefined && (changes.due_at === null ? null : toMs(changes.due_at)) !== (now.due_at ?? null);
      const told =
        was === 'draft' && will !== 'draft'
          ? 'Students see the assignment at once and the whole class is notified. The notification cannot be taken back.'
          : was !== 'draft' && will === 'draft'
            ? 'The assignment disappears for students.'
            : will === 'draft'
              ? 'It stays a draft; students do not see it.'
              : due
                ? 'Students see the change at once and the whole class is notified of the new due date. The notification cannot be taken back.'
                : 'Students see the change at once.';
      return {
        action: told,
        assignment: now.title,
        now,
        changes,
        ...(changes.max_score !== undefined && changes.max_score !== now.max_score
          ? { scores: 'Scores already given stay as they are, but count out of the new full score.' }
          : {}),
        undo: UNDO,
      };
    },
    async run({ course_id, assignment_id, due_at, ...changes }, api) {
      const { rev } = await findAssignment(api, course_id, assignment_id);
      const due = due_at === undefined ? {} : { due_at: due_at === null ? null : toMs(due_at) };
      return assignment(await api.patch(`/assignments/${assignment_id}`, { rev, ...changes, ...due }));
    },
  }),
  defineTool('teacher:content', 'delete_assignment', {
    title: ['刪除作業', 'Delete an assignment'],
    description:
      'Delete an assignment with what was handed in. It disappears for students and its scores no longer count. It can be put back for 30 days (restore_deleted).',
    input: () => z.object({ course_id: courseId, assignment_id: assignmentId }),
    effect: 'change',
    async confirm({ course_id, assignment_id }, api) {
      const now = await findAssignment(api, course_id, assignment_id);
      return {
        action: 'Delete this assignment. Students no longer see it or what they handed in, and its scores no longer count.',
        ...pick(assignment(now), 'title', 'status', 'due_at'),
        ...pick(now, 'submitted_count'),
        undo: 'It can be put back for 30 days with everything handed in.',
      };
    },
    async run({ assignment_id }, api) {
      await api.delete(`/assignments/${assignment_id}`);
      return { deleted: assignment_id, note: 'It can be put back for 30 days with restore_deleted.' };
    },
  }),
  defineTool('teacher:content', 'get_feedback_first', {
    title: ['先看回饋的設定', 'Feedback before scores'],
    description:
      'Whether students read the written feedback of an assignment and answer it before they see their score, until when, and how many have. No names.',
    input: () => z.object({ assignment_id: assignmentId }),
    run: async ({ assignment_id }, api) =>
      pick(
        await api.get(`/assignments/${assignment_id}/feedback-first`),
        ...['enabled', 'until', 'allow_revision', 'scores_released', 'ungraded', 'counts'],
      ),
  }),
  defineTool('teacher:content', 'set_feedback_first', {
    title: ['設定先看回饋', 'Set feedback before scores'],
    description:
      'Let students read the written feedback of a closed, fully graded assignment and answer it before they see their score; move the deadline; or switch it off. After the deadline every score shows by itself.',
    input: () =>
      z.object({
        assignment_id: assignmentId,
        until: moment('Until when, at most 60 days ahead.')
          .nullable()
          .describe('ISO 8601 with an offset, at most 60 days ahead; null switches it off.'),
        allow_revision: z.boolean().default(false).describe('Students may hand in one revised file.'),
      }),
    effect: 'publish',
    async confirm({ assignment_id, until, allow_revision }, api) {
      const now = await api.get(`/assignments/${assignment_id}/feedback-first`);
      return {
        // Nothing this connection may read gives its title without the course.
        assignment: unread(assignment_id, 'its name'),
        action:
          until === null
            ? 'Switch it off. Students see their scores only once the teacher releases them.'
            : `Students who have a grade see the feedback at once, and their score after answering it or after ${until}.`,
        ...(until === null ? {} : { allow_revision }),
        now: pick(now, 'enabled', 'until', 'allow_revision', 'counts'),
        undo: 'In UniCou, as long as the deadline has not passed.',
      };
    },
    async run({ assignment_id, until, allow_revision }, api) {
      const path = `/assignments/${assignment_id}/feedback-first`;
      if (until === null) {
        await api.delete(path);
        return { enabled: false };
      }
      return pick(await api.put(path, { until: toMs(until), allow_revision }), 'enabled', 'until', 'allow_revision');
    },
  }),
];

const PATHS = { activity: 'activities', assignment: 'assignments', folder: 'folders' } as const;

const folder = (f: Row): Row => pick(f, 'id', 'name', 'sort');
const folderId = uuid('Folder id, from list_folders.');
const folderName = z.string().trim().min(1).max(50);
const sort = z.number().int().min(0).max(1_000_000).describe('Place in the list: folders are ordered by it, smallest first.');

const folderTools: Tool[] = [
  defineTool('teacher:content', 'create_folder', {
    title: ['建立資料夾', 'Create a folder'],
    description: 'Create a folder in a course, for example a chapter or a week, to sort activities into.',
    input: () => z.object({ course_id: courseId, name: folderName, sort: sort.optional() }),
    effect: 'create',
    run: async ({ course_id, ...body }, api) => folder(await api.post(`/courses/${course_id}/folders`, body)),
  }),
  defineTool('teacher:content', 'update_folder', {
    title: ['重新命名或移動資料夾', 'Rename or move a folder'],
    description:
      'Rename a folder or change its place in the list. Only the given fields change. Activities are moved with update_activity.',
    input: () => z.object({ folder_id: folderId, name: folderName.optional(), sort: sort.optional() }),
    effect: 'change',
    run: async ({ folder_id, ...body }, api) => folder(await api.patch(`/folders/${folder_id}`, body)),
  }),
  defineTool('teacher:content', 'delete_folder', {
    title: ['刪除資料夾', 'Delete a folder'],
    description:
      'Delete a folder. The activities in it stay in the course, without a folder. It can be put back for 30 days (restore_deleted).',
    input: () => z.object({ course_id: courseId, folder_id: folderId }),
    effect: 'change',
    async confirm({ course_id, folder_id }, api) {
      const found = rows((await api.get(`/courses/${course_id}/folders`)).results).find((f) => f.id === folder_id);
      if (found === undefined) throw new ToolError('There is no such folder in this course. Check the ids with list_folders.', 404);
      return {
        action: 'Delete this folder. The activities in it stay, without a folder.',
        name: found.name,
        undo: 'It can be put back for 30 days, with the activities that were in it.',
      };
    },
    async run({ folder_id }, api) {
      await api.delete(`/folders/${folder_id}`);
      return { deleted: folder_id, note: 'It can be put back for 30 days with restore_deleted.' };
    },
  }),
  defineTool('teacher:content', 'restore_deleted', {
    title: ['還原已刪除的項目', 'Put back something deleted'],
    description:
      'Put back an activity, assignment or folder deleted in the last 30 days, by its id. A scheduled activity comes back without its schedule.',
    input: () => z.object({ what: z.enum(['activity', 'assignment', 'folder']), id: uuid('Id of what was deleted.') }),
    effect: 'publish',
    untrusted: true,
    async confirm({ what, id }, api) {
      const found = await tryRead(() => api.get(`/${PATHS[what]}/${id}/deleted`));
      return {
        action: `Put this ${what} back into its course.`,
        deleted: `${what}, ${short(found?.title ?? found?.name) || unread(id, 'its name')}`,
        ...(what === 'folder'
          ? {}
          : { students: 'If they could see it before it was deleted, they see it again at once, and its scores count again.' }),
        undo: UNDO,
      };
    },
    async run({ what, id }, api) {
      const back = await api.post(`/${PATHS[what]}/${id}/restore`);
      return { ...pick(back, 'id', 'course_id', 'title', 'name', 'status'), note: 'It is back.' };
    },
  }),
];

const date = z.iso.date();
const dates = {
  region: z.enum(['tw', 'hk', 'cn', 'jp', 'kr', 'us', 'au', 'uk']).optional().describe("Whose terms apply. Omit for the user's own."),
  semester: z.string().trim().min(1).max(30).optional().describe('Code of a term from list_course_terms. Omit for the current one.'),
  date_mode: z
    .enum(['term', 'range', 'open'])
    .optional()
    .describe('term: a school term. range: start_date to end_date. open: no end. Give it with every change of the dates.'),
  start_date: date.optional().describe('First day, YYYY-MM-DD. Required for range, optional for open.'),
  end_date: date.optional().describe('Last day, YYYY-MM-DD. For range only.'),
};
const courseTitle = z.string().trim().min(1).max(100);
const description = z.string().max(2000);
const course = (c: Row): Row => ({
  ...courseFields(c),
  ...pick(c, 'date_mode', 'region', 'visible_to_students', 'student_history_enabled'),
});
const DATES = Object.keys(dates);
const NO_UNDO_COURSE = 'A course is not taken back here: the teacher can archive or delete it in UniCou.';

const periodList = (c: Row): Row[] => rows(row(c.periods).periods);
const label = z.string().trim().min(1).max(20);
function periodAt(periods: Row[], name: string): number {
  const at = periods.findIndex((p) => p.label === name);
  if (at < 0) throw new ToolError(`There is no period "${name}". The periods are: ${periods.map((p) => String(p.label)).join(', ')}.`, 400);
  return at;
}
const time = z.string().regex(/^([01]\d|2[0-3]):[0-5]\d$/);

const courseSettingTools: Tool[] = [
  defineTool('teacher:content', 'list_course_terms', {
    title: ['可選的學期', 'Terms to choose from'],
    description:
      "List the current and the next term of each region, for create_course, copy_course and update_course; region is the user's own.",
    input: () => empty,
    async run(_args, api) {
      const { region, regions } = await api.get('/courses/terms');
      const term = (t: unknown) => pick(t, 'code', 'starts_at', 'ends_at');
      return { region, regions: rows(regions).map((r) => ({ id: r.id, current: term(r.current), next: term(r.next) })) };
    },
  }),
  defineTool('teacher:content', 'create_course', {
    title: ['建立課程', 'Create a course'],
    description:
      'Create a new, empty course of which the user is the teacher. Nobody else is in it. To start from an existing one, use copy_course.',
    input: () => z.object({ title: courseTitle, description: description.optional(), ...dates }),
    effect: 'create',
    confirm: (args) => Promise.resolve({ action: 'Create a new course.', ...args, undo: NO_UNDO_COURSE }),
    run: async (args, api) => course(await api.post('/courses', args)),
  }),
  defineTool('teacher:content', 'copy_course', {
    title: ['複製整門課', 'Copy a course'],
    description:
      'Make a new course with the folders, activities and assignments of one the user is the main teacher of; no students, answers or grades. It may ask to be called again while files are copied: use exactly the same arguments. The same copy asked for again within a day returns the one already made.',
    input: () =>
      z.object({
        course_id: courseId.describe('The course to copy.'),
        title: courseTitle.describe('Name of the new course.'),
        description: description.optional().describe('Omit to keep that of the source.'),
        ...dates,
      }),
    effect: 'create',
    async confirm({ course_id, ...args }, api) {
      const { title: from } = await api.get(`/courses/${course_id}`);
      return {
        action: 'Create a new course with the folders, activities and assignments of this one, without students and answers.',
        ...{ from, new_course: args, undo: NO_UNDO_COURSE },
      };
    },
    async run({ course_id, ...body }, api) {
      // The API goes on with the copy it began when it gets the same key again.
      const text = JSON.stringify(['copy_course', course_id, body]);
      const hex = `${await api.seal(text)}${await api.seal(`${text}\n`)}`;
      const key = `${hex.slice(0, 8)}-${hex.slice(8, 12)}-4${hex.slice(13, 16)}-8${hex.slice(17, 20)}-${hex.slice(20)}`;
      const made = await api.post(`/courses/${course_id}/copy`, body, key);
      return { course: course(row(made.course)), ...pick(made, 'copied', 'seb_not_copied') };
    },
  }),
  defineTool('teacher:content', 'update_course', {
    title: ['修改課程設定', 'Change the course settings'],
    description:
      'Change the name, description, dates or visibility of a course. Only the given fields change. Hiding a course from students takes it away from them at once.',
    input: () =>
      z.object({
        course_id: courseId,
        title: courseTitle.optional(),
        description: description.optional(),
        ...dates,
        visible_to_students: z.boolean().optional().describe('false hides the whole course from its students.'),
        student_history_enabled: z.boolean().optional().describe('Students may look at past activities and their own answers.'),
      }),
    effect: 'publish',
    async confirm({ course_id, ...changes }, api) {
      const now = await api.get(`/courses/${course_id}`);
      const dated = Object.keys(changes).some((k) => DATES.includes(k));
      return {
        action: 'Change this course for everyone in it, at once.',
        course: now.title,
        now: pick(
          now,
          'title',
          'description',
          'semester',
          'date_mode',
          'starts_at',
          'ends_at',
          'visible_to_students',
          'student_history_enabled',
        ),
        changes,
        ...(changes.visible_to_students === false
          ? { students: 'They can no longer open the course until it is made visible again.' }
          : {}),
        ...(dated ? { dates: 'Outside its dates a course is on no timetable; after its last day it is archived.' } : {}),
        undo: dated ? 'A change of the dates CANNOT be taken back with one click; set them again by hand.' : UNDO,
      };
    },
    async run({ course_id, ...changes }, api) {
      const { rev } = await api.get(`/courses/${course_id}`);
      return course(await api.patch(`/courses/${course_id}`, { rev, ...changes }));
    },
  }),
  defineTool('teacher:content', 'set_course_meetings', {
    title: ['設定上課時間', 'Set the weekly class times'],
    description:
      'Replace all weekly class times of a course. They are on the timetable of everyone in it. Periods go by their labels, which this tool names when one is wrong.',
    input: () =>
      z.object({
        course_id: courseId,
        meetings: z
          .array(
            z.object({
              weekday: z.enum(WEEKDAYS),
              from_period: label.describe('Label of the first period.'),
              to_period: label.optional().describe('Label of the last period. Omit for a single one.'),
              location: z.string().trim().max(50).optional().describe('Room.'),
            }),
          )
          .max(14)
          .describe('All class times the course will have. An empty list removes them.'),
      }),
    effect: 'publish',
    async confirm({ course_id, meetings }, api) {
      const now = await api.get(`/courses/${course_id}`);
      const periods = periodList(now);
      return {
        action: 'Replace the class times of this course on the timetable of everyone in it.',
        course: now.title,
        now: courseFields(now).meetings ?? [],
        after: meetings.map((m) => ({
          ...m,
          start_time: periods[periodAt(periods, m.from_period)]?.start_time,
          end_time: periods[periodAt(periods, m.to_period ?? m.from_period)]?.end_time,
        })),
        undo: UNDO,
      };
    },
    async run({ course_id, meetings }, api) {
      const periods = periodList(await api.get(`/courses/${course_id}`));
      const body = meetings.map(({ weekday, from_period, to_period, location }) => ({
        weekday: WEEKDAYS.indexOf(weekday),
        period_from: periodAt(periods, from_period),
        period_to: periodAt(periods, to_period ?? from_period),
        location: location ?? null,
      }));
      const saved = await api.put(`/courses/${course_id}/meetings`, { meetings: body });
      return { meetings: courseFields({ meetings: saved.meetings ?? [] }).meetings };
    },
  }),
  defineTool('teacher:content', 'set_course_periods', {
    title: ['設定課程節次表', 'Set the class periods of a course'],
    description:
      'Give a course its own table of class periods, or go back to that of its school. Class times keep their place in the table (first period, second …) and so may get other hours; the table must be long enough for them.',
    input: () =>
      z.object({
        course_id: courseId,
        periods: z
          .array(z.object({ label, start_time: time, end_time: time }))
          .min(1)
          .max(20)
          .nullable()
          .describe('All periods in order; null for the table of the school.'),
      }),
    effect: 'publish',
    async confirm({ course_id, periods }, api) {
      const now = await api.get(`/courses/${course_id}`);
      return {
        action:
          periods === null
            ? 'Remove the course’s own table of periods; that of its school applies.'
            : 'Replace the table of periods of this course. Its class times may get other hours for everyone in it.',
        course: now.title,
        now: periodList(now).map((p) => pick(p, 'label', 'start_time', 'end_time')),
        ...(periods === null ? {} : { after: periods }),
        class_times_now: courseFields(now).meetings ?? [],
        undo: UNDO,
      };
    },
    async run({ course_id, periods }, api) {
      const path = `/courses/${course_id}/periods`;
      const saved = periods === null ? await api.delete(path) : await api.put(path, { periods });
      return {
        periods: periodList(saved).map((p) => pick(p, 'label', 'start_time', 'end_time')),
        meetings: courseFields(saved).meetings ?? [],
      };
    },
  }),
  defineTool('teacher:content', 'archive_course', {
    title: ['封存或取消封存課程', 'Archive a course or bring it back'],
    description:
      'Archive a course: it becomes read-only for everyone and leaves the lists and timetables. Or bring an archived one back. Only a teacher of the course can, not an assistant.',
    input: () => z.object({ course_id: courseId, archived: z.boolean().describe('true archives it, false brings it back.') }),
    effect: 'publish',
    async confirm({ course_id, archived }, api) {
      const now = await api.get(`/courses/${course_id}`);
      return {
        action: archived
          ? 'Archive this course for everyone in it. Whatever is open closes at once, and planned roll calls are cancelled.'
          : 'Bring this course back for everyone in it.',
        ...pick(now, 'title', 'student_count', 'archived_at'),
        undo: archived
          ? 'It can be brought back, but what was closed stays closed and cancelled roll calls have to be planned again.'
          : UNDO,
      };
    },
    run: async ({ course_id, archived }, api) => course(await api.post(`/courses/${course_id}/${archived ? 'archive' : 'unarchive'}`)),
  }),
  defineTool('teacher:content', 'list_slide_decks', {
    title: ['簡報列表', 'Slide decks'],
    description: 'List the slide decks uploaded to a course, by name and number of pages. The pages themselves are only in UniCou.',
    input: () => z.object({ course_id: courseId }),
    run: async ({ course_id }, api) => ({
      results: rows((await api.get(`/courses/${course_id}/slides`)).results).map((d) =>
        pick(d, 'id', 'title', 'page_count', 'ready', 'created_at'),
      ),
    }),
  }),
];

/** Questions, exams, assignments, folders and course settings. */
export const contentTools: Tool[] = [...activityTools, ...assignmentTools, ...folderTools, ...courseSettingTools];
