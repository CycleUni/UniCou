import {
  AuthorizationError,
  authorizationErrorRedirect,
  CimdFetchError,
  type AuthRequest,
  type OAuthHelpers,
} from '@cloudflare/workers-oauth-provider';
import { MCP_SCOPES, type McpKind } from '../../api/src/mcp/contract';
import { kindOf, type Env } from './env';
import { ask, log } from './gateway';
import { localeOf } from './i18n';
import { oauth, type Props } from './oauth';
import { StoreFull } from './store';
import { consentPage, errorPage, plainName } from './pages';

/** What waits in the store (encrypted) while the person signs in at CycleUni. */
interface Upstream {
  verifier: string;
}

/** The scopes of this server among `wanted`, always with the first one: nothing works without it. */
function scopesOf(kind: McpKind, wanted: readonly string[]): string[] {
  return MCP_SCOPES[kind].filter((scope, i) => i === 0 || wanted.includes(scope));
}

function redirect(location: string, headers = new Headers()): Response {
  headers.set('Location', location);
  headers.set('Cache-Control', 'no-store');
  // 303: what follows a posted form is a GET.
  return new Response(null, { status: 303, headers });
}

function base64url(bytes: Uint8Array): string {
  return btoa(String.fromCharCode(...bytes))
    .replaceAll('+', '-')
    .replaceAll('/', '_')
    .replaceAll('=', '');
}

async function pkce(): Promise<{ verifier: string; challenge: string }> {
  const verifier = base64url(crypto.getRandomValues(new Uint8Array(32)));
  const digest = await crypto.subtle.digest('SHA-256', new TextEncoder().encode(verifier));
  return { verifier, challenge: base64url(new Uint8Array(digest)) };
}

/** settings(), with "the API cannot be reached" as an answer. */
async function settings(env: Env): Promise<{ error: 'unavailable' | 'disabled' } | { error?: undefined; adminPasskeyRequired: boolean }> {
  try {
    const { enabled, adminPasskeyRequired } = await env.API.settings();
    return enabled ? { adminPasskeyRequired } : { error: 'disabled' };
  } catch {
    log({ event: 'api_unavailable' });
    return { error: 'unavailable' };
  }
}

/** Runs one step of the flow, and turns what it throws into a redirect to the client or a page of ours. */
export async function flow(
  request: Request,
  env: Env,
  step: (request: Request, env: Env, helpers: OAuthHelpers) => Promise<Response>,
): Promise<Response> {
  const locale = localeOf(request);
  const ip = request.headers.get('CF-Connecting-IP') ?? 'unknown';
  if (!(await env.AUTHORIZE_LIMIT.limit({ key: ip })).success) return errorPage(locale, 'rate_limited', 429);
  try {
    return await step(request, env, oauth(env).authorizationServer.getOAuthApi(env));
  } catch (error) {
    if (error instanceof AuthorizationError) {
      // Only set once the client and its redirect URI were validated: anything else would be an open redirect.
      return error.redirectTo ? redirect(error.redirectTo) : errorPage(locale, 'invalid_request', 400);
    }
    if (error instanceof CimdFetchError) return errorPage(locale, 'client_unreachable', 502);
    if (error instanceof StoreFull) {
      log({ event: 'store_full' });
      return errorPage(locale, 'unavailable', 503);
    }
    log({ event: 'authorize_failed', error: error instanceof Error ? error.name : 'unknown' });
    return errorPage(locale, 'internal', 500);
  }
}

/** GET /authorize: the consent page. */
export async function showConsent(request: Request, env: Env, helpers: OAuthHelpers): Promise<Response> {
  const locale = localeOf(request);
  const authRequest = await helpers.parseAuthRequest(request);
  const state = await settings(env);
  if (state.error) return errorPage(locale, state.error, 503);

  const kind = kindOf(env.PUBLIC_ORIGIN, authRequest.resource);
  if (!kind) return redirect(authorizationErrorRedirect(authRequest, 'invalid_target', 'resource must name one UniCou server'));
  // The library lets confidential clients go without PKCE; we ask it of everyone.
  if (!authRequest.codeChallenge || authRequest.codeChallengeMethod !== 'S256') {
    return redirect(authorizationErrorRedirect(authRequest, 'invalid_request', 'PKCE with S256 is required'));
  }

  const requested = scopesOf(kind, authRequest.scope);
  // Kept as asked: it is not on the page, and the client expects to see it granted.
  if (kind !== 'admin' && authRequest.scope.includes('offline_access')) requested.push('offline_access');
  const limited: AuthRequest = { ...authRequest, scope: requested };
  const about = await helpers.describeConsent(limited);
  const { handle, headers } = await helpers.beginConsent(limited);
  return consentPage({ locale, kind, about, requested, handle, headers });
}

