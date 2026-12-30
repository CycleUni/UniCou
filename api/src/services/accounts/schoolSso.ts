/**
 * Sign in with the school's account (SDD §22.20): OAuth 2.0 authorization code + PKCE against the school's provider,
 * with OpenID Connect when it has one.
 *
 *   start    → a flow row (state, nonce, PKCE verifier) bound to the browser that started it: a cookie on the web,
 *              the app's own PKCE challenge on native; then a redirect to the school's authorize endpoint.
 *   callback → the flow is consumed once; the code is exchanged at the token endpoint; the person is read from a
 *              verified ID token (issuer, audience, signature, nonce) and/or the userinfo endpoint; then the
 *              account is resolved like Google / Apple (resolveProviderAccount), except that an existing account is
 *              matched by e-mail only for the school's own domains. Web: a session in cookies. Native: a one-time
 *              hand-off code in a redirect to the app, exchanged with the app's verifier (exchangeSchoolHandoff).
 *
 * AUTH_BACKEND=uniauth (SDD §22.42): the school's provider is UniAuth's business. The same three routes stay, but start
 * sends the browser to CycleUni's sign-in page (which goes straight to that school) and the callback redeems CycleUni's
 * one-time code; the App cannot tell the difference. The local settings below are not read.
 */
import { and, eq, gt, isNull, sql } from 'drizzle-orm';
import { createDb, runBatch, schools, ssoFlows, ssoHandoffs } from '../../db';
import type { Env } from '../../env';
import { randomToken, sha256B64Url, sha256Hex, timingSafeEqual } from '../../lib/crypto';
import { AppError } from '../../lib/errors';
import { fetchWithTimeout } from '../../lib/http';
import { now } from '../../lib/time';
import type { RequestMeta } from '../admin/audit';
import { loadEnabledSso, type SchoolSsoConfig, type SsoClaims } from '../schools/sso';
import {
  redeemUniauthCode,
  resolveProviderAccount,
  provenAt,
  startProviderSession,
  startUniauthSession,
  uniauthCodeSignIn,
  type SessionResult,
  type SignInProfile,
} from './auth';
import { uniauthEnabled } from './uniauth';
import { GoogleTokenInvalid, GoogleUnavailable, verifyRs256IdToken } from './google';
import type { ClientKind } from './sessions';
import { accountRead, normaliseEmail } from './users';

const FLOW_TTL_MS = 10 * 60 * 1000;
const HANDOFF_TTL_MS = 2 * 60 * 1000;
const PROVIDER_TIMEOUT_MS = 8000;
export const CALLBACK_PATH = '/api/v1/auth/sso/callback';
/** Where native sign-in lands: the app's private-use URI scheme (RFC 8252 §7.1), its bundle id. */
export const NATIVE_REDIRECT = 'com.cycleuni.unicou:/sso';

/**
 * Where a desktop app without a URI scheme of its own (Windows) waits for the answer (RFC 8252 §7.3): only its port comes
 * from the request, so the browser can be sent nowhere but this computer. The app's PKCE verifier redeems the code.
 */
export const loopbackRedirect = (port: number) => `http://127.0.0.1:${port}/sso`;

export type SsoClient = 'web' | 'native';

const enc = new TextEncoder();
const sameHash = (a: string, b: string) => timingSafeEqual(enc.encode(a), enc.encode(b));

/**
 * A same-origin path to land on after a web sign-in; anything else (absolute, protocol-relative) becomes "/". Control characters are
 * refused: browsers drop tabs and line breaks from an address, so "/<tab>/evil.example" is "//evil.example" to them.
 */
export function safeReturnTo(raw: string | undefined): string {
  // eslint-disable-next-line no-control-regex -- control characters are what is looked for
  if (raw === undefined || !raw.startsWith('/') || /^\/[/\\]|[\u0000-\u001f\u007f]/.test(raw)) return '/';
  return raw.slice(0, 500);
}

// ── start ───────────────────────────────────────────────
export interface StartInput {
  /** Null: no school in particular, CycleUni's own sign-in page with every method (AUTH_BACKEND=uniauth only). */
  schoolId: string | null;
  client: SsoClient;
  /** Web: where to land afterwards. */
  returnTo?: string | undefined;
  /** Native: the app's PKCE challenge (S256) for the hand-off. */
  codeChallenge?: string | undefined;
  /** Native: answer to this port of the computer instead of the app's URI scheme (loopbackRedirect). */
  port?: number | undefined;
  /** Without a school: the method CycleUni's page puts first. */
  method?: string | undefined;
  /**
   * Without a school: to confirm an identity, not to sign in. CycleUni's code goes on to the app, which made the PKCE challenge,
   * and is redeemed by POST /auth/reauth (`account_center`): nothing is written here for whoever signed in there.
   */
  reauth?: boolean | undefined;
  /** Whoever is still signed in at CycleUni must not answer: this browser was signed out (lib/signedOut.ts). */
  fresh?: boolean | undefined;
}

