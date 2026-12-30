/**
 * The only door of the MCP server (../../../mcp-server) into this API (docs/11-mcp-server.md §2, §3; contract.ts). It opens and
 * checks connections, and makes calls by sending a request to the app itself, so permissions, validation, rate limits and audit stay
 * those of the routes. Both run in this Worker, but the MCP server is given only this object (site.ts), never the bindings.
 */
import * as z from 'zod';
import { withDb } from '../db';
import type { Env } from '../env';
import { readCappedText } from '../lib/body';
import { AppError, type ErrorCode } from '../lib/errors';
import { log } from '../lib/log';
import { captureError } from '../lib/sentry';
import { uuid } from '../schemas/common';
import { adminTwoStepRequired } from '../services/accounts/passkeys';
import { uniauthEnabled } from '../services/accounts/uniauth';
import { checkConnection, openConnection, renewConnection, signInForConsent } from './connections';
import { recorded } from './changes';
import {
  MCP_ALL_SCOPES,
  type McpCallInput,
  type McpCallOutput,
  type McpConnection,
  type McpErrorCode,
  type McpGatewayRpc,
  type McpIdentity,
  type McpOpenInput,
  type McpResult,
  type McpSignInInput,
} from './contract';
import { callApi, type Caller } from './internal';
import { mcpCallFor, mcpEnabled, mcpQueryAllowed, mcpScopesOf } from './scope';
import { readTicket, type Ticket } from './ticket';

/** What is read of an answer. The largest is a full question set (512 KB) with its practice results; the MCP server shows about 50 KB of it. */
const MAX_ANSWER_BYTES = 768 * 1024;

