/**
 * Which requests of this Worker are the MCP server's (docs/11-mcp-server.md §1, §2), and what it gets to answer them with.
 *
 * Two hosts, one Worker: unicou.app/mcp is the address people give their AI app; the sign-in and consent pages have an origin of
 * their own (MCP_ORIGIN), so nothing that runs on the App's pages can read them or press their buttons. Static Assets are matched by
 * path only, before any code: the paths below are in wrangler.jsonc's `run_worker_first`, for both hosts.
 */
import type { McpEnv } from '../../../mcp-server/src/env';
import type { Env } from '../env';
import { mcpGateway } from './gateway';

/** The MCP server itself and the document that says where to sign in for it. */
const RESOURCE_PATHS = ['/mcp', '/.well-known/oauth-protected-resource/mcp'];
/** The OAuth server: discovery, sign-in, consent, tokens. */
const issuerPath = (path: string): boolean =>
  ['/authorize', '/callback', '/.well-known/oauth-authorization-server'].includes(path) || path.startsWith('/oauth/');

/** What the MCP server may use. A list, never a spread of [env]: the database, the storage and the secrets stay out of its reach. */
function mcpEnv(env: Env, ctx: ExecutionContext, origin: string): McpEnv {
  return {
    OAUTH_STORE: env.UNICOU_MCP_OAUTH,
    API: mcpGateway(env, ctx),
    AUTHORIZE_LIMIT: env.UNICOU_MCP_AUTHORIZE_LIMIT,
    TOKEN_LIMIT: env.UNICOU_MCP_TOKEN_LIMIT,
    MCP_USER_LIMIT: env.UNICOU_MCP_USER_LIMIT,
    PUBLIC_ORIGIN: origin,
    RESOURCE_URL: `${env.SITE_ORIGIN ?? ''}/mcp`,
    ACCOUNT_AUTHORIZE_URL: new URL('authorize', env.ACCOUNT_CENTER_URL || 'https://cycleuni.com/account/').href,
    UNIAUTH_CLIENT_ID: 'unicou',
    GUIDE_URL: `${env.ABOUT_BASE ?? ''}/guide/mcp`,
    DCR_ENABLED: env.MCP_DCR_ENABLED ?? '0',
  };
}

/** The answer to a request that is not the API's; null = it is. */
export async function mcpSite(request: Request, env: Env, ctx: ExecutionContext): Promise<Response | null> {
  const origin = env.MCP_ORIGIN ?? '';
  const url = new URL(request.url);
  const resource = RESOURCE_PATHS.includes(url.pathname);
  const issuer = issuerPath(url.pathname);
  // Local development has one origin for both; then only the paths decide.
  const onIssuer = origin !== '' && url.host === new URL(origin).host;
  const onlyIssuer = onIssuer && origin !== env.SITE_ORIGIN;

  if ((resource && origin !== '') || (issuer && onIssuer) || onlyIssuer) {
    // Loaded at the first such request: the App's own requests never pay for the OAuth and MCP libraries, nor fail with them.
    const { serveMcpSite } = await import('../../../mcp-server/src/index');
    return serveMcpSite(request, mcpEnv(env, ctx, origin), ctx);
  }
  // On the App's host these paths are the App's, as any other: they come here only because of the other host.
  if ((resource || issuer) && (request.method === 'GET' || request.method === 'HEAD') && env.UNICOU_ASSETS !== undefined) {
    return env.UNICOU_ASSETS.fetch(request);
  }
  return null;
}
