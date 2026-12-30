import { afterEach, describe, expect, it, vi } from 'vitest';
import { MCP_ADMIN_GRANT_TTL, MCP_ALL_SCOPES } from '../../api/src/mcp/contract';
import { kvOn } from '../src/store';
import {
  authorizeUrl,
  callTool,
  client,
  connect,
  cookies,
  decide,
  env,
  location,
  openConsent,
  ORIGIN,
  REDIRECT,
  RESOURCE,
  rpc,
  send,
  signIn,
  token,
  toolNames,
} from './helpers/flow';

const CYCLEUNI = 'https://cycleuni.com';
const METADATA = 'https://unicou.app/.well-known/oauth-protected-resource/mcp';
const TEACHER = ['student', 'teacher'] as const;

afterEach(() => env.API.testSettings({ enabled: true, adminPasskeyRequired: true }));

/** Where CycleUni sends people back to: not our own page, but the address that passes them on to it. */
const CALLBACK = `${ORIGIN}/auth/callback`;

describe('discovery', () => {
  it('one address, on the App’s own domain, sends a client without a token to the metadata', async () => {
    expect(RESOURCE).toBe('https://unicou.app/mcp');
    const metadata = await (await send(METADATA)).json<Record<string, unknown>>();
    expect(metadata).toMatchObject({ resource: RESOURCE, authorization_servers: [ORIGIN] });
    // Which permissions make sense depends on the person: the consent page offers them.
    expect(metadata.scopes_supported).toBeUndefined();

    const refused = await send(RESOURCE, { method: 'POST', body: '{}' });
    expect(refused.status).toBe(401);
    expect(refused.headers.get('WWW-Authenticate')).toContain(`resource_metadata="${METADATA}"`);
    expect(refused.headers.get('WWW-Authenticate')).not.toContain('scope=');
  });

  it('answers nothing outside /mcp', async () => {
    for (const path of ['/', '/authorize', '/callback', '/oauth/token', '/mcp/', '/mcp/nothing']) {
      expect((await send(path)).status, path).toBe(404);
    }
  });

  it('describes the authorization server: S256 only, client metadata documents, no registration', async () => {
    const metadata = await (await send('/.well-known/oauth-authorization-server')).json<Record<string, unknown>>();
    expect(metadata).toMatchObject({
      issuer: ORIGIN,
      authorization_endpoint: `${RESOURCE}/authorize`,
      token_endpoint: `${RESOURCE}/oauth/token`,
      code_challenge_methods_supported: ['S256'],
      client_id_metadata_document_supported: true,
      scopes_supported: [...MCP_ALL_SCOPES, 'offline_access'],
    });
    expect(metadata.registration_endpoint).toBeUndefined();
  });

  it('registers clients only when DCR_ENABLED is "1"', async () => {
    const init = {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ redirect_uris: [REDIRECT], client_name: 'x', token_endpoint_auth_method: 'none' }),
    };
    expect((await send('/mcp/oauth/register', init)).status).toBe(404);
    const on = { ...env, API: env.API, DCR_ENABLED: '1' };
    expect((await send('/mcp/oauth/register', init, on)).status).toBe(201);
    const metadata = await (await send('/.well-known/oauth-authorization-server', {}, on)).json<Record<string, unknown>>();
    expect(metadata.registration_endpoint).toBe(`${RESOURCE}/oauth/register`);
  });
});