export async function startSchoolSignIn(
  env: Env,
  origin: string,
  input: StartInput,
): Promise<{ location: string; binding: string | null }> {
  // An app cannot tell its last sign-out to the system's browser, where it signs in: always ask there.
  const fresh = input.fresh === true || (input.client === 'native' && input.reauth !== true);
  const provider = uniauthEnabled(env)
    ? await accountCenterProvider(env, input.schoolId, fresh, input.method)
    : await schoolProvider(env, input.schoolId);
  if (input.client === 'native' && !/^[A-Za-z0-9_-]{43}$/.test(input.codeChallenge ?? '')) {
    throw new AppError('common.errValidation', { extra: { fields: { code_challenge: 'common.validation.invalid_value' } } });
  }
  const state = randomToken();
  const nonce = randomToken(16);
  // None of its own when the code is the app's to redeem (completeFlow).
  const verifier = input.reauth === true ? '' : randomToken(32);
  const binding = input.client === 'web' ? randomToken() : null;
  const t = now();
  await createDb(env.UNICOU_DB)
    .insert(ssoFlows)
    .values({
      stateHash: await sha256Hex(state),
      schoolId: input.schoolId ?? '',
      nonce,
      codeVerifier: verifier,
      client: input.client,
      bindingHash: binding !== null ? await sha256Hex(binding) : (input.codeChallenge ?? ''),
      returnTo: input.client === 'web' ? safeReturnTo(input.returnTo) : input.port !== undefined ? loopbackRedirect(input.port) : null,
      expiresAt: t + FLOW_TTL_MS,
      createdAt: t,
    });
  const url = new URL(provider.endpoint);
  const q = url.searchParams;
  q.set('response_type', 'code');
  q.set('redirect_uri', origin + CALLBACK_PATH);
  q.set('state', state);
  q.set('code_challenge', verifier === '' ? (input.codeChallenge ?? '') : await sha256B64Url(verifier));
  q.set('code_challenge_method', 'S256');
  for (const [k, v] of Object.entries(provider.params(nonce))) q.set(k, v);
  return { location: url.toString(), binding };
}

interface Provider {
  endpoint: string;
  params: (nonce: string) => Record<string, string>;
}

async function schoolProvider(env: Env, schoolId: string | null): Promise<Provider> {
  if (schoolId === null) throw new AppError('auth.errSchoolSsoUnavailable');
  const { config } = await loadEnabledSso(env, schoolId);
  return {
    endpoint: config.authorizationEndpoint,
    params: (nonce) => ({
      client_id: config.clientId,
      scope: config.scopes,
      ...(config.scopes.split(/\s+/).includes('openid') ? { nonce } : {}),
    }),
  };
}

/** CycleUni's sign-in page: told to go straight to this school, or without one offering every method. */
async function accountCenterProvider(env: Env, schoolId: string | null, fresh: boolean, method?: string): Promise<Provider> {
  const demand = { prompt: 'login', ...(fresh ? { fresh: '1' } : {}) };
  if (schoolId === null) {
    const center = env.ACCOUNT_CENTER_URL?.trim().replace(/\/+$/, '') ?? '';
    if (center === '') throw new AppError('auth.errSchoolSsoUnavailable');
    return {
      endpoint: `${center}/authorize`,
      params: () => ({ client_id: 'unicou', ...demand, ...(method !== undefined ? { method } : {}) }),
    };
  }
  const [school] = await createDb(env.UNICOU_DB)
    .select({ uniauthId: schools.uniauthId })
    .from(schools)
    .where(eq(schools.id, schoolId))
    .limit(1);
  const center = env.ACCOUNT_CENTER_URL?.trim().replace(/\/+$/, '') ?? '';
  const uniauthId = school?.uniauthId ?? null;
  if (uniauthId === null || center === '') throw new AppError('auth.errSchoolSsoUnavailable');
  return {
    endpoint: `${center}/authorize`,
    // prompt=login: someone else's session in this browser must not be the one that answers.
    params: () => ({ client_id: 'unicou', school: uniauthId, ...demand }),
  };
}

