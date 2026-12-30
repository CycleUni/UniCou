/**
 * Which requests of this Worker are the MCP server's (docs/11-mcp-server.md §1, §2), and what it gets to answer them with.
 *
 * Everything is on the site's own address: <SITE_ORIGIN>/mcp for the AI app, the sign-in and consent pages below it, and the two
 * documents OAuth clients look for under /.well-known. The same paths are in wrangler.jsonc's `run_worker_first`.
 */
import type { McpEnv } from '../../../mcp-server/src/env';
import { serveMcpSite } from '../../../mcp-server/src/index';
import type { Env } from '../env';
import { SIGN_IN_CALLBACK } from '../lib/signInCallback';
import { mcpGateway } from './gateway';

const WELL_KNOWN = ['/.well-known/oauth-protected-resource/mcp', '/.well-known/oauth-authorization-server'];
const isMcpPath = (path: string): boolean => path === '/mcp' || path.startsWith('/mcp/') || WELL_KNOWN.includes(path);

/** What the MCP server may use. A list, never a spread of [env]: the database, the storage and the secrets stay out of its reach. */
function mcpEnv(env: Env, ctx: ExecutionContext, origin: string): McpEnv {
  return {
    OAUTH_STORE: env.UNICOU_MCP_OAUTH,
    API: mcpGateway(env, ctx),
    AUTHORIZE_LIMIT: env.UNICOU_MCP_AUTHORIZE_LIMIT,
    TOKEN_LIMIT: env.UNICOU_MCP_TOKEN_LIMIT,
    MCP_USER_LIMIT: env.UNICOU_MCP_USER_LIMIT,
    PUBLIC_ORIGIN: origin,
    RESOURCE_URL: `${origin}/mcp`,
    ACCOUNT_AUTHORIZE_URL: new URL('authorize', env.ACCOUNT_CENTER_URL || 'https://cycleuni.com/account/').href,
    UNIAUTH_CLIENT_ID: 'unicou',
    SIGN_IN_CALLBACK_URL: `${origin}${SIGN_IN_CALLBACK}`,
    GUIDE_URL: `${env.ABOUT_BASE ?? ''}/guide/mcp`,
    DCR_ENABLED: env.MCP_DCR_ENABLED ?? '0',
  };
}

/**
 * The answer to a request that is not the API's; null = it is.
 *
 * The MCP server is a static import on purpose: loaded at the first MCP request instead, evaluating it was most of that request's CPU
 * time, and nearly every MCP request is the first one of its isolate.
 */
export async function mcpSite(request: Request, env: Env, ctx: ExecutionContext): Promise<Response | null> {
  // Without the site's address there is nothing to bind tokens to, so no MCP server either.
  if (!isMcpPath(new URL(request.url).pathname) || !env.SITE_ORIGIN) return null;
  return serveMcpSite(request, mcpEnv(env, ctx, new URL(env.SITE_ORIGIN).origin), ctx);
}
