/** What a teacher prepares: activities, assignments, folders and the course itself (docs/11-mcp-server.md §4). Creating drafts is in teacher.ts. */
import { type Change, type ChangeCheck, type McpCall, type McpWrite, reads, type Row } from './types';

const rowsOf = (v: unknown) => (Array.isArray(v) ? (v as Row[]) : []);
const text = (v: unknown) => (typeof v === 'string' ? v : '');
/** Of what is recorded, the fields that were sent. */
const sentOf =
  (...fields: string[]) =>
  (sent: Row) =>
    fields.filter((f) => f in sent);

const activityRead: ChangeCheck = { path: '/activities/{1}', ignore: ['id', 'cards', 'shown'] };
/**
 * A question as it is read, in the form it is written: what it does not have is left out (`max_chars: null` is not accepted). Only
 * `section` is always said: left out of every question, it would keep the headings that are there now (SDD §22.96).
 */
const asInput = (item: Row): Row => ({
  ...Object.fromEntries(Object.entries(item).filter(([, v]) => v !== null)),
  section: item.section ?? null,
});
const activityFields = sentOf(
  ...['title', 'folder_id', 'status', 'answer_mode', 'anonymous', 'allow_revise', 'show_names', 'duration_sec', 'tags'],
  ...['items', 'peer', 'exam'],
);
const answerTitle = ({ answer }: Change) => text(answer.title);
const courseOfAnswer = ({ answer }: Change) => text(answer.course_id) || null;

const schedule = {
  target: 'activity',
  action: 'edit',
  fields: ['title', 'status', 'scheduled_open_at', 'scheduled_close_at'],
  read: { path: '/activities/{1}' },
  undo({ ids, before }) {
    const path = `/activities/${ids[0]}/schedule`;
    if (before?.status !== 'scheduled') return { method: 'DELETE', path };
    return { method: 'PUT', path, body: { open_at: before.scheduled_open_at, close_at: before.scheduled_close_at } };
  },
} satisfies McpWrite;

const folder = { target: 'folder', fields: ['name', 'sort'], title: (f) => text(f.name) } satisfies Partial<McpWrite>;
const folderRead: ChangeCheck = { path: '/courses/{course}/folders', list: 'results', id: '{1}' };
const assignmentRead: ChangeCheck = { path: '/courses/{course}/assignments', list: 'results', id: '{1}' };

const feedbackFirst = {
  target: 'assignment',
  action: 'edit',
  fields: ['enabled', 'until', 'allow_revision'],
  read: { path: '/assignments/{1}/feedback-first' },
  undo({ ids, before }) {
    const path = `/assignments/${ids[0]}/feedback-first`;
    if (before?.enabled !== true) return { method: 'DELETE', path };
    return { method: 'PUT', path, body: { until: before.until, allow_revision: before.allow_revision } };
  },
} satisfies McpWrite;

const courseRead: ChangeCheck = { path: '/courses/{1}', ignore: ['id'] };
const courseEdit = (fields: string[], undo: McpWrite['undo']) =>
  ({ target: 'course', action: 'edit', fields: ['title', ...fields], read: courseRead, ...(undo ? { undo } : {}) }) satisfies McpWrite;
const meetingsOf = (before: Row) =>
  rowsOf(before.meetings).map((m) => ({ weekday: m.weekday, period_from: m.period_from, period_to: m.period_to, location: m.location }));
const periodsEdit = courseEdit(['periods'], ({ ids, before }) => {
  if (before === null) return null;
  const was = before.periods as Row | null;
  const path = `/courses/${ids[0]}/periods`;
  // Without a table of its own, the course had its school's.
  return was?.source === 'course' ? { method: 'PUT', path, body: { periods: was.periods } } : { method: 'DELETE', path };
});
/** Setting the dates back would mean choosing a term that may be over by then. */
const DATES = ['region', 'semester', 'date_mode', 'start_date', 'end_date'];

const write = (method: McpCall['method'], path: string, w: McpWrite | null, body?: McpCall['body']): McpCall => ({
  ...{ scopes: ['teacher:content'], method, path, write: w },
  ...(body === undefined ? {} : { body }),
});

