/** One call of a tool that takes several requests. */
import { ToolError, type Query, type ToolApi } from './api';
import { rows, type Row } from './shape';

const PAGE = 100;
/**
 * How many people one call takes. Each is a request of its own with reads before and after it, and all of them share the CPU time of
 * one request to the Worker (docs/11 §6).
 */
export const PEOPLE = 10;
/** More than the largest course. */
const PAGES = 50;

/**
 * Reads that need nothing from each other, sent at once: one after the other, each would wait for its own trip to the database. When
 * several fail, the first one named is what is told.
 */
export async function together<const T extends readonly Promise<unknown>[]>(
  ...reads: T
): Promise<{ -readonly [K in keyof T]: Awaited<T[K]> }> {
  const settled = await Promise.allSettled(reads);
  const failed = settled.find((r) => r.status === 'rejected');
  if (failed) throw failed.reason;
  return settled.map((r) => (r as PromiseFulfilledResult<unknown>).value) as { -readonly [K in keyof T]: Awaited<T[K]> };
}

/** All rows of a list the API pages. */
export async function everyPage(api: ToolApi, path: string, query: Query = {}): Promise<Row[]> {
  const all: Row[] = [];
  let cursor: string | undefined;
  for (let i = 0; i < PAGES; i++) {
    const body = await api.get(path, { ...query, cursor, limit: PAGE });
    all.push(...rows(body.results));
    if (typeof body.next_cursor !== 'string') break;
    cursor = body.next_cursor;
  }
  return all;
}

/**
 * One after the other, so that each is a change of its own that can be taken back. One that is refused does not stop the rest, but a
 * lost connection or a rate limit does; what was not tried is named, to be sent again.
 */
export async function oneByOne<T>(items: readonly T[], name: (item: T) => Row, act: (item: T) => Promise<Row>): Promise<Row> {
  const done: Row[] = [];
  const failed: Row[] = [];
  for (const [i, item] of items.entries()) {
    try {
      done.push({ ...name(item), ...(await act(item)) });
    } catch (e) {
      // What was done before it has to be told, whatever went wrong.
      if (!(e instanceof ToolError) && done.length === 0) throw e;
      failed.push({ ...name(item), error: e instanceof ToolError ? e.message : 'UniCou had a problem.' });
      const refused =
        e instanceof ToolError && typeof e.status === 'number' && e.status >= 400 && e.status < 500 && e.status !== 401 && e.status !== 429;
      if (!refused) return { done, failed, not_tried: items.slice(i + 1).map(name) };
    }
  }
  if (done.length === 0 && failed.length === 1) throw new ToolError(String(failed[0]?.error), 409);
  return { done, ...(failed.length > 0 ? { failed } : {}) };
}
