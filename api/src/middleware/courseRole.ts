/**
 * requireCourseRole (SDD §6.6): re-reads course_members on every request, so removal or course deletion
 * takes effect immediately. Outsiders get 404 (no existence leak); members with the wrong role get 403.
 * Students never see a course hidden from students (404, T-CRS-06).
 * A request made for an AI tool also needs the role its MCP server is for (docs/11-mcp-server.md §3), whatever [roles] says.
 * Mount after requireAuth. Result in c.var.course.
 */
import type { Context, MiddlewareHandler } from 'hono';
import type { AppEnv } from '../env';
import { AppError } from '../lib/errors';
import { isUuid } from '../lib/ids';
import { mcpCourseRoleAllowed } from '../mcp/scope';
import { loadVisibleCourseAccess, type CourseAccess, type CourseRole } from '../services/courses/membership';
import { getAuth } from './auth';

export const STAFF: CourseRole[] = ['owner', 'ta'];
export const MEMBER: CourseRole[] = ['owner', 'ta', 'student'];

type Resolver = (c: Context<AppEnv>) => Promise<string | null> | string | null;

const fromParam: Resolver = (c) => c.req.param('cid') ?? null;

export const requireCourseRole =
  (roles: CourseRole[], resolve: Resolver = fromParam): MiddlewareHandler<AppEnv> =>
  async (c, next) => {
    const auth = getAuth(c);
    const courseId = await resolve(c);
    if (courseId === null || !isUuid(courseId)) throw new AppError('common.errNotFound');
    const access = await loadVisibleCourseAccess(c.env, courseId, auth.userId);
    if (access === null) throw new AppError('common.errNotFound');
    if (!roles.includes(access.role)) throw new AppError('common.errForbidden');
    if (auth.mcp !== null && !mcpCourseRoleAllowed(auth.mcp.kind, access.role)) throw new AppError('common.errForbidden');
    c.set('course', access);
    await next();
  };

/**
 * SDD §22.11: archived courses are read-only. Mount after requireCourseRole on every route that creates or
 * opens something (attendance, activities, assignments, announcements, draws) or edits course settings;
 * reads, grading, exports, deletes and archive/unarchive stay allowed. 409 courses.errArchived.
 */
export const requireActiveCourse = (): MiddlewareHandler<AppEnv> => async (c, next) => {
  if (getCourse(c).archived) throw new AppError('courses.errArchived');
  await next();
};

export function getCourse(c: Context<AppEnv>): CourseAccess {
  const v = c.get('course');
  if (v === undefined) throw new AppError('common.errNotFound');
  return v;
}

export function isStaff(role: CourseRole): boolean {
  return role === 'owner' || role === 'ta';
}
