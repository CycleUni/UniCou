/** Calling the API as an AI tool, and looking at what it left behind. */
import { createExecutionContext, waitOnExecutionContext } from 'cloudflare:test';
import type { AiChangeJson } from '../../src/mcp/changes';
import type { McpCallInput, McpScope } from '../../src/mcp/contract';
import { mcpGateway } from '../../src/mcp/gateway';
import { signTicket } from '../../src/mcp/ticket';
import { uuidv7 } from '../../src/lib/ids';
import { nowSeconds } from '../../src/lib/time';
import type { UniAuthRpc } from '../../src/lib/uniauth';
import type { Env } from '../../src/env';
import { call, testEnv } from '../helpers/app';
import { bearer, type TestUser } from '../helpers/fixtures';

/** What the answers of the API hold, as far as these tests look at it. */
export interface Answer {
  id: string;
  user_id: string;
  rev: number;
  digest: string;
  note: string | null;
  frozen: unknown;
  ta: { user_id: string };
  correction: { id: string };
  results: Answer[];
  students: Answer[];
  order: { user_id: string }[];
  groups: { id: string; name: string; members: { user_id: string }[] }[];
  [other: string]: unknown;
}
/** The answer to a call that has to work. */
export async function ok(r: Promise<{ status: number; body: Answer }>): Promise<Answer> {
  const { status, body } = await r;
  if (status >= 300) throw new Error(`${status} ${JSON.stringify(body)}`);
  return body;
}

/** UniAuth, taking invitations. */
export const inviting: Partial<Env> = {
  UNICOU_AUTH: {
    createInvite: (i: { email: string; expiresAt?: number }) =>
      Promise.resolve({ ok: true, data: { userId: uuidv7(), created: true, activated: false, expiresAt: i.expiresAt } }),
    extendInvites: (i: { userIds: string[]; expiresAt: number }) =>
      Promise.resolve({ ok: true, data: { invites: i.userIds.map((userId) => ({ userId, expiresAt: i.expiresAt })), activated: [] } }),
  } as unknown as UniAuthRpc,
};

/** One call through the gateway; a call the scopes do not cover throws the gateway's code. */
export async function via(
  u: TestUser,
  scopes: McpScope[],
  method: McpCallInput['method'],
  path: string,
  body?: Record<string, unknown>,
  over: Partial<Env> = {},
) {
  const env = testEnv({ AUTH_BACKEND: 'uniauth', MCP_ENABLED: '1', ...over });
  const at = nowSeconds();
  const ua = { authTokenVersion: 0, authCheckedAt: at * 1000 };
  const ticket = await signTicket(env, u.id, { gid: crypto.randomUUID(), scopes, tv: 0, at, st: at, ua }, at + 3600);
  const ctx = createExecutionContext();
  const input = { scopes, method, path, idempotencyKey: crypto.randomUUID(), ...(body === undefined ? {} : { body }) };
  const r = await mcpGateway(env, ctx).call(ticket, input);
  await waitOnExecutionContext(ctx);
  if (!r.ok) throw new Error(r.code);
  return { status: r.data.status, body: r.data.body as Answer };
}

/** The newest change first. */
export async function changesOf(u: TestUser, course: string): Promise<AiChangeJson[]> {
  const res = await call('GET', `/ai-changes?course_id=${course}`, { headers: await bearer(u) });
  return (await res.json<{ results: AiChangeJson[] }>()).results;
}
export const undo = async (u: TestUser, id: string | undefined) => call('POST', `/ai-changes/${id}/undo`, { headers: await bearer(u) });
/** What a change says of one field. */
export const field = (c: AiChangeJson | undefined, name: string) => c?.fields.find((f) => f.field === name);
