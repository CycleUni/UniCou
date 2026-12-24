import { z } from 'zod';
import { apiPage, localPage } from './api';
import { announcement, attachments, course } from './common';
import { courseId, defineTool, empty, paging, type Tool } from './define';
import { pick, row, rows, type Row } from './shape';

/** Which role counts is the API's to say, course by course: these only shape what it answers. */
const EITHER = ['student:read', 'teacher:read'] as const;

const assignment =
  (withGrade: boolean) =>
  (a: Row): Row => {
    const base = {
      ...pick(a, 'id', 'title', 'body', 'due_at', 'status', 'max_score', 'scores_released', 'created_at', 'updated_at'),
      attachments: attachments(a.attachments),
    };
    // The API sends it to students only: null before they hand in.
    if (a.my_submission === undefined) return base;
    const mine = a.my_submission === null ? null : row(a.my_submission);
    return {
      ...base,
      my_submission: mine && { ...pick(mine, 'file_name', 'submitted_at'), ...(withGrade && mine.grade ? { grade: mine.grade } : {}) },
    };
  };

/** For courses taken and courses taught alike, and the week of either. */
export const courseTools: Tool[] = [
  defineTool(EITHER, 'list_my_courses', {
    title: ['我的課程', 'My courses'],
    description:
      'List the courses of the user with their role in each (student, or owner or ta when they teach or assist it) and weekly meeting times (Taiwan time). Start here to get course ids. archived=true lists past courses instead of current ones.',
    input: z.object({ archived: z.boolean().default(false).describe('true for archived (past) courses.'), ...paging }),
    async run({ archived, ...page }, api) {
      const { results } = await api.get('/courses', { archived });
      // Courses of a role the connection does not cover would only lead to refusals.
      const usable = (c: Row) => api.scopes.includes(c.role === 'student' ? 'student:read' : 'teacher:read');
      return localPage(rows(results).filter(usable), page, course);
    },
  }),
  defineTool(EITHER, 'get_course', {
    title: ['課程資訊', 'Course details'],
    description: 'Get one course of the user: their role in it, description, teacher, dates and weekly meeting times.',
    input: z.object({ course_id: courseId }),
    untrusted: true,
    run: async ({ course_id }, api) => course(await api.get(`/courses/${course_id}`)),
  }),
  defineTool(EITHER, 'get_my_timetable', {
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
  defineTool(EITHER, 'list_assignments', {
    title: ['作業列表', 'Assignments'],
    description:
      'List the assignments of a course with instructions and due date. In a course the user teaches, drafts are included. In a course they take, my_submission says whether they have handed in (null when not), with score and feedback only when the connection may read grades. Submitting is done in UniCou.',
    input: z.object({ course_id: courseId, ...paging }),
    untrusted: true,
    run: async ({ course_id, ...page }, api) =>
      localPage((await api.get(`/courses/${course_id}/assignments`)).results, page, assignment(api.scopes.includes('student:records'))),
  }),
  defineTool(EITHER, 'list_announcements', {
    title: ['公告列表', 'Announcements'],
    description: 'List the announcements of a course, newest first, with their full text.',
    input: z.object({ course_id: courseId, ...paging }),
    untrusted: true,
    run: async ({ course_id, ...page }, api) =>
      apiPage(api, `/courses/${course_id}/announcements`, page, {}, announcement, (body) => pick(body, 'unread_count')),
  }),
];
