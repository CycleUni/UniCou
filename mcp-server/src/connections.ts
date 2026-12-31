/** A person's own connections, for the account page of the App (docs/11-mcp-server.md §2.4). Only the API calls this, with its own user. */
import type { GrantSummary, OAuthHelpers } from '@cloudflare/workers-oauth-provider';
import { MCP_ALL_SCOPES, MCP_GRANT_TTL, hasAdminScope, type McpScope } from '../../api/src/mcp/contract';
import type { McpEnv } from './env';
import { SCOPES, type Locale } from './i18n';
import { oauth } from './oauth';
import { plainName } from './pages';
import { kvOn } from './store';

/** What is kept with a grant. Grants from before the last two were added carry `roles` only. */
export interface GrantMetadata {
  roles: string[];
  clientName?: string;
  tv?: number;
}

export interface OwnConnection {
  id: string;
  /** As the tool registered it: a stranger's text. */
  name: string;
  /** Epoch milliseconds. */
  connected_at: number;
  /** Null for a connection with admin rights, which is never renewed. */
  last_used_at: number | null;
  /** The consent page's words for what was approved. */
  permissions: { scope: McpScope; label: Record<Locale, string> }[];
}

/** Longer than any refresh under way. */
const ENDED_KEPT_SECONDS = 86_400;
/** More than one person connects; each is one read of the store. */
const LIMIT = 40;

function helpers(env: McpEnv): { api: OAuthHelpers; kv: KVNamespace } {
  const kv = kvOn(env.OAUTH_STORE);
  const full = { ...env, OAUTH_KV: kv };
  return { api: oauth(full).authorizationServer.getOAuthApi(full), kv };
}

/** Without a name kept with the grant: where the tool's own document lives, or its id. */
function fallbackName(clientId: string): string {
  return URL.canParse(clientId) ? new URL(clientId).host : clientId;
}

/**
 * The grants that are connections: a code not yet exchanged has no expiry, and one from before "sign out everywhere"
 * ([tokenVersion]) no longer works.
 */
async function live(env: McpEnv, userId: string, tokenVersion: number): Promise<GrantSummary[]> {
  const { items } = await helpers(env).api.listUserGrants(userId, { limit: LIMIT });
  return items.filter((g) => {
    const tv = (g.metadata as GrantMetadata | undefined)?.tv;
    return g.expiresAt !== undefined && (tv === undefined || tv === tokenVersion);
  });
}

/** Newest first. "Last used" is the last refresh: each one moves the expiry to now + MCP_GRANT_TTL, within the access token's hour. */
export async function ownConnections(env: McpEnv, userId: string, tokenVersion: number): Promise<OwnConnection[]> {
  const grants = await live(env, userId, tokenVersion);
  return grants
    .sort((a, b) => b.createdAt - a.createdAt)
    .map((g) => {
      const scopes = MCP_ALL_SCOPES.filter((s) => g.scope.includes(s));
      const used = Math.max(g.createdAt, (g.expiresAt ?? 0) - MCP_GRANT_TTL);
      return {
        id: g.id,
        name: plainName((g.metadata as GrantMetadata | undefined)?.clientName ?? fallbackName(g.clientId)),
        connected_at: g.createdAt * 1000,
        last_used_at: hasAdminScope(scopes) ? null : used * 1000,
        permissions: scopes.map((scope) => ({ scope, label: SCOPES[scope].label })),
      };
    });
}

/** Ends one of [userId]'s connections: its access and refresh tokens stop at once. False when it is not theirs or not there. */
export async function endConnection(env: McpEnv, userId: string, id: string): Promise<boolean> {
  const { api, kv } = helpers(env);
  const key = `grant:${userId}:${id}`;
  if (!/^[A-Za-z0-9_-]{1,64}$/.test(id) || (await kv.get(key)) === null) return false;
  await kv.put(`ended:${userId}:${id}`, '1', { expirationTtl: ENDED_KEPT_SECONDS });
  await api.revokeGrant(id, userId);
  return true;
}
