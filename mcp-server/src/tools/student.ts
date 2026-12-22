import { z } from 'zod';
import { apiPage, localPage } from './api';
import { announcement, attachments, course } from './common';
import { courseId, defineTool, empty, moment, paging, toMs, uuid, type Tool } from './define';
import { omit, pick, row, rows, type Row } from './shape';

const assignment =
  (withGrade: boolean) =>
  (a: Row): Row => {
    const mine = a.my_submission === null || a.my_submission === undefined ? null : row(a.my_submission);
    return {
      ...pick(a, 'id', 'title', 'body', 'due_at', 'status', 'max_score', 'created_at'),
      attachments: attachments(a.attachments),
      my_submission: mine && { ...pick(mine, 'file_name', 'submitted_at'), ...(withGrade && mine.grade ? { grade: mine.grade } : {}) },
    };
  };

export const studentTools: Tool[] = [
  defineTool('student', 'student:read', 'list_my_courses', {
    title: ['我的課程', 'My courses'],
    description:
      'List the courses the user takes as a student, with weekly meeting times (Taiwan time). Start here to get course ids. archived=true lists past courses instead of current ones.',
    input: z.object({ archived: z.boolean().default(false).describe('true for archived (past) courses.'), ...paging }),
    async run({ archived, ...page }, api) {
      const { results } = await api.get('/courses', { archived });
      return localPage(
        rows(results).filter((c) => c.role === 'student'),
        page,
        course,
      );
    },
  }),
  defineTool('student', 'student:read', 'get_course', {
    title: ['課程資訊', 'Course details'],
    description: 'Get one course the user takes: description, teacher, dates and weekly meeting times.',
    input: z.object({ course_id: courseId }),
    untrusted: true,
    run: async ({ course_id }, api) => course(await api.get(`/courses/${course_id}`)),
  }),
  defineTool('student', 'student:read', 'get_my_timetable', {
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
  defineTool('student', 'student:read', 'list_assignments', {
    title: ['作業列表', 'Assignments'],
    description:
      'List the assignments of a course with instructions, due date and whether the user has submitted (my_submission is null when not). Scores and feedback are included only when the connection may read grades. Submitting is done in UniCou.',
    input: z.object({ course_id: courseId, ...paging }),
    untrusted: true,
    run: async ({ course_id, ...page }, api) =>
      localPage((await api.get(`/courses/${course_id}/assignments`)).results, page, assignment(api.scopes.includes('student:records'))),
  }),
  defineTool('student', 'student:read', 'list_announcements', {
    title: ['公告列表', 'Announcements'],
    description: 'List the announcements of a course, newest first, with their full text.',
    input: z.object({ course_id: courseId, ...paging }),
    untrusted: true,
    async run({ course_id, ...page }, api) {
      const list = await apiPage(api, `/courses/${course_id}/announcements`, page, {}, announcement);
      return { ...list.page, ...pick(list.body, 'unread_count') };
    },
  }),
  defineTool('student', 'student:read', 'get_announcement', {
    title: ['公告內容', 'Announcement'],
    description: 'Get one announcement by id.',
    input: z.object({ announcement_id: uuid('Announcement id, from list_announcements.') }),
    untrusted: true,
    run: async ({ announcement_id }, api) => announcement(await api.get(`/announcements/${announcement_id}`)),
  }),
  defineTool('student', 'student:records', 'get_my_grade', {
    title: ['我的成績', 'My grade'],
    description:
      "Get the user's own grade in a course: each component with its weight, and the total so far. Fails when the teacher keeps grades hidden.",
    input: z.object({ course_id: courseId }),
    run: async ({ course_id }, api) =>
      pick(await api.get(`/courses/${course_id}/me/grade`), 'components', 'scores', 'attendance', 'auditing', 'total'),
  }),
  defineTool('student', 'student:records', 'get_my_attendance', {
    title: ['我的出席', 'My attendance'],
    description: "Get the user's own attendance in a course: a summary, and the sessions with the status of each.",
    input: z.object({ course_id: courseId, ...paging }),
    async run({ course_id, ...page }, api) {
      const body = await api.get(`/courses/${course_id}/me/attendance`);
      return {
        summary: body.summary,
        ...localPage(body.results, page, (r) => pick(r, 'title', 'opened_at', 'closed_at', 'status', 'leave_type', 'checked_in_at')),
      };
    },
  }),
  defineTool('student', 'student:records', 'get_my_course_stats', {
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
  defineTool('student', 'student:records', 'get_study_plan', {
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
  defineTool('student', 'student:plan', 'add_study_exam', {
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
