import { afterEach, describe, expect, it, vi } from 'vitest';
import { MCP_GRANT_TTL, MCP_KINDS, MCP_SCOPES } from '../../api/src/mcp/contract';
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
  rpc,
  send,
  signIn,
  token,
  toolNames,
} from './helpers/flow';

const SMALLEST = { student: 'list_my_courses', teacher: 'list_my_courses', admin: 'get_overview' } as const;

afterEach(() => env.API.testSettings({ enabled: true, adminPasskeyRequired: true }));

describe('discovery', () => {
  it.each(MCP_KINDS)('describes /%s and sends a client without a token there', async (kind) => {
    const metadataUrl = `${ORIGIN}/.well-known/oauth-protected-resource/${kind}`;
    const metadata = await (await send(metadataUrl)).json();
    expect(metadata).toMatchObject({
      resource: `${ORIGIN}/${kind}`,
      authorization_servers: [ORIGIN],
      scopes_supported: [MCP_SCOPES[kind][0]],
    });

    const refused = await send(`/${kind}`, { method: 'POST', body: '{}' });
    expect(refused.status).toBe(401);
    expect(refused.headers.get('WWW-Authenticate')).toContain(`resource_metadata="${metadataUrl}"`);
    expect(refused.headers.get('WWW-Authenticate')).toContain(`scope="${MCP_SCOPES[kind][0]}"`);
  });

  it('describes the authorization server: S256 only, client metadata documents, no registration', async () => {
    const metadata = await (await send('/.well-known/oauth-authorization-server')).json<Record<string, unknown>>();
    expect(metadata).toMatchObject({
      issuer: ORIGIN,
      code_challenge_methods_supported: ['S256'],
      client_id_metadata_document_supported: true,
      scopes_supported: [...Object.values(MCP_SCOPES).flat(), 'offline_access'],
    });
    expect(metadata.registration_endpoint).toBeUndefined();
  });

  it('registers clients only when DCR_ENABLED is "1"', async () => {
    const init = {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ redirect_uris: [REDIRECT], client_name: 'x', token_endpoint_auth_method: 'none' }),
    };
    expect((await send('/oauth/register', init)).status).toBe(404);
    const on = { ...env, API: env.API, DCR_ENABLED: '1' };
    expect((await send('/oauth/register', init, on)).status).toBe(201);
    const metadata = await (await send('/.well-known/oauth-authorization-server', {}, on)).json<Record<string, unknown>>();
    expect(metadata.registration_endpoint).toBe(`${ORIGIN}/oauth/register`);
  });
});

