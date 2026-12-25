/** The classes someone added to their own timetable (docs/11-mcp-server.md §4). */
import { reads, type McpCall, type McpWrite } from './types';

const fields = ['title', 'weekday', 'period_from', 'period_to', 'location', 'teacher'] as const;
const entry = { target: 'timetable', fields, course: () => null } satisfies Partial<McpWrite>;
const read = { path: '/me/timetable', list: 'entries', id: '{1}' };

export const TIMETABLE_CALLS: readonly McpCall[] = [
  ...reads('me:timetable', '/me/timetable', '/me/timetable/history'),
  {
    scopes: ['me:timetable'],
    method: 'POST',
    path: '/me/timetable/entries',
    write: {
      ...entry,
      action: 'create',
      read: { ...read, id: '{new}' },
      undo: ({ answer }) => ({ method: 'DELETE', path: `/me/timetable/entries/${String(answer.id)}` }),
    },
  },
  {
    scopes: ['me:timetable'],
    method: 'PUT',
    path: '/me/timetable/entries/{id}',
    write: {
      ...entry,
      action: 'edit',
      read,
      undo: ({ ids, before }) => (before === null ? null : { method: 'PUT', path: `/me/timetable/entries/${ids[0]}`, body: before }),
    },
  },
  {
    scopes: ['me:timetable'],
    method: 'DELETE',
    path: '/me/timetable/entries/{id}',
    write: {
      ...entry,
      action: 'delete',
      read,
      // Back under its own id, out of the timetable's own history.
      async undo({ ids, read: get }) {
        const { versions } = (await get('/me/timetable/history')) as { versions?: { id: string; entry_id: string; action: string }[] };
        const kept = versions?.find((v) => v.entry_id === ids[0] && v.action === 'delete');
        return kept === undefined ? null : { method: 'POST', path: `/me/timetable/history/${kept.id}/restore` };
      },
    },
  },
  {
    scopes: ['me:timetable'],
    method: 'POST',
    path: '/me/timetable/history/{id}/restore',
    // The version it replaces, if any, is in the timetable's history again.
    write: { ...entry, action: 'create' },
  },
];
