import * as z from 'zod';
import { apiPage, localPage } from './api';
import { defineTool, empty, paging, uuid, type Tool } from './define';
import { omit, pick, row, rows, type Row } from './shape';

const schoolId = uuid('Only this school, from list_schools. A school administrator always sees their own school only.').optional();
const search = (what: string) => z.string().trim().min(1).max(100).optional().describe(what);

const PERIODS = { '1d': 1, '7d': 7, '30d': 30, '90d': 90, '365d': 365, all: 0 } as const;
const period = z.enum(['1d', '7d', '30d', '90d', '365d', 'all']).default('30d').describe('How far back.');

const school = (value: unknown): unknown => (value ? pick(value, 'id', 'name') : null);

/** Names only: e-mail addresses need admin:people. */
const course = (c: Row): Row => ({
  ...pick(c, 'id', 'title', 'semester', 'department', 'archived', 'archived_at', 'student_count', 'ta_count', 'created_at'),
  ...(c.owner ? { owner: pick(c.owner, 'id', 'display_name') } : {}),
  ...(c.counts ? { counts: c.counts } : {}),
});

export const adminTools: Tool[] = [
  defineTool('admin:read', 'get_overview', {
    title: ['總覽', 'Overview'],
    description: 'Get the current totals: users by role, pending teacher applications, active and archived courses, and the last 7 days.',
    input: () => empty,
    run: async (_args, api) => pick(await api.get('/admin/overview'), 'users', 'pending_teachers', 'courses', 'last_7d', 'generated_at'),
  }),
  defineTool('admin:read', 'get_active_users', {
    title: ['活躍使用者', 'Active users'],
    description: 'Get daily and monthly active users over time. available=false means the figures cannot be read right now.',
    input: () => z.object({ days: z.number().int().min(1).max(90).default(30).describe('How many days back.'), school_id: schoolId }),
    run: (args, api) => api.get('/admin/stats/active-users', args),
  }),
  defineTool('admin:read', 'get_usage_timeseries', {
    title: ['使用量趨勢', 'Usage over time'],
    description: 'Get usage over time: new users, courses, activities, answers and attendance.',
    input: () => z.object({ period, school_id: schoolId }),
    run: (args, api) => api.get('/admin/stats/timeseries', { days: PERIODS[args.period], school_id: args.school_id }),
  }),
  defineTool('admin:read', 'get_engagement', {
    title: ['參與度', 'Engagement'],
    description: 'Get how much courses, teachers and students used UniCou in a period, as totals and rates.',
    input: () => z.object({ period, school_id: schoolId }),
    run: (args, api) => api.get('/admin/stats/engagement', { days: PERIODS[args.period], school_id: args.school_id }),
  }),
  defineTool('admin:read', 'get_retention', {
    title: ['留存率', 'Retention'],
    description: 'Get how many students or teachers of one semester came back in the following semesters.',
    input: () =>
      z.object({
        terms: z.number().int().min(1).max(8).default(6).describe('How many semesters.'),
        role: z.enum(['student', 'teacher']).default('student'),
        school_id: schoolId,
      }),
    run: (args, api) => api.get('/admin/stats/retention', args),
  }),
  defineTool('admin:read', 'get_learning_alert_stats', {
    title: ['學習警示統計', 'Learning alert statistics'],
    description:
      'Get learning alerts in total, per department and per course: how many students were alerted, by which rule, and how many alerts were handled. No student is named.',
    input: () => z.object({ days: z.number().int().min(1).max(400).default(180).describe('How many days back.'), school_id: schoolId }),
    async run(args, api) {
      const s = await api.get('/admin/stats/alerts', args);
      return { ...pick(s, 'days', 'since', 'totals', 'departments'), courses: rows(s.courses).map((c) => omit(c, 'owner_name')) };
    },
  }),
  defineTool('admin:read', 'list_schools', {
    title: ['學校列表', 'Schools'],
    description: 'List the schools with their number of members. Use the ids to filter the other tools.',
    input: () => z.object(paging),
    run: async (page, api) =>
      localPage((await api.get('/admin/schools')).results, page, (s) => pick(s, 'id', 'name', 'member_count', 'created_at')),
  }),
  defineTool('admin:read', 'admin_list_courses', {
    title: ['所有課程', 'All courses'],
    description: 'Search the courses of all teachers as an administrator, with owner and number of students.',
    input: () =>
      z.object({
        q: search('Part of the course title, or of the owner’s name or email address.'),
        archived: z.boolean().optional().describe('true: only archived. false: only current. Omit for both.'),
        ...paging,
      }),
    untrusted: true,
    run: async ({ q, archived, ...page }, api) => apiPage(api, '/admin/courses', page, { q, archived }, course),
  }),
  defineTool('admin:read', 'admin_get_course', {
    title: ['課程資訊（管理員）', 'Course details (administrator)'],
    description: 'Get any course as an administrator, with its owner and counts.',
    input: () => z.object({ course_id: uuid('Course id, from admin_list_courses.') }),
    untrusted: true,
    run: async ({ course_id }, api) => course(await api.get(`/admin/courses/${course_id}`)),
  }),
  defineTool('admin:people', 'search_users', {
    title: ['搜尋使用者', 'Search users'],
    description: 'Search users by name, with role, school and account state. Email addresses are shown only in the UniCou console.',
    input: () =>
      z.object({
        q: search('Part of the person’s or the school’s name. Email addresses cannot be searched here.'),
        role: z.enum(['student', 'ta', 'teacher', 'admin']).optional(),
        school_id: schoolId,
        ...paging,
      }),
    untrusted: true,
    run: async ({ q, role, school_id, ...page }, api) =>
      apiPage(api, '/admin/users', page, { q, role, school_id }, (u) => ({
        ...pick(u, 'id', 'display_name', 'role', 'admin_scope', 'is_active', 'is_banned', 'activated', 'created_at'),
        school: school(u.school),
      })),
  }),
  defineTool('admin:people', 'list_teacher_applications', {
    title: ['教師申請', 'Teacher applications'],
    description:
      'List applications for the teacher role. overdue=true has waited too long. Decide them with approve_teacher_application or reject_teacher_application.',
    input: () =>
      z.object({
        status: z.enum(['pending', 'approved', 'rejected', 'withdrawn', 'all']).default('pending'),
        q: search('Part of the applicant’s name or email address.'),
        school_id: schoolId,
        ...paging,
      }),
    untrusted: true,
    run: async ({ status, q, school_id, ...page }, api) =>
      apiPage(api, '/admin/teacher-applications', page, { status, q, school_id }, (a) => ({
        ...pick(a, 'id', 'status', 'reject_reason', 'closed_via', 'created_at', 'reviewed_at', 'school_email', 'overdue'),
        school: typeof a.school === 'string' ? a.school : school(a.school),
        user: pick(row(a.user), 'id', 'display_name', 'email', 'role'),
      })),
  }),
  defineTool('admin:audit', 'list_audit_log', {
    title: ['稽核紀錄', 'Audit log'],
    description: 'List the audit log, newest first: who did what to which user, course or setting. Platform administrators only.',
    input: () =>
      z.object({
        actor_id: uuid('Only actions of this user, from search_users.').optional(),
        course_id: uuid('Only actions in this course, from admin_list_courses.').optional(),
        ...paging,
      }),
    untrusted: true,
    run: async ({ actor_id, course_id, ...page }, api) =>
      apiPage(api, '/admin/audit', page, { actor: actor_id, course: course_id }, (e) =>
        pick(e, 'id', 'actor_id', 'course_id', 'action', 'target_type', 'target_id', 'details', 'created_at'),
      ),
  }),
];
