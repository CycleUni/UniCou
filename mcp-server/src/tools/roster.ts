import * as z from 'zod';
import { apiPage, localPage, ToolError, type ToolApi } from './api';
import { namesakes, person } from './common';
import { courseId, defineTool, paging, uuid, type Tool } from './define';
import { courseName, oneLine, tryRead, unread } from './names';
import { everyPage, oneByOne, PEOPLE, together } from './many';
import { pick, row, rows, type Row } from './shape';

const userId = uuid('Student id (user_id), from list_roster.');
const groupId = uuid('Group id, from list_groups.');
const email = z.email().max(254).describe('The address they sign in to UniCou with.');
const displayName = z.string().trim().min(1).max(50).describe('Used until they sign in with an account of their own.');
const studentNo = z.string().trim().min(1).max(20);
const UNDO = 'Marked in UniCou as changed by an AI tool. It can be taken back there for 30 days.';
const NO_MAIL = 'UniCou sends no e-mail: they are in the course as soon as they sign in with that address.';

/** Letter case does not make another number: the API's rule (its `numberKey`, SDD §22.69), which this package may not import. */
const numberKey = (s: string) => s.trim().toUpperCase();
const sameNumber = (held: unknown, no: string) => typeof held === 'string' && numberKey(held) === numberKey(no);

const member = (m: Row): Row => ({
  ...person(m),
  ...pick(m, 'student_no_state', 'student_no_taken', 'auditing', 'activated', 'invite_expires_at'),
});
const membersOf = (api: ToolApi, course_id: string, role: 'student' | 'withdrawn' = 'student') =>
  everyPage(api, `/courses/${course_id}/members`, { role });

/** The people named, in the order they were named. */
async function students(api: ToolApi, course_id: string, ids: readonly string[], role?: 'withdrawn') {
  const by = new Map((await membersOf(api, course_id, role)).map((m) => [m.user_id, m]));
  const gone = ids.filter((id) => !by.has(id));
  const what = role === 'withdrawn' ? 'Not among the students who left this course' : 'Not a student of this course';
  if (gone.length > 0) throw new ToolError(`${what}: ${gone.join(', ')}`, 404);
  return [...new Set(ids)].map((id) => row(by.get(id)));
}
async function student(api: ToolApi, course_id: string, id: string, role?: 'withdrawn') {
  return row((await students(api, course_id, [id], role))[0]);
}
async function staffMember(api: ToolApi, course_id: string, id: string, what: 'assistant' | 'teacher') {
  const found = rows((await api.get(`/courses/${course_id}/staff`)).results).find(
    (s) => s.user_id === id && (s.level === 'ta') === (what === 'assistant'),
  );
  if (found === undefined) throw new ToolError(`There is no such ${what} in this course. Check the id with list_staff.`, 404);
  return found;
}

const inGroup = (g: Row): Row => ({ ...pick(g, 'id', 'name'), members: rows(g.members).map(person) });
async function groupsOf(api: ToolApi, course_id: string) {
  const { groups, ungrouped } = await api.get(`/courses/${course_id}/groups`);
  return { groups: rows(groups), ungrouped: rows(ungrouped) };
}
async function group(api: ToolApi, course_id: string, id: string) {
  const { groups, ungrouped } = await groupsOf(api, course_id);
  const found = groups.find((g) => g.id === id);
  if (found === undefined) throw new ToolError('There is no such group in this course. Check the id with list_groups.', 404);
  return { groups, ungrouped, found };
}
/** Who is to be in a group, and the group each of them is in now. */
function moving({ groups, ungrouped }: { groups: Row[]; ungrouped: Row[] }, ids: readonly string[]) {
  const now = new Map<unknown, Row>([
    ...ungrouped.map((m) => [m.user_id, { ...person(m), group_now: null }] as const),
    ...groups.flatMap((g) => rows(g.members).map((m) => [m.user_id, { ...person(m), group_now: g.name }] as const)),
  ]);
  const gone = ids.filter((id) => !now.has(id));
  if (gone.length > 0) throw new ToolError(`Not a student of this course: ${gone.join(', ')}`, 404);
  return ids.map((id) => row(now.get(id)));
}
async function groupName(api: ToolApi, course_id: string, id: string): Promise<string> {
  const all = await tryRead(() => groupsOf(api, course_id));
  if (all === undefined) return unread(id);
  const found = all.groups.find((g) => g.id === id);
  return found === undefined ? `id ${id} (not a group of this course)` : oneLine(found.name);
}
/** The whole class is written down with such a change, which has to fit the change log (64 KB). */
const LARGE = 200;
const undoFor = (count: number) =>
  count > LARGE ? 'Marked in UniCou as changed by an AI tool. With a class this large it may not be possible to take it back.' : UNDO;
