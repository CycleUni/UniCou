/**
 * requireCourseRole (SDD §6.6): course_members is re-read on every request (in the sign-in check's own statement when
 * the path names the course, middleware/firstRead.ts), so removal or course deletion takes effect immediately. Outsiders get 404 (no existence leak); members with the wrong role get 403.
 * Students never see a course hidden from students (404, T-CRS-06).
 * A request made for an AI tool also needs a scope of the role held in this very course (docs/11-mcp-server.md §3), whatever [roles] says.
 * Mount after requireAuth. Result in c.var.course.
 */
import type { Context, MiddlewareHandler } from 'hono';
import type { AppEnv } from '../env';
import { AppError } from '../lib/errors';
import { isUuid } from '../lib/ids';
import { mcpCourseAllows, mcpPathOf } from '../mcp/scope';
import { loadVisibleCourseAccess, type CourseAccess, type CourseResource, type CourseRole } from '../services/courses/membership';
import { getAuth } from './auth';

export const STAFF: CourseRole[] = ['owner', 'ta'];
export const MEMBER: CourseRole[] = ['owner', 'ta', 'student'];

type Resolver = (c: Context<AppEnv>) => Promise<string | null> | string | null;
/** What the course is found by: a resource, and where the request carries its id. */
type ByResource = { resource: CourseResource; id: (c: Context<AppEnv>) => string | undefined };

/** `/courses/{cid}…`: the default. */
const BY_COURSE: ByResource = { resource: 'courses', id: (c) => c.req.param('cid') };
/** `/activities/{aid}…`: the course the activity belongs to. */
export const BY_ACTIVITY: ByResource = { resource: 'activities', id: (c) => c.req.param('aid') };

/** The caller's place in the course a resource belongs to: read with the sign-in check when the path starts with it. */
async function accessBy(c: Context<AppEnv>, resource: CourseResource, id: string): Promise<CourseAccess | null> {
  const first = c.get('first');
  if (first?.path.resource === resource && first.path.id === id) return first.access;
  return loadVisibleCourseAccess(c.env, id, getAuth(c).userId, resource);
}

export const requireCourseRole =
  (roles: CourseRole[], by: ByResource | Resolver = BY_COURSE): MiddlewareHandler<AppEnv> =>
  async (c, next) => {
    const auth = getAuth(c);
    const [resource, id] = typeof by === 'function' ? (['courses', await by(c)] as const) : [by.resource, by.id(c) ?? null];
    if (id === null || !isUuid(id)) throw new AppError('common.errNotFound');
    const access = await accessBy(c, resource, id);
    if (access === null) throw new AppError('common.errNotFound');
    if (!roles.includes(access.role)) throw new AppError('common.errForbidden');
    if (auth.mcp !== null && !mcpCourseAllows(auth.mcp, access.role, c.req.method, mcpPathOf(c.req.path)))
      throw new AppError('common.errForbidden');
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
