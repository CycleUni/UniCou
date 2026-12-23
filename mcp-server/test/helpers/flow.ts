import { createExecutionContext } from 'cloudflare:test';
import { env as testEnv } from 'cloudflare:workers';
import type { McpCallInput, McpGatewayRpc, McpKind, McpOpenInput, McpSignInInput } from '../../../api/src/mcp/contract';
import type { Env } from '../../src/env';
import worker from '../../src/index';
import { oauth } from '../../src/oauth';
import { kvOn } from '../../src/store';

type LogEntry =
  | { rpc: 'signIn'; input: McpSignInInput }
  | { rpc: 'open'; input: McpOpenInput }
  | { rpc: 'renew'; ticket: string }
  | { rpc: 'call'; ticket: string; input: McpCallInput };

/** The API stand-in's own methods (unicou-stub.mjs). */
interface Stub extends McpGatewayRpc {
  testSettings(change: { enabled?: boolean; adminPasskeyRequired?: boolean }): Promise<void>;
  testKinds(id: string, kinds: McpKind[]): Promise<void>;
  testAnswer(id: string, answers: Record<string, string | number | null>): Promise<void>;
  testRoute(id: string, route: string, status: number, body: unknown): Promise<void>;
  testLog(id: string): Promise<LogEntry[]>;
}

const bindings = testEnv as unknown as Env & { API: Stub };
/** With OAUTH_KV as index.ts makes it, for the tests that use the OAuth library directly. */
export const env = { ...bindings, OAUTH_KV: kvOn(bindings.OAUTH_STORE) };
export const ORIGIN = env.PUBLIC_ORIGIN;
export const RESOURCE = env.RESOURCE_URL;
export const REDIRECT = 'https://client.example/cb';

/** Every request from an address of its own, unless it says otherwise: the per-IP limits are not what most tests are about. */
export function send(path: string, init: RequestInit = {}, on: Env = env): Promise<Response> {
  const headers = new Headers(init.headers);
  if (!headers.has('CF-Connecting-IP')) headers.set('CF-Connecting-IP', crypto.randomUUID());
  const url = path.startsWith('http') ? path : `${ORIGIN}${path}`;
  return Promise.resolve(
    worker.fetch(
      new Request(url, { redirect: 'manual', ...init, headers }) as Parameters<typeof worker.fetch>[0],
      on,
      createExecutionContext(),
    ),
  );
}

export async function client(name = 'Test client', redirectUri = REDIRECT): Promise<string> {
  const made = await oauth(env)
    .authorizationServer.getOAuthApi(env)
    .createClient({ clientName: name, redirectUris: [redirectUri], tokenEndpointAuthMethod: 'none' });
  return made.clientId;
}

const b64 = (bytes: Uint8Array) =>
  btoa(String.fromCharCode(...bytes))
    .replaceAll('+', '-')
    .replaceAll('/', '_')
    .replaceAll('=', '');
export async function pkcePair() {
  const verifier = b64(crypto.getRandomValues(new Uint8Array(32)));
  const digest = await crypto.subtle.digest('SHA-256', new TextEncoder().encode(verifier));
  return { verifier, challenge: b64(new Uint8Array(digest)) };
}

export function authorizeUrl(params: Record<string, string | undefined>): string {
  const query = Object.entries(params).filter((e): e is [string, string] => e[1] !== undefined);
  return `/authorize?${new URLSearchParams(query).toString()}`;
}

/** What a browser would send back: `name=value` of each cookie that was set, without the cleared ones. */
export function cookies(response: Response): string {
  return response.headers
    .getSetCookie()
    .map((c) => c.split(';')[0] ?? '')
    .filter((c) => !c.endsWith('='))
    .join('; ');
}

export interface Consent {
  /** The first answer: the way to CycleUni, or a refusal. */
  start: Response;
  /** What the person sees after signing in; the same as `start` when it was a refusal. */
  page: Response;
  html: string;
  handle: string;
  cookie: string;
  clientId: string;
  verifier: string;
  userId: string;
}

/**
 * GET /authorize as a well-behaved client, then the sign-in of a person with these roles. `params` replaces or (with undefined)
 * removes parameters.
 */
