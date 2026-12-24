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
];