// ── callback ────────────────────────────────────────────
export interface CallbackInput {
  state?: string | undefined;
  code?: string | undefined;
  /** The provider's `error` parameter (the person cancelled, or the school refused). */
  error?: string | undefined;
  /** Web: the binding cookie set by start. */
  binding?: string | undefined;
  /** Web: when this browser signed out (lib/signedOut.ts). */
  signedOutAt?: number | undefined;
}

export type CallbackResult =
  { client: 'web'; returnTo: string; signIn: SessionResult & { created: boolean } } | { client: 'native'; code: string; redirect: string };

/** Consume the flow once (atomic): a replayed or expired state finds nothing. */
async function consumeFlow(env: Env, state: string) {
  const t = now();
  const [flow] = await createDb(env.UNICOU_DB)
    .update(ssoFlows)
    .set({ consumedAt: t })
    .where(and(eq(ssoFlows.stateHash, await sha256Hex(state)), isNull(ssoFlows.consumedAt), gt(ssoFlows.expiresAt, t)))
    .returning();
  return flow ?? null;
}

/** A callback failure, with the kind of client that started the flow (null when the flow is unknown). */
export class SchoolSignInError extends Error {
  constructor(
    readonly error: AppError,
    readonly client: SsoClient | null,
    /** Native: where the app waits. */
    readonly redirect: string = NATIVE_REDIRECT,
  ) {
    super(error.code, { cause: error });
    this.name = 'SchoolSignInError';
  }
}

/** Throws SchoolSignInError for every AppError, so the route knows whether to answer the web App or the native app. */
export async function finishSchoolSignIn(env: Env, origin: string, input: CallbackInput, meta: RequestMeta): Promise<CallbackResult> {
  let client: SsoClient | null = null;
  let redirect = NATIVE_REDIRECT;
  try {
    if (input.state === undefined || input.state === '') throw new AppError('auth.errSchoolSsoFailed');
    const flow = await consumeFlow(env, input.state);
    if (flow === null) throw new AppError('auth.errSchoolSsoFailed');
    client = flow.client;
    if (client === 'native') redirect = nativeRedirect(flow);
    return await completeFlow(env, origin, flow, input, meta);
  } catch (e) {
    if (e instanceof AppError) throw new SchoolSignInError(e, client, redirect);
    throw e;
  }
}

/** Native flows keep only [loopbackRedirect] in return_to (startSchoolSignIn). */
const nativeRedirect = (flow: typeof ssoFlows.$inferSelect) => flow.returnTo ?? NATIVE_REDIRECT;

async function completeFlow(
  env: Env,
  origin: string,
  flow: typeof ssoFlows.$inferSelect,
  input: CallbackInput,
  meta: RequestMeta,
): Promise<CallbackResult> {
  if (flow.client === 'web' && (input.binding === undefined || !sameHash(await sha256Hex(input.binding), flow.bindingHash))) {
    // Started in another browser: someone else's authorization must not sign this browser in (login CSRF).
    throw new AppError('auth.errSchoolSsoFailed');
  }
  if (input.error !== undefined || input.code === undefined || input.code === '') throw new AppError('auth.errSchoolSsoFailed');
  if (flow.codeVerifier === '') return { client: 'native', code: input.code, redirect: nativeRedirect(flow) };
  if (uniauthEnabled(env)) return completeViaUniauth(env, flow, { ...input, code: input.code }, origin + CALLBACK_PATH, meta);

  const { config, clientSecret } = await loadEnabledSso(env, flow.schoolId);
  const tokens = await redeemCode(config, clientSecret, {
    code: input.code,
    verifier: flow.codeVerifier,
    redirectUri: origin + CALLBACK_PATH,
  });
  const person = await readPerson(config, tokens, flow.nonce);
  const profile = schoolProfile(config, person);
  const client: ClientKind = flow.client === 'web' ? 'web' : 'native';
  const { user, created } = await resolveProviderAccount(env, profile, true);

  if (flow.client === 'web') {
    const signIn = await startProviderSession(env, user, { provider: 'school', created, client }, meta);
    return { client: 'web', returnTo: flow.returnTo ?? '/', signIn };
  }
  return { client: 'native', code: await createHandoff(env, user.id, flow.bindingHash, created), redirect: nativeRedirect(flow) };
}

