/** /api/v1/courses/{cid}/stats/* (SDD §9.2 GRD). Authorise → viewerEdgeCache → compute. */
import { Hono, type Context } from 'hono';
import type { AppEnv } from '../env';
import { pageQuery } from '../lib/cursor';
import { signedInWith } from '../middleware/auth';
import { viewerEdgeCache } from '../middleware/cache';
import { getCourse, requireCourseRole, STAFF } from '../middleware/courseRole';
import { validate } from '../middleware/validate';
import { params, uuid } from '../schemas/common';
import { enqueueStatsWarm } from '../services/exports/exports';
import { folderStats, isLargeCourse, statsRowsRead, studentStats, summaryStats } from '../services/stats/stats';

const studentsQuery = pageQuery.extend({ folder: uuid.optional() });

const signedInRows = signedInWith((db, _userId, c) => statsRowsRead(db, c.req.param('cid') ?? ''));

/**
 * Large courses (A-12): above STATS_SYNC_MAX_ROWS answer 202 and compute in the background into the same
 * cache key; the client polls. Returns the 202 response, or null to compute synchronously.
 */
async function deferIfLarge(c: Context<AppEnv>, routeId: string): Promise<Response | null> {
  const course = getCourse(c);
  if (!isLargeCourse(signedInRows.of(c))) return null;
  await enqueueStatsWarm(c.env, { routeId, courseId: course.courseId, statsRev: course.statsRev, url: c.req.url });
  c.header('Retry-After', '5');
  return c.json({ status: 'computing', retry_after: 5 }, 202);
}

export const statsRoutes = new Hono<AppEnv>()
  .get(
    '/:cid/stats/students',
    signedInRows.guard,
    validate('param', params.cid),
    requireCourseRole(STAFF),
    validate('query', studentsQuery),
    viewerEdgeCache('stats-students'),
    async (c) => {
      return (await deferIfLarge(c, 'stats-students')) ?? c.json(await studentStats(c.env, getCourse(c).courseId, c.req.valid('query')));
    },
  )
  .get(
    '/:cid/stats/folders',
    signedInRows.guard,
    validate('param', params.cid),
    requireCourseRole(STAFF),
    viewerEdgeCache('stats-folders'),
    async (c) => {
      return (await deferIfLarge(c, 'stats-folders')) ?? c.json(await folderStats(c.env, getCourse(c).courseId));
    },
  )
  .get(
    '/:cid/stats/summary',
    signedInRows.guard,
    validate('param', params.cid),
    requireCourseRole(STAFF),
    validate('query', pageQuery),
    viewerEdgeCache('stats-summary'),
    async (c) => {
      return (await deferIfLarge(c, 'stats-summary')) ?? c.json(await summaryStats(c.env, getCourse(c).courseId, c.req.valid('query')));
    },
  );
