/**
 * Spaced review of missed questions (P1-4, SDD §22.52). Everything under /me/ is the caller's own.
 *  - GET  /me/review/queue          what is due now, without answer keys
 *  - GET  /me/review/book           every question in the book, with the original answer and the key
 *  - POST /me/review/items/{iid}    answer one due question → feedback and the next date
 *  - GET/PUT /me/study-reminder     the one daily reminder: on/off and the hour
 *  - GET  /courses/{cid}/review-hotspots   staff: the questions the class missed most
 */
import { Hono } from 'hono';
import type { AppEnv } from '../env';
import { getAuth, requireAuth } from '../middleware/auth';
import { getCourse, requireCourseRole, STAFF } from '../middleware/courseRole';
import { platformRateLimit } from '../middleware/rateLimit';
import { validate } from '../middleware/validate';
import { params } from '../schemas/common';
import { reminderBody, reviewAnswerBody, reviewQuery } from '../schemas/review';
import { readReminder, saveReminder } from '../services/learning/reminders';
import { answerReview, courseHotspots, reviewBook, reviewQueue } from '../services/learning/review';

export const meReviewRoutes = new Hono<AppEnv>()
  .get('/review/queue', requireAuth(), validate('query', reviewQuery), async (c) => {
    c.header('Cache-Control', 'private, no-store');
    return c.json(await reviewQueue(c.env, getAuth(c).userId, c.req.valid('query').course_id));
  })
  .get('/review/book', requireAuth(), validate('query', reviewQuery), async (c) => {
    c.header('Cache-Control', 'private, no-store');
    return c.json(await reviewBook(c.env, getAuth(c).userId, c.req.valid('query').course_id));
  })
  .post(
    '/review/items/:iid',
    requireAuth(),
    platformRateLimit('review-answer', '120/min'),
    validate('param', params.iid),
    validate('json', reviewAnswerBody),
    async (c) => c.json(await answerReview(c.env, getAuth(c).userId, c.req.valid('param').iid, c.req.valid('json').options)),
  )
  .get('/study-reminder', requireAuth(), async (c) => {
    c.header('Cache-Control', 'private, no-store');
    return c.json(await readReminder(c.env, getAuth(c).userId));
  })
  .put('/study-reminder', requireAuth(), platformRateLimit('study-reminder', '30/min'), validate('json', reminderBody), async (c) =>
    c.json(await saveReminder(c.env, getAuth(c).userId, c.req.valid('json'))),
  );

export const courseReviewRoutes = new Hono<AppEnv>().get(
  '/:cid/review-hotspots',
  requireAuth(),
  validate('param', params.cid),
  requireCourseRole(STAFF),
  async (c) => {
    c.header('Cache-Control', 'private, no-store');
    return c.json(await courseHotspots(c.env, getCourse(c).courseId));
  },
);
