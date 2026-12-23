import { z } from 'zod';
import { localPage } from './api';
import { announcement } from './common';
import { courseId, defineTool, empty, moment, paging, toMs, uuid, type Tool } from './define';
import { omit, pick, rows, type Row } from './shape';

export const studentTools: Tool[] = [
  defineTool('student:read', 'get_my_timetable', {
    title: ['我的課表', 'My timetable'],
    description:
      'Get the classes the user added to their timetable by hand (courses that are not in UniCou). Meeting times of UniCou courses are in list_my_courses; combine both for a full week.',
    input: empty,
    run: async (_args, api) => ({
      entries: rows((await api.get('/me/timetable')).entries).map((e) =>
        pick(e, 'title', 'teacher', 'weekday', 'start_time', 'end_time', 'from_label', 'to_label', 'location'),
      ),
    }),
  }),
  defineTool('student:read', 'get_announcement', {
    title: ['公告內容', 'Announcement'],
    description: 'Get one announcement by id.',
    input: z.object({ announcement_id: uuid('Announcement id, from list_announcements.') }),
    untrusted: true,
    run: async ({ announcement_id }, api) => announcement(await api.get(`/announcements/${announcement_id}`)),
  }),
  defineTool('student:records', 'get_my_grade', {
    title: ['我的成績', 'My grade'],
    description:
      "Get the user's own grade in a course: each component with its weight, and the total so far. Fails when the teacher keeps grades hidden.",
    input: z.object({ course_id: courseId }),
    run: async ({ course_id }, api) =>
      pick(await api.get(`/courses/${course_id}/me/grade`), 'components', 'scores', 'attendance', 'auditing', 'total'),
  }),
  defineTool('student:records', 'get_my_attendance', {
    title: ['我的出席', 'My attendance'],
    description: "Get the user's own attendance in a course: a summary, and the sessions with the status of each.",
    input: z.object({ course_id: courseId, ...paging }),
    async run({ course_id, ...page }, api) {
      const body = await api.get(`/courses/${course_id}/me/attendance`);
      const session = (r: Row) => pick(r, 'title', 'opened_at', 'closed_at', 'status', 'leave_type', 'checked_in_at');
      return localPage(body.results, page, session, pick(body, 'summary'));
    },
  }),
  defineTool('student:records', 'get_my_course_stats', {
    title: ['我的作答統計', 'My answer statistics'],
    description: "Get the user's own answer and correct rates in a course, in total and per folder (chapter). Rates are 0 to 1.",
    input: z.object({ course_id: courseId }),
    async run({ course_id }, api) {
      const stats = await api.get(`/courses/${course_id}/me/stats`);
      return {
        ...pick(stats, 'total_items', 'answered', 'correct', 'answer_rate', 'correct_rate'),
        ...pick(stats, 'closed_sessions', 'on_time', 'late', 'absent', 'leave', 'attendance_rate'),
        folders: rows(stats.folders).map((f) => omit(f, 'folder_id')),
      };
    },
  }),
  defineTool('student:records', 'get_study_plan', {
    title: ['讀書計畫', 'Study plan'],
    description: "Get the user's upcoming exams and due dates across courses, and the study sessions planned for them.",
    input: empty,
    async run(_args, api) {
      const plan = await api.get('/me/study-plan');
      return {
        events: rows(plan.events).map((e) => pick(e, 'id', 'kind', 'title', 'at', 'course_title', 'days_left')),
        sessions: rows(plan.sessions).map((s) => pick(s, 'event_id', 'title', 'start_at', 'end_at')),
      };
    },
  }),
  defineTool('student:plan', 'add_study_exam', {
    title: ['加入考試日期', 'Add an exam date'],
    description:
      "Add an exam to the user's own study plan, so UniCou plans study sessions before it. Only the user sees it. Calling it twice adds it twice.",
    input: z.object({
      title: z.string().trim().min(1).max(100).describe('Name of the exam, e.g. "Calculus midterm".'),
      exam_at: moment('When the exam starts.'),
    }),
    effect: 'create',
    run: async ({ title, exam_at }, api) =>
      pick(await api.post('/me/study-exams', { title, exam_at: toMs(exam_at) }), 'id', 'title', 'exam_at'),
  }),
];
