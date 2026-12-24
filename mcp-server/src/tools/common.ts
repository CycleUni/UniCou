/** Shapes that several tool files share. */
import { pick, row, rows, type Row } from './shape';

const meetings = (value: unknown) =>
  rows(value).map((m) => pick(m, 'weekday', 'start_time', 'end_time', 'from_label', 'to_label', 'location'));

/** Never the join code: whoever has it can enter the course. */
export const course = (c: Row): Row => ({
  ...pick(
    c,
    'id',
    'title',
    'semester',
    'role',
    'owner_name',
    'starts_at',
    'ends_at',
    'archived_at',
    'description',
    'student_count',
    'is_sample',
  ),
  ...(c.meetings ? { meetings: meetings(c.meetings) } : {}),
});

export const attachments = (value: unknown) => rows(value).map((a) => pick(a, 'name', 'content_type'));

export const announcement = (a: Row): Row => ({
  ...pick(a, 'id', 'title', 'body', 'published_at', 'updated_at', 'edited', 'is_read'),
  author: row(a.author).display_name ?? null,
  attachments: attachments(a.attachments),
});

export const person = (p: Row): Row => pick(p, 'user_id', 'display_name', 'student_no', 'seat_no');

/** For a preview: who among `all` shares a name with somebody in `chosen`, so that the wrong one is not changed unnoticed. */
export function namesakes(chosen: readonly Row[], all: readonly Row[]): Row {
  const ids = new Set(chosen.map((p) => p.user_id));
  const names = new Set(chosen.map((p) => p.display_name));
  const others = all.filter((p) => names.has(p.display_name) && !ids.has(p.user_id));
  if (others.length === 0) return {};
  return {
    same_name: {
      warning: 'Not included, but with the same name. Make sure the right student is meant.',
      students: others.slice(0, 10).map(person),
    },
  };
}
