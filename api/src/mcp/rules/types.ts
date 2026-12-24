/** One call an AI tool may make, and what is written down about it when it changes something (docs/11-mcp-server.md §4, §8). */
import type { McpMethod, McpScope } from '../contract';

export type Row = Record<string, unknown>;

/** What can be changed: the app names it and knows on which page to say so. */
export const MCP_TARGETS = [
  ...(['timetable', 'profile', 'notifications', 'periods', 'friend', 'block', 'calendar', 'question_set', 'review', 'study_plan'] as const),
  ...(['submission', 'membership', 'announcement', 'discussion', 'message'] as const),
  ...(['course', 'folder', 'activity', 'assignment', 'group', 'member', 'staff', 'roster'] as const),
  ...(['live', 'attendance', 'schedule', 'grade', 'grade_scheme', 'alert'] as const),
  ...(['admin_user', 'admin_teacher', 'admin_course', 'admin_school', 'admin_report', 'admin_notice', 'admin_periods'] as const),
] as const;
export type McpTarget = (typeof MCP_TARGETS)[number];

/** A request to this API, without the prefix. */
export interface ChangeRequest {
  method: McpMethod;
  path: string;
  body?: Row;
}

/** Where the thing is read: `path`, then `list` (a key of the answer holding rows; the one whose `key` is `id`), or the answer itself. */
export interface ChangeCheck {
  path: string;
  list?: string;
  key?: string;
  id?: string;
}

export interface Change {
  /** The UUIDs of the path, in order. */
  ids: readonly string[];
  /** The course the path names or leads to, unless the rule gives it with `course`. */
  course: string | null;
  /** The recorded fields before (null: it was not there) and after (null: it is gone). */
  before: Row | null;
  after: Row | null;
  /** The body that was sent, and the answer. */
  sent: Row;
  answer: Row;
  /** Reads something else that taking it back needs, e.g. the id under which a deleted thing is kept. */
  read: (path: string) => Promise<Row>;
}

export interface McpWrite {
  target: McpTarget;
  action: 'create' | 'edit' | 'delete';
  /** The fields shown as before → after and compared before taking it back. */
  fields: readonly string[];
  /**
   * How to read it. `{1}`, `{2}` stand for the ids of the path, `{course}` for its course, `{new}` for the id in the answer of a
   * create. Without it, a create is recorded from its answer and an edit from what was sent, and neither can say what was there before.
   */
  read?: ChangeCheck;
  /** The id of what a create made, when the answer does not have it as `id`; null: it made nothing, and nothing is written down. */
  made?: (answer: Row) => string | null;
  /** The course it belongs to: `{1}` of a path under /courses unless given; null for something of the person's own. */
  course?: (c: Change) => string | null | Promise<string | null>;
  /** What to call it in the notice, from the fields after (or before). Default: the field `title`. */
  title?: (fields: Row, c: Change) => string;
  /** The request that takes it back; null or absent when there is none (a notification that went out). */
  undo?: (c: Change) => ChangeRequest | null | Promise<ChangeRequest | null>;
}

export interface McpCall {
  scopes: readonly McpScope[];
  method: McpMethod;
  /** `{id}` stands for one UUID. */
  path: string;
  /** The body as it may be written, or null when it may not be. */
  body?: (body: Row) => Row | null;
  /** Required of every call that changes something; `null` for one that leaves nothing to show (marking as read). */
  write?: McpWrite | null;
}

/** Only these fields of a row; a missing one is null, so that before and after compare. */
export const only = (row: Row, fields: readonly string[]): Row => Object.fromEntries(fields.map((f) => [f, row[f] ?? null]));

/** Reads that need nothing else. */
export const reads = (scopes: McpScope | readonly McpScope[], ...paths: string[]): McpCall[] =>
  paths.map((path) => ({ scopes: typeof scopes === 'string' ? [scopes] : scopes, method: 'GET', path }));
