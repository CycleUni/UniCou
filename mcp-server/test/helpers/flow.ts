import { createExecutionContext } from 'cloudflare:test';
import { env as testEnv } from 'cloudflare:workers';
import type { McpCallInput, McpGatewayRpc, McpKind, McpRedeemInput } from '../../../api/src/mcp/contract';
import type { Env } from '../../src/env';
import worker from '../../src/index';
import { oauth } from '../../src/oauth';
import { kvOn } from '../../src/store';

type LogEntry =
  { rpc: 'redeem'; input: McpRedeemInput } | { rpc: 'renew'; ticket: string } | { rpc: 'call'; ticket: string; input: McpCallInput };

/** The API stand-in's own methods (unicou-stub.mjs). */
interface Stub extends McpGatewayRpc {
  testSettings(change: { enabled?: boolean; adminPasskeyRequired?: boolean }): Promise<void>;
  testAnswer(id: string, answers: Record<string, string | number | null>): Promise<void>;
  testRoute(id: string, route: string, status: number, body: unknown): Promise<void>;
  testLog(id: string): Promise<LogEntry[]>;
}

const bindings = testEnv as unknown as Env & { API: Stub };
/** With OAUTH_KV as index.ts makes it, for the tests that use the OAuth library directly. */
export const env = { ...bindings, OAUTH_KV: kvOn(bindings.OAUTH_STORE) };
export const ORIGIN = env.PUBLIC_ORIGIN;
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
  page: Response;
  html: string;
  handle: string;
  cookie: string;
  clientId: string;
  verifier: string;
}

/** GET /authorize as a well-behaved client; `params` replaces or (with undefined) removes parameters. */
export async function openConsent(
  kind: McpKind,
  opts: { scope?: string; clientId?: string; params?: Record<string, string | undefined>; headers?: Record<string, string> } = {},
): Promise<Consent> {
  const clientId = opts.clientId ?? (await client());
  const { verifier, challenge } = await pkcePair();
  const url = authorizeUrl({
    response_type: 'code',
    client_id: clientId,
    redirect_uri: REDIRECT,
    scope: opts.scope ?? `${kind}:read`,
    state: 'client-state',
    code_challenge: challenge,
    code_challenge_method: 'S256',
    resource: `${ORIGIN}/${kind}`,
    ...opts.params,
  });
  const page = await send(url, { headers: { 'Accept-Language': 'en', ...opts.headers } });
  const html = await page.clone().text();
  const handle = /name="handle" value="([^"]*)"/.exec(html)?.[1] ?? '';
  return { page, html, handle, cookie: cookies(page), clientId, verifier };
}

export function decide(consent: Pick<Consent, 'handle' | 'cookie'>, action: 'approve' | 'deny', scopes: string[] = []): Promise<Response> {
  const body = new URLSearchParams({ handle: consent.handle, action });
  for (const scope of scopes) body.append('scope', scope);
  return send('/authorize', { method: 'POST', body, headers: { Cookie: consent.cookie, 'Accept-Language': 'en' } });
}

export const location = (response: Response): URL => new URL(response.headers.get('Location') ?? 'missing:');

/** From the approval through CycleUni (which answers with the user's id as its code) back to the client. */
export async function signIn(approved: Response, userId: string): Promise<Response> {
  const state = location(approved).searchParams.get('state') ?? '';
  return send(`/callback?${new URLSearchParams({ code: userId, state }).toString()}`, {
    headers: { Cookie: cookies(approved), 'Accept-Language': 'en' },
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

/** The whole way: consent, sign-in, tokens. */
export async function connect(kind: McpKind, scopes: string[] = [], userId: string = crypto.randomUUID()) {
  const consent = await openConsent(kind, { scope: [`${kind}:read`, ...scopes].join(' ') });
  const back = location(await signIn(await decide(consent, 'approve', scopes), userId));
  const { status, body } = await token({
    grant_type: 'authorization_code',
    code: back.searchParams.get('code') ?? '',
    redirect_uri: REDIRECT,
    client_id: consent.clientId,
    code_verifier: consent.verifier,
    resource: `${ORIGIN}/${kind}`,
  });
  if (status !== 200) throw new Error(`no token: ${status} ${JSON.stringify(body)}`);
  return { userId, clientId: consent.clientId, tokens: body };
}

const PROTOCOL = '2025-11-25';

/** One JSON-RPC request of the stateless older protocol, as most clients send today. */
export function rpc(kind: McpKind, accessToken: string, method: string, params: object = {}, headers: Record<string, string> = {}) {
  return send(`/${kind}`, {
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

export async function toolNames(kind: McpKind, accessToken: string): Promise<string[]> {
  const { tools } = await message<{ tools: { name: string }[] }>(await rpc(kind, accessToken, 'tools/list'));
  return tools.map((t) => t.name);
}

export interface CallResult {
  isError?: boolean;
  content: { type: string; text: string }[];
}
export async function callTool(kind: McpKind, accessToken: string, name: string, args: object = {}): Promise<CallResult> {
  return message<CallResult>(await rpc(kind, accessToken, 'tools/call', { name, arguments: args }));
}
