/**
 * /api/v1/activities/{aid}/peer/* and /peer-reviews (SDD §9.2; M5-B07: T-PEER-03/04, S-PEER-01/02).
 *  - PUT  /activities/{aid}/peer/targets   staff, 60/min, naturally idempotent (whole set of groups)
 *  - POST /activities/{aid}/peer-reviews   course student, 30/min, Idempotency-Key required
 *  - GET  /activities/{aid}/peer/results   staff
 */
import { Hono, type Context } from 'hono';
import * as z from 'zod';
import type { AppEnv } from '../env';
import type { Actor } from '../durable-objects/live/protocol';
import { getAuth } from '../middleware/auth';
import { BY_ACTIVITY, getCourse, requireCourseRole, STAFF } from '../middleware/courseRole';
import { REPLAYED_HEADER, requireIdempotencyKey } from '../middleware/idempotency';
import { platformRateLimit } from '../middleware/rateLimit';
import { validate } from '../middleware/validate';
import { uuid } from '../schemas/common';
import { peerResultsQuery, peerReviewBody, peerTargetsBody } from '../schemas/peer';
import { peerResults, setPeerTargets, submitPeerReview } from '../services/peer/peer';
import { activityOf, activityRowOf, signedInActivity, signedInActivityRow } from './activityReads';

const aidParam = z.object({ aid: uuid });
const byActivity = (roles: Parameters<typeof requireCourseRole>[0]) => requireCourseRole(roles, BY_ACTIVITY);
const actorOf = (c: Context<AppEnv>): Actor => ({ userId: getAuth(c).userId, courseRole: getCourse(c).role, displayName: '' });

export const peerRoutes = new Hono<AppEnv>()
  .put(
    '/:aid/peer/targets',
    signedInActivityRow.guard,
    validate('param', aidParam),
    byActivity(STAFF),
    platformRateLimit('peer-targets', '60/min'),
    validate('json', peerTargetsBody),
    async (c) => c.json(await setPeerTargets(c.env, c.req.valid('param').aid, c.req.valid('json').group_ids, activityRowOf(c))),
  )
  .post(
    '/:aid/peer-reviews',
    signedInActivityRow.guard,
    validate('param', aidParam),
    byActivity(['student']),
    platformRateLimit('peer-review', '30/min'),
    requireIdempotencyKey(),
    validate('json', peerReviewBody),
    async (c) => {
      const result = await submitPeerReview(c.env, activityRowOf(c), actorOf(c), c.req.valid('json'), c.get('idemKey') ?? '');
      if (result.replayed) c.header(REPLAYED_HEADER, 'true');
      const { replayed: _r, ...body } = result;
      return c.json(body);
    },
  )
  .get(
    '/:aid/peer/results',
    signedInActivity.guard,
    validate('param', aidParam),
    byActivity(STAFF),
    validate('query', peerResultsQuery),
    async (c) => {
      c.header('Cache-Control', 'private, no-store');
      return c.json(
        await peerResults(c.env, activityOf(c), {
          hideReviewers: c.req.valid('query').hide_reviewers,
          viewerId: getAuth(c).userId,
        }),
      );
    },
  );