describe('the whole flow', () => {
  it.each([
    ['student', 'list_my_courses'],
    ['teacher', 'list_my_courses'],
    ['admin', 'get_overview'],
  ] as const)('%s: sign-in, consent, token, tools/list, tools/call', async (kind, name) => {
    const { userId, tokens } = await connect([kind]);
    expect(tokens.scope).toBe(`${kind}:read`);
    expect(await toolNames(tokens.access_token)).toContain(name);

    await env.API.testRoute(userId, 'GET /courses', 200, { results: [{ id: 'c1', role: kind === 'teacher' ? 'owner' : 'student' }] });
    await env.API.testRoute(userId, 'GET /admin/overview', 200, { users: { student: 3 } });
    const result = await callTool(tokens.access_token, name);
    expect(result.isError).toBeFalsy();
    expect(result.content[0]?.text).toContain(kind === 'admin' ? '"student":3' : '"c1"');
  });

  it('in a browser that was signed out of UniCou, CycleUni is asked for a new sign-in', async () => {
    const consent = await openConsent(['student'], { headers: { Cookie: 'a=1; uc_signed_out=1798000000000' } });
    expect(Object.fromEntries(location(consent.start).searchParams)).toMatchObject({ prompt: 'login', fresh: '1' });
  });

  it('gives the API the code and our verifier, then only what was approved', async () => {
    const consent = await openConsent([...TEACHER], { scope: 'teacher:read teacher:draft admin:audit offline_access' });
    const to = location(consent.start);
    expect(to.origin + to.pathname).toBe(`${CYCLEUNI}/account/authorize`);
    expect(Object.fromEntries(to.searchParams)).toMatchObject({
      client_id: 'unicou',
      redirect_uri: CALLBACK,
      code_challenge_method: 'S256',
    });
    // How the address all of UniCou shares knows whose answer it is (api/src/lib/signInCallback.ts).
    expect(to.searchParams.get('state')).toMatch(/^mcp\../);
    expect(to.searchParams.has('prompt')).toBe(false);
    expect((await env.API.testLog(consent.userId)).map((e) => e.rpc)).toEqual(['signIn']);

    // Not a scope of a role this person does not have, whatever the form says.
    const back = location(await decide(consent, 'approve', ['teacher:students', 'admin:read', 'root']));
    expect(back.origin + back.pathname).toBe(REDIRECT);
    expect(back.searchParams.get('state')).toBe('client-state');
    expect(back.searchParams.get('iss')).toBe(ORIGIN);

    const [signedIn, opened] = await env.API.testLog(consent.userId);
    if (signedIn?.rpc !== 'signIn' || opened?.rpc !== 'open') throw new Error('not opened');
    expect(signedIn.input).toMatchObject({ code: consent.userId, redirectUri: CALLBACK });
    expect(opened.input).toMatchObject({
      identity: `identity:${consent.userId}:1`,
      scopes: ['student:read', 'teacher:read', 'teacher:students'],
      clientName: 'Test client',
    });
    const digest = await crypto.subtle.digest('SHA-256', new TextEncoder().encode(signedIn.input.codeVerifier));
    const challenge = btoa(String.fromCharCode(...new Uint8Array(digest)))
      .replaceAll('+', '-')
      .replaceAll('/', '_')
      .replaceAll('=', '');
    expect(to.searchParams.get('code_challenge')).toBe(challenge);
  });

  it('works for a client known only by its metadata document', async () => {
    const id = 'https://ai.example/client.json';
    vi.spyOn(globalThis, 'fetch').mockImplementation(() =>
      Promise.resolve(
        Response.json({ client_id: id, client_name: 'Example AI', redirect_uris: [REDIRECT], token_endpoint_auth_method: 'none' }),
      ),
    );
    const { page, html } = await openConsent(['student'], { clientId: id });
    expect(page.status).toBe(200);
    expect(html).toContain('Example AI');
    expect(html).toContain('ai.example (domain confirmed)');
  });

  it('says so when the metadata document cannot be read', async () => {
    vi.spyOn(globalThis, 'fetch').mockImplementation(() => Promise.resolve(new Response(null, { status: 500 })));
    const { page, html } = await openConsent(['student'], { clientId: 'https://down.example/client.json' });
    expect(page.status).toBe(502);
    expect(html).toContain('could not be verified');
  });
});

