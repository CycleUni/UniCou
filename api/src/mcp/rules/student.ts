/** Courses someone takes (docs/11-mcp-server.md §4). */
import { reads, type McpCall } from './types';

export const STUDENT_CALLS: readonly McpCall[] = [
  ...reads(
    'student:read',
    '/courses',
    '/courses/{id}',
    '/me/timetable',
    '/courses/{id}/assignments',
    '/courses/{id}/announcements',
    '/announcements/{id}',
  ),
  ...reads('student:records', '/courses/{id}/me/grade', '/courses/{id}/me/attendance', '/courses/{id}/me/stats', '/me/study-plan'),
  {
    scopes: ['student:plan'],
    method: 'POST',
    path: '/me/study-exams',
    write: {
      target: 'study_plan',
      action: 'create',
      fields: ['title', 'exam_at'],
      course: () => null,
      undo: ({ answer }) => ({ method: 'DELETE', path: `/me/study-exams/${String(answer.id)}` }),
    },
  },
  // What a student may read of activities is narrowed again by the routes: only what is closed and released (§4.2).
  ...reads('student:work', '/courses/{id}/activities', '/activities/{id}', '/activities/{id}/my-response'),
  // Opening is like marking as read: nothing to show.
  { scopes: ['student:work'], method: 'PUT', path: '/assignments/{id}/my-feedback/open', write: null },
  {
    scopes: ['student:work'],
    method: 'PUT',
    path: '/assignments/{id}/my-feedback/response',
    // No files: a revised file is uploaded in the app.
    body: (body) => ('file_id' in body ? null : body),
    // Given once; there is no way back.
    write: {
      target: 'submission',
      action: 'create',
      fields: ['point', 'note'],
      title: (f) => (typeof f.point === 'string' ? f.point : ''),
    },
  },
  { scopes: ['student:work'], method: 'POST', path: '/courses/join:preview', write: null },
  {
    scopes: ['student:work'],
    method: 'POST',
    path: '/courses/join',
    // Nothing of what was typed (join code, student number) is recorded.
    write: {
      target: 'membership',
      action: 'create',
      fields: [],
      course: ({ answer }) => String(answer.course_id),
      undo: ({ answer }) =>
        answer.already_member === false ? { method: 'POST', path: `/courses/${String(answer.course_id)}/leave` } : null,
    },
  },
  {
    scopes: ['student:work'],
    method: 'POST',
    path: '/courses/{id}/leave',
    // No way back: rejoining takes the join code, and group places are gone. The person's own record, as they no longer see the course.
    write: { target: 'membership', action: 'delete', fields: ['title'], read: { path: '/courses/{1}' }, course: () => null },
  },
];
