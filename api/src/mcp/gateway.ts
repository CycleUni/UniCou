/**
 * The only door of the MCP server (../../../mcp-server, a Worker of its own) into this API: Service Binding RPC
 * (docs/11-mcp-server.md §2, §3; contract.ts). It opens and checks connections, and makes calls by sending a request to the app
 * itself, so permissions, validation, rate limits and audit stay those of the routes.
 *
 * Every public method can be called by the other Worker: helpers are functions of this module, never methods.
 */
import { WorkerEntrypoint } from 'cloudflare:workers';
import { z } from 'zod';
import { API_PREFIX, app } from '../app';
import { withDb } from '../db';
import type { Env } from '../env';
import { readCappedText } from '../lib/body';
import { AppError, type ErrorCode } from '../lib/errors';
import { signJwt } from '../lib/jwt';
import { log } from '../lib/log';
import { captureError } from '../lib/sentry';
import type { AccessExtra } from '../middleware/auth';
import { IDEMPOTENCY_HEADER } from '../middleware/idempotency';
import { uuid } from '../schemas/common';
import { adminTwoStepRequired } from '../services/accounts/passkeys';
import { uniauthEnabled } from '../services/accounts/uniauth';
import { checkConnection, openConnection, renewConnection, signInForConsent } from './connections';
import type {
  McpCallInput,
  McpCallOutput,
  McpConnection,
  McpErrorCode,
  McpGatewayRpc,
  McpIdentity,
  McpOpenInput,
  McpResult,
  McpSignInInput,
} from './contract';
import { mcpBody, mcpEnabled, mcpQueryAllowed, mcpScopeAllows, mcpScopesOf } from './scope';
import { readTicket, type Ticket } from './ticket';

/** The access token of one call never leaves this Worker; it only has to outlive the request. */
const CALL_TOKEN_TTL_SECONDS = 60;
/** What is read of an answer. Lists are paged well below it; the MCP server shows about 50 KB of it. */
const MAX_ANSWER_BYTES = 512 * 1024;
/** Never resolved: the request goes straight to the app. https, so the origin guard sees a normal request. */
const INTERNAL_ORIGIN = 'https://mcp.unicou.internal';

const clientIp = z.union([z.ipv4(), z.ipv6()]).optional();
const scopes = z.array(z.string().max(64)).min(1).max(16);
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
  method: z.enum(['GET', 'POST']),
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

/** Nothing is thrown across RPC: a known refusal becomes its code, anything else is reported and answered 'unavailable'. */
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
  if (!mcpScopeAllows(granted, input.method, input.path) || !mcpQueryAllowed(query)) return no('forbidden');
  const body = input.method === 'POST' ? mcpBody(input.path, input.body ?? {}) : undefined;
  if (body === null) return no('forbidden');

  const extra: AccessExtra = { auth_time: t.at, fam: t.gid, tv: t.tv, mcp: { scopes: granted } };
  const token = await signJwt(env.SECRET_KEY, 'access', t.sub, extra, { ttlSeconds: CALL_TOKEN_TTL_SECONDS });
  const url = new URL(`${INTERNAL_ORIGIN}${API_PREFIX}${input.path}`);
  url.search = new URLSearchParams(query).toString();
  const res = await app.fetch(
    new Request(url, {
      method: input.method,
      headers: {
        Authorization: `Bearer ${token}`,
        'User-Agent': 'UniCou-MCP',
        ...(input.clientIp === undefined ? {} : { 'CF-Connecting-IP': input.clientIp }),
        ...(input.idempotencyKey === undefined ? {} : { [IDEMPOTENCY_HEADER]: input.idempotencyKey }),
        ...(body === undefined ? {} : { 'Content-Type': 'application/json' }),
      },
      ...(body === undefined ? {} : { body: JSON.stringify(body) }),
    }),
    env,
    ctx,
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
  // The app re-reads the account on every request, so this is where a ban or "sign out everywhere" since check() shows.
  if (res.status === 401) return no('revoked');
  if ((body as { error?: { code?: unknown } } | null)?.error?.code === 'auth.errAccountDisabled') return no('account_disabled');
  return { ok: true, data: { status: res.status, body } };
}

export class McpGateway extends WorkerEntrypoint<Env> implements McpGatewayRpc {
  settings(): Promise<{ enabled: boolean; adminPasskeyRequired: boolean }> {
    return Promise.resolve({ enabled: enabled(this.env), adminPasskeyRequired: adminTwoStepRequired(this.env) });
  }

  signIn(input: McpSignInInput): Promise<McpResult<McpIdentity>> {
    return run(this.ctx, 'signIn', async () => {
      if (!enabled(this.env)) return no('disabled');
      // Judged before the code is spent.
      const parsed = signInInput.safeParse(input);
      if (parsed.success) return signInForConsent(this.env, parsed.data);
      const codeOnly = parsed.error.issues.every((i) => i.path[0] === 'code' || i.path[0] === 'codeVerifier');
      return no(codeOnly ? 'invalid_code' : 'forbidden');
    });
  }

  open(input: McpOpenInput): Promise<McpResult<McpConnection>> {
    return run(this.ctx, 'open', async () => {
      if (!enabled(this.env)) return no('disabled');
      const parsed = openInput.safeParse(input);
      const approved = parsed.success ? mcpScopesOf(parsed.data.scopes) : null;
      return approved === null || !parsed.success ? no('forbidden') : openConnection(this.env, { ...parsed.data, scopes: approved });
    });
  }

  check(ticket: string): Promise<McpResult<{ userId: string }>> {
    return run(this.ctx, 'check', () => withTicket(this.env, ticket, (t) => checkConnection(this.env, t)));
  }

  renew(ticket: string): Promise<McpResult<McpConnection>> {
    return run(this.ctx, 'renew', () => withTicket(this.env, ticket, (t) => renewConnection(this.env, t)));
  }

  call(ticket: string, input: McpCallInput): Promise<McpResult<McpCallOutput>> {
    return run(this.ctx, 'call', () => withTicket(this.env, ticket, (t) => dispatch(this.env, this.ctx, t, input)));
  }
}
