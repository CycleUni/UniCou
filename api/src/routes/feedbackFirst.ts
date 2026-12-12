/** /api/v1/assignments/{hid}/feedback-first*, …/my-feedback/* (SDD §22.61 回饋先行; P1-26). */
import { Hono } from 'hono';
import { z } from 'zod';
import type { AppEnv } from '../env';
import { getAuth, requireAuth } from '../middleware/auth';
import { requireCourseRole, STAFF } from '../middleware/courseRole';
import { platformRateLimit } from '../middleware/rateLimit';
import { noBody, validate } from '../middleware/validate';
import { uuid } from '../schemas/common';
import { assignmentCourseId } from '../services/assignments/assignments';
import {
  openFeedback,
  remindReveal,
  removeReveal,
  resolveReply,
  respondToFeedback,
  revealOverview,
  setReveal,
} from '../services/assignments/feedbackFirst';
import { requestMeta } from './helpers';

const hidParam = z.object({ hid: uuid });
const replyParam = z.object({ hid: uuid, uid: uuid });
const setBody = z.strictObject({
  until: z.number({ error: 'hw.validation.revealUntil' }).int('hw.validation.revealUntil'),
  allow_revision: z.boolean().default(false),
});
const responseBody = z.strictObject({
  point: z.string({ error: 'hw.validation.revealPoint' }).trim().min(1, 'hw.validation.revealPoint').max(2000, 'hw.validation.revealPoint'),
  note: z.string({ error: 'hw.validation.revealNote' }).trim().max(1000, 'hw.validation.revealNote').default(''),
  file_id: uuid.optional(),
});
const resultBody = z.strictObject({ result: z.enum(['accepted', 'rejected']) });
const byAssignment = (roles: Parameters<typeof requireCourseRole>[0]) =>
  requireCourseRole(roles, (c) => assignmentCourseId(c.env, c.req.param('hid') ?? ''));

export const feedbackFirstRoutes = new Hono<AppEnv>()
  .get('/:hid/feedback-first', requireAuth(), validate('param', hidParam), byAssignment(STAFF), async (c) => {
    c.header('Cache-Control', 'private, no-store');
    return c.json(await revealOverview(c.env, c.req.valid('param').hid));
  })
  .put(
    '/:hid/feedback-first',
    requireAuth(),
    validate('param', hidParam),
    byAssignment(STAFF),
    platformRateLimit('assignments', '30/min'),
    validate('json', setBody),
    async (c) => c.json(await setReveal(c.env, c.req.valid('param').hid, getAuth(c).userId, c.req.valid('json'), requestMeta(c))),
  )
  .delete(
    '/:hid/feedback-first',
    requireAuth(),
    validate('param', hidParam),
    byAssignment(STAFF),
    platformRateLimit('assignments', '30/min'),
    noBody(),
    async (c) => {
      await removeReveal(c.env, c.req.valid('param').hid, getAuth(c).userId, requestMeta(c));
      return c.body(null, 204);
    },
  )
  .post(
    '/:hid/feedback-first/remind',
    requireAuth(),
    validate('param', hidParam),
    byAssignment(STAFF),
    platformRateLimit('assignments', '30/min'),
    noBody(),
    async (c) => c.json(await remindReveal(c.env, c.req.valid('param').hid, getAuth(c).userId, requestMeta(c))),
  )
  .put(
    '/:hid/feedback-first/replies/:uid',
    requireAuth(),
    validate('param', replyParam),
    byAssignment(STAFF),
    platformRateLimit('hw-grade', '120/min'),
    validate('json', resultBody),
    async (c) => {
      const { hid, uid } = c.req.valid('param');
      return c.json(await resolveReply(c.env, hid, uid, getAuth(c).userId, c.req.valid('json').result, requestMeta(c)));
    },
  )
  .put(
    '/:hid/my-feedback/open',
    requireAuth(),
    validate('param', hidParam),
    byAssignment(['student']),
    platformRateLimit('hw-feedback', '60/min'),
    noBody(),
    async (c) => {
      c.header('Cache-Control', 'private, no-store');
      return c.json(await openFeedback(c.env, c.req.valid('param').hid, getAuth(c).userId));
    },
  )
  .put(
    '/:hid/my-feedback/response',
    requireAuth(),
    validate('param', hidParam),
    byAssignment(['student']),
    platformRateLimit('hw-submit', '10/min'),
    validate('json', responseBody),
    async (c) => {
      c.header('Cache-Control', 'private, no-store');
      return c.json(await respondToFeedback(c.env, c.req.valid('param').hid, getAuth(c).userId, c.req.valid('json'), requestMeta(c)));
    },
  );
