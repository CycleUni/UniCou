/**
 * What a request made for an AI tool may do (docs/11-mcp-server.md §3, §4). The access token the gateway mints carries the
 * scopes the person approved, and every request outside this list is refused, by the gateway before
 * it dispatches and again in authenticate(): the same approach as the exam-only session (services/seb/examScope.ts).
 */
import type { CourseRole } from '../services/courses/membership';
import { kindOfScope, MCP_ALL_SCOPES, type McpMethod, type McpScope } from './contract';
import { MCP_CALLS } from './rules';
import type { McpCall } from './rules/types';

export interface McpAccess {
  scopes: readonly McpScope[];
}

export const mcpEnabled = (env: { MCP_ENABLED?: string }): boolean => env.MCP_ENABLED === '1';

/** The scopes when every one of them is known and there is at least one, else null. */
export function mcpScopesOf(scopes: readonly unknown[]): McpScope[] | null {
  const known: readonly unknown[] = MCP_ALL_SCOPES;
  return scopes.length > 0 && scopes.every((s) => known.includes(s)) ? ([...new Set(scopes)] as McpScope[]) : null;
}

/** The `mcp` claim of an access token; null when it is not one this version writes (the request is then refused). */
export function mcpOfClaim(claim: unknown): McpAccess | null {
  if (typeof claim !== 'object' || claim === null) return null;
  const { scopes } = claim as Record<string, unknown>;
  const known = Array.isArray(scopes) ? mcpScopesOf(scopes) : null;
  return known === null ? null : { scopes: known };
}

const UUID = '[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}';

/** As USERNAME_RE bounds it; `{username}` is not one of the ids. */
const USERNAME = '[a-z0-9_.]{3,20}';
const patternOf = (path: string) => path.replaceAll('{id}', `(${UUID})`).replaceAll('{username}', USERNAME);

const RULES = MCP_CALLS.map((call) => ({ call, path: new RegExp(`^${patternOf(call.path)}$`) }));

const allowing = (scopes: readonly string[], method: string, path: string) =>
  RULES.find((r) => r.call.method === method && r.call.scopes.some((s) => scopes.includes(s)) && r.path.test(path));

/** Scope → its calls, as the tables of docs/11-mcp-server.md §4. */
export const mcpCallsOf = (scope: McpScope): (readonly [McpMethod, string])[] =>
  MCP_CALLS.filter((c) => c.scopes.includes(scope)).map((c) => [c.method, c.path] as const);

/** The call one of [scopes] allows, with the ids in its path; null when none does. */
export function mcpCallFor(scopes: readonly string[], method: string, path: string): { call: McpCall; ids: string[] } | null {
  const rule = allowing(scopes, method, path);
  return rule === undefined ? null : { call: rule.call, ids: (rule.path.exec(path) ?? []).slice(1) };
}

/** Whether one of [scopes] allows this call ([path] without the API prefix or a query). */
export const mcpScopeAllows = (scopes: readonly string[], method: string, path: string): boolean =>
  allowing(scopes, method, path) !== undefined;

/**
 * Query parameters that make an allowed read answer more than its row says: `open` adds a live-channel ticket to the course
 * (a credential that shows running questions, outside this list), `friends` adds the friends list to the timetable, `show_email`
 * adds the addresses to the user list (SDD §22.76: a super admin asks for them in the console, each time).
 */
const REFUSED_QUERY = ['open', 'friends', 'show_email'];

export const mcpQueryAllowed = (query: Readonly<Record<string, unknown>>): boolean => !REFUSED_QUERY.some((k) => k in query);

/** A request's path as the list has it. */
export const mcpPathOf = (path: string): string => path.replace(/^\/api\/v1(?=\/)/, '');

/**
 * The call once more, now that the person's role in the course is known: only the scopes of that role count there, whatever roles the
 * route itself allows. Without it, someone who teaches one course could read running questions of another one they take, through a
 * route that any member may read.
 */
export const mcpCourseAllows = (mcp: McpAccess, role: CourseRole, method: string, path: string): boolean => {
  const kind = role === 'student' ? 'student' : 'teacher';
  return mcpScopeAllows(
    mcp.scopes.filter((scope) => kindOfScope(scope) === kind),
    method,
    path,
  );
};
