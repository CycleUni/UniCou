/**
 * What an id stands for, in the words a confirmation uses. Texts here were written by other people. A lookup that fails never stops
 * the question: the id stands in its place and says so.
 */
import { Computing, ToolError, type ToolApi } from './api';
import { rows, start, type Row } from './shape';

/** How many of a list a confirmation names; the question has room for 2000 characters. */
export const SHOWN = 10;
const LENGTH = 80;
/** Pages of 100 rows. */
const PAGES = 50;

/** For a name only: unlike `ifReadable`, a failure of any kind leaves the question to be asked without it. */
export async function tryRead<T>(read: () => Promise<T>): Promise<T | undefined> {
  try {
    return await read();
  } catch (error) {
    if (error instanceof ToolError || error instanceof Computing) return undefined;
    throw error;
  }
}

export const unread = (id: string, what = 'name'): string => `id ${id} (${what} could not be read)`;

/** On one line, so that a title cannot pass for a line of the question. */
export const oneLine = (text: unknown): string => (typeof text === 'string' ? text.replace(/[\s\u0085]+/g, ' ').trim() : '');
export const short = (text: unknown): string => String(start(oneLine(text), LENGTH));

/** The first of them, and how many are left. */
export const firstFew = <T>(items: readonly T[], show: (item: T) => unknown): unknown[] => [
  ...items.slice(0, SHOWN).map(show),
  ...(items.length > SHOWN ? [`and ${items.length - SHOWN} more`] : []),
];

export async function courseName(api: ToolApi, id: string): Promise<string> {
  const found = await tryRead(() => api.get(`/courses/${id}`));
  return oneLine(found?.title) || unread(id);
}

/** A list the API pages, until `enough`. `complete`: all of it was read, so what is not in it does not exist. */
export async function readList(api: ToolApi, path: string, enough: (all: Row[]) => boolean): Promise<{ found: Row[]; complete: boolean }> {
  const found: Row[] = [];
  let cursor: string | undefined;
  for (let i = 0; i < PAGES && !enough(found); i++) {
    const body = await tryRead(() => api.get(path, { cursor, limit: 100 }));
    if (body === undefined) break;
    found.push(...rows(body.results));
    if (typeof body.next_cursor !== 'string') return { found, complete: true };
    cursor = body.next_cursor;
  }
  return { found, complete: false };
}
