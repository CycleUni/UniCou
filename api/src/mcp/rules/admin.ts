/** The admin console (docs/11-mcp-server.md §4). */
import { type Change, only, reads, type McpCall, type McpWrite, type Row } from './types';

// ── admin:manage ──
/** Changes to the platform have no course: only the administrator who made them is told in the app. */
const platform = { course: () => null } satisfies Partial<McpWrite>;
const text = (v: unknown): string => (typeof v === 'string' ? v : '');
const obj = (v: unknown): Row => (typeof v === 'object' && v !== null ? (v as Row) : {});

/** Everything PATCH /admin/users may be sent from here: never a role or an administrator scope. */
const USER_FIELDS = ['expected_updated_at', 'is_banned', 'is_active', 'school_id'];
const userBody = (body: Row): Row | null => (Object.keys(body).every((k) => USER_FIELDS.includes(k)) ? body : null);

/** Only what was changed goes back: a school admin's request must not name a school at all. */
function userUndo({ ids, before, sent, answer }: Change) {
  if (before === null) return null;
  const body: Row = { expected_updated_at: answer.updated_at };
  for (const key of ['is_banned', 'is_active']) if (sent[key] !== undefined) body[key] = before[key];
  if (sent.school_id !== undefined) body.school_id = obj(before.school).id ?? null;
  return { method: 'PATCH' as const, path: `/admin/users/${ids[0]}`, body };
}

const application = {
  ...platform,
  target: 'admin_teacher',
  action: 'edit',
  fields: ['status', 'reject_reason'],
  read: { path: '/admin/teacher-applications/{1}' },
  title: (_fields, c) => text(obj(c.answer.user).display_name),
  // The applicant has been told: there is no taking it back.
} satisfies McpWrite;

const school = {
  ...platform,
  target: 'admin_school',
  read: { path: '/admin/schools', list: 'results', id: '{1}' },
  title: (fields) => text(fields.name),
} satisfies Partial<McpWrite>;

/** A period table goes back to what it was: its own table again, or none (then it inherits). */
const periods = (path: string): McpWrite => ({
  ...platform,
  target: 'admin_periods',
  // DELETE too: the table is still there afterwards, the inherited one.
  action: 'edit',
  fields: ['own', 'periods'],
  read: { path },
  title: () => '',
  undo: ({ ids, before }) => {
    if (before === null) return null;
    const at = path.replace('{1}', ids[0] ?? '');
    return before.own === true ? { method: 'PUT', path: at, body: only(before, ['periods']) } : { method: 'DELETE', path: at };
  },
});

const report = { ...platform, target: 'admin_report', action: 'edit', read: { path: '/admin/reports/{1}' } } satisfies Partial<McpWrite>;
const notice = {
  ...platform,
  target: 'admin_notice',
  fields: ['notice'],
  read: { path: '/admin/site-notice' },
} satisfies Partial<McpWrite>;
const noticeText = (fields: Row) => text(obj(fields.notice).message_zh);

const call = (method: McpCall['method'], path: string, write: McpWrite, body?: McpCall['body']): McpCall => ({
  scopes: ['admin:manage'],
  method,
  path,
  write,
  ...(body === undefined ? {} : { body }),
});

function adminChanges(): McpCall[] {
  return [
    // What the tools show before they change something.
    ...reads(
      'admin:manage',
      '/admin/users/{id}',
      '/admin/teacher-applications/{id}',
      '/admin/reports',
      '/admin/reports/{id}',
      '/admin/courses/{id}',
      '/admin/schools',
      '/admin/site-notice',
      '/admin/schools/{id}/periods',
      '/admin/settings/periods',
    ),

    call('POST', '/admin/teacher-applications/{id}/approve', application),
    call('POST', '/admin/teacher-applications/{id}/reject', application),

    // Neither can be taken back: reports on the same content close together, and a new share link would be another one.
    call('POST', '/admin/reports/{id}/resolve', { ...report, fields: ['status', 'reason'], title: (f) => text(f.reason) }),
    call('DELETE', '/admin/reports/{id}/share', { ...report, fields: ['target'], title: (f) => text(obj(f.target).title) }),

    call(
      'PATCH',
      '/admin/users/{id}',
      {
        ...platform,
        target: 'admin_user',
        action: 'edit',
        // Never updated_at (it changes by itself) and no e-mail address.
        fields: ['is_banned', 'is_active', 'school'],
        read: { path: '/admin/users/{1}' },
        title: (_fields, c) => text(c.answer.display_name),
        undo: userUndo,
      },
      userBody,
    ),

    // Not `owner`: it holds an e-mail address.
    call('PATCH', '/admin/courses/{id}', {
      ...platform,
      target: 'admin_course',
      action: 'edit',
      fields: ['title', 'archived'],
      read: { path: '/admin/courses/{1}' },
      undo: ({ ids, before }) =>
        before === null ? null : { method: 'PATCH', path: `/admin/courses/${ids[0]}`, body: only(before, ['archived']) },
    }),
    // Nothing to read back that is not an address, and the former teacher's account is gone: no undo.
    call('POST', '/admin/courses/{id}/teacher', {
      ...platform,
      target: 'admin_course',
      action: 'edit',
      fields: [],
      title: (_fields, c) => `${text(c.answer.title)} → ${text(obj(c.answer.owner).display_name)}`,
    }),

    call('POST', '/admin/schools', {
      ...school,
      action: 'create',
      fields: ['name'],
      read: { ...school.read, id: '{new}' },
      // Refused by the route once somebody belongs to it.
      undo: ({ answer }) => ({ method: 'DELETE', path: `/admin/schools/${String(answer.id)}` }),
    }),
    call('PATCH', '/admin/schools/{id}', {
      ...school,
      action: 'edit',
      fields: ['name', 'term_region'],
      undo: ({ ids, before, sent }) =>
        before === null ? null : { method: 'PATCH', path: `/admin/schools/${ids[0]}`, body: only(before, Object.keys(sent)) },
    }),
    // Its tables and settings go with it: no undo.
    call('DELETE', '/admin/schools/{id}', { ...school, action: 'delete', fields: ['name'] }),

    call('PUT', '/admin/schools/{id}/periods', periods('/admin/schools/{1}/periods')),
    call('DELETE', '/admin/schools/{id}/periods', periods('/admin/schools/{1}/periods')),
    call('PUT', '/admin/settings/periods', periods('/admin/settings/periods')),
    call('DELETE', '/admin/settings/periods', periods('/admin/settings/periods')),

    call('PUT', '/admin/site-notice', {
      ...notice,
      action: 'edit',
      title: noticeText,
      // Publishing the former text again would notify everyone once more: only a first notice can be withdrawn.
      undo: ({ before }) => (before !== null && before.notice === null ? { method: 'DELETE', path: '/admin/site-notice' } : null),
    }),
    call('DELETE', '/admin/site-notice', { ...notice, action: 'delete', title: noticeText }),
  ];
}

export const ADMIN_CALLS: readonly McpCall[] = [
  ...reads(
    'admin:read',
    '/admin/overview',
    '/admin/stats/active-users',
    '/admin/stats/timeseries',
    '/admin/stats/engagement',
    '/admin/stats/retention',
    '/admin/stats/alerts',
    '/admin/schools',
    '/admin/courses',
    '/admin/courses/{id}',
  ),
  ...reads('admin:people', '/admin/users', '/admin/teacher-applications'),
  ...reads('admin:audit', '/admin/audit'),
  ...adminChanges(),
];