export async function openConsent(
  kinds: McpKind[],
  opts: {
    scope?: string | undefined;
    clientId?: string;
    userId?: string;
    params?: Record<string, string | undefined>;
    headers?: Record<string, string>;
  } = {},
): Promise<Consent> {
  const clientId = opts.clientId ?? (await client());
  const userId = opts.userId ?? crypto.randomUUID();
  await env.API.testKinds(userId, kinds);
  const { verifier, challenge } = await pkcePair();
  const url = authorizeUrl({
    response_type: 'code',
    client_id: clientId,
    redirect_uri: REDIRECT,
    scope: opts.scope,
    state: 'client-state',
    code_challenge: challenge,
    code_challenge_method: 'S256',
    resource: RESOURCE,
    ...opts.params,
  });
  const start = await send(url, { headers: { 'Accept-Language': 'en', ...opts.headers } });
  const page = location(start).origin === 'https://cycleuni.com' ? await signIn(start, userId, opts.headers) : start;
  const html = await page.clone().text();
  const handle = /name="handle" value="([^"]*)"/.exec(html)?.[1] ?? '';
  return { start, page, html, handle, cookie: cookies(page), clientId, verifier, userId };
}

export function decide(consent: Pick<Consent, 'handle' | 'cookie'>, action: 'approve' | 'deny', scopes: string[] = []): Promise<Response> {
  const body = new URLSearchParams({ handle: consent.handle, action });
  for (const scope of scopes) body.append('scope', scope);
  return send('/authorize', { method: 'POST', body, headers: { Cookie: consent.cookie, 'Accept-Language': 'en' } });
}

export const location = (response: Response): URL => new URL(response.headers.get('Location') ?? 'missing:');

/** From a redirect to CycleUni (which answers with the user's id as its code) back to us. */
export async function signIn(sent: Response, userId: string, headers: Record<string, string> = {}): Promise<Response> {
  const state = location(sent).searchParams.get('state') ?? '';
  return send(`/callback?${new URLSearchParams({ code: userId, state }).toString()}`, {
    headers: { Cookie: cookies(sent), 'Accept-Language': 'en', ...headers },
  });
}

export interface Tokens {
  access_token: string;
  refresh_token?: string;
  expires_in: number;
  scope: string;
  error?: string;
}

export async function token(params: Record<string, string>): Promise<{ status: number; body: Tokens }> {
  const response = await send('/oauth/token', { method: 'POST', body: new URLSearchParams(params) });
  return { status: response.status, body: await response.json<Tokens>() };
}

/** The whole way: sign-in, consent (and a second sign-in for admin scopes), tokens. */
export async function connect(kinds: McpKind[], scopes: string[] = [], userId: string = crypto.randomUUID()) {
  const consent = await openConsent(kinds, { scope: scopes.join(' ') || undefined, userId });
  let done = await decide(consent, 'approve', scopes);
  if (location(done).origin === 'https://cycleuni.com') done = await signIn(done, userId);
  const { status, body } = await token({
    grant_type: 'authorization_code',
    code: location(done).searchParams.get('code') ?? '',
    redirect_uri: REDIRECT,
    client_id: consent.clientId,
    code_verifier: consent.verifier,
    resource: RESOURCE,
  });
  if (status !== 200) throw new Error(`no token: ${status} ${JSON.stringify(body)}`);
  return { userId, clientId: consent.clientId, tokens: body };
}

const PROTOCOL = '2025-11-25';

/** One JSON-RPC request of the stateless older protocol, as most clients send today. */
export function rpc(accessToken: string, method: string, params: object = {}, headers: Record<string, string> = {}) {
  return send(RESOURCE, {
    method: 'POST',
    headers: {
      Authorization: `Bearer ${accessToken}`,
      'Content-Type': 'application/json',
      Accept: 'application/json, text/event-stream',
      'MCP-Protocol-Version': PROTOCOL,
      ...headers,
    },
    body: JSON.stringify({ jsonrpc: '2.0', id: 1, method, params }),
  });
}

/** The JSON-RPC message of an answer, whether it came as JSON or as a one-event stream. */
export async function message<T>(response: Response): Promise<T> {
  const text = await response.text();
  const data = text.startsWith('{') ? text : (/^data: (\{.*)$/m.exec(text)?.[1] ?? '{}');
  return (JSON.parse(data) as { result: T }).result;
}

export async function toolNames(accessToken: string): Promise<string[]> {
  const { tools } = await message<{ tools: { name: string }[] }>(await rpc(accessToken, 'tools/list'));
  return tools.map((t) => t.name);
}

export interface CallResult {
  isError?: boolean;
  content: { type: string; text: string }[];
}
export async function callTool(accessToken: string, name: string, args: object = {}): Promise<CallResult> {
  return message<CallResult>(await rpc(accessToken, 'tools/call', { name, arguments: args }));
}
