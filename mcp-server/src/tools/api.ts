import type { McpErrorCode, McpGatewayRpc, McpMethod } from '../../../api/src/mcp/contract';
import type { Person } from './person';
import { ask } from '../gateway';
import { fitting, row, rows, type Row } from './shape';

/** A failure to show the model, in words it can act on. */
export class ToolError extends Error {
  readonly status: number | string;
  constructor(message: string, status: number | string) {
    super(message);
    this.status = status;
  }
}

/**
 * A name for a confirmation, where this connection may read it: undefined when it may not or there is nothing to read, and the
 * confirmation shows the id instead.
 */
export async function ifReadable<T>(read: () => Promise<T>): Promise<T | undefined> {
  try {
    return await read();
  } catch (error) {
    if (error instanceof ToolError && [403, 404, 'forbidden'].includes(error.status)) return undefined;
    throw error;
  }
}

/** Not a failure: the API computes statistics of large courses in the background. The caller says to come back. */
export class Computing extends Error {
  static readonly note = 'UniCou is still computing this. Call the tool again in 5 seconds.';
}

export type Query = Record<string, string | number | boolean | undefined>;
export interface PageArgs {
  cursor?: string | undefined;
  limit: number;
}

/** What a tool may do: read and create through the API. Permission is the API's to decide. */
export interface ToolApi {
  /** The site's address: what an upload address of the API is relative to. */
  origin: string;
  /** The scopes of the token, for answers that hold more than the tool's own scope covers. */
  scopes: readonly string[];
  get(path: string, query?: Query): Promise<Row>;
  /** With an idempotency key of its own, unless a later call has to continue this one: then `key` (a UUID) is the same for both. */
  post(path: string, body?: Row, key?: string): Promise<Row>;
  put(path: string, body?: Row): Promise<Row>;
  patch(path: string, body: Row): Promise<Row>;
  delete(path: string): Promise<Row>;
  /** Set when the app can ask the person itself; then a model's confirm code counts for nothing. */
  person?: Person | undefined;
  /** A short code only this connection can get for this text (define.ts, confirmed). */
  seal(text: string): Promise<string>;
}

const CONNECTION: Record<McpErrorCode, string> = {
  disabled: 'UniCou has switched off connections from AI apps.',
  invalid_code: 'The connection to UniCou is not valid. Ask the user to reconnect.',
  role_not_allowed: 'The account no longer has the role this connection was made for. Ask the user to reconnect.',
  terms_required: 'The user has to open https://unicou.app and accept the terms first.',
  passkey_required: 'The user has to reconnect and sign in with a passkey.',
  account_disabled: 'This UniCou account is disabled.',
  revoked: 'The connection to UniCou has ended. Ask the user to reconnect.',
  forbidden: 'This connection does not allow that. The user can reconnect and allow more.',
  unavailable: 'UniCou is temporarily unavailable. Try again in a minute.',
};

/** Refusals worth explaining; the API's codes are the same ones the App translates. */
const REASONS: Record<string, string> = {
  'auth.errRecentSignInRequired':
    'UniCou asks for a recent sign-in for this. The user can reconnect UniCou in the AI app and try again within 15 minutes, or do it in UniCou.',
  'grades.errHidden': 'The teacher has not made grades visible to students in this course.',
  'courses.errHistoryDisabled': 'The teacher has not made past records visible to students in this course.',
  'qset.errStorageFull': 'The question sets of this account are full. The user can delete some in UniCou.',
  'review.errTooManyExams': 'The study plan already holds the maximum number of exams. The user can remove old ones in UniCou.',
};

/** API error codes are short dotted names. Anything else is not ours to repeat. */
const codeOf = (value: unknown): string => (typeof value === 'string' && /^[\w.]{1,80}$/.test(value) ? value : '');

export function failure(status: number, body: unknown): ToolError {
  const error = row(row(body).error);
  const code = codeOf(error.code);
  const because = code ? ` (${code})` : '';
  const known = REASONS[code];
  if (known) return new ToolError(known, status);
  if (status === 400 || status === 422) {
    const fields = Object.entries(row(error.fields))
      .slice(0, 10)
      .map(([path, why]) => `${path.slice(0, 80)}: ${codeOf(why).split('.').pop() || 'not accepted'}`);
    return new ToolError(
      `UniCou did not accept the input${because}. ${fields.length ? `Fix these fields and try again: ${fields.join('; ')}.` : 'Check the arguments.'}`,
      status,
    );
  }
  if (status === 401) return new ToolError(CONNECTION.revoked, status);
  if (status === 403) return new ToolError(`This account is not allowed to do that here${because}. Do not retry.`, status);
  if (status === 404) return new ToolError('Not found, or this account cannot see it. Check the id with one of the list tools.', status);
  if (code === 'common.errLimitReached')
    return new ToolError(`A limit of UniCou is reached: ${codeOf(error.what)} (at most ${Number(error.max)}). Tell the user.`, status);
  if (status === 409) return new ToolError(`Not possible in the current state${because}.`, status);
  if (status === 413) {
    const max = Number(error.max_bytes);
    return new ToolError(
      max === 0
        ? 'No room: too many uploads are still open, or the storage for files is full. Send the files you already have tickets for; tickets never used stop counting after a day.'
        : `Too large${max > 0 ? `: at most ${max} bytes fit here` : ''}. Send fewer questions, or a smaller file.`,
      status,
    );
  }
  if (status === 429) return new ToolError('Too many requests. Wait a minute before trying again.', status);
  if (status >= 500) return new ToolError('UniCou had a problem. Try again in a minute.', status);
  return new ToolError(`UniCou refused the request${because}.`, status);
}

