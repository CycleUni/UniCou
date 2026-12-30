import * as z from 'zod';
import { ToolError, type ToolApi } from './api';
import { defineTool, empty, paging, uuid, type Tool } from './define';
import { together } from './many';
import { firstFew, oneLine, short, SHOWN, tryRead } from './names';
import { pick, row, rows, type Row } from './shape';

const time = z
  .string()
  .regex(/^([01]\d|2[0-3]):[0-5]\d$/)
  .describe('HH:MM, Taiwan time.');
const toggle = z.boolean().optional();

/** GET /me without what says how the person signs in. */
const settings = (me: Row): Row => ({
  ...pick(me, 'display_name', 'username', 'role', 'locale', 'default_student_no', 'timetable_visibility', 'friend_requests_open'),
  school: me.school ? pick(me.school, 'id', 'name') : null,
  notifications: me.notify_prefs,
});
const periodsOf = (answer: Row): Row => ({
  periods: rows(answer.periods).map((p) => pick(p, 'label', 'start_time', 'end_time')),
  source: answer.source,
});

async function schoolName(api: ToolApi, id: string): Promise<unknown> {
  const school = rows((await api.get('/schools')).results).find((s) => s.id === id);
  if (school === undefined) throw new ToolError('There is no such school. Check the id with list_school_choices.', 404);
  return school.name;
}