const classSize = ({ groups, ungrouped }: { groups: Row[]; ungrouped: Row[] }) =>
  groups.reduce((n, g) => n + rows(g.members).length, ungrouped.length);
const noticed = (all: { groups: Row[]; ungrouped: Row[] }) => `Students see their groups. ${undoFor(classSize(all))}`;

/** The whole class with `ids` first in this order, or behind `after`. */
async function newOrder(api: ToolApi, course_id: string, ids: readonly string[], after: string | undefined) {
  const all = await membersOf(api, course_id);
  const known = new Set(all.map((m) => m.user_id));
  const wrong = [...ids, ...(after === undefined ? [] : [after])].filter((id) => !known.has(id));
  if (wrong.length > 0) throw new ToolError(`Not a student of this course: ${wrong.join(', ')}`, 404);
  if (new Set(ids).size !== ids.length || (after !== undefined && ids.includes(after)))
    throw new ToolError('A student is listed twice.', 400);
  const moved = ids.map((id) => row(all.find((m) => m.user_id === id)));
  const rest = all.filter((m) => !ids.includes(String(m.user_id)));
  const at = after === undefined ? 0 : rest.findIndex((m) => m.user_id === after) + 1;
  return { all, order: [...rest.slice(0, at), ...moved, ...rest.slice(at)] };
}
const seat = (m: Row, i: number): Row => ({ ...pick(m, 'user_id', 'display_name'), seat_now: m.seat_no, new_seat: i + 1 });

const joinCode = (c: Row) => pick(c, 'join_code_enabled', 'join_code');
const freeze = (f: unknown) => pick(f, 'frozen_at', 'frozen_by_name', 'student_count', 'unfrozen_at', 'unfrozen_by_name');