describe('the whole flow', () => {
  it.each(MCP_KINDS)('%s: consent, sign-in, token, tools/list, tools/call', async (kind) => {
    const { userId, tokens } = await connect(kind);
    expect(tokens.scope.split(' ')).toEqual([MCP_SCOPES[kind][0]]);
    const names = await toolNames(kind, tokens.access_token);
    expect(names).toContain(SMALLEST[kind]);

    await env.API.testRoute(userId, 'GET /courses', 200, { results: [{ id: 'c1', role: kind === 'teacher' ? 'owner' : 'student' }] });
    await env.API.testRoute(userId, 'GET /admin/overview', 200, { users: { student: 3 } });
    const result = await callTool(kind, tokens.access_token, SMALLEST[kind]);
    expect(result.isError).toBeFalsy();
    expect(result.content[0]?.text).toContain(kind === 'admin' ? '"student":3' : '"c1"');
  });

  it('gives the API the code, our verifier and only the approved scopes of this server', async () => {
    const userId = crypto.randomUUID();
    const consent = await openConsent('teacher', { scope: 'teacher:read teacher:draft student:read admin:audit offline_access' });
    const approved = await decide(consent, 'approve', ['teacher:students', 'admin:read']);
    const to = location(approved);
    expect(to.origin + to.pathname).toBe('https://cycleuni.com/account/authorize');
    expect(Object.fromEntries(to.searchParams)).toMatchObject({
      client_id: 'unicou',
      redirect_uri: `${ORIGIN}/callback`,
      code_challenge_method: 'S256',
    });
    expect(to.searchParams.has('prompt')).toBe(false);

    const back = location(await signIn(approved, userId));
    expect(back.origin + back.pathname).toBe(REDIRECT);
    expect(back.searchParams.get('state')).toBe('client-state');
    expect(back.searchParams.get('iss')).toBe(ORIGIN);

    const [redeemed] = await env.API.testLog(userId);
    if (redeemed?.rpc !== 'redeem') throw new Error('not redeemed');
    expect(redeemed.input).toMatchObject({
      code: userId,
      kind: 'teacher',
      redirectUri: `${ORIGIN}/callback`,
      scopes: ['teacher:read', 'teacher:students'],
      clientName: 'Test client',
    });
    const digest = await crypto.subtle.digest('SHA-256', new TextEncoder().encode(redeemed.input.codeVerifier));
    const challenge = btoa(String.fromCharCode(...new Uint8Array(digest)))
      .replaceAll('+', '-')
      .replaceAll('/', '_')
      .replaceAll('=', '');
    expect(to.searchParams.get('code_challenge')).toBe(challenge);
  });

  it('asks an administrator for a fresh sign-in, with a passkey when one is required', async () => {
    const ask = async () => location(await decide(await openConsent('admin'), 'approve')).searchParams;
    expect(Object.fromEntries(await ask())).toMatchObject({ prompt: 'login', require: 'passkey' });
    await env.API.testSettings({ adminPasskeyRequired: false });
    const relaxed = await ask();
    expect(relaxed.get('prompt')).toBe('login');
    expect(relaxed.has('require')).toBe(false);
  });

  it('works for a client known only by its metadata document', async () => {
    const id = 'https://ai.example/client.json';
    vi.spyOn(globalThis, 'fetch').mockImplementation(() =>
      Promise.resolve(
        Response.json({ client_id: id, client_name: 'Example AI', redirect_uris: [REDIRECT], token_endpoint_auth_method: 'none' }),
      ),
    );
    const { page, html } = await openConsent('student', { clientId: id });
    expect(page.status).toBe(200);
    expect(html).toContain('Example AI');
    expect(html).toContain('ai.example (domain confirmed)');
  });

  it('says so when the metadata document cannot be read', async () => {
    vi.spyOn(globalThis, 'fetch').mockImplementation(() => Promise.resolve(new Response(null, { status: 500 })));
    const { page, html } = await openConsent('student', { clientId: 'https://down.example/client.json' });
    expect(page.status).toBe(502);
    expect(html).toContain('could not be verified');
  });
});

describe('requests that are refused', () => {
  const refusedWith = async (params: Record<string, string | undefined>) =>
    location((await openConsent('student', { params })).page).searchParams.get('error');

  it('without PKCE, or with plain PKCE', async () => {
    expect(await refusedWith({ code_challenge: undefined, code_challenge_method: undefined })).toBe('invalid_request');
    expect(await refusedWith({ code_challenge_method: 'plain' })).toBe('invalid_request');
    expect(await refusedWith({ code_challenge_method: undefined })).toBe('invalid_request');
  });

  it('without a resource, or for one that is not ours', async () => {
    expect(await refusedWith({ resource: undefined })).toBe('invalid_target');
    expect(await refusedWith({ resource: `${ORIGIN}/other` })).toBe('invalid_target');
    expect(await refusedWith({ resource: 'https://evil.example/student' })).toBe('invalid_target');
  });

  it('with an unknown client or redirect URI, without redirecting there', async () => {
    for (const params of [{ client_id: 'nobody' }, { redirect_uri: 'https://evil.example/cb' }]) {
      const { page } = await openConsent('student', { params });
      expect(page.status).toBe(400);
      expect(page.headers.get('Location')).toBeNull();
    }
  });

  it('with a wrong PKCE verifier', async () => {
    const consent = await openConsent('student');
    const back = location(await signIn(await decide(consent, 'approve'), crypto.randomUUID()));
    const { status, body } = await token({
      grant_type: 'authorization_code',
      code: back.searchParams.get('code') ?? '',
      redirect_uri: REDIRECT,
      client_id: consent.clientId,
      code_verifier: 'x'.repeat(43),
      resource: `${ORIGIN}/student`,
    });
    expect(status).toBe(400);
    expect(body.error).toBe('invalid_grant');
  });

  it('with the token of another server', async () => {
    const { tokens } = await connect('student');
    expect((await rpc('teacher', tokens.access_token, 'tools/list')).status).toBe(401);
    expect((await rpc('student', tokens.access_token, 'tools/list')).status).toBe(200);
  });

  it('while UniCou has connections switched off', async () => {
    await env.API.testSettings({ enabled: false });
    const { page, html } = await openConsent('student');
    expect(page.status).toBe(503);
    expect(html).toContain('switched off');
  });

  it('too often from one address', async () => {
    const headers = { 'CF-Connecting-IP': '203.0.113.9' };
    let last = 0;
    for (let i = 0; i < 70 && last !== 429; i++) last = (await send('/authorize', { headers })).status;
    expect(last).toBe(429);
  });
});