describe('requests that are refused', () => {
  const refusedWith = async (params: Record<string, string | undefined>) =>
    location((await openConsent(['student'], { params })).page).searchParams.get('error');

  it('without PKCE, or with plain PKCE', async () => {
    expect(await refusedWith({ code_challenge: undefined, code_challenge_method: undefined })).toBe('invalid_request');
    expect(await refusedWith({ code_challenge_method: 'plain' })).toBe('invalid_request');
    expect(await refusedWith({ code_challenge_method: undefined })).toBe('invalid_request');
  });

  it('for a resource that is not ours; without one it is our only one', async () => {
    expect((await openConsent(['student'], { params: { resource: undefined } })).page.status).toBe(200);
    expect(await refusedWith({ resource: `${ORIGIN}/` })).toBe('invalid_target');
    expect(await refusedWith({ resource: 'https://evil.example/mcp' })).toBe('invalid_target');
  });

  it('with an unknown client or redirect URI, without redirecting there', async () => {
    for (const params of [{ client_id: 'nobody' }, { redirect_uri: 'https://evil.example/cb' }]) {
      const { page } = await openConsent(['student'], { params });
      expect(page.status).toBe(400);
      expect(page.headers.get('Location')).toBeNull();
    }
  });

  it('with a wrong PKCE verifier', async () => {
    const consent = await openConsent(['student']);
    const back = location(await decide(consent, 'approve'));
    const { status, body } = await token({
      grant_type: 'authorization_code',
      code: back.searchParams.get('code') ?? '',
      redirect_uri: REDIRECT,
      client_id: consent.clientId,
      code_verifier: 'x'.repeat(43),
      resource: RESOURCE,
    });
    expect(status).toBe(400);
    expect(body.error).toBe('invalid_grant');
  });

  it('while UniCou has connections switched off', async () => {
    await env.API.testSettings({ enabled: false });
    const { page, html } = await openConsent(['student']);
    expect(page.status).toBe(503);
    expect(html).toContain('switched off');
  });

  it('too often from one address', async () => {
    const headers = { 'CF-Connecting-IP': '203.0.113.9' };
    let last = 0;
    for (let i = 0; i < 70 && last !== 429; i++) last = (await send('/mcp/authorize', { headers })).status;
    expect(last).toBe(429);
  });
});

