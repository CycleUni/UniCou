/** The MCP server inside this Worker (docs/11-mcp-server.md §1, §2): which paths reach it, and one whole connection. */
import { createExecutionContext, waitOnExecutionContext } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';
import type { Env } from '../../src/env';
import worker from '../../src/index';
import type { UniAuthRpc } from '../../src/lib/uniauth';
import { testEnv } from '../helpers/app';
import { addMember, createCourse, createUser, type TestUser } from '../helpers/fixtures';

const SITE = 'https://unicou.app';
const MCP = `${SITE}/mcp`;
const METADATA = `${SITE}/.well-known/oauth-authorization-server`;

const siteEnv = (over: Partial<Env> = {}): Env => testEnv({ AUTH_BACKEND: 'uniauth', MCP_ENABLED: '1', SITE_ORIGIN: SITE, ...over });

async function send(url: string, init: RequestInit = {}, env = siteEnv()): Promise<Response> {
  const ctx = createExecutionContext();
  const request = new Request(url, { redirect: 'manual', ...init }) as Parameters<typeof worker.fetch>[0];
  const res = await worker.fetch(request, env, ctx);
  await waitOnExecutionContext(ctx);
  return res;
}

describe('which requests are the MCP server’s', () => {
  it('its address, everything below it, and the two discovery documents', async () => {
    expect((await send(MCP, { method: 'POST', body: '{}' })).status).toBe(401);
    const resource = await send(`${SITE}/.well-known/oauth-protected-resource/mcp`);
    expect(await resource.json()).toMatchObject({ resource: MCP, authorization_servers: [SITE] });
    expect(await (await send(METADATA)).json()).toMatchObject({
      issuer: SITE,
      authorization_endpoint: `${MCP}/authorize`,
      token_endpoint: `${MCP}/oauth/token`,
      client_id_metadata_document_supported: true,
    });
    expect((await send(`${MCP}/authorize`)).status).toBe(400);
  });

  it('nothing else: the API and its own 404 stay the API’s', async () => {
    expect((await send(`${SITE}/api/v1/config`)).status).toBe(200);
    for (const path of ['/authorize', '/callback', '/oauth/token', '/mcpx', '/api/mcp']) {
      const res = await send(`${SITE}${path}`);
      expect(res.status, path).toBe(404);
      expect(res.headers.get('X-Robots-Tag'), path).toBeNull();
    }
  });

  it('none without the site’s address', async () => {
    const env = siteEnv({ SITE_ORIGIN: '' });
    for (const url of [MCP, `${MCP}/authorize`, METADATA]) expect((await send(url, {}, env)).status, url).toBe(404);
  });
});