describe('the consent page', () => {
  it('escapes what the client says about itself', async () => {
    const name = `<script>alert(1)</script>"><img src=x>\u202E`;
    const { html, page } = await openConsent('student', { clientId: await client(name) });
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

  it('offers every scope of the server; the first is fixed and announcements are never ticked', async () => {
    const { html } = await openConsent('teacher', { scope: 'teacher:read teacher:draft teacher:announce' });
    expect(box(html, 'teacher:read')).toMatch(/checked.*disabled/);
    expect(box(html, 'teacher:draft')).toContain('checked');
    expect(box(html, 'teacher:students')).not.toBe('');
    expect(box(html, 'teacher:students')).not.toContain('checked');
    expect(box(html, 'teacher:announce')).not.toContain('checked');
    expect(html).toContain('The app asked for this');
    expect(html).toContain('personal data');
    expect(html).not.toContain('student:read');
  });

  it('is in Chinese or English, and warns about a program on this computer', async () => {
    const loopback = 'http://127.0.0.1:33418/cb';
    const { html } = await openConsent('student', {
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
    const { tokens } = await connect('teacher', ['teacher:draft', 'offline_access']);
    expect(tokens.scope).toContain('offline_access');
    const names = await toolNames('teacher', tokens.access_token);
    expect(names).toContain('create_question_draft');
    expect(names).not.toContain('list_students');
    expect(names).not.toContain('publish_announcement');

    const refused = await rpc('teacher', tokens.access_token, 'tools/call', { name: 'list_students', arguments: {} });
    expect(refused.status).toBe(403);
    const challenge = refused.headers.get('WWW-Authenticate') ?? '';
    expect(challenge).toContain('error="insufficient_scope"');
    expect(challenge).toContain('scope="teacher:read teacher:draft teacher:students"');
  });

  it('a refusal goes back to the client and asks nobody to sign in', async () => {
    const to = location(await decide(await openConsent('student'), 'deny'));
    expect(to.origin + to.pathname).toBe(REDIRECT);
    expect(Object.fromEntries(to.searchParams)).toMatchObject({ error: 'access_denied', state: 'client-state', iss: ORIGIN });
  });

  it('a forged, foreign or used handle is refused', async () => {
    const consent = await openConsent('student');
    expect((await decide({ ...consent, handle: 'forged' }, 'approve')).status).toBe(400);
    expect((await decide({ ...consent, cookie: '' }, 'approve')).status).toBe(400);
    const other = await openConsent('student');
    expect((await decide({ handle: consent.handle, cookie: other.cookie }, 'approve')).status).toBe(400);
    expect((await decide(consent, 'approve')).status).toBe(303);
    expect((await decide(consent, 'approve')).status).toBe(400);
  });

  it('a callback from another browser, or a second time, is refused', async () => {
    const approved = await decide(await openConsent('student'), 'approve');
    const state = location(approved).searchParams.get('state') ?? '';
    expect((await send(`/callback?code=x&state=${state}`)).status).toBe(400);
    expect((await signIn(approved, crypto.randomUUID())).status).toBe(303);
    expect((await signIn(approved, crypto.randomUUID())).status).toBe(400);
  });

  it('cancelling at CycleUni goes back to the client as access_denied', async () => {
    const approved = await decide(await openConsent('student'), 'approve');
    const state = location(approved).searchParams.get('state') ?? '';
    const back = await send(`/callback?error=access_denied&state=${state}`, { headers: { Cookie: cookies(approved) } });
    expect(location(back).searchParams.get('error')).toBe('access_denied');
  });
});

describe('accounts the API turns away', () => {
  const refuse = async (kind: 'student' | 'teacher' | 'admin', code: string) => {
    const userId = crypto.randomUUID();
    await env.API.testAnswer(userId, { redeem: code });
    const page = await signIn(await decide(await openConsent(kind), 'approve'), userId);
    return { page, html: await page.text() };
  };

  it('not an administrator: says which account is needed and offers the way back', async () => {
    const { page, html } = await refuse('admin', 'role_not_allowed');
    expect(page.status).toBe(403);
    expect(html).toContain('not an administrator');
    expect(html).toContain(`href="${REDIRECT}?error=access_denied`);
  });

  it('terms not accepted: links to UniCou', async () => {
    const { page, html } = await refuse('student', 'terms_required');
    expect(page.status).toBe(403);
    expect(html).toContain('href="https://unicou.app"');
  });

  it('the API down: try again later', async () => {
    expect((await refuse('student', 'throw')).page.status).toBe(503);
  });
});

describe('tokens', () => {
  it('students and teachers: one hour with a refresh token, which asks the API and rotates the ticket', async () => {
    const { userId, clientId, tokens } = await connect('teacher');
    expect(tokens.expires_in).toBe(3600);
    const refresh = (refreshToken: string | undefined) =>
      token({ grant_type: 'refresh_token', refresh_token: refreshToken ?? '', client_id: clientId, resource: `${ORIGIN}/teacher` });

    // An outage does not end the connection.
    await env.API.testAnswer(userId, { renew: 'throw' });
    const down = await refresh(tokens.refresh_token);
    expect([down.status, down.body.error]).toEqual([503, 'temporarily_unavailable']);

    await env.API.testAnswer(userId, { renew: null });
    const renewed = await refresh(tokens.refresh_token);
    expect(renewed.status).toBe(200);
    await callTool('teacher', renewed.body.access_token, 'list_my_courses');
    const calls = (await env.API.testLog(userId)).filter((e) => e.rpc === 'call');
    expect(calls.map((e) => e.ticket)).toEqual([`ticket-2:${userId}`]);

    await env.API.testAnswer(userId, { renew: 'revoked' });
    const over = await refresh(renewed.body.refresh_token);
    expect([over.status, over.body.error]).toEqual([400, 'invalid_grant']);
    // For good: the grant is gone.
    await env.API.testAnswer(userId, { renew: null });
    expect((await refresh(renewed.body.refresh_token)).status).toBe(400);
  });

  it('administrators: eight hours, no refresh token', async () => {
    const { tokens } = await connect('admin');
    expect(tokens.expires_in).toBe(MCP_GRANT_TTL.admin);
    expect(tokens.refresh_token).toBeUndefined();
  });

  it('never outlive the ticket', async () => {
    const userId = crypto.randomUUID();
    await env.API.testAnswer(userId, { ttl: 1000 });
    const { tokens } = await connect('admin', [], userId);
    expect(tokens.expires_in).toBeLessThanOrEqual(1000);
  });

  it('stop at once when the API says the connection is over', async () => {
    const { userId, tokens } = await connect('student');
    await env.API.testAnswer(userId, { check: 'revoked' });
    const refused = await rpc('student', tokens.access_token, 'tools/list');
    expect(refused.status).toBe(401);
    expect(refused.headers.get('WWW-Authenticate')).toContain('error="invalid_token"');
    await env.API.testAnswer(userId, { check: 'unavailable' });
    expect((await rpc('student', tokens.access_token, 'tools/list')).status).toBe(503);
  });

  it('are limited per person', async () => {
    const { tokens } = await connect('student');
    let last: Response | undefined;
    for (let i = 0; i < 70 && last?.status !== 429; i++) last = await rpc('student', tokens.access_token, 'ping');
    expect(last?.status).toBe(429);
    expect(last?.headers.get('Retry-After')).toBe('60');
  });
});

describe('the site', () => {
  it('has a guide, a health check, and nothing to index', async () => {
    expect((await send('/')).headers.get('Location')).toBe(env.GUIDE_URL);
    const health = await send('/health');
    expect(await health.json()).toEqual({ ok: true });
    expect(health.headers.get('X-Robots-Tag')).toContain('noindex');
    expect(health.headers.get('X-Content-Type-Options')).toBe('nosniff');
    expect(await (await send('/robots.txt')).text()).toContain('Disallow: /');
    expect((await send(authorizeUrl({}))).status).toBe(400);
    expect((await send('/student/anything')).status).toBe(404);
  });
});
