import {
  GrantType,
  OAuthAuthorizationServer,
  OAuthError,
  OAuthResourceServer,
  type OAuthResourceContext,
  type TokenExchangeCallbackOptions,
  type TokenExchangeCallbackResult,
} from '@cloudflare/workers-oauth-provider';
import { MCP_GRANT_TTL, MCP_KINDS, MCP_SCOPES, type McpKind } from '../../api/src/mcp/contract';
import { kindOf, resourceOf, type Env } from './env';
import { ask, log } from './gateway';
import { serveMcp } from './mcp';

/** What a token carries, encrypted with the token itself. */
export interface Props {
  ticket: string;
  kind: McpKind;
  userId: string;
  locale: 'zh-TW' | 'en';
  /** Epoch seconds: when the ticket ends, whatever the tokens say. */
  expiresAt: number;
}

export type McpContext = OAuthResourceContext<Props>;

const ACCESS_TTL = 3600;
/** KV's shortest expiry; the library refuses anything below. */
const MIN_TTL = 60;

const unavailable = () => new OAuthError('temporarily_unavailable', { description: 'UniCou is temporarily unavailable', statusCode: 503 });
const over = () => new OAuthError('invalid_grant', { description: 'The connection to UniCou has ended; sign in again' });

/** Token lifetimes, and at each refresh the question whether the connection may go on. */
async function onTokenExchange(options: TokenExchangeCallbackOptions<Env>): Promise<TokenExchangeCallbackResult> {
  const props = options.props as Props;
  const left = props.expiresAt - Math.floor(Date.now() / 1000);
  if (left < MIN_TTL) throw over();

  if (options.grantType === GrantType.AUTHORIZATION_CODE) {
    const ttl = Math.min(MCP_GRANT_TTL[props.kind], left);
    // An administrator signs in again instead of refreshing: one token for the whole connection.
    return props.kind === 'admin'
      ? { accessTokenTTL: ttl, refreshTokenTTL: 0 }
      : { accessTokenTTL: Math.min(ACCESS_TTL, ttl), refreshTokenTTL: ttl };
  }
  if (options.grantType !== GrantType.REFRESH_TOKEN || props.kind === 'admin') throw over();

  const renewed = await ask(options.env.API.renew(props.ticket));
  if (!renewed.ok) {
    // invalid_grant makes the library drop the grant, so an outage must not end up there.
    throw renewed.code === 'unavailable' ? unavailable() : over();
  }
  const { ticket, locale, expiresAt } = renewed.data;
  return { newProps: { ...props, ticket, locale, expiresAt } satisfies Props, accessTokenTTL: ACCESS_TTL };
}

function build(origin: string, dcr: boolean) {
  const authorizationServer = new OAuthAuthorizationServer<Env>({
    issuer: origin,
    resources: MCP_KINDS.map((kind) => resourceOf(origin, kind)),
    scopesSupported: [...Object.values(MCP_SCOPES).flat(), 'offline_access'],
    clientIdMetadataDocumentEnabled: true,
    ...(dcr ? { clientRegistrationEndpoint: `${origin}/oauth/register` } : {}),
    accessTokenTTL: ACCESS_TTL,
    refreshTokenTTL: MCP_GRANT_TTL.student,
    tokenExchangeCallback: onTokenExchange,
    // Replaces the library's default, which logs the description (it can quote what the client sent).
    onError: ({ code, status, internal }) => {
      log({ event: 'oauth_error', code, status, reason: internal.reason });
    },
  });

  const resourceServer = (kind: McpKind) =>
    new OAuthResourceServer<Env, Props>({
      resourceMetadata: { resource: resourceOf(origin, kind), authorization_servers: [origin], resource_name: `UniCou (${kind})` },
      requiredScopes: [MCP_SCOPES[kind][0]],
      validateToken: (env) => async (resource, token) => {
        const valid = await authorizationServer.validateToken<Props>(resource, token, env);
        if (!valid || valid.props.kind !== kind || kindOf(origin, valid.audience) !== kind) return null;
        const { userId, ticket } = valid.props;
        // Before the API is asked: a client in a loop costs one KV read, not an RPC and a database query.
        if (!(await env.MCP_USER_LIMIT.limit({ key: userId })).success) {
          throw new OAuthError('rate_limited', {
            description: 'Too many requests; wait a minute',
            statusCode: 429,
            headers: { 'Retry-After': '60' },
          });
        }
        const checked = await ask(env.API.check(ticket));
        if (!checked.ok) {
          if (checked.code === 'unavailable') throw unavailable();
          return null;
        }
        return checked.data.userId === userId ? valid : null;
      },
      handler: { fetch: serveMcp },
    });

  return {
    authorizationServer,
    resourceServers: { student: resourceServer('student'), teacher: resourceServer('teacher'), admin: resourceServer('admin') },
  };
}

let built: { key: string; value: ReturnType<typeof build> } | undefined;

/** The options need the origin, which is only known from `env`, and never changes within an isolate. */
export function oauth(env: Env): ReturnType<typeof build> {
  const dcr = env.DCR_ENABLED === '1';
  const key = `${env.PUBLIC_ORIGIN} ${dcr}`;
  if (built?.key !== key) built = { key, value: build(env.PUBLIC_ORIGIN, dcr) };
  return built.value;
}