describe('a whole connection, through the real gateway', () => {
  const b64 = (b: ArrayBuffer) =>
    btoa(String.fromCharCode(...new Uint8Array(b)))
      .replaceAll('+', '-')
      .replaceAll('/', '_')
      .replaceAll('=', '');
  const cookies = (r: Response) => r.headers.getSetCookie().map((c) => c.split(';')[0] ?? '').join('; '); // prettier-ignore
  const to = (r: Response) => new URL(r.headers.get('Location') ?? 'missing:', SITE);

  /** The stand-in for CycleUni signs in [u]. */
  const uniauth = (u: TestUser) =>
    ({
      exchangeCode: () =>
        Promise.resolve({
          ok: true,
          data: {
            user: {
              id: u.id, email: u.email, emailVerified: true, username: null, displayName: 'Ua Person', givenName: null, familyName: null,
              avatarUrl: null, locale: 'en', tokenVersion: 3, profileVersion: 1, hasPassword: true, passkeyRequired: false,
            },
            consentsRequired: [],
            ctx: { authTime: Date.now(), amr: ['pwd'] },
          },
        }),
    }) as unknown as UniAuthRpc; // prettier-ignore

  async function connect(env: Env, scopes: string[]): Promise<string> {
    const form = (o: Record<string, string>) => new URLSearchParams(o);
    const redirect = 'http://127.0.0.1:9/cb';
    const registration = { redirect_uris: [redirect], client_name: 'Test tool', token_endpoint_auth_method: 'none' };
    const json = { 'Content-Type': 'application/json' };
    const made = await send(`${MCP}/oauth/register`, { method: 'POST', headers: json, body: JSON.stringify(registration) }, env);
    const { client_id } = await made.json<{ client_id: string }>();
    const verifier = b64(crypto.getRandomValues(new Uint8Array(32)).buffer);
    const query = form({
      response_type: 'code',
      client_id,
      redirect_uri: redirect,
      code_challenge: b64(await crypto.subtle.digest('SHA-256', new TextEncoder().encode(verifier))),
      code_challenge_method: 'S256',
      resource: MCP,
    });
    const start = await send(`${MCP}/authorize?${query.toString()}`, {}, env);
    expect(to(start).href).toContain(`redirect_uri=${encodeURIComponent(`${SITE}/auth/callback`)}`);
    const back = form({ code: 'one-time-code', state: to(start).searchParams.get('state') ?? '' });
    const passedOn = to(await send(`${SITE}/auth/callback?${back.toString()}`, {}, env));
    expect(passedOn.origin + passedOn.pathname).toBe(`${MCP}/callback`);
    const page = await send(passedOn.href, { headers: { Cookie: cookies(start) } }, env);
    const html = await page.text();
    const body = form({ handle: /name="handle" value="([^"]*)"/.exec(html)?.[1] ?? '', action: 'approve' });
    const answerTo = new URL(/<form method="post" action="([^"]*)"/.exec(html)?.[1] ?? 'missing:', page.url || MCP).href;
    for (const s of scopes) body.append('scope', s);
    const done = await send(answerTo, { method: 'POST', body, headers: { Cookie: cookies(page) } }, env);
    const grant = form({
      grant_type: 'authorization_code',
      code: to(done).searchParams.get('code') ?? '',
      redirect_uri: redirect,
      client_id,
    });
    grant.set('code_verifier', verifier);
    const tokens = await send(`${MCP}/oauth/token`, { method: 'POST', body: grant }, env);
    return (await tokens.json<{ access_token: string }>()).access_token;
  }

  it('a TA of one course and student of another: the role held in each course counts', async () => {
    const [owner, me] = [await createUser({ role: 'teacher' }), await createUser()];
    const [assisted, attended] = [await createCourse(owner), await createCourse(owner)];
    await addMember(assisted, me, 'ta');
    await addMember(attended, me, 'student');
    const env = siteEnv({ UNICOU_AUTH: uniauth(me), MCP_DCR_ENABLED: '1' });
    const token = await connect(env, ['student:read', 'teacher:read', 'teacher:students']);

    const call = async (name: string, args: object) => {
      const headers = {
        Authorization: `Bearer ${token}`,
        'Content-Type': 'application/json',
        Accept: 'application/json, text/event-stream',
        'MCP-Protocol-Version': '2025-11-25',
      };
      const message = { jsonrpc: '2.0', id: 1, method: 'tools/call', params: { name, arguments: args } };
      const res = await send(MCP, { method: 'POST', headers, body: JSON.stringify(message) }, env);
      const text = await res.text();
      const answer = JSON.parse(/^(?:data: )?(\{.*)$/m.exec(text)?.[1] ?? '{}') as {
        result: { isError?: boolean; content: { text: string }[] };
      };
      return { refused: answer.result.isError === true, text: answer.result.content[0]?.text ?? '' };
    };
    const mine = await call('list_my_courses', {});
    expect(mine.refused).toBe(false);
    for (const id of [assisted, attended]) expect(mine.text).toContain(id);
    expect((await call('list_students', { course_id: assisted })).refused).toBe(false);
    expect(await call('list_students', { course_id: attended })).toMatchObject({ refused: true });
  });
});
