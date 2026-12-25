/**
 * Pictures of questions (docs/11-mcp-server.md §3, §4). The answer is a ticket for one file, which the AI app's shell or the person
 * sends to the upload address itself: that request carries the ticket and never comes through here.
 */
import type { McpScope } from '../contract';
import type { McpCall } from './types';

/** What a picture may be for, and the scopes that may put it there: those that write such questions. No other purpose is reachable. */
const PURPOSES: Readonly<Record<string, { scopes: readonly McpScope[]; course: boolean }>> = {
  set_media: { scopes: ['me:library'], course: false },
  item_media: { scopes: ['teacher:draft', 'teacher:content'], course: true },
  option_media: { scopes: ['teacher:draft', 'teacher:content'], course: true },
};

export const UPLOAD_CALLS: readonly McpCall[] = [
  {
    scopes: ['me:library', 'teacher:draft', 'teacher:content'],
    method: 'POST',
    path: '/uploads',
    // The route itself asks for the role in the course, not for a scope of it: that is judged here.
    body({ purpose, course_id, content_type, size, name, ...more }, granted = []) {
      const rule = typeof purpose === 'string' && Object.hasOwn(PURPOSES, purpose) ? PURPOSES[purpose] : undefined;
      if (rule === undefined || Object.keys(more).length > 0) return null;
      if (!rule.scopes.some((scope) => granted.includes(scope)) || rule.course !== (course_id !== undefined)) return null;
      return { purpose, content_type, size, ...(name === undefined ? {} : { name }), ...(rule.course ? { course_id } : {}) };
    },
    // Not written down: a file no question names changes nothing and is cleaned up, and the answer is a credential.
    write: null,
  },
];
