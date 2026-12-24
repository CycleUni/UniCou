import type { McpGatewayRpc } from '../../api/src/mcp/contract';
import type { OAuthStore } from './store';

/**
 * Everything the MCP server gets from the Worker it runs in (api/src/mcp/site.ts puts it together). No database, no secret and no
 * other binding: what it knows about UniCou comes from `API`, which checks every call.
 */
export interface McpEnv {
  OAUTH_STORE: DurableObjectNamespace<OAuthStore>;
  API: McpGatewayRpc;
  /** Consent page and callback, per IP. */
  AUTHORIZE_LIMIT: RateLimit;
  /** Token endpoint, per IP. */
  TOKEN_LIMIT: RateLimit;
  /** MCP requests, per person. */
  MCP_USER_LIMIT: RateLimit;
  /** The OAuth issuer: the site's address. No trailing slash. */
  PUBLIC_ORIGIN: string;
  /** The one address people give their AI app, and the only OAuth resource: tokens are bound to exactly this. The pages are below it. */
  RESOURCE_URL: string;
  /** Where people sign in (UniAuth). The client's redirect URIs must include SIGN_IN_CALLBACK_URL. */
  ACCOUNT_AUTHORIZE_URL: string;
  UNIAUTH_CLIENT_ID: string;
  /** Where it sends them back to: shared by all of UniCou, passed on to <RESOURCE_URL>/callback when the state starts with `mcp.`. */
  SIGN_IN_CALLBACK_URL: string;
  /** Where a browser that opens RESOURCE_URL goes. */
  GUIDE_URL: string;
  /** "1" opens dynamic client registration: anonymous writes to the store, deprecated in MCP 2026-07-28 (docs/11 §6). */
  DCR_ENABLED: string;
}

export interface Env extends McpEnv {
  /** The OAuth library's store; the name is fixed by it. index.ts puts OAUTH_STORE behind it. */
  OAUTH_KV: KVNamespace;
}
