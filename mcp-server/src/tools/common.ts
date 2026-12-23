/** Shapes that the student and the teacher server share. */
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
