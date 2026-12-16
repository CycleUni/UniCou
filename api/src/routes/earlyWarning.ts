/**
 * Early-warning draft and tutor hand-off sheet (P1-28, SDD §22.60). Course staff only; students never see any of it, and
 * nothing here sends anything to anyone.
 *   GET  /courses/{cid}/early-warning            the draft: who the rules point at, with the records behind each reason
 *   PUT  /courses/{cid}/early-warning/{uid}      confirm / exclude one student, or take the decision back
 *   POST /courses/{cid}/early-warning/handoff    the confirmed students as a CSV to give the tutor (audited)
 */
import { Hono } from 'hono';
import type { AppEnv } from '../env';
import { getAuth, requireAuth } from '../middleware/auth';
import { getCourse, requireActiveCourse, requireCourseRole, STAFF } from '../middleware/courseRole';
import { platformRateLimit } from '../middleware/rateLimit';
import { noBody, validate } from '../middleware/validate';
import { params } from '../schemas/common';
import { earlyWarningDecisionBody, earlyWarningStudentParams } from '../schemas/earlyWarning';
import { decideEarlyWarning, earlyWarningDraft, earlyWarningHandoff } from '../services/alerts/earlyWarning';
import { requestMeta } from './helpers';

export const earlyWarningRoutes = new Hono<AppEnv>()
  .get('/:cid/early-warning', requireAuth(), validate('param', params.cid), requireCourseRole(STAFF), async (c) => {
    c.header('Cache-Control', 'private, no-store');
    return c.json(await earlyWarningDraft(c.env, getCourse(c).courseId));
  })

  .put(
    '/:cid/early-warning/:uid',
    requireAuth(),
    validate('param', earlyWarningStudentParams),
    requireCourseRole(STAFF),
    requireActiveCourse(),
    // A teacher goes down the list one tap at a time.
    platformRateLimit('early-warning-decide', '120/min'),
    validate('json', earlyWarningDecisionBody),
    async (c) =>
      c.json(
        await decideEarlyWarning(
          c.env,
          getCourse(c).courseId,
          c.req.valid('param').uid,
          getAuth(c).userId,
          c.req.valid('json'),
          requestMeta(c),
        ),
      ),
  )

  .post(
    '/:cid/early-warning/handoff',
    requireAuth(),
    validate('param', params.cid),
    requireCourseRole(STAFF),
    platformRateLimit('early-warning-handoff', '10/min'),
    noBody(),
    async (c) => {
      const cid = getCourse(c).courseId;
      const csv = await earlyWarningHandoff(c.env, cid, getAuth(c).userId, requestMeta(c));
      return c.body(csv, 200, {
        'Content-Type': 'text/csv; charset=utf-8',
        'Content-Disposition': `attachment; filename="tutor-handoff-${cid}.csv"`,
        'Cache-Control': 'private, no-store',
      });
    },
  );
