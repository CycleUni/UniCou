/**
 * The contract between the MCP server (../../../mcp-server, its own Worker) and this API (docs/11-mcp-server.md).
 * The MCP server reaches the API only through the `McpGateway` entrypoint (a service binding) and imports this file, so both sides
 * share one definition. Keep it free of imports: it is bundled into both Workers.
 */

/** One MCP server per audience, each an OAuth resource of its own. */
export const MCP_KINDS = ['student', 'teacher', 'admin'] as const;
export type McpKind = (typeof MCP_KINDS)[number];

/** Every scope, by server. The first one of each is what any access needs; the others are asked for on the consent page. */
export const MCP_SCOPES = {
  student: ['student:read', 'student:records', 'student:plan'],
  teacher: ['teacher:read', 'teacher:students', 'teacher:draft', 'teacher:announce'],
  admin: ['admin:read', 'admin:people', 'admin:audit'],
} as const satisfies Record<McpKind, readonly string[]>;
export type McpScope = (typeof MCP_SCOPES)[McpKind][number];

/** How long a connection lasts before the person signs in again (seconds). An admin's is never renewed. */
export const MCP_GRANT_TTL: Record<McpKind, number> = { student: 30 * 86_400, teacher: 30 * 86_400, admin: 8 * 3600 };

export type McpErrorCode =
  /** MCP is switched off (MCP_ENABLED), or accounts are not UniAuth's. */
  | 'disabled'
  /** The one-time code is wrong, used or expired. */
  | 'invalid_code'
  /** The account may not use this server (not an administrator; teaches no course). */
  | 'role_not_allowed'
  /** The terms still have to be accepted in UniCou. */
  | 'terms_required'
  /** An administrator who did not sign in with a passkey while one is required. */
  | 'passkey_required'
  /** Banned, deactivated or deleted. */
  | 'account_disabled'
  /** The connection is over: signed out everywhere, password changed, expired, or not a genuine ticket. */
  | 'revoked'
  /** The scope, method and path are not a combination the MCP server may call. */
  | 'forbidden'
  /** Temporary: try again. */
  | 'unavailable';

export type McpResult<T> = { ok: true; data: T } | { ok: false; code: McpErrorCode };

export interface McpRedeemInput {
  code: string;
  codeVerifier: string;
  redirectUri: string;
  kind: McpKind;
  /** The scopes the person approved. */
  scopes: string[];
  /** The MCP client's name, for the audit log. */
  clientName: string;
  clientIp?: string | undefined;
}

export interface McpConnection {
  /**
   * Opaque to the MCP server and signed by the API: who, which server, which scopes, until when. The MCP server cannot make one or
   * change one, so it can only ever act for people who approved it.
   */
  ticket: string;
  userId: string;
  displayName: string;
  locale: 'zh-TW' | 'en';
  /** Epoch seconds. */
  expiresAt: number;
}

export interface McpCallInput {
  /** The scopes of the access token presented now; what the call may do is these AND the ticket's. */
  scopes: string[];
  method: 'GET' | 'POST';
  /** Without the API prefix or a query, e.g. /courses/<id>/assignments. */
  path: string;
  query?: Record<string, string> | undefined;
  body?: Record<string, unknown> | undefined;
  /** A UUID, for creates. */
  idempotencyKey?: string | undefined;
  clientIp?: string | undefined;
}

export interface McpCallOutput {
  /** The API's own HTTP status (403 and 404 come back here, not as an McpErrorCode). */
  status: number;
  /** The parsed JSON answer; null without one. */
  body: unknown;
}

/** The RPC surface of the `McpGateway` entrypoint. */
export interface McpGatewayRpc {
  settings(): Promise<{ enabled: boolean; adminPasskeyRequired: boolean }>;
  /** Redeem the code CycleUni sent the browser back with, and open a connection. */
  redeem(input: McpRedeemInput): Promise<McpResult<McpConnection>>;
  /** Is the connection still good? Asked on every MCP request, so a ban or "sign out everywhere" ends it at once. */
  check(ticket: string): Promise<McpResult<{ userId: string }>>;
  /** At each OAuth refresh: ask UniAuth again. Same expiry; always refused for an admin's. */
  renew(ticket: string): Promise<McpResult<McpConnection>>;
  call(ticket: string, input: McpCallInput): Promise<McpResult<McpCallOutput>>;
}
