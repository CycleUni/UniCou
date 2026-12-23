import type { OAuthStore } from './store';
import type { McpGatewayRpc } from '../../api/src/mcp/contract';

export interface Env {
  OAUTH_STORE: DurableObjectNamespace<OAuthStore>;
  /** The OAuth library's store; the name is fixed by it. Not a binding: index.ts puts OAUTH_STORE behind it. */
  OAUTH_KV: KVNamespace;
  API: McpGatewayRpc;
  AUTHORIZE_LIMIT: RateLimit;
  TOKEN_LIMIT: RateLimit;
  MCP_USER_LIMIT: RateLimit;
  /** The OAuth issuer: where the sign-in and consent pages are. */
  PUBLIC_ORIGIN: string;
  /** The one address people give their AI app, and the only OAuth resource. */
  RESOURCE_URL: string;
  ACCOUNT_AUTHORIZE_URL: string;
  UNIAUTH_CLIENT_ID: string;
  GUIDE_URL: string;
  DCR_ENABLED: string;
}