describe('the consent page', () => {
  it('takes an answer only from a page the person sees, not from a script or a frame on the App’s pages', async () => {
    const consent = await openConsent(['student']);
    expect(consent.html).toContain('action="/mcp/authorize"');
    const post = (mode: string, dest: string) =>
      send('/mcp/authorize', {
        method: 'POST',
        body: new URLSearchParams({ handle: consent.handle, action: 'approve' }),
        headers: { Cookie: consent.cookie, 'Sec-Fetch-Site': 'same-origin', 'Sec-Fetch-Mode': mode, 'Sec-Fetch-Dest': dest },
      });
    expect((await post('cors', 'empty')).status).toBe(400);
    expect((await post('navigate', 'iframe')).status).toBe(400);
    expect(location(await post('navigate', 'document')).searchParams.has('code')).toBe(true);
  });

  it('escapes what the client says about itself', async () => {
    const name = `<script>alert(1)</script>"><img src=x>\u202E`;
    const { html, page } = await openConsent(['student'], { clientId: await client(name) });
    expect(html).not.toContain('<script');
    expect(html).not.toContain('<img');
    expect(html).not.toContain('\u202E');
    expect(html).toContain('&lt;script&gt;');
    const csp = page.headers.get('Content-Security-Policy') ?? '';
    expect(csp).toContain("default-src 'none'");
    expect(csp).toContain("frame-ancestors 'none'");
    expect(csp).not.toContain('unsafe-inline');
    // Would let a browser block the redirect to CycleUni or to the app (see pages.ts).
    expect(csp).not.toContain('form-action');
    expect(page.headers.get('X-Frame-Options')).toBe('DENY');
    expect(page.headers.get('Cache-Control')).toBe('no-store');
    expect(page.headers.get('Cross-Origin-Opener-Policy')).toBeNull();
  });

  const box = (html: string, scope: string) => new RegExp(`<input[^>]*value="${scope}"[^>]*>`).exec(html)?.[0] ?? '';

  const PERSONAS = [
    [['me', 'student'], 9],
    [['me', 'teacher'], 13],
    [['me', 'student', 'teacher'], 18],
    [['me', 'student', 'teacher', 'admin'], 22],
  ] as const;
  it.each(PERSONAS)('offers %s exactly the permissions of those roles, and names the account', async (kinds, count) => {
    const { html } = await openConsent([...kinds], { scope: MCP_ALL_SCOPES.join(' ') });
    const offered = [...html.matchAll(/name="scope" value="(\w+):/g)].map((m) => m[1]);
    expect(offered).toHaveLength(count);
    expect([...new Set(offered)]).toEqual(kinds);
    expect(html).toContain('Test &lt;Person&gt;');
  });

  it('the first of each role is fixed; announcements and everything of an administrator are never ticked', async () => {
    const { html } = await openConsent(['student', 'teacher', 'admin'], { scope: 'teacher:draft teacher:announce admin:read admin:audit' });
    for (const scope of ['student:read', 'teacher:read']) expect(box(html, scope)).toMatch(/checked.*disabled/);
    expect(box(html, 'teacher:draft')).toContain('checked');
    for (const scope of ['student:records', 'teacher:students', 'teacher:announce', 'admin:read', 'admin:people', 'admin:audit']) {
      expect(box(html, scope), scope).not.toBe('');
      expect(box(html, scope), scope).not.toMatch(/checked|disabled/);
    }
    expect(html.match(/The app asked for this/g)).toHaveLength(3);
    expect(html).toContain('personal data');
    expect(html).toContain('at most 8 hours');
  });

  it('what changes something of the person is offered, asked for or not, and never ticked beforehand', async () => {
    const { html } = await openConsent(['me', 'teacher'], { scope: 'me:timetable teacher:content teacher:grades' });
    for (const scope of ['me:timetable', 'me:settings', 'teacher:content', 'teacher:grades', 'teacher:roster']) {
      expect(box(html, scope), scope).not.toBe('');
      expect(box(html, scope), scope).not.toMatch(/checked|disabled/);
    }
    expect(html.match(/The app asked for this/g)).toHaveLength(3);
  });

  it('works for a client that names no scope, as most will', async () => {
    const consent = await openConsent([...TEACHER]);
    expect(consent.html.match(/checked/g)).toHaveLength(2);
    await decide(consent, 'approve', ['teacher:draft']);
    const opened = (await env.API.testLog(consent.userId)).find((e) => e.rpc === 'open');
    expect(opened?.input.scopes).toEqual(['student:read', 'teacher:read', 'teacher:draft']);
  });

  it('is in Chinese or English, and warns about a program on this computer', async () => {
    const loopback = 'http://127.0.0.1:33418/cb';
    const { html } = await openConsent(['student'], {
      clientId: await client('VS Code', loopback),
      params: { redirect_uri: loopback },
      headers: { 'Accept-Language': 'zh-TW,zh;q=0.9,en;q=0.8' },
    });
    expect(html).toContain('<html lang="zh-TW">');
    expect(html).toContain('要讓「VS Code」連接 UniCou 嗎？');
    expect(html).toContain('回到這台電腦上的程式');
  });
});

describe('the decision', () => {
  it('unticked scopes hide their tools and are answered with a step-up challenge', async () => {
    const { tokens } = await connect(['teacher'], ['teacher:draft', 'offline_access']);
    expect(tokens.scope).toContain('offline_access');
    const names = await toolNames(tokens.access_token);
    expect(names).toContain('create_question_draft');
    expect(names).not.toContain('list_students');
    expect(names).not.toContain('publish_announcement');

    const refused = await rpc(tokens.access_token, 'tools/call', { name: 'list_students', arguments: {} });
    expect(refused.status).toBe(403);
    const challenge = refused.headers.get('WWW-Authenticate') ?? '';
    expect(challenge).toContain('error="insufficient_scope"');
    expect(challenge).toContain('scope="teacher:read teacher:draft teacher:students"');
  });

  it('a tool of a role the person does not have is unknown, not something to ask permission for', async () => {
    const { tokens } = await connect(['student']);
    for (const name of ['list_students', 'search_users', 'no_such_tool']) {
      const answer = await rpc(tokens.access_token, 'tools/call', { name, arguments: {} });
      expect(answer.status, name).not.toBe(403);
      expect(answer.headers.get('WWW-Authenticate')).toBeNull();
      expect(await answer.text()).toContain('not found');
    }
  });

  it('a refusal goes back to the client, and nothing is opened', async () => {
    const consent = await openConsent(['student']);
    const to = location(await decide(consent, 'deny'));
    expect((await env.API.testLog(consent.userId)).map((e) => e.rpc)).toEqual(['signIn']);
    expect(to.origin + to.pathname).toBe(REDIRECT);
    expect(Object.fromEntries(to.searchParams)).toMatchObject({ error: 'access_denied', state: 'client-state', iss: ORIGIN });
  });

  it('a forged, foreign or used handle is refused', async () => {
    const consent = await openConsent(['student']);
    expect((await decide({ ...consent, handle: 'forged' }, 'approve')).status).toBe(400);
    expect((await decide({ ...consent, cookie: '' }, 'approve')).status).toBe(400);
    const other = await openConsent(['student']);
    expect((await decide({ handle: consent.handle, cookie: other.cookie }, 'approve')).status).toBe(400);
    expect((await decide(consent, 'approve')).status).toBe(303);
    expect((await decide(consent, 'approve')).status).toBe(400);
  });

  it('a callback from another browser, or a second time, is refused', async () => {
    const { start } = await openConsent(['student'], { headers: { Cookie: 'none=1' } });
    const state = location(start).searchParams.get('state') ?? '';
    expect((await send(`/mcp/callback?code=x&state=${state}`)).status).toBe(400);
    const other = (await openConsent(['student'])).start;
    // openConsent has been back with it once.
    expect((await signIn(other, crypto.randomUUID())).status).toBe(400);
  });

  it('cancelling at CycleUni goes back to the client as access_denied', async () => {
    const { clientId } = await openConsent(['student']);
    const start = await send(
      authorizeUrl({
        response_type: 'code',
        client_id: clientId,
        redirect_uri: REDIRECT,
        code_challenge: 'x'.repeat(43),
        code_challenge_method: 'S256',
        resource: RESOURCE,
      }),
    );
    const state = location(start).searchParams.get('state') ?? '';
    const back = await send(`/mcp/callback?error=access_denied&state=${state}`, { headers: { Cookie: cookies(start) } });
    expect(location(back).searchParams.get('error')).toBe('access_denied');
  });
});

describe('admin permissions', () => {
  const ALL = ['student', 'teacher', 'admin'] as const;
  const opened = async (userId: string) => (await env.API.testLog(userId)).flatMap((e) => (e.rpc === 'open' ? [e.input] : []));

  it('ask for a fresh sign-in, with a passkey when one is required, and open nothing before it', async () => {
    const approve = async () => {
      const consent = await openConsent(['admin']);
      const approved = await decide(consent, 'approve');
      expect(await opened(consent.userId)).toEqual([]);
      return location(approved).searchParams;
    };
    expect(Object.fromEntries(await approve())).toMatchObject({ prompt: 'login', require: 'passkey' });
    await env.API.testSettings({ adminPasskeyRequired: false });
    const relaxed = await approve();
    expect(relaxed.get('prompt')).toBe('login');
    expect(relaxed.has('require')).toBe(false);
  });

  it('use the second sign-in, bring admin:read along, and drop offline_access', async () => {
    const consent = await openConsent([...ALL], { scope: 'offline_access' });
    const done = await signIn(await decide(consent, 'approve', ['admin:audit']), consent.userId);
    expect(location(done).origin + location(done).pathname).toBe(REDIRECT);
    expect(await opened(consent.userId)).toMatchObject([
      { identity: `identity:${consent.userId}:2`, scopes: ['student:read', 'teacher:read', 'admin:read', 'admin:audit'] },
    ]);
  });

  it('are refused when somebody else signs in the second time', async () => {
    const consent = await openConsent([...ALL]);
    const other = crypto.randomUUID();
    const page = await signIn(await decide(consent, 'approve', ['admin:read']), other);
    expect(page.status).toBe(403);
    expect(await page.text()).toContain('another account');
    expect([...(await opened(consent.userId)), ...(await opened(other))]).toEqual([]);
  });

  it('left unticked, the administrator connects like any teacher, for as long', async () => {
    const { userId, tokens } = await connect([...ALL], ['teacher:draft']);
    expect((await opened(userId))[0]?.scopes).toEqual(['student:read', 'teacher:read', 'teacher:draft']);
    expect(tokens.refresh_token).toBeDefined();
    // Known to be an administrator: here asking for the permission makes sense.
    const refused = await rpc(tokens.access_token, 'tools/call', { name: 'search_users', arguments: {} });
    expect(refused.status).toBe(403);
    expect(refused.headers.get('WWW-Authenticate')).toContain('scope="student:read teacher:read teacher:draft admin:people"');
  });
});

describe('accounts the API turns away', () => {
  const refuse = async (answers: Record<string, string>) => {
    const userId = crypto.randomUUID();
    await env.API.testAnswer(userId, answers);
    const consent = await openConsent(['student'], { userId });
    const page = 'open' in answers ? await decide(consent, 'approve') : consent.page;
    return { page, html: await page.text() };
  };

  it('a role lost while the page was open: says so and offers the way back', async () => {
    const { page, html } = await refuse({ open: 'role_not_allowed' });
    expect(page.status).toBe(403);
    expect(html).toContain('role has just changed');
    expect(html).toContain(`href="${REDIRECT}?error=access_denied`);
  });

  it('terms not accepted: links to UniCou', async () => {
    const { page, html } = await refuse({ signIn: 'terms_required' });
    expect(page.status).toBe(403);
    expect(html).toContain('href="https://unicou.app"');
  });

  it('the API down: try again later', async () => {
    expect((await refuse({ signIn: 'throw' })).page.status).toBe(503);
    expect((await refuse({ open: 'throw' })).page.status).toBe(503);
  });
});

describe('tokens', () => {
  it('students and teachers: one hour with a refresh token, which asks the API and rotates the ticket', async () => {
    const { userId, clientId, tokens } = await connect(['teacher']);
    expect(tokens.expires_in).toBe(3600);
    const refresh = (refreshToken: string | undefined) =>
      token({ grant_type: 'refresh_token', refresh_token: refreshToken ?? '', client_id: clientId, resource: RESOURCE });

    // An outage does not end the connection.
    await env.API.testAnswer(userId, { renew: 'throw' });
    const down = await refresh(tokens.refresh_token);
    expect([down.status, down.body.error]).toEqual([503, 'temporarily_unavailable']);

    await env.API.testAnswer(userId, { renew: null });
    const renewed = await refresh(tokens.refresh_token);
    expect(renewed.status).toBe(200);
    await callTool(renewed.body.access_token, 'list_my_courses');
    const calls = (await env.API.testLog(userId)).filter((e) => e.rpc === 'call');
    expect(calls.map((e) => e.ticket)).toEqual([`ticket-2:${userId}`]);

    await env.API.testAnswer(userId, { renew: 'revoked' });
    const over = await refresh(renewed.body.refresh_token);
    expect([over.status, over.body.error]).toEqual([400, 'invalid_grant']);
    // For good: the grant is gone.
    await env.API.testAnswer(userId, { renew: null });
    expect((await refresh(renewed.body.refresh_token)).status).toBe(400);
  });

  it('a refresh moves the end of the grant to that of the new ticket', async () => {
    const userId = crypto.randomUUID();
    // About to end when it is refreshed.
    await env.API.testAnswer(userId, { ttl: 100, renewedTtl: 5000 });
    const { clientId, tokens } = await connect(['student'], [], userId);
    const grantEnd = async () => {
      const kv = kvOn(env.OAUTH_STORE);
      const [key] = (await kv.list({ prefix: `grant:${userId}:` })).keys;
      const grant = await kv.get<{ expiresAt: number }>(key?.name ?? '', 'json');
      return (grant?.expiresAt ?? 0) - Math.floor(Date.now() / 1000);
    };
    expect(await grantEnd()).toBeLessThanOrEqual(100);
    const { status } = await token({
      grant_type: 'refresh_token',
      refresh_token: tokens.refresh_token ?? '',
      client_id: clientId,
      resource: RESOURCE,
    });
    expect(status).toBe(200);
    expect(await grantEnd()).toBeGreaterThan(4900);
  });

  it('administrators: eight hours, no refresh token', async () => {
    const { tokens } = await connect(['admin']);
    expect(tokens.expires_in).toBe(MCP_ADMIN_GRANT_TTL);
    expect(tokens.refresh_token).toBeUndefined();
    // One admin permission is enough, whatever else was approved.
    expect((await connect(['teacher', 'admin'], ['admin:people'])).tokens.refresh_token).toBeUndefined();
  });

  it('asked for with fewer scopes, an administrator’s stay without a refresh token', async () => {
    const consent = await openConsent(['teacher', 'admin']);
    const back = location(await signIn(await decide(consent, 'approve', ['admin:read']), consent.userId));
    const { body } = await token({
      grant_type: 'authorization_code',
      code: back.searchParams.get('code') ?? '',
      redirect_uri: REDIRECT,
      client_id: consent.clientId,
      code_verifier: consent.verifier,
      resource: RESOURCE,
      scope: 'teacher:read',
    });
    expect(body.refresh_token).toBeUndefined();
  });

  it('never outlive the ticket', async () => {
    const userId = crypto.randomUUID();
    await env.API.testAnswer(userId, { ttl: 1000 });
    const { tokens } = await connect(['admin'], [], userId);
    expect(tokens.expires_in).toBeLessThanOrEqual(1000);
  });

  it('stop at once when the API says the connection is over', async () => {
    const { userId, tokens } = await connect(['student']);
    await env.API.testAnswer(userId, { check: 'revoked' });
    const refused = await rpc(tokens.access_token, 'tools/list');
    expect(refused.status).toBe(401);
    expect(refused.headers.get('WWW-Authenticate')).toContain('error="invalid_token"');
    await env.API.testAnswer(userId, { check: 'unavailable' });
    expect((await rpc(tokens.access_token, 'tools/list')).status).toBe(503);
  });

  it('are limited per person', async () => {
    const { tokens } = await connect(['student']);
    let last: Response | undefined;
    // The count starts again on the minute, so a run across that moment may get two full allowances of 60 first.
    for (let i = 0; i < 125 && last?.status !== 429; i++) last = await rpc(tokens.access_token, 'ping');
    expect(last?.status).toBe(429);
    expect(last?.headers.get('Retry-After')).toBe('60');
  });
});

describe('the site', () => {
  it('tells a browser where the guide is, and has nothing to index', async () => {
    const nothing = await send('/');
    expect(nothing.status).toBe(404);
    expect(nothing.headers.get('X-Robots-Tag')).toContain('noindex');
    expect(nothing.headers.get('X-Content-Type-Options')).toBe('nosniff');
    expect((await send(authorizeUrl({}))).status).toBe(400);
    for (const path of ['/student', '/teacher', '/admin']) expect((await send(path)).status).toBe(404);
    const browser = await send(RESOURCE, { headers: { Accept: 'text/html,*/*' } });
    expect(browser.headers.get('Location')).toBe(env.GUIDE_URL);
  });
});
