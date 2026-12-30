/** One request to this API from inside it, as a person: the MCP gateway's calls, and what goes with recording and taking back a change. */
import { API_PREFIX, app } from '../app';
import type { Env } from '../env';
import { signJwt } from '../lib/jwt';
import type { AccessExtra } from '../middleware/auth';
import { IDEMPOTENCY_HEADER } from '../middleware/idempotency';
import type { ChangeRequest, Row } from './rules/types';

const INTERNAL_ORIGIN = 'https://mcp.unicou.internal';
export const MCP_USER_AGENT = 'UniCou-MCP';
export const INTERNAL_RECORD_HEADER = 'X-UniCou-Internal-Record';
const TOKEN_TTL_SECONDS = 60;

/** True only for the MCP change-recorder's own internal reads (never honored on external requests). */
export function isInternalRecord(req: Request): boolean {
  try {
    return req.headers.get(INTERNAL_RECORD_HEADER) === '1' && new URL(req.url).origin === INTERNAL_ORIGIN;
  } catch {
    return false;
  }
}

export interface Caller {
  env: Env;
  ctx: ExecutionContext;
  userId: string;
  /** Of the connection or session it is done for; with `mcp`, only what those scopes allow gets through. */
  session: AccessExtra;
  clientIp?: string | undefined;
}

export async function callApi(
  by: Caller,
  { method, path, body }: ChangeRequest,
  more: { query?: Record<string, string>; idempotencyKey?: string | undefined; internalRecord?: boolean } = {},
): Promise<Response> {
  const token = await signJwt(by.env.SECRET_KEY, 'access', by.userId, by.session, { ttlSeconds: TOKEN_TTL_SECONDS });
  const url = new URL(`${INTERNAL_ORIGIN}${API_PREFIX}${path}`);
  url.search = new URLSearchParams(more.query ?? {}).toString();
  return app.fetch(
    new Request(url, {
      method,
      headers: {
        Authorization: `Bearer ${token}`,
        'User-Agent': MCP_USER_AGENT,
        ...(more.internalRecord ? { [INTERNAL_RECORD_HEADER]: '1' } : {}),
        ...(by.clientIp === undefined ? {} : { 'CF-Connecting-IP': by.clientIp }),
        ...(more.idempotencyKey === undefined ? {} : { [IDEMPOTENCY_HEADER]: more.idempotencyKey }),
        ...(body === undefined ? {} : { 'Content-Type': 'application/json' }),
      },
      ...(body === undefined ? {} : { body: JSON.stringify(body) }),
    }),
    by.env,
    by.ctx,
  );
}

/** What a GET answers, or null when it is refused or not there. */
export async function readApi(by: Caller, path: string, internalRecord = false): Promise<Row | null> {
  const res = await callApi(by, { method: 'GET', path }, { internalRecord });
  if (!res.ok) {
    await res.body?.cancel();
    return null;
  }
  return res.json<Row>();
}
