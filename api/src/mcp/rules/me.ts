/** Someone's own question sets, review, settings, friends and blocks (docs/11-mcp-server.md §4). */
import { reads, type ChangeRequest, type McpCall, type McpWrite, type Row } from './types';

const own = () => null;
const text = (v: unknown): string => (typeof v === 'string' ? v : '');

const SET = '/me/question-sets/{id}';
const setContent = { path: '/me/question-sets/{1}' };

/** The set as it was, under its own id: after an edit, and after a deletion. Practice results, their history and the share link do not return. */
const putSet = (id: string | undefined, before: Row | null): ChangeRequest | null =>
  before === null ? null : { method: 'PUT', path: `/me/question-sets/${id}`, body: before };

const questionSet = { target: 'question_set', course: own } satisfies Partial<McpWrite>;

const LIBRARY: McpCall[] = [
  ...reads('me:library', '/me/question-sets', SET, '/me/review/queue', '/me/review/book', '/me/study-plan', '/me/study-reminder'),
  {
    scopes: ['me:library'],
    method: 'POST',
    path: '/me/question-sets',
    // No files.
    body: (body) => ('csv' in body ? null : body),
    write: {
      ...questionSet,
      action: 'create',
      // Not the questions: a large set can still be taken back.
      fields: ['title', 'item_count', 'bytes'],
      read: { path: '/me/question-sets', list: 'sets', id: '{new}' },
      undo: ({ answer }) => ({ method: 'DELETE', path: `/me/question-sets/${String(answer.id)}` }),
    },
  },
  {
    scopes: ['me:library'],
    method: 'PATCH',
    path: SET,
    write: {
      ...questionSet,
      action: 'edit',
      fields: ['title', 'items'],
      read: setContent,
      undo: ({ ids, before }) => putSet(ids[0], before),
    },
  },
  {
    scopes: ['me:library'],
    method: 'POST',
    path: `${SET}/items`,
    write: {
      ...questionSet,
      action: 'edit',
      // Neither the questions, so that a large set can be taken back, nor a `read`: a later batch must not stand in the way of this one.
      fields: [],
      was: ({ sent, answer }) => ({ item_count: Number(answer.item_count) - (sent.items as unknown[]).length }),
      told: ({ answer }) => ({ item_count: answer.item_count }),
      title: (_f, { answer }) => text(answer.title),
      undo: ({ ids, answer }) => ({ method: 'DELETE', path: `/me/question-sets/${ids[0]}/items`, body: { item_ids: answer.item_ids } }),
    },
  },
  {
    scopes: ['me:library'],
    method: 'DELETE',
    path: SET,
    write: {
      ...questionSet,
      action: 'delete',
      fields: ['title', 'items'],
      read: setContent,
      undo: ({ ids, before }) => putSet(ids[0], before),
    },
  },
  {
    scopes: ['me:library'],
    method: 'PUT',
    path: `${SET}/progress`,
    // Only taking a change back removes rounds from the history; that call does not pass here.
    body: (body) => ('forget_sessions' in body ? null : body),
    write: {
      ...questionSet,
      action: 'edit',
      fields: ['title', 'progress'],
      read: setContent,
      // The rounds it added to the history go as well.
      undo: ({ ids, before, sent }) =>
        before === null
          ? null
          : {
              method: 'PUT',
              path: `/me/question-sets/${ids[0]}/progress`,
              body: { items: before.progress, forget_sessions: ((sent.sessions ?? []) as Row[]).map((s) => s.id) },
            },
    },
  },
  {
    scopes: ['me:library'],
    method: 'DELETE',
    path: `${SET}/share`,
    // A new link would be another one: no way back.
    write: { ...questionSet, action: 'edit', fields: ['title', 'shared'], read: { path: '/me/question-sets/{1}/share' } },
  },
  // Writes into a course, so it takes a scope of a course role; always as a draft, one question a call so each can be taken back.
  {
    scopes: ['teacher:draft'],
    method: 'POST',
    path: `${SET}/add-to-course`,
    body: (body) => (Array.isArray(body.item_ids) && body.item_ids.length === 1 ? { ...body, status: 'draft' } : null),
    write: {
      target: 'activity',
      action: 'create',
      fields: ['title', 'status', 'items'],
      made: ({ activity_ids }) => (activity_ids as string[])[0] ?? '',
      read: { path: '/activities/{new}' },
      course: ({ sent }) => String(sent.course_id),
      title: ({ items }) => text((items as Row[] | undefined)?.[0]?.prompt),
      undo: ({ answer }) => ({ method: 'DELETE', path: `/activities/${String((answer.activity_ids as string[])[0])}` }),
    },
  },
  {
    scopes: ['me:library'],
    method: 'POST',
    path: '/me/review/items/{id}',
    // An answer cannot be unsaid: listed, without a way back.
    write: {
      target: 'review',
      action: 'edit',
      course: own,
      fields: ['prompt', 'step', 'due_at'],
      read: { path: '/me/review/book', list: 'items', key: 'item_id', id: '{1}' },
      title: ({ prompt }) => text(prompt).slice(0, 80),
    },
  },
  {
    scopes: ['me:library'],
    method: 'DELETE',
    path: '/me/study-exams/{id}',
    write: {
      target: 'study_plan',
      action: 'delete',
      course: own,
      fields: ['title', 'at'],
      // Only exams still ahead, within the plan's horizon.
      read: { path: '/me/study-plan', list: 'events', id: '{1}' },
      undo: ({ before }) =>
        before === null ? null : { method: 'POST', path: '/me/study-exams', body: { title: before.title, exam_at: before.at } },
    },
  },
  {
    scopes: ['me:library'],
    method: 'PUT',
    path: '/me/study-reminder',
    write: {
      target: 'study_plan',
      action: 'edit',
      course: own,
      fields: ['enabled', 'hour'],
      read: { path: '/me/study-reminder' },
      undo: ({ before }) => (before === null ? null : { method: 'PUT', path: '/me/study-reminder', body: before }),
    },
  },
];

