/**
 * Spaced review of missed questions (P1-4, SDD §22.52). Everything under /me/ is the caller's own.
 *  - GET  /me/review/queue          what is due now, without answer keys
 *  - GET  /me/review/book           every question in the book, with the original answer and the key
 *  - POST /me/review/items/{iid}    answer one due question → feedback and the next date
 *  - GET/PUT /me/study-reminder     the one daily reminder: on/off and the hour
 *  - GET  /me/study-plan(.ics)      exam countdown and suggested review sessions (§22.52.3)
 *  - POST/DELETE /me/study-exams    the student's own exam dates
 *  - GET  /courses/{cid}/review-hotspots   staff: the questions the class missed most
 */
import { Hono } from 'hono';
import type { AppEnv } from '../env';
import { getAuth, requireAuth } from '../middleware/auth';
import { getCourse, requireCourseRole, STAFF } from '../middleware/courseRole';
import { platformRateLimit } from '../middleware/rateLimit';
import { noBody, validate } from '../middleware/validate';
import { params } from '../schemas/common';
import { reminderBody, reviewAnswerBody, reviewQuery, studyExamBody } from '../schemas/review';
import { readReminder, saveReminder } from '../services/learning/reminders';
import { answerReview, courseHotspots, reviewBook, reviewQueue } from '../services/learning/review';
import { addStudyExam, deleteStudyExam, studyPlan, studyPlanCalendar } from '../services/learning/studyPlan';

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
  .get('/study-plan', requireAuth(), async (c) => {
    c.header('Cache-Control', 'private, no-store');
    return c.json(await studyPlan(c.env, getAuth(c).userId));
  })
  .get('/study-plan.ics', requireAuth(), platformRateLimit('study-plan-ics', '30/min'), async (c) => {
    c.header('Cache-Control', 'private, no-store');
    c.header('Content-Type', 'text/calendar; charset=utf-8');
    c.header('Content-Disposition', 'attachment; filename="unicou-study-plan.ics"');
    return c.body(await studyPlanCalendar(c.env, getAuth(c).userId));
  })
  .post('/study-exams', requireAuth(), platformRateLimit('study-exams', '30/min'), validate('json', studyExamBody), async (c) =>
    c.json(await addStudyExam(c.env, getAuth(c).userId, c.req.valid('json')), 201),
  )
  .delete(
    '/study-exams/:iid',
    requireAuth(),
    platformRateLimit('study-exams', '30/min'),
    validate('param', params.iid),
    noBody(),
    async (c) => {
      await deleteStudyExam(c.env, getAuth(c).userId, c.req.valid('param').iid);
      return c.body(null, 204);
    },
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
