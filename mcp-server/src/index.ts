import { Hono } from 'hono';
import { secureHeaders } from 'hono/secure-headers';
import { decideConsent, finishSignIn, flow, startSignIn } from './authorize';
import type { Env, McpEnv } from './env';
import { originRefused } from './mcp';
import { oauth } from './oauth';
import { kvOn } from './store';

const app = new Hono<{ Bindings: Env }>();

app.use(
  secureHeaders({
    // Some AI apps run the authorization in a pop-up; `same-origin` would cut it off from the window that opened it.
    crossOriginOpenerPolicy: false,
    // MCP clients in a browser read these answers from their own origin.
    crossOriginResourcePolicy: false,
    // Nothing leaves in a Referer: /mcp/callback's URL holds a code.
    referrerPolicy: 'no-referrer',
    // The pages set their own.
    xFrameOptions: false,
  }),
);
app.use(async (c, next) => {
  await next();
  c.header('X-Robots-Tag', 'noindex, nofollow');
});

app.get('/mcp/authorize', (c) => flow(c.req.raw, c.env, startSignIn));
app.post('/mcp/authorize', (c) => flow(c.req.raw, c.env, decideConsent));
app.get('/mcp/callback', (c) => flow(c.req.raw, c.env, finishSignIn));

const serve = (request: Request, env: Env, ctx: ExecutionContext) => oauth(env).resourceServer.fetch(request, env, ctx);
app.all('/mcp', (c) => {
  // Someone who pastes the address into a browser wants to know what it is.
  if (c.req.method === 'GET' && !c.req.header('Authorization') && c.req.header('Accept')?.includes('text/html')) {
    return c.redirect(c.env.GUIDE_URL, 302);
  }
  return originRefused(c.req.raw) ?? serve(c.req.raw, c.env, c.executionCtx as ExecutionContext);
});
app.all('/.well-known/oauth-protected-resource/mcp', (c) => serve(c.req.raw, c.env, c.executionCtx as ExecutionContext));

// Everything else is the authorization server's: discovery, tokens, revocation, registration when it is on, and 404.
app.use('/mcp/oauth/*', async (c, next) => {
  const ip = c.req.header('CF-Connecting-IP') ?? 'unknown';
  if ((await c.env.TOKEN_LIMIT.limit({ key: ip })).success) return next();
  // Not `invalid_grant` or a 4xx an OAuth client gives up on: it should come back.
  return c.json({ error: 'temporarily_unavailable', error_description: 'Too many requests; wait a minute' }, 429, { 'Retry-After': '60' });
});
app.all('*', (c) => oauth(c.env).authorizationServer.fetch(c.req.raw, c.env, c.executionCtx as ExecutionContext));

app.onError((error, c) => {
  console.error(JSON.stringify({ event: 'unhandled', error: error.name }));
  return c.json({ error: 'server_error' }, 500);
});

// Hono files the routes into its router at the first match: now, when the isolate starts, not in its first request.
app.router.match('GET', '/');

/** The whole MCP server. The `unicou` Worker calls it for the addresses that are its own (api/src/mcp/site.ts). */
export function serveMcpSite(request: Request, env: McpEnv, ctx: ExecutionContext): Response | Promise<Response> {
  return app.fetch(request, { ...env, OAUTH_KV: kvOn(env.OAUTH_STORE) }, ctx);
}
