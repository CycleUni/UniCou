/** Members, groups and staff of a course (docs/11-mcp-server.md §4). */
import { reads, type Change, type ChangeRequest, type McpCall, type McpWrite, type Row } from './types';

const scopes = ['teacher:roster'] as const;
const who = (r: Row) => (typeof r.display_name === 'string' ? r.display_name : '');
const idIn = (v: unknown) => {
  const id = (v as Row | undefined)?.user_id;
  return typeof id === 'string' ? id : null;
};

const person = ['user_id', 'display_name', 'course_role'] as const;
const student = [...person, 'student_no', 'student_no_state', 'student_no_taken', 'auditing'] as const;

/** Someone new in the course: nobody was made when they were in it already. */
const added = (target: 'member' | 'staff', id: (answer: Row) => string | null) =>
  ({
    target,
    action: 'create',
    made: (answer) => (answer.already_member === true ? null : id(answer)),
    read: { path: '/courses/{1}/members/{new}' },
    title: who,
  }) satisfies Partial<McpWrite>;

/** Someone taken out of the course: their place is kept for 30 days, and comes back with the group they were in. */
const removed = (target: 'member' | 'staff', fields: readonly string[]) =>
  ({
    target,
    action: 'delete',
    fields,
    read: { path: '/courses/{1}/members/{2}' },
    title: who,
    undo: ({ ids, before }) =>
      before && {
        method: 'POST',
        path: `/courses/${ids[0]}/members/${ids[1]}/restore`,
        body: { group_id: (before.group as Row | null | undefined)?.id ?? null },
      },
  }) satisfies McpWrite;

interface Group {
  id: string;
  name: string;
  members: { user_id: string }[];
}
const groupsOf = (fields: Row | null) => (fields?.groups ?? []) as Group[];
/** The one group a call is about, by its name before or after. */
const groupName = ({ ids, before, after, answer }: Change) => {
  const id = typeof answer.id === 'string' ? answer.id : ids[0];
  return [...groupsOf(after), ...groupsOf(before)].find((g) => g.id === id)?.name ?? '';
};

/** Any change of groups moves students between them, so all of them are kept, and all put back at once. */
const grouping = {
  target: 'group',
  action: 'edit',
  fields: ['groups'],
  read: { path: '/courses/{course}/groups/layout' },
  title: (_fields, c) => groupName(c),
} satisfies McpWrite;
const regroup = (course: string, before: Row | null): ChangeRequest | null =>
  before && {
    method: 'PUT',
    path: `/courses/${course}/groups/layout`,
    body: { groups: groupsOf(before).map((g) => ({ id: g.id, user_ids: g.members.map((m) => m.user_id) })) },
  };
const ofCourse: McpWrite = { ...grouping, undo: ({ ids, before }) => regroup(ids[0] ?? '', before) };
/** The course is not in the path of a group; a deleted group no longer leads to it. */
const ofGroup: McpWrite = { ...grouping, undo: ({ course, before }) => (course === null ? null : regroup(course, before)) };

