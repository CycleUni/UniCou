import type { OAuthStore } from './store';
import { MCP_KINDS, type McpGatewayRpc, type McpKind } from '../../api/src/mcp/contract';

export interface Env {
  OAUTH_STORE: DurableObjectNamespace<OAuthStore>;
  /** The OAuth library's store; the name is fixed by it. Not a binding: index.ts puts OAUTH_STORE behind it. */
  OAUTH_KV: KVNamespace;
  API: McpGatewayRpc;
  AUTHORIZE_LIMIT: RateLimit;
  TOKEN_LIMIT: RateLimit;
  MCP_USER_LIMIT: RateLimit;
  PUBLIC_ORIGIN: string;
  ACCOUNT_AUTHORIZE_URL: string;
  UNIAUTH_CLIENT_ID: string;
  GUIDE_URL: string;
  DCR_ENABLED: string;
}

export const resourceOf = (origin: string, kind: McpKind): string => `${origin}/${kind}`;

/** Which server an OAuth `resource` names; undefined when it is missing, several, or not ours. */
export function kindOf(origin: string, resource: string | string[] | undefined): McpKind | undefined {
  return MCP_KINDS.find((kind) => resource === resourceOf(origin, kind));
}