/** What PATCH /me may change for an AI tool. Not the name or username: those are the account center's. */
const PROFILE_KEYS = ['locale', 'default_student_no', 'school_id', 'notify_prefs', 'timetable_visibility', 'friend_requests_open'];
/** As GET /me has them. */
const PROFILE_FIELDS = ['locale', 'default_student_no', 'school', 'notify_prefs', 'timetable_visibility', 'friend_requests_open'];

/** Only what differs goes back. */
function profileUndo(before: Row | null, after: Row | null): ChangeRequest | null {
  if (before === null || after === null) return null;
  const changed = PROFILE_FIELDS.filter((f) => JSON.stringify(before[f]) !== JSON.stringify(after[f]));
  const body = Object.fromEntries(
    changed.map((f) => (f === 'school' ? ['school_id', (before.school as { id: string } | null)?.id ?? null] : [f, before[f]])),
  );
  return { method: 'PATCH', path: '/me', body };
}

const periods: McpWrite = {
  target: 'periods',
  // An edit either way: there is always a table.
  action: 'edit',
  course: own,
  fields: ['periods'],
  read: { path: '/me' },
  undo({ before }) {
    const was = before?.periods as { source: string; periods: unknown } | null | undefined;
    if (!was) return null;
    return was.source === 'user'
      ? { method: 'PUT', path: '/me/periods', body: { periods: was.periods } }
      : { method: 'DELETE', path: '/me/periods' };
  },
};