const clientIp = z.union([z.ipv4(), z.ipv6()]).optional();
const scopes = z.array(z.string().max(64)).min(1).max(MCP_ALL_SCOPES.length);
const signInInput = z.strictObject({
  code: z.string().min(1).max(512),
  codeVerifier: z.string().min(43).max(128),
  redirectUri: z.url().max(2048),
});
const openInput = z.strictObject({
  identity: z.string().max(4096),
  scopes,
  clientName: z.string().trim().max(200),
  clientIp,
});
const callInput = z.strictObject({
  scopes,
  method: z.enum(['GET', 'POST', 'PUT', 'PATCH', 'DELETE']),
  // The allowlist is anchored anyway; this keeps anything a URL parser could read differently away from it.
  path: z
    .string()
    .max(512)
    .regex(/^\/[^?#%\\\s]*$/)
    .refine((p) => !p.includes('..') && !p.includes('//')),
  query: z.record(z.string().max(64), z.string().max(1024)).optional(),
  body: z.record(z.string(), z.unknown()).optional(),
  idempotencyKey: uuid.optional(),
  clientIp,
});

const no = (code: McpErrorCode) => ({ ok: false as const, code });

/** What the errors of a CycleUni sign-in mean to the MCP server. An unusable address or a clash of accounts will not pass on a retry. */
const CODES: Partial<Record<ErrorCode, McpErrorCode>> = {
  'auth.errSignInCodeInvalid': 'invalid_code',
  'auth.errAccountDisabled': 'account_disabled',
  'auth.errEmailNotVerified': 'account_disabled',
  'common.errConflict': 'account_disabled',
  'auth.errTermsRequired': 'terms_required',
};

/** Nothing is thrown to the MCP server: a known refusal becomes its code, anything else is reported and answered 'unavailable'. */
async function run<T>(ctx: ExecutionContext, method: string, fn: () => Promise<McpResult<T>>): Promise<McpResult<T>> {
  try {
    return await withDb(ctx, fn);
  } catch (e) {
    const known = e instanceof AppError ? CODES[e.code] : undefined;
    if (known !== undefined) return no(known);
    // An outage of UniAuth or the database is expected now and then; the rest is a fault (middleware/error.ts).
    const outage = e instanceof AppError && e.code === 'common.errUnavailable';
    const reason = outage && typeof e.extra?.reason === 'string' ? e.extra.reason : 'unavailable';
    captureError(e, { route: `mcp:${method}`, ...(outage ? { level: 'warning' as const, tags: { reason } } : {}) });
    log(outage ? 'warn' : 'error', { msg: 'mcp.failed', route: `mcp:${method}`, err: e instanceof Error ? e.message : String(e) });
    return no('unavailable');
  }
}

const enabled = (env: Env): boolean => mcpEnabled(env) && uniauthEnabled(env);

async function withTicket<T>(env: Env, token: string, fn: (t: Ticket) => Promise<McpResult<T>>): Promise<McpResult<T>> {
  if (!enabled(env)) return no('disabled');
  const ticket = await readTicket(env, token);
  return ticket === null ? no('revoked') : fn(ticket);
}

async function dispatch(env: Env, ctx: ExecutionContext, t: Ticket, raw: McpCallInput): Promise<McpResult<McpCallOutput>> {
  const parsed = callInput.safeParse(raw);
  if (!parsed.success) return no('forbidden');
  const input = parsed.data;
  const granted = t.scopes.filter((s) => input.scopes.includes(s));
  const query = input.query ?? {};
  const found = mcpCallFor(granted, input.method, input.path);
  if (found === null || !mcpQueryAllowed(query)) return no('forbidden');
  const { call } = found;
  // A rule about the body holds for a request without one too.
  const body = call.body === undefined ? input.body : call.body(input.body ?? {}, granted);
  if (body === null) return no('forbidden');
  const by: Caller = {
    ...{ env, ctx, userId: t.sub, clientIp: input.clientIp },
    session: { auth_time: t.at, fam: t.gid, tv: t.tv, mcp: { scopes: granted } },
  };
  const request = { method: input.method, path: input.path, ...(body === undefined || input.method === 'GET' ? {} : { body }) };
  const res = await recorded(by, found, input.path, body ?? {}, () =>
    callApi(by, request, { query, idempotencyKey: input.idempotencyKey }),
  );
  return answerOf(res);
}

async function answerOf(res: Response): Promise<McpResult<McpCallOutput>> {
  let text: string;
  try {
    text = await readCappedText(res, MAX_ANSWER_BYTES);
  } catch (e) {
    if (!(e instanceof AppError)) throw e;
    return { ok: true, data: { status: e.status, body: { error: { ...e.extra, code: e.code } } } };
  }
  let body: unknown = null;
  try {
    body = JSON.parse(text);
  } catch {
    // No JSON (an empty answer): null.
  }
  // The app re-reads the account on every request, so this is where a ban, "sign out everywhere" or new terms since check() show.
  const code = (body as { error?: { code?: unknown } } | null)?.error?.code;
  // A sign-in too old for this one call does not end the connection.
  if (res.status === 401 && code !== 'auth.errRecentSignInRequired') return no('revoked');
  if (code === 'auth.errAccountDisabled') return no('account_disabled');
  if (code === 'auth.errTermsRequired') return no('terms_required');
  return { ok: true, data: { status: res.status, body } };
}

/** The five calls and the settings; nothing else of the API is reachable for the MCP server. */
export function mcpGateway(env: Env, ctx: ExecutionContext): McpGatewayRpc {
  return {
    settings: () => Promise.resolve({ enabled: enabled(env), adminPasskeyRequired: adminTwoStepRequired(env) }),

    signIn: (input: McpSignInInput): Promise<McpResult<McpIdentity>> =>
      run(ctx, 'signIn', async () => {
        if (!enabled(env)) return no('disabled');
        // Judged before the code is spent.
        const parsed = signInInput.safeParse(input);
        if (parsed.success) return signInForConsent(env, parsed.data);
        const codeOnly = parsed.error.issues.every((i) => i.path[0] === 'code' || i.path[0] === 'codeVerifier');
        return no(codeOnly ? 'invalid_code' : 'forbidden');
      }),

    open: (input: McpOpenInput): Promise<McpResult<McpConnection>> =>
      run(ctx, 'open', async () => {
        if (!enabled(env)) return no('disabled');
        const parsed = openInput.safeParse(input);
        const approved = parsed.success ? mcpScopesOf(parsed.data.scopes) : null;
        return approved === null || !parsed.success ? no('forbidden') : openConnection(env, { ...parsed.data, scopes: approved });
      }),

    check: (ticket) => run(ctx, 'check', () => withTicket(env, ticket, (t) => checkConnection(env, t))),

    renew: (ticket) => run(ctx, 'renew', () => withTicket(env, ticket, (t) => renewConnection(env, t))),

    call: (ticket, input) => run(ctx, 'call', () => withTicket(env, ticket, (t) => dispatch(env, ctx, t, input))),
  };
}