/** Native: the one-time code the app trades for its session, bound to the app's PKCE challenge. */
async function createHandoff(
  env: Env,
  userId: string,
  bindingHash: string,
  created: boolean,
  /** Through UniAuth: what the session it is traded for will start with. */
  uniauth?: { tokenVersion: number; provenAt: number | undefined },
): Promise<string> {
  const code = randomToken();
  const t = now();
  await createDb(env.UNICOU_DB)
    .insert(ssoHandoffs)
    .values({
      codeHash: await sha256Hex(code),
      userId,
      bindingHash,
      created,
      authTokenVersion: uniauth?.tokenVersion ?? null,
      provenAt: uniauth?.provenAt ?? null,
      expiresAt: t + HANDOFF_TTL_MS,
      createdAt: t,
    });
  return code;
}

/** The code is CycleUni's: PKCE with the verifier this flow made, then a session as for any sign-in through UniAuth. */
async function completeViaUniauth(
  env: Env,
  flow: typeof ssoFlows.$inferSelect,
  input: CallbackInput & { code: string },
  redirectUri: string,
  meta: RequestMeta,
): Promise<CallbackResult> {
  const proof = { code: input.code, codeVerifier: flow.codeVerifier, redirectUri };
  if (flow.client === 'web') {
    const signIn = await uniauthCodeSignIn(env, { ...proof, client: 'web', signedOutAt: input.signedOutAt }, meta);
    return { client: 'web', returnTo: flow.returnTo ?? '/', signIn };
  }
  const { res, user, created } = await redeemUniauthCode(env, proof);
  const start = { tokenVersion: res.user.tokenVersion, provenAt: provenAt(res.ctx) };
  return {
    client: 'native',
    code: await createHandoff(env, user.id, flow.bindingHash, created, start),
    redirect: nativeRedirect(flow),
  };
}

interface TokenResponse {
  access_token?: string;
  id_token?: string;
}

async function redeemCode(
  config: SchoolSsoConfig,
  clientSecret: string | null,
  p: { code: string; verifier: string; redirectUri: string },
) {
  const body = new URLSearchParams({
    grant_type: 'authorization_code',
    code: p.code,
    redirect_uri: p.redirectUri,
    code_verifier: p.verifier,
    client_id: config.clientId,
  });
  if (clientSecret !== null) body.set('client_secret', clientSecret); // client_secret_post
  let res: Response;
  try {
    res = await fetchWithTimeout(
      config.tokenEndpoint,
      { method: 'POST', headers: { 'Content-Type': 'application/x-www-form-urlencoded', Accept: 'application/json' }, body },
      PROVIDER_TIMEOUT_MS,
    );
  } catch (e) {
    throw new AppError('auth.errSchoolSsoFailed', { status: 503, cause: e });
  }
  if (!res.ok) throw new AppError('auth.errSchoolSsoFailed', { cause: new Error(`token endpoint HTTP ${res.status}`) });
  try {
    return await res.json<TokenResponse>();
  } catch (e) {
    throw new AppError('auth.errSchoolSsoFailed', { cause: e });
  }
}

/**
 * Who signed in: the verified ID token's claims (when the school is OpenID Connect and its keys are configured),
 * merged with the userinfo answer (when there is a userinfo endpoint). Plain OAuth 2.0 schools need userinfo; an
 * ID token is never trusted unverified.
 */
async function readPerson(config: SchoolSsoConfig, tokens: TokenResponse, nonce: string): Promise<Record<string, unknown>> {
  let person: Record<string, unknown> = {};
  let verified = false;
  if (typeof tokens.id_token === 'string' && config.jwksUri !== null && config.issuer !== null) {
    try {
      person = await verifyRs256IdToken(tokens.id_token, {
        certsUrl: config.jwksUri,
        issuers: new Set([config.issuer]),
        audiences: [config.clientId],
      });
    } catch (e) {
      if (e instanceof GoogleTokenInvalid) throw new AppError('auth.errSchoolSsoFailed', { cause: e });
      if (e instanceof GoogleUnavailable) throw new AppError('auth.errSchoolSsoFailed', { status: 503, cause: e });
      throw e;
    }
    if (person.nonce !== nonce) throw new AppError('auth.errSchoolSsoFailed');
    verified = true;
  }
  if (config.userinfoEndpoint !== null && typeof tokens.access_token === 'string') {
    let info: Record<string, unknown>;
    try {
      const res = await fetchWithTimeout(
        config.userinfoEndpoint,
        { headers: { Authorization: `Bearer ${tokens.access_token}`, Accept: 'application/json' } },
        PROVIDER_TIMEOUT_MS,
      );
      if (!res.ok) throw new Error(`userinfo HTTP ${res.status}`);
      info = await res.json<Record<string, unknown>>();
    } catch (e) {
      throw new AppError('auth.errSchoolSsoFailed', { status: 503, cause: e });
    }
    // OpenID Connect Core §5.3.2: userinfo must be about the ID token's subject.
    if (verified && info.sub !== undefined && info.sub !== person.sub) throw new AppError('auth.errSchoolSsoFailed');
    person = { ...person, ...info };
    verified = true;
  }
  if (!verified) throw new AppError('auth.errSchoolSsoFailed');
  return person;
}