const SETTINGS: McpCall[] = [
  ...reads('me:settings', '/me', '/schools', '/notifications', '/notifications/preferences', '/me/teacher-application'),
  {
    scopes: ['me:settings'],
    method: 'PATCH',
    path: '/me',
    body: (body) => (Object.keys(body).every((k) => PROFILE_KEYS.includes(k)) ? body : null),
    write: {
      target: 'profile',
      action: 'edit',
      course: own,
      fields: PROFILE_FIELDS,
      read: { path: '/me' },
      undo: ({ before, after }) => profileUndo(before, after),
    },
  },
  { scopes: ['me:settings'], method: 'PUT', path: '/me/periods', write: periods },
  { scopes: ['me:settings'], method: 'DELETE', path: '/me/periods', write: periods },
  {
    scopes: ['me:settings'],
    method: 'PUT',
    path: '/notifications/preferences',
    write: {
      target: 'notifications',
      action: 'edit',
      course: own,
      fields: ['push_enabled'],
      read: { path: '/notifications/preferences' },
      undo: ({ before }) => (before === null ? null : { method: 'PUT', path: '/notifications/preferences', body: before }),
    },
  },
  // Marking as read leaves nothing to show.
  { scopes: ['me:settings'], method: 'POST', path: '/notifications/{id}/read', write: null },
  { scopes: ['me:settings'], method: 'POST', path: '/notifications/read-all', write: null },
];

const friend = { target: 'friend', course: own } satisfies Partial<McpWrite>;
const block = { target: 'block', course: own } satisfies Partial<McpWrite>;
const friends = { path: '/me/friends', list: 'friends', key: 'user_id', id: '{1}' };
const named: McpWrite['title'] = (fields) => text(fields.display_name);

const SOCIAL: McpCall[] = [
  ...reads('me:social', '/me/friends', '/me/friends/{id}/timetable', '/me/blocks', '/users/@{username}'),
  {
    scopes: ['me:social'],
    method: 'POST',
    path: '/me/friends/requests',
    // A friend pass is a secret shown in person.
    body: (body) => ('pass' in body ? null : body),
    write: {
      ...friend,
      action: 'create',
      fields: ['status', 'user'],
      title: ({ user }) => text((user as Row | undefined)?.display_name),
      // No way back: by the time it is pressed they may have accepted, and it would end the friendship.
    },
  },
  {
    scopes: ['me:social'],
    method: 'POST',
    path: '/me/friends/{id}/accept',
    write: {
      ...friend,
      action: 'create',
      fields: ['display_name'],
      read: friends,
      title: named,
      undo: ({ ids }) => ({ method: 'DELETE', path: `/me/friends/${ids[0]}` }),
    },
  },
  // Coming back takes the other person's consent: no way back.
  {
    scopes: ['me:social'],
    method: 'DELETE',
    path: '/me/friends/{id}',
    write: { ...friend, action: 'delete', fields: ['display_name'], read: friends, title: named },
  },
  {
    scopes: ['me:social'],
    method: 'POST',
    path: '/me/blocks',
    write: {
      ...block,
      action: 'create',
      fields: ['user_id'],
      async title({ user_id }, c) {
        const { results } = await c.read('/me/blocks');
        return text((results as Row[] | undefined)?.find((b) => b.user_id === user_id)?.display_name);
      },
      // Unblocks; a friendship the block ended does not come back.
      undo: ({ sent }) => ({ method: 'DELETE', path: `/me/blocks/${String(sent.user_id)}` }),
    },
  },
  {
    scopes: ['me:social'],
    method: 'DELETE',
    path: '/me/blocks/{id}',
    write: {
      ...block,
      action: 'delete',
      fields: ['display_name', 'username'],
      read: { path: '/me/blocks', list: 'results', key: 'user_id', id: '{1}' },
      title: named,
      undo: ({ ids }) => ({ method: 'POST', path: '/me/blocks', body: { user_id: ids[0] } }),
    },
  },
  // Sent to the staff and administrators, who are not told who reported; nothing of it is kept here.
  { scopes: ['me:social'], method: 'POST', path: '/reports', write: null },
];

export const ME_CALLS: readonly McpCall[] = [...LIBRARY, ...SETTINGS, ...SOCIAL];
