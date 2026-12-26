/** Announcements, discussions and private messages of a course (docs/11-mcp-server.md §4). */
import { reads, type ChangeCheck, type McpCall, type McpWrite, type Row } from './types';

const BOTH = ['student:messages', 'teacher:messages'] as const;
const STAFF = ['teacher:messages'] as const;
/** The start of a text, for something without a title of its own. */
const excerpt = (fields: Row) => (typeof fields.body === 'string' ? fields.body.slice(0, 50) : '');

const announcement = { target: 'announcement', fields: ['title', 'body'] } satisfies Partial<McpWrite>;
const oneAnnouncement: ChangeCheck = { path: '/announcements/{1}' };

const topic = { target: 'discussion', fields: ['title', 'body', 'replies_open'] } satisfies Partial<McpWrite>;
const oneTopic: ChangeCheck = { path: '/discussions/{1}' };

const reply = { target: 'discussion', fields: ['body'], title: excerpt } satisfies Partial<McpWrite>;
const oneReply = (id: string): ChangeCheck => ({ path: '/discussions/{1}', list: 'replies', id });

const message = { target: 'message', fields: ['body'], title: excerpt } satisfies Partial<McpWrite>;
/** A message that went out cannot be taken back. */
const sent: McpWrite = { ...message, action: 'create' };

/** What a restore put back belongs to the course in its answer: while deleted, the path does not tell. */
const courseOfAnswer: McpWrite['course'] = ({ answer }) => String(answer.course_id);

export const MESSAGE_CALLS: readonly McpCall[] = [
  ...reads(BOTH, '/courses/{id}/discussions', '/discussions/{id}', '/discussions/{id}/replies/{id}/deleted'),
  ...reads('student:messages', '/courses/{id}/messages/me'),
  ...reads(STAFF, '/courses/{id}/messages', '/courses/{id}/messages/{id}', '/announcements/{id}'),
  ...reads(STAFF, '/discussions/{id}/deleted', '/announcements/{id}/deleted'),
  {
    scopes: ['teacher:announce'],
    method: 'POST',
    path: '/courses/{id}/announcements',
    write: { ...announcement, action: 'create' },
  },
  {
    scopes: STAFF,
    method: 'PATCH',
    path: '/announcements/{id}',
    body: (body) => ('attachment_ids' in body ? null : body),
    write: {
      ...announcement,
      action: 'edit',
      read: oneAnnouncement,
      undo: ({ ids, before, answer }) =>
        before === null ? null : { method: 'PATCH', path: `/announcements/${ids[0]}`, body: { ...before, rev: answer.rev } },
    },
  },
  {
    scopes: STAFF,
    method: 'DELETE',
    path: '/announcements/{id}',
    write: {
      ...announcement,
      action: 'delete',
      read: oneAnnouncement,
      undo: ({ ids }) => ({ method: 'POST', path: `/announcements/${ids[0]}/restore` }),
    },
  },
  {
    scopes: STAFF,
    method: 'POST',
    path: '/announcements/{id}/restore',
    write: {
      ...announcement,
      action: 'create',
      read: oneAnnouncement,
      course: courseOfAnswer,
      undo: ({ ids }) => ({ method: 'DELETE', path: `/announcements/${ids[0]}` }),
    },
  },
  {
    scopes: STAFF,
    method: 'POST',
    path: '/courses/{id}/discussions',
    write: {
      ...topic,
      action: 'create',
      read: { path: '/discussions/{new}' },
      undo: ({ answer }) => ({ method: 'DELETE', path: `/discussions/${String(answer.id)}` }),
    },
  },
  {
    scopes: STAFF,
    method: 'PATCH',
    path: '/discussions/{id}',
    write: {
      ...topic,
      action: 'edit',
      read: oneTopic,
      undo: ({ ids, before }) => (before === null ? null : { method: 'PATCH', path: `/discussions/${ids[0]}`, body: before }),
    },
  },
  {
    scopes: STAFF,
    method: 'DELETE',
    path: '/discussions/{id}',
    write: { ...topic, action: 'delete', read: oneTopic, undo: ({ ids }) => ({ method: 'POST', path: `/discussions/${ids[0]}/restore` }) },
  },
  {
    scopes: STAFF,
    method: 'POST',
    path: '/discussions/{id}/restore',
    write: {
      ...topic,
      action: 'create',
      read: oneTopic,
      course: courseOfAnswer,
      undo: ({ ids }) => ({ method: 'DELETE', path: `/discussions/${ids[0]}` }),
    },
  },
  {
    scopes: BOTH,
    method: 'POST',
    path: '/discussions/{id}/replies',
    write: {
      ...reply,
      action: 'create',
      read: oneReply('{new}'),
      undo: ({ ids, answer }) => ({ method: 'DELETE', path: `/discussions/${ids[0]}/replies/${String(answer.id)}` }),
    },
  },
  {
    scopes: BOTH,
    method: 'DELETE',
    path: '/discussions/{id}/replies/{id}',
    write: {
      ...reply,
      action: 'delete',
      read: oneReply('{2}'),
      undo: ({ ids }) => ({ method: 'POST', path: `/discussions/${ids[0]}/replies/${ids[1]}/restore` }),
    },
  },
  {
    scopes: BOTH,
    method: 'POST',
    path: '/discussions/{id}/replies/{id}/restore',
    write: {
      ...reply,
      action: 'create',
      read: oneReply('{2}'),
      undo: ({ ids }) => ({ method: 'DELETE', path: `/discussions/${ids[0]}/replies/${ids[1]}` }),
    },
  },
  { scopes: ['student:messages'], method: 'POST', path: '/courses/{id}/messages/me', write: sent },
  { scopes: STAFF, method: 'POST', path: '/courses/{id}/messages/{id}', write: sent },
  {
    scopes: STAFF,
    method: 'PUT',
    path: '/courses/{id}/messages/open',
    write: {
      target: 'message',
      action: 'edit',
      fields: ['open'],
      read: { path: '/courses/{1}/messages' },
      title: () => '',
      undo: ({ ids, before }) => (before === null ? null : { method: 'PUT', path: `/courses/${ids[0]}/messages/open`, body: before }),
    },
  },
];
