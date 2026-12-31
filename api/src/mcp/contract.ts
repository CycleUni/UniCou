/**
 * The contract between the MCP server (../../../mcp-server) and this API (docs/11-mcp-server.md). It is the only file of the API the MCP
 * server imports (its eslint.config.js says so), and `McpGatewayRpc` the only way it reaches the API. Keep it free of imports.
 */

/**
 * What someone may be to UniCou. One connection can hold several; in a course only the role held there counts (scope.ts). `me` is
 * everybody: their own things, which belong to no course.
 */
export const MCP_KINDS = ['me', 'student', 'teacher', 'admin'] as const;
export type McpKind = (typeof MCP_KINDS)[number];

/** Every scope, by role. The first one of each comes with any other of that role, except of `me`, where each stands alone. */
export const MCP_SCOPES = {
  me: ['me:timetable', 'me:library', 'me:settings', 'me:social'],
  student: ['student:read', 'student:records', 'student:plan', 'student:work', 'student:messages'],
  teacher: [
    'teacher:read',
    'teacher:students',
    'teacher:draft',
    'teacher:content',
    'teacher:live',
    'teacher:grades',
    'teacher:roster',
    'teacher:announce',
    'teacher:messages',
  ],
  admin: ['admin:read', 'admin:people', 'admin:audit', 'admin:manage'],
} as const satisfies Record<McpKind, readonly string[]>;
export type McpScope = (typeof MCP_SCOPES)[McpKind][number];

export const MCP_ALL_SCOPES: readonly McpScope[] = MCP_KINDS.flatMap((kind) => [...MCP_SCOPES[kind]]);

/** The role a scope belongs to. */
export const kindOfScope = (scope: McpScope): McpKind => scope.slice(0, scope.indexOf(':')) as McpKind;
/** Whether these scopes reach the admin API. Such a connection is short, never renewed, and opened by a sign-in of its own. */
export const hasAdminScope = (scopes: readonly McpScope[]): boolean => scopes.some((scope) => kindOfScope(scope) === 'admin');

/**
 * How long a connection may go unused before the person signs in again (seconds): every refresh starts it anew, as in the app itself.
 * Long enough for a summer break.
 */
export const MCP_GRANT_TTL = 180 * 86_400;
/** With any admin scope: from the sign-in, and never extended. */
export const MCP_ADMIN_GRANT_TTL = 8 * 3600;

export type McpErrorCode =
  /** MCP is switched off (MCP_ENABLED), or accounts are not UniAuth's. */
  | 'disabled'
  /** The one-time code or the sign-in made from it is wrong, used or expired. */
  | 'invalid_code'
  /** The account does not have the role of a scope that was asked for. */
  | 'role_not_allowed'
  /** The terms still have to be accepted in UniCou. */
  | 'terms_required'
  /** Admin scopes without a passkey sign-in while one is required. */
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

export interface McpSignInInput {
  code: string;
  codeVerifier: string;
  redirectUri: string;
}

/** Who signed in, before anything was agreed to. It opens nothing by itself. */
export interface McpIdentity {
  /** Opaque and signed by the API, good for some minutes: what open() takes. */
  identity: string;
  userId: string;
  displayName: string;
  locale: 'zh-TW' | 'en';
  /** The roles this account has now: what the consent page offers. */
  kinds: McpKind[];
}

export interface McpOpenInput {
  identity: string;
  /** The scopes the person approved. */
  scopes: string[];
  /** The MCP client's name, for the audit log. */
  clientName: string;
  clientIp?: string | undefined;
}

export interface McpConnection {
  /**
   * Opaque to the MCP server and signed by the API: who, which scopes, until when. The MCP server cannot make one or
   * change one, so it can only ever act for people who approved it.
   */
  ticket: string;
  userId: string;
  displayName: string;
  locale: 'zh-TW' | 'en';
  /** Epoch seconds. */
  expiresAt: number;
  /** The account's `token_version` in the ticket: kept beside the grant, so that "sign out everywhere" also takes it off the list. */
  tokenVersion: number;
}

export type McpMethod = 'GET' | 'POST' | 'PUT' | 'PATCH' | 'DELETE';

export interface McpCallInput {
  /** The scopes of the access token presented now; what the call may do is these AND the ticket's. */
  scopes: string[];
  method: McpMethod;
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

/** What gateway.ts offers the MCP server. */
export interface McpGatewayRpc {
  settings(): Promise<{ enabled: boolean; adminPasskeyRequired: boolean }>;
  /** Redeem the code CycleUni sent the browser back with: who it is, and what they may be asked to approve. */
  signIn(input: McpSignInInput): Promise<McpResult<McpIdentity>>;
  /** Open a connection for someone who signed in and approved. The account and its roles are judged again. */
  open(input: McpOpenInput): Promise<McpResult<McpConnection>>;
  /** Is the connection still good? Asked on every MCP request, so a ban or "sign out everywhere" ends it at once. */
  check(ticket: string): Promise<McpResult<{ userId: string }>>;
  /** At each OAuth refresh: ask UniAuth again. Same expiry; always refused with an admin scope. */
  renew(ticket: string): Promise<McpResult<McpConnection>>;
  call(ticket: string, input: McpCallInput): Promise<McpResult<McpCallOutput>>;
}