export function apiFor(
  gateway: McpGatewayRpc,
  ticket: string,
  scopes: readonly string[],
  clientIp: string | undefined,
  origin: string,
  /** Resolves to whether the connection may still be used. Reads do not wait for it (mcp.ts throws them away); a change does. */
  allowed: Promise<boolean>,
): ToolApi {
  const call = async (method: McpMethod, path: string, extra: { query?: Record<string, string>; body?: Row; idempotencyKey?: string }) => {
    if (method !== 'GET' && !(await allowed)) throw new ToolError(CONNECTION.revoked, 'revoked');
    const answer = await ask(gateway.call(ticket, { scopes: [...scopes], method, path, clientIp, ...extra }));
    if (!answer.ok) throw new ToolError(CONNECTION[answer.code], answer.code);
    const { status, body } = answer.data;
    if (status === 202) throw new Computing();
    if (status < 200 || status > 299) throw failure(status, body);
    return row(body);
  };
  return {
    origin,
    scopes,
    get(path, query = {}) {
      const set = Object.entries(query).filter(([, v]) => v !== undefined);
      return call('GET', path, set.length ? { query: Object.fromEntries(set.map(([k, v]) => [k, String(v)])) } : {});
    },
    post: (path, body, key = crypto.randomUUID()) => call('POST', path, { ...(body === undefined ? {} : { body }), idempotencyKey: key }),
    put: (path, body) => call('PUT', path, body === undefined ? {} : { body }),
    patch: (path, body) => call('PATCH', path, { body }),
    delete: (path) => call('DELETE', path, {}),
    async seal(text) {
      const digest = await crypto.subtle.digest('SHA-256', new TextEncoder().encode(`${ticket}\n${text}`));
      return [...new Uint8Array(digest).slice(0, 8)].map((b) => b.toString(16).padStart(2, '0')).join('');
    },
  };
}

/**
 * The same API, reading each address only once until something is changed. For a call that shows what it is about to do and then does
 * it: both halves start from the same reads, and the second must act on what the first one showed.
 */
export function readingOnce(api: ToolApi): ToolApi {
  const known = new Map<string, Promise<Row>>();
  const changed =
    <A extends unknown[]>(send: (...args: A) => Promise<Row>) =>
    async (...args: A): Promise<Row> => {
      try {
        return await send(...args);
      } finally {
        known.clear();
      }
    };
  return {
    ...api,
    get(path, query) {
      const key = JSON.stringify([path, query ?? {}]);
      const found = known.get(key) ?? api.get(path, query);
      known.set(key, found);
      return found;
    },
    post: changed((...args: Parameters<ToolApi['post']>) => api.post(...args)),
    put: changed((...args: Parameters<ToolApi['put']>) => api.put(...args)),
    patch: changed((...args: Parameters<ToolApi['patch']>) => api.patch(...args)),
    delete: changed((...args: Parameters<ToolApi['delete']>) => api.delete(...args)),
  };
}

/**
 * One page of a list the API pages, below `header` (other fields of the same answer). When it is too big to return, it is asked
 * for again with as many rows as fit, so that `next_cursor` continues after the last row the model really got.
 */
export async function apiPage(
  api: ToolApi,
  path: string,
  { cursor, limit }: PageArgs,
  query: Query,
  map: (item: Row) => Row,
  header: (body: Row) => Row = () => ({}),
): Promise<Row> {
  let ask = limit;
  for (;;) {
    const body = await api.get(path, { ...query, cursor, limit: ask });
    const top = header(body);
    const results = rows(body.results).map(map);
    const fits = fitting(results, top);
    if (fits >= results.length || fits >= ask) return { ...top, results, next_cursor: body.next_cursor ?? null };
    ask = fits;
  }
}

/** The same for lists the API returns whole: the cursor is a position. */
export function localPage(all: unknown, { cursor, limit }: PageArgs, map: (item: Row) => Row, header: Row = {}): Row {
  if (cursor !== undefined && !/^\d{1,6}$/.test(cursor)) throw new ToolError('Unknown cursor. Pass next_cursor as it was returned.', 400);
  const start = Number(cursor ?? 0);
  const items = rows(all);
  const page = items.slice(start, start + limit).map(map);
  const results = page.slice(0, fitting(page, header));
  const end = start + results.length;
  return { ...header, results, next_cursor: end < items.length ? String(end) : null, total: items.length };
}
