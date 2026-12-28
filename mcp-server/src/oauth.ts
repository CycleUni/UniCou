import {
  GrantType,
  OAuthAuthorizationServer,
  OAuthError,
  OAuthResourceServer,
  type OAuthResourceContext,
  type TokenExchangeCallbackOptions,
  type TokenExchangeCallbackResult,
} from '@cloudflare/workers-oauth-provider';
import { MCP_ALL_SCOPES, MCP_GRANT_TTL, type McpKind } from '../../api/src/mcp/contract';
import type { Env } from './env';
import { ask, log } from './gateway';
import { serveMcp } from './mcp';

/** What a token carries, encrypted with the token itself. */
export interface Props {
  ticket: string;
  /** The roles the account had when it connected: only their scopes are worth asking for. */
  kinds: McpKind[];
  /** Whether admin scopes were approved. From the approval, not the token, which a client may ask for with fewer scopes. */
  admin: boolean;
  userId: string;
  locale: 'zh-TW' | 'en';
  /** Epoch seconds: when the ticket ends, whatever the tokens say. */
  expiresAt: number;
}

export type McpContext = OAuthResourceContext<Props>;

const ACCESS_TTL = 3600;
/** The library refuses anything shorter. */
const MIN_TTL = 60;

const unavailable = () => new OAuthError('temporarily_unavailable', { description: 'UniCou is temporarily unavailable', statusCode: 503 });
const over = () => new OAuthError('invalid_grant', { description: 'The connection to UniCou has ended; sign in again' });

/** Token lifetimes, and at each refresh the question whether the connection may go on. */
async function onTokenExchange(options: TokenExchangeCallbackOptions<Env>): Promise<TokenExchangeCallbackResult> {
  const props = options.props as Props;
  const left = props.expiresAt - Math.floor(Date.now() / 1000);
  if (left < MIN_TTL) throw over();

  if (options.grantType === GrantType.AUTHORIZATION_CODE) {
    // With admin scopes the person signs in again instead of refreshing: one token for the whole connection.
    return props.admin
      ? { accessTokenTTL: left, refreshTokenTTL: 0 }
      : { accessTokenTTL: Math.min(ACCESS_TTL, left), refreshTokenTTL: left };
  }
  if (options.grantType !== GrantType.REFRESH_TOKEN || props.admin) throw over();

  const renewed = await ask(options.env.API.renew(props.ticket));
  if (!renewed.ok) {
    // invalid_grant makes the library drop the grant, so an outage must not end up there.
    throw renewed.code === 'unavailable' ? unavailable() : over();
  }
  const { ticket, locale, expiresAt } = renewed.data;
  return {
    newProps: { ...props, ticket, locale, expiresAt } satisfies Props,
    accessTokenTTL: ACCESS_TTL,
    // The grant lives as long as the new ticket: a connection in use does not end.
    refreshTokenIdleTTL: Math.max(MIN_TTL, expiresAt - Math.floor(Date.now() / 1000)),
  };
}

/**
 * The answers when the connection may not be used, as the library gives them (its functions are not exported): 401 makes the client
 * refresh or sign in again, 503 does not.
 */
const NO_STORE = { 'Cache-Control': 'no-store', Pragma: 'no-cache' };
const ended = (origin: string) =>
  new Response(null, {
    status: 401,
    headers: {
      ...NO_STORE,
      'WWW-Authenticate': `Bearer realm="OAuth", resource_metadata="${origin}/.well-known/oauth-protected-resource/mcp", error="invalid_token"`,
    },
  });
const down = () =>
  Response.json(
    { error: 'temporarily_unavailable', error_description: 'UniCou is temporarily unavailable' },
    { status: 503, headers: NO_STORE },
  );

function build(origin: string, resource: string, dcr: boolean) {
  const authorizationServer = new OAuthAuthorizationServer<Env>({
    // The site itself, so that discovery is at the plain well-known address every client tries; the endpoints are below /mcp.
    issuer: origin,
    authorizeEndpoint: `${resource}/authorize`,
    tokenEndpoint: `${resource}/oauth/token`,
    resources: [resource],
    scopesSupported: [...MCP_ALL_SCOPES, 'offline_access'],
    clientIdMetadataDocumentEnabled: true,
    ...(dcr ? { clientRegistrationEndpoint: `${resource}/oauth/register` } : {}),
    accessTokenTTL: ACCESS_TTL,
    refreshTokenTTL: MCP_GRANT_TTL,
    tokenExchangeCallback: onTokenExchange,
    // Replaces the library's default, which logs the description (it can quote what the client sent).
    onError: ({ code, status, internal }) => {
      log({ event: 'oauth_error', code, status, reason: internal.reason });
    },
  });

  // Per request: what the API says about the connection. Undefined when it may go on, otherwise the answer to give.
  const checks = new WeakMap<Props, Promise<Response | undefined>>();
  async function refusal(env: Env, { ticket, userId }: Props): Promise<Response | undefined> {
    const checked = await ask(env.API.check(ticket));
    if (!checked.ok) return checked.code === 'unavailable' ? down() : ended(origin);
    return checked.data.userId === userId ? undefined : ended(origin);
  }

  const resourceServer = new OAuthResourceServer<Env, Props>({
    // No requiredScopes: which ones make sense depends on the person, and the consent page knows.
    resourceMetadata: { resource, authorization_servers: [origin], resource_name: 'UniCou' },
    validateToken: (env) => async (asked, token) => {
      const valid = await authorizationServer.validateToken<Props>(asked, token, env);
      if (!valid || valid.audience !== resource) return null;
      const { userId } = valid.props;
      // Before the API is asked: a client in a loop costs one read of the store, not an RPC and a database query.
      if (!(await env.MCP_USER_LIMIT.limit({ key: userId })).success) {
        throw new OAuthError('rate_limited', {
          description: 'Too many requests; wait a minute',
          statusCode: 429,
          headers: { 'Retry-After': '60' },
        });
      }
      // Not waited for here: it is a trip to the database, and so is each thing a tool reads. serveMcp waits before it answers.
      checks.set(valid.props, refusal(env, valid.props));
      return valid;
    },
    handler: {
      fetch: (request, env, ctx) => serveMcp(request, env, ctx, checks.get(ctx.props) ?? refusal(env, ctx.props)),
    },
  });

  return { authorizationServer, resourceServer };
}

let built: { key: string; value: ReturnType<typeof build> } | undefined;

/** The options need the addresses, which are only known from `env`, and never change within an isolate. */
export function oauth(env: Env): ReturnType<typeof build> {
  const dcr = env.DCR_ENABLED === '1';
  const key = `${env.PUBLIC_ORIGIN} ${env.RESOURCE_URL} ${dcr}`;
  if (built?.key !== key) built = { key, value: build(env.PUBLIC_ORIGIN, env.RESOURCE_URL, dcr) };
  return built.value;
}