/** A claim by name; "a.b" reads nested objects (some school APIs wrap the profile). */
export function claimAt(obj: Record<string, unknown>, path: string): unknown {
  let cur: unknown = obj;
  for (const part of path.split('.')) {
    if (cur === null || typeof cur !== 'object' || Array.isArray(cur)) return undefined;
    cur = (cur as Record<string, unknown>)[part];
  }
  return cur;
}

const asText = (v: unknown): string | null =>
  typeof v === 'string' && v.trim() !== '' ? v.trim() : typeof v === 'number' ? String(v) : null;

export function isTeacher(claims: SsoClaims, person: Record<string, unknown>): boolean {
  if (claims.role === undefined || claims.teacher_values === undefined) return false;
  const v = claimAt(person, claims.role);
  const values = (Array.isArray(v) ? v : [v])
    .map(asText)
    .filter((x): x is string => x !== null)
    .map((x) => x.toLowerCase());
  return claims.teacher_values.some((t) => values.includes(t.toLowerCase()));
}

function schoolProfile(config: SchoolSsoConfig, person: Record<string, unknown>): SignInProfile & { provider: 'school' } {
  const { claims } = config;
  const sub = asText(claimAt(person, claims.subject));
  const rawEmail = asText(claimAt(person, claims.email));
  if (sub === null || rawEmail === null || !rawEmail.includes('@')) throw new AppError('auth.errSchoolSsoNoEmail');
  const email = normaliseEmail(rawEmail);
  const domain = email.slice(email.lastIndexOf('@') + 1);
  const name = asText(claimAt(person, claims.name)) ?? email.split('@')[0] ?? 'User';
  return {
    provider: 'school',
    subject: `${config.schoolId}:${sub}`.slice(0, 255),
    email,
    displayName: Array.from(name.replace(/\s+/g, ' ')).slice(0, 50).join(''),
    linkByEmail: config.emailDomains.includes(domain),
    school: {
      schoolId: config.schoolId,
      teacher: isTeacher(claims, person),
      studentNo: claims.student_no !== undefined ? (asText(claimAt(person, claims.student_no))?.slice(0, 32) ?? null) : null,
    },
  };
}

// ── native hand-off ─────────────────────────────────────
export async function exchangeSchoolHandoff(
  env: Env,
  input: { code: string; verifier: string; deviceLabel?: string | undefined },
  meta: RequestMeta,
): Promise<SessionResult & { created: boolean }> {
  const t = now();
  const db = createDb(env.UNICOU_DB);
  const codeHash = await sha256Hex(input.code);
  // The code is spent, and whose it is read with their profile, in one round trip.
  const account = accountRead(db, sql`(SELECT user_id FROM sso_handoffs WHERE code_hash = ${codeHash})`, env.AUTH_BACKEND === 'uniauth');
  const [spent, ...rows] = await runBatch(db, [
    db
      .update(ssoHandoffs)
      .set({ consumedAt: t })
      .where(and(eq(ssoHandoffs.codeHash, codeHash), isNull(ssoHandoffs.consumedAt), gt(ssoHandoffs.expiresAt, t)))
      .returning(),
    ...account.statements,
  ]);
  const [row] = spent;
  if (row === undefined || !sameHash(await sha256B64Url(input.verifier), row.bindingHash))
    throw new AppError('auth.errSchoolHandoffInvalid');
  const { user, profile } = account.of(rows);
  if (user === null) throw new AppError('auth.errSchoolHandoffInvalid');
  const me = profile(user);
  const how = { client: 'native' as const, deviceLabel: input.deviceLabel };
  if (uniauthEnabled(env)) {
    if (row.authTokenVersion === null) throw new AppError('auth.errSchoolHandoffInvalid');
    const au = { tokenVersion: row.authTokenVersion };
    return { ...(await startUniauthSession(env, user, au, 'school', how, meta, row.created, row.provenAt ?? undefined)), me };
  }
  return { ...(await startProviderSession(env, user, { provider: 'school', created: row.created, ...how }, meta)), me };
}