/** POST /authorize: the person agreed or not. Which request it is comes from the stored one, never from the form. */
export async function decideConsent(request: Request, env: Env, helpers: OAuthHelpers): Promise<Response> {
  const locale = localeOf(request);
  let form: FormData;
  try {
    form = await request.formData();
  } catch {
    return errorPage(locale, 'invalid_request', 400);
  }
  const field = form.get('handle');
  const handle = typeof field === 'string' ? field : '';

  if (form.get('action') !== 'approve') {
    const { redirectTo, headers } = await helpers.denyConsent(request, handle);
    return redirect(redirectTo, headers);
  }

  const state = await settings(env);
  if (state.error) return errorPage(locale, state.error, 503);
  const approved = await helpers.approveConsent(request, handle);
  const kind = kindOf(env.PUBLIC_ORIGIN, approved.request.resource);
  if (!kind) return errorPage(locale, 'invalid_request', 400);

  const ticked = form.getAll('scope').filter((v) => typeof v === 'string');
  const scope = scopesOf(kind, ticked);
  if (approved.request.scope.includes('offline_access')) scope.push('offline_access');

  const { verifier, challenge } = await pkce();
  const upstream = await helpers.beginUpstream(
    { ...approved.request, scope },
    { data: { verifier } satisfies Upstream, headers: approved.headers },
  );
  const to = new URL(env.ACCOUNT_AUTHORIZE_URL);
  to.searchParams.set('client_id', env.UNIAUTH_CLIENT_ID);
  to.searchParams.set('redirect_uri', `${env.PUBLIC_ORIGIN}/callback`);
  to.searchParams.set('state', upstream.state);
  to.searchParams.set('code_challenge', challenge);
  to.searchParams.set('code_challenge_method', 'S256');
  if (kind === 'admin') {
    to.searchParams.set('prompt', 'login');
    if (state.adminPasskeyRequired) to.searchParams.set('require', 'passkey');
  }
  return redirect(to.href, upstream.headers);
}

/** GET /callback: back from CycleUni. */
export async function finishSignIn(request: Request, env: Env, helpers: OAuthHelpers): Promise<Response> {
  const locale = localeOf(request);
  const { request: authRequest, data, headers } = await helpers.finishUpstream<Upstream>(request);
  const denied = authorizationErrorRedirect(authRequest, 'access_denied');
  const params = new URL(request.url).searchParams;
  const code = params.get('code');
  if (params.has('error') || !code) return redirect(denied, headers);

  const kind = kindOf(env.PUBLIC_ORIGIN, authRequest.resource);
  if (!kind) return errorPage(locale, 'invalid_request', 400, { headers });
  // Before the code is spent: this may fetch the client's metadata document, and fail.
  const clientName = plainName((await helpers.describeConsent(authRequest)).clientName);

  const opened = await ask(
    env.API.redeem({
      code,
      codeVerifier: data.verifier,
      redirectUri: `${env.PUBLIC_ORIGIN}/callback`,
      kind,
      scopes: scopesOf(kind, authRequest.scope),
      clientName,
      clientIp: request.headers.get('CF-Connecting-IP') ?? undefined,
    }),
  );
  if (!opened.ok) {
    log({ event: 'connect_refused', kind, code: opened.code });
    const status = opened.code === 'unavailable' || opened.code === 'disabled' ? 503 : opened.code === 'invalid_code' ? 400 : 403;
    return errorPage(locale, opened.code, status, { kind, back: denied, headers });
  }

  const { ticket, userId, locale: userLocale, expiresAt } = opened.data;
  const { redirectTo } = await helpers.completeAuthorization({
    request: authRequest,
    userId,
    metadata: { kind },
    scope: authRequest.scope,
    props: { ticket, kind, userId, locale: userLocale, expiresAt } satisfies Props,
  });
  log({ event: 'connected', kind });
  return redirect(redirectTo, headers);
}
