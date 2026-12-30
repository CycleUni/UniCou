import * as z from 'zod';
import { ToolError, type ToolApi } from './api';
import { defineTool, empty, uuid, type Tool } from './define';
import { pick, row, rows, WEEKDAYS, type Row } from './shape';

/** GET /me/timetable has the table with where it comes from: `{ periods: { periods, source }, entries }`. */
const periodsOf = (timetable: Row): Row[] => rows(row(timetable.periods).periods);
const entry = (e: unknown): Row =>
  pick(e, 'id', 'title', 'teacher', 'weekday', 'start_time', 'end_time', 'from_label', 'to_label', 'location');

const label = (what: string) => z.string().trim().min(1).max(20).describe(what);
const fields = {
  title: z.string().trim().min(1).max(100).describe('Name of the class.'),
  weekday: z.enum(WEEKDAYS),
  from_period: label('Label of the first period, from periods of get_my_timetable.'),
  to_period: label('Label of the last period.'),
  location: z.string().trim().max(50).describe('Room. An empty string removes it.'),
  teacher: z.string().trim().max(50).describe('An empty string removes it.'),
};
const entryId = uuid('Class id, from get_my_timetable.');

function periodIndex(timetable: Row, name: string): number {
  const labels = periodsOf(timetable).map((p) => String(p.label));
  const at = labels.indexOf(name);
  if (at < 0) throw new ToolError(`There is no period "${name}". The periods are: ${labels.join(', ')}.`, 400);
  return at;
}

async function find(api: ToolApi, id: string): Promise<{ timetable: Row; found: Row }> {
  const timetable = await api.get('/me/timetable');
  const found = rows(timetable.entries).find((e) => e.id === id);
  if (found === undefined) throw new ToolError('There is no such class on the timetable. Check the id with get_my_timetable.', 404);
  return { timetable, found };
}

/** The classes someone added to their own timetable. Reading them comes with either course role, changing them is a scope of its own. */
export const timetableTools: Tool[] = [
  defineTool(['me:timetable', 'student:read', 'teacher:read'], 'get_my_timetable', {
    title: ['我的課表', 'My timetable'],
    description:
      "Get the classes the user added to their timetable by hand (courses that are not in UniCou). Meeting times of UniCou courses are in list_my_courses; combine both for a full week. periods is the user's own table of class periods.",
    input: () => empty,
    async run(_args, api) {
      const body = await api.get('/me/timetable');
      return { entries: rows(body.entries).map(entry), periods: periodsOf(body).map((p) => pick(p, 'label', 'start_time', 'end_time')) };
    },
  }),
  defineTool('me:timetable', 'add_timetable_class', {
    title: ['新增課程到課表', 'Add a class to the timetable'],
    description:
      "Add one weekly class that is not in UniCou to the user's own timetable. Courses in UniCou are on it already. It takes whole periods: get their labels from get_my_timetable and pick those that cover the hours. Refused when it overlaps a class added before.",
    input: () =>
      z.object({
        ...fields,
        to_period: fields.to_period.optional().describe('Label of the last period. Omit for a single period.'),
        location: fields.location.optional(),
        teacher: fields.teacher.optional(),
      }),
    effect: 'create',
    async run({ title, weekday, from_period, to_period = from_period, location, teacher }, api) {
      const timetable = await api.get('/me/timetable');
      const made = await api.post('/me/timetable/entries', {
        title,
        weekday: WEEKDAYS.indexOf(weekday),
        period_from: periodIndex(timetable, from_period),
        period_to: periodIndex(timetable, to_period),
        location: location ?? null,
        teacher: teacher ?? null,
      });
      return entry(made);
    },
  }),
  defineTool('me:timetable', 'update_timetable_class', {
    title: ['修改課表上的課', 'Change a class on the timetable'],
    description:
      'Change one class the user added to their timetable. Only the given fields change. The version before is kept for 30 days (list_timetable_history).',
    input: () => z.object({ id: entryId, ...z.object(fields).partial().shape }),
    effect: 'change',
    async run({ id, title, weekday, from_period, to_period, location, teacher }, api) {
      const { timetable, found } = await find(api, id);
      const changed = await api.put(`/me/timetable/entries/${id}`, {
        title: title ?? found.title,
        weekday: weekday === undefined ? found.weekday : WEEKDAYS.indexOf(weekday),
        period_from: from_period === undefined ? found.period_from : periodIndex(timetable, from_period),
        period_to: to_period === undefined ? found.period_to : periodIndex(timetable, to_period),
        location: location ?? found.location,
        teacher: teacher ?? found.teacher,
      });
      return entry(changed);
    },
  }),
  defineTool('me:timetable', 'delete_timetable_class', {
    title: ['刪除課表上的課', 'Delete a class from the timetable'],
    description:
      'Delete one class the user added to their timetable. It can be put back for 30 days (list_timetable_history, restore_timetable_class).',
    input: () => z.object({ id: entryId }),
    effect: 'change',
    async run({ id }, api) {
      const { found } = await find(api, id);
      await api.delete(`/me/timetable/entries/${id}`);
      return { deleted: entry(found), note: 'It can be put back for 30 days.' };
    },
  }),
  defineTool('me:timetable', 'list_timetable_history', {
    title: ['課表的修改與刪除紀錄', 'Edited and deleted classes'],
    description:
      'List what was edited or deleted on the timetable in the last 30 days, newest first: each version as it was before, to be put back with restore_timetable_class.',
    input: () => empty,
    async run(_args, api) {
      const { versions } = await api.get('/me/timetable/history');
      const version = (v: Row) => ({ ...entry(v), ...pick(v, 'action', 'removed_at'), restorable_until_at: v.restorable_until });
      return { versions: rows(versions).map(version) };
    },
  }),
  defineTool('me:timetable', 'restore_timetable_class', {
    title: ['還原課表上的課', 'Put a class back'],
    description:
      'Put back one version from list_timetable_history: a deleted class returns, an edited one gets its former content. Refused when another class is at that time now.',
    input: () => z.object({ id: uuid('Version id, from list_timetable_history.') }),
    effect: 'change',
    run: async ({ id }, api) => entry(await api.post(`/me/timetable/history/${id}/restore`)),
  }),
];
