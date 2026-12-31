import {
  AuthorizationError,
  authorizationErrorRedirect,
  CimdFetchError,
  type AuthRequest,
  type OAuthHelpers,
} from '@cloudflare/workers-oauth-provider';
import { hasAdminScope, kindOfScope, MCP_SCOPES, type McpErrorCode, type McpKind, type McpScope } from '../../api/src/mcp/contract';
import type { Env } from './env';
import type { GrantMetadata } from './connections';
import { ask, log } from './gateway';
import { localeOf, type Locale } from './i18n';
import { oauth, type Props } from './oauth';
import { StoreFull } from './store';
import { consentPage, errorPage, plainName } from './pages';

/**
 * What waits in the store (encrypted) while the person is at CycleUni.
 * `identify`: nobody has agreed to anything; the callback can only show the consent page.
 * `confirm`: admin scopes were approved, and the same person signs in once more; the request's scopes are the approved ones.
 */
type Upstream = { verifier: string } & ({ step: 'identify' } | { step: 'confirm'; userId: string; kinds: McpKind[] });

/** Who the consent page was made for. */
interface SignedIn {
  identity: string;
  userId: string;
  kinds: McpKind[];
  /** As the page showed it. Not looked up again: that may fetch the client's metadata document, and fail after the consent is spent. */
  clientName: string;
}
/** The library stores the whole request with the consent and gives it back, so this is encrypted, single use and bound to the browser. */
type ConsentRequest = AuthRequest & { signedIn?: SignedIn };

/**
 * What the person may approve of `wanted`. The basic scope of a role comes with the role; the admin one only when some admin scope
 * was ticked, or when the person is nothing but an administrator. What is the person's own comes only as ticked.
 */
