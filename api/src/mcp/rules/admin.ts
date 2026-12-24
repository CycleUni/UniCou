/** The admin console (docs/11-mcp-server.md §4). */
import { reads, type McpCall } from './types';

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
];
