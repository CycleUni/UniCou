import * as z from 'zod';
import { apiPage, ToolError, type ToolApi } from './api';
import { defineTool, empty, moment, paging, toMs, uuid, type Tool } from './define';
import { together } from './many';
import { pick, row, rows, type Row } from './shape';

const ADMIN = 'admin:manage';

const userId = uuid('User id, from search_users.');
const applicationId = uuid('Application id, from list_teacher_applications.');
const reportId = uuid('Report id, from list_reports.');
const courseId = uuid('Course id, from admin_list_courses.');
const schoolId = uuid('School id, from list_schools.');

const schoolName = z.string().trim().min(1).max(100);
const periods = z
  .array(
    z.object({
      label: z.string().trim().min(1).max(20),
      start_time: z.string().describe('HH:MM, Taiwan time.'),
      end_time: z.string().describe('HH:MM.'),
    }),
  )
  .min(1)
  .max(30)
  .describe('The whole table, in order. Periods must not overlap.');

const named = (value: unknown): unknown => (value ? row(value).name : null);

// ── what the previews read ──

const userOf = (api: ToolApi, id: string) => api.get(`/admin/users/${id}`);
const applicationOf = (api: ToolApi, id: string) => api.get(`/admin/teacher-applications/${id}`);
const courseOf = (api: ToolApi, id: string) => api.get(`/admin/courses/${id}`);
const reportOf = (api: ToolApi, id: string) => api.get(`/admin/reports/${id}`);
const noticeOf = async (api: ToolApi): Promise<Row | null> => {
  const { notice } = await api.get('/admin/site-notice');
  return notice ? pick(notice, 'level', 'message_zh', 'message_en', 'published_at', 'ends_at') : null;
};

async function schoolOf(api: ToolApi, id: string): Promise<Row> {
  const found = rows((await api.get('/admin/schools')).results).find((s) => s.id === id);
  if (found === undefined) throw new ToolError('There is no such school, or this account cannot see it. Check list_schools.', 404);
  return found;
}

// ── users ──

interface UserChange {
  user_id: string;
  suspended?: boolean | undefined;
  active?: boolean | undefined;
  school_id?: string | null | undefined;
}

async function userChange({ user_id, suspended, active, school_id }: UserChange, api: ToolApi) {
  const user = await userOf(api, user_id);
  if (user.role === 'admin')
    throw new ToolError('This is an administrator. Their account can only be changed in UniCou, never from an AI app.', 403);
  const body: Row = {
    ...(suspended === undefined ? {} : { is_banned: suspended }),
    ...(active === undefined ? {} : { is_active: active }),
    ...(school_id === undefined ? {} : { school_id }),
  };
  if (Object.keys(body).length === 0) throw new ToolError('Give at least one of suspended, active or school_id.', 400);
  return { user, body };
}

async function aboutUser(args: UserChange, api: ToolApi): Promise<Row> {
  const [{ user, body }, school] = await Promise.all([
    userChange(args, api),
    typeof args.school_id === 'string' ? schoolOf(api, args.school_id) : Promise.resolve(undefined),
  ]);
  const changes: Row[] = [];
  if (body.is_banned !== undefined) changes.push({ field: 'suspended', now: user.is_banned, then: body.is_banned });
  if (body.is_active !== undefined) changes.push({ field: 'active', now: user.is_active, then: body.is_active });
  if (body.school_id !== undefined) {
    const next = typeof body.school_id === 'string' ? (school?.name ?? null) : null;
    changes.push({ field: 'school', now: named(user.school), then: next });
  }
  const signsOut = body.is_banned === true || body.is_active === false;
  return {
    person: pick(user, 'id', 'display_name'),
    changes,
    ...(signsOut
      ? {
          note: 'They are signed out on every device at once, get no more push notifications there, and a pending teacher application is withdrawn. Undoing the change does not bring those back.',
        }
      : {}),
  };
}

// ── class periods ──

const table = (p: Row): Row => ({
  own: p.own,
  periods: rows(p.periods).map((x) => pick(x, 'label', 'start_time', 'end_time')),
});

const PERIODS_REACH =
  'Courses without a table of their own take their class times from this one, so their times change for everyone in them.';