export const CONTENT_CALLS: readonly McpCall[] = [
  ...reads(
    'teacher:content',
    '/courses/terms',
    '/courses/{id}/question-sources',
    '/courses/{id}/slides',
    '/courses/{id}/calibration',
    '/activities/{id}/learning',
    '/activities/{id}/reasons',
    '/activities/{id}/transfer/suggestions',
    '/assignments/{id}/feedback-first',
    '/activities/{id}/deleted',
    '/assignments/{id}/deleted',
    '/folders/{id}/deleted',
  ),

  // ── activities ──
  write('PUT', '/activities/{id}', {
    target: 'activity',
    action: 'edit',
    fields: activityFields,
    read: activityRead,
    title: (_f, c) => answerTitle(c),
    undo({ ids, before }) {
      if (before === null) return null;
      const items = before.items === undefined ? {} : { items: rowsOf(before.items).map(asInput) };
      return { method: 'PUT', path: `/activities/${ids[0]}`, body: { ...before, ...items, rev: 0 } };
    },
  }),
  write('POST', '/activities/{id}/duplicate', {
    target: 'activity',
    action: 'create',
    fields: ['title', 'kind', 'status'],
    read: { path: '/activities/{new}' },
    undo: ({ answer }) => ({ method: 'DELETE', path: `/activities/${text(answer.id)}` }),
  }),
  write('DELETE', '/activities/{id}', {
    target: 'activity',
    action: 'delete',
    fields: ['title', 'kind', 'status'],
    read: { path: '/activities/{1}' },
    undo: ({ ids }) => ({ method: 'POST', path: `/activities/${ids[0]}/restore` }),
  }),
  write('POST', '/activities/{id}/restore', {
    target: 'activity',
    action: 'create',
    fields: ['title', 'kind', 'status'],
    course: courseOfAnswer,
    undo: ({ ids }) => ({ method: 'DELETE', path: `/activities/${ids[0]}` }),
  }),
  write('PUT', '/activities/{id}/schedule', schedule),
  write('DELETE', '/activities/{id}/schedule', schedule),
  write('PUT', '/activities/{id}/misconceptions', {
    target: 'activity',
    action: 'edit',
    fields: ['title', 'items'],
    read: { path: '/activities/{1}' },
    undo({ ids, before, sent }) {
      if (before === null) return null;
      const were = new Map(rowsOf(before.items).flatMap((i) => rowsOf(i.options).map((o) => [o.id, o.misconception ?? null])));
      const options = rowsOf(sent.options).map((o) => ({ option_id: o.option_id, misconception: were.get(o.option_id) ?? null }));
      return { method: 'PUT', path: `/activities/${ids[0]}/misconceptions`, body: { rev: 0, options } };
    },
  }),
  write('PUT', '/activities/{id}/learning', {
    target: 'activity',
    action: 'edit',
    fields: ['settings'],
    // The linked question's own state is not part of the setting.
    read: { path: '/activities/{1}/learning', ignore: ['title', 'status', 'comparable'] },
    undo({ ids, before }) {
      const was = before?.settings as { confidence?: boolean; transfer?: { activity_id: string } | null } | null | undefined;
      if (!was) return null;
      const body = { confidence: was.confidence === true, transfer_activity_id: was.transfer?.activity_id ?? null };
      return { method: 'PUT', path: `/activities/${ids[0]}/learning`, body };
    },
  }),
  write('PUT', '/activities/{id}/reasons', {
    target: 'activity',
    action: 'edit',
    fields: ['enabled'],
    read: { path: '/activities/{1}/reasons' },
    undo: ({ ids, before }) =>
      before === null ? null : { method: 'PUT', path: `/activities/${ids[0]}/reasons`, body: { enabled: before.enabled } },
  }),
  write('POST', '/courses/{id}/copy-activities', {
    target: 'activity',
    action: 'create',
    fields: ['results'],
    title: (_f, { answer }) =>
      rowsOf(answer.results)
        .map((r) => text(r.title))
        .filter(Boolean)
        .join('、'),
    made: (answer) => (rowsOf(answer.results).length === 1 ? text(rowsOf(answer.results)[0]?.id) : ''),
    // One request takes back one activity.
    undo({ answer }) {
      const made = rowsOf(answer.results);
      return made.length === 1 ? { method: 'DELETE', path: `/activities/${text(made[0]?.id)}` } : null;
    },
  }),
  // Answers with questions to put into an activity and copies their pictures; the call that puts them there is written down.
  write('POST', '/courses/{id}/question-picks', null),

  // ── assignments ──
  {
    scopes: ['teacher:content', 'teacher:grades'],
    method: 'PATCH',
    path: '/assignments/{id}',
    write: {
      target: 'assignment',
      action: 'edit',
      // `status` as listed turns into closed by itself when the assignment is due.
      fields: (sent) => [
        ...sentOf('title', 'body', 'due_at', 'max_score', 'scores_released')(sent),
        ...('status' in sent ? ['stored_status'] : []),
      ],
      read: assignmentRead,
      title: (_f, c) => answerTitle(c),
      undo({ ids, before }) {
        if (before === null) return null;
        const { stored_status, ...rest } = before;
        const body = { ...rest, ...(stored_status === undefined ? {} : { status: stored_status }), rev: 0 };
        return { method: 'PATCH', path: `/assignments/${ids[0]}`, body };
      },
    },
    // Showing scores is about grades, the rest is content; files are not handled here.
    body(body, granted = []) {
      if ('attachment_ids' in body) return null;
      const needs = Object.keys(body)
        .filter((k) => k !== 'rev')
        .map((k) => (k === 'scores_released' ? 'teacher:grades' : 'teacher:content'));
      return needs.every((scope) => granted.includes(scope)) ? body : null;
    },
  },
  write('DELETE', '/assignments/{id}', {
    target: 'assignment',
    action: 'delete',
    fields: ['title', 'stored_status', 'due_at'],
    read: assignmentRead,
    undo: ({ ids }) => ({ method: 'POST', path: `/assignments/${ids[0]}/restore` }),
  }),
  write('POST', '/assignments/{id}/restore', {
    target: 'assignment',
    action: 'create',
    fields: ['title', 'stored_status', 'due_at'],
    course: courseOfAnswer,
    undo: ({ ids }) => ({ method: 'DELETE', path: `/assignments/${ids[0]}` }),
  }),
  write('PUT', '/assignments/{id}/feedback-first', feedbackFirst),
  write('DELETE', '/assignments/{id}/feedback-first', feedbackFirst),

  // ── folders ──
  write('POST', '/courses/{id}/folders', {
    ...folder,
    action: 'create',
    undo: ({ answer }) => ({ method: 'DELETE', path: `/folders/${text(answer.id)}` }),
  }),
  write('PATCH', '/folders/{id}', {
    ...folder,
    action: 'edit',
    read: folderRead,
    undo: ({ ids, before }) => (before === null ? null : { method: 'PATCH', path: `/folders/${ids[0]}`, body: before }),
  }),
  write('DELETE', '/folders/{id}', {
    ...folder,
    action: 'delete',
    read: folderRead,
    undo: ({ ids }) => ({ method: 'POST', path: `/folders/${ids[0]}/restore` }),
  }),
  write('POST', '/folders/{id}/restore', {
    ...folder,
    action: 'create',
    course: courseOfAnswer,
    undo: ({ ids }) => ({ method: 'DELETE', path: `/folders/${ids[0]}` }),
  }),

  // ── the course ──
  // Taking a new course back would mean deleting it for good, which is not possible here.
  write('POST', '/courses', {
    target: 'course',
    action: 'create',
    fields: ['title', 'semester', 'date_mode', 'starts_at', 'ends_at'],
    course: ({ answer }) => text(answer.id) || null,
  }),
  write('POST', '/courses/{id}/copy', {
    target: 'course',
    action: 'create',
    fields: ['title'],
    made: (answer) => text((answer.course as Row | undefined)?.id),
    course: ({ answer }) => text((answer.course as Row | undefined)?.id) || null,
  }),
  write('PATCH', '/courses/{id}', {
    ...courseEdit(
      ['description', 'visible_to_students', 'student_history_enabled', 'region', 'semester', 'date_mode', 'starts_at', 'ends_at'],
      ({ ids, before, sent }) => {
        if (before === null || DATES.some((k) => k in sent)) return null;
        const was = Object.fromEntries(Object.keys(sent).flatMap((k) => (k in before ? [[k, before[k]]] : [])));
        return { method: 'PATCH', path: `/courses/${ids[0]}`, body: { ...was, rev: 0 } };
      },
    ),
  }),
  write(
    'PUT',
    '/courses/{id}/meetings',
    courseEdit(['meetings'], ({ ids, before }) =>
      before === null ? null : { method: 'PUT', path: `/courses/${ids[0]}/meetings`, body: { meetings: meetingsOf(before) } },
    ),
  ),
  // Meetings sent along could not be taken back together with the table.
  write('PUT', '/courses/{id}/periods', periodsEdit, (body) => ('meetings' in body ? null : body)),
  write('DELETE', '/courses/{id}/periods', periodsEdit),
  write(
    'POST',
    '/courses/{id}/archive',
    courseEdit(['archived_at'], ({ ids }) => ({ method: 'POST', path: `/courses/${ids[0]}/unarchive` })),
  ),
  write(
    'POST',
    '/courses/{id}/unarchive',
    courseEdit(['archived_at'], ({ ids }) => ({ method: 'POST', path: `/courses/${ids[0]}/archive` })),
  ),
];