export const ROSTER_CALLS: readonly McpCall[] = [
  ...reads(
    scopes,
    '/courses/{id}',
    '/courses/{id}/members',
    '/courses/{id}/staff',
    '/courses/{id}/roster-freeze',
    '/courses/{id}/roster-diffs',
    '/courses/{id}/groups',
  ),
  {
    scopes,
    method: 'POST',
    path: '/courses/{id}/members',
    write: {
      ...added('member', idIn),
      fields: student,
      undo: ({ ids, answer }) => ({ method: 'DELETE', path: `/courses/${ids[0]}/members/${String(answer.user_id)}` }),
    },
  },
  { scopes, method: 'DELETE', path: '/courses/{id}/members/{id}', write: removed('member', [...student, 'group']) },
  {
    scopes,
    method: 'POST',
    path: '/courses/{id}/members/{id}/restore',
    write: {
      ...added('member', idIn),
      fields: student,
      undo: ({ ids, after }) => ({
        method: 'DELETE',
        path: `/courses/${ids[0]}/${after?.course_role === 'ta' ? 'tas' : after?.course_role === 'owner' ? 'teachers' : 'members'}/${ids[1]}`,
      }),
    },
  },
  {
    scopes,
    method: 'PATCH',
    path: '/courses/{id}/members/{id}',
    write: {
      target: 'member',
      action: 'edit',
      fields: [...person, 'auditing'],
      read: { path: '/courses/{1}/members/{2}' },
      title: who,
      undo: ({ ids, before }) =>
        before && { method: 'PATCH', path: `/courses/${ids[0]}/members/${ids[1]}`, body: { auditing: before.auditing } },
    },
  },
  {
    scopes,
    method: 'PATCH',
    path: '/courses/{id}/members/{id}/student-no',
    write: {
      target: 'member',
      action: 'edit',
      fields: [...person, 'student_no', 'student_no_state', 'student_no_taken'],
      read: { path: '/courses/{1}/members/{2}' },
      title: who,
      // A number the student had only claimed cannot be made a claim again, nor one that was taken when they joined be noted again.
      undo: ({ ids, before }) =>
        before === null ||
        before.student_no_state === 'claimed' ||
        before.student_no_state === 'conflict' ||
        typeof before.student_no_taken === 'string'
          ? null
          : { method: 'PATCH', path: `/courses/${ids[0]}/members/${ids[1]}/student-no`, body: { student_no: before.student_no } },
    },
  },
  {
    scopes,
    method: 'POST',
    path: '/courses/{id}/members/reorder',
    write: {
      target: 'roster',
      action: 'edit',
      fields: ['order'],
      read: { path: '/courses/{1}/members/order' },
      undo: ({ ids, before }) =>
        before && {
          method: 'POST',
          path: `/courses/${ids[0]}/members/reorder`,
          body: { user_ids: (before.order as { user_id: string }[]).map((m) => m.user_id) },
        },
    },
  },
  {
    scopes,
    method: 'POST',
    path: '/courses/{id}/invites/renew',
    // Only ever longer.
    write: { target: 'roster', action: 'edit', fields: ['invites'], read: { path: '/courses/{1}/members' } },
  },
  {
    scopes,
    method: 'POST',
    path: '/courses/{id}/tas',
    write: {
      ...added('staff', (answer) => idIn(answer.ta)),
      fields: person,
      undo: ({ ids, answer }) => ({ method: 'DELETE', path: `/courses/${ids[0]}/tas/${idIn(answer.ta)}` }),
    },
  },
  { scopes, method: 'DELETE', path: '/courses/{id}/tas/{id}', write: removed('staff', person) },
  {
    scopes,
    method: 'POST',
    path: '/courses/{id}/teachers',
    write: {
      ...added('staff', (answer) => idIn(answer.teacher)),
      fields: person,
      // Taking a former TA's teacher seat away would not make them a TA again.
      undo: ({ ids, answer }) =>
        answer.promoted === false ? { method: 'DELETE', path: `/courses/${ids[0]}/teachers/${idIn(answer.teacher)}` } : null,
    },
  },
  { scopes, method: 'DELETE', path: '/courses/{id}/teachers/{id}', write: removed('staff', person) },
  {
    scopes,
    method: 'POST',
    path: '/courses/{id}/join-code',
    write: {
      target: 'course',
      action: 'edit',
      fields: ['join_code_enabled', 'join_code'],
      read: { path: '/courses/{1}' },
      // A code that was replaced is gone; one that was off can be off again.
      undo: ({ ids, before }) => (before?.join_code_enabled === false ? { method: 'DELETE', path: `/courses/${ids[0]}/join-code` } : null),
    },
  },
  {
    scopes,
    method: 'DELETE',
    path: '/courses/{id}/join-code',
    write: { target: 'course', action: 'edit', fields: ['join_code_enabled', 'join_code'], read: { path: '/courses/{1}' } },
  },
  {
    scopes,
    method: 'POST',
    path: '/courses/{id}/roster-freeze',
    write: {
      target: 'roster',
      action: 'edit',
      fields: ['frozen'],
      read: { path: '/courses/{1}/roster-freeze' },
      undo: ({ ids }) => ({ method: 'DELETE', path: `/courses/${ids[0]}/roster-freeze` }),
    },
  },
  {
    scopes,
    method: 'DELETE',
    path: '/courses/{id}/roster-freeze',
    write: {
      target: 'roster',
      action: 'edit',
      fields: ['frozen'],
      read: { path: '/courses/{1}/roster-freeze' },
      undo: ({ ids }) => ({ method: 'POST', path: `/courses/${ids[0]}/roster-freeze` }),
    },
  },
  { scopes, method: 'POST', path: '/courses/{id}/groups', write: ofCourse },
  { scopes, method: 'POST', path: '/courses/{id}/groups/auto', write: ofCourse },
  { scopes, method: 'DELETE', path: '/courses/{id}/groups', write: ofCourse },
  {
    scopes,
    method: 'PATCH',
    path: '/groups/{id}',
    write: {
      ...grouping,
      undo: ({ ids, before }) => {
        const name = groupsOf(before).find((g) => g.id === ids[0])?.name;
        return name === undefined ? null : { method: 'PATCH', path: `/groups/${ids[0]}`, body: { name } };
      },
    },
  },
  { scopes, method: 'DELETE', path: '/groups/{id}', write: ofGroup },
  { scopes, method: 'PUT', path: '/groups/{id}/members', write: ofGroup },
];
