/**
 * What a request made for an AI tool may do (docs/11-mcp-server.md §3, §4). The access token the gateway mints carries the
 * scopes the person approved, and every request outside this list is refused, by the gateway before
 * it dispatches and again in authenticate(): the same approach as the exam-only session (services/seb/examScope.ts).
 */
import type { CourseRole } from '../services/courses/membership';
import { kindOfScope, MCP_ALL_SCOPES, type McpScope } from './contract';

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

/** Scope → the calls it allows; `{id}` stands for one UUID. Exactly the tables of docs/11-mcp-server.md §4. */
export const MCP_ALLOWED: Readonly<Record<McpScope, readonly (readonly ['GET' | 'POST', string])[]>> = {
  'student:read': [
    ['GET', '/courses'],
    ['GET', '/courses/{id}'],
    ['GET', '/me/timetable'],
    ['GET', '/courses/{id}/assignments'],
    ['GET', '/courses/{id}/announcements'],
    ['GET', '/announcements/{id}'],
  ],
  'student:records': [
    ['GET', '/courses/{id}/me/grade'],
    ['GET', '/courses/{id}/me/attendance'],
    ['GET', '/courses/{id}/me/stats'],
    ['GET', '/me/study-plan'],
  ],
  'student:plan': [['POST', '/me/study-exams']],
  // The same for both: a timetable is the person's own, whatever they are in a course. Reading it tells which periods there are.
  'student:timetable': [
    ['GET', '/me/timetable'],
    ['POST', '/me/timetable/entries'],
  ],
  'teacher:read': [
    ['GET', '/courses'],
    ['GET', '/courses/{id}'],
    ['GET', '/me/timetable'],
    ['GET', '/courses/{id}/folders'],
    ['GET', '/courses/{id}/activities'],
    ['GET', '/activities/{id}'],
    ['GET', '/activities/{id}/stats'],
    ['GET', '/activities/{id}/exam-stats'],
    ['GET', '/activities/{id}/item-analysis'],
    ['GET', '/courses/{id}/assignments'],
    ['GET', '/courses/{id}/announcements'],
    ['GET', '/courses/{id}/stats/folders'],
    ['GET', '/courses/{id}/review-hotspots'],
  ],
  'teacher:students': [
    ['GET', '/courses/{id}/members'],
    ['GET', '/courses/{id}/attendance/summary'],
    ['GET', '/courses/{id}/grades'],
    ['GET', '/courses/{id}/stats/students'],
    ['GET', '/activities/{id}/responses'],
    ['GET', '/assignments/{id}/submissions'],
    ['GET', '/courses/{id}/early-warning'],
  ],
  'teacher:draft': [
    ['POST', '/courses/{id}/activities'],
    ['POST', '/courses/{id}/assignments'],
  ],
  'teacher:timetable': [
    ['GET', '/me/timetable'],
    ['POST', '/me/timetable/entries'],
  ],
  'teacher:announce': [['POST', '/courses/{id}/announcements']],
  'admin:read': [
    ['GET', '/admin/overview'],
    ['GET', '/admin/stats/active-users'],
    ['GET', '/admin/stats/timeseries'],
    ['GET', '/admin/stats/engagement'],
    ['GET', '/admin/stats/retention'],
    ['GET', '/admin/stats/alerts'],
    ['GET', '/admin/schools'],
    ['GET', '/admin/courses'],
    ['GET', '/admin/courses/{id}'],
  ],
  'admin:people': [
    ['GET', '/admin/users'],
    ['GET', '/admin/teacher-applications'],
  ],
  'admin:audit': [['GET', '/admin/audit']],
};

const UUID = '[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}';

const RULES = Object.entries(MCP_ALLOWED).flatMap(([scope, calls]) =>
  calls.map(([method, path]) => ({ scope, method, path: new RegExp(`^${path.replaceAll('{id}', UUID)}$`) })),
);

/** Whether one of [scopes] allows this call ([path] without the API prefix or a query). */
export const mcpScopeAllows = (scopes: readonly string[], method: string, path: string): boolean =>
  RULES.some((r) => r.method === method && scopes.includes(r.scope) && r.path.test(path));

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

/**
 * The body as it may be written, or null when it may not be: an AI tool only prepares. Questions and assignments are always
 * drafts (the activity default is `ready`), and exams and peer reviews are not made here.
 */
export function mcpBody(path: string, body: Readonly<Record<string, unknown>>): Record<string, unknown> | null {
  if (path.endsWith('/assignments')) return { ...body, status: 'draft' };
  if (!path.endsWith('/activities')) return { ...body };
  const kind = body.kind ?? 'question';
  if ((kind !== 'question' && kind !== 'set') || 'exam' in body || 'peer' in body) return null;
  return { ...body, kind, status: 'draft' };
}
