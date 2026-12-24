/** One call of a tool that takes several requests. */
import { ToolError, type Query, type ToolApi } from './api';
import { rows, type Row } from './shape';

const PAGE = 100;
/** More than the largest course. */
const PAGES = 50;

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
      if (!(e instanceof ToolError)) throw e;
      failed.push({ ...name(item), error: e.message });
      const refused = typeof e.status === 'number' && e.status >= 400 && e.status < 500 && e.status !== 401 && e.status !== 429;
      if (!refused) return { done, failed, not_tried: items.slice(i + 1).map(name) };
    }
  }
  if (done.length === 0 && failed.length === 1) throw new ToolError(String(failed[0]?.error), 409);
  return { done, ...(failed.length > 0 ? { failed } : {}) };
}
