/** The MCP server inside this Worker (docs/11-mcp-server.md §1, §2): which host and path reach it, and one whole connection. */
import { createExecutionContext, waitOnExecutionContext } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';
import type { Env } from '../../src/env';
import worker from '../../src/index';
import type { UniAuthRpc } from '../../src/lib/uniauth';
import { testEnv } from '../helpers/app';
import { addMember, createCourse, createUser, type TestUser } from '../helpers/fixtures';

const SITE = 'https://unicou.app';
const MCP = 'https://mcp.unicou.app';
const PAGES = ['/authorize', '/callback', '/oauth/token', '/.well-known/oauth-authorization-server'];
const RESOURCE = ['/mcp', '/.well-known/oauth-protected-resource/mcp'];

const assets = { fetch: () => Promise.resolve(new Response('the App')) } as unknown as Fetcher;
const siteEnv = (over: Partial<Env> = {}): Env =>
  testEnv({ AUTH_BACKEND: 'uniauth', MCP_ENABLED: '1', SITE_ORIGIN: SITE, MCP_ORIGIN: MCP, UNICOU_ASSETS: assets, ...over });

async function send(url: string, init: RequestInit = {}, env = siteEnv()): Promise<Response> {
  const ctx = createExecutionContext();
  const request = new Request(url, { redirect: 'manual', ...init }) as Parameters<typeof worker.fetch>[0];
  const res = await worker.fetch(request, env, ctx);
  await waitOnExecutionContext(ctx);
  return res;
}
const what = async (res: Response) => ((await res.text()) === 'the App' ? 'app' : res.status);

describe('which requests are the MCP server’s', () => {
  it('on the App’s host: its address and its metadata, nothing else', async () => {
    expect((await send(`${SITE}/mcp`, { method: 'POST', body: '{}' })).status).toBe(401);
    const metadata = await send(`${SITE}/.well-known/oauth-protected-resource/mcp`);
    expect(await metadata.json()).toMatchObject({ resource: `${SITE}/mcp`, authorization_servers: [MCP] });
    for (const path of PAGES) expect(await what(await send(`${SITE}${path}`)), path).toBe('app');
    expect((await send(`${SITE}/oauth/token`, { method: 'POST' })).status).toBe(404);
    expect((await send(`${SITE}/api/v1/config`)).status).toBe(200);
  });

  it('on its own host: the sign-in pages, and never the API', async () => {
    expect(await (await send(`${MCP}/.well-known/oauth-authorization-server`)).json()).toMatchObject({
      issuer: MCP,
      authorization_endpoint: `${MCP}/authorize`,
      token_endpoint: `${MCP}/oauth/token`,
      client_id_metadata_document_supported: true,
    });
    expect((await send(`${MCP}/authorize`)).status).toBe(400);
    for (const path of ['/api/v1/config', '/api/v1/me', '/api/v1/auth/login', '/admin/', '/']) {
      expect(await what(await send(`${MCP}${path}`)), path).toBe(404);
      expect(await what(await send(`${MCP}${path}`, { method: 'POST', body: '{}' })), path).toBe(404);
    }
  });

  it('without MCP_ORIGIN there is none', async () => {
    const env = siteEnv({ MCP_ORIGIN: '' });
    for (const path of [...PAGES, ...RESOURCE]) expect(await what(await send(`${SITE}${path}`, {}, env)), path).toBe('app');
  });

  it('locally one origin serves the App, the API and the MCP server', async () => {
    const at = 'http://localhost:8787';
    const env = siteEnv({ SITE_ORIGIN: at, MCP_ORIGIN: at });
    expect((await send(`${at}/mcp`, { method: 'POST', body: '{}' }, env)).status).toBe(401);
    expect((await send(`${at}/.well-known/oauth-authorization-server`, {}, env)).status).toBe(200);
    expect((await send(`${at}/api/v1/config`, {}, env)).status).toBe(200);
  });
});

describe('a whole connection, through the real gateway', () => {
  const b64 = (b: ArrayBuffer) =>
    btoa(String.fromCharCode(...new Uint8Array(b)))
      .replaceAll('+', '-')
      .replaceAll('/', '_')
      .replaceAll('=', '');
  const cookies = (r: Response) => r.headers.getSetCookie().map((c) => c.split(';')[0] ?? '').join('; '); // prettier-ignore
  const to = (r: Response) => new URL(r.headers.get('Location') ?? 'missing:');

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
      resource: `${SITE}/mcp`,
    });
    const start = await send(`${MCP}/authorize?${query.toString()}`, {}, env);
    expect(to(start).href).toContain(`redirect_uri=${encodeURIComponent(`${MCP}/callback`)}`);
    const back = form({ code: 'one-time-code', state: to(start).searchParams.get('state') ?? '' });
    const page = await send(`${MCP}/callback?${back.toString()}`, { headers: { Cookie: cookies(start) } }, env);
    const body = form({ handle: /name="handle" value="([^"]*)"/.exec(await page.text())?.[1] ?? '', action: 'approve' });
    for (const s of scopes) body.append('scope', s);
    const done = await send(`${MCP}/authorize`, { method: 'POST', body, headers: { Cookie: cookies(page) } }, env);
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
      const res = await send(`${SITE}/mcp`, { method: 'POST', headers, body: JSON.stringify(message) }, env);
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
