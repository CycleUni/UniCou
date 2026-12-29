/** Grades, corrections and early warning (docs/11-mcp-server.md §4). */
import { reads, type McpCall, type Row } from './types';

const scopes = ['teacher:grades'] as const;
const text = (v: unknown) => (typeof v === 'string' ? v : typeof v === 'number' ? String(v) : '');
const who = (r: Row) => text(r.display_name);
/** A row that has a revision is written with the one it has now: after the change, that is the answer's. */
const revOf = (answer: Row) => ({ rev: answer.rev });

export const GRADE_CALLS: readonly McpCall[] = [
  ...reads(
    scopes,
    '/activities/{id}',
    '/activities/{id}/responses',
    '/activities/{id}/corrections',
    '/courses/{id}/assignments',
    '/assignments/{id}/submissions',
    '/courses/{id}/grade-scheme',
    '/courses/{id}/alert-settings',
    '/courses/{id}/alerts',
    '/courses/{id}/early-warning',
  ),
  {
    scopes,
    method: 'PATCH',
    path: '/responses/{id}/grade',
    write: {
      target: 'grade',
      action: 'edit',
      fields: ['user_id', 'display_name', 'activity_title', 'item_no', 'score', 'graded_by_hand'],
      read: { path: '/responses/{1}/grade' },
      course: async ({ ids, rawAfter, rawBefore, read }) => {
        const known = rawAfter?.course_id ?? rawBefore?.course_id;
        if (typeof known === 'string') return known;
        const { course_id } = await read(`/responses/${ids[0]}/grade`);
        return typeof course_id === 'string' ? course_id : null;
      },
      title: (r) => `${who(r)} · ${text(r.activity_title)} #${text(r.item_no)}`,
      // An automatic score comes back by clearing the grade; sent as a number it would count as given by hand.
      undo: ({ ids, before, answer }) =>
        before && {
          method: 'PATCH',
          path: `/responses/${ids[0]}/grade`,
          body: { score: before.graded_by_hand === true ? before.score : null, rev: answer.grade_rev },
        },
    },
  },
  {
    scopes,
    method: 'PUT',
    path: '/assignments/{id}/submissions/{id}/grade',
    write: {
      target: 'grade',
      action: 'edit',
      fields: ['user_id', 'display_name', 'assignment_title', 'score', 'feedback'],
      read: { path: '/assignments/{1}/submissions/{2}/grade' },
      title: (r) => `${who(r)} · ${text(r.assignment_title)}`,
      undo: ({ ids, before }) =>
        before && {
          method: 'PUT',
          path: `/assignments/${ids[0]}/submissions/${ids[1]}/grade`,
          body: { score: before.score, feedback: before.feedback ?? '' },
        },
    },
  },
  // Works out what a correction would do, and writes nothing.
  { scopes, method: 'POST', path: '/activities/{id}/items/{id}/corrections:preview', write: null },
  {
    scopes,
    method: 'POST',
    path: '/activities/{id}/items/{id}/corrections',
    // No way back but another correction: it needs a preview of its own, and its students were told.
    write: {
      target: 'grade',
      action: 'create',
      fields: ['item_no', 'op', 'reason', 'key_before', 'key_after', 'changes'],
      made: (answer) => text((answer.correction as Row | undefined)?.id),
      read: { path: '/activities/{1}/corrections', list: 'results', id: '{new}' },
      title: (r) => `#${text(r.item_no)} · ${text(r.reason)}`,
    },
  },
  {
    scopes,
    method: 'PUT',
    path: '/courses/{id}/grade-scheme',
    write: {
      target: 'grade_scheme',
      action: 'edit',
      fields: ['weights', 'attendance', 'visible_to_students'],
      read: { path: '/courses/{1}/grade-scheme' },
      undo: ({ ids, before, answer }) =>
        before && { method: 'PUT', path: `/courses/${ids[0]}/grade-scheme`, body: { ...before, ...revOf(answer) } },
    },
  },
  {
    scopes,
    method: 'PUT',
    path: '/courses/{id}/alert-settings',
    write: {
      target: 'alert',
      action: 'edit',
      fields: ['enabled', 'consecutive_absence', 'absence_rate', 'answer_rate', 'grade', 'overdue_homework', 'department'],
      read: { path: '/courses/{1}/alert-settings' },
      undo: ({ ids, before, answer }) =>
        before && { method: 'PUT', path: `/courses/${ids[0]}/alert-settings`, body: { ...before, ...revOf(answer) } },
    },
  },
  {
    scopes,
    method: 'PATCH',
    path: '/courses/{id}/alerts/{id}',
    write: {
      target: 'alert',
      action: 'edit',
      fields: ['user_id', 'display_name', 'rule', 'status', 'note'],
      read: { path: '/courses/{1}/alerts', list: 'results', id: '{2}' },
      title: who,
      undo: ({ ids, before, answer }) =>
        before && {
          method: 'PATCH',
          path: `/courses/${ids[0]}/alerts/${ids[1]}`,
          body: { status: before.status, note: before.note, ...revOf(answer) },
        },
    },
  },
  {
    scopes,
    method: 'POST',
    path: '/courses/{id}/alerts/{id}/care',
    // The message went out, and is kept nowhere: not here either.
    write: {
      target: 'alert',
      action: 'edit',
      fields: ['user_id', 'display_name', 'rule', 'status', 'care_sent_at'],
      read: { path: '/courses/{1}/alerts', list: 'results', id: '{2}' },
      title: who,
    },
  },
  {
    scopes,
    method: 'PUT',
    path: '/courses/{id}/early-warning/{id}',
    write: {
      target: 'alert',
      action: 'edit',
      fields: ['user_id', 'display_name', 'decision', 'note'],
      read: { path: '/courses/{1}/early-warning', list: 'students', key: 'user_id', id: '{2}' },
      title: who,
      undo: ({ ids, before }) =>
        before && {
          method: 'PUT',
          path: `/courses/${ids[0]}/early-warning/${ids[1]}`,
          body: { decision: before.decision, note: before.note },
        },
    },
  },
];