export function approvable(kinds: readonly McpKind[], wanted: readonly string[]): McpScope[] {
  const onlyAdmin = kinds.every((kind) => kind === 'me' || kind === 'admin');
  return kinds.flatMap((kind) => {
    if (kind === 'me') return MCP_SCOPES.me.filter((scope) => wanted.includes(scope));
    const ticked = MCP_SCOPES[kind].filter((scope, i) => i > 0 && wanted.includes(scope));
    const base = MCP_SCOPES[kind][0];
    return kind !== 'admin' || ticked.length > 0 || wanted.includes(base) || onlyAdmin ? [base, ...ticked] : [];
  });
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

/** In front of the `state`: how the shared address knows the answer is for us (api/src/lib/signInCallback.ts). Not part of the library's. */
const STATE_PREFIX = 'mcp.';

/** The mark a sign-out from the App or the console leaves in the browser, on the same origin (api/src/lib/signedOut.ts). */
const SIGNED_OUT = /(?:^|;\s*)uc_signed_out=\d/;

/** Off to CycleUni. */
async function toCycleUni(
  env: Env,
  helpers: OAuthHelpers,
  authRequest: AuthRequest,
  next: { step: 'identify'; fresh: boolean } | { step: 'confirm'; userId: string; kinds: McpKind[]; passkey: boolean },
  headers = new Headers(),
): Promise<Response> {
  const { verifier, challenge } = await pkce();
  const data: Upstream =
    next.step === 'identify' ? { step: 'identify', verifier } : { step: 'confirm', verifier, userId: next.userId, kinds: next.kinds };
  const upstream = await helpers.beginUpstream(authRequest, { data, headers });
  const to = new URL(env.ACCOUNT_AUTHORIZE_URL);
  to.searchParams.set('client_id', env.UNIAUTH_CLIENT_ID);
  to.searchParams.set('redirect_uri', env.SIGN_IN_CALLBACK_URL);
  to.searchParams.set('state', STATE_PREFIX + upstream.state);
  to.searchParams.set('code_challenge', challenge);
  to.searchParams.set('code_challenge_method', 'S256');
  if (next.step === 'confirm') {
    to.searchParams.set('prompt', 'login');
    if (next.passkey) to.searchParams.set('require', 'passkey');
  } else if (next.fresh) {
    // Signed out of UniCou in this browser: whoever is still signed in at CycleUni must not answer (SIGNED_OUT).
    to.searchParams.set('prompt', 'login');
    to.searchParams.set('fresh', '1');
  }
  return redirect(to.href, upstream.headers);
}

/**
 * GET /mcp/authorize: first who it is, since that decides what there is to agree to.
 * The library's advice is consent before the redirect, so that a client can never get a code from somebody's open CycleUni session
 * unseen. Here that holds because `identify` ends at the consent page, always: no code exists before the person agreed.
 */
export async function startSignIn(request: Request, env: Env, helpers: OAuthHelpers): Promise<Response> {
  const locale = localeOf(request);
  const authRequest = await helpers.parseAuthRequest(request);
  const state = await settings(env);
  if (state.error) return errorPage(locale, state.error, 503);

  if (authRequest.resource !== env.RESOURCE_URL) {
    return redirect(authorizationErrorRedirect(authRequest, 'invalid_target', `resource must be ${env.RESOURCE_URL}`));
  }
  // The library lets confidential clients go without PKCE; we ask it of everyone.
  if (!authRequest.codeChallenge || authRequest.codeChallengeMethod !== 'S256') {
    return redirect(authorizationErrorRedirect(authRequest, 'invalid_request', 'PKCE with S256 is required'));
  }
  const fresh = SIGNED_OUT.test(request.headers.get('Cookie') ?? '');
  return toCycleUni(env, helpers, authRequest, { step: 'identify', fresh });
}

/** GET /mcp/callback: back from CycleUni (by way of the shared address), to the consent page or, when that is behind us, to the AI app. */
export async function finishSignIn(request: Request, env: Env, helpers: OAuthHelpers): Promise<Response> {
  const locale = localeOf(request);
  const url = new URL(request.url);
  const state = url.searchParams.get('state');
  if (state?.startsWith(STATE_PREFIX)) url.searchParams.set('state', state.slice(STATE_PREFIX.length));
  const { request: authRequest, data, headers } = await helpers.finishUpstream<Upstream>(new Request(url, request));
  const back = authorizationErrorRedirect(authRequest, 'access_denied');
  const params = url.searchParams;
  const code = params.get('code');
  if (params.has('error') || !code) return redirect(back, headers);

  // Before the code is spent: this may fetch the client's metadata document, and fail.
  const about = await helpers.describeConsent(authRequest);
  const clientName = plainName(about.clientName);
  const signedIn = await ask(env.API.signIn({ code, codeVerifier: data.verifier, redirectUri: env.SIGN_IN_CALLBACK_URL }));
  if (!signedIn.ok) return refused(locale, signedIn.code, back, headers);
  const { identity, userId, kinds, displayName } = signedIn.data;

  if (data.step === 'confirm') {
    if (userId !== data.userId) return errorPage(locale, 'other_account', 403, { back, headers });
    return connect(request, env, helpers, authRequest, { identity, userId, kinds: data.kinds, clientName }, headers);
  }
  const consent: ConsentRequest = { ...authRequest, signedIn: { identity, userId, kinds, clientName } };
  const { handle, headers: forPage } = await helpers.beginConsent(consent);
  for (const cookie of headers.getSetCookie()) forPage.append('Set-Cookie', cookie);
  return consentPage({ locale, kinds, account: displayName, about, requested: authRequest.scope, handle, headers: forPage });
}

/** POST /mcp/authorize: the person agreed or not. Which request and whose it is comes from the store, never from the form. */
export async function decideConsent(request: Request, env: Env, helpers: OAuthHelpers): Promise<Response> {
  const locale = localeOf(request);
  // The App has the same origin, so a script on one of its pages could post this unseen (fetch, a hidden frame). Only a page the
  // person sees may; browsers without these headers are let through.
  const mode = request.headers.get('Sec-Fetch-Mode') ?? 'navigate';
  const dest = request.headers.get('Sec-Fetch-Dest') ?? 'document';
  if (mode !== 'navigate' || dest !== 'document') return errorPage(locale, 'invalid_request', 400);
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
  const { request: stored, headers } = await helpers.approveConsent(request, handle);
  const { signedIn, ...authRequest } = stored as ConsentRequest;
  if (!signedIn) return errorPage(locale, 'invalid_request', 400, { headers });

  const ticked = form.getAll('scope').filter((v) => typeof v === 'string');
  const scopes = approvable(signedIn.kinds, ticked);
  const admin = hasAdminScope(scopes);
  // Kept as asked: it is not on the page, and the client expects to see it granted. Admin scopes come without a refresh token.
  const offline = !admin && authRequest.scope.includes('offline_access') ? ['offline_access'] : [];
  const approved: AuthRequest = { ...authRequest, scope: [...scopes, ...offline] };
  if (!admin) return connect(request, env, helpers, approved, signedIn, headers);
  const { userId, kinds } = signedIn;
  return toCycleUni(env, helpers, approved, { step: 'confirm', userId, kinds, passkey: state.adminPasskeyRequired }, headers);
}

/** Everything is approved: open the connection, and give the AI app its code. */
async function connect(
  request: Request,
  env: Env,
  helpers: OAuthHelpers,
  approved: AuthRequest,
  { identity, userId, kinds, clientName }: SignedIn,
  headers: Headers,
): Promise<Response> {
  const back = authorizationErrorRedirect(approved, 'access_denied');
  const scopes = approvable(kinds, approved.scope);
  const clientIp = request.headers.get('CF-Connecting-IP') ?? undefined;
  const opened = await ask(env.API.open({ identity, scopes, clientName, clientIp }));
  if (!opened.ok) return refused(localeOf(request), opened.code, back, headers);

  const { ticket, locale, expiresAt, tokenVersion } = opened.data;
  const roles = [...new Set(scopes.map(kindOfScope))];
  const { redirectTo } = await helpers.completeAuthorization({
    request: approved,
    userId,
    // Readable without the token: what the account page lists (connections.ts).
    metadata: { roles, clientName, tv: tokenVersion } satisfies GrantMetadata,
    scope: approved.scope,
    props: { ticket, kinds, admin: hasAdminScope(scopes), userId, locale, expiresAt } satisfies Props,
  });
  log({ event: 'connected', roles: roles.join(' ') });
  return redirect(redirectTo, headers);
}

function refused(locale: Locale, code: McpErrorCode, back: string, headers: Headers): Promise<Response> {
  log({ event: 'connect_refused', code });
  const status = code === 'unavailable' || code === 'disabled' ? 503 : code === 'invalid_code' ? 400 : 403;
  return errorPage(locale, code, status, { back, headers });
}
