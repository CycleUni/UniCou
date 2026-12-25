/** Courses someone teaches: reading, and drafts (docs/11-mcp-server.md §4). */
import { reads, type McpCall } from './types';

export const TEACHER_CALLS: readonly McpCall[] = [
  ...reads(
    'teacher:read',
    '/courses',
    '/courses/{id}',
    '/me/timetable',
    '/courses/{id}/folders',
    '/courses/{id}/activities',
    '/activities/{id}',
    '/activities/{id}/stats',
    '/activities/{id}/exam-stats',
    '/activities/{id}/item-analysis',
    '/courses/{id}/assignments',
    '/courses/{id}/announcements',
    '/courses/{id}/stats/folders',
    '/courses/{id}/review-hotspots',
  ),
  ...reads(
    'teacher:students',
    '/courses/{id}/members',
    '/courses/{id}/attendance/summary',
    '/courses/{id}/grades',
    '/courses/{id}/stats/students',
    '/activities/{id}/responses',
    '/assignments/{id}/submissions',
    '/courses/{id}/early-warning',
  ),
  {
    scopes: ['teacher:draft', 'teacher:content'],
    method: 'POST',
    path: '/courses/{id}/activities',
    // The default of an activity is `ready`. Exams and peer reviews take teacher:content.
    body: (body, granted = []) => {
      const kind = body.kind ?? 'question';
      const plain = (kind === 'question' || kind === 'set') && !('exam' in body) && !('peer' in body);
      if (!plain && (!granted.includes('teacher:content') || (kind !== 'exam' && kind !== 'peer'))) return null;
      return { ...body, kind, status: 'draft' };
    },
    write: {
      target: 'activity',
      action: 'create',
      fields: ['title', 'kind', 'status', 'items', 'peer'],
      // Not taken back any more once it was opened or somebody worked on it.
      read: { path: '/activities/{new}' },
      undo: ({ answer }) => ({ method: 'DELETE', path: `/activities/${String(answer.id)}` }),
    },
  },
  {
    scopes: ['teacher:draft'],
    method: 'POST',
    path: '/courses/{id}/assignments',
    body: (body) => ({ ...body, status: 'draft' }),
    write: {
      target: 'assignment',
      action: 'create',
      fields: ['title', 'status', 'due_at'],
      undo: ({ answer }) => ({ method: 'DELETE', path: `/assignments/${String(answer.id)}` }),
    },
  },
];