/** Members, groups, assistants and co-teachers. */
export const rosterTools: Tool[] = [
  defineTool('teacher:roster', 'list_roster', {
    title: ['名單', 'Roster'],
    description:
      'List the students of a course as they are managed: name, student number and its state (claimed: typed in by the student and not checked; conflict: someone else holds it), the number they joined with when someone else already held it (student_no_taken: they have no number until a teacher sets one or clears this), seat, auditing, and whether they have signed in yet. Also those who left.',
    input: () =>
      z.object({
        course_id: courseId,
        who: z.enum(['students', 'left']).default('students').describe('left: students who dropped the course or were removed.'),
        student_no_state: z
          .enum(['claimed', 'conflict'])
          .optional()
          .describe('Only students whose number needs a look. conflict includes those with a student_no_taken.'),
        ...paging,
      }),
    untrusted: true,
    run: async ({ course_id, who, student_no_state, ...page }, api) =>
      apiPage(
        api,
        `/courses/${course_id}/members`,
        page,
        { role: who === 'left' ? 'withdrawn' : 'student', student_no_state },
        member,
        (body) => ({ invitations: pick(body.invites, 'pending', 'expiring_soon', 'earliest_expires_at') }),
      ),
  }),
  defineTool('teacher:roster', 'list_staff', {
    title: ['教師與助教', 'Teachers and assistants'],
    description: 'List the teachers and assistants of a course. primary is the teacher who runs it.',
    input: () => z.object({ course_id: courseId }),
    untrusted: true,
    run: async ({ course_id }, api) => ({
      results: rows((await api.get(`/courses/${course_id}/staff`)).results).map((s) =>
        pick(s, 'user_id', 'display_name', 'level', 'added_at'),
      ),
    }),
  }),
  defineTool('teacher:roster', 'list_roster_changes', {
    title: ['名單異動', 'Roster changes'],
    description: 'List how the last roster imports differed from the course: who was added, removed or missing, newest first.',
    input: () => z.object({ course_id: courseId, ...paging }),
    untrusted: true,
    async run({ course_id, ...page }, api) {
      const { results } = await api.get(`/courses/${course_id}/roster-diffs`);
      const people = (v: unknown) => rows(v).map((p) => pick(p, 'user_id', 'display_name', 'student_no', 'active'));
      return localPage(results, page, (d) => ({
        ...pick(d, 'id', 'source', 'applied', 'created_by_name', 'created_at'),
        added: people(d.added),
        removed: people(d.removed),
        missing: people(d.missing),
      }));
    },
  }),
  defineTool('teacher:roster', 'add_students', {
    title: ['加入學生', 'Add students'],
    description: `Add up to 10 students to a course by e-mail address; call it again for more. ${NO_MAIL} Whoever is in the course already stays as they are. While the roster is frozen only auditing students can be added. Whole class lists are imported in UniCou.`,
    input: () =>
      z.object({
        course_id: courseId,
        students: z
          .array(
            z.object({
              email,
              display_name: displayName.optional(),
              student_no: studentNo.optional(),
              auditing: z.boolean().optional().describe('true: takes part but is not graded.'),
            }),
          )
          .min(1)
          .max(PEOPLE),
      }),
    effect: 'publish',
    async confirm({ course_id, students: added }, api) {
      const course = await courseName(api, course_id);
      return { course, add: added, count: added.length, note: `${NO_MAIL} ${UNDO}` };
    },
    run: async ({ course_id, students: added }, api) =>
      oneByOne(
        added,
        (s) => pick(s, 'email'),
        async (s) => pick(await api.post(`/courses/${course_id}/members`, s), 'user_id', 'already_member'),
      ),
  }),
  defineTool('teacher:roster', 'remove_students', {
    title: ['移除學生', 'Remove students'],
    description:
      'Remove up to 10 students from a course; call it again for more. They lose access at once. Their attendance, answers and grades are kept, and restore_student brings them back as they were for 30 days.',
    input: () => z.object({ course_id: courseId, user_ids: z.array(userId).min(1).max(PEOPLE) }),
    effect: 'publish',
    untrusted: true,
    async confirm({ course_id, user_ids }, api) {
      const [course, all] = await Promise.all([courseName(api, course_id), membersOf(api, course_id)]);
      const found = await students(api, course_id, user_ids);
      return {
        course,
        remove: found.map(person),
        count: found.length,
        ...namesakes(found, all),
        note: `They lose access to the course at once and leave their group. Their attendance, answers and grades are kept. ${UNDO}`,
      };
    },
    run: async ({ course_id, user_ids }, api) =>
      oneByOne(await students(api, course_id, user_ids), person, async (m) => {
        await api.delete(`/courses/${course_id}/members/${String(m.user_id)}`);
        return { removed: true };
      }),
  }),
  defineTool('teacher:roster', 'restore_student', {
    title: ['復原學生', 'Bring a student back'],
    description:
      'Bring back a student who left or was removed in the last 30 days, with their student number and records, and their seat when it is still free. The group has to be set again unless group_id is given.',
    input: () =>
      z.object({
        course_id: courseId,
        user_id: uuid('Student id, from list_roster with who: left.'),
        group_id: groupId.optional(),
      }),
    effect: 'publish',
    untrusted: true,
    async confirm({ course_id, user_id, group_id }, api) {
      const [course, found, group] = await Promise.all([
        courseName(api, course_id),
        student(api, course_id, user_id, 'withdrawn'),
        group_id === undefined ? undefined : groupName(api, course_id, group_id),
      ]);
      return {
        course,
        bring_back: person(found),
        group,
        note: `They have access to the course again at once. ${UNDO}`,
      };
    },
    run: async ({ course_id, user_id, group_id }, api) => ({
      ...member(await api.post(`/courses/${course_id}/members/${user_id}/restore`, { group_id: group_id ?? null })),
      restored: true,
    }),
  }),
  defineTool('teacher:roster', 'update_student', {
    title: ['修改學生資料', 'Change a student'],
    description:
      'Change whether a student is auditing (takes part but is not graded), or their student number in this course. Setting the number they typed in themselves confirms it. A number held by another student is refused; one another student only claimed is taken from them.',
    input: () =>
      z.object({
        course_id: courseId,
        user_id: userId,
        auditing: z.boolean().optional(),
        student_no: studentNo.nullable().optional().describe('null removes it, or clears student_no_taken for a student without a number.'),
      }),
    effect: 'change',
    untrusted: true,
    async confirm({ course_id, user_id, auditing, student_no }, api) {
      const [course, all] = await Promise.all([courseName(api, course_id), membersOf(api, course_id)]);
      const now = all.find((m) => m.user_id === user_id);
      if (now === undefined) throw new ToolError(`Not a student of this course: ${user_id}`, 404);
      const others = student_no == null ? [] : all.filter((m) => m.user_id !== user_id && sameNumber(m.student_no, student_no));
      if (auditing === undefined && student_no === undefined) throw new ToolError('Give auditing, student_no or both.', 400);
      const claim =
        student_no !== undefined && (now.student_no == null ? now.student_no_taken != null : now.student_no_state !== 'confirmed');
      return {
        course,
        now: member(now),
        new: { ...(auditing === undefined ? {} : { auditing }), ...(student_no === undefined ? {} : { student_no }) },
        ...(others.length > 0
          ? {
              takes_number_from: others.map(member),
              about_them: 'They lose the number they typed in. That is not taken back with this change.',
            }
          : {}),
        note: `${auditing === undefined ? '' : 'Auditing students are left out of grades and statistics. '}${
          claim ? 'The number the student typed in is settled; that cannot be taken back.' : UNDO
        }`,
      };
    },
    async run({ course_id, user_id, auditing, student_no }, api) {
      const at = `/courses/${course_id}/members/${user_id}`;
      const writes: Promise<unknown>[] = [];
      if (student_no !== undefined) writes.push(api.patch(`${at}/student-no`, { student_no }));
      if (auditing !== undefined) writes.push(api.patch(at, { auditing }));
      if (writes.length > 0) await together(...writes);
      return member(await student(api, course_id, user_id));
    },
  }),
  defineTool('teacher:roster', 'reorder_students', {
    title: ['調整座號', 'Change the seating order'],
    description:
      'Put students in a new order; seat numbers follow it. The students named come in this order, first in the class or behind after_user_id; everyone else keeps their order.',
    input: () =>
      z.object({
        course_id: courseId,
        user_ids: z.array(userId).min(1).max(1000),
        after_user_id: uuid('Put them behind this student. Omit for the front.').optional(),
      }),
    effect: 'change',
    untrusted: true,
    async confirm({ course_id, user_ids, after_user_id }, api) {
      const [course, { order }] = await Promise.all([courseName(api, course_id), newOrder(api, course_id, user_ids, after_user_id)]);
      const changed = order.map(seat).filter((m) => m.seat_now !== m.new_seat);
      return { course, changed, count: changed.length, note: undoFor(order.length) };
    },
    async run({ course_id, user_ids, after_user_id }, api) {
      const { order } = await newOrder(api, course_id, user_ids, after_user_id);
      await api.post(`/courses/${course_id}/members/reorder`, { user_ids: order.map((m) => m.user_id) });
      return { students: order.map((m, i) => ({ ...pick(m, 'user_id', 'display_name'), seat_no: i + 1 })) };
    },
  }),
  defineTool('teacher:roster', 'renew_invitations', {
    title: ['延長邀請', 'Renew invitations'],
    description: 'Give everyone in a course who has not signed in yet the full time again to do so. No message is sent.',
    input: () => z.object({ course_id: courseId }),
    effect: 'change',
    async confirm({ course_id }, api) {
      const [{ invites }, course] = await together(api.get(`/courses/${course_id}/members`, { limit: 1 }), courseName(api, course_id));
      return {
        course,
        invitations: pick(invites, 'pending', 'expiring_soon', 'earliest_expires_at'),
        note: 'Their time to sign in starts again. Nobody is notified. This cannot be taken back.',
      };
    },
    run: async ({ course_id }, api) =>
      pick(await api.post(`/courses/${course_id}/invites/renew`), 'renewed', 'activated', 'not_renewed', 'invite_expires_at'),
  }),
  defineTool('teacher:roster', 'add_assistant', {
    title: ['新增助教', 'Add an assistant'],
    description: `Make someone an assistant of a course by e-mail address. Assistants see all students, answers and grades, and may grade. ${NO_MAIL} Only teachers of the course may do this.`,
    input: () => z.object({ course_id: courseId, email, display_name: displayName.optional() }),
    effect: 'publish',
    async confirm({ course_id, email: address, display_name }, api) {
      return {
        course: await courseName(api, course_id),
        new_assistant: { email: address, display_name },
        note: `They see every student, answer and grade of the course. ${NO_MAIL} ${UNDO}`,
      };
    },
    async run({ course_id, email: address, display_name }, api) {
      const made = await api.post(`/courses/${course_id}/tas`, { email: address, ...(display_name === undefined ? {} : { display_name }) });
      return { ...pick(made.ta, 'user_id', 'display_name'), ...pick(made, 'already_member') };
    },
  }),
  defineTool('teacher:roster', 'remove_assistant', {
    title: ['移除助教', 'Remove an assistant'],
    description:
      'Take an assistant out of a course. They lose access at once; what they did stays. Only teachers of the course may do this.',
    input: () => z.object({ course_id: courseId, user_id: uuid('Id of the assistant, from list_staff.') }),
    effect: 'publish',
    untrusted: true,
    async confirm({ course_id, user_id }, api) {
      const [course, found] = await Promise.all([courseName(api, course_id), staffMember(api, course_id, user_id, 'assistant')]);
      return {
        course,
        remove: pick(found, 'user_id', 'display_name', 'level'),
        note: `They lose access to the course at once. ${UNDO}`,
      };
    },
    async run({ course_id, user_id }, api) {
      await api.delete(`/courses/${course_id}/tas/${user_id}`);
      return { removed: true };
    },
  }),
  defineTool('teacher:roster', 'add_co_teacher', {
    title: ['新增共同教師', 'Add a co-teacher'],
    description:
      'Make someone who has a teacher account a teacher of a course too, by e-mail address. They may do almost everything the user may. An assistant becomes a teacher. Only teachers of the course may do this.',
    input: () => z.object({ course_id: courseId, email }),
    effect: 'publish',
    async confirm({ course_id, email: address }, api) {
      return {
        course: await courseName(api, course_id),
        new_teacher: { email: address },
        note: `They may change everything in the course, its students and grades. ${UNDO} If they are an assistant now, it cannot be taken back.`,
      };
    },
    async run({ course_id, email: address }, api) {
      const made = await api.post(`/courses/${course_id}/teachers`, { email: address });
      return { ...pick(made.teacher, 'user_id', 'display_name', 'level'), ...pick(made, 'already_member') };
    },
  }),
  defineTool('teacher:roster', 'remove_co_teacher', {
    title: ['移除共同教師', 'Remove a co-teacher'],
    description:
      'Take a co-teacher out of a course. They lose access at once; what they did stays. Only the teacher who runs the course may do this, and nobody can remove that teacher.',
    input: () => z.object({ course_id: courseId, user_id: uuid('Id of the teacher, from list_staff.') }),
    effect: 'publish',
    untrusted: true,
    async confirm({ course_id, user_id }, api) {
      const [course, found] = await Promise.all([courseName(api, course_id), staffMember(api, course_id, user_id, 'teacher')]);
      return {
        course,
        remove: pick(found, 'user_id', 'display_name', 'level'),
        note: `They lose access to the course at once. ${UNDO}`,
      };
    },
    async run({ course_id, user_id }, api) {
      await api.delete(`/courses/${course_id}/teachers/${user_id}`);
      return { removed: true };
    },
  }),
  defineTool('teacher:roster', 'get_join_code', {
    title: ['加入代碼', 'Join code'],
    description: 'Get the code with which students join a course by themselves, and whether it is on. Whoever has the code can join.',
    input: () => z.object({ course_id: courseId }),
    run: async ({ course_id }, api) => joinCode(await api.get(`/courses/${course_id}`)),
  }),
  defineTool('teacher:roster', 'create_join_code', {
    title: ['產生加入代碼', 'New join code'],
    description: 'Turn joining by code on, with a new code. A code that was on stops working for good.',
    input: () => z.object({ course_id: courseId }),
    effect: 'change',
    async confirm({ course_id }, api) {
      const course = await api.get(`/courses/${course_id}`);
      const now = joinCode(course);
      return {
        course: course.title,
        now,
        note:
          now.join_code_enabled === true
            ? 'The code above stops working and a new one replaces it. The old one cannot be brought back.'
            : `Whoever has the new code can join the course. ${UNDO}`,
      };
    },
    run: async ({ course_id }, api) => joinCode(await api.post(`/courses/${course_id}/join-code`)),
  }),
  defineTool('teacher:roster', 'disable_join_code', {
    title: ['停用加入代碼', 'Turn the join code off'],
    description: 'Turn joining by code off. Members stay. The code is gone for good; turning it on again makes a new one.',
    input: () => z.object({ course_id: courseId }),
    effect: 'change',
    async confirm({ course_id }, api) {
      const course = await api.get(`/courses/${course_id}`);
      return {
        course: course.title,
        now: joinCode(course),
        note: 'Nobody can join with this code any more. It cannot be brought back, only replaced by a new one.',
      };
    },
    async run({ course_id }, api) {
      await api.delete(`/courses/${course_id}/join-code`);
      return { join_code_enabled: false };
    },
  }),
  defineTool('teacher:roster', 'get_roster_freeze', {
    title: ['名單凍結狀態', 'Roster freeze'],
    description: 'Get whether the roster of a course is frozen (no graded student can join or be added), since when, and earlier freezes.',
    input: () => z.object({ course_id: courseId }),
    untrusted: true,
    async run({ course_id }, api) {
      const { frozen, history } = await api.get(`/courses/${course_id}/roster-freeze`);
      return { frozen: frozen ? freeze(frozen) : null, history: rows(history).map(freeze) };
    },
  }),
  defineTool('teacher:roster', 'freeze_roster', {
    title: ['凍結名單', 'Freeze the roster'],
    description:
      'Fix the list of graded students, usually after the add/drop period. Afterwards only auditing students can join. Only teachers of the course may do this.',
    input: () => z.object({ course_id: courseId }),
    effect: 'change',
    async confirm({ course_id }, api) {
      const [{ frozen }, course] = await together(api.get(`/courses/${course_id}/roster-freeze`), courseName(api, course_id));
      if (frozen) throw new ToolError('The roster is frozen already.', 409);
      return { course, note: `From now on no graded student can join or be added. ${UNDO}` };
    },
    run: async ({ course_id }, api) => ({ frozen: freeze((await api.post(`/courses/${course_id}/roster-freeze`)).frozen) }),
  }),
  defineTool('teacher:roster', 'unfreeze_roster', {
    title: ['解除名單凍結', 'Unfreeze the roster'],
    description: 'Let graded students join and be added again. Only teachers of the course may do this.',
    input: () => z.object({ course_id: courseId }),
    effect: 'change',
    async confirm({ course_id }, api) {
      const [{ frozen }, course] = await together(api.get(`/courses/${course_id}/roster-freeze`), courseName(api, course_id));
      return {
        course,
        frozen: freeze(frozen),
        note: `Graded students can join again. Taking it back freezes the roster as it is by then. ${UNDO}`,
      };
    },
    async run({ course_id }, api) {
      await api.delete(`/courses/${course_id}/roster-freeze`);
      return { frozen: null };
    },
  }),
  defineTool('teacher:roster', 'list_groups', {
    title: ['分組', 'Groups'],
    description: 'List the groups of a course with their members, and the students who are in none.',
    input: () => z.object({ course_id: courseId, ...paging }),
    untrusted: true,
    async run({ course_id, ...page }, api) {
      const { groups, ungrouped } = await groupsOf(api, course_id);
      return localPage(groups, page, inGroup, page.cursor === undefined ? { ungrouped: ungrouped.map(person) } : {});
    },
  }),
  defineTool('teacher:roster', 'create_group', {
    title: ['新增分組', 'Create a group'],
    description: 'Create one group, with members if given. A student is in one group at most: those named leave the one they are in.',
    input: () =>
      z.object({
        course_id: courseId,
        name: z.string().trim().min(1).max(30).optional().describe('Omit for the next number.'),
        user_ids: z.array(userId).max(1000).default([]),
      }),
    effect: 'change',
    untrusted: true,
    async confirm({ course_id, name, user_ids }, api) {
      const [all, course] = await together(groupsOf(api, course_id), courseName(api, course_id));
      return {
        course,
        name: name ?? 'the next number',
        members: moving(all, user_ids),
        note: noticed(all),
      };
    },
    run: async ({ course_id, name, user_ids }, api) =>
      inGroup(await api.post(`/courses/${course_id}/groups`, { user_ids, ...(name === undefined ? {} : { name }) })),
  }),
  defineTool('teacher:roster', 'create_random_groups', {
    title: ['自動分組', 'Create random groups'],
    description:
      'Divide all students of a course at random into a number of groups of about the same size. All present groups are replaced.',
    input: () => z.object({ course_id: courseId, group_count: z.number().int().min(1).max(100) }),
    effect: 'change',
    untrusted: true,
    async confirm({ course_id, group_count }, api) {
      const [all, course] = await together(groupsOf(api, course_id), courseName(api, course_id));
      return {
        course,
        new_groups: group_count,
        students: classSize(all),
        replaces: all.groups.map(inGroup),
        note: noticed(all),
      };
    },
    run: async ({ course_id, group_count }, api) => ({
      groups: rows((await api.post(`/courses/${course_id}/groups/auto`, { group_count })).groups).map(inGroup),
    }),
  }),
  defineTool('teacher:roster', 'rename_group', {
    title: ['重新命名分組', 'Rename a group'],
    description: 'Give a group another name. Its members see it.',
    input: () => z.object({ course_id: courseId, group_id: groupId, name: z.string().trim().min(1).max(30) }),
    effect: 'change',
    untrusted: true,
    async confirm({ course_id, group_id, name }, api) {
      const [course, all] = await Promise.all([courseName(api, course_id), group(api, course_id, group_id)]);
      return { course, name_now: all.found.name, new_name: name, note: noticed(all) };
    },
    run: async ({ group_id, name }, api) => pick(await api.patch(`/groups/${group_id}`, { name }), 'id', 'name'),
  }),
  defineTool('teacher:roster', 'set_group_members', {
    title: ['設定組員', 'Set the members of a group'],
    description:
      'Replace the members of a group. Name everyone who is to be in it: those left out are in no group afterwards, those in another group leave it.',
    input: () => z.object({ course_id: courseId, group_id: groupId, user_ids: z.array(userId).max(1000) }),
    effect: 'change',
    untrusted: true,
    async confirm({ course_id, group_id, user_ids }, api) {
      const [course, all] = await Promise.all([courseName(api, course_id), group(api, course_id, group_id)]);
      return {
        course,
        group: all.found.name,
        members: moving(all, user_ids),
        leaving: rows(all.found.members)
          .filter((m) => !user_ids.includes(String(m.user_id)))
          .map(person),
        note: noticed(all),
      };
    },
    run: async ({ group_id, user_ids }, api) => inGroup(await api.put(`/groups/${group_id}/members`, { user_ids })),
  }),
  defineTool('teacher:roster', 'delete_group', {
    title: ['刪除分組', 'Delete a group'],
    description: 'Delete one group. Its members stay in the course without a group.',
    input: () => z.object({ course_id: courseId, group_id: groupId }),
    effect: 'change',
    untrusted: true,
    async confirm({ course_id, group_id }, api) {
      const [course, all] = await Promise.all([courseName(api, course_id), group(api, course_id, group_id)]);
      return { course, delete: inGroup(all.found), note: noticed(all) };
    },
    async run({ group_id }, api) {
      await api.delete(`/groups/${group_id}`);
      return { deleted: true };
    },
  }),
  defineTool('teacher:roster', 'delete_all_groups', {
    title: ['解散所有分組', 'Delete all groups'],
    description: 'Delete every group of a course. The students stay in the course without a group.',
    input: () => z.object({ course_id: courseId }),
    effect: 'change',
    untrusted: true,
    async confirm({ course_id }, api) {
      const [all, course] = await together(groupsOf(api, course_id), courseName(api, course_id));
      return {
        course,
        delete: all.groups.map(inGroup),
        count: all.groups.length,
        note: noticed(all),
      };
    },
    async run({ course_id }, api) {
      await api.delete(`/courses/${course_id}/groups`);
      return { deleted: true };
    },
  }),
];
