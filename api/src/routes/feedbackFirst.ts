/** /api/v1/assignments/{hid}/feedback-first*, …/my-feedback/* (SDD §22.61, feedback-first; P1-26). */
import { Hono } from 'hono';
import * as z from 'zod';
import type { AppEnv } from '../env';
import { getAuth, requireAuth, signedInWith } from '../middleware/auth';
import { getCourse, STAFF } from '../middleware/courseRole';
import { platformRateLimit } from '../middleware/rateLimit';
import { noBody, validate } from '../middleware/validate';
import { uuid } from '../schemas/common';
import {
  myFeedbackRead,
  NOTE_MAX,
  noteLength,
  openFeedback,
  overviewRead,
  remindRead,
  remindReveal,
  removeReveal,
  resolveReply,
  respondToFeedback,
  revealHeadRead,
  revealOverview,
  setReveal,
} from '../services/assignments/feedbackFirst';
import { byAssignment, hidParam, submissionParam } from './assignments';
import { requestMeta } from './helpers';

const setBody = z.strictObject({
  until: z.number({ error: 'hw.validation.revealUntil' }).int('hw.validation.revealUntil'),
  allow_revision: z.boolean().default(false),
});
const responseBody = z.strictObject({
  point: z.string({ error: 'hw.validation.revealPoint' }).trim().min(1, 'hw.validation.revealPoint').max(2000, 'hw.validation.revealPoint'),
  note: z
    .string({ error: 'hw.validation.revealNote' })
    .trim()
    .refine((s) => noteLength(s) <= NOTE_MAX, 'hw.validation.revealNote')
    .default(''),
  file_id: uuid.optional(),
});
const resultBody = z.strictObject({ result: z.enum(['accepted', 'rejected']) });

// What each route reads rides the sign-in check (SDD §22.77); its answer is used after the course role was checked.
const signedInOverview = signedInWith((db, _userId, c) => overviewRead(db, c.req.param('hid') ?? ''));
const signedInHead = signedInWith((db, _userId, c) => revealHeadRead(db, c.req.param('hid') ?? ''));
const signedInRemind = signedInWith((db, _userId, c) => remindRead(db, c.req.param('hid') ?? ''));
const signedInMine = signedInWith((db, userId, c) => myFeedbackRead(db, c.req.param('hid') ?? '', userId));

export const feedbackFirstRoutes = new Hono<AppEnv>()
  .get('/:hid/feedback-first', signedInOverview.guard, validate('param', hidParam), byAssignment(STAFF), (c) => {
    c.header('Cache-Control', 'private, no-store');
    return c.json(revealOverview(signedInOverview.of(c)));
  })
  .put(
    '/:hid/feedback-first',
    signedInOverview.guard,
    validate('param', hidParam),
    byAssignment(STAFF),
    platformRateLimit('assignments', '30/min'),
    validate('json', setBody),
    async (c) =>
      c.json(
        await setReveal(c.env, c.req.valid('param').hid, signedInOverview.of(c), getAuth(c).userId, c.req.valid('json'), requestMeta(c)),
      ),
  )
  .delete(
    '/:hid/feedback-first',
    signedInHead.guard,
    validate('param', hidParam),
    byAssignment(STAFF),
    platformRateLimit('assignments', '30/min'),
    noBody(),
    async (c) => {
      await removeReveal(c.env, c.req.valid('param').hid, signedInHead.of(c), getAuth(c).userId, requestMeta(c));
      return c.body(null, 204);
    },
  )
  .post(
    '/:hid/feedback-first/remind',
    signedInRemind.guard,
    validate('param', hidParam),
    byAssignment(STAFF),
    platformRateLimit('assignments', '30/min'),
    noBody(),
    async (c) => c.json(await remindReveal(c.env, c.req.valid('param').hid, signedInRemind.of(c), getAuth(c).userId, requestMeta(c))),
  )
  .put(
    '/:hid/feedback-first/replies/:uid',
    requireAuth(),
    validate('param', submissionParam),
    byAssignment(STAFF),
    platformRateLimit('hw-grade', '120/min'),
    validate('json', resultBody),
    async (c) => {
      const { hid, uid } = c.req.valid('param');
      return c.json(
        await resolveReply(c.env, hid, getCourse(c).courseId, uid, getAuth(c).userId, c.req.valid('json').result, requestMeta(c)),
      );
    },
  )
  .put(
    '/:hid/my-feedback/open',
    signedInMine.guard,
    validate('param', hidParam),
    byAssignment(['student']),
    platformRateLimit('hw-feedback', '60/min'),
    noBody(),
    async (c) => {
      c.header('Cache-Control', 'private, no-store');
      return c.json(await openFeedback(c.env, c.req.valid('param').hid, getAuth(c).userId, signedInMine.of(c)));
    },
  )
  .put(
    '/:hid/my-feedback/response',
    signedInMine.guard,
    validate('param', hidParam),
    byAssignment(['student']),
    platformRateLimit('hw-submit', '10/min'),
    validate('json', responseBody),
    async (c) => {
      c.header('Cache-Control', 'private, no-store');
      return c.json(
        await respondToFeedback(
          c.env,
          c.req.valid('param').hid,
          getAuth(c).userId,
          signedInMine.of(c),
          c.req.valid('json'),
          requestMeta(c),
        ),
      );
    },
  );