async function aboutSchoolPeriods(api: ToolApi, school_id: string): Promise<Row> {
  const [school, now] = await together(schoolOf(api, school_id), api.get(`/admin/schools/${school_id}/periods`));
  return { school: school.name, now: table(now) };
}

export const manageTools: Tool[] = [
  // ── teacher applications ──
  defineTool(ADMIN, 'approve_teacher_application', {
    title: ['核准教師申請', 'Approve a teacher application'],
    description:
      'Approve one pending application for the teacher role. The applicant can create courses at once and is notified. It cannot be taken back.',
    input: () => z.object({ application_id: applicationId }),
    effect: 'publish',
    untrusted: true,
    confirm: async ({ application_id }, api) => ({
      action: 'approve: the applicant becomes a teacher and is notified; this cannot be undone',
      ...(await pendingApplication(api, application_id)),
    }),
    async run({ application_id }, api) {
      const done = await api.post(`/admin/teacher-applications/${application_id}/approve`);
      return { ...pick(done, 'id', 'status', 'promoted'), applicant: row(done.user).display_name };
    },
  }),
  defineTool(ADMIN, 'reject_teacher_application', {
    title: ['退回教師申請', 'Reject a teacher application'],
    description:
      'Reject one pending application for the teacher role with a reason. The applicant sees the reason and is notified. It cannot be taken back.',
    input: () => z.object({ application_id: applicationId, reason: z.string().trim().min(1).max(500).describe('The applicant reads it.') }),
    effect: 'publish',
    untrusted: true,
    confirm: async ({ application_id, reason }, api) => ({
      action: 'reject: the applicant is notified and sees the reason; this cannot be undone',
      reason,
      ...(await pendingApplication(api, application_id)),
    }),
    async run({ application_id, reason }, api) {
      const done = await api.post(`/admin/teacher-applications/${application_id}/reject`, { reason });
      return { ...pick(done, 'id', 'status', 'reject_reason'), applicant: row(done.user).display_name };
    },
  }),

  // ── reports ──
  defineTool(ADMIN, 'list_reports', {
    title: ['檢舉列表', 'Reports'],
    description: 'List reports of content and people, newest first: open ones unless status says otherwise. Platform administrators only.',
    input: () =>
      z.object({
        status: z.enum(['open', 'resolved']).default('open'),
        kind: z.enum(['reply', 'question', 'user', 'question_set']).optional(),
        ...paging,
      }),
    untrusted: true,
    run: async ({ status, kind, ...page }, api) =>
      apiPage(api, '/admin/reports', page, { status, kind }, (r) =>
        pick(r, 'id', 'kind', 'reason', 'note', 'status', 'created_at', 'course', 'target', 'resolved_at', 'resolved_by'),
      ),
  }),
  defineTool(ADMIN, 'get_report', {
    title: ['檢舉內容', 'Report'],
    description:
      'Get one report with everything reported, who reported it and whose content it is. Each read is written in the audit log. Platform administrators only.',
    input: () => z.object({ report_id: reportId }),
    untrusted: true,
    run: async ({ report_id }, api) =>
      pick(
        await reportOf(api, report_id),
        ...['id', 'kind', 'reason', 'note', 'status', 'created_at', 'course', 'target', 'reporter', 'person'],
        ...['topic_title', 'snapshot', 'items', 'resolved_at', 'resolved_by'],
      ),
  }),
  defineTool(ADMIN, 'resolve_report', {
    title: ['結案檢舉', 'Resolve a report'],
    description:
      'Mark a report as handled. Every open report about the same content is closed with it, and it cannot be reopened. Nothing is removed and nobody is notified.',
    input: () => z.object({ report_id: reportId }),
    effect: 'change',
    untrusted: true,
    async confirm({ report_id }, api) {
      const r = await reportOf(api, report_id);
      return {
        action: 'close this and every other open report about the same content; it cannot be reopened',
        report: pick(r, 'kind', 'reason', 'note', 'status', 'target', 'course'),
      };
    },
    async run({ report_id }, api) {
      await api.post(`/admin/reports/${report_id}/resolve`);
      return { resolved: report_id };
    },
  }),
  defineTool(ADMIN, 'disable_reported_share', {
    title: ['關閉被檢舉的分享', 'Turn off a reported share link'],
    description:
      'Turn off the share link of a reported question set. The owner can share it again with a new link; the old link cannot be restored.',
    input: () => z.object({ report_id: reportId }),
    effect: 'change',
    untrusted: true,
    async confirm({ report_id }, api) {
      const r = await reportOf(api, report_id);
      const target = row(r.target);
      if (target.shared === false) throw new ToolError('The link of this question set is already off, or there is none.', 409);
      return {
        action: 'turn off the share link: it stops working for everyone and cannot be restored; saved copies stay',
        question_set: pick(target, 'title', 'item_count', 'owner'),
        reason: r.reason,
      };
    },
    async run({ report_id }, api) {
      await api.delete(`/admin/reports/${report_id}/share`);
      return { share_turned_off: report_id };
    },
  }),

  // ── users ──
  defineTool(ADMIN, 'update_user', {
    title: ['停權、停用或修改使用者', 'Suspend or change a user'],
    description:
      'Suspend or reinstate an account, deactivate or reactivate it or, for platform administrators, set its school. Roles are not changed here. Never administrators or your own account. Give only what changes.',
    input: () =>
      z.object({
        user_id: userId,
        suspended: z.boolean().optional().describe('true: suspend (停權). false: reinstate.'),
        active: z.boolean().optional().describe('false: deactivate (停用). true: reactivate.'),
        school_id: schoolId.nullable().optional().describe('New school, or null for none. Platform administrators only.'),
      }),
    effect: 'change',
    untrusted: true,
    confirm: aboutUser,
    async run(args, api) {
      const { user, body } = await userChange(args, api);
      const done = await api.patch(`/admin/users/${args.user_id}`, { ...body, expected_updated_at: user.updated_at });
      return { ...pick(done, 'id', 'display_name', 'is_active', 'is_banned'), school: named(done.school) };
    },
  }),

  // ── courses ──
  defineTool(ADMIN, 'admin_set_course_archived', {
    title: ['封存或取消封存課程', 'Archive or reopen a course'],
    description: 'Archive any course as an administrator, or take it out of the archive.',
    input: () => z.object({ course_id: courseId, archived: z.boolean() }),
    effect: 'change',
    untrusted: true,
    async confirm({ course_id, archived }, api) {
      const c = await courseOf(api, course_id);
      return {
        course: c.title,
        teacher: row(c.owner).display_name,
        students: c.student_count,
        archived_now: c.archived,
        archived_then: archived,
      };
    },
    async run({ course_id, archived }, api) {
      return pick(await api.patch(`/admin/courses/${course_id}`, { archived }), 'id', 'title', 'archived');
    },
  }),
  defineTool(ADMIN, 'admin_assign_course_teacher', {
    title: ['指派課程教師', 'Assign a course teacher'],
    description:
      'Give a course whose teacher deleted their account a new primary teacher, named by the email address of an existing teacher account. It cannot be taken back. Platform administrators only.',
    input: () =>
      z.object({
        course_id: courseId,
        email: z.string().trim().max(254).describe('Email address of the new teacher, as the user gave it.'),
      }),
    effect: 'publish',
    untrusted: true,
    async confirm({ course_id, email }, api) {
      const c = await courseOf(api, course_id);
      const owner = row(c.owner);
      if (owner.deleted === false)
        throw new ToolError('This course still has its teacher. Only an orphaned course can get a new one.', 409);
      return {
        action: 'make this account the primary teacher of the course; this cannot be undone',
        course: c.title,
        students: c.student_count,
        teacher_now: `${String(owner.display_name)} (account deleted)`,
        teacher_then: email,
      };
    },
    async run({ course_id, email }, api) {
      const done = await api.post(`/admin/courses/${course_id}/teacher`, { email });
      return { ...pick(done, 'id', 'title', 'archived'), teacher: row(done.owner).display_name };
    },
  }),

  // ── schools ──
  defineTool(ADMIN, 'create_school', {
    title: ['新增學校', 'Add a school'],
    description: 'Add a school. Everyone can pick it at once. Platform administrators only.',
    input: () => z.object({ name: schoolName }),
    effect: 'publish',
    confirm: ({ name }) => Promise.resolve({ action: 'add a school that everyone can pick', name }),
    run: async ({ name }, api) => pick(await api.post('/admin/schools', { name }), 'id', 'name'),
  }),
  defineTool(ADMIN, 'update_school', {
    title: ['修改學校', 'Change a school'],
    description: 'Rename a school or set the term calendar of its new courses. Platform administrators only. Give only what changes.',
    input: () =>
      z.object({
        school_id: schoolId,
        name: schoolName.optional(),
        term_region: z.string().max(10).nullable().optional().describe('Calendar region such as tw; null for the platform default.'),
      }),
    effect: 'change',
    async confirm({ school_id, name, term_region }, api) {
      if (name === undefined && term_region === undefined) throw new ToolError('Give a name or a term_region.', 400);
      const s = await schoolOf(api, school_id);
      return {
        school: s.name,
        ...(name === undefined ? {} : { name_then: name }),
        ...(term_region === undefined ? {} : { term_region_now: s.term_region ?? null, term_region_then: term_region }),
      };
    },
    async run({ school_id, name, term_region }, api) {
      const body = { ...(name === undefined ? {} : { name }), ...(term_region === undefined ? {} : { term_region }) };
      return pick(await api.patch(`/admin/schools/${school_id}`, body), 'id', 'name', 'term_region');
    },
  }),
  defineTool(ADMIN, 'delete_school', {
    title: ['刪除學校', 'Delete a school'],
    description:
      'Delete a school that nobody belongs to, for good. Refused while it has members, or sign-in or roster settings (delete those in UniCou). Platform administrators only.',
    input: () => z.object({ school_id: schoolId }),
    effect: 'change',
    async confirm({ school_id }, api) {
      const s = await schoolOf(api, school_id);
      if (Number(s.member_count) > 0) throw new ToolError(`${String(s.member_count)} accounts belong to this school.`, 409);
      return {
        action: 'delete the school for good; this cannot be undone',
        school: s.name,
        goes_with_it: [
          'its class-period table',
          'the history of its roster syncs',
          'its courses are no longer linked to a school',
          'teacher applications naming it move to the platform administrators',
        ],
      };
    },
    async run({ school_id }, api) {
      await api.delete(`/admin/schools/${school_id}`);
      return { deleted: school_id };
    },
  }),

  // ── site notice ──
  defineTool(ADMIN, 'get_site_notice', {
    title: ['全站公告', 'Site notice'],
    description: 'Get the site notice as stored, or null. Platform administrators only.',
    input: () => empty,
    run: async (_args, api) => ({ notice: await noticeOf(api) }),
  }),
  defineTool(ADMIN, 'set_site_notice', {
    title: ['發布全站公告', 'Publish a site notice'],
    description:
      'Publish the site notice, replacing the current one: a banner for everyone and a message in every account’s inbox, at once. The messages cannot be recalled. Platform administrators only.',
    input: () =>
      z.object({
        level: z.enum(['info', 'warning']).default('info'),
        message_zh: z.string().trim().min(1).max(300).describe('Traditional Chinese.'),
        message_en: z.string().trim().max(300).optional(),
        ends_at: moment('When the banner stops by itself.').optional(),
      }),
    effect: 'publish',
    confirm: async (args, api) => ({
      reaches: 'everyone: a banner on the site, and a message in the inbox of every active account that cannot be recalled',
      notice_now: await noticeOf(api),
      notice_then: args,
    }),
    async run({ level, message_zh, message_en, ends_at }, api) {
      const { notice } = await api.put('/admin/site-notice', {
        level,
        message_zh,
        ...(message_en === undefined ? {} : { message_en }),
        ...(ends_at === undefined ? {} : { ends_at: toMs(ends_at) }),
      });
      return { notice: pick(notice, 'level', 'message_zh', 'message_en', 'published_at', 'ends_at') };
    },
  }),
  defineTool(ADMIN, 'remove_site_notice', {
    title: ['撤下全站公告', 'Remove the site notice'],
    description: 'Take the site notice down. Messages already in inboxes stay. Platform administrators only.',
    input: () => empty,
    effect: 'change',
    async confirm(_args, api) {
      const notice = await noticeOf(api);
      if (notice === null) throw new ToolError('There is no site notice.', 409);
      return { action: 'take the banner down for everyone', notice };
    },
    async run(_args, api) {
      await api.delete('/admin/site-notice');
      return { removed: true };
    },
  }),

  // ── class periods ──
  defineTool(ADMIN, 'get_school_periods', {
    title: ['學校節次表', 'Class periods of a school'],
    description: 'Get the class-period table of a school. own=false: the school has none and uses the platform default.',
    input: () => z.object({ school_id: schoolId }),
    run: async ({ school_id }, api) => table(await api.get(`/admin/schools/${school_id}/periods`)),
  }),
  defineTool(ADMIN, 'set_school_periods', {
    title: ['設定學校節次表', 'Set the class periods of a school'],
    description: 'Replace the class-period table of a school. Refused when a class of one of its courses would no longer fit.',
    input: () => z.object({ school_id: schoolId, periods }),
    effect: 'publish',
    confirm: async ({ school_id, periods: next }, api) => ({
      reaches: PERIODS_REACH,
      ...(await aboutSchoolPeriods(api, school_id)),
      periods_then: next,
    }),
    run: async ({ school_id, periods: next }, api) => table(await api.put(`/admin/schools/${school_id}/periods`, { periods: next })),
  }),
  defineTool(ADMIN, 'reset_school_periods', {
    title: ['學校節次表改回預設', 'Reset the class periods of a school'],
    description: "Remove a school's own class-period table so that it uses the platform default again.",
    input: () => z.object({ school_id: schoolId }),
    effect: 'publish',
    confirm: async ({ school_id }, api) => ({
      reaches: PERIODS_REACH,
      action: 'remove the own table of the school and use the platform default',
      ...(await aboutSchoolPeriods(api, school_id)),
    }),
    run: async ({ school_id }, api) => table(await api.delete(`/admin/schools/${school_id}/periods`)),
  }),
  defineTool(ADMIN, 'get_default_periods', {
    title: ['預設節次表', 'Default class periods'],
    description: 'Get the platform default class-period table. own=false: the built-in table. Super administrators only.',
    input: () => empty,
    run: async (_args, api) => table(await api.get('/admin/settings/periods')),
  }),
  defineTool(ADMIN, 'set_default_periods', {
    title: ['設定預設節次表', 'Set the default class periods'],
    description: 'Replace the platform default class-period table, used by every school without its own. Super administrators only.',
    input: () => z.object({ periods }),
    effect: 'publish',
    confirm: async ({ periods: next }, api) => ({
      reaches: `Every school without a table of its own. ${PERIODS_REACH}`,
      now: table(await api.get('/admin/settings/periods')),
      periods_then: next,
    }),
    run: async ({ periods: next }, api) => table(await api.put('/admin/settings/periods', { periods: next })),
  }),
  defineTool(ADMIN, 'reset_default_periods', {
    title: ['預設節次表改回內建', 'Reset the default class periods'],
    description: 'Remove the platform default class-period table so that the built-in one applies. Super administrators only.',
    input: () => empty,
    effect: 'publish',
    confirm: async (_args, api) => ({
      reaches: `Every school without a table of its own. ${PERIODS_REACH}`,
      action: 'use the built-in table',
      now: table(await api.get('/admin/settings/periods')),
    }),
    run: async (_args, api) => table(await api.delete('/admin/settings/periods')),
  }),
];

/** The applicant's address is for connections that may read it in the list (admin:people). */
async function pendingApplication(api: ToolApi, id: string): Promise<Row> {
  const a = await applicationOf(api, id);
  if (typeof a.status === 'string' && a.status !== 'pending') throw new ToolError(`This application is already ${a.status}.`, 409);
  const shown = api.scopes.includes('admin:people') ? ['display_name', 'email', 'role'] : ['display_name', 'role'];
  return { applicant: pick(a.user, ...shown), school: named(a.school), applied_at: a.created_at };
}