export const settingsTools: Tool[] = [
  defineTool('me:settings', 'get_my_settings', {
    title: ['我的設定', 'My settings'],
    description:
      "Get the user's settings: name, language, who sees their timetable, notification switches and their table of class periods. Sign-in methods are not shown.",
    input: () => empty,
    async run(_args, api) {
      const [me, { push_enabled }] = await together(api.get('/me'), api.get('/notifications/preferences'));
      return { ...settings(me), push_enabled, class_periods: periodsOf(row(me.periods)) };
    },
  }),
  defineTool('me:settings', 'update_preferences', {
    title: ['修改偏好設定', 'Change preferences'],
    description:
      'Change the language, the default student number and which notifications arrive. Only the given fields change. The name, username and sign-in are changed only in UniCou.',
    input: () =>
      z.object({
        locale: z.enum(['zh-TW', 'en']).optional().describe('Language.'),
        default_student_no: z.string().trim().min(1).max(20).nullable().optional(),
        notifications: z
          .object({
            announcement: toggle,
            activity_open: toggle,
            exam_makeup: toggle,
            teacher_application: toggle,
            study_reminder: toggle,
            score_change: toggle,
          })
          .optional(),
        push_enabled: z.boolean().optional().describe('All push notifications on or off.'),
      }),
    effect: 'change',
    async run({ locale, default_student_no, notifications, push_enabled }, api) {
      const patch = {
        ...(locale === undefined ? {} : { locale }),
        ...(default_student_no === undefined ? {} : { default_student_no }),
        ...(notifications === undefined ? {} : { notify_prefs: notifications }),
      };
      if (Object.keys(patch).length === 0 && push_enabled === undefined) throw new ToolError('Give at least one setting to change.', 400);
      const [me, push] = await Promise.all([
        Object.keys(patch).length === 0 ? Promise.resolve(undefined) : api.patch('/me', patch),
        push_enabled === undefined ? Promise.resolve({}) : api.put('/notifications/preferences', { push_enabled }),
      ]);
      const changed = me === undefined ? {} : settings(me);
      return { ...changed, ...pick(push, 'push_enabled') };
    },
  }),
  defineTool('me:settings', 'list_school_choices', {
    title: ['可選擇的學校', 'Schools to choose from'],
    description: 'List the schools the user can set as theirs.',
    input: () => z.object({ search: z.string().trim().max(100).optional().describe('Only names containing this.') }),
    async run({ search }, api) {
      const found = rows((await api.get('/schools')).results).filter((s) => !search || String(s.name).includes(search));
      return { schools: found.slice(0, 100).map((s) => pick(s, 'id', 'name')), total: found.length };
    },
  }),
  defineTool('me:settings', 'update_profile', {
    title: ['修改公開程度與學校', 'Change visibility and school'],
    description:
      "Change who sees the user's timetable, whether others may send friend requests by username, and their school. Others notice this, so it asks the user to confirm first.",
    input: () =>
      z.object({
        timetable_visibility: z.enum(['private', 'friends', 'public']).optional(),
        friend_requests_open: z.boolean().optional(),
        school_id: uuid('School id, from list_school_choices.').nullable().optional().describe('null for no school.'),
      }),
    effect: 'publish',
    async confirm(args, api) {
      const [me, school] = await together(
        api.get('/me'),
        typeof args.school_id === 'string' ? schoolName(api, args.school_id) : Promise.resolve(null),
      );
      const now = settings(me);
      const change = (name: keyof typeof args, next: unknown) =>
        args[name] === undefined ? {} : { [name]: { now: now[name] ?? null, new: next } };
      return {
        action: 'Change the profile.',
        ...change('timetable_visibility', args.timetable_visibility),
        ...change('friend_requests_open', args.friend_requests_open),
        ...(args.school_id === undefined ? {} : { school: { now: row(me.school).name ?? null, new: school } }),
      };
    },
    async run(args, api) {
      const patch = pick(args, 'timetable_visibility', 'friend_requests_open', 'school_id');
      if (Object.keys(patch).length === 0) throw new ToolError('Give at least one setting to change.', 400);
      return settings(await api.patch('/me', patch));
    },
  }),
  defineTool('me:settings', 'set_class_periods', {
    title: ['設定節次表', 'Set the class periods'],
    description:
      "Replace the user's own table of class periods (label and times), used for their timetable. All periods at once, in order, not overlapping.",
    input: () =>
      z.object({
        periods: z
          .array(z.object({ label: z.string().trim().min(1).max(8), start_time: time, end_time: time }))
          .min(1)
          .max(20),
      }),
    effect: 'change',
    run: async ({ periods }, api) => periodsOf(await api.put('/me/periods', { periods })),
  }),
  defineTool('me:settings', 'reset_class_periods', {
    title: ['回復學校節次表', 'Use the school periods'],
    description: "Drop the user's own table of class periods and use their school's again.",
    input: () => empty,
    effect: 'change',
    run: async (_args, api) => periodsOf(await api.delete('/me/periods')),
  }),
  defineTool('me:settings', 'list_notifications', {
    title: ['我的通知', 'My notifications'],
    description: "List the user's notifications, newest first.",
    input: () => z.object({ read: z.enum(['all', 'unread', 'read']).default('all'), ...paging }),
    untrusted: true,
    async run({ read, cursor, limit }, api) {
      const body = await api.get('/notifications', { read, cursor, limit });
      const results = rows(body.items).map((n) => pick(n, 'id', 'kind', 'course_name', 'title', 'body', 'created_at', 'read_at'));
      return { results, next_cursor: body.next_cursor ?? null };
    },
  }),
  defineTool('me:settings', 'mark_notification_read', {
    title: ['標示通知為已讀', 'Mark a notification read'],
    description: 'Mark one notification as read.',
    input: () => z.object({ notification_id: uuid('Notification id, from list_notifications.') }),
    effect: 'change',
    async run({ notification_id }, api) {
      await api.post(`/notifications/${notification_id}/read`);
      return { read: notification_id };
    },
  }),
  defineTool('me:settings', 'mark_all_notifications_read', {
    title: ['通知全部標示已讀', 'Mark all notifications read'],
    description: 'Mark every notification as read. It asks the user to confirm first, as it cannot be undone.',
    input: () => empty,
    effect: 'change',
    untrusted: true,
    async confirm(_args, api) {
      const action = 'Mark every notification as read. This cannot be undone.';
      const body = await tryRead(() => api.get('/notifications', { read: 'unread', limit: 50 }));
      if (body === undefined) return { action, unread: 'could not be read' };
      const items = rows(body.items);
      const name = (n: Row) => short([n.course_name, n.title].map(oneLine).filter(Boolean).join(': '));
      // With another page to come, how many are left is not known.
      const newest = body.next_cursor ? [...items.slice(0, SHOWN).map(name), 'and more'] : firstFew(items, name);
      return { action, unread: body.next_cursor ? 'more than 50' : items.length, ...(items.length ? { newest } : {}) };
    },
    async run(_args, api) {
      await api.post('/notifications/read-all');
      return { done: true };
    },
  }),
  defineTool('me:settings', 'get_teacher_application', {
    title: ['教師申請狀態', 'My teacher application'],
    description: "Get the state of the user's application to become a teacher. Applying and withdrawing are done in UniCou.",
    input: () => empty,
    async run(_args, api) {
      const { status, application } = await api.get('/me/teacher-application');
      return { status, ...pick(application, 'school', 'reject_reason', 'created_at', 'reviewed_at') };
    },
  }),
];
