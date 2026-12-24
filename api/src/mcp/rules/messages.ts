/** Announcements, discussions and private messages of a course (docs/11-mcp-server.md §4). */
import { type McpCall } from './types';

export const MESSAGE_CALLS: readonly McpCall[] = [
  {
    scopes: ['teacher:announce'],
    method: 'POST',
    path: '/courses/{id}/announcements',
    write: { target: 'announcement', action: 'create', fields: ['title', 'body'] },
  },
];
