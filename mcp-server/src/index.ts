import { Hono } from 'hono';
import { secureHeaders } from 'hono/secure-headers';
import { decideConsent, finishSignIn, flow, startSignIn } from './authorize';
import type { Env } from './env';
import { originRefused } from './mcp';
import { oauth } from './oauth';
import { kvOn } from './store';

export { OAuthStore } from './store';

const app = new Hono<{ Bindings: Env }>();

app.use(
  secureHeaders({
    // Some AI apps run the authorization in a pop-up; `same-origin` would cut it off from the window that opened it.
    crossOriginOpenerPolicy: false,
    // MCP clients in a browser read these answers from their own origin.
    crossOriginResourcePolicy: false,
    // Nothing leaves in a Referer: /callback's URL holds a code.
    referrerPolicy: 'no-referrer',
    // The pages set their own.
    xFrameOptions: false,
  }),
);
app.use(async (c, next) => {
  await next();
  c.header('X-Robots-Tag', 'noindex, nofollow');
});

// RESOURCE_URL shares its origin with the App. Only the MCP server answers there, whatever routes are added later.
app.use(async (c, next) => {
  const { origin, pathname } = new URL(c.req.url);
  if (origin === c.env.PUBLIC_ORIGIN || pathname === '/mcp' || pathname === '/.well-known/oauth-protected-resource/mcp') return next();
  return c.json({ error: 'not_found' }, 404);
});

app.get('/', (c) => c.redirect(c.env.GUIDE_URL, 302));
app.get('/health', (c) => c.json({ ok: true }));
app.get('/robots.txt', (c) => c.text('User-agent: *\nDisallow: /\n'));

app.get('/authorize', (c) => flow(c.req.raw, c.env, startSignIn));
app.post('/authorize', (c) => flow(c.req.raw, c.env, decideConsent));
app.get('/callback', (c) => flow(c.req.raw, c.env, finishSignIn));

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
app.use('/oauth/*', async (c, next) => {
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

export default {
  fetch: (request, env, ctx) => app.fetch(request, { ...env, OAUTH_KV: kvOn(env.OAUTH_STORE) }, ctx),
} satisfies ExportedHandler<Env>;
