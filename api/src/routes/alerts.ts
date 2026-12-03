/**
 * Learning alerts 學習預警 (T-ALT-01～05, SDD §22.20). Staff only: students never see alerts.
 *   GET|PUT /courses/{cid}/alert-settings          rules, thresholds, on/off, the course's department
 *   GET     /courses/{cid}/alerts                  the alert list (?status=, ?include_cleared=1) and counts
 *   PATCH   /courses/{cid}/alerts/{aid}            mark cared / resolved / open, note
 *   POST    /courses/{cid}/alerts/{aid}/care       one care message to the student per episode (push)
 */
import { Hono } from 'hono';
import type { AppEnv } from '../env';
import { getAuth, requireAuth } from '../middleware/auth';
import { getCourse, requireActiveCourse, requireCourseRole, STAFF } from '../middleware/courseRole';
import { platformRateLimit } from '../middleware/rateLimit';
import { validate } from '../middleware/validate';
import { alertListQuery, alertParams, careMessageBody, patchAlertBody, putAlertSettingsBody } from '../schemas/alerts';
import { params } from '../schemas/common';
import { getAlertSettings, listAlerts, patchAlert, putAlertSettings, sendCare } from '../services/alerts/alerts';
import { requestMeta } from './helpers';

export const alertRoutes = new Hono<AppEnv>()
  .get('/:cid/alert-settings', requireAuth(), validate('param', params.cid), requireCourseRole(STAFF), async (c) => {
    c.header('Cache-Control', 'private, no-store');
    return c.json(await getAlertSettings(c.env, getCourse(c).courseId));
  })

  .put(
    '/:cid/alert-settings',
    requireAuth(),
    validate('param', params.cid),
    requireCourseRole(STAFF),
    requireActiveCourse(),
    platformRateLimit('course-update', '60/min'),
    validate('json', putAlertSettingsBody),
    async (c) => c.json(await putAlertSettings(c.env, getCourse(c).courseId, getAuth(c).userId, c.req.valid('json'), requestMeta(c))),
  )

  .get(
    '/:cid/alerts',
    requireAuth(),
    validate('param', params.cid),
    requireCourseRole(STAFF),
    validate('query', alertListQuery),
    async (c) => {
      c.header('Cache-Control', 'private, no-store');
      return c.json(await listAlerts(c.env, getCourse(c).courseId, c.req.valid('query')));
    },
  )

  .patch(
    '/:cid/alerts/:aid',
    requireAuth(),
    validate('param', alertParams),
    requireCourseRole(STAFF),
    platformRateLimit('course-update', '60/min'),
    validate('json', patchAlertBody),
    async (c) =>
      c.json(
        await patchAlert(c.env, getCourse(c).courseId, c.req.valid('param').aid, getAuth(c).userId, c.req.valid('json'), requestMeta(c)),
      ),
  )

  .post(
    '/:cid/alerts/:aid/care',
    requireAuth(),
    validate('param', alertParams),
    requireCourseRole(STAFF),
    requireActiveCourse(),
    platformRateLimit('alert-care', '30/min'),
    validate('json', careMessageBody),
    async (c) =>
      c.json(
        await sendCare(
          c.env,
          getCourse(c).courseId,
          c.req.valid('param').aid,
          getAuth(c).userId,
          c.req.valid('json').message,
          requestMeta(c),
        ),
      ),
  );
